use super::{Result, TEXT};
use x11rb::{
  connection::{Connection, RequestConnection},
  protocol::{
    xfixes::{ConnectionExt as _, SelectionEventMask},
    xproto::*,
    Event,
  },
  rust_connection::RustConnection,
  wrapper::ConnectionExt as _,
  CURRENT_TIME, NONE,
};

x11rb::atom_manager! {
  Atoms: Cookies {
    CLIPBOARD, TARGETS, UTF8_STRING, INCR, QS_SELECTION,
  }
}

struct Client {
  c: RustConnection,
  window: Window,
  atoms: Atoms,
}

impl Client {
  fn next(&self) -> Result<Event> {
    match self.c.wait_for_event()? {
      Event::XfixesSelectionNotify(_) => Err("selection replaced".into()),
      event => Ok(event),
    }
  }

  fn owner(&self) -> Result<Window> {
    Ok(
      self
        .c
        .get_selection_owner(self.atoms.CLIPBOARD)?
        .reply()?
        .owner,
    )
  }

  fn read(&self, target: Atom, limit: usize, owner: Window) -> Result<Vec<u8>> {
    let c = &self.c;
    let property = self.atoms.QS_SELECTION;
    if self.owner()? != owner {
      return Err("selection replaced".into());
    }
    c.convert_selection(
      self.window,
      self.atoms.CLIPBOARD,
      target,
      property,
      CURRENT_TIME,
    )?;
    c.flush()?;
    loop {
      if let Event::SelectionNotify(e) = self.next()? {
        if e.requestor != self.window
          || e.selection != self.atoms.CLIPBOARD
          || e.target != target
          || e.property != property
        {
          return Err("conversion refused".into());
        }
        break;
      }
    }
    let mut bytes = Vec::new();
    let mut incremental = false;
    loop {
      let p = c
        .get_property(
          false,
          self.window,
          property,
          AtomEnum::ANY,
          0,
          (limit - bytes.len()).div_ceil(4) as u32,
        )?
        .reply()?;
      if p.bytes_after != 0 || p.value.len() + bytes.len() > limit {
        return Err("oversized property".into());
      }
      if !incremental && p.type_ == self.atoms.INCR {
        if p
          .value32()
          .and_then(|mut values| values.next())
          .is_some_and(|size| size as usize > limit)
        {
          return Err("oversized incremental transfer".into());
        }
        incremental = true;
      } else {
        let valid = if target == self.atoms.TARGETS {
          p.type_ == u32::from(AtomEnum::ATOM) && p.format == 32
        } else {
          p.format == 8 && p.type_ == target
        };
        if !valid {
          return Err("invalid property".into());
        }
        bytes.extend_from_slice(&p.value);
        if !incremental || p.value.is_empty() {
          c.delete_property(self.window, property)?;
          break;
        }
      }
      // Deletion asks the owner for the next chunk. Never acknowledge a
      // rejected chunk: its sender could race destruction of our window.
      c.delete_property(self.window, property)?;
      c.flush()?;
      loop {
        if matches!(self.next()?, Event::PropertyNotify(e)
          if e.window == self.window && e.atom == property && e.state == Property::NEW_VALUE)
        {
          break;
        }
      }
    }
    if self.owner()? != owner {
      return Err("selection replaced".into());
    }
    while let Some(event) = c.poll_for_event()? {
      if matches!(event, Event::XfixesSelectionNotify(_)) {
        return Err("selection replaced".into());
      }
    }
    Ok(bytes)
  }

  fn capture(&self, request: &mut super::Request) -> Result<()> {
    // The same owner window can publish a different, sensitive selection
    // between TARGETS and the payload. Reject changes even if its XID matches.
    if self.c.extension_information("XFIXES")?.is_none() {
      return super::unavailable("receive");
    }
    self.c.xfixes_query_version(1, 0)?.reply()?;
    self
      .c
      .xfixes_select_selection_input(
        self.window,
        self.atoms.CLIPBOARD,
        SelectionEventMask::SET_SELECTION_OWNER
          | SelectionEventMask::SELECTION_WINDOW_DESTROY
          | SelectionEventMask::SELECTION_CLIENT_CLOSE,
      )?
      .check()?;
    let owner = self.owner()?;
    if owner == NONE {
      return Err("empty".into());
    }
    let atoms = self.read(self.atoms.TARGETS, 16384, owner)?;
    let mut types = String::new();
    for chunk in atoms.chunks_exact(4) {
      let atom = u32::from_ne_bytes(chunk.try_into()?);
      let name = self.c.get_atom_name(atom)?.reply()?.name;
      let name = std::str::from_utf8(&name)?;
      if name.contains(['\r', '\n']) || types.len() + name.len() + 1 > 16384 {
        return Err("invalid targets".into());
      }
      types.push_str(name);
      types.push('\n');
    }
    request.receive(&types, |name, limit| {
      let atom = self.c.intern_atom(true, name.as_bytes())?.reply()?.atom;
      self.read(atom, limit, owner)
    })
  }

  fn own(&self) -> Result<()> {
    let (mime, data) = super::payload()?;
    let c = &self.c;
    // Leave transfers needing an INCR sender to xclip before taking ownership.
    if data.len() + 32 > c.maximum_request_bytes() {
      return super::unavailable("own");
    }
    let target = if mime == TEXT {
      self.atoms.UTF8_STRING
    } else {
      c.intern_atom(false, mime.as_bytes())?.reply()?.atom
    };
    let selection = self.atoms.CLIPBOARD;
    c.set_selection_owner(self.window, selection, CURRENT_TIME)?
      .check()?;
    if self.owner()? != self.window {
      return Err("ownership lost".into());
    }
    super::ready()?;
    loop {
      match c.wait_for_event()? {
        Event::SelectionClear(e) if e.selection == selection => return Ok(()),
        Event::SelectionRequest(e) if e.selection == selection && e.owner == self.window => {
          let mut property = if e.property == NONE {
            e.target
          } else {
            e.property
          };
          if e.target == self.atoms.TARGETS {
            c.change_property32(
              PropMode::REPLACE,
              e.requestor,
              property,
              AtomEnum::ATOM,
              &[self.atoms.TARGETS, target],
            )?
            .ignore_error();
          } else if e.target == target {
            c.change_property8(PropMode::REPLACE, e.requestor, property, target, &data)?
              .ignore_error();
          } else {
            property = NONE;
          }
          c.send_event(
            false,
            e.requestor,
            EventMask::NO_EVENT,
            SelectionNotifyEvent {
              response_type: SELECTION_NOTIFY_EVENT,
              sequence: 0,
              time: e.time,
              requestor: e.requestor,
              selection,
              target: e.target,
              property,
            },
          )?
          .ignore_error();
          c.flush()?;
        }
        _ => {}
      }
    }
  }
}

pub(super) fn run(mode: &str, request: &mut super::Request) -> Result<()> {
  let (c, screen) = x11rb::connect(None)?;
  let window = c.generate_id()?;
  let atoms = Atoms::new(&c)?.reply()?;
  c.create_window(
    0,
    window,
    c.setup().roots[screen].root,
    0,
    0,
    1,
    1,
    0,
    WindowClass::INPUT_ONLY,
    0,
    &CreateWindowAux::new().event_mask(EventMask::PROPERTY_CHANGE),
  )?
  .check()?;
  let client = Client { c, window, atoms };
  match mode {
    "receive" => client.capture(request),
    "own" => client.own(),
    _ => Err("unsupported mode".into()),
  }
}

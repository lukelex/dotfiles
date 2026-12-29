use std::{
  error::Error,
  process::Command,
  thread,
  time::{Duration, Instant},
};
use x11rb::{
  connection::Connection,
  protocol::{
    render::{Color, ConnectionExt as _, PictOp},
    xproto::{AtomEnum, ChangeWindowAttributesAux, ConnectionExt as _, PropMode},
  },
  wrapper::ConnectionExt as _,
};

// xwallpaper still owns placement and the final retained pixmap. Keep an
// XRender copy of the previous image: xwallpaper can reuse its pixmap ID.
// All intermediate resources belong to this short-lived connection.
pub(super) fn apply(command: &Command) -> Result<(), Box<dyn Error>> {
  let (conn, index) = x11rb::connect(None)?;
  let screen = &conn.setup().roots[index];
  let root = screen.root;
  let (w, h) = (screen.width_in_pixels, screen.height_in_pixels);
  let atom = conn.intern_atom(false, b"_XROOTPMAP_ID")?.reply()?.atom;
  let current = || -> Result<u32, Box<dyn Error>> {
    let reply = conn
      .get_property(false, root, atom, AtomEnum::PIXMAP, 0, 1)?
      .reply()?;
    Ok(
      reply
        .value32()
        .and_then(|mut v| v.next())
        .ok_or("No background pixmap")?,
    )
  };
  let format = conn.render_query_pict_formats()?.reply()?.screens[index]
    .depths
    .iter()
    .flat_map(|depth| &depth.visuals)
    .find(|v| v.visual == screen.root_visual)
    .ok_or("No XRender format")?
    .format;
  let picture = |pixmap| -> Result<u32, Box<dyn Error>> {
    let id = conn.generate_id()?;
    conn
      .render_create_picture(id, pixmap, format, &Default::default())?
      .check()?;
    Ok(id)
  };
  let previous = current()?;
  let size = conn.get_geometry(previous)?.reply()?;
  if (size.width, size.height) != (w, h) {
    return Err("Layout changed".into());
  }
  let snapshot = conn.generate_id()?;
  conn
    .create_pixmap(screen.root_depth, snapshot, root, w, h)?
    .check()?;
  let old = picture(snapshot)?;
  conn
    .render_composite(
      PictOp::SRC,
      picture(previous)?,
      0u32,
      old,
      0,
      0,
      0,
      0,
      0,
      0,
      w,
      h,
    )?
    .check()?;
  let buffer = conn.generate_id()?;
  conn
    .create_pixmap(screen.root_depth, buffer, root, w, h)?
    .check()?;
  let blend = picture(buffer)?;
  super::checked(
    Command::new(command.get_program())
      .arg("--no-root")
      .args(command.get_args()),
  )?;
  let target = current()?;
  let new = picture(target)?;
  let show = |pixmap| -> Result<(), Box<dyn Error>> {
    conn.change_window_attributes(
      root,
      &ChangeWindowAttributesAux::new().background_pixmap(pixmap),
    )?;
    conn.change_property32(PropMode::REPLACE, root, atom, AtomEnum::PIXMAP, &[pixmap])?;
    conn.clear_area(false, root, 0, 0, 0, 0)?.check()?;
    Ok(())
  };
  let start = Instant::now();
  let duration = Duration::from_secs(6);
  // Eight blends per second only during the fade. Skip late frames on
  // slower servers instead of queuing more full-screen composites.
  while start.elapsed() < duration {
    let elapsed = start.elapsed();
    let t = (elapsed.as_secs_f64() / duration.as_secs_f64()).min(1.);
    let alpha = (65535. * t * t * (3. - 2. * t)) as u16;
    let mask = conn.generate_id()?;
    conn.render_create_solid_fill(
      mask,
      Color {
        alpha,
        ..Default::default()
      },
    )?;
    conn.render_composite(PictOp::SRC, old, 0u32, blend, 0, 0, 0, 0, 0, 0, w, h)?;
    conn.render_composite(PictOp::OVER, new, mask, blend, 0, 0, 0, 0, 0, 0, w, h)?;
    conn.render_free_picture(mask)?;
    show(buffer)?;
    let deadline = (elapsed + Duration::from_millis(125)).min(duration);
    thread::sleep(deadline.saturating_sub(start.elapsed()));
    if current()? != buffer {
      return Ok(());
    }
  }
  show(target)
}

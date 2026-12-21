use super::sources::*;
use gtk::{
  gdk::{self, Key},
  glib, pango,
  prelude::*,
  Box, Button, Label, Picture, Stack,
};
use std::{
  cell::{Cell, RefCell},
  collections::VecDeque,
  io,
  rc::Rc,
};

const SEARCH: &str = "Search windows and applications…";
const CLOSED: &str = "Selection cleared: the source closed or disconnected.";

fn column(spacing: i32) -> Box {
  Box::new(gtk::Orientation::Vertical, spacing)
}
fn row(spacing: i32) -> Box {
  Box::new(gtk::Orientation::Horizontal, spacing)
}
fn spacer() -> Box {
  let b = row(0);
  b.set_hexpand(true);
  b
}
fn label(text: &str, style: &str) -> Label {
  let l = Label::builder().label(text).xalign(0.).wrap(true).build();
  if !style.is_empty() {
    l.add_css_class(style);
  }
  l
}
fn picture() -> Picture {
  Picture::builder()
    .content_fit(gtk::ContentFit::Contain)
    .vexpand(true)
    .build()
}

struct Card {
  source: Source,
  valid: Cell<bool>,
  workspace: RefCell<String>,
  cell: gtk::FlowBoxChild,
  button: Button,
  title: Label,
  preview: Stack,
  picture: Picture,
  status: Label,
  version: Cell<usize>,
}

impl Card {
  fn new((source, title, workspace): (Source, String, String)) -> Self {
    let button = Button::builder()
      .hexpand(true)
      .tooltip_text(&title)
      .css_classes(["source-card"])
      .build();
    let cell = gtk::FlowBoxChild::builder()
      .focusable(false)
      .child(&button)
      .build();
    let body = column(8);
    body.set_size_request(190, -1);
    button.set_child(Some(&body));
    let mut icon = if source.address.is_some() {
      source.app.to_lowercase()
    } else {
      "video-display".into()
    };
    if !gtk::IconTheme::for_display(&button.display()).has_icon(&icon) {
      icon = "application-x-executable".into();
    }
    let preview = Stack::builder()
      .height_request(130)
      .css_classes(["preview"])
      .build();
    preview.add_named(
      &gtk::Image::builder()
        .icon_name(&icon)
        .pixel_size(48)
        .build(),
      Some("icon"),
    );
    let picture = picture();
    preview.add_named(&picture, Some("snapshot"));
    body.append(&preview);
    let app = row(6);
    app.append(
      &gtk::Image::builder()
        .icon_name(&icon)
        .pixel_size(18)
        .build(),
    );
    app.append(
      &Label::builder()
        .label(&source.app)
        .xalign(0.)
        .ellipsize(pango::EllipsizeMode::End)
        .max_width_chars(22)
        .build(),
    );
    body.append(&app);
    let title = Label::builder()
      .label(title)
      .xalign(0.)
      .yalign(0.)
      .wrap(true)
      .wrap_mode(pango::WrapMode::WordChar)
      .lines(2)
      .ellipsize(pango::EllipsizeMode::End)
      .max_width_chars(28)
      .height_request(36)
      .build();
    body.append(&title);
    let status = label("Loading preview…", "muted");
    body.append(&status);
    Self {
      source,
      valid: Cell::new(true),
      workspace: workspace.into(),
      cell,
      button,
      title,
      preview,
      picture,
      status,
      version: Cell::new(0),
    }
  }
}

struct Group {
  screen: bool,
  name: String,
  section: Box,
  grid: gtk::FlowBox,
}

impl Picker {
  fn place(&self, c: &Card) {
    let screen = c.source.address.is_none();
    let name = c.workspace.borrow().clone();
    let mut groups = self.groups.borrow_mut();
    if let Some(old) = c.cell.parent().and_downcast::<gtk::FlowBox>() {
      old.remove(&c.cell);
    }
    if let Some(g) = groups.iter().find(|g| g.screen == screen && g.name == name) {
      g.grid.append(&c.cell);
      return;
    }
    let section = column(8);
    let heading = if screen {
      "Screens".into()
    } else {
      format!(
        "Workspace {name}{}",
        if name == self.current {
          " · Current"
        } else {
          ""
        }
      )
    };
    section.append(&label(&heading, "section-heading"));
    let grid = gtk::FlowBox::builder()
      .selection_mode(gtk::SelectionMode::None)
      .homogeneous(true)
      .min_children_per_line(self.columns.get())
      .max_children_per_line(self.columns.get())
      .column_spacing(12)
      .row_spacing(12)
      .activate_on_single_click(false)
      .build();
    section.append(&grid);
    grid.append(&c.cell);
    let pos = groups.partition_point(|g| {
      (g.screen, order(&g.name, &self.current)) <= (screen, order(&name, &self.current))
    });
    self
      .sections
      .insert_child_after(&section, pos.checked_sub(1).map(|i| &groups[i].section));
    groups.insert(
      pos,
      Group {
        screen,
        name,
        section,
        grid,
      },
    );
  }

  fn filter(&self) {
    self.armed.set(false);
    let query = glib::casefold(self.search.text());
    let mut any = false;
    for c in &self.cards {
      let text = glib::casefold(format!(
        "{} {} {}",
        c.title.label(),
        c.source.app,
        c.workspace.borrow()
      ));
      let show = c.valid.get()
        && c.source.address.is_none() == self.screens.is_active()
        && query.split_whitespace().all(|word| text.contains(word));
      c.cell.set_visible(show);
      any |= show;
    }
    for g in self.groups.borrow().iter() {
      g.section.set_visible(
        self
          .cards
          .iter()
          .any(|c| c.cell.get_visible() && c.cell.parent().as_ref() == Some(g.grid.upcast_ref())),
      );
    }
    self.empty.set_visible(!any);
    self.empty.set_label(if query.trim().is_empty() {
      "No sources available here. Try the other tab or reopen sharing."
    } else {
      "No matching sources. Try a different search."
    });
    if self
      .selected
      .get()
      .is_some_and(|i| !self.cards[i].cell.get_visible())
    {
      self.clear();
      self
        .notice
        .set_label("Selection cleared: the source is no longer in this view.");
    }
  }
  fn clear(&self) {
    if let Some(i) = self.selected.take() {
      self.cards[i].button.remove_css_class("selected");
    }
    self.armed.set(false);
    self.share.set_sensitive(false);
    self.expand.set_sensitive(false);
    self.selection.set_label("No source selected");
    self.selection.set_tooltip_text(None);
    if self.detail.get() {
      self.back();
    }
  }
  fn describe(&self, c: &Card) {
    let title = c.title.label();
    self.selection.set_label(&format!("Selected: {title}"));
    self.selection.set_tooltip_text(Some(&title));
    self.detail_title.set_label(&title);
  }
  fn select(&self, i: usize) {
    let c = &self.cards[i];
    if self.validating.get() || !c.valid.get() || !c.cell.get_visible() {
      return;
    }
    self.clear();
    self.selected.set(Some(i));
    c.button.add_css_class("selected");
    c.button.grab_focus();
    self.armed.set(true);
    self.describe(c);
    self.share.set_sensitive(true);
    self.expand.set_sensitive(true);
  }
  fn invalidate(&self, i: usize) {
    self.cards[i].valid.set(false);
    self.cards[i].button.set_sensitive(false);
    if self.selected.get() == Some(i) {
      self.clear();
      self.notice.set_label(CLOSED);
    }
  }
  fn confirm(self: &Rc<Self>) {
    let Some(i) = self.selected.get() else { return };
    if self.validating.replace(true) {
      return;
    }
    self.share.set_sensitive(false);
    let p = self.clone();
    glib::spawn_future_local(async move {
      let c = &p.cards[i];
      let rows = query(if c.source.address.is_some() {
        "clients"
      } else {
        "monitors"
      })
      .await;
      p.validating.set(false);
      if p.selected.get() != Some(i) || !c.valid.get() || !c.cell.get_visible() {
        return;
      }
      match rows {
        Err(_) => {
          p.notice
            .set_label("Cannot verify this source. Retry or use the standard picker.");
          p.share.set_sensitive(true);
        }
        Ok(rows) if c.source.current(&rows).is_some() => {
          println!("{}", c.source.handle);
          p.loop_.quit();
        }
        _ => {
          p.invalidate(i);
          p.filter();
        }
      }
    });
  }
  async fn poll(&self) -> io::Result<()> {
    let clients = query("clients").await?;
    let monitors = query("monitors").await?;
    let mut changed = false;
    for (i, c) in self.cards.iter().enumerate() {
      if !c.valid.get() {
        continue;
      }
      let window = c.source.address.is_some();
      let Some(row) = c.source.current(if window { &clients } else { &monitors }) else {
        self.invalidate(i);
        changed = true;
        continue;
      };
      if !window {
        continue;
      }
      let title = c.source.title(row, "");
      if c.title.label() != title {
        c.title.set_label(title);
        c.button.set_tooltip_text(Some(title));
        if self.selected.get() == Some(i) {
          self.describe(c);
        }
        changed = true;
      }
      if *c.workspace.borrow() != workspace(row) {
        c.workspace.replace(workspace(row).into());
        self.place(c);
        changed = true;
      }
    }
    if changed {
      self.filter();
    }
    Ok(())
  }

  fn refresh_all(self: &Rc<Self>) {
    if self.running.get() != 0 {
      return;
    }
    for (i, c) in self.cards.iter().enumerate() {
      if c.valid.get() {
        self.enqueue(i, false);
      }
    }
  }
  fn enqueue(self: &Rc<Self>, i: usize, expanded: bool) {
    let c = &self.cards[i];
    c.version.set(c.version.get() + 1);
    c.status.set_label("Loading preview…");
    self.refresh.set_sensitive(false);
    self
      .queue
      .borrow_mut()
      .push_back((i, c.version.get(), expanded));
    if self.running.get() >= 3 {
      return;
    }
    self.running.set(self.running.get() + 1);
    let p = self.clone();
    glib::spawn_future_local(async move {
      loop {
        let next = p.queue.borrow_mut().pop_front();
        let Some((i, version, expanded)) = next else {
          break;
        };
        let c = &p.cards[i];
        if !c.valid.get() || c.version.get() != version {
          continue;
        }
        let flag = if c.source.address.is_some() {
          "-T"
        } else {
          "-o"
        };
        let data = thumbnail(flag, &c.source.capture, expanded).await;
        if !c.valid.get() || c.version.get() != version {
          continue;
        }
        let texture = data.and_then(|bytes| gdk::Texture::from_bytes(&bytes).ok());
        c.picture.set_paintable(texture.as_ref());
        c.preview.set_visible_child_name(if texture.is_some() {
          "snapshot"
        } else {
          "icon"
        });
        c.status.set_label(if texture.is_some() {
          "Snapshot"
        } else {
          "Preview unavailable"
        });
        if p.detail.get() && p.selected.get() == Some(i) {
          p.detail_picture.set_paintable(texture.as_ref());
          p.detail_status.set_label(if texture.is_some() {
            "Fresh snapshot · Esc to go back"
          } else {
            "Preview unavailable. You can still share this source."
          });
        }
      }
      p.running.set(p.running.get() - 1);
      p.refresh.set_sensitive(p.running.get() == 0);
    });
  }
  fn open(self: &Rc<Self>) {
    let Some(i) = self.selected.get() else { return };
    self.detail.set(true);
    self
      .detail_picture
      .set_paintable(self.cards[i].picture.paintable().as_ref());
    self.detail_status.set_label("Refreshing preview…");
    self.pages.set_visible_child_name("detail");
    self.expand.set_sensitive(false);
    self.enqueue(i, true);
  }
  fn back(&self) {
    self.detail.set(false);
    self.detail_picture.set_paintable(None::<&gdk::Paintable>);
    self.pages.set_visible_child_name("browse");
    if let Some(i) = self.selected.get() {
      self.expand.set_sensitive(true);
      self.cards[i].button.grab_focus();
    }
  }
  fn escape(&self) {
    if self.detail.get() {
      self.back();
    } else if !self.search.text().is_empty() {
      self.search.set_text("");
    } else {
      self.loop_.quit();
    }
  }

  fn neighbor(&self, from: usize, key: Key) -> usize {
    let Some(origin) = self.cards[from].button.compute_bounds(&self.sections) else {
      return from;
    };
    let vertical = matches!(key, Key::Up | Key::Down);
    let forward = matches!(key, Key::Right | Key::Down);
    self
      .cards
      .iter()
      .enumerate()
      .filter_map(|(i, c)| {
        if !c.cell.get_visible() {
          return None;
        }
        let b = c.button.compute_bounds(&self.sections)?;
        let (x, y) = (b.x() - origin.x(), b.y() - origin.y());
        let (d, cross) = if vertical { (y, x) } else { (x, y) };
        ((if forward { d } else { -d }) > 1. && (vertical || cross.abs() < 2.)).then_some((
          d.abs() as i32,
          cross.abs() as i32,
          i,
        ))
      })
      .min()
      .map_or(from, |(_, _, i)| i)
  }
  fn key(self: &Rc<Self>, key: Key, state: gdk::ModifierType) -> bool {
    if key == Key::Escape {
      self.escape();
      return true;
    }
    if self.detail.get() {
      return false;
    }
    let focus = gtk::prelude::GtkWindowExt::focus(&self.window);
    let inside = |w: &gtk::Widget| focus.as_ref().is_some_and(|f| f == w || f.is_ancestor(w));
    let editing = inside(self.search.upcast_ref());
    let focused = self
      .cards
      .iter()
      .position(|c| inside(c.button.upcast_ref()));
    let first = || {
      self.groups.borrow().iter().find_map(|g| {
        self
          .cards
          .iter()
          .enumerate()
          .filter(|(_, c)| {
            c.cell.get_visible() && c.cell.parent().as_ref() == Some(g.grid.upcast_ref())
          })
          .min_by_key(|(_, c)| c.cell.index())
          .map(|(i, _)| i)
      })
    };
    match key {
      Key::Return | Key::KP_Enter if editing || focused.is_some() => {
        if let Some(i) = focused.or_else(first) {
          if self.armed.get() && self.selected.get() == Some(i) {
            self.confirm();
          } else {
            self.select(i);
          }
        }
        true
      }
      Key::Left | Key::Right | Key::Up | Key::Down => {
        if focused.is_none() && matches!(key, Key::Left | Key::Right) {
          return false;
        }
        let Some(i) = focused.map(|i| self.neighbor(i, key)).or_else(first) else {
          return false;
        };
        self.cards[i].button.grab_focus();
        self.armed.set(false);
        true
      }
      _ => {
        use gdk::ModifierType as M;
        if editing || state.intersects(M::CONTROL_MASK | M::ALT_MASK | M::SUPER_MASK) {
          return false;
        }
        let Some(ch) = key.to_unicode().filter(|c| !c.is_control()) else {
          return false;
        };
        self.search.grab_focus();
        self.search.set_text(&format!("{}{ch}", self.search.text()));
        self.search.set_position(-1);
        true
      }
    }
  }
}

struct Picker {
  window: gtk::Window,
  loop_: glib::MainLoop,
  fallback: Cell<bool>,
  current: String,
  cards: Vec<Card>,
  groups: RefCell<Vec<Group>>,
  columns: Cell<u32>,
  sections: Box,
  pages: Stack,
  search: gtk::SearchEntry,
  screens: gtk::ToggleButton,
  empty: Label,
  notice: Label,
  selection: Label,
  share: Button,
  expand: Button,
  refresh: Button,
  detail_title: Label,
  detail_picture: Picture,
  detail_status: Label,
  selected: Cell<Option<usize>>,
  detail: Cell<bool>,
  armed: Cell<bool>,
  validating: Cell<bool>,
  queue: RefCell<VecDeque<(usize, usize, bool)>>,
  running: Cell<usize>,
}

pub fn dialog() -> io::Result<()> {
  let (clients, monitors) = glib::MainContext::default()
    .block_on(async { Ok::<_, io::Error>((query("clients").await?, query("monitors").await?)) })?;
  let p = build(&clients, &monitors)?;
  p.loop_.run();
  if p.fallback.get() {
    return Err(io::Error::other("Standard picker requested"));
  }
  Ok(())
}

fn build(clients: &[serde_json::Value], monitors: &[serde_json::Value]) -> io::Result<Rc<Picker>> {
  glib::set_prgname(Some("dev.dotfiles.hypr-share-picker"));
  gtk::init().map_err(io::Error::other)?;
  let css = gtk::CssProvider::new();
  css.load_from_data(include_str!("../../../../../hypr/share-picker.css"));
  gtk::style_context_add_provider_for_display(
    &gdk::Display::default().unwrap(),
    &css,
    gtk::STYLE_PROVIDER_PRIORITY_APPLICATION,
  );
  let monitor = monitors
    .iter()
    .find(|m| m["focused"] == true)
    .or(monitors.first())
    .unwrap_or(&serde_json::Value::Null);
  let current = monitor["activeWorkspace"]["name"]
    .as_str()
    .unwrap_or_default();
  let cards = offered(clients, monitors, current)
    .into_iter()
    .map(Card::new)
    .collect();
  let scale = monitor["scale"].as_f64().filter(|s| *s > 0.).unwrap_or(1.);
  let mut width = monitor["width"].as_f64().unwrap_or(1024.);
  let mut height = monitor["height"].as_f64().unwrap_or(960.);
  if monitor["transform"].as_u64().unwrap_or(0) % 2 == 1 {
    std::mem::swap(&mut width, &mut height);
  }
  let window = gtk::Window::builder()
    .title("Select what to share")
    .css_classes(["share-picker"])
    .default_width(((width / scale) as i32 - 64).clamp(320, 760))
    .default_height(((height / scale) as i32 - 96).clamp(320, 795))
    .build();
  let root = column(14);
  root.set_margin_top(18);
  root.set_margin_bottom(18);
  root.set_margin_start(18);
  root.set_margin_end(18);
  window.set_child(Some(&root));
  root.append(&label("Select what to share", "heading"));
  root.append(&label(
    "Choose a source, then Share. Your selection stays private until confirmed.",
    "muted",
  ));
  let pages = Stack::builder().vexpand(true).build();
  root.append(&pages);
  let browse = column(12);
  pages.add_named(&browse, Some("browse"));
  let controls = row(8);
  browse.append(&controls);
  let windows = gtk::ToggleButton::with_label("Windows");
  windows.set_active(true);
  let screens = gtk::ToggleButton::with_label("Screens");
  screens.set_group(Some(&windows));
  controls.append(&windows);
  controls.append(&screens);
  controls.append(&spacer());
  let refresh = Button::builder()
    .label("Refresh")
    .tooltip_text("Refresh snapshots")
    .build();
  controls.append(&refresh);
  let search = gtk::SearchEntry::builder()
    .placeholder_text(SEARCH)
    .hexpand(true)
    .build();
  browse.append(&search);
  let sections = column(18);
  let scroll = gtk::ScrolledWindow::builder()
    .vexpand(true)
    .hscrollbar_policy(gtk::PolicyType::Never)
    .child(&sections)
    .build();
  browse.append(&scroll);
  let empty = label("", "muted");
  browse.append(&empty);
  let notice = label("New windows require reopening the share dialog.", "muted");
  root.append(&notice);
  let details = column(12);
  pages.add_named(&details, Some("detail"));
  let back = Button::builder()
    .label("← Back to sources")
    .halign(gtk::Align::Start)
    .build();
  details.append(&back);
  let detail_title = label("", "");
  detail_title.set_selectable(true);
  details.append(&detail_title);
  let detail_picture = picture();
  details.append(&detail_picture);
  let detail_status = label("", "muted");
  details.append(&detail_status);
  let footer = column(10);
  footer.add_css_class("footer");
  root.append(&footer);
  let selection = Label::builder()
    .label("No source selected")
    .xalign(0.)
    .hexpand(true)
    .ellipsize(pango::EllipsizeMode::End)
    .build();
  footer.append(&selection);
  let actions = row(8);
  footer.append(&actions);
  let expand = Button::builder()
    .label("Expand preview")
    .sensitive(false)
    .build();
  actions.append(&expand);
  actions.append(&spacer());
  let cancel = Button::with_label("Cancel");
  actions.append(&cancel);
  let share = Button::builder()
    .label("Share")
    .sensitive(false)
    .css_classes(["primary"])
    .build();
  actions.append(&share);
  let standard = Button::builder()
    .label("Use standard picker")
    .halign(gtk::Align::Start)
    .css_classes(["quiet"])
    .build();
  footer.append(&standard);
  let p = Rc::new(Picker {
    window,
    loop_: glib::MainLoop::new(None, false),
    fallback: Cell::default(),
    current: current.into(),
    cards,
    groups: RefCell::default(),
    columns: Cell::new(1),
    sections,
    pages,
    search,
    screens,
    empty,
    notice,
    selection,
    share,
    expand,
    refresh,
    detail_title,
    detail_picture,
    detail_status,
    selected: Cell::default(),
    detail: Cell::default(),
    armed: Cell::default(),
    validating: Cell::default(),
    queue: RefCell::default(),
    running: Cell::default(),
  });
  for (i, c) in p.cards.iter().enumerate() {
    p.place(c);
    c.button.connect_clicked(glib::clone!(
      #[weak]
      p,
      move |_| p.select(i)
    ));
  }
  p.search.connect_changed(glib::clone!(
    #[weak]
    p,
    move |_| p.filter()
  ));
  p.search.connect_stop_search(glib::clone!(
    #[weak]
    p,
    move |_| p.escape()
  ));
  p.screens.connect_toggled(glib::clone!(
    #[weak]
    p,
    move |tab| {
      p.clear();
      p.search.set_placeholder_text(Some(if tab.is_active() {
        "Search screens…"
      } else {
        SEARCH
      }));
      p.filter();
    }
  ));
  p.window.connect_focus_widget_notify(glib::clone!(
    #[weak]
    p,
    move |_| p.armed.set(false)
  ));
  p.window.connect_close_request(glib::clone!(
    #[weak]
    p,
    #[upgrade_or]
    glib::Propagation::Proceed,
    move |_| {
      p.loop_.quit();
      glib::Propagation::Proceed
    }
  ));
  cancel.connect_clicked(glib::clone!(
    #[weak]
    p,
    move |_| p.loop_.quit()
  ));
  standard.connect_clicked(glib::clone!(
    #[weak]
    p,
    move |_| {
      p.fallback.set(true);
      p.loop_.quit();
    }
  ));
  p.refresh.connect_clicked(glib::clone!(
    #[weak]
    p,
    move |_| p.refresh_all()
  ));
  p.share.connect_clicked(glib::clone!(
    #[weak]
    p,
    move |_| p.confirm()
  ));
  p.expand.connect_clicked(glib::clone!(
    #[weak]
    p,
    move |_| p.open()
  ));
  back.connect_clicked(glib::clone!(
    #[weak]
    p,
    move |_| p.back()
  ));
  let keys = gtk::EventControllerKey::new();
  keys.set_propagation_phase(gtk::PropagationPhase::Capture);
  keys.connect_key_pressed(glib::clone!(
    #[weak]
    p,
    #[upgrade_or]
    glib::Propagation::Proceed,
    move |_, key, _, state| p.key(key, state).into()
  ));
  p.window.add_controller(keys);
  scroll.add_tick_callback(glib::clone!(
    #[weak]
    p,
    #[upgrade_or]
    glib::ControlFlow::Break,
    move |s, _| {
      let width = s.width() as u32;
      let n = (width / 224).min(width.div_ceil(300)).max(1);
      if p.columns.replace(n) != n {
        for group in p.groups.borrow().iter() {
          group.grid.set_min_children_per_line(n);
          group.grid.set_max_children_per_line(n);
        }
      }
      glib::ControlFlow::Continue
    }
  ));
  p.filter();
  p.window.present();
  p.search.grab_focus();
  p.refresh_all();
  glib::spawn_future_local(glib::clone!(
    #[weak]
    p,
    async move {
      loop {
        glib::timeout_future_seconds(2).await;
        if p.poll().await.is_err() {
          p.notice
            .set_label("Hyprland unavailable. Retry or use the standard picker.");
        }
      }
    }
  ));
  Ok(p)
}

#[test]
#[ignore = "requires xvfb-run"]
fn dialog_interactions() {
  use std::{env, fs, os::unix::fs::PermissionsExt, process::Command};
  // GTK and the portal lists are process-global. Never inherit a real display
  // or a PATH with working capture commands in this test.
  if env::var_os("QS_PICKER_FIXTURE").is_none() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("grim");
    fs::write(&path, "#!/bin/sh\nexit 1\n").unwrap();
    fs::set_permissions(path, fs::Permissions::from_mode(0o700)).unwrap();
    let status = Command::new("xvfb-run")
      .args(["-a", "env"])
      .arg(format!("PATH={}", dir.path().display()))
      .arg(env::current_exe().unwrap())
      .args([
        "--ignored",
        "--exact",
        "helpers::picker::ui::dialog_interactions",
      ])
      .env_clear()
      .env("PATH", env::var_os("PATH").unwrap())
      .env("HOME", dir.path())
      .env("XDG_RUNTIME_DIR", dir.path())
      .env("HYPRLAND_INSTANCE_SIGNATURE", "picker-fixture")
      .env("GDK_BACKEND", "x11")
      .env("GSK_RENDERER", "cairo")
      .env("GTK_A11Y", "none")
      .env("QS_PICKER_FIXTURE", "1")
      .env(
        "XDPH_WINDOW_SHARING_LIST",
        "123[HC>]app[HT>]title[HE>]456[HA>]",
      )
      .env("XDPH_OUTPUT_SHARING_LIST", "4:DP-1:0:0:1920:1080;")
      .status()
      .unwrap();
    assert!(status.success());
    return;
  }
  let dir =
    std::path::PathBuf::from(env::var_os("XDG_RUNTIME_DIR").unwrap()).join("hypr/picker-fixture");
  fs::create_dir_all(&dir).unwrap();
  let listener = std::os::unix::net::UnixListener::bind(dir.join(".socket.sock")).unwrap();
  std::thread::spawn(move || {
    use std::io::{Read, Write};
    for mut socket in listener.incoming().flatten() {
      if socket.read(&mut [0; 64]).is_ok() {
        let _ = socket.write_all(b"[]");
      }
    }
  });
  let p = build(
    &[serde_json::json!({"address":"0x1c8","stableId":"abc","title":"Editor"})],
    &[serde_json::json!({"name":"DP-1"})],
  )
  .unwrap();
  assert_eq!(p.cards.len(), 2);
  assert!(p.groups.borrow()[0].section.get_visible());
  assert!(!p.share.is_sensitive());
  p.select(0);
  assert!(p.share.is_sensitive());
  p.open();
  assert!(p.detail.get());
  p.escape();
  assert!(!p.detail.get());
  p.search.set_text("No match");
  assert!(p.selected.get().is_none());
  p.escape();
  assert!(p.search.text().is_empty());
  p.screens.set_active(true);
  assert!(!p.cards[0].cell.get_visible());
  assert!(p.cards[1].cell.get_visible());
  p.select(1);
  p.screens.set_active(false);
  assert!(p.selected.get().is_none());
  p.search.grab_focus();
  assert!(p.key(Key::Return, gdk::ModifierType::empty()));
  assert!(p.armed.get());
  p.key(Key::Down, gdk::ModifierType::empty());
  assert!(!p.armed.get());
  p.key(Key::Return, gdk::ModifierType::empty());
  assert!(p.armed.get());
  p.key(Key::Return, gdk::ModifierType::empty());
  assert!(p.validating.get());
  let context = glib::MainContext::default();
  while p.validating.get() || p.running.get() != 0 {
    context.iteration(true);
  }
  assert!(!p.cards[0].valid.get());
  assert!(p.selected.get().is_none());
  assert_eq!(p.notice.label(), CLOSED);
}

//! One short-lived process per explicit picker action. No clipboard watcher.
use super::{formats, transfer, History, Result, IMAGES, MIB, TEXT, URI};
use gtk::{gio, glib, prelude::*, Dialog, ResponseType as Response};
use serde::Deserialize;
use std::{
  env, fs,
  io::{Read, Write},
  os::unix::{fs::OpenOptionsExt, net::UnixStream},
  path::{Path, PathBuf},
  process::{Command, Stdio},
  time::{Duration, Instant},
};

#[derive(Clone, Deserialize)]
#[serde(deny_unknown_fields)]
struct Destination {
  name: String,
  kind: String,
  target: String,
  #[serde(default)]
  expiring: bool,
}

impl Destination {
  fn timed(&self) -> bool {
    self.kind == "s3" || (self.kind == "script" && self.expiring)
  }
}

fn config() -> Result<PathBuf> {
  let root = glib::user_config_dir().join("dotfiles");
  fs::create_dir_all(&root)?;
  let path = root.join("sharing.json");
  if !path.exists() {
    fs::File::create_new(&path)?.write_all(b"[]\n")?;
  }
  Ok(path)
}

fn destinations(path: &Path, quick: bool) -> Result<Vec<Destination>> {
  let mut list: Vec<Destination> = serde_json::from_slice(&fs::read(path)?)?;
  if list.is_empty()
    || list.iter().enumerate().any(|(i, d)| {
      d.name.trim().is_empty()
        || d.name.chars().any(char::is_control)
        || matches!(
          d.target.as_str(),
          "s3://bucket/shares"
            | "remote:shares"
            | "https://example.invalid/upload"
            | "/absolute/path/to/uploader"
        )
        || list[..i].iter().any(|other| other.name == d.name)
        || !match d.kind.as_str() {
          "s3" => d.target.starts_with("s3://") && d.target.len() > 5,
          "rclone" => d.target.contains(':') && !d.target.starts_with(':'),
          "http" => valid_link(&d.target),
          "script" => Path::new(&d.target).is_absolute(),
          _ => false,
        }
    })
  {
    return Err("invalid destinations".into());
  }
  if quick {
    list.truncate(1);
    if !list[0].timed() {
      return Err("no expiring default".into());
    }
  }
  Ok(list)
}

fn valid_link(s: &str) -> bool {
  s.starts_with("https://")
    && !s
      .chars()
      .any(|c| c.is_control() || c.is_whitespace() || c == '\\')
    && glib::Uri::parse(s, glib::UriFlags::NONE)
      .is_ok_and(|u| u.host().is_some_and(|h| !h.is_empty()) && u.userinfo().is_none())
}

fn command(cmd: &mut Command, mut stop: &UnixStream) -> Result<Vec<u8>> {
  stop.set_nonblocking(true)?;
  match stop.read(&mut [0]) {
    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => (),
    _ => return Err("cancelled".into()),
  }
  let out = crate::query::bounded_output(
    cmd,
    Instant::now() + Duration::from_secs(300),
    Some(stop),
    Stdio::null(),
    16384,
  )?;
  if !out.status.success() {
    return Err("provider failed".into());
  }
  Ok(out.stdout)
}

fn upload(d: &Destination, file: &Path, seconds: u32, stop: &UnixStream) -> Result<String> {
  let target = &d.target;
  let ttl = seconds.to_string();
  let object = format!(
    "{}/{}",
    target.trim_end_matches('/'),
    file.file_name().unwrap().to_string_lossy()
  );
  let output = match d.kind.as_str() {
    "s3" => {
      command(
        Command::new("aws")
          .args(["s3", "cp", "--only-show-errors"])
          .arg(file)
          .arg(&object),
        stop,
      )?;
      command(
        Command::new("aws").args(["s3", "presign", &object, "--expires-in", &ttl]),
        stop,
      )?
    }
    "rclone" => {
      command(
        Command::new("rclone")
          .args(["copyto", "--"])
          .arg(file)
          .arg(&object),
        stop,
      )?;
      command(Command::new("rclone").args(["link", "--", &object]), stop)?
    }
    "http" => command(
      Command::new("curl")
        .args(["-q", "-fsS", "--proto", "=https", "-F"])
        .arg(format!("file=@{}", file.display()))
        .arg(target),
      stop,
    )?,
    "script" => command(Command::new(target).arg(file).arg(ttl), stop)?,
    _ => return Err("unknown provider".into()),
  };
  let link = std::str::from_utf8(&output)?.trim();
  if !valid_link(link) {
    return Err("invalid response".into());
  }
  Ok(link.to_owned())
}

enum Source {
  Files(Vec<(PathBuf, fs::File)>),
  Bytes(String, Vec<u8>),
}

impl Source {
  // Hold the selected files across confirmation, including retries. A rename
  // must never cause us to upload a replacement at the same path.
  fn files(paths: Vec<PathBuf>) -> Result<Self> {
    if paths.is_empty() || paths.len() > 256 {
      return Err("invalid selection".into());
    }
    let mut files = Vec::new();
    for path in paths {
      let file = fs::OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(&path)?;
      if !file.metadata()?.is_file() {
        return Err("regular files only".into());
      }
      files.push((path, file));
    }
    Ok(Self::Files(files))
  }

  fn payload((mime, data): (String, Vec<u8>)) -> Result<Self> {
    if mime == URI {
      return Self::files(formats::files(&data)?);
    }
    if mime != TEXT && !IMAGES.contains(&mime.as_str()) {
      return Err("unsupported type".into());
    }
    Ok(Self::Bytes(mime, data))
  }

  fn summary(&self) -> String {
    match self {
      Self::Files(paths) => paths
        .iter()
        .map(|(p, _)| p.display().to_string())
        .collect::<Vec<_>>()
        .join("\n"),
      Self::Bytes(mime, bytes) if mime == TEXT => format!(
        "{} bytes of text: {}",
        bytes.len(),
        String::from_utf8_lossy(bytes)
          .chars()
          .take(100)
          .collect::<String>()
      ),
      Self::Bytes(mime, bytes) => format!("{mime} · {} bytes", bytes.len()),
    }
  }

  fn stage(&self, dir: &Path, stop: &UnixStream) -> Result<PathBuf> {
    let id = glib::uuid_string_random();
    let named = |ext: &str| dir.join(format!("{id}.{ext}"));
    match self {
      Self::Bytes(mime, data) => {
        let file = named(mime.strip_prefix("image/").unwrap_or("txt"));
        fs::write(&file, data)?;
        Ok(file)
      }
      Self::Files(paths) => {
        let mut remaining = 256 * MIB as u64;
        let mut zip = Command::new("zip");
        let archive = named("zip");
        zip
          .current_dir(dir)
          .args(["-q", "-X"])
          .arg(&archive)
          .arg("--");
        for (i, (path, file)) in paths.iter().enumerate() {
          use std::io::Seek;
          let mut src = file;
          src.rewind()?;
          let meta = src.metadata()?;
          if !meta.is_file() || meta.len() > remaining {
            return Err("invalid file or size".into());
          }
          let ext = path
            .extension()
            .and_then(|e| e.to_str())
            .filter(|e| e.len() <= 12 && e.chars().all(|c| c.is_ascii_alphanumeric()))
            .unwrap_or("bin");
          let dest = if paths.len() == 1 {
            named(ext)
          } else {
            dir.join(format!("file-{}.{ext}", i + 1))
          };
          let size = std::io::copy(&mut src.take(remaining + 1), &mut fs::File::create(&dest)?)?;
          remaining = remaining.checked_sub(size).ok_or("too large")?;
          if paths.len() == 1 {
            return Ok(dest);
          }
          zip.arg(dest.file_name().unwrap());
        }
        command(&mut zip, stop)?;
        Ok(archive)
      }
    }
  }
}

fn dialog(title: &str, message: &str) -> Dialog {
  let dialog = Dialog::builder().title(title).default_width(440).build();
  let area = dialog.content_area();
  area.set_spacing(12);
  area.set_margin_top(16);
  area.set_margin_bottom(16);
  area.set_margin_start(16);
  area.set_margin_end(16);
  let label = gtk::Label::builder()
    .label(message)
    .wrap(true)
    .max_width_chars(60)
    .wrap_mode(gtk::pango::WrapMode::WordChar)
    .xalign(0.)
    .build();
  area.append(
    &gtk::ScrolledWindow::builder()
      .child(&label)
      .propagate_natural_height(true)
      .max_content_height(200)
      .hscrollbar_policy(gtk::PolicyType::Never)
      .build(),
  );
  dialog.add_button("Cancel", Response::Cancel);
  dialog
}

async fn choose(source: &str, wayland: bool) -> Result<Option<Source>> {
  match source {
    "files" => {
      let picker = gtk::FileChooserNative::builder()
        .title("Share files")
        .select_multiple(true)
        .action(gtk::FileChooserAction::Open)
        .build();
      if picker.run_future().await != Response::Accept {
        return Ok(None);
      }
      let files = picker.files();
      let paths = (0..files.n_items())
        .map(|i| files.item(i)?.downcast::<gio::File>().ok()?.path())
        .collect::<Option<Vec<_>>>()
        .ok_or("local files only")?;
      Ok(Some(Source::files(paths)?))
    }
    "current" => {
      let (mime, bytes) = transfer::capture(wayland, 32 * MIB)?;
      Ok(Some(Source::payload((mime.into(), bytes))?))
    }
    url if url.starts_with("file://") => Ok(Some(Source::files(formats::files(url.as_bytes())?)?)),
    key => {
      let root = match env::var_os("PICKBOLT_CLIPBOARD_DIR") {
        Some(dir) => PathBuf::from(dir),
        None => super::history_root()?,
      };
      if !root.is_absolute() || !root.join("history.sqlite").is_file() {
        return Err("no saved clipboard history".into());
      }
      let history = History::open(&root)?;
      if key != "history" {
        return Ok(Some(Source::payload(history.payload(key)?)?));
      }
      let rows = history.rows()?;
      if rows.is_empty() {
        return Err("empty history".into());
      }
      let dialog = dialog("Share from history", "Choose a clipboard item");
      let items = gtk::ComboBoxText::new();
      for row in rows {
        items.append(
          row["key"].as_str(),
          &row["name"]
            .as_str()
            .unwrap_or("")
            .replace('\n', " ")
            .chars()
            .take(55)
            .collect::<String>(),
        );
      }
      items.set_active(Some(0));
      dialog.content_area().append(&items);
      dialog.add_button("Continue", Response::Accept);
      let response = dialog.run_future().await;
      dialog.close();
      if response != Response::Accept {
        return Ok(None);
      }
      Ok(Some(Source::payload(
        history.payload(&items.active_id().ok_or("no entry")?)?,
      )?))
    }
  }
}

async fn configure(path: &Path) {
  let editor = dialog("Sharing destinations", "First destination is the default. Quick Share requires a private S3 bucket or a trusted script that enforces expiry. Keep credentials outside this file. Add an example and replace its target before saving.");
  let text = gtk::TextView::builder().monospace(true).build();
  let buffer = text.buffer();
  buffer.set_text(&fs::read_to_string(path).unwrap_or_default());
  let presets = gtk::ComboBoxText::new();
  let examples = [
    (
      "Private S3 / R2 (AWS CLI)",
      serde_json::json!({"name":"Private bucket","kind":"s3","target":"s3://bucket/shares"}),
    ),
    (
      "Dropbox / Google Drive / Nextcloud (rclone)",
      serde_json::json!({"name":"Cloud drive","kind":"rclone","target":"remote:shares"}),
    ),
    (
      "HTTPS upload",
      serde_json::json!({"name":"Upload","kind":"http","target":"https://example.invalid/upload"}),
    ),
    (
      "Custom script (e.g. UniFi Drive)",
      serde_json::json!({"name":"Drive","kind":"script","target":"/absolute/path/to/uploader","expiring":false}),
    ),
  ];
  for (label, _) in &examples {
    presets.append_text(label);
  }
  presets.set_active(Some(0));
  let add = gtk::Button::with_label("Add example");
  let options = gtk::Box::new(gtk::Orientation::Horizontal, 8);
  options.append(&presets);
  options.append(&add);
  editor.content_area().append(&options);
  editor.content_area().append(
    &gtk::ScrolledWindow::builder()
      .child(&text)
      .min_content_height(180)
      .build(),
  );
  let error = gtk::Label::new(None);
  add.connect_clicked(glib::clone!(
    #[strong]
    buffer,
    #[strong]
    error,
    move |_| {
      let (start, end) = buffer.bounds();
      if let Ok(mut list) =
        serde_json::from_str::<Vec<serde_json::Value>>(&buffer.text(&start, &end, false))
      {
        list.push(examples[presets.active().unwrap_or(0) as usize].1.clone());
        buffer.set_text(&serde_json::to_string_pretty(&list).unwrap());
        error.set_text("");
      } else {
        error.set_text("Fix the JSON array before adding an example.");
      }
    }
  ));
  editor.content_area().append(&error);
  editor.add_button("Save", Response::Accept);
  while editor.run_future().await == Response::Accept {
    let save = || -> Result<()> {
      let mut temp = tempfile::NamedTempFile::new_in(path.parent().unwrap())?;
      let (start, end) = buffer.bounds();
      let data = buffer.text(&start, &end, false);
      temp.write_all(data.as_bytes())?;
      if serde_json::from_str::<serde_json::Value>(&data)? != serde_json::json!([]) {
        destinations(temp.path(), false)?;
      }
      temp.persist(path)?;
      Ok(())
    };
    if save().is_ok() {
      break;
    }
    error.set_text("Could not save. Check JSON, names and targets.");
  }
  editor.close();
}

async fn present() -> Result<()> {
  let path = config()?;
  let mode = env::args().nth(1).ok_or("missing mode")?;
  if mode == "configure" {
    configure(&path).await;
    return Ok(());
  }
  let quick = mode == "quick";
  let wayland = env::var("XDG_SESSION_TYPE").as_deref() == Ok("wayland");
  let Some(source) = choose(&env::args().nth(2).ok_or("missing source")?, wayland).await? else {
    return Ok(());
  };
  let list = match destinations(&path, quick) {
    Ok(list) => list,
    Err(_) => {
      configure(&path).await;
      let Ok(list) = destinations(&path, quick) else {
        return Ok(());
      };
      list
    }
  };
  let confirm = dialog(
    if quick { "Quick Share" } else { "Share" },
    &source.summary(),
  );
  let area = confirm.content_area();
  let picker = gtk::ComboBoxText::new();
  for d in &list {
    picker.append_text(&d.name);
  }
  picker.set_active(Some(0));
  picker.set_sensitive(!quick);
  area.append(&picker);
  let expiry = gtk::ComboBoxText::new();
  for label in ["1 hour", "15 minutes", "24 hours"] {
    expiry.append_text(label);
  }
  expiry.set_active(Some(0));
  expiry.set_sensitive(!quick);
  area.append(&expiry);
  let note = gtk::Label::builder().wrap(true).max_width_chars(48).build();
  area.append(&note);
  let timed: Vec<_> = list.iter().map(Destination::timed).collect();
  let update = {
    let expiry = expiry.clone();
    move |p: &gtk::ComboBoxText| {
      let enabled = timed[p.active().unwrap_or(0) as usize];
      expiry.set_visible(enabled);
      note.set_text(if enabled {
        "Anyone with the link can download until expiry. Uploaded data may remain."
      } else {
        "Anyone with the link can download. This link may never expire."
      });
    }
  };
  update(&picker);
  picker.connect_changed(update);
  let status = gtk::Label::builder().wrap(true).max_width_chars(48).build();
  area.append(&status);
  let send = confirm.add_button("Upload and copy link", Response::Accept);
  let source = std::sync::Arc::new(source);
  while confirm.run_future().await == Response::Accept {
    let dest = list[picker.active().unwrap_or(0) as usize].clone();
    let ttl = if dest.timed() {
      [3600, 900, 86400][expiry.active().unwrap_or(0) as usize]
    } else {
      0
    };
    status.set_text("Preparing and uploading…");
    send.set_sensitive(false);
    picker.set_sensitive(false);
    expiry.set_sensitive(false);
    let (cancel, stop) = UnixStream::pair()?;
    let source = source.clone();
    let (tx, rx) = std::sync::mpsc::channel();
    let worker = gio::spawn_blocking(move || {
      let task = || -> Result<String> {
        let dir = tempfile::tempdir()?;
        let file = source.stage(dir.path(), &stop)?;
        upload(&dest, &file, ttl, &stop)
      };
      let _ = tx.send(task().ok());
    });
    let window = confirm.clone();
    let job = glib::spawn_future_local(async move {
      let _ = worker.await;
      window.response(Response::Apply);
    });
    if confirm.run_future().await != Response::Apply {
      drop(cancel);
      confirm.hide();
      let _ = job.await;
      break;
    }
    if let Some(link) = rx.recv()? {
      if transfer::restore(wayland, (TEXT.into(), link.as_bytes().to_vec())).is_ok() {
        status.set_text("Link copied.");
      } else {
        status.set_text(&format!("Copy failed. Select the link:\n{link}"));
        status.set_selectable(true);
      }
      send.set_visible(false);
      confirm.add_button("Done", Response::Close);
      confirm.run_future().await;
      break;
    }
    status.set_text("Upload or link creation failed. Check files (256 MiB total), tools and credentials. Remote data may remain.");
    send.set_sensitive(true);
    picker.set_sensitive(!quick);
    expiry.set_sensitive(!quick);
  }
  confirm.close();
  Ok(())
}

pub fn run() -> Result<()> {
  gtk::init()?;
  glib::MainContext::default().block_on(async {
    if present().await.is_err() {
      let error = dialog(
        "Share",
        "Could not read the selection or sharing configuration.",
      );
      error.run_future().await;
      error.close();
    }
  });
  Ok(())
}

#[cfg(test)]
mod tests {
  use super::*;
  use std::os::unix::fs::PermissionsExt;

  #[test]
  fn quick_never_falls_back_to_another_destination() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("config");
    fs::write(
      &path,
      r#"[{"name":"Drive","kind":"rclone","target":"drive:","expiring":true},{"name":"Other","kind":"s3","target":"s3://other"}]"#,
    )?;
    assert_eq!(destinations(&path, false)?.len(), 2);
    assert!(destinations(&path, true).is_err());
    fs::write(
      &path,
      r#"[{"name":"A","kind":"s3","target":"s3://bucket"},{"name":"B","kind":"http","target":"https://example.org"}]"#,
    )?;
    assert_eq!(destinations(&path, true)?.len(), 1);
    Ok(())
  }

  #[test]
  fn script_gets_anonymous_file_and_expiry() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let target = dir.path().join("upload");
    fs::write(&target, "#!/bin/sh\n[ \"$2\" = 3600 ] && [ \"$(cat \"$1\")\" = fixture ] && echo https://example.org/link\n")?;
    fs::set_permissions(&target, fs::Permissions::from_mode(0o700))?;
    let d = Destination {
      name: "mock".into(),
      kind: "script".into(),
      target: target.display().to_string(),
      expiring: true,
    };
    let (cancel, stop) = UnixStream::pair()?;
    let path = dir.path().join("personal.txt");
    fs::write(&path, "fixture")?;
    let selected = Source::files(vec![path.clone()])?;
    fs::remove_file(&path)?;
    fs::write(&path, "replacement")?;
    let file = selected.stage(dir.path(), &stop)?;
    assert_ne!(file, path);
    assert_eq!(upload(&d, &file, 3600, &stop)?, "https://example.org/link");
    assert!(upload(&d, &file, 900, &stop).is_err());
    // A concurrent test may briefly inherit the descriptor across fork.
    cancel.shutdown(std::net::Shutdown::Write)?;
    assert!(upload(&d, &file, 3600, &stop).is_err());
    Ok(())
  }

  #[test]
  fn reject_non_links_and_multiple_results() {
    for value in [
      "http://example.org",
      "https:///x",
      "https://u:p@host",
      "https://a\nhttps://b",
      "https://a extra",
    ] {
      assert!(!valid_link(value));
    }
    assert!(valid_link("https://example.org/a%20b?sig=a+b"));
  }

  #[test]
  fn archive_uses_generic_names() -> Result<()> {
    let dir = tempfile::tempdir()?;
    let (_cancel, stop) = UnixStream::pair()?;
    let file = dir.path().join("private name.txt");
    fs::write(&file, "fixture")?;
    let source = Source::files(vec![file.clone(), file])?;
    let archive = source.stage(dir.path(), &stop)?;
    let bytes = fs::read(archive)?;
    let contents = String::from_utf8_lossy(&bytes);
    assert!(contents.contains("file-2.txt"));
    assert!(!contents.contains("private name"));
    Ok(())
  }
}

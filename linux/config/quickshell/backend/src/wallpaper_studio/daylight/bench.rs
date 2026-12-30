//! Build qs-wallpaper in release mode, then from the backend directory:
//! cargo test --lib scheduled_frames -- --ignored --nocapture
//! Optionally set DAYLIGHT_BASELINE to an earlier qs-wallpaper executable.
use serde_json::json;
use std::{
  env,
  path::Path,
  process::{Command, Stdio},
  time::Instant,
};

fn run(bin: &Path, cache: &Path, request: &str, label: &str) {
  let start = Instant::now();
  let child = Command::new(bin)
    .args(["daylight", request])
    .env("XDG_CACHE_HOME", cache)
    .env("XDG_SESSION_TYPE", "x11")
    .env_remove("DISPLAY")
    .stdout(Stdio::null())
    .spawn()
    .unwrap();
  let mut status = 0;
  let mut usage = std::mem::MaybeUninit::<libc::rusage>::uninit();
  // SAFETY: wait for this specific child, with writable output buffers.
  let pid = unsafe { libc::wait4(child.id() as i32, &mut status, 0, usage.as_mut_ptr()) };
  assert_eq!(pid, child.id() as i32);
  assert_eq!(status, 0);
  // SAFETY: wait4 returned the child's PID and filled the usage record.
  let usage = unsafe { usage.assume_init() };
  let ms = |t: libc::timeval| t.tv_sec * 1000 + t.tv_usec / 1000;
  println!(
    "{label},{},{},{}",
    start.elapsed().as_millis(),
    ms(usage.ru_utime) + ms(usage.ru_stime),
    usage.ru_maxrss
  );
}

#[test]
#[ignore = "full resolution CPU, wall time and peak RSS benchmark"]
fn scheduled_frames() {
  let root = tempfile::tempdir().unwrap();
  let baseline = env::var_os("DAYLIGHT_BASELINE");
  let current = env::var_os("DAYLIGHT_BIN").unwrap_or_else(|| "target/release/qs-wallpaper".into());
  println!("width,scene,pass,wall_ms,cpu_ms,rss_kib");
  for (width, height) in [(1920, 1080), (3840, 2160), (5120, 1440)] {
    for source in super::SCENES {
      let label = format!(
        "{width},{}",
        source.strip_prefix("scene:").unwrap_or("alpine")
      );
      let cache = root.path().join("current");
      let old = root.path().join("old");
      for (pass, time) in [("cold", 1718971200000_i64), ("warm", 1718971800000)] {
        let req = json!({"time":time,"latitude":55,"longitude":12,"source":source,
          "scheduled":true,"preview":false,"displays":[{"name":"TEST","width":width,"height":height}]}).to_string();
        if let Some(bin) = &baseline {
          run(Path::new(bin), &old, &req, &format!("{label},base-{pass}"));
        }
        run(
          Path::new(&current),
          &cache,
          &req,
          &format!("{label},{pass}"),
        );
        // A full-image decode in the parent inflates later children's
        // pre-exec peak RSS. Compare scanlines with bounded memory.
        let image = |dir: &Path| {
          let file = std::fs::File::open(dir.join("qs-daylight/frame.png")).unwrap();
          let reader = png::Decoder::new(file).read_info().unwrap();
          let info = reader.info();
          assert_eq!((info.width, info.height), (width, height));
          assert_eq!(info.color_type, png::ColorType::Rgb);
          assert_eq!(info.bit_depth, png::BitDepth::Eight);
          reader
        };
        let mut frame = image(&cache);
        if baseline.is_some() {
          let mut reference = image(&old);
          for row in 0..height {
            assert!(
              frame.next_row().unwrap().unwrap().data()
                == reference.next_row().unwrap().unwrap().data(),
              "{label} {pass} row {row}"
            );
          }
        }
      }
    }
  }
}

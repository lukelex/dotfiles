use super::*;
use std::io::Read;

pub(super) fn sample_row(terrain: Terrain, x: f64, y: f64, h: i32, view: &View) -> usize {
  let roughness = match terrain {
    Terrain::Bamboo => 0.004,
    Terrain::Dunes => 0.006,
    Terrain::Iguazu => 0.024,
    _ => 0.012,
  };
  let dy =
    roughness * (texture(x * 109., y * 53.) - 0.5 + 0.45 * (texture(x * 444., y * 178.) - 0.5));
  (((y + dy / view.height) * h as f64).round() as usize).min(h as usize - 1)
}

// Only the SVG scenes have expensive static layers. Keep displaced
// RGBA and the original alpha plane (moon shadows and snowfall) together.
// Two desktop sizes, at most 48 MiB each. Previews never evict a desktop.
pub(super) fn load(
  svg: &[u8],
  w: i32,
  h: i32,
  view: &View,
  path: &Path,
  r: &Request,
  terrain: Terrain,
) -> io::Result<Vec<u8>> {
  let len = (w * h) as usize;
  let cache = r.scheduled
    && len * 5 <= 48 * 1024 * 1024
    && matches!(
      path.file_name().and_then(|s| s.to_str()),
      Some("frame.png" | "frame-1.png")
    );
  let file = path.with_extension("layer");
  let mut hash = Sha256::new();
  hash.update(b"warped-rgba-alpha-v1");
  hash.update(svg);
  hash.update(w.to_le_bytes());
  hash.update(h.to_le_bytes());
  hash.update(view.left.to_le_bytes());
  let key = hash.finalize();
  if cache {
    if let Ok(mut f) = fs::File::open(&file) {
      let mut header = [0; 32];
      if f.read_exact(&mut header).is_ok() && header[..] == key[..] {
        let mut data = vec![0; len * 5];
        if f.read_exact(&mut data).is_ok() {
          return Ok(data);
        }
      }
    }
  }
  let pix = landscape(svg, w, h, view)?;
  let source = pix.read_pixel_bytes();
  let bytes = &source[..];
  let stride = pix.rowstride() as usize;
  let mut data = vec![0; len * 5];
  let (rgba, alpha) = data.split_at_mut(len * 4);
  for (dst, src) in alpha.iter_mut().zip(bytes.iter().skip(3).step_by(4)) {
    *dst = *src;
  }
  render_rows(rgba, w as usize * 4, |start, chunk| {
    for (local, line) in chunk.chunks_exact_mut(w as usize * 4).enumerate() {
      let row = start + local;
      let y = row as f64 / h as f64;
      for (col, pixel) in line.chunks_exact_mut(4).enumerate() {
        let sample = sample_row(terrain, col as f64 / w as f64, y, h, view) * stride + col * 4;
        pixel.copy_from_slice(&bytes[sample..sample + 4]);
      }
    }
  });
  if cache {
    let store = || -> io::Result<()> {
      let mut tmp = tempfile::NamedTempFile::new_in(path.parent().unwrap())?;
      tmp.write_all(&key)?;
      tmp.write_all(&data)?;
      tmp.persist(file)?;
      Ok(())
    };
    let _ = store();
  }
  Ok(data)
}

#[test]
fn cached_layer_tracks_scene_and_size_and_recovers_from_truncation() {
  let dir = tempfile::tempdir().unwrap();
  let path = dir.path().join("frame.png");
  let file = path.with_extension("layer");
  let render = |id: &str, w| {
    let request: Request = serde_json::from_value(json!({
      "time":1718971200000_i64,"latitude":55,"longitude":12,
      "source":id,"preview":false,"scheduled":true
    }))
    .unwrap();
    let terrain = Terrain::new(id);
    load(
      art(id).unwrap(),
      w,
      90,
      &View::new(w, 90, terrain),
      &path,
      &request,
      terrain,
    )
    .unwrap()
  };
  let first = render("scene:anse", 160);
  assert!(file.is_file());
  assert!(first == render("scene:anse", 160));
  fs::OpenOptions::new()
    .write(true)
    .open(&file)
    .unwrap()
    .set_len(64)
    .unwrap();
  assert!(first == render("scene:anse", 160));
  assert_ne!(file.metadata().unwrap().len(), 64);
  assert!(first != render("scene:iguazu", 160));
  assert_eq!(render("scene:iguazu", 320).len(), 320 * 90 * 5);
}

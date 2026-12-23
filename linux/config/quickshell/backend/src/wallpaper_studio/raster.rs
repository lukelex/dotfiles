//! Keep decoder allocations out of the resident settings process. Both
//! wallpaper entrypoints can re-exec themselves without installing a helper.
use super::*;
use gdk_pixbuf::{prelude::*, InterpType, PixbufLoader};
use std::io::{BufReader, Read, Seek, SeekFrom};
use std::time::Instant;

pub(super) fn attempt(
  path: &Path,
  target: &Path,
  frame: Option<&Frame>,
  deadline: Instant,
) -> io::Result<Option<String>> {
  let out = query::run_until(
    Command::new("/proc/self/exe")
      .args(["wallpaper", "--raster"])
      .arg(path)
      .arg(target)
      .arg(serde_json::to_string(&frame)?),
    deadline,
    None,
  )?;
  Ok(
    out
      .status
      .success()
      .then(|| String::from_utf8_lossy(&out.stdout).trim().into()),
  )
}

// GdkPixbuf only exposes 8-bit samples and reads orientation from JPEG.
// Leave higher precision, animated and tagged PNGs to ImageMagick.
fn check_png(input: &mut BufReader<fs::File>) -> io::Result<()> {
  let mut header = [0; 25];
  input.read_exact(&mut header)?;
  if !header.starts_with(b"\x89PNG\r\n\x1a\n") || header[24] > 8 {
    return Err(invalid("Unsupported PNG header."));
  }
  input.seek(SeekFrom::Start(8))?;
  loop {
    let mut chunk = [0; 8];
    input.read_exact(&mut chunk)?;
    match &chunk[4..] {
      b"IEND" => return Ok(()),
      b"acTL" | b"eXIf" | b"iCCP" => return Err(invalid("Tagged or animated PNG.")),
      _ => (),
    }
    let len = u32::from_be_bytes(chunk[..4].try_into().unwrap());
    input.seek(SeekFrom::Current(i64::from(len) + 4))?;
  }
}

fn fit(w: i32, h: i32, height: i32) -> (i32, i32) {
  let scale = (320. / w as f64).min(height as f64 / h as f64).min(1.);
  let axis = |n| (n as f64 * scale).round().max(1.) as i32;
  (axis(w), axis(h))
}

pub(super) fn write(path: &Path, dest: &Path, frame: Option<&Frame>) -> io::Result<String> {
  let mut input = BufReader::new(fs::File::open(path)?);
  let meta = input.get_ref().metadata()?;
  if !meta.is_file() || meta.len() > 64 << 20 {
    return Err(invalid("Unsupported input."));
  }
  let mut magic = [0; 2];
  input.read_exact(&mut magic)?;
  input.rewind()?;
  let kind = match magic {
    [255, 216] => "jpeg",
    [137, 80] => {
      check_png(&mut input)?;
      input.rewind()?;
      "png"
    }
    _ => return Err(invalid("Unsupported codec.")),
  };
  let dim = imagesize::reader_size(&mut input).map_err(io::Error::other)?;
  let (mut w, mut h) = (dim.width as i32, dim.height as i32);
  // Reserve space for rotation, decoder scratch and encoder buffers.
  let bounded =
    |w: i32, h: i32| (1..=16384).contains(&w) && (1..=16384).contains(&h) && w * h <= 12_000_000;
  if !bounded(w, h) || frame.is_some_and(|f| !bounded(f.width as i32, f.height as i32)) {
    return Err(invalid("Large raster."));
  }
  input.rewind()?;
  let loader = PixbufLoader::with_type(kind).map_err(io::Error::other)?;
  let thumb = frame.is_none();
  loader.connect_size_prepared(move |loader, width, height| {
    if (width, height) != (w, h) {
      loader.set_size(1, 1);
    } else if thumb && kind == "jpeg" {
      // Allow either orientation while requesting libjpeg's scaled decode.
      let (x, y) = fit(w, h, 320);
      loader.set_size(x, y);
    }
  });
  let mut buf = [0; 32768];
  loop {
    let n = input.read(&mut buf)?;
    if n == 0 {
      break;
    }
    loader.write(&buf[..n]).map_err(io::Error::other)?;
  }
  loader.close().map_err(io::Error::other)?;
  let failed = || invalid("Could not process raster.");
  let raw = loader.pixbuf().ok_or_else(failed)?;
  drop(loader);
  let expected = if thumb && kind == "jpeg" {
    fit(w, h, 320)
  } else {
    (w, h)
  };
  if (raw.width(), raw.height()) != expected || raw.option("icc-profile").is_some() {
    return Err(failed());
  }
  if matches!(
    raw.option("orientation").as_deref(),
    Some("5" | "6" | "7" | "8")
  ) {
    std::mem::swap(&mut w, &mut h);
  }
  let pixels = raw.apply_embedded_orientation().ok_or_else(failed)?;
  drop(raw);
  let (region, width, height) = if let Some(f) = frame {
    let [cw, ch, x, y] = f.crop(w as u32, h as u32)?;
    (
      pixels.new_subpixbuf(x as i32, y as i32, cw as i32, ch as i32),
      f.width as i32,
      f.height as i32,
    )
  } else {
    let (x, y) = fit(w, h, 200);
    (pixels, x, y)
  };
  let output = if (region.width(), region.height()) == (width, height) {
    region
  } else {
    region
      .scale_simple(width, height, InterpType::Bilinear)
      .ok_or_else(failed)?
  };
  if thumb {
    output.savev(dest, "jpeg", &[("quality", "82")])
  } else {
    output.savev(dest, "png", &[("compression", "3")])
  }
  .map_err(io::Error::other)?;
  Ok(format!("{w} × {h}"))
}

#[cfg(test)]
mod tests {
  use super::*;
  use gdk_pixbuf::{Colorspace, Pixbuf};

  fn stripes() -> Pixbuf {
    let p = Pixbuf::new(Colorspace::Rgb, false, 8, 640, 320).unwrap();
    p.fill(0xff0000ff);
    p.new_subpixbuf(320, 0, 320, 320).fill(0x0000ffff);
    p
  }

  #[test]
  fn native_crop_and_thumbnail_preserve_colors_and_bounds() {
    let root = tempfile::tempdir().unwrap();
    let src = root.path().join("source.png");
    let dst = root.path().join("out");
    stripes().savev(&src, "png", &[]).unwrap();
    assert_eq!(write(&src, &dst, None).unwrap(), "640 × 320");
    assert_eq!(image_dimensions(&dst), (320, 160));
    let frame = Frame {
      width: 48,
      height: 48,
      mode: "crop".into(),
      zoom: 2.,
      x: 1.,
      y: 0.,
    };
    write(&src, &dst, Some(&frame)).unwrap();
    let result = Pixbuf::from_file(&dst).unwrap();
    assert_eq!((result.width(), result.height()), (48, 48));
    assert_eq!(&result.read_pixel_bytes()[..3], &[0, 0, 255]);
    assert_eq!(write(&dst, &src, None).unwrap(), "48 × 48");
    assert_eq!(image_dimensions(&src), (48, 48));
  }

  fn image_dimensions(path: &Path) -> (usize, usize) {
    let dim = imagesize::size(path).unwrap();
    (dim.width, dim.height)
  }

  #[test]
  fn rotated_jpeg_uses_display_dimensions_before_crop() {
    let root = tempfile::tempdir().unwrap();
    let src = root.path().join("rotated.jpg");
    let dst = root.path().join("out");
    let mut bytes = stripes().save_to_bufferv("jpeg", &[]).unwrap();
    // EXIF IFD0, orientation 6 (90 degrees clockwise).
    bytes.splice(
      2..2,
      [
        0xff, 0xe1, 0, 34, b'E', b'x', b'i', b'f', 0, 0, b'I', b'I', 42, 0, 8, 0, 0, 0, 1, 0, 0x12,
        1, 3, 0, 1, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0,
      ],
    );
    fs::write(&src, bytes).unwrap();
    assert_eq!(write(&src, &dst, None).unwrap(), "320 × 640");
    assert_eq!(image_dimensions(&dst), (100, 200));
    let frame = Frame {
      width: 50,
      height: 50,
      mode: "crop".into(),
      zoom: 1.,
      x: 0.,
      y: 1.,
    };
    write(&src, &dst, Some(&frame)).unwrap();
    let pixels = Pixbuf::from_file(&dst).unwrap().read_pixel_bytes();
    assert!(pixels[2] > 240 && pixels[0] < 10);
  }

  #[test]
  fn fallback_leaves_target_untouched() {
    let root = tempfile::tempdir().unwrap();
    let src = root.path().join("source.png");
    let dst = root.path().join("out");
    fs::write(&dst, b"original").unwrap();
    let mut bytes = stripes().save_to_bufferv("png", &[]).unwrap();
    bytes[24] = 16;
    fs::write(&src, bytes).unwrap();
    assert!(write(&src, &dst, None).is_err());
    fs::write(&src, b"GIF89a").unwrap();
    assert!(write(&src, &dst, None).is_err());
    assert_eq!(fs::read(&dst).unwrap(), b"original");
  }
}

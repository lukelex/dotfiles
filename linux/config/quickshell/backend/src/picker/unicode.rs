use gio::glib::{Unichar, UnicodeType::*};
use serde_json::{json, Value};
use std::{
  collections::BinaryHeap,
  ffi::{c_char, CStr},
};

#[link(name = "unistring")]
extern "C" {
  fn unicode_character_name(code: u32, buf: *mut c_char) -> *mut c_char;
}

const COMMON: &str = "←↑→↓↔⇒⇔±×÷≈≠≤≥∞√∑∫π•…–—‘’“”";

fn name(glyph: char, buf: &mut [u8; 256]) -> Option<&str> {
  if glyph.is_control() {
    return None;
  }
  // libunistring omits the algorithmic unified ideograph names. These
  // ranges follow the Unicode 16 name table used by the rollback helper.
  let code = glyph as u32;
  if matches!(code, 0x3400..=0x4dbf | 0x4e00..=0x9fff | 0x20000..=0x2a6df |
    0x2a700..=0x2b739 | 0x2b740..=0x2b81d | 0x2b820..=0x2cea1 |
    0x2ceb0..=0x2ebe0 | 0x2ebf0..=0x2ee5d | 0x30000..=0x3134a | 0x31350..=0x323af)
  {
    use std::io::Write;
    let mut out = &mut buf[..];
    write!(out, "CJK UNIFIED IDEOGRAPH-{code:04X}").ok()?;
    let len = 256 - out.len();
    return std::str::from_utf8(&buf[..len]).ok();
  }
  // uniname.h requires UNINAME_MAX (256) bytes and returns a NUL-terminated
  // ASCII name in that buffer, or NULL for an unnamed scalar.
  let ptr = unsafe { unicode_character_name(code, buf.as_mut_ptr().cast()) };
  if ptr.is_null() {
    return None;
  }
  unsafe { CStr::from_ptr(ptr) }.to_str().ok()
}

fn row(glyph: char) -> Option<Value> {
  let mut buf = [0; 256];
  Some(
    json!({"glyph":glyph,"name":name(glyph,&mut buf)?,"detail":format!("U+{:04X} · Copy character",glyph as u32)}),
  )
}

pub fn search(text: &str) -> Value {
  let query = text
    .to_uppercase()
    .split_whitespace()
    .collect::<Vec<_>>()
    .join(" ");
  if query.is_empty() {
    return Value::Array(COMMON.chars().filter_map(row).collect());
  }
  let mut rows = Vec::new();
  let prefix = query
    .strip_prefix("U+")
    .or_else(|| query.strip_prefix("0X"));
  let hex = prefix.unwrap_or(&query);
  if (if prefix.is_some() { 1 } else { 4 }..=6).contains(&hex.len())
    && hex.bytes().all(|b| b.is_ascii_hexdigit())
  {
    rows.extend(char::from_u32(u32::from_str_radix(hex, 16).unwrap()).and_then(row));
    if prefix.is_some() || hex.bytes().any(|b| b.is_ascii_digit()) {
      return Value::Array(rows);
    }
  }
  let mut words: Vec<_> = query.split([' ', '-']).filter(|s| !s.is_empty()).collect();
  if words.is_empty() {
    words.push(&query);
  }
  let mut best = BinaryHeap::new();
  let mut buf = [0; 256];
  for glyph in '\0'..=char::MAX {
    let Some(label) = name(glyph, &mut buf) else {
      continue;
    };
    if !words.iter().all(|w| label.contains(w)) {
      continue;
    }
    if label == query {
      return json!([row(glyph)]);
    }
    let rank = if COMMON.contains(glyph) {
      0
    } else if matches!(
      glyph.unicode_type(),
      ConnectPunctuation
        | DashPunctuation
        | ClosePunctuation
        | FinalPunctuation
        | InitialPunctuation
        | OtherPunctuation
        | OpenPunctuation
        | CurrencySymbol
        | ModifierSymbol
        | MathSymbol
        | OtherSymbol
    ) {
      1
    } else {
      2
    };
    best.push((rank, label.len(), glyph));
    if best.len() > 50 - rows.len() {
      best.pop();
    }
  }
  rows.extend(
    best
      .into_sorted_vec()
      .into_iter()
      .filter_map(|(_, _, g)| row(g)),
  );
  Value::Array(rows)
}

#[test]
fn names_and_scalars() {
  for (q, g) in [
    ("right arrow", "→"),
    ("not equal", "≠"),
    ("em dash", "—"),
    ("0x1F680", "🚀"),
    ("U+4E00", "一"),
  ] {
    assert_eq!(search(q)[0]["glyph"], g);
  }
  for q in ["U+D800", "U+110000", "U+0000"] {
    assert_eq!(search(q), json!([]));
  }
}

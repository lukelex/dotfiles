use gio::glib::{Unichar, UnicodeType::*};
use serde_json::{json, Value};
use std::{
  collections::BinaryHeap,
  ffi::{c_char, CStr},
  sync::OnceLock,
};

#[link(name = "unistring")]
extern "C" {
  fn unicode_character_name(code: u32, buf: *mut c_char) -> *mut c_char;
}

const COMMON: &str = "←↑→↓↔⇒⇔±×÷≈≠≤≥∞√∑∫π•…–—‘’“”";
const CJK: &str = "CJK UNIFIED IDEOGRAPH-";

// libunistring omits the algorithmic unified ideograph names. These
// ranges follow the Unicode 16 name table used by the rollback helper.
fn unified(code: u32) -> bool {
  matches!(code, 0x3400..=0x4dbf | 0x4e00..=0x9fff | 0x20000..=0x2a6df |
    0x2a700..=0x2b739 | 0x2b740..=0x2b81d | 0x2b820..=0x2cea1 |
    0x2ceb0..=0x2ebe0 | 0x2ebf0..=0x2ee5d | 0x30000..=0x3134a | 0x31350..=0x323af)
}

fn name(glyph: char, buf: &mut [u8; 256]) -> Option<&str> {
  if glyph.is_control() {
    return None;
  }
  let code = glyph as u32;
  if unified(code) {
    use std::io::Write;
    let mut out = &mut buf[..];
    write!(out, "{CJK}{code:04X}").ok()?;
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

// One text buffer and an end offset per glyph. Store only the hex suffix
// for unified ideographs, which otherwise repeat the same prefix ~98k times.
#[derive(Default)]
struct Names {
  text: String,
  ends: Vec<(char, u32)>,
}

impl Names {
  fn entries(&self) -> impl Iterator<Item = (char, &str)> {
    let mut start = 0;
    self.ends.iter().map(move |&(glyph, end)| {
      let label = &self.text[start..end as usize];
      start = end as usize;
      (glyph, label)
    })
  }
}

// Populate one page at a time so an early exact match (e.g. EM DASH)
// doesn't have to build the entire index on the first lookup.
fn catalog() -> impl Iterator<Item = &'static [Names; 2]> {
  const PAGE: u32 = 4096;
  const COUNT: usize = (0x110000 / PAGE) as usize;
  static PAGES: [OnceLock<[Names; 2]>; COUNT] = [const { OnceLock::new() }; COUNT];
  PAGES.iter().enumerate().map(|(i, page)| {
    page.get_or_init(|| {
      let mut names = [Names::default(), Names::default()];
      let mut buf = [0; 256];
      let start = i as u32 * PAGE;
      for glyph in (start..start + PAGE).filter_map(char::from_u32) {
        let Some(label) = name(glyph, &mut buf) else {
          continue;
        };
        let (group, text) = match label.strip_prefix(CJK) {
          Some(hex) => (&mut names[1], hex),
          None => (&mut names[0], label),
        };
        group.text.push_str(text);
        group.ends.push((glyph, group.text.len() as u32));
      }
      names
    })
  })
}

fn rank(glyph: char) -> u8 {
  if COMMON.contains(glyph) {
    return 0;
  }
  match glyph.unicode_type() {
    ConnectPunctuation | DashPunctuation | ClosePunctuation | FinalPunctuation
    | InitialPunctuation | OtherPunctuation | OpenPunctuation | CurrencySymbol | ModifierSymbol
    | MathSymbol | OtherSymbol => 1,
    _ => 2,
  }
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
  // Words split at the hyphen. Only terms absent from the common prefix
  // need to be checked against each ideograph's hexadecimal suffix.
  let suffix: Vec<_> = words.iter().copied().filter(|w| !CJK.contains(w)).collect();
  let can_match = suffix
    .iter()
    .all(|w| w.bytes().all(|b| b.is_ascii_hexdigit()));
  for [ordinary, ideographs] in catalog() {
    for (names, prefix, terms) in [(ordinary, "", &words), (ideographs, CJK, &suffix)] {
      if prefix == CJK && !can_match {
        continue;
      }
      let exact = query.strip_prefix(prefix);
      for (glyph, label) in names.entries() {
        if Some(label) == exact {
          return json!([row(glyph)]);
        }
        if !terms.iter().all(|w| label.contains(w)) {
          continue;
        }
        let key = (rank(glyph), prefix.len() + label.len(), glyph);
        if best.len() < 50 - rows.len() {
          best.push(key);
        } else if key < *best.peek().unwrap() {
          *best.peek_mut().unwrap() = key;
        }
      }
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
fn indexed_names_preserve_exact_matches_and_ranking() {
  let exact = search("cjk unified ideograph-4e00");
  assert_eq!(exact, json!([row('一')]));
  let partial = search("4e0  unified");
  // Enclosed symbols rank ahead of plain ideographs.
  assert_eq!(partial[0]["name"], "SQUARED CJK UNIFIED IDEOGRAPH-4E00");
  assert!(partial.as_array().unwrap().contains(&exact[0]));
  assert_eq!(partial.as_array().unwrap().len(), 50);
  assert_eq!(search("unified-4E0"), partial);
  assert_eq!(search("em dash"), json!([row('—')]));
  assert_eq!(search("right-arrow"), search("right arrow"));
  assert_eq!(search("no-such-character-xyzzy"), json!([]));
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

use chrono::{Datelike, NaiveDate};
use curl::easy::{Easy, List};
use percent_encoding::{utf8_percent_encode, NON_ALPHANUMERIC};
use serde_json::{json, Value};
use std::{collections::HashMap, time::Duration};

const UNAVAILABLE: &str = "Lookup unavailable. Try again.";
const INVALID: &str = "Invalid response";
const LANGUAGES: &str = "Use source and target language codes, e.g. en pt hello";
const QUOTA: &str = "Translation unavailable. Check language codes or try later.";
const FX: &str = "https://api.frankfurter.dev/v1/latest";
type Reply = Result<Value, &'static str>;

// Only fixed HTTPS origins. Leave certificate and hostname checks enabled and
// redirects disabled. Never propagate a curl diagnostic containing query text.
fn fetch(url: &str) -> Reply {
  let (seconds, limit) = if url == FX {
    (3, 65536)
  } else {
    (5, 512 * 1024)
  };
  let mut easy = Easy::new();
  let mut body = Vec::new();
  let request = (|| -> Result<(), curl::Error> {
    easy.url(url)?;
    #[cfg(test)]
    easy.noproxy("*")?;
    easy.timeout(Duration::from_secs(seconds))?;
    easy.useragent("QuickshellPicker/1.0")?;
    let mut headers = List::new();
    headers.append("Accept: application/json")?;
    easy.http_headers(headers)?;
    easy.fail_on_error(true)?;
    let mut transfer = easy.transfer();
    transfer.write_function(|data| {
      if data.len() > limit - body.len() {
        return Ok(0);
      }
      body.extend_from_slice(data);
      Ok(data.len())
    })?;
    transfer.perform()
  })();
  match easy.response_code() {
    Ok(404) => Err("No dictionary entry found"),
    Ok(200..=299) if request.is_ok() => serde_json::from_slice(&body).map_err(|_| INVALID),
    _ if request.is_err_and(|e| e.is_write_error()) => Err(INVALID),
    _ => Err(UNAVAILABLE),
  }
}

pub(super) fn rates() -> Value {
  fetch(FX).ok().and_then(table).unwrap_or(Value::Null)
}

fn table(data: Value) -> Option<Value> {
  if data["base"] != "EUR" || data["amount"].as_f64() != Some(1.0) {
    return None;
  }
  let raw = data["date"].as_str()?;
  let format = match (raw.len(), raw.contains('W')) {
    (10, false) => "%Y-%m-%d",
    (8, false) => "%Y%m%d",
    (10, true) => "%G-W%V-%u",
    (8, true) => "%GW%V%u",
    _ => return None,
  };
  let date = NaiveDate::parse_from_str(raw, format).ok()?;
  let mut rates = data["rates"].as_object()?.clone();
  rates.retain(|code, rate| {
    code.len() == 3
      && code.bytes().all(|b| b.is_ascii_uppercase())
      && rate.as_f64().is_some_and(|v| v.is_finite() && v > 0.0)
  });
  if rates.is_empty() || !(1..=9999).contains(&date.year()) {
    return None;
  }
  rates.insert("EUR".into(), json!(1));
  Some(json!({"date":date.to_string(),"rates":rates}))
}

fn quote(text: &str) -> String {
  const ESCAPE: &percent_encoding::AsciiSet = &NON_ALPHANUMERIC
    .remove(b'-')
    .remove(b'_')
    .remove(b'.')
    .remove(b'~');
  utf8_percent_encode(text, ESCAPE).to_string()
}

pub(super) fn words(mode: &str, text: &str) -> Value {
  query(mode, text.trim(), fetch).unwrap_or_else(|error| json!({"error":error}))
}

fn query(mode: &str, text: &str, get: impl FnOnce(&str) -> Reply) -> Reply {
  if mode == "define" {
    let url = format!(
      "https://api.dictionaryapi.dev/api/v2/entries/en/{}",
      quote(text)
    );
    return definitions(get(&url)?);
  }
  let language = |s: &str| (2..=3).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_alphabetic());
  let (source, rest) = text.split_once(char::is_whitespace).ok_or(LANGUAGES)?;
  let (target, phrase) = rest
    .trim_start()
    .split_once(char::is_whitespace)
    .ok_or(LANGUAGES)?;
  let phrase = phrase.trim_start();
  if !language(source) || !language(target) || phrase.is_empty() {
    return Err(LANGUAGES);
  }
  if phrase.len() > 500 {
    return Err("MyMemory accepts up to 500 UTF-8 bytes");
  }
  let (source, target) = (source.to_ascii_lowercase(), target.to_ascii_lowercase());
  let q = quote(phrase).replace("%20", "+");
  let data = get(&format!(
    "https://api.mymemory.translated.net/get?q={q}&langpair={source}%7C{target}"
  ))?;
  let status = data.get("responseStatus").ok_or(UNAVAILABLE)?;
  if !(status == 200 || status == "200") || truthy(&data["quotaFinished"]) {
    return Err(QUOTA);
  }
  let name = unescape(
    data["responseData"]["translatedText"]
      .as_str()
      .ok_or(UNAVAILABLE)?,
  );
  Ok(
    json!({"rows":[{"name":name,"detail":format!("{source} → {target} · Enter to copy"),"symbol":"globe"}]}),
  )
}

fn truthy(value: &Value) -> bool {
  match value {
    Value::Null => false,
    Value::Bool(v) => *v,
    Value::Number(v) => v.as_f64() != Some(0.0),
    Value::String(v) => !v.is_empty(),
    Value::Array(v) => !v.is_empty(),
    Value::Object(v) => !v.is_empty(),
  }
}

fn definitions(entries: Value) -> Reply {
  let mut rows = Vec::new();
  for entry in entries.as_array().ok_or(UNAVAILABLE)? {
    for meaning in entry["meanings"].as_array().ok_or(UNAVAILABLE)? {
      let label = [
        entry["word"].as_str().ok_or(UNAVAILABLE)?,
        entry["phonetic"].as_str().unwrap_or_default(),
        meaning["partOfSpeech"].as_str().ok_or(UNAVAILABLE)?,
      ]
      .into_iter()
      .filter(|s| !s.is_empty())
      .collect::<Vec<_>>()
      .join(" · ");
      for item in meaning["definitions"].as_array().ok_or(UNAVAILABLE)? {
        let name = item["definition"].as_str().ok_or(UNAVAILABLE)?;
        if rows.len() < 30 {
          rows.push(json!({"name":name,"detail":label,"symbol":"layout-list"}));
        }
      }
    }
  }
  Ok(json!({"rows":rows}))
}

// HTML5 character references, including legacy names without a semicolon.
fn unescape(mut text: &str) -> String {
  if !text.contains('&') {
    return text.into();
  }
  let names: HashMap<_, _> = entities::ENTITIES
    .iter()
    .map(|e| (e.entity, e.characters))
    .collect();
  let mut output = String::new();
  while let Some((prefix, tail)) = text.split_once('&') {
    output.push_str(prefix);
    text = tail;
    if let Some(number) = tail.strip_prefix('#') {
      let (digits, radix) = number
        .strip_prefix(['x', 'X'])
        .map_or((number, 10), |s| (s, 16));
      let end = digits
        .find(|c: char| !c.is_digit(radix))
        .unwrap_or(digits.len());
      if end > 0 {
        let n = u32::from_str_radix(&digits[..end], radix).unwrap_or(0xfffd);
        text = digits[end..].strip_prefix(';').unwrap_or(&digits[end..]);
        match n {
          0 => output.push('�'),
          128..=159 => output.push(
            "€\u{81}‚ƒ„…†‡ˆ‰Š‹Œ\u{8d}Ž\u{8f}\u{90}‘’“”•–—˜™š›œ\u{9d}žŸ"
              .chars()
              .nth(n as usize - 128)
              .unwrap(),
          ),
          1..=8 | 11 | 14..=31 | 127 | 0xfdd0..=0xfdef => (),
          _ if n <= 0x10ffff && n & 0xffff >= 0xfffe => (),
          _ => output.push(char::from_u32(n).unwrap_or('�')),
        }
        continue;
      }
    }
    let len = tail
      .bytes()
      .take(32)
      .take_while(u8::is_ascii_alphanumeric)
      .count();
    let end = len + usize::from(tail[len..].starts_with(';'));
    let candidate = format!("&{}", &tail[..end]);
    if let Some((size, value)) = (1..=end)
      .rev()
      .find_map(|i| names.get(&candidate[..=i]).map(|v| (i, v)))
    {
      output.push_str(value);
      text = &tail[size..];
    } else {
      output.push('&');
    }
  }
  output.push_str(text);
  output
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn dictionary_path_order_and_limit() {
    let result = query("define", "a/b #é", |url| {
      assert_eq!(url, "https://api.dictionaryapi.dev/api/v2/entries/en/a%2Fb%20%23%C3%A9");
      Ok(json!([
        {"word":"test","phonetic":"/test/","meanings":[{"partOfSpeech":"noun","definitions":[{"definition":"Trial"}]}]},
        {"word":"try","meanings":[{"partOfSpeech":"verb","definitions":vec![json!({"definition":"Attempt"}); 32]}]}
      ]))
    }).unwrap();
    let rows = result["rows"].as_array().unwrap();
    assert_eq!(rows.len(), 30);
    assert_eq!(
      rows[0],
      json!({"name":"Trial","detail":"test · /test/ · noun","symbol":"layout-list"})
    );
    assert_eq!(rows[29]["detail"], "try · verb");
    assert_eq!(definitions(json!([{}])), Err(UNAVAILABLE));
  }

  #[test]
  fn translation_encoding_entities_and_quota() {
    let result = query("tr", "EN\t pt  a & b+\né", |url| {
      assert_eq!(url, "https://api.mymemory.translated.net/get?q=a+%26+b%2B%0A%C3%A9&langpair=en%7Cpt");
      Ok(json!({"responseStatus":"200","responseData":{"translatedText":"&eacute; &amp; &#x1f600; &#39; &copy &unknown;"}}))
    }).unwrap();
    assert_eq!(
      result,
      json!({"rows":[{"name":"é & 😀 ' © &unknown;","detail":"en → pt · Enter to copy","symbol":"globe"}]})
    );
    assert_eq!(
      query("tr", "en pt a", |_| Ok(
        json!({"responseStatus":200,"quotaFinished":true})
      )),
      Err(QUOTA)
    );
    assert_eq!(
      query("tr", "en pt a", |_| Ok(json!({"responseStatus":403}))),
      Err(QUOTA)
    );
    assert_eq!(query("tr", "e pt a", |_| panic!()), Err(LANGUAGES));
    assert_eq!(
      query("tr", &format!("en pt {}", "é".repeat(251)), |_| panic!()),
      Err("MyMemory accepts up to 500 UTF-8 bytes")
    );
    assert_eq!(
      query("tr", &format!("en pt {}", "é".repeat(250)), |_| Err(
        UNAVAILABLE
      )),
      Err(UNAVAILABLE)
    );
  }

  #[test]
  fn validate_exchange_table() {
    let mut data = json!({"date":"20240229","amount":1,"base":"EUR","rates":{
      "EUR":3,"GBP":0.8,"usd":1,"AB":1,"CAD":true,"USD":"1","AUD":0,"JPY":-1
    }});
    assert_eq!(
      table(data.clone()),
      Some(json!({"date":"2024-02-29","rates":{"EUR":1,"GBP":0.8}}))
    );
    for (field, bad) in [
      ("base", json!("USD")),
      ("amount", json!(2)),
      ("date", json!("2023-02-29")),
      ("rates", json!({})),
    ] {
      let old = data[field].take();
      data[field] = bad;
      assert_eq!(table(data.clone()), None);
      data[field] = old;
    }
  }

  #[test]
  fn bounded_transport_and_errors() {
    use std::{
      io::{Read, Write},
      net::TcpListener,
      thread,
    };
    for (status, body, expected) in [
      (200, "{}".into(), Ok(json!({}))),
      (404, String::new(), Err("No dictionary entry found")),
      (503, String::new(), Err(UNAVAILABLE)),
      (200, "{".into(), Err(INVALID)),
      (200, format!("{{}}{}", " ".repeat(512 * 1024)), Err(INVALID)),
    ] {
      let listener = TcpListener::bind("127.0.0.1:0").unwrap();
      let url = format!("http://{}/", listener.local_addr().unwrap());
      let server = thread::spawn(move || {
        let (mut stream, _) = listener.accept().unwrap();
        let mut buf = [0; 4096];
        stream.read_exact(&mut buf[..4]).unwrap();
        assert_eq!(&buf[..4], b"GET ");
        let _ = stream.read(&mut buf).unwrap();
        let _ = write!(
          stream,
          "HTTP/1.1 {status} Test\r\nContent-Length: {}\r\n\r\n{body}",
          body.len()
        );
      });
      assert_eq!(fetch(&url), expected);
      server.join().unwrap();
    }
  }
}

//! Decode XDPH handles for the chooser and its independent supervisor.
pub struct Window<'a> {
  pub id: &'a str,
  pub app: &'a str,
  pub title: &'a str,
  pub address: u64,
}

pub fn windows(mut list: &str) -> Vec<Window<'_>> {
  let mut result = Vec::new();
  while let Some((number, rest)) = list.split_once("[HC>]") {
    let Some((app, rest)) = rest.split_once("[HT>]") else {
      break;
    };
    let Some((title, rest)) = rest.split_once("[HE>]") else {
      break;
    };
    let Some((address, next)) = rest.split_once("[HA>]") else {
      break;
    };
    if number.parse::<u64>().is_err() || number.starts_with('+') || address.starts_with('+') {
      break;
    }
    let Ok(address) = address.parse() else { break };
    result.push(Window {
      id: number,
      app,
      title,
      address,
    });
    list = next;
  }
  result
}
pub fn screens(mut list: &str) -> Vec<&str> {
  let mut result = Vec::new();
  while let Some((len, rest)) = list.split_once(':') {
    if len.starts_with('+') {
      break;
    }
    let Ok(len) = len.parse::<usize>() else {
      break;
    };
    let Some((output, rest)) = rest.split_at_checked(len) else {
      break;
    };
    let Some((geometry, next)) = rest.strip_prefix(':').and_then(|s| s.split_once(';')) else {
      break;
    };
    let mut fields = geometry.split(':');
    if output.is_empty()
      || output.chars().any(char::is_control)
      || geometry.contains('+')
      || !(0..4).all(|i| {
        fields.next().is_some_and(|v| {
          if i < 2 {
            v.parse::<i32>().is_ok()
          } else {
            v.parse::<u32>().is_ok()
          }
        })
      })
      || fields.next().is_some()
    {
      break;
    }
    result.push(output);
    list = next;
  }
  result
}

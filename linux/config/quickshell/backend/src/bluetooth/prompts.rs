use super::*;

pub(super) struct Prompt {
  kind: String,
  request: Option<Message>,
}

fn reject(msg: &Message, canceled: bool) -> Message {
  let name = if canceled {
    "org.bluez.Error.Canceled"
  } else {
    "org.bluez.Error.Rejected"
  };
  msg.error(&name.into(), c"Pairing request rejected or canceled.")
}
fn pin(s: &str) -> bool {
  (1..=16).contains(&s.len()) && !s.contains('\0')
}
fn passkey(s: &str) -> Option<u32> {
  if s.len() > 6 || !s.bytes().all(|b| b.is_ascii_digit()) {
    return None;
  }
  s.parse().ok()
}
impl Agent {
  fn reply(&self, msg: Message) -> Result<()> {
    self.bus.send(msg).map_err(|_| "reply failed")?;
    Ok(())
  }
  pub(super) fn clear_prompt(&mut self) {
    if let Some(msg) = self.prompt.take().and_then(|p| p.request) {
      let _ = self.reply(reject(&msg, true));
    }
    self.out.emit(json!({"event":"prompt","prompt":null}));
  }
  pub(super) fn prompt_request(&mut self, msg: Message, bluez: bool) -> Result<()> {
    if !bluez
      || msg.path().as_deref() != Some(AGENT)
      || msg.interface().as_deref() != Some("org.bluez.Agent1")
    {
      return self.reply(reject(&msg, false));
    }
    let kind = msg.member().ok_or("missing method")?.to_string();
    if matches!(kind.as_str(), "Cancel" | "Release") {
      self.clear_prompt();
      self.reply(msg.method_return())?;
      if kind == "Release" {
        self.cancel()?;
      }
      return Ok(());
    }
    let path = msg.read1::<Path>()?.to_string();
    if !self
      .pending
      .as_ref()
      .is_some_and(|p| p.request["action"] == "pair" && p.request["path"] == path)
    {
      return self.reply(reject(&msg, false));
    }
    let mut entered = 0u16;
    let value = match kind.as_str() {
      "RequestPinCode" | "RequestPasskey" | "RequestAuthorization" => json!(""),
      "DisplayPinCode" | "AuthorizeService" => json!(msg.read2::<Path, String>()?.1),
      "RequestConfirmation" => json!(msg.read2::<Path, u32>()?.1),
      "DisplayPasskey" => {
        let (_, key, count) = msg.read3::<Path, u32, u16>()?;
        entered = count;
        json!(key)
      }
      _ => return self.reply(reject(&msg, false)),
    };
    let display = kind.starts_with("Display");
    if !display || !self.prompt.as_ref().is_some_and(|p| p.kind == kind) {
      self.clear_prompt();
      self.token += 1;
    }
    self.out.emit(
      json!({"event":"prompt","prompt":{"kind":kind,"path":path,"token":self.token,"value":value,"entered":entered}}),
    );
    let request = if display {
      self.reply(msg.method_return())?;
      None
    } else {
      Some(msg)
    };
    self.prompt = Some(Prompt { kind, request });
    Ok(())
  }
  pub(super) fn answer(&mut self, req: &Value) -> Result<()> {
    if req["token"] != self.token {
      return Ok(());
    }
    let Some(Prompt {
      kind,
      request: Some(msg),
    }) = &self.prompt
    else {
      return Ok(());
    };
    let value = req["value"].as_str().unwrap_or_default();
    let response = if req["accept"] != true {
      reject(msg, false)
    } else {
      match kind.as_str() {
        "RequestPinCode" if !pin(value) => return Ok(()),
        "RequestPinCode" => msg.method_return().append1(value),
        "RequestPasskey" => {
          let Some(key) = passkey(value) else {
            return Ok(());
          };
          msg.method_return().append1(key)
        }
        _ => msg.method_return(),
      }
    };
    self.prompt = None;
    self.reply(response)?;
    self.clear_prompt();
    Ok(())
  }
}
#[test]
fn validate_prompt_answers() {
  assert!(pin(&"é".repeat(8)));
  assert!(!pin(&"é".repeat(9)));
  assert!(!pin("x\0y"));
  assert!(!pin(""));
  assert_eq!(passkey("000042"), Some(42));
  for invalid in ["", "+12", "1234567", "１２", "3.5"] {
    assert_eq!(passkey(invalid), None);
  }
}

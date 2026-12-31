use dbus::{
  blocking::{stdintf::org_freedesktop_dbus::Properties, Connection, Proxy},
  message::MatchRule,
  Path,
};
use serde_json::{json, Value};
use std::{
  sync::mpsc,
  time::{Duration, Instant},
};

const SERVICE: &str = "net.reactivated.Fprint";
const DEVICE: &str = "net.reactivated.Fprint.Device";
type Reader<'a> = Proxy<'a, &'a Connection>;
type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

fn explain(error: dbus::Error) -> &'static str {
  match error.name().unwrap_or("").rsplit('.').next() {
    Some("NoSuchDevice" | "UnknownObject") => "No fingerprint reader found.",
    Some("AlreadyInUse") => "Reader busy. Finish the other scan and retry.",
    Some("PermissionDenied" | "AccessDenied") => "Fingerprint access denied.",
    Some("ServiceUnknown") => "Fingerprint service unavailable. Check fprintd.",
    Some("UnknownMethod") => "This service does not support that operation.",
    _ => "Could not access the reader. Refresh and try again.",
  }
}

fn list(reader: &Reader) -> Result<Vec<String>> {
  match reader.method_call(DEVICE, "ListEnrolledFingers", ("",)) {
    Ok((fingers,)) => Ok(fingers),
    Err(e) if e.name() == Some("net.reactivated.Fprint.Error.NoEnrolledPrints") => Ok(vec![]),
    Err(e) => Err(explain(e).into()),
  }
}

fn feedback(status: &str) -> &'static str {
  match status {
    "enroll-stage-passed" => "Lift your finger and scan again.",
    "enroll-finger-not-centered" | "verify-finger-not-centered" => "Center your finger and retry.",
    "enroll-swipe-too-short" | "verify-swipe-too-short" => "Swipe more slowly.",
    "enroll-remove-and-retry" | "verify-remove-and-retry" => "Lift your finger and retry.",
    "verify-no-match" => "Fingerprint did not match.",
    "enroll-duplicate" => "This fingerprint is already enrolled.",
    "enroll-data-full" => "Reader storage is full.",
    "enroll-disconnected" | "verify-disconnected" => "Reader disconnected.",
    _ => "Scan failed. Try again.",
  }
}

fn scan(reader: &Reader, enroll: bool, finger: &str) -> Result<()> {
  let (signal, start, stop, success) = if enroll {
    (
      "EnrollStatus",
      "EnrollStart",
      "EnrollStop",
      "enroll-completed",
    )
  } else {
    ("VerifyStatus", "VerifyStart", "VerifyStop", "verify-match")
  };
  let (tx, rx) = mpsc::channel();
  let rule = MatchRule::new_signal(DEVICE, signal)
    .with_sender(SERVICE)
    .with_path(reader.path.clone().into_static());
  reader
    .connection
    .add_match(rule, move |event: (String, bool), _, _| {
      tx.send(event).is_ok()
    })?;
  reader
    .method_call::<(), _, _, _>(DEVICE, start, (finger,))
    .map_err(explain)?;
  // Some readers only expose their stage count once enrollment starts.
  let total = if enroll {
    reader.get::<i32>(DEVICE, "num-enroll-stages").ok().filter(|n| *n > 0)
  } else {
    None
  };
  println!("{}", json!({"progress":"Scan your finger now.", "total":total}));
  let deadline = Instant::now() + Duration::from_secs(90);
  let mut stages = 0;
  let result = loop {
    let remaining = deadline.saturating_duration_since(Instant::now());
    if remaining.is_zero() {
      break Err("Scan timed out. Try again.".into());
    }
    reader.connection.process(remaining)?;
    let Ok((status, done)) = rx.try_recv() else {
      continue;
    };
    if done {
      break if status == success {
        Ok(())
      } else {
        Err(feedback(&status).into())
      };
    }
    if status == "enroll-stage-passed" {
      stages += 1;
    }
    println!("{}", json!({"progress":feedback(&status), "stages":stages}));
  };
  let _: dbus::Result<()> = reader.method_call(DEVICE, stop, ());
  result
}

fn validate(action: &str, finger: &str, enrolled: &[String]) -> Result<()> {
  let name = finger
    .strip_prefix("left-")
    .or_else(|| finger.strip_prefix("right-"));
  if !matches!(
    name,
    Some("thumb" | "index-finger" | "middle-finger" | "ring-finger" | "little-finger")
  ) || !matches!(action, "enroll" | "verify" | "remove")
  {
    return Err("Invalid fingerprint request.".into());
  }
  if enrolled.iter().any(|f| f == finger) == (action == "enroll") {
    return Err("Fingerprint list changed. Refresh and retry.".into());
  }
  Ok(())
}

pub fn run(action: &str, payload: Value) -> Result<()> {
  // A private connection owns the claim. Exiting on cancellation releases it too.
  let bus = Connection::new_system()?;
  let timeout = Duration::from_secs(60);
  let manager = bus.with_proxy(SERVICE, "/net/reactivated/Fprint/Manager", timeout);
  let (path,): (Path<'static>,) = manager
    .method_call("net.reactivated.Fprint.Manager", "GetDefaultDevice", ())
    .map_err(explain)?;
  let reader = bus.with_proxy(SERVICE, path.clone(), timeout);
  let finger = payload["finger"].as_str().unwrap_or("");
  let before = list(&reader)?;
  if action != "read" {
    if payload["reader"] != path.to_string() {
      return Err("Reader changed. Refresh and retry.".into());
    }
    validate(action, finger, &before)?;
    reader
      .method_call::<(), _, _, _>(DEVICE, "Claim", ("",))
      .map_err(explain)?;
    validate(action, finger, &list(&reader)?)?;
    if action == "remove" {
      reader
        .method_call::<(), _, _, _>(DEVICE, "DeleteEnrolledFinger", (finger,))
        .map_err(explain)?;
    } else {
      scan(&reader, action == "enroll", finger)?;
    }
    let _: dbus::Result<()> = reader.method_call(DEVICE, "Release", ());
  }
  let fingers = if action == "read" {
    before
  } else {
    list(&reader)?
  };
  if action != "read" && fingers.iter().any(|f| f == finger) != (action != "remove") {
    return Err("Could not confirm the change. Refresh and retry.".into());
  }
  println!("{}", json!({"reader":path.to_string(),"fingers":fingers}));
  Ok(())
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn protects_existing_prints_and_rejects_wildcards() {
    let prints = ["left-thumb".to_string()];
    assert!(validate("enroll", "left-thumb", &prints).is_err());
    assert!(validate("remove", "any", &prints).is_err());
    assert!(validate("verify", "right-thumb", &prints).is_err());
    assert!(validate("remove", "left-thumb", &prints).is_ok());
    assert!(validate("enroll", "right-index-finger", &prints).is_ok());
  }
}

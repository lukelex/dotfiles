use super::{formats, transfer, Result, IMAGES, MIB, URI};
use rusqlite::{params, Connection, Transaction, TransactionBehavior};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
  fs,
  io::Write,
  path::{Path, PathBuf},
  time::Duration,
};

pub struct History {
  db: Connection,
  root: PathBuf,
  count: usize,
  pub budget: usize,
}

impl History {
  pub fn open(root: &Path) -> Result<Self> {
    let db = Connection::open(root.join("history.sqlite"))?;
    db.busy_timeout(Duration::from_secs(2))?;
    db.execute_batch(
      "PRAGMA auto_vacuum=FULL;
      PRAGMA secure_delete=ON;
      PRAGMA foreign_keys=ON;
      CREATE TABLE IF NOT EXISTS entries(
        key TEXT PRIMARY KEY, recent INTEGER NOT NULL, pinned INTEGER DEFAULT 0,
        size INTEGER NOT NULL, preview TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS payloads(
        key TEXT PRIMARY KEY REFERENCES entries ON DELETE CASCADE, mime TEXT, data BLOB);",
    )?;
    Ok(Self {
      db,
      root: root.into(),
      count: 100,
      budget: 128 * MIB,
    })
  }

  pub fn status(&self) -> Result<Value> {
    let mut stmt = self.db.prepare_cached(
      "SELECT count(*),coalesce(sum(size),0),
      coalesce(sum(pinned),0),coalesce(sum(size*pinned),0) FROM entries",
    )?;
    Ok(stmt.query_row([], |r| {
      let full = r.get::<_, usize>(2)? >= self.count || r.get::<_, usize>(3)? >= self.budget;
      Ok(json!({"count":r.get::<_,usize>(0)?,"size":r.get::<_,usize>(1)?,"full":full}))
    })?)
  }

  fn trim(tx: &Transaction, limit: usize, budget: usize) -> Result<Vec<String>> {
    let mut stmt =
      tx.prepare_cached("SELECT key,pinned,size FROM entries ORDER BY pinned DESC,recent DESC")?;
    let mut rows = stmt.query([])?;
    let (mut count, mut size) = (0, 0);
    let mut expired = Vec::new();
    while let Some(row) = rows.next()? {
      let len = row.get::<_, usize>(2)?;
      if !row.get::<_, bool>(1)? && (count >= limit || size + len > budget) {
        expired.push(row.get::<_, String>(0)?);
      } else {
        count += 1;
        size += len;
      }
    }
    for key in &expired {
      tx.execute("DELETE FROM entries WHERE key=?", [key])?;
    }
    Ok(expired)
  }

  fn cleanup(&self, expired: Vec<String>) {
    for key in expired {
      if key.len() == 64 && key.bytes().all(|b| b.is_ascii_hexdigit()) {
        let _ = fs::remove_file(self.root.join(format!("{key}.png")));
      }
    }
  }

  pub fn configure(&mut self, count: usize, mib: usize) -> Result<()> {
    if !(1..=500).contains(&count) || !(1..=1024).contains(&mib) {
      return Err("invalid limits".into());
    }
    let tx = self
      .db
      .transaction_with_behavior(TransactionBehavior::Immediate)?;
    Self::trim(&tx, count, mib * MIB)?;
    tx.commit()?;
    self.count = count;
    self.budget = mib * MIB;
    let mut live = self
      .db
      .prepare_cached("SELECT 1 FROM entries WHERE key=?")?;
    for entry in fs::read_dir(&self.root)? {
      let path = entry?.path();
      if path.extension().is_some_and(|s| s == "png")
        && !live.exists([path.file_stem().unwrap().to_string_lossy().as_ref()])?
      {
        fs::remove_file(path)?;
      }
    }
    Ok(())
  }

  pub fn put(&mut self, mime: &str, mut data: Vec<u8>, current: impl Fn() -> bool) -> Result<()> {
    if data.is_empty() || data.len() > self.budget {
      return Ok(());
    }
    let mut row = formats::describe(mime, &mut data)?;
    let key = format!(
      "{:x}",
      Sha256::new()
        .chain_update(mime)
        .chain_update([0])
        .chain_update(&data)
        .finalize()
    );
    let mut size = data.len();
    let mut thumbnail = None;
    if IMAGES.contains(&mime)
      && !self
        .db
        .prepare_cached("SELECT 1 FROM entries WHERE key=?")?
        .exists([&key])?
    {
      match transfer::thumbnail(mime, &data) {
        Ok(bytes) => {
          size += bytes.len();
          row["thumbnail"] = json!(formats::uri(&self.root.join(format!("{key}.png"))));
          thumbnail = Some(bytes);
        }
        Err(_) => row["symbol"] = json!("gallery-horizontal-end"),
      }
    }
    let tx = self
      .db
      .transaction_with_behavior(TransactionBehavior::Immediate)?;
    if !current() {
      return Ok(());
    }
    let inserted = tx
      .prepare_cached(
        "INSERT OR IGNORE INTO entries(key,recent,size,preview)
       VALUES(?,(SELECT coalesce(max(recent),0)+1 FROM entries),?,?)",
      )?
      .execute(params![key, size, serde_json::to_string(&row)?])?;
    if inserted == 0 {
      tx.prepare_cached(
        "UPDATE entries SET recent=(SELECT max(recent)+1 FROM entries) WHERE key=?",
      )?
      .execute([&key])?;
    } else {
      if let Some(bytes) = thumbnail {
        let mut tmp = tempfile::NamedTempFile::new_in(&self.root)?;
        tmp.write_all(&bytes)?;
        tmp.persist(self.root.join(format!("{key}.png")))?;
      }
      tx.prepare_cached("INSERT INTO payloads VALUES(?,?,?)")?
        .execute(params![key, mime, data])?;
    }
    let expired = Self::trim(&tx, self.count, self.budget)?;
    tx.commit()?;
    self.cleanup(expired);
    Ok(())
  }

  pub fn rows(&self) -> Result<Vec<Value>> {
    let mut stmt = self
      .db
      .prepare_cached("SELECT key,pinned,preview FROM entries ORDER BY pinned DESC,recent DESC")?;
    let mut rows = stmt.query([])?;
    let mut result = Vec::new();
    while let Some(row) = rows.next()? {
      let mut item: Value = serde_json::from_str(row.get_ref(2)?.as_str()?)?;
      let pinned = row.get::<_, bool>(1)?;
      let name = item["name"].as_str().ok_or("invalid preview")?;
      if pinned {
        item["name"] = json!(format!("★ {name}"));
      }
      item["key"] = Value::String(row.get(0)?);
      item["pinned"] = Value::Bool(pinned);
      result.push(item);
    }
    Ok(result)
  }

  pub fn change(&mut self, action: &str, key: &str) -> Result<()> {
    let tx = self
      .db
      .transaction_with_behavior(TransactionBehavior::Immediate)?;
    let expired = match action {
      "clear" => {
        let mut stmt = tx.prepare("DELETE FROM entries RETURNING key")?;
        let rows = stmt.query_map([], |row| row.get(0))?;
        rows.collect::<rusqlite::Result<_>>()?
      }
      "delete" if tx.execute("DELETE FROM entries WHERE key=?", [key])? == 1 => {
        vec![key.to_owned()]
      }
      "pin" | "unpin" => {
        if tx.execute(
          "UPDATE entries SET pinned=? WHERE key=?",
          params![action == "pin", key],
        )? != 1
        {
          return Err("missing entry".into());
        }
        Self::trim(&tx, self.count, self.budget)?
      }
      _ => return Err("invalid change".into()),
    };
    tx.commit()?;
    self.cleanup(expired);
    Ok(())
  }

  pub fn payload(&self, key: &str) -> Result<(String, Vec<u8>)> {
    let (mime, data): (String, Vec<u8>) =
      self
        .db
        .query_row("SELECT mime,data FROM payloads WHERE key=?", [key], |r| {
          Ok((r.get(0)?, r.get(1)?))
        })?;
    if mime == URI && !formats::files(&data)?.iter().all(|p| p.exists()) {
      return Err("missing file".into());
    }
    Ok((mime, data))
  }
}

#[cfg(test)]
mod tests {
  use super::*;
  use crate::clipboard::TEXT;

  #[test]
  fn pins_survive_byte_limits_and_clear_removes_payloads() -> Result<()> {
    let root = tempfile::tempdir()?;
    let mut store = History::open(root.path())?;
    store.configure(3, 1)?;
    store.put(TEXT, vec![b'a'; 700000], || true)?;
    let key = store.rows()?[0]["key"].as_str().unwrap().to_owned();
    store.change("pin", &key)?;
    store.put(TEXT, vec![b'b'; 700000], || true)?;
    assert_eq!(store.status()?["count"], 1);
    for c in b"123" {
      store.put(TEXT, vec![*c], || true)?;
    }
    let rows = store.rows()?;
    assert_eq!(rows[1]["name"], "3");
    assert_eq!(rows[2]["name"], "2");
    store.configure(1, 1)?;
    assert_eq!(store.status()?["full"], true);
    store.change("unpin", &key)?;
    store.put(TEXT, b"next".to_vec(), || true)?;
    assert!(store.payload(&key).is_err());
    store.change("clear", "")?;
    assert_eq!(
      store
        .db
        .query_row("SELECT count(*) FROM payloads", [], |row| row
          .get::<_, usize>(0))?,
      0
    );
    Ok(())
  }

  #[test]
  fn rejects_invalid_input_and_discards_obsolete_captures() -> Result<()> {
    let root = tempfile::tempdir()?;
    let mut store = History::open(root.path())?;
    for (count, mib) in [(0, 1), (501, 1), (1, 0), (1, 1025)] {
      assert!(store.configure(count, mib).is_err());
    }
    for data in [vec![0xff], vec![b'a', 0]] {
      assert!(store.put(TEXT, data, || true).is_err());
    }
    store.put(TEXT, b"obsolete".to_vec(), || false)?;
    assert!(store.rows()?.is_empty());
    Ok(())
  }
}

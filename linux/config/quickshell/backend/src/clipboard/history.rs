use super::{formats, Result, URI};
use rusqlite::{Connection, OpenFlags};
use serde_json::{json, Value};
use std::{path::Path, time::Duration};

pub(super) struct History(Connection);

impl History {
  pub fn open(root: &Path) -> Result<Self> {
    let db = Connection::open_with_flags(
      root.join("history.sqlite"),
      OpenFlags::SQLITE_OPEN_READ_ONLY,
    )?;
    db.busy_timeout(Duration::from_secs(2))?;
    Ok(Self(db))
  }

  pub fn rows(&self) -> Result<Vec<Value>> {
    let mut stmt = self
      .0
      .prepare("SELECT key,pinned,preview FROM entries ORDER BY pinned DESC,recent DESC")?;
    let mut rows = stmt.query([])?;
    let mut result = Vec::new();
    while let Some(row) = rows.next()? {
      let item: Value = serde_json::from_str(row.get_ref(2)?.as_str()?)?;
      let name = item["name"].as_str().ok_or("invalid preview")?;
      let label = if row.get::<_, bool>(1)? {
        format!("★ {name}")
      } else {
        name.to_owned()
      };
      result.push(json!({"key": row.get::<_, String>(0)?, "name": label}));
    }
    Ok(result)
  }

  pub fn payload(&self, key: &str) -> Result<(String, Vec<u8>)> {
    let (mime, data): (String, Vec<u8>) =
      self
        .0
        .query_row("SELECT mime,data FROM payloads WHERE key=?", [key], |r| {
          Ok((r.get(0)?, r.get(1)?))
        })?;
    if mime == URI && !formats::files(&data)?.iter().all(|p| p.exists()) {
      return Err("missing file".into());
    }
    Ok((mime, data))
  }
}

#[test]
fn reads_pickbolt_entries_without_creating_or_modifying_history() -> Result<()> {
  let root = tempfile::tempdir()?;
  assert!(History::open(root.path()).is_err());
  let path = root.path().join("history.sqlite");
  assert!(!path.exists());
  Connection::open(path)?.execute_batch(
    r#"CREATE TABLE entries(key, pinned, recent, preview);
       CREATE TABLE payloads(key, mime, data);
       INSERT INTO entries VALUES ('a',0,2,'{"name":"New"}'),('b',1,1,'{"name":"Pinned"}');
       INSERT INTO payloads VALUES ('b','text/plain',x'6162');"#,
  )?;
  let history = History::open(root.path())?;
  assert_eq!(history.rows()?[0], json!({"key":"b","name":"★ Pinned"}));
  assert_eq!(history.payload("b")?.1, b"ab");
  assert!(history.0.execute("DELETE FROM entries", []).is_err());
  Ok(())
}

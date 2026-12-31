//! `messages.db`: messages, their threads and their attachments, whose
//! files live in `$XDG_DATA_HOME/marathon/mms/<message id>/` (docs/MMS.md).

use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};

use phonenumber::{country, Mode};
use rusqlite::{params, Connection, OptionalExtension};
use zbus::Variant as Value;

pub type Row = HashMap<&'static str, Value<'static>>;

pub struct Message<'a> {
    pub sender: &'a str,
    pub recipient: &'a str,
    pub text: &'a str,
    pub timestamp: i64,
    pub outgoing: bool,
    /// `sending`, `sent`, `failed` or `received`.
    pub status: &'a str,
    pub mms_path: &'a str,
    /// The SIM's slot, 0 for not known.
    pub sim: i32,
}

pub struct Attachment {
    pub content_type: String,
    pub name: String,
    pub size: i64,
    pub path: PathBuf,
}

/// A text that waits for its time.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Later {
    pub id: i32,
    pub recipient: String,
    pub text: String,
    /// The SIM chosen for it, or 0.
    pub sim: i32,
    /// In milliseconds since 1970.
    pub at: i64,
}

pub struct Store {
    db: Connection,
    files: PathBuf,
    region: Option<country::Id>,
}

/// A thread's id: each number in E.164, read as dialled in `region`; a
/// short code as dialled; a named sender as given.
pub fn conversation_id(numbers: &str, region: Option<country::Id>) -> String {
    let one = |number: &str| {
        let number = number.trim();
        if number.chars().any(char::is_alphabetic) {
            return number.to_owned();
        }
        match phonenumber::parse(region, number) {
            Ok(n) if n.is_valid() => n.format().mode(Mode::E164).to_string(),
            _ => marathon_rt::daemon::dialable(number),
        }
    };
    numbers.split(',').map(one).collect::<Vec<_>>().join(",")
}

/// Numbers as people read them: grouped as libphonenumber groups them, in
/// the form given (international with a +, else national); anything not a
/// valid number as given.
pub fn display_number(numbers: &str, region: Option<country::Id>) -> String {
    let one = |number: &str| {
        let number = number.trim();
        if number.chars().any(char::is_alphabetic) {
            return number.to_owned();
        }
        let mode = if number.starts_with('+') {
            Mode::International
        } else {
            Mode::National
        };
        match phonenumber::parse(region, number) {
            Ok(n) if n.is_valid() => n.format().mode(mode).to_string(),
            _ => number.to_owned(),
        }
    };
    numbers.split(',').map(one).collect::<Vec<_>>().join(", ")
}

/// The path of what stands in a chat for a message not fetched yet.
fn waiting(mms_path: &str) -> String {
    format!("waiting:{mms_path}")
}

impl Store {
    pub fn open(db: &Path, files: PathBuf) -> rusqlite::Result<Self> {
        if let Some(dir) = db.parent() {
            fs::create_dir_all(dir).ok();
        }
        let store = Self {
            db: Connection::open(db)?,
            files,
            region: None,
        };
        store.migrate()?;
        Ok(store)
    }

    fn migrate(&self) -> rusqlite::Result<()> {
        self.db.execute_batch(
            "PRAGMA journal_mode = WAL;
             CREATE TABLE IF NOT EXISTS messages (id INTEGER PRIMARY KEY AUTOINCREMENT,
                 conversationId TEXT NOT NULL, sender TEXT NOT NULL, recipient TEXT NOT NULL,
                 text TEXT NOT NULL, timestamp INTEGER NOT NULL, isRead INTEGER DEFAULT 0,
                 isOutgoing INTEGER DEFAULT 0);
             CREATE INDEX IF NOT EXISTS idx_conversation ON messages(conversationId);
             CREATE INDEX IF NOT EXISTS idx_timestamp ON messages(timestamp);",
        )?;
        let columns: Vec<String> = self
            .db
            .prepare("PRAGMA table_info(messages)")?
            .query_map([], |row| row.get(1))?
            .collect::<rusqlite::Result<_>>()?;
        for column in ["status", "participants", "mmsPath"] {
            if !columns.iter().any(|c| c == column) {
                self.db.execute(
                    &format!("ALTER TABLE messages ADD COLUMN {column} TEXT NOT NULL DEFAULT ''"),
                    [],
                )?;
            }
        }
        if !columns.iter().any(|c| c == "sim") {
            self.db.execute(
                "ALTER TABLE messages ADD COLUMN sim INTEGER NOT NULL DEFAULT 0",
                [],
            )?;
        }
        self.db.execute_batch(
            "UPDATE messages SET status = CASE WHEN isOutgoing = 1 THEN 'sent' ELSE 'received' END
                 WHERE status = '';
             CREATE TABLE IF NOT EXISTS attachments (id INTEGER PRIMARY KEY AUTOINCREMENT,
                 messageId INTEGER NOT NULL, contentType TEXT NOT NULL, name TEXT NOT NULL,
                 size INTEGER NOT NULL, path TEXT NOT NULL);
             CREATE INDEX IF NOT EXISTS idx_attachment_message ON attachments(messageId);
             CREATE TABLE IF NOT EXISTS notices (mmsPath TEXT PRIMARY KEY, sim INTEGER NOT NULL,
                 data BLOB NOT NULL);",
        )
    }

    pub fn conversation_id(&self, number: &str) -> String {
        conversation_id(number, self.region)
    }

    pub fn display_number(&self, number: &str) -> String {
        display_number(number, self.region)
    }

    /// The SIM's country, once the modem has said.
    pub fn region(&self) -> Option<country::Id> {
        self.region
    }

    /// Reads national numbers as dialled in `region` from now on, and
    /// rekeys the threads not yet keyed in E.164, merging those it had split.
    pub fn set_region(&mut self, region: country::Id) -> rusqlite::Result<bool> {
        if self.region == Some(region) {
            return Ok(false);
        }
        let tx = self.db.transaction()?;
        let threads: Vec<(String, String)> = tx
            .prepare(
                "SELECT DISTINCT conversationId,
                     CASE WHEN isOutgoing = 1 THEN recipient ELSE sender END
                 FROM messages WHERE conversationId NOT LIKE '+%'",
            )?
            .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?
            .collect::<rusqlite::Result<_>>()?;
        let mut changed = false;
        for (old, number) in threads {
            let new = conversation_id(&number, Some(region));
            if new != old {
                changed = true;
                tx.execute(
                    "UPDATE messages SET conversationId = ? WHERE conversationId = ?
                         AND CASE WHEN isOutgoing = 1 THEN recipient ELSE sender END = ?",
                    params![new, old, number],
                )?;
            }
        }
        tx.commit()?;
        self.region = Some(region);
        Ok(changed)
    }

    /// The threads, newest first.
    pub fn conversations(&self) -> rusqlite::Result<Vec<Row>> {
        let mut query = self.db.prepare(
            "SELECT conversationId, text, recipient,
                    MAX(CASE WHEN status = 'later' THEN 0 ELSE timestamp END) AS last,
                    SUM(isRead = 0 AND isOutgoing = 0),
                    (SELECT sim FROM messages AS s WHERE s.conversationId = messages.conversationId
                         AND s.sim > 0 AND s.status != 'later'
                     ORDER BY s.timestamp DESC LIMIT 1)
             FROM messages GROUP BY conversationId ORDER BY last DESC",
        )?;
        let rows = query.query_map([], |row| {
            let id: String = row.get(0)?;
            let recipient: String = row.get(2)?;
            let number = if recipient == "me" || recipient.is_empty() {
                id.clone()
            } else {
                recipient
            };
            Ok(Row::from([
                ("id", Value::from(id)),
                ("contactName", Value::from("")),
                (
                    "displayNumber",
                    Value::from(display_number(&number, self.region)),
                ),
                ("contactNumber", Value::from(number)),
                ("lastMessage", Value::from(row.get::<_, String>(1)?)),
                (
                    "lastTimestamp",
                    // Of a chat with nothing but texts to come: now.
                    Value::from(match row.get::<_, i64>(3)? {
                        0 => crate::now_ms(),
                        last => last,
                    }),
                ),
                ("unreadCount", Value::from(row.get::<_, i32>(4)?)),
                (
                    "sim",
                    Value::from(row.get::<_, Option<i32>>(5)?.unwrap_or(0)),
                ),
            ]))
        })?;
        rows.collect()
    }

    pub fn messages(&self, conversation: &str) -> rusqlite::Result<Vec<Row>> {
        let mut query = self.db.prepare(
            "SELECT id, conversationId, sender, recipient, text, timestamp, isRead, isOutgoing, status,
                    sim
             FROM messages WHERE conversationId = ? ORDER BY timestamp ASC",
        )?;
        let rows = query.query_map([conversation], |row| {
            let id: i32 = row.get(0)?;
            Ok((
                id,
                Row::from([
                    ("id", Value::from(id)),
                    ("conversationId", Value::from(row.get::<_, String>(1)?)),
                    ("sender", Value::from(row.get::<_, String>(2)?)),
                    ("recipient", Value::from(row.get::<_, String>(3)?)),
                    ("text", Value::from(row.get::<_, String>(4)?)),
                    ("timestamp", Value::from(row.get::<_, i64>(5)?)),
                    ("isRead", Value::from(row.get::<_, bool>(6)?)),
                    ("isOutgoing", Value::from(row.get::<_, bool>(7)?)),
                    ("status", Value::from(row.get::<_, String>(8)?)),
                    ("sim", Value::from(row.get::<_, i32>(9)?)),
                ]),
            ))
        })?;
        let mut attachments = self.db.prepare(
            "SELECT id, contentType, name, size FROM attachments WHERE messageId = ? ORDER BY id",
        )?;
        rows.map(|row| {
            let (id, mut message) = row?;
            let list: Vec<Value> = attachments
                .query_map([id], |a| {
                    Ok(Value::from(Row::from([
                        ("id", Value::from(a.get::<_, i32>(0)?)),
                        ("contentType", Value::from(a.get::<_, String>(1)?)),
                        ("name", Value::from(a.get::<_, String>(2)?)),
                        ("size", Value::from(a.get::<_, i64>(3)?)),
                    ])))
                })?
                .collect::<rusqlite::Result<_>>()?;
            message.insert("attachments", Value::from(list));
            Ok(message)
        })
        .collect()
    }

    pub fn insert(&self, m: &Message) -> rusqlite::Result<i32> {
        let thread = if m.outgoing { m.recipient } else { m.sender };
        self.db.execute(
            "INSERT INTO messages (conversationId, sender, recipient, text, timestamp, isRead,
                 isOutgoing, status, mmsPath, sim) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            params![
                self.conversation_id(thread),
                m.sender,
                m.recipient,
                m.text,
                m.timestamp,
                m.outgoing,
                m.outgoing,
                m.status,
                m.mms_path,
                m.sim
            ],
        )?;
        Ok(i32::try_from(self.db.last_insert_rowid()).unwrap_or(i32::MAX))
    }

    /// The SIM of the last message with this person.
    pub fn last_sim(&self, number: &str) -> rusqlite::Result<Option<i32>> {
        self.db
            .query_row(
                "SELECT sim FROM messages WHERE conversationId = ? AND sim > 0
                     AND status != 'later'
                 ORDER BY timestamp DESC LIMIT 1",
                [self.conversation_id(number)],
                |row| row.get(0),
            )
            .optional()
    }

    /// An incoming message already stored, as `ModemManager` lists a text
    /// until it is deleted.
    pub fn has(&self, sender: &str, timestamp: i64, text: &str) -> rusqlite::Result<bool> {
        self.db
            .query_row(
                "SELECT 1 FROM messages WHERE sender = ? AND timestamp = ? AND text = ?",
                params![sender, timestamp, text],
                |_| Ok(()),
            )
            .optional()
            .map(|found| found.is_some())
    }

    /// The texts that go at a later time, their `timestamp`, soonest first.
    pub fn later(&self) -> rusqlite::Result<Vec<Later>> {
        self.db
            .prepare(
                "SELECT id, recipient, text, sim, timestamp FROM messages
                 WHERE status = 'later' ORDER BY timestamp",
            )?
            .query_map([], |row| {
                Ok(Later {
                    id: row.get(0)?,
                    recipient: row.get(1)?,
                    text: row.get(2)?,
                    sim: row.get(3)?,
                    at: row.get(4)?,
                })
            })?
            .collect()
    }

    /// Makes a text that waits one that failed now, until it is known to have
    /// gone: whether it still waited.
    pub fn take_later(&self, id: i32, now: i64) -> rusqlite::Result<bool> {
        self.db
            .execute(
                "UPDATE messages SET status = 'failed', timestamp = ?
                     WHERE id = ? AND status = 'later'",
                params![now, id],
            )
            .map(|n| n > 0)
    }

    /// `take_later` undone: it could not go yet.
    pub fn wait_again(&self, id: i32, at: i64) -> rusqlite::Result<bool> {
        self.db
            .execute(
                "UPDATE messages SET status = 'later', timestamp = ? WHERE id = ?",
                params![at, id],
            )
            .map(|n| n > 0)
    }

    pub fn set_status(&self, id: i32, status: &str) -> rusqlite::Result<bool> {
        self.db
            .execute(
                "UPDATE messages SET status = ? WHERE id = ?",
                params![status, id],
            )
            .map(|n| n > 0)
    }

    pub fn set_mms_path(&self, id: i32, path: &str) -> rusqlite::Result<usize> {
        self.db.execute(
            "UPDATE messages SET mmsPath = ? WHERE id = ?",
            params![path, id],
        )
    }

    pub fn sent_as(&self, mms_path: &str) -> rusqlite::Result<Option<i32>> {
        self.db
            .query_row(
                "SELECT id FROM messages WHERE mmsPath = ? AND isOutgoing = 1",
                [mms_path],
                |row| row.get(0),
            )
            .optional()
    }

    /// Whether a message with this path of mmsd-tng's or `picture`'s is kept.
    pub fn has_mms(&self, mms_path: &str) -> rusqlite::Result<bool> {
        self.db.query_row(
            "SELECT EXISTS (SELECT 1 FROM messages WHERE mmsPath = ?)",
            [mms_path],
            |row| row.get(0),
        )
    }

    /// Keeps the notice of a picture message that waits at the carrier, and
    /// shows it in its chat until `forget_notice`; whether it is a new one.
    pub fn keep_notice(
        &self,
        mms_path: &str,
        sender: &str,
        timestamp: i64,
        sim: i32,
        data: &[u8],
    ) -> rusqlite::Result<bool> {
        let both = self.db.unchecked_transaction()?;
        let new = !self.has_mms(mms_path)?
            && self.db.execute(
                "INSERT OR IGNORE INTO notices (mmsPath, sim, data) VALUES (?, ?, ?)",
                params![mms_path, sim, data],
            )? > 0;
        if new {
            self.insert(&Message {
                sender,
                recipient: "me",
                text: "",
                timestamp,
                outgoing: false,
                status: "waiting",
                mms_path: &waiting(mms_path),
                sim,
            })?;
        }
        both.commit()?;
        Ok(new)
    }

    /// The notices kept: each one's path, SIM and data.
    pub fn notices(&self) -> rusqlite::Result<Vec<(String, i32, Vec<u8>)>> {
        self.db
            .prepare("SELECT mmsPath, sim, data FROM notices ORDER BY rowid")?
            .query_map([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)))?
            .collect()
    }

    pub fn forget_notice(&self, mms_path: &str) -> rusqlite::Result<()> {
        let both = self.db.unchecked_transaction()?;
        self.db
            .execute("DELETE FROM notices WHERE mmsPath = ?", [mms_path])?;
        self.db.execute(
            "DELETE FROM messages WHERE mmsPath = ?",
            [waiting(mms_path)],
        )?;
        both.commit()
    }

    /// mmsd-tng's paths of the messages still on their way out.
    pub fn sending_mms(&self) -> rusqlite::Result<Vec<String>> {
        self.db
            .prepare("SELECT mmsPath FROM messages WHERE status = 'sending' AND mmsPath != ''")?
            .query_map([], |row| row.get(0))?
            .collect()
    }

    pub fn mark_read(&self, conversation: &str) -> rusqlite::Result<usize> {
        self.db.execute(
            "UPDATE messages SET isRead = 1 WHERE conversationId = ?",
            [conversation],
        )
    }

    pub fn delete_message(&self, id: i32) -> rusqlite::Result<bool> {
        self.remove_attachments("id", &id)?;
        Ok(self.db.execute("DELETE FROM messages WHERE id = ?", [id])? > 0)
    }

    pub fn delete_conversation(&self, conversation: &str) -> rusqlite::Result<usize> {
        self.remove_attachments("conversationId", &conversation)?;
        self.db.execute(
            "DELETE FROM messages WHERE conversationId = ?",
            [conversation],
        )
    }

    fn remove_attachments(
        &self,
        column: &str,
        value: &dyn rusqlite::ToSql,
    ) -> rusqlite::Result<()> {
        let ids: Vec<i32> = self
            .db
            .prepare(&format!("SELECT id FROM messages WHERE {column} = ?"))?
            .query_map([value], |row| row.get(0))?
            .collect::<rusqlite::Result<_>>()?;
        for id in ids {
            fs::remove_dir_all(self.files.join(id.to_string())).ok();
            self.db
                .execute("DELETE FROM attachments WHERE messageId = ?", [id])?;
        }
        Ok(())
    }

    /// Stores `data` as an attachment of `message`; `name` is reduced to a
    /// file name.
    pub fn add_attachment(
        &self,
        message: i32,
        content_type: &str,
        name: &str,
        data: &[u8],
    ) -> Option<i32> {
        let file = match Path::new(name).file_name().and_then(|n| n.to_str()) {
            Some(file) if file != "." && file != ".." => file.to_owned(),
            _ => "attachment".to_owned(),
        };
        let dir = self.files.join(message.to_string());
        fs::create_dir_all(&dir).ok()?;
        let mut path = dir.join(&file);
        for n in 2.. {
            if !path.exists() {
                break;
            }
            path = dir.join(format!("{n}-{file}"));
        }
        fs::write(&path, data).ok()?;
        let size = i64::try_from(data.len()).ok()?;
        let stored = self.db.execute(
            "INSERT INTO attachments (messageId, contentType, name, size, path) VALUES (?, ?, ?, ?, ?)",
            params![message, content_type, file, size, path.to_string_lossy()],
        );
        if stored.is_err() {
            fs::remove_file(&path).ok();
            return None;
        }
        i32::try_from(self.db.last_insert_rowid()).ok()
    }

    pub fn attachment(&self, id: i32) -> rusqlite::Result<Option<Attachment>> {
        self.db
            .query_row(
                "SELECT contentType, name, size, path FROM attachments WHERE id = ?",
                [id],
                |row| {
                    Ok(Attachment {
                        content_type: row.get(0)?,
                        name: row.get(1)?,
                        size: row.get(2)?,
                        path: PathBuf::from(row.get::<_, String>(3)?),
                    })
                },
            )
            .optional()
    }

    /// The attachment's file is now a JPEG of `size` bytes.
    pub fn became_jpeg(&self, id: i32, name: &str, size: i64) -> rusqlite::Result<bool> {
        let stem = Path::new(name)
            .file_stem()
            .map_or_else(|| "attachment".into(), |s| s.to_string_lossy());
        self.db
            .execute("UPDATE attachments SET contentType = 'image/jpeg', name = ?, size = ? WHERE id = ?", params![format!("{stem}.jpg"), size, id])
            .map(|n| n > 0)
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    fn store(dir: &Path) -> Store {
        Store::open(&dir.join("messages.db"), dir.join("mms")).unwrap()
    }

    fn received<'a>(sender: &'a str, text: &'a str, timestamp: i64) -> Message<'a> {
        Message {
            sender,
            recipient: "me",
            text,
            timestamp,
            outgoing: false,
            status: "received",
            mms_path: "",
            sim: 1,
        }
    }

    fn text(row: &Row, key: &str) -> String {
        String::try_from(row[key].try_clone().unwrap()).unwrap()
    }

    #[test]
    fn a_picture_message_shows_as_waiting_until_it_is_fetched() {
        let dir = tempfile::tempdir().unwrap();
        let s = store(dir.path());
        assert!(s
            .keep_notice("sim2:T1", "+15555550100", 5, 2, b"told")
            .unwrap());
        // The carrier tells of it again.
        assert!(!s
            .keep_notice("sim2:T1", "+15555550100", 9, 2, b"told")
            .unwrap());
        drop(s);
        let s = store(dir.path());
        assert_eq!(
            s.notices().unwrap(),
            [("sim2:T1".to_owned(), 2, b"told".to_vec())]
        );
        let chat = s.conversation_id("+15555550100");
        let shown = s.messages(&chat).unwrap();
        assert_eq!(shown.len(), 1);
        assert_eq!(text(&shown[0], "status"), "waiting");
        assert!(!s.has_mms("sim2:T1").unwrap());

        let mut fetched = received("+15555550100", "look", 20);
        fetched.mms_path = "sim2:T1";
        s.insert(&fetched).unwrap();
        s.forget_notice("sim2:T1").unwrap();
        assert_eq!(s.notices().unwrap().len(), 0);
        let shown = s.messages(&chat).unwrap();
        assert_eq!(shown.len(), 1);
        assert_eq!(text(&shown[0], "text"), "look");
        // Nor is it waited for again.
        assert!(!s
            .keep_notice("sim2:T1", "+15555550100", 30, 2, b"told")
            .unwrap());
    }

    #[test]
    fn a_text_waits_for_its_time_behind_the_chat() {
        let dir = tempfile::tempdir().unwrap();
        let s = store(dir.path());
        s.insert(&received("+15550001", "Lunch?", 5)).unwrap();
        let later = |text, timestamp| Message {
            sender: "me",
            recipient: "+15550001",
            outgoing: true,
            status: "later",
            sim: 2,
            ..received("me", text, timestamp)
        };
        let second = s.insert(&later("Happy new year", 9_000)).unwrap();
        let first = s.insert(&later("Good night", 8_000)).unwrap();
        let waiting = s.later().unwrap();
        assert_eq!(
            waiting.iter().map(|l| (l.id, l.at)).collect::<Vec<_>>(),
            [(first, 8_000), (second, 9_000)]
        );
        // The chat stands where its last message put it.
        assert_eq!(
            text(&s.conversations().unwrap()[0], "lastMessage"),
            "Lunch?"
        );
        assert_eq!(s.last_sim("+15550001").unwrap(), Some(1));
        assert!(s.take_later(first, 8_001).unwrap());
        assert!(!s.take_later(first, 8_002).unwrap());
        assert_eq!(s.later().unwrap().len(), 1);
    }

    #[test]
    fn deleting_a_message_leaves_the_rest_of_its_thread() {
        let dir = tempfile::tempdir().unwrap();
        let s = store(dir.path());
        let first = s.insert(&received("+15550001", "first", 1)).unwrap();
        s.insert(&received("+15550001", "second", 2)).unwrap();
        assert!(s.delete_message(first).unwrap());
        let left = s.messages("+15550001").unwrap();
        assert_eq!(left.len(), 1);
        assert_eq!(text(&left[0], "text"), "second");
        assert_eq!(
            text(&s.conversations().unwrap()[0], "lastMessage"),
            "second"
        );
        assert!(!s.delete_message(999_999).unwrap());
    }

    #[test]
    fn an_answer_goes_out_by_the_sim_that_was_written_to() {
        let dir = tempfile::tempdir().unwrap();
        let s = store(dir.path());
        assert_eq!(s.last_sim("+15550001").unwrap(), None);
        for (sim, timestamp) in [(2, 5), (1, 4), (0, 6)] {
            let m = Message {
                sim,
                ..received("+15550001", "hello", timestamp)
            };
            s.insert(&m).unwrap();
        }
        assert_eq!(s.last_sim("+15550001").unwrap(), Some(2));
        let picture = Message {
            mms_path: "/picture",
            ..sent("+15550001", "", 7)
        };
        s.insert(&picture).unwrap();
        // A picture counts as a text does.
        assert_eq!(s.last_sim("+15550001").unwrap(), Some(1));
        assert_eq!(s.last_sim("+15550002").unwrap(), None);
        let row = &s.messages("+15550001").unwrap()[1];
        assert_eq!(i32::try_from(&row["sim"]).unwrap(), 2);
    }

    fn sent<'a>(recipient: &'a str, text: &'a str, timestamp: i64) -> Message<'a> {
        Message {
            sender: "me",
            recipient,
            text,
            timestamp,
            outgoing: true,
            status: "sent",
            mms_path: "",
            sim: 1,
        }
    }

    #[test]
    fn numbers_key_their_thread_in_e164() {
        let ie = Some(country::Id::IE);
        assert_eq!(conversation_id("087 123 4567", ie), "+353871234567");
        assert_eq!(conversation_id("+353871234567", None), "+353871234567");
        assert_eq!(conversation_id("0871234567", None), "0871234567");
        assert_eq!(conversation_id("50123", ie), "50123");
        assert_eq!(conversation_id("Vodafone", ie), "Vodafone");
        assert_eq!(
            conversation_id("0871234567,+447700900123", ie),
            "+353871234567,+447700900123"
        );
    }

    #[test]
    fn numbers_read_as_libphonenumber_groups_them() {
        let ie = Some(country::Id::IE);
        assert_eq!(display_number("+353834700345", ie), "+353 83 470 0345");
        assert_eq!(display_number("+353834700345", None), "+353 83 470 0345");
        assert_eq!(display_number("0834700345", ie), "083 470 0345");
        assert_eq!(display_number("+14155550142", ie), "+1 415-555-0142");
        assert_eq!(display_number("50123", ie), "50123");
        assert_eq!(display_number("*21#", ie), "*21#");
        assert_eq!(display_number("Vodafone", ie), "Vodafone");
        assert_eq!(
            display_number("+353834700345,+447911123456", ie),
            "+353 83 470 0345, +44 7911 123456"
        );
    }

    #[test]
    fn a_reply_in_international_form_joins_the_national_thread() {
        let dir = tempfile::tempdir().unwrap();
        let mut s = store(dir.path());
        s.insert(&sent("0871234567", "before", 1)).unwrap();
        s.insert(&received("+353871234567", "split", 2)).unwrap();
        s.insert(&received("Vodafone", "offer", 3)).unwrap();
        assert_eq!(s.conversations().unwrap().len(), 3);

        assert!(s.set_region(country::Id::IE).unwrap());
        assert!(!s.set_region(country::Id::IE).unwrap());
        s.insert(&sent("087 123 4567", "after", 4)).unwrap();
        let threads = s.conversations().unwrap();
        assert_eq!(threads.len(), 2);
        assert_eq!(s.messages("+353871234567").unwrap().len(), 3);
        assert_eq!(s.messages("Vodafone").unwrap().len(), 1);
        assert_eq!(s.conversation_id("0871234567"), "+353871234567");

        assert!(!s.set_region(country::Id::GB).unwrap());
        assert_eq!(s.messages("+353871234567").unwrap().len(), 3);
    }

    #[test]
    fn deleting_the_last_message_drops_the_thread() {
        let dir = tempfile::tempdir().unwrap();
        let s = store(dir.path());
        let id = s.insert(&received("+15550002", "only", 1)).unwrap();
        assert!(s.delete_message(id).unwrap());
        assert_eq!(s.conversations().unwrap().len(), 0);
    }

    #[test]
    fn a_database_from_before_mms_is_migrated() {
        let dir = tempfile::tempdir().unwrap();
        let old = Connection::open(dir.path().join("messages.db")).unwrap();
        old.execute_batch(
            "CREATE TABLE messages (id INTEGER PRIMARY KEY AUTOINCREMENT, conversationId TEXT NOT NULL,
                 sender TEXT NOT NULL, recipient TEXT NOT NULL, text TEXT NOT NULL,
                 timestamp INTEGER NOT NULL, isRead INTEGER DEFAULT 0, isOutgoing INTEGER DEFAULT 0);
             INSERT INTO messages (conversationId, sender, recipient, text, timestamp, isRead, isOutgoing)
                 VALUES ('+1555', '+1555', 'me', 'in', 1, 0, 0), ('+1555', 'me', '+1555', 'out', 2, 1, 1);",
        )
        .unwrap();
        drop(old);
        let messages = store(dir.path()).messages("+1555").unwrap();
        assert_eq!(text(&messages[0], "status"), "received");
        assert_eq!(text(&messages[1], "status"), "sent");
    }

    #[test]
    fn an_attachment_goes_with_its_message() {
        let dir = tempfile::tempdir().unwrap();
        let s = store(dir.path());
        let id = s.insert(&received("+15550003", "", 1)).unwrap();
        let attachment = s
            .add_attachment(id, "image/png", "../../beach.png", b"\x89PNG data")
            .unwrap();
        let stored = s.attachment(attachment).unwrap().unwrap();
        assert_eq!(stored.name, "beach.png");
        assert_eq!(stored.size, 9);
        assert!(stored.path.starts_with(dir.path().join("mms")));
        assert_eq!(fs::read(&stored.path).unwrap(), b"\x89PNG data");
        assert!(s.delete_message(id).unwrap());
        assert!(!stored.path.exists());
        assert!(s.attachment(attachment).unwrap().is_none());
    }

    #[test]
    fn audited_operations_propagate_database_errors() {
        let dir = tempfile::tempdir().unwrap();
        let s = store(dir.path());
        assert!(!s.has("+15550004", 1, "missing").unwrap());
        assert!(!s.set_status(999_999, "sent").unwrap());
        assert!(s.sent_as("/missing").unwrap().is_none());
        assert!(s.attachment(999_999).unwrap().is_none());
        assert!(!s.became_jpeg(999_999, "missing.png", 1).unwrap());

        s.db.execute_batch("DROP TABLE messages; DROP TABLE attachments;")
            .unwrap();
        assert!(s.has("+15550004", 1, "missing").is_err());
        assert!(s.set_status(999_999, "sent").is_err());
        assert!(s.sent_as("/missing").is_err());
        assert!(s.attachment(999_999).is_err());
        assert!(s.became_jpeg(999_999, "missing.png", 1).is_err());
    }
}

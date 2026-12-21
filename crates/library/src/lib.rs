//! Durable local history and ordered bookmarks. See the crate README for integration.
use contracts::services::History;
use contracts::{LoadId, PageKey, TabId, Visit};
use rusqlite::{params, Connection, OpenFlags};
use serde_json::Value;
use std::{
    path::Path,
    time::{SystemTime, UNIX_EPOCH},
};
use url::Url;

pub mod api;
mod html;
mod manage;
pub use html::parse_bookmarks_html;
pub use manage::{
    normalize_url, BookmarkMatch, DeletedBookmarks, HistoryEntry, ImportOptions, ImportReport,
    ImportTarget,
};

pub type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
pub struct Library {
    db: Connection,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Bookmark {
    pub id: i64,
    pub title: String,
    pub url: Option<String>,
    pub children: Vec<Bookmark>,
}
#[derive(Debug, Clone)]
pub struct ImportedVisit {
    pub source_id: String,
    pub url: String,
    pub title: String,
    pub time_us: i64,
}
#[derive(Debug, Default)]
pub struct Preview {
    pub bookmarks: Vec<ImportNode>,
    pub visits: Vec<ImportedVisit>,
    pub warnings: Vec<String>,
}
#[derive(Debug, Clone)]
pub struct ImportNode {
    pub source_id: String,
    pub title: String,
    pub url: Option<String>,
    pub children: Vec<ImportNode>,
}
fn host(url: &str) -> String {
    Url::parse(url)
        .ok()
        .and_then(|u| u.host_str().map(|s| s.to_ascii_lowercase()))
        .unwrap_or_default()
}
fn supported(url: &str) -> bool {
    Url::parse(url).is_ok_and(|u| matches!(u.scheme(), "http" | "https" | "file"))
}
impl Library {
    pub fn open(path: impl AsRef<Path>) -> Result<Self> {
        let db = Connection::open(path)?;
        db.execute_batch(
            "PRAGMA foreign_keys=ON; PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL;
        CREATE TABLE IF NOT EXISTS visits (
          id INTEGER PRIMARY KEY, event TEXT UNIQUE NOT NULL, tab TEXT NOT NULL, load TEXT NOT NULL,
          url TEXT NOT NULL, title TEXT NOT NULL, host TEXT NOT NULL, time_us INTEGER NOT NULL);
        CREATE INDEX IF NOT EXISTS visits_host ON visits(host);
        CREATE INDEX IF NOT EXISTS visits_time ON visits(time_us);
        CREATE TABLE IF NOT EXISTS bookmarks (
          id INTEGER PRIMARY KEY, parent INTEGER REFERENCES bookmarks(id) ON DELETE CASCADE,
          position INTEGER NOT NULL, title TEXT NOT NULL, url TEXT, source TEXT UNIQUE);
        CREATE TABLE IF NOT EXISTS bookmark_tombstones (
          source TEXT PRIMARY KEY, deleted_us INTEGER NOT NULL);
        ",
        )?;
        Ok(Self { db })
    }
    pub fn record_at(&mut self, visit: &Visit, time_us: i64) -> Result<()> {
        let event =
            serde_json::to_string(&("at", visit.key.tab.0, visit.key.load.0, &visit.url, time_us))?;
        self.insert_event(visit, time_us, &event)
    }

    /// Record a navigation using a host-generated durable ID. Reusing the ID
    /// replays the same event, including after a database reopen.
    pub fn record_event(&mut self, event_id: &str, visit: &Visit, time_us: i64) -> Result<()> {
        if event_id.is_empty() {
            return Err("Empty navigation ID".into());
        }
        let event = serde_json::to_string(&("navigation", event_id))?;
        self.insert_event(visit, time_us, &event)
    }

    fn insert_event(&mut self, visit: &Visit, time_us: i64, event: &str) -> Result<()> {
        self.db.execute("INSERT OR IGNORE INTO visits(event,tab,load,url,title,host,time_us) VALUES(?,?,?,?,?,?,?)",
            params![event, visit.key.tab.0.to_string(), visit.key.load.0.to_string(), visit.url, visit.title, host(&visit.url), time_us])?;
        Ok(())
    }
    pub fn delete_site(&mut self, site: &str) -> Result<usize> {
        let site = site.trim().trim_end_matches('.').to_ascii_lowercase();
        if site.is_empty() {
            return Ok(0);
        }
        Ok(self.db.execute(
            "DELETE FROM visits WHERE host=?1 OR substr(host, -(length(?1)+1))='.' || ?1",
            [site],
        )?)
    }
    /// Half-open interval in Unix microseconds.
    pub fn delete_range(&mut self, start: i64, end: i64) -> Result<usize> {
        Ok(self.db.execute(
            "DELETE FROM visits WHERE time_us >= ? AND time_us < ?",
            params![start, end],
        )?)
    }
    pub fn add_bookmark(
        &mut self,
        parent: Option<i64>,
        title: &str,
        url: Option<&str>,
    ) -> Result<i64> {
        if let Some(url) = url {
            if !supported(url) {
                return Err("unsupported bookmark URL".into());
            }
        }
        if let Some(p) = parent {
            let folder: bool =
                self.db
                    .query_row("SELECT url IS NULL FROM bookmarks WHERE id=?", [p], |r| {
                        r.get(0)
                    })?;
            if !folder {
                return Err("parent is not a folder".into());
            }
        }
        let pos: i64 = self.db.query_row(
            "SELECT coalesce(max(position)+1,0) FROM bookmarks WHERE parent IS ? ",
            [parent],
            |r| r.get(0),
        )?;
        self.db.execute(
            "INSERT INTO bookmarks(parent,position,title,url) VALUES(?,?,?,?)",
            params![parent, pos, title, url],
        )?;
        Ok(self.db.last_insert_rowid())
    }
    /// Set the complete order of the immediate children of a folder.
    pub fn reorder(&mut self, parent: Option<i64>, ids: &[i64]) -> Result<()> {
        let tx = self.db.transaction()?;
        let existing: Vec<i64> = {
            let mut stmt = tx.prepare("SELECT id FROM bookmarks WHERE parent IS ? ORDER BY id")?;
            let rows = stmt.query_map([parent], |r| r.get(0))?;
            rows.collect::<rusqlite::Result<_>>()?
        };
        let mut supplied = ids.to_vec();
        supplied.sort_unstable();
        if supplied != existing {
            return Err("Order must contain each child exactly once".into());
        }
        for (position, id) in ids.iter().enumerate() {
            tx.execute(
                "UPDATE bookmarks SET position=? WHERE id=?",
                params![position as i64, id],
            )?;
        }
        tx.commit()?;
        Ok(())
    }
    /// Delete a subtree. Use `remove_bookmark` to keep an undo snapshot.
    pub fn delete_bookmark(&mut self, id: i64) -> Result<usize> {
        Ok(self.remove_bookmark(id)?.map_or(0, |_| 1))
    }
    pub fn bookmarks(&self) -> Result<Vec<Bookmark>> {
        self.children(None)
    }
    fn children(&self, parent: Option<i64>) -> Result<Vec<Bookmark>> {
        let mut stmt = self
            .db
            .prepare("SELECT id,title,url FROM bookmarks WHERE parent IS ? ORDER BY position,id")?;
        let rows = stmt.query_map([parent], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, Option<String>>(2)?,
            ))
        })?;
        let mut out = Vec::new();
        for row in rows {
            let (id, title, url) = row?;
            let children = if url.is_none() {
                self.children(Some(id))?
            } else {
                vec![]
            };
            out.push(Bookmark {
                id,
                title,
                url,
                children,
            });
        }
        Ok(out)
    }
    /// Import a preview atomically at the top level, keeping duplicates and
    /// skipping deleted imports. Source namespace must remain stable across retries.
    pub fn import(&mut self, source: &str, preview: &Preview) -> Result<()> {
        self.import_with(source, preview, &ImportOptions::default())?;
        Ok(())
    }
}
impl History for Library {
    type Error = Box<dyn std::error::Error>;
    fn record_visit(&mut self, visit: &Visit) -> Result<()> {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)?
            .as_micros()
            .try_into()?;
        // Legacy History has no event ID or timestamp. Preserve its original
        // page-key deduplication for callers that cannot supply an envelope.
        let event = serde_json::to_string(&(visit.key.tab.0, visit.key.load.0, &visit.url))?;
        self.insert_event(visit, now, &event)
    }
    fn search(&self, query: &str, limit: usize) -> Result<Vec<Visit>> {
        let mut stmt = self.db.prepare("SELECT tab,load,url,title FROM visits WHERE instr(lower(title),lower(?1))>0 OR instr(lower(url),lower(?1))>0 ORDER BY time_us DESC,id DESC LIMIT ?2")?;
        let rows = stmt.query_map(
            params![query, i64::try_from(limit).unwrap_or(i64::MAX)],
            |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, String>(2)?,
                    r.get::<_, String>(3)?,
                ))
            },
        )?;
        let mut out = Vec::new();
        for row in rows {
            let (tab, load, url, title) = row?;
            out.push(Visit {
                key: PageKey {
                    tab: TabId(tab.parse()?),
                    load: LoadId(load.parse()?),
                },
                url,
                title,
            });
        }
        Ok(out)
    }
}

const MAX_BOOKMARK_FILE: u64 = 64 << 20;

/// Read a Chrome Bookmarks JSON file or Netscape bookmark HTML export without
/// modifying it. The format is detected from the content.
pub fn preview_bookmark_file(path: impl AsRef<Path>) -> Result<Preview> {
    let path = path.as_ref();
    if std::fs::metadata(path)?.len() > MAX_BOOKMARK_FILE {
        return Err("Bookmark file is too large".into());
    }
    let bytes = std::fs::read(path)?;
    let text = String::from_utf8_lossy(&bytes);
    let body = text.trim_start_matches('\u{feff}').trim_start();
    if body.starts_with('{') {
        return parse_bookmarks_json(&serde_json::from_str(body)?);
    }
    let head = body
        .get(..body.len().min(4096))
        .unwrap_or(body)
        .to_ascii_lowercase();
    if head.contains("netscape-bookmark-file") || head.contains("<dl") {
        return Ok(parse_bookmarks_html(body));
    }
    Err("Unrecognized bookmark file".into())
}

/// Read a Chrome Bookmarks JSON file without modifying it.
pub fn preview_bookmarks(path: impl AsRef<Path>) -> Result<Preview> {
    parse_bookmarks_json(&serde_json::from_reader(std::fs::File::open(path)?)?)
}

fn parse_bookmarks_json(data: &Value) -> Result<Preview> {
    let mut preview = Preview::default();
    fn parse(
        node: &Value,
        fallback: String,
        depth: usize,
        warnings: &mut Vec<String>,
    ) -> Option<ImportNode> {
        if depth > 64 {
            warnings.push("Bookmark nesting exceeds limit".into());
            return None;
        }
        let title = node["name"].as_str().unwrap_or("").to_owned();
        let source_id = node["id"]
            .as_str()
            .map(|s| format!("id:{s}"))
            .unwrap_or(fallback.clone());
        match node["type"].as_str() {
            Some("folder") => {
                let children = match node["children"].as_array() {
                    Some(items) => items
                        .iter()
                        .enumerate()
                        .filter_map(|(i, n)| {
                            parse(n, format!("{fallback}/{i}"), depth + 1, warnings)
                        })
                        .collect(),
                    None => {
                        warnings.push("Unreadable folder children".into());
                        vec![]
                    }
                };
                Some(ImportNode {
                    source_id,
                    title,
                    url: None,
                    children,
                })
            }
            Some("url") => {
                let url = node["url"].as_str().filter(|u| supported(u));
                if url.is_none() {
                    warnings.push("Unsupported bookmark URL".into());
                }
                url.map(|u| ImportNode {
                    source_id,
                    title,
                    url: Some(u.to_owned()),
                    children: vec![],
                })
            }
            _ => {
                warnings.push("Unsupported bookmark entry".into());
                None
            }
        }
    }
    let roots = data["roots"].as_object().ok_or("Missing bookmark roots")?;
    for name in ["bookmark_bar", "other", "synced"] {
        if let Some(root) = roots.get(name) {
            if let Some(n) = parse(root, format!("root:{name}"), 0, &mut preview.warnings) {
                preview.bookmarks.push(n);
            }
        }
    }
    if roots
        .keys()
        .any(|k| !matches!(k.as_str(), "bookmark_bar" | "other" | "synced"))
    {
        preview
            .warnings
            .push("Unknown bookmark roots skipped".into());
    }
    Ok(preview)
}

/// Preview an offline Chrome History SQLite snapshot. Refuses a nonempty WAL
/// to avoid silently omitting uncheckpointed visits. Never writes to the source.
pub fn preview_history(path: impl AsRef<Path>) -> Result<Preview> {
    let path = path.as_ref().canonicalize()?;
    let mut wal = path.as_os_str().to_os_string();
    wal.push("-wal");
    if std::fs::metadata(std::path::PathBuf::from(wal)).is_ok_and(|m| m.len() > 0) {
        return Err("History has an active WAL; provide a checkpointed offline snapshot".into());
    }
    let mut uri = Url::from_file_path(path).map_err(|_| "Invalid history path")?;
    uri.set_query(Some("immutable=1"));
    let db = Connection::open_with_flags(
        uri.as_str(),
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_URI,
    )?;
    let mut stmt = db.prepare("SELECT visits.id,urls.url,urls.title,visits.visit_time FROM visits JOIN urls ON visits.url=urls.id ORDER BY visits.id")?;
    let rows = stmt.query_map([], |r| {
        Ok((
            r.get::<_, i64>(0)?,
            r.get::<_, String>(1)?,
            r.get::<_, Option<String>>(2)?,
            r.get::<_, i64>(3)?,
        ))
    })?;
    let mut preview = Preview::default();
    for row in rows {
        match row {
            Ok((id, url, title, time)) if supported(&url) && time >= 11644473600000000 => {
                preview.visits.push(ImportedVisit {
                    source_id: id.to_string(),
                    url,
                    title: title.unwrap_or_default(),
                    time_us: time - 11644473600000000,
                });
            }
            _ => preview
                .warnings
                .push("Unsupported or unreadable history entry".into()),
        }
    }
    Ok(preview)
}

//! Bookmark editing, undoable deletion, import planning and history management.
use crate::{supported, ImportNode, Library, Preview, Result};
use rusqlite::{params, Connection, OptionalExtension};
use std::{
    collections::HashSet,
    time::{SystemTime, UNIX_EPOCH},
};
use url::Url;

/// One stored visit with its database ID and Unix microsecond timestamp.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HistoryEntry {
    pub id: i64,
    pub url: String,
    pub title: String,
    pub host: String,
    pub time_us: i64,
}

/// A bookmark that matches a URL, with its parent folder.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BookmarkMatch {
    pub id: i64,
    pub parent: Option<i64>,
    pub title: String,
    pub url: String,
}

/// A deleted subtree, kept by the caller for single-level undo.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DeletedBookmarks {
    parent: Option<i64>,
    index: usize,
    root: Snapshot,
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct Snapshot {
    id: i64,
    title: String,
    url: Option<String>,
    source: Option<String>,
    children: Vec<Snapshot>,
}

impl DeletedBookmarks {
    /// Number of bookmarks and folders removed, including the root.
    pub fn count(&self) -> usize {
        fn walk(n: &Snapshot) -> usize {
            1 + n.children.iter().map(walk).sum::<usize>()
        }
        walk(&self.root)
    }
    pub fn title(&self) -> &str {
        &self.root.title
    }
    pub fn is_folder(&self) -> bool {
        self.root.url.is_none()
    }
}

/// Where new top-level import items go. Items already imported keep their place.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub enum ImportTarget {
    /// Append to the top level.
    #[default]
    Root,
    /// Create this folder at the end of the top level, only if something is added.
    NewFolder(String),
    /// Append to an existing folder.
    Folder(i64),
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ImportOptions {
    pub target: ImportTarget,
    /// Skip new bookmarks whose normalized URL is already bookmarked or repeats in the import.
    pub skip_duplicates: bool,
    /// Recreate items deleted after an earlier import from the same source.
    pub restore_deleted: bool,
}

/// What an import adds or skips. `plan_import` and `import_with` count identically.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ImportReport {
    /// Folders and bookmarks the import creates.
    pub folders: usize,
    pub bookmarks: usize,
    /// New bookmarks whose URL is already bookmarked or repeats earlier in the file.
    pub duplicates: usize,
    /// Items already imported from this source, left unchanged.
    pub already_imported: usize,
    /// Items deleted after an earlier import. Skipped unless restore is chosen.
    pub deleted: usize,
}

/// Lowercase scheme and host, drop the fragment, keep the query.
pub fn normalize_url(raw: &str) -> Option<String> {
    let mut url = Url::parse(raw.trim()).ok()?;
    url.set_fragment(None);
    Some(url.into())
}

pub(crate) fn now_us() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_micros() as i64)
        .unwrap_or_default()
}

fn source_key(source: &str, id: &str) -> Result<String> {
    Ok(serde_json::to_string(&(source, id))?)
}

fn is_folder(db: &Connection, id: i64) -> Result<bool> {
    db.query_row("SELECT url IS NULL FROM bookmarks WHERE id=?", [id], |r| {
        r.get(0)
    })
    .optional()?
    .ok_or_else(|| "bookmark not found".into())
}

fn siblings(db: &Connection, parent: Option<i64>) -> Result<Vec<i64>> {
    let mut stmt = db.prepare("SELECT id FROM bookmarks WHERE parent IS ? ORDER BY position,id")?;
    let rows = stmt.query_map([parent], |r| r.get(0))?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}

fn renumber(db: &Connection, ids: &[i64]) -> Result<()> {
    for (position, id) in ids.iter().enumerate() {
        db.execute(
            "UPDATE bookmarks SET position=? WHERE id=?",
            params![position as i64, id],
        )?;
    }
    Ok(())
}

/// Put `id`, already a child of `parent`, at `index` among its siblings.
fn place(db: &Connection, parent: Option<i64>, id: i64, index: usize) -> Result<()> {
    let mut ids = siblings(db, parent)?;
    ids.retain(|&x| x != id);
    ids.insert(index.min(ids.len()), id);
    renumber(db, &ids)
}

fn existing_urls(db: &Connection) -> Result<HashSet<String>> {
    let mut stmt = db.prepare("SELECT url FROM bookmarks WHERE url IS NOT NULL")?;
    let rows = stmt.query_map([], |r| r.get::<_, String>(0))?;
    let mut out = HashSet::new();
    for url in rows {
        if let Some(n) = normalize_url(&url?) {
            out.insert(n);
        }
    }
    Ok(out)
}

#[derive(Debug)]
enum Step {
    Create,
    Existing(i64),
    Skip,
}

#[derive(Debug)]
struct Plan {
    step: Step,
    key: String,
    children: Vec<Plan>,
}

struct Planner<'a> {
    db: &'a Connection,
    source: &'a str,
    options: &'a ImportOptions,
    urls: HashSet<String>,
    report: ImportReport,
}

impl Planner<'_> {
    fn existing(&self, key: &str) -> Result<Option<i64>> {
        Ok(self
            .db
            .query_row("SELECT id FROM bookmarks WHERE source=?", [key], |r| {
                r.get(0)
            })
            .optional()?)
    }
    fn tombstoned(&self, key: &str) -> Result<bool> {
        Ok(self
            .db
            .query_row(
                "SELECT 1 FROM bookmark_tombstones WHERE source=?",
                [key],
                |_| Ok(()),
            )
            .optional()?
            .is_some())
    }
    fn count_deleted(&mut self, node: &ImportNode) -> Result<()> {
        if self.tombstoned(&source_key(self.source, &node.source_id)?)? {
            self.report.deleted += 1;
        }
        for c in &node.children {
            self.count_deleted(c)?;
        }
        Ok(())
    }
    /// Returns the plan and whether it creates anything.
    fn node(&mut self, node: &ImportNode) -> Result<(Plan, bool)> {
        let key = source_key(self.source, &node.source_id)?;
        let skip = |key| Plan {
            step: Step::Skip,
            key,
            children: vec![],
        };
        if let Some(id) = self.existing(&key)? {
            self.report.already_imported += 1;
            if let Some(n) = node.url.as_deref().and_then(normalize_url) {
                self.urls.insert(n);
            }
            let (children, adds) = self.list(&node.children)?;
            return Ok((
                Plan {
                    step: Step::Existing(id),
                    key,
                    children,
                },
                adds,
            ));
        }
        if self.tombstoned(&key)? && !self.options.restore_deleted {
            self.count_deleted(node)?;
            return Ok((skip(key), false));
        }
        if self.tombstoned(&key)? {
            self.report.deleted += 1;
        }
        match &node.url {
            Some(url) => {
                if !supported(url) {
                    return Ok((skip(key), false));
                }
                let norm = normalize_url(url).unwrap_or_else(|| url.clone());
                if !self.urls.insert(norm) {
                    self.report.duplicates += 1;
                    if self.options.skip_duplicates {
                        return Ok((skip(key), false));
                    }
                }
                self.report.bookmarks += 1;
                Ok((
                    Plan {
                        step: Step::Create,
                        key,
                        children: vec![],
                    },
                    true,
                ))
            }
            None => {
                let (children, adds) = self.list(&node.children)?;
                // A folder emptied only by skipped items is not created.
                if !adds && !node.children.is_empty() {
                    return Ok((skip(key), false));
                }
                self.report.folders += 1;
                Ok((
                    Plan {
                        step: Step::Create,
                        key,
                        children,
                    },
                    true,
                ))
            }
        }
    }
    fn list(&mut self, nodes: &[ImportNode]) -> Result<(Vec<Plan>, bool)> {
        let mut out = Vec::with_capacity(nodes.len());
        let mut adds = false;
        for n in nodes {
            let (plan, a) = self.node(n)?;
            adds |= a;
            out.push(plan);
        }
        Ok((out, adds))
    }
}

fn plan(
    db: &Connection,
    source: &str,
    preview: &Preview,
    options: &ImportOptions,
) -> Result<(Vec<Plan>, ImportReport)> {
    if let ImportTarget::Folder(id) = options.target {
        if !is_folder(db, id)? {
            return Err("import target is not a folder".into());
        }
    }
    let mut planner = Planner {
        db,
        source,
        options,
        urls: existing_urls(db)?,
        report: ImportReport::default(),
    };
    let (plans, _) = planner.list(&preview.bookmarks)?;
    Ok((plans, planner.report))
}

fn append(
    db: &Connection,
    parent: Option<i64>,
    title: &str,
    url: Option<&str>,
    source: Option<&str>,
) -> Result<i64> {
    let pos: i64 = db.query_row(
        "SELECT coalesce(max(position)+1,0) FROM bookmarks WHERE parent IS ?",
        [parent],
        |r| r.get(0),
    )?;
    db.execute(
        "INSERT INTO bookmarks(parent,position,title,url,source) VALUES(?,?,?,?,?)",
        params![parent, pos, title, url, source],
    )?;
    Ok(db.last_insert_rowid())
}

fn apply(db: &Connection, parent: Option<i64>, plans: &[Plan], nodes: &[ImportNode]) -> Result<()> {
    for (p, n) in plans.iter().zip(nodes) {
        let id = match p.step {
            Step::Skip => continue,
            Step::Existing(id) => id,
            Step::Create => {
                db.execute("DELETE FROM bookmark_tombstones WHERE source=?", [&p.key])?;
                append(db, parent, &n.title, n.url.as_deref(), Some(&p.key))?
            }
        };
        apply(db, Some(id), &p.children, &n.children)?;
    }
    Ok(())
}

fn snapshot(db: &Connection, id: i64) -> Result<Snapshot> {
    let (title, url, source) = db.query_row(
        "SELECT title,url,source FROM bookmarks WHERE id=?",
        [id],
        |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, Option<String>>(1)?,
                r.get::<_, Option<String>>(2)?,
            ))
        },
    )?;
    let children = siblings(db, Some(id))?
        .into_iter()
        .map(|c| snapshot(db, c))
        .collect::<Result<_>>()?;
    Ok(Snapshot {
        id,
        title,
        url,
        source,
        children,
    })
}

fn tombstone(db: &Connection, node: &Snapshot, now: i64) -> Result<()> {
    if let Some(source) = &node.source {
        db.execute(
            "INSERT OR REPLACE INTO bookmark_tombstones(source,deleted_us) VALUES(?,?)",
            params![source, now],
        )?;
    }
    node.children.iter().try_for_each(|c| tombstone(db, c, now))
}

fn reinsert(db: &Connection, parent: Option<i64>, node: &Snapshot) -> Result<i64> {
    let id_free = db
        .query_row("SELECT 1 FROM bookmarks WHERE id=?", [node.id], |_| Ok(()))
        .optional()?
        .is_none();
    let source = match &node.source {
        Some(s)
            if db
                .query_row("SELECT 1 FROM bookmarks WHERE source=?", [s], |_| Ok(()))
                .optional()?
                .is_none() =>
        {
            db.execute("DELETE FROM bookmark_tombstones WHERE source=?", [s])?;
            Some(s.as_str())
        }
        _ => None,
    };
    let pos: i64 = db.query_row(
        "SELECT coalesce(max(position)+1,0) FROM bookmarks WHERE parent IS ?",
        [parent],
        |r| r.get(0),
    )?;
    db.execute(
        "INSERT INTO bookmarks(id,parent,position,title,url,source) VALUES(?,?,?,?,?,?)",
        params![
            id_free.then_some(node.id),
            parent,
            pos,
            node.title,
            node.url,
            source
        ],
    )?;
    let id = db.last_insert_rowid();
    for c in &node.children {
        reinsert(db, Some(id), c)?;
    }
    Ok(id)
}

impl Library {
    /// Stored visits, newest first, whose title or URL contains `query`.
    pub fn history(&self, query: &str, limit: usize) -> Result<Vec<HistoryEntry>> {
        let mut stmt = self.db.prepare(
            "SELECT id,url,title,host,time_us FROM visits
             WHERE instr(lower(title),lower(?1))>0 OR instr(lower(url),lower(?1))>0
             ORDER BY time_us DESC,id DESC LIMIT ?2",
        )?;
        let rows = stmt.query_map(
            params![query, i64::try_from(limit).unwrap_or(i64::MAX)],
            |r| {
                Ok(HistoryEntry {
                    id: r.get(0)?,
                    url: r.get(1)?,
                    title: r.get(2)?,
                    host: r.get(3)?,
                    time_us: r.get(4)?,
                })
            },
        )?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }
    pub fn delete_visit(&mut self, id: i64) -> Result<usize> {
        self.delete_visits(&[id])
    }
    /// Delete the given visit IDs atomically. Unknown IDs are ignored.
    pub fn delete_visits(&mut self, ids: &[i64]) -> Result<usize> {
        let tx = self.db.transaction()?;
        let mut n = 0;
        for id in ids {
            n += tx.execute("DELETE FROM visits WHERE id=?", [id])?;
        }
        tx.commit()?;
        Ok(n)
    }

    /// Bookmarks whose normalized URL matches `url`, in tree order of creation.
    pub fn bookmarks_for_url(&self, url: &str) -> Result<Vec<BookmarkMatch>> {
        let Some(target) = normalize_url(url) else {
            return Ok(vec![]);
        };
        let mut stmt = self.db.prepare(
            "SELECT id,parent,title,url FROM bookmarks WHERE url IS NOT NULL ORDER BY id",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok(BookmarkMatch {
                id: r.get(0)?,
                parent: r.get(1)?,
                title: r.get(2)?,
                url: r.get(3)?,
            })
        })?;
        let mut out = Vec::new();
        for row in rows {
            let m = row?;
            if normalize_url(&m.url).as_deref() == Some(target.as_str()) {
                out.push(m);
            }
        }
        Ok(out)
    }

    /// The parent of a bookmark: `None` if it does not exist, `Some(None)` at the top level.
    pub fn bookmark_parent(&self, id: i64) -> Result<Option<Option<i64>>> {
        Ok(self
            .db
            .query_row("SELECT parent FROM bookmarks WHERE id=?", [id], |r| {
                r.get(0)
            })
            .optional()?)
    }

    /// Change a bookmark's title, and its URL unless it is a folder.
    pub fn update_bookmark(&mut self, id: i64, title: &str, url: Option<&str>) -> Result<()> {
        let folder = is_folder(&self.db, id)?;
        match (folder, url) {
            (true, Some(_)) => return Err("folders have no URL".into()),
            (false, None) => return Err("bookmark URL required".into()),
            (false, Some(u)) if !supported(u) => return Err("unsupported bookmark URL".into()),
            _ => {}
        }
        self.db.execute(
            "UPDATE bookmarks SET title=?, url=? WHERE id=?",
            params![title, url, id],
        )?;
        Ok(())
    }

    /// Move a bookmark or folder to `index` among `parent`'s children, counted
    /// without the moved item. Refuses to move a folder into itself.
    pub fn move_bookmark(&mut self, id: i64, parent: Option<i64>, index: usize) -> Result<()> {
        let tx = self.db.transaction()?;
        let old: Option<i64> = tx
            .query_row("SELECT parent FROM bookmarks WHERE id=?", [id], |r| {
                r.get(0)
            })
            .optional()?
            .ok_or("bookmark not found")?;
        let mut cursor = parent;
        while let Some(p) = cursor {
            if p == id {
                return Err("cannot move a folder into itself".into());
            }
            cursor = tx
                .query_row("SELECT parent FROM bookmarks WHERE id=?", [p], |r| r.get(0))
                .optional()?
                .ok_or("folder not found")?;
        }
        if let Some(p) = parent {
            if !is_folder(&tx, p)? {
                return Err("parent is not a folder".into());
            }
        }
        tx.execute(
            "UPDATE bookmarks SET parent=? WHERE id=?",
            params![parent, id],
        )?;
        place(&tx, parent, id, index)?;
        if old != parent {
            renumber(&tx, &siblings(&tx, old)?)?;
        }
        tx.commit()?;
        Ok(())
    }

    /// Delete a subtree and return a snapshot for undo. Imported items are
    /// tombstoned so a later import of the same source skips them.
    pub fn remove_bookmark(&mut self, id: i64) -> Result<Option<DeletedBookmarks>> {
        let tx = self.db.transaction()?;
        let Some((parent, position)) = tx
            .query_row(
                "SELECT parent,position FROM bookmarks WHERE id=?",
                [id],
                |r| Ok((r.get::<_, Option<i64>>(0)?, r.get::<_, i64>(1)?)),
            )
            .optional()?
        else {
            return Ok(None);
        };
        let index: i64 = tx.query_row(
            "SELECT count(*) FROM bookmarks WHERE parent IS ?1 AND (position<?2 OR (position=?2 AND id<?3))",
            params![parent, position, id],
            |r| r.get(0),
        )?;
        let root = snapshot(&tx, id)?;
        tombstone(&tx, &root, now_us())?;
        tx.execute("DELETE FROM bookmarks WHERE id=?", [id])?;
        tx.commit()?;
        Ok(Some(DeletedBookmarks {
            parent,
            index: index as usize,
            root,
        }))
    }

    /// Undo `remove_bookmark`: reinsert the subtree at its former position,
    /// reusing IDs where free. If the former folder is gone, append to the top level.
    pub fn restore_bookmarks(&mut self, deleted: &DeletedBookmarks) -> Result<i64> {
        let tx = self.db.transaction()?;
        let parent = match deleted.parent {
            Some(p) if is_folder(&tx, p).unwrap_or(false) => Some(p),
            _ => None,
        };
        let id = reinsert(&tx, parent, &deleted.root)?;
        let index = if parent == deleted.parent {
            deleted.index
        } else {
            usize::MAX
        };
        place(&tx, parent, id, index)?;
        tx.commit()?;
        Ok(id)
    }

    /// Count what `import_with` would do, without writing.
    pub fn plan_import(
        &self,
        source: &str,
        preview: &Preview,
        options: &ImportOptions,
    ) -> Result<ImportReport> {
        Ok(plan(&self.db, source, preview, options)?.1)
    }

    /// Import bookmarks and visits atomically. Source namespace must remain stable across retries.
    pub fn import_with(
        &mut self,
        source: &str,
        preview: &Preview,
        options: &ImportOptions,
    ) -> Result<ImportReport> {
        let tx = self.db.transaction()?;
        let (plans, report) = plan(&tx, source, preview, options)?;
        let mut top = None;
        if plans.iter().any(|p| matches!(p.step, Step::Create)) {
            top = match &options.target {
                ImportTarget::Root => None,
                ImportTarget::Folder(id) => Some(*id),
                ImportTarget::NewFolder(title) => Some(append(&tx, None, title, None, None)?),
            };
        }
        apply(&tx, top, &plans, &preview.bookmarks)?;
        for v in &preview.visits {
            let key = serde_json::to_string(&("import", source, &v.source_id))?;
            tx.execute("INSERT OR IGNORE INTO visits(event,tab,load,url,title,host,time_us) VALUES(?,'0','0',?,?,?,?)",
                params![key,v.url,v.title,crate::host(&v.url),v.time_us])?;
        }
        tx.commit()?;
        Ok(report)
    }

    /// Number of deleted imported items remembered for this source namespace.
    pub fn deleted_imports(&self, source: &str) -> Result<usize> {
        let full = serde_json::to_string(&(source,))?;
        let prefix = full.trim_end_matches(']');
        let n: i64 = self.db.query_row(
            "SELECT count(*) FROM bookmark_tombstones WHERE substr(source,1,length(?1)+1)=?1 || ','",
            [prefix],
            |r| r.get(0),
        )?;
        Ok(n as usize)
    }
}

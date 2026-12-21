//! JSON requests from the native library windows. One request in, one reply out.
//! Replies to requests that change stored data carry `"changed": true` so the
//! host can refresh menus in every window.
use crate::{
    preview_bookmark_file, Bookmark, DeletedBookmarks, ImportNode, ImportOptions, ImportTarget,
    Library, Preview,
};
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;

/// Most nodes sent to the import preview. Counts always cover the whole file.
const PREVIEW_NODES: usize = 2000;
const HISTORY_LIMIT: u64 = 5000;

/// Per-process UI state: one undo level and one pending import.
#[derive(Default)]
pub struct Session {
    undo: Option<DeletedBookmarks>,
    pending: Option<(String, Preview)>,
}

fn tree(list: &[Bookmark]) -> Vec<Value> {
    list.iter()
        .map(|b| match &b.url {
            Some(url) => json!({"id": b.id, "title": b.title, "url": url}),
            None => json!({"id": b.id, "title": b.title, "children": tree(&b.children)}),
        })
        .collect()
}

fn folders(list: &[Bookmark], depth: usize, out: &mut Vec<Value>) {
    for b in list.iter().filter(|b| b.url.is_none()) {
        out.push(json!({"id": b.id, "title": b.title, "depth": depth}));
        folders(&b.children, depth + 1, out);
    }
}

fn preview_tree(list: &[ImportNode], budget: &mut usize) -> Vec<Value> {
    let mut out = Vec::new();
    for n in list {
        if *budget == 0 {
            break;
        }
        *budget -= 1;
        out.push(match &n.url {
            Some(url) => json!({"title": n.title, "url": url}),
            None => json!({"title": n.title, "children": preview_tree(&n.children, budget)}),
        });
    }
    out
}

fn count(list: &[ImportNode], folders: &mut usize, bookmarks: &mut usize) {
    for n in list {
        if n.url.is_some() {
            *bookmarks += 1;
        } else {
            *folders += 1;
            count(&n.children, folders, bookmarks);
        }
    }
}

fn str_field<'a>(req: &'a Value, key: &str) -> Result<&'a str, String> {
    req[key].as_str().ok_or_else(|| format!("missing {key}"))
}
fn id_field(req: &Value, key: &str) -> Result<i64, String> {
    req[key].as_i64().ok_or_else(|| format!("missing {key}"))
}
fn parent_field(req: &Value) -> Result<Option<i64>, String> {
    match &req["parent"] {
        Value::Null => Ok(None),
        v => v.as_i64().map(Some).ok_or_else(|| "invalid parent".into()),
    }
}

fn options(req: &Value) -> Result<ImportOptions, String> {
    let target = match req["target"].as_str().unwrap_or("new-folder") {
        "root" => ImportTarget::Root,
        "folder" => ImportTarget::Folder(id_field(req, "folder")?),
        "new-folder" => ImportTarget::NewFolder(
            req["folder_title"]
                .as_str()
                .filter(|t| !t.trim().is_empty())
                .unwrap_or("Imported")
                .to_owned(),
        ),
        _ => return Err("invalid import target".into()),
    };
    Ok(ImportOptions {
        target,
        skip_duplicates: req["skip_duplicates"].as_bool().unwrap_or(true),
        restore_deleted: req["restore_deleted"].as_bool().unwrap_or(false),
    })
}

fn report(r: &crate::ImportReport) -> Value {
    json!({
        "folders": r.folders, "bookmarks": r.bookmarks, "duplicates": r.duplicates,
        "already_imported": r.already_imported, "deleted": r.deleted,
    })
}

fn changed(mut v: Value) -> Value {
    if let Value::Object(m) = &mut v {
        m.insert("changed".into(), Value::Bool(true));
    }
    v
}

fn err(e: Box<dyn std::error::Error>) -> String {
    e.to_string()
}

impl Session {
    /// Whether an undo snapshot is held.
    pub fn can_undo(&self) -> bool {
        self.undo.is_some()
    }

    pub fn handle(&mut self, db: &mut Library, req: &Value) -> Result<Value, String> {
        let op = req["op"].as_str().unwrap_or("");
        match op {
            "tree" => {
                let list = db.bookmarks().map_err(err)?;
                let mut f = Vec::new();
                folders(&list, 0, &mut f);
                Ok(json!({"tree": tree(&list), "folders": f, "can_undo": self.can_undo()}))
            }
            "find" => {
                let matches = db.bookmarks_for_url(str_field(req, "url")?).map_err(err)?;
                Ok(json!({"matches": matches.iter().map(|m| json!({
                    "id": m.id, "parent": m.parent, "title": m.title, "url": m.url,
                })).collect::<Vec<_>>()}))
            }
            "star" => {
                let url = str_field(req, "url")?;
                let title = req["title"].as_str().unwrap_or("");
                let matches = db.bookmarks_for_url(url).map_err(err)?;
                let (bookmark, created) = match matches.first() {
                    Some(m) => (
                        json!({"id": m.id, "parent": m.parent, "title": m.title, "url": m.url}),
                        false,
                    ),
                    None => {
                        let title = if title.trim().is_empty() { url } else { title };
                        let id = db.add_bookmark(None, title, Some(url)).map_err(err)?;
                        (
                            json!({"id": id, "parent": null, "title": title, "url": url}),
                            true,
                        )
                    }
                };
                let mut f = Vec::new();
                folders(&db.bookmarks().map_err(err)?, 0, &mut f);
                let reply = json!({
                    "bookmark": bookmark, "created": created, "folders": f,
                    "duplicates": matches.len().saturating_sub(1),
                });
                Ok(if created { changed(reply) } else { reply })
            }
            "add-folder" => {
                let title = str_field(req, "title")?;
                let id = db
                    .add_bookmark(parent_field(req)?, title, None)
                    .map_err(err)?;
                Ok(changed(json!({"id": id})))
            }
            "update" => {
                let id = id_field(req, "id")?;
                db.update_bookmark(id, str_field(req, "title")?, req["url"].as_str())
                    .map_err(err)?;
                if req.get("parent").is_some() {
                    let parent = parent_field(req)?;
                    let current = db
                        .bookmark_parent(id)
                        .map_err(err)?
                        .ok_or("bookmark not found")?;
                    if current != parent {
                        db.move_bookmark(id, parent, usize::MAX).map_err(err)?;
                    }
                }
                Ok(changed(json!({})))
            }
            "move" => {
                let index = req["index"].as_u64().unwrap_or(u64::MAX);
                db.move_bookmark(
                    id_field(req, "id")?,
                    parent_field(req)?,
                    usize::try_from(index).unwrap_or(usize::MAX),
                )
                .map_err(err)?;
                Ok(changed(json!({})))
            }
            "remove" => {
                let deleted = db
                    .remove_bookmark(id_field(req, "id")?)
                    .map_err(err)?
                    .ok_or("bookmark not found")?;
                let reply = json!({"removed": {
                    "title": deleted.title(), "count": deleted.count(), "folder": deleted.is_folder(),
                }});
                self.undo = Some(deleted);
                Ok(changed(reply))
            }
            "undo" => {
                let deleted = self.undo.take().ok_or("Nothing to undo")?;
                match db.restore_bookmarks(&deleted) {
                    Ok(id) => Ok(changed(json!({"restored": id}))),
                    Err(e) => {
                        self.undo = Some(deleted);
                        Err(err(e))
                    }
                }
            }
            "import-preview" => {
                let preview = preview_bookmark_file(str_field(req, "path")?).map_err(err)?;
                let format = if preview
                    .bookmarks
                    .iter()
                    .any(|n| n.source_id.starts_with("html:"))
                {
                    "html"
                } else {
                    "chrome-json"
                };
                let source = format!("bookmark-file:{format}");
                let (mut nf, mut nb) = (0, 0);
                count(&preview.bookmarks, &mut nf, &mut nb);
                let mut warnings = BTreeMap::<&str, usize>::new();
                for w in &preview.warnings {
                    *warnings.entry(w.as_str()).or_default() += 1;
                }
                let warnings: Vec<Value> = warnings
                    .into_iter()
                    .map(|(w, n)| json!({"message": w, "count": n}))
                    .collect();
                let mut budget = PREVIEW_NODES;
                let shown = preview_tree(&preview.bookmarks, &mut budget);
                let opts = options(req)?;
                let plan = db.plan_import(&source, &preview, &opts).map_err(err)?;
                let reply = json!({
                    "format": format, "tree": shown, "truncated": budget == 0,
                    "counts": {"folders": nf, "bookmarks": nb}, "warnings": warnings,
                    "deleted_imports": db.deleted_imports(&source).map_err(err)?,
                    "library_empty": db.bookmarks().map_err(err)?.is_empty(),
                    "report": report(&plan),
                });
                self.pending = Some((source, preview));
                Ok(reply)
            }
            "import-plan" | "import-commit" => {
                let (source, preview) = self.pending.as_ref().ok_or("No import in progress")?;
                let opts = options(req)?;
                if op == "import-plan" {
                    let plan = db.plan_import(source, preview, &opts).map_err(err)?;
                    return Ok(json!({"report": report(&plan)}));
                }
                let done = db.import_with(source, preview, &opts).map_err(err)?;
                self.pending = None;
                Ok(changed(json!({"report": report(&done)})))
            }
            "import-cancel" => {
                self.pending = None;
                Ok(json!({}))
            }
            "history" => {
                let limit = req["limit"].as_u64().unwrap_or(500).min(HISTORY_LIMIT) as usize;
                let entries = db
                    .history(req["query"].as_str().unwrap_or(""), limit)
                    .map_err(err)?;
                Ok(json!({"entries": entries.iter().map(|e| json!({
                    "id": e.id, "url": e.url, "title": e.title, "host": e.host, "time_us": e.time_us,
                })).collect::<Vec<_>>()}))
            }
            "history-delete" => {
                let ids: Vec<i64> = req["ids"]
                    .as_array()
                    .ok_or("missing ids")?
                    .iter()
                    .filter_map(Value::as_i64)
                    .collect();
                let n = db.delete_visits(&ids).map_err(err)?;
                Ok(changed(json!({"deleted": n})))
            }
            "history-delete-site" => {
                let n = db.delete_site(str_field(req, "host")?).map_err(err)?;
                Ok(changed(json!({"deleted": n})))
            }
            "history-delete-range" => {
                let start = req["start_us"].as_i64().unwrap_or(i64::MIN);
                let end = req["end_us"].as_i64().unwrap_or(i64::MAX);
                let n = db.delete_range(start, end).map_err(err)?;
                Ok(changed(json!({"deleted": n})))
            }
            _ => Err(format!("unknown library request {op:?}")),
        }
    }
}

/// Build a request object. Convenience for hosts and tests.
pub fn request(op: &str, fields: Value) -> Value {
    let mut m = match fields {
        Value::Object(m) => m,
        _ => Map::new(),
    };
    m.insert("op".into(), Value::String(op.into()));
    Value::Object(m)
}

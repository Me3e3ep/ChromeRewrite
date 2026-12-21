use contracts::{LoadId, PageKey, TabId, Visit};
use library::api::{request, Session};
use library::Library;
use serde_json::{json, Value};
use std::{
    path::PathBuf,
    sync::atomic::{AtomicUsize, Ordering},
};

static NEXT: AtomicUsize = AtomicUsize::new(0);
struct Temp(PathBuf);
impl Temp {
    fn new() -> Self {
        let path = std::env::temp_dir().join(format!(
            "library-api-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        std::fs::create_dir(&path).unwrap();
        Self(path)
    }
}
impl Drop for Temp {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn call(s: &mut Session, db: &mut Library, op: &str, fields: Value) -> Value {
    s.handle(db, &request(op, fields))
        .unwrap_or_else(|e| panic!("{op}: {e}"))
}

#[test]
fn star_edit_move_remove_undo() {
    let tmp = Temp::new();
    let mut db = Library::open(tmp.0.join("db")).unwrap();
    let mut s = Session::default();
    let star = call(
        &mut s,
        &mut db,
        "star",
        json!({"url":"https://a.example.test/","title":"A"}),
    );
    assert_eq!(star["created"], true);
    assert_eq!(star["changed"], true);
    let id = star["bookmark"]["id"].as_i64().unwrap();
    let again = call(
        &mut s,
        &mut db,
        "star",
        json!({"url":"https://A.example.test/#x","title":"A"}),
    );
    assert_eq!(again["created"], false);
    assert!(again.get("changed").is_none());
    assert_eq!(again["bookmark"]["id"], id);
    let folder = call(
        &mut s,
        &mut db,
        "add-folder",
        json!({"title":"Study","parent":null}),
    )["id"]
        .as_i64()
        .unwrap();
    call(
        &mut s,
        &mut db,
        "update",
        json!({"id":id,"title":"Alpha","url":"https://a.example.test/","parent":folder}),
    );
    let tree = call(&mut s, &mut db, "tree", json!({}));
    assert_eq!(tree["tree"][0]["title"], "Study");
    assert_eq!(tree["tree"][0]["children"][0]["title"], "Alpha");
    assert_eq!(tree["folders"][0]["depth"], 0);
    call(
        &mut s,
        &mut db,
        "move",
        json!({"id":id,"parent":null,"index":0}),
    );
    assert_eq!(
        call(&mut s, &mut db, "tree", json!({}))["tree"][0]["title"],
        "Alpha"
    );
    let removed = call(&mut s, &mut db, "remove", json!({"id":folder}));
    assert_eq!(removed["removed"]["folder"], true);
    assert!(s.can_undo());
    call(&mut s, &mut db, "undo", json!({}));
    assert!(!s.can_undo());
    assert!(s.handle(&mut db, &request("undo", json!({}))).is_err());
    assert_eq!(
        call(&mut s, &mut db, "tree", json!({}))["tree"][1]["title"],
        "Study"
    );
    assert!(s.handle(&mut db, &request("bogus", json!({}))).is_err());
    assert!(s
        .handle(&mut db, &request("star", json!({"url":"javascript:1"})))
        .is_err());
}

#[test]
fn import_preview_plan_commit() {
    let tmp = Temp::new();
    let file = tmp.0.join("export.html");
    std::fs::write(
        &file,
        "<!DOCTYPE NETSCAPE-Bookmark-file-1><DL><p><DT><H3>Reading</H3><DL><p>\
         <DT><A HREF=\"https://x.example.test/\">X</A><DT><A HREF=\"https://y.example.test/\">Y</A>\
         <DT><A HREF=\"ftp://bad.example.test/\">Bad</A></DL><p></DL>",
    )
    .unwrap();
    let mut db = Library::open(tmp.0.join("db")).unwrap();
    db.add_bookmark(None, "x", Some("https://x.example.test"))
        .unwrap();
    let mut s = Session::default();
    assert!(s
        .handle(&mut db, &request("import-commit", json!({})))
        .is_err());
    let p = call(&mut s, &mut db, "import-preview", json!({"path": file}));
    assert_eq!(p["format"], "html");
    assert_eq!(p["counts"], json!({"folders":1,"bookmarks":2}));
    assert_eq!(p["warnings"][0]["count"], 1);
    assert_eq!(p["library_empty"], false);
    assert_eq!(p["report"]["duplicates"], 1);
    assert_eq!(p["report"]["bookmarks"], 1, "duplicates skipped by default");
    let anyway = call(
        &mut s,
        &mut db,
        "import-plan",
        json!({"skip_duplicates":false}),
    );
    assert_eq!(anyway["report"]["bookmarks"], 2);
    let done = call(
        &mut s,
        &mut db,
        "import-commit",
        json!({"folder_title":"Imported – export.html"}),
    );
    assert_eq!(done["changed"], true);
    let tree = call(&mut s, &mut db, "tree", json!({}));
    assert_eq!(tree["tree"][1]["title"], "Imported – export.html");
    assert_eq!(tree["tree"][1]["children"][0]["children"][0]["title"], "Y");
    assert!(s
        .handle(&mut db, &request("import-plan", json!({})))
        .is_err());
}

#[test]
fn history_search_and_deletions() {
    let tmp = Temp::new();
    let mut db = Library::open(tmp.0.join("db")).unwrap();
    for (i, (url, t)) in [
        ("https://a.example.test/1", 100),
        ("https://b.example.test/2", 200),
        ("https://other.test/3", 300),
        ("https://other.test/4", 400),
    ]
    .iter()
    .enumerate()
    {
        let v = Visit {
            key: PageKey {
                tab: TabId(1),
                load: LoadId(i as u64),
            },
            url: url.to_string(),
            title: format!("Page {i}"),
        };
        db.record_at(&v, *t).unwrap();
    }
    let mut s = Session::default();
    let all = call(&mut s, &mut db, "history", json!({"query":""}));
    assert_eq!(all["entries"].as_array().unwrap().len(), 4);
    assert_eq!(all["entries"][0]["time_us"], 400);
    let first = all["entries"][0]["id"].clone();
    assert_eq!(
        call(&mut s, &mut db, "history-delete", json!({"ids":[first]}))["deleted"],
        1
    );
    assert_eq!(
        call(
            &mut s,
            &mut db,
            "history-delete-site",
            json!({"host":"example.test"})
        )["deleted"],
        2
    );
    assert_eq!(
        call(
            &mut s,
            &mut db,
            "history-delete-range",
            json!({"start_us":0,"end_us":350})
        )["deleted"],
        1
    );
    assert!(call(&mut s, &mut db, "history", json!({}))["entries"]
        .as_array()
        .unwrap()
        .is_empty());
}

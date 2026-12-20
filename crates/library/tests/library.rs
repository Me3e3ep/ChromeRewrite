use contracts::services::History;
use contracts::{LoadId, PageKey, TabId, Visit};
use library::{preview_bookmarks, preview_history, Library};
use std::{
    path::PathBuf,
    sync::atomic::{AtomicUsize, Ordering},
};
static NEXT: AtomicUsize = AtomicUsize::new(0);
struct Temp(PathBuf);
impl Temp {
    fn new() -> Self {
        let path = std::env::temp_dir().join(format!(
            "library-fixture-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        std::fs::create_dir(&path).unwrap();
        Self(path)
    }
    fn file(&self, name: &str) -> PathBuf {
        self.0.join(name)
    }
}
impl Drop for Temp {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}
fn visit(load: u64, url: &str, title: &str) -> Visit {
    Visit {
        key: PageKey {
            tab: TabId(1),
            load: LoadId(load),
        },
        url: url.into(),
        title: title.into(),
    }
}
#[test]
fn durable_history_search_and_selective_deletion() {
    let tmp = Temp::new();
    let path = tmp.file("library.sqlite");
    let mut db = Library::open(&path).unwrap();
    let a = visit(1, "https://example.test/a", "Alpha");
    db.record_at(&a, 10).unwrap();
    db.record_at(&a, 10).unwrap();
    db.record_at(&visit(2, "https://sub.example.test/b", "Beta"), 20)
        .unwrap();
    db.record_at(&visit(3, "https://notexample.test/c", "Gamma"), 30)
        .unwrap();
    assert_eq!(db.search("alpha", 10).unwrap().len(), 1);
    assert_eq!(db.search("/b", 10).unwrap().len(), 1);
    drop(db);
    let mut db = Library::open(path).unwrap();
    assert_eq!(db.delete_range(10, 20).unwrap(), 1);
    assert_eq!(db.delete_site("example.test").unwrap(), 1);
    assert_eq!(db.search("", 10).unwrap()[0].title, "Gamma");
}
#[test]
fn read_only_migration_and_ordered_folders() {
    let tmp = Temp::new();
    let bookmarks = tmp.file("Bookmarks");
    let json = r#"{"roots":{"bookmark_bar":{"id":"1","type":"folder","name":"Bar","children":[{"id":"2","type":"folder","name":"Nested","children":[{"id":"3","type":"url","name":"Z","url":"https://z.test"},{"id":"4","type":"url","name":"A","url":"https://a.test"}]},{"id":"5","type":"url","name":"Bad","url":"javascript:alert(1)"}]}}}"#;
    std::fs::write(&bookmarks, json).unwrap();
    let history = tmp.file("History");
    let source = rusqlite::Connection::open(&history).unwrap();
    source.execute_batch("CREATE TABLE urls(id INTEGER PRIMARY KEY,url TEXT,title TEXT); CREATE TABLE visits(id INTEGER PRIMARY KEY,url INTEGER,visit_time INTEGER); INSERT INTO urls VALUES(1,'https://z.test','Z'); INSERT INTO visits VALUES(1,1,11644473600000042);").unwrap();
    drop(source);
    let before = std::fs::read(&history).unwrap();
    let mut preview = preview_bookmarks(&bookmarks).unwrap();
    assert_eq!(preview.warnings.len(), 1);
    preview.visits = preview_history(&history).unwrap().visits;
    assert_eq!(preview.visits[0].time_us, 42);
    let mut db = Library::open(tmp.file("dest")).unwrap();
    db.import("fixture", &preview).unwrap();
    db.import("fixture", &preview).unwrap();
    let tree = db.bookmarks().unwrap();
    assert_eq!(tree.len(), 1);
    assert_eq!(
        tree[0].children[0]
            .children
            .iter()
            .map(|b| b.title.as_str())
            .collect::<Vec<_>>(),
        vec!["Z", "A"]
    );
    assert_eq!(db.search("", 10).unwrap().len(), 1);
    assert_eq!(std::fs::read(bookmarks).unwrap(), json.as_bytes());
    assert_eq!(std::fs::read(history).unwrap(), before);
}
#[test]
fn reorder_validates_siblings_and_deletes_subtree() {
    let tmp = Temp::new();
    let mut db = Library::open(tmp.file("db")).unwrap();
    let folder = db.add_bookmark(None, "Folder", None).unwrap();
    let a = db
        .add_bookmark(Some(folder), "A", Some("https://a.test"))
        .unwrap();
    let b = db
        .add_bookmark(Some(folder), "B", Some("https://b.test"))
        .unwrap();
    assert!(db.reorder(Some(folder), &[a, a]).is_err());
    db.reorder(Some(folder), &[b, a]).unwrap();
    assert_eq!(db.bookmarks().unwrap()[0].children[0].id, b);
    db.delete_bookmark(folder).unwrap();
    assert!(db.bookmarks().unwrap().is_empty());
}
#[test]
fn timestamped_visits_survive_restart_with_idempotent_replay() {
    let tmp = Temp::new();
    let path = tmp.file("db");
    let v = visit(1, "https://example.test", "Example");
    {
        let mut db = Library::open(&path).unwrap();
        db.record_at(&v, 10).unwrap();
        db.record_at(&v, 10).unwrap();
    }
    {
        let mut db = Library::open(&path).unwrap();
        db.record_at(&v, 20).unwrap();
        db.record_at(&v, 10).unwrap();
        db.record_at(&v, 20).unwrap();
        assert_eq!(db.search("", 10).unwrap().len(), 2);
    }
}
#[test]
fn durable_navigation_id_replays_across_restart() {
    let tmp = Temp::new();
    let path = tmp.file("db");
    let v = visit(1, "https://example.test", "Example");
    {
        let mut db = Library::open(&path).unwrap();
        db.record_event("session-a/nav-1", &v, 10).unwrap();
    }
    let mut db = Library::open(&path).unwrap();
    db.record_event("session-a/nav-1", &v, 10).unwrap();
    db.record_event("session-b/nav-1", &v, 20).unwrap();
    assert_eq!(db.search("", 10).unwrap().len(), 2);
}

use contracts::{LoadId, PageKey, TabId, Visit};
use library::{
    normalize_url, parse_bookmarks_html, preview_bookmark_file, Bookmark, ImportOptions,
    ImportReport, ImportTarget, Library,
};
use std::{
    path::PathBuf,
    sync::atomic::{AtomicUsize, Ordering},
};

static NEXT: AtomicUsize = AtomicUsize::new(0);
struct Temp(PathBuf);
impl Temp {
    fn new() -> Self {
        let path = std::env::temp_dir().join(format!(
            "library-manage-{}-{}",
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

fn titles(list: &[Bookmark]) -> Vec<&str> {
    list.iter().map(|b| b.title.as_str()).collect()
}

const CHROME_JSON: &str = r#"{"roots":{
 "bookmark_bar":{"id":"1","type":"folder","name":"Bar","children":[
  {"id":"2","type":"folder","name":"A","children":[
   {"id":"3","type":"url","name":"x","url":"https://x.example.test/"},
   {"id":"4","type":"url","name":"y","url":"https://y.example.test/"}]}]},
 "other":{"id":"5","type":"folder","name":"Other","children":[
  {"id":"6","type":"folder","name":"B","children":[
   {"id":"7","type":"url","name":"z","url":"https://z.example.test/"}]}]}}}"#;

const NETSCAPE: &str = r#"<!DOCTYPE NETSCAPE-Bookmark-file-1>
<!-- This is an automatically generated file. -->
<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
<TITLE>Bookmarks</TITLE>
<H1>Bookmarks</H1>
<DL><p>
    <DT><H3 ADD_DATE="1" PERSONAL_TOOLBAR_FOLDER="true">Toolbar &amp; more</H3>
    <DL><p>
        <DT><A HREF="HTTPS://X.Example.Test/#frag" ADD_DATE="2">Same as x</A>
        <DT><A HREF="https://w.example.test/?q=1&amp;r=2">W &lt;3</A>
        <DT><H3>Empty</H3>
        <DT><A HREF="javascript:alert(1)">Bad</A>
    </DL><p>
    <DT><A HREF='https://top.example.test/'>Top
      level</A>
    <DD>Ignored description
</DL><p>
"#;

#[test]
fn chrome_acceptance_import_dedupe_reorder_undo_and_tombstones() {
    let tmp = Temp::new();
    let path = tmp.file("db");
    let json = tmp.file("Bookmarks");
    std::fs::write(&json, CHROME_JSON).unwrap();
    let preview = preview_bookmark_file(&json).unwrap();
    let mut db = Library::open(&path).unwrap();
    let options = ImportOptions {
        target: ImportTarget::NewFolder("Imported".into()),
        skip_duplicates: true,
        restore_deleted: false,
    };
    let planned = db.plan_import("chrome", &preview, &options).unwrap();
    assert_eq!(
        planned,
        ImportReport {
            folders: 4,
            bookmarks: 3,
            ..Default::default()
        }
    );
    assert!(db.bookmarks().unwrap().is_empty(), "planning never writes");
    assert_eq!(
        db.import_with("chrome", &preview, &options).unwrap(),
        planned
    );
    // Importing twice adds nothing and creates no second target folder.
    let again = db.import_with("chrome", &preview, &options).unwrap();
    assert_eq!(
        (again.folders, again.bookmarks, again.already_imported),
        (0, 0, 7)
    );
    let tree = db.bookmarks().unwrap();
    assert_eq!(titles(&tree), ["Imported"]);
    assert_eq!(titles(&tree[0].children), ["Bar", "Other"]);
    let a = &tree[0].children[0].children[0];
    assert_eq!(titles(&a.children), ["x", "y"]);

    // An HTML export with the same x flags one duplicate.
    let html = tmp.file("bookmarks.html");
    std::fs::write(&html, NETSCAPE).unwrap();
    let html_preview = preview_bookmark_file(&html).unwrap();
    let report = db
        .plan_import("safari", &html_preview, &ImportOptions::default())
        .unwrap();
    assert_eq!(report.duplicates, 1);
    assert_eq!(report.bookmarks, 3, "import anyway keeps the duplicate");

    // Reorder y before x and restart: the order holds.
    let (x, y) = (a.children[0].id, a.children[1].id);
    db.reorder(Some(a.id), &[y, x]).unwrap();
    drop(db);
    let mut db = Library::open(&path).unwrap();
    let a_id = a.id;
    let bar = db.bookmarks().unwrap()[0].children[0].clone();
    assert_eq!(titles(&bar.children[0].children), ["y", "x"]);

    // Delete folder A and undo: same position, same children, same IDs.
    let before = db.bookmarks().unwrap();
    let deleted = db.remove_bookmark(a_id).unwrap().unwrap();
    assert_eq!(
        (deleted.count(), deleted.is_folder(), deleted.title()),
        (3, true, "A")
    );
    assert!(db.bookmarks().unwrap()[0].children[0].children.is_empty());
    assert_eq!(db.deleted_imports("chrome").unwrap(), 3);
    db.restore_bookmarks(&deleted).unwrap();
    assert_eq!(db.bookmarks().unwrap(), before);
    assert_eq!(db.deleted_imports("chrome").unwrap(), 0);

    // Delete z and re-import: z stays deleted unless restore is chosen.
    let other = &before[0].children[1];
    let z = other.children[0].children[0].id;
    db.delete_bookmark(z).unwrap();
    let report = db.import_with("chrome", &preview, &options).unwrap();
    assert_eq!((report.bookmarks, report.deleted), (0, 1));
    assert!(db
        .bookmarks_for_url("https://z.example.test")
        .unwrap()
        .is_empty());
    let restore = ImportOptions {
        restore_deleted: true,
        ..options.clone()
    };
    let report = db.import_with("chrome", &preview, &restore).unwrap();
    assert_eq!((report.bookmarks, report.deleted), (1, 1));
    let found = db.bookmarks_for_url("https://Z.example.test/#top").unwrap();
    assert_eq!(found.len(), 1);
    assert_eq!(found[0].parent, Some(other.children[0].id));
    assert_eq!(db.deleted_imports("chrome").unwrap(), 0);
}

#[test]
fn netscape_html_parses_folders_entities_and_warnings() {
    let preview = parse_bookmarks_html(NETSCAPE);
    assert_eq!(preview.warnings, ["Unsupported bookmark URL"]);
    let top = &preview.bookmarks;
    assert_eq!(top.len(), 2);
    assert_eq!(top[0].title, "Toolbar & more");
    assert_eq!(top[0].url, None);
    let kids: Vec<_> = top[0]
        .children
        .iter()
        .map(|n| (n.title.as_str(), n.url.as_deref()))
        .collect();
    assert_eq!(
        kids,
        [
            ("Same as x", Some("HTTPS://X.Example.Test/#frag")),
            ("W <3", Some("https://w.example.test/?q=1&r=2")),
            ("Empty", None),
        ]
    );
    assert_eq!(top[1].title, "Top level");
    // Source IDs are stable across re-exports and unique for repeats.
    let again = parse_bookmarks_html(NETSCAPE);
    assert_eq!(again.bookmarks[1].source_id, top[1].source_id);
    let repeated = parse_bookmarks_html(
        "<DL><DT><A HREF=\"https://a.test/\">1</A><DT><A HREF=\"https://a.test/\">2</A></DL>",
    );
    assert_eq!(repeated.bookmarks.len(), 2);
    assert_ne!(
        repeated.bookmarks[0].source_id,
        repeated.bookmarks[1].source_id
    );
}

#[test]
fn netscape_html_tolerates_truncation_depth_and_untitled_lists() {
    let truncated =
        parse_bookmarks_html("<DL><DT><H3>F</H3><DL><DT><A HREF=\"https://a.test/\">A</A>");
    assert_eq!(truncated.bookmarks[0].title, "F");
    assert_eq!(truncated.bookmarks[0].children.len(), 1);
    assert!(truncated
        .warnings
        .contains(&"Unclosed bookmark folder".to_string()));
    let deep = format!(
        "<DL>{}<DT><A HREF=\"https://deep.test/\">D</A>{}</DL><DT><A HREF=\"https://after.test/\">After</A>",
        "<DT><H3>F</H3><DL>".repeat(70),
        "</DL>".repeat(70)
    );
    let deep = parse_bookmarks_html(&deep);
    assert!(deep
        .warnings
        .contains(&"Bookmark nesting exceeds limit".to_string()));
    let mut depth = 0;
    let mut node = &deep.bookmarks[0];
    while let Some(child) = node.children.first() {
        depth += 1;
        node = child;
    }
    assert!(depth <= 64);
    assert_eq!(deep.bookmarks.last().unwrap().title, "After");
    let flat = parse_bookmarks_html(
        "<DL><DL><DT><A HREF=\"https://inner.test/\">Inner</A></DL><DT><A HREF=\"https://b.test\">B</A></DL>",
    );
    assert_eq!(flat.bookmarks.len(), 2);
    assert_eq!(flat.bookmarks[0].title, "Inner");
    assert!(parse_bookmarks_html("").bookmarks.is_empty());
}

#[test]
fn file_detection_rejects_unknown_formats() {
    let tmp = Temp::new();
    let path = tmp.file("notes.txt");
    std::fs::write(&path, "just some text").unwrap();
    assert!(preview_bookmark_file(&path).is_err());
    std::fs::write(&path, format!("\u{feff}  {NETSCAPE}")).unwrap();
    assert_eq!(preview_bookmark_file(&path).unwrap().bookmarks.len(), 2);
}

#[test]
fn move_across_folders_validates_and_compacts() {
    let tmp = Temp::new();
    let mut db = Library::open(tmp.file("db")).unwrap();
    let f1 = db.add_bookmark(None, "F1", None).unwrap();
    let f2 = db.add_bookmark(None, "F2", None).unwrap();
    let a = db
        .add_bookmark(Some(f1), "a", Some("https://a.test"))
        .unwrap();
    let b = db
        .add_bookmark(Some(f1), "b", Some("https://b.test"))
        .unwrap();
    let c = db
        .add_bookmark(Some(f2), "c", Some("https://c.test"))
        .unwrap();
    db.move_bookmark(a, Some(f2), 0).unwrap();
    let tree = db.bookmarks().unwrap();
    assert_eq!(titles(&tree[0].children), ["b"]);
    assert_eq!(titles(&tree[1].children), ["a", "c"]);
    db.move_bookmark(a, Some(f2), 9).unwrap();
    assert_eq!(titles(&db.bookmarks().unwrap()[1].children), ["c", "a"]);
    db.move_bookmark(f2, Some(f1), 0).unwrap();
    assert!(db.move_bookmark(f1, Some(f2), 0).is_err(), "no cycles");
    assert!(db.move_bookmark(f1, Some(f1), 0).is_err());
    assert!(
        db.move_bookmark(a, Some(c), 0).is_err(),
        "parent must be a folder"
    );
    assert!(db.move_bookmark(999, None, 0).is_err());
    db.move_bookmark(b, None, 0).unwrap();
    let tree = db.bookmarks().unwrap();
    assert_eq!(titles(&tree), ["b", "F1"]);
    assert_eq!(titles(&tree[1].children), ["F2"]);
    // Undo after the original folder is gone falls back to the top level.
    let gone = db.remove_bookmark(c).unwrap().unwrap();
    db.delete_bookmark(f2).unwrap();
    db.restore_bookmarks(&gone).unwrap();
    assert_eq!(titles(&db.bookmarks().unwrap()), ["b", "F1", "c"]);
    assert!(db.remove_bookmark(999).unwrap().is_none());
}

#[test]
fn edit_and_url_matching() {
    let tmp = Temp::new();
    let mut db = Library::open(tmp.file("db")).unwrap();
    let f = db.add_bookmark(None, "F", None).unwrap();
    let a = db
        .add_bookmark(None, "a", Some("https://Example.test/path?q=1#x"))
        .unwrap();
    assert_eq!(
        normalize_url("HTTPS://EXAMPLE.test:443/path?q=1#y").as_deref(),
        Some("https://example.test/path?q=1")
    );
    assert_eq!(
        db.bookmarks_for_url("https://example.test/path?q=1")
            .unwrap()[0]
            .id,
        a
    );
    assert!(db
        .bookmarks_for_url("https://example.test/path?q=2")
        .unwrap()
        .is_empty());
    assert!(db.bookmarks_for_url("not a url").unwrap().is_empty());
    db.update_bookmark(a, "Renamed", Some("https://example.test/new"))
        .unwrap();
    assert_eq!(
        db.bookmarks_for_url("https://example.test/new").unwrap()[0].title,
        "Renamed"
    );
    assert!(db.update_bookmark(a, "x", Some("javascript:1")).is_err());
    assert!(db.update_bookmark(a, "x", None).is_err());
    assert!(db.update_bookmark(f, "x", Some("https://a.test")).is_err());
    db.update_bookmark(f, "Folder", None).unwrap();
    assert_eq!(db.bookmarks().unwrap()[0].title, "Folder");
    assert!(db.update_bookmark(999, "x", None).is_err());
}

#[test]
fn import_into_folder_and_skips_duplicates_within_file() {
    let tmp = Temp::new();
    let mut db = Library::open(tmp.file("db")).unwrap();
    let target = db.add_bookmark(None, "Target", None).unwrap();
    let leaf = db
        .add_bookmark(None, "leaf", Some("https://leaf.test"))
        .unwrap();
    db.add_bookmark(None, "existing", Some("https://w.example.test/?q=1&r=2"))
        .unwrap();
    let preview = parse_bookmarks_html(NETSCAPE);
    assert!(db
        .plan_import(
            "html",
            &preview,
            &ImportOptions {
                target: ImportTarget::Folder(leaf),
                ..Default::default()
            }
        )
        .is_err());
    let options = ImportOptions {
        target: ImportTarget::Folder(target),
        skip_duplicates: true,
        restore_deleted: false,
    };
    let report = db.import_with("html", &preview, &options).unwrap();
    // x (new), w (duplicate, skipped), Empty (kept), top (new).
    assert_eq!(
        (report.folders, report.bookmarks, report.duplicates),
        (2, 2, 1)
    );
    let tree = db.bookmarks().unwrap();
    assert_eq!(titles(&tree[0].children), ["Toolbar & more", "Top level"]);
    assert_eq!(
        titles(&tree[0].children[0].children),
        ["Same as x", "Empty"]
    );
    // A folder emptied only by skipped duplicates is not created.
    let dupes = parse_bookmarks_html(
        "<DL><DT><H3>D</H3><DL><DT><A HREF=\"https://leaf.test/\">L</A></DL></DL>",
    );
    let r = db.import_with("dupes", &dupes, &options).unwrap();
    assert_eq!((r.folders, r.bookmarks, r.duplicates), (0, 0, 1));
    assert_eq!(db.bookmarks().unwrap()[0].children.len(), 2);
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
fn history_entries_and_selected_deletion() {
    let tmp = Temp::new();
    let mut db = Library::open(tmp.file("db")).unwrap();
    db.record_at(&visit(1, "https://a.example.test/1", "Alpha"), 10)
        .unwrap();
    db.record_at(&visit(2, "https://b.example.test/2", "Beta"), 20)
        .unwrap();
    db.record_at(&visit(3, "https://c.other.test/3", "Gamma"), 30)
        .unwrap();
    let all = db.history("", 10).unwrap();
    assert_eq!(
        all.iter().map(|e| e.time_us).collect::<Vec<_>>(),
        [30, 20, 10]
    );
    assert_eq!(all[0].host, "c.other.test");
    let found = db.history("BETA", 10).unwrap();
    assert_eq!(found.len(), 1);
    assert_eq!(db.history("", 1).unwrap().len(), 1);
    assert_eq!(db.delete_visit(found[0].id).unwrap(), 1);
    assert_eq!(db.delete_visit(found[0].id).unwrap(), 0);
    assert_eq!(db.delete_visits(&[all[0].id, all[2].id, 12345]).unwrap(), 2);
    assert!(db.history("", 10).unwrap().is_empty());
}

//! Netscape bookmark HTML, as exported by Chrome, Safari, Firefox and Edge.
use crate::{supported, ImportNode, Preview};
use std::collections::HashMap;

const MAX_DEPTH: usize = 64;

struct Frame {
    title: String,
    path: String,
    children: Vec<ImportNode>,
    /// A `<DL>` without a heading: its items belong to the enclosing folder.
    transparent: bool,
}

enum Capture {
    Heading(String),
    Link { href: Option<String>, text: String },
}

struct Parser {
    stack: Vec<Frame>,
    pending: Option<String>,
    capture: Option<Capture>,
    opened: bool,
    seen: HashMap<String, usize>,
    warnings: Vec<String>,
    too_deep: usize,
}

fn decode(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let mut rest = raw;
    while let Some(i) = rest.find('&') {
        out.push_str(&rest[..i]);
        rest = &rest[i..];
        let end = rest[1..]
            .bytes()
            .take(10)
            .position(|b| b == b';')
            .map(|e| e + 1);
        let decoded = end.and_then(|e| {
            let name = &rest[1..e];
            let c = match name {
                "amp" => '&',
                "lt" => '<',
                "gt" => '>',
                "quot" => '"',
                "apos" => '\'',
                "nbsp" => '\u{a0}',
                _ => {
                    let n = name.strip_prefix('#')?;
                    let code = match n.strip_prefix(['x', 'X']) {
                        Some(hex) => u32::from_str_radix(hex, 16).ok()?,
                        None => n.parse().ok()?,
                    };
                    char::from_u32(code)?
                }
            };
            Some((c, e))
        });
        match decoded {
            Some((c, e)) => {
                out.push(c);
                rest = &rest[e + 1..];
            }
            None => {
                out.push('&');
                rest = &rest[1..];
            }
        }
    }
    out.push_str(rest);
    out
}

fn collapse(text: &str) -> String {
    decode(text)
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

/// Parse a tag body (between `<` and `>`) into a lowercase name, a closing
/// flag and lowercase-named attributes.
fn tag(body: &str) -> (String, bool, Vec<(String, String)>) {
    let body = body.trim();
    let (closing, body) = match body.strip_prefix('/') {
        Some(b) => (true, b),
        None => (false, body),
    };
    let name_end = body
        .find(|c: char| c.is_whitespace() || c == '/')
        .unwrap_or(body.len());
    let name = body[..name_end].to_ascii_lowercase();
    let mut attrs = Vec::new();
    let mut rest = &body[name_end..];
    loop {
        rest = rest.trim_start_matches(|c: char| c.is_whitespace() || c == '/');
        if rest.is_empty() {
            break;
        }
        let key_end = rest
            .find(|c: char| c.is_whitespace() || c == '=')
            .unwrap_or(rest.len());
        let key = rest[..key_end].to_ascii_lowercase();
        rest = rest[key_end..].trim_start();
        let mut value = String::new();
        if let Some(r) = rest.strip_prefix('=') {
            let r = r.trim_start();
            if let Some(q) = r.chars().next().filter(|c| *c == '"' || *c == '\'') {
                let inner = &r[1..];
                let end = inner.find(q).unwrap_or(inner.len());
                value = decode(&inner[..end]);
                rest = inner.get(end + 1..).unwrap_or("");
            } else {
                let end = r.find(char::is_whitespace).unwrap_or(r.len());
                value = decode(&r[..end]);
                rest = &r[end..];
            }
        }
        if key.is_empty() {
            break;
        }
        attrs.push((key, value));
    }
    (name, closing, attrs)
}

impl Parser {
    fn top(&mut self) -> &mut Frame {
        self.stack.last_mut().expect("root frame")
    }
    fn unique(&mut self, id: String) -> String {
        let n = self.seen.entry(id.clone()).or_default();
        *n += 1;
        if *n == 1 {
            id
        } else {
            format!("{id}#{n}")
        }
    }
    fn folder_path(&self, title: &str) -> String {
        format!("{}\u{1f}{title}", self.stack.last().map_or("", |f| &f.path))
    }
    fn flush_pending(&mut self) {
        if let Some(title) = self.pending.take() {
            let path = self.folder_path(&title);
            let source_id = self.unique(format!("html:f:{path}"));
            self.top().children.push(ImportNode {
                source_id,
                title,
                url: None,
                children: vec![],
            });
        }
    }
    fn push(&mut self, title: String, transparent: bool) {
        let path = if transparent {
            self.stack.last().map_or(String::new(), |f| f.path.clone())
        } else {
            self.folder_path(&title)
        };
        self.stack.push(Frame {
            title,
            path,
            children: vec![],
            transparent,
        });
    }
    fn pop(&mut self) {
        if self.stack.len() <= 1 {
            return;
        }
        let frame = self.stack.pop().expect("nonroot frame");
        if frame.transparent {
            self.top().children.extend(frame.children);
        } else {
            let source_id = self.unique(format!("html:f:{}", frame.path));
            self.top().children.push(ImportNode {
                source_id,
                title: frame.title,
                url: None,
                children: frame.children,
            });
        }
    }
    fn open_list(&mut self) {
        if self.too_deep > 0 || self.stack.len() > MAX_DEPTH {
            if self.too_deep == 0 {
                self.warnings.push("Bookmark nesting exceeds limit".into());
            }
            self.pending = None;
            self.too_deep += 1;
            return;
        }
        match self.pending.take() {
            Some(title) => self.push(title, false),
            None if !self.opened && self.stack.len() == 1 => self.opened = true,
            None => self.push(String::new(), true),
        }
    }
    fn close_list(&mut self) {
        if self.too_deep > 0 {
            self.too_deep -= 1;
            return;
        }
        self.flush_pending();
        self.pop();
    }
    fn link(&mut self, href: Option<String>, text: String) {
        if self.too_deep > 0 {
            return;
        }
        match href.filter(|u| supported(u)) {
            Some(url) => {
                let id = format!(
                    "html:u:{}\u{1f}{url}",
                    self.stack.last().map_or("", |f| &f.path)
                );
                let source_id = self.unique(id);
                let title = if text.is_empty() { url.clone() } else { text };
                self.top().children.push(ImportNode {
                    source_id,
                    title,
                    url: Some(url),
                    children: vec![],
                });
            }
            None => self.warnings.push("Unsupported bookmark URL".into()),
        }
    }
    fn element(&mut self, body: &str) {
        let (name, closing, attrs) = tag(body);
        match (name.as_str(), closing) {
            ("h3", false) => {
                self.flush_pending();
                self.capture = Some(Capture::Heading(String::new()));
            }
            ("h3", true) => {
                if let Some(Capture::Heading(text)) = self.capture.take() {
                    self.pending = Some(collapse(&text));
                }
            }
            ("a", false) => {
                self.flush_pending();
                let href = attrs
                    .into_iter()
                    .find(|(k, _)| k == "href")
                    .map(|(_, v)| v.trim().to_owned());
                self.capture = Some(Capture::Link {
                    href,
                    text: String::new(),
                });
            }
            ("a", true) => {
                if let Some(Capture::Link { href, text }) = self.capture.take() {
                    self.link(href, collapse(&text));
                }
            }
            ("dl", false) => self.open_list(),
            ("dl", true) => self.close_list(),
            ("dt", false) => self.flush_pending(),
            _ => {}
        }
    }
    fn text(&mut self, text: &str) {
        match &mut self.capture {
            Some(Capture::Heading(t)) | Some(Capture::Link { text: t, .. }) => t.push_str(text),
            None => {}
        }
    }
}

/// Parse Netscape bookmark HTML. The outer list becomes the top level.
/// Source IDs derive from folder titles and URLs so re-exports keep them.
pub fn parse_bookmarks_html(input: &str) -> Preview {
    let mut p = Parser {
        stack: vec![Frame {
            title: String::new(),
            path: String::new(),
            children: vec![],
            transparent: true,
        }],
        pending: None,
        capture: None,
        opened: false,
        seen: HashMap::new(),
        warnings: vec![],
        too_deep: 0,
    };
    let mut rest = input;
    while let Some(lt) = rest.find('<') {
        p.text(&rest[..lt]);
        rest = &rest[lt + 1..];
        if let Some(r) = rest.strip_prefix("!--") {
            rest = r.find("-->").map_or("", |e| &r[e + 3..]);
            continue;
        }
        if rest.starts_with(['!', '?']) {
            rest = rest.find('>').map_or("", |e| &rest[e + 1..]);
            continue;
        }
        // Find the closing '>' outside quoted attribute values.
        let mut quote = None;
        let mut end = None;
        for (i, c) in rest.char_indices() {
            match (quote, c) {
                (Some(q), c) if c == q => quote = None,
                (Some(_), _) => {}
                (None, '"' | '\'') => quote = Some(c),
                (None, '>') => {
                    end = Some(i);
                    break;
                }
                _ => {}
            }
        }
        let Some(end) = end else {
            p.warnings.push("Truncated bookmark file".into());
            rest = "";
            break;
        };
        let body = &rest[..end];
        rest = &rest[end + 1..];
        // Text inside <title>, <h1> and similar is ignored because no capture is open.
        if body.starts_with(|c: char| c.is_ascii_alphabetic() || c == '/') {
            p.element(body);
        }
    }
    p.text(rest);
    if p.capture.take().is_some() {
        p.warnings.push("Unterminated bookmark entry".into());
    }
    if p.stack.len() > 1 {
        p.warnings.push("Unclosed bookmark folder".into());
    }
    p.too_deep = 0;
    while p.stack.len() > 1 {
        p.flush_pending();
        p.pop();
    }
    p.flush_pending();
    let root = p.stack.pop().expect("root frame");
    Preview {
        bookmarks: root.children,
        visits: vec![],
        warnings: p.warnings,
    }
}

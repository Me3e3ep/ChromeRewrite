//! AppKit owns the main loop. All callbacks arrive on the main thread.
//! The native adapter copies borrowed strings and queues completions to avoid reentry.
use crate::services::Services;
use contracts::{Command, Effect, LoadId, PageKey, TabId};
use engine::{Backend, Engine};
use recovery::{DraftIdentity, ReadingPosition};
use shell::{parse_command, parse_page_control, render_line, PageControl};
use std::{
    cell::RefCell,
    ffi::{c_char, CStr, CString},
};
use tabs::Tabs;

type DraftReply = extern "C" fn(*mut std::ffi::c_void, *const c_char);
type DraftAction = extern "C" fn(
    *const c_char,
    *const c_char,
    *const c_char,
    *mut std::ffi::c_void,
    DraftReply,
) -> bool;
type Report = extern "C" fn(u64, u64, *const c_char, *const c_char, bool, bool);
unsafe extern "C" {
    fn browser_run(
        command: extern "C" fn(*const c_char),
        report: Report,
        draft: DraftAction,
        smoke: bool,
        rules: *const c_char,
    ) -> i32;
    fn update_menus(json: *const c_char);
    fn user_notice(message: *const c_char);
    fn page_open(tab: u64, load: u64, url: *const c_char);
    fn pdf_capture(load: u64, pos: *mut ReadingPosition) -> *const c_char;
    fn pdf_pending(load: u64) -> *const c_char;
    fn pdf_restore(load: u64, pos: *const ReadingPosition);
    fn page_close(load: u64);
    fn page_control(load: u64, action: i32);
    fn present_window(snapshot: *const c_char, load: u64);
    fn dismiss_window(id: u64);
}

struct Native;
impl Backend for Native {
    fn open(&mut self, key: &PageKey, url: &str) -> Result<(), String> {
        let url = CString::new(url).map_err(|_| "Invalid URL")?;
        unsafe { page_open(key.tab.0, key.load.0, url.as_ptr()) };
        Ok(())
    }
    fn close(&mut self, key: &PageKey) -> Result<(), String> {
        unsafe { page_close(key.load.0) };
        Ok(())
    }
}

struct Browser {
    services: Services,
    tabs: Tabs,
    engine: Engine<Native>,
}

impl Browser {
    fn save_positions(&mut self, windows: Vec<contracts::WindowSnapshot>, leaving_only: bool) {
        for w in windows {
            if let Some(t) = w.tabs.iter().find(|t| Some(t.id) == w.selected) {
                if leaving_only
                    && self.tabs.window(w.id).is_some_and(|now| {
                        now.selected == Some(t.id)
                            && now
                                .tabs
                                .iter()
                                .any(|tab| tab.id == t.id && tab.load == t.load)
                    })
                {
                    continue;
                }
                let mut pos = ReadingPosition::default();
                let raw = unsafe { pdf_capture(t.load.0, &mut pos) };
                if !raw.is_null() {
                    let url = unsafe { CStr::from_ptr(raw) }.to_string_lossy();
                    if !self.services.save_pdf(&url, pos) {
                        notice("Could not save PDF reading position. Check Keychain and profile access.");
                        break;
                    }
                }
            }
        }
    }
    fn render(&mut self) {
        let windows = self.tabs.windows();
        self.services.observe(&windows);
        for w in windows {
            let selected = w.tabs.iter().find(|t| Some(t.id) == w.selected);
            if let Some(t) = selected {
                let line = CString::new(render_line(&w)).expect("hex-encoded snapshot");
                unsafe { present_window(line.as_ptr(), t.load.0) };
                let raw = unsafe { pdf_pending(t.load.0) };
                if !raw.is_null() {
                    let url = unsafe { CStr::from_ptr(raw) }.to_string_lossy();
                    if let Some(pos) = self.services.pdf(&url) {
                        unsafe { pdf_restore(t.load.0, &pos) };
                    }
                }
            }
        }
    }

    fn dispatch(&mut self, cmd: Command) {
        let previous = self.tabs.windows();
        let source = match cmd {
            Command::MoveTo(w, ..) | Command::CloseTab(w, _) => Some(w),
            _ => None,
        };
        let effects = self.tabs.command(cmd);
        // The previous views are still attached until process applies the effects.
        self.save_positions(previous, true);
        if let Some(w) = source {
            if self.tabs.window(w).is_some_and(|win| win.tabs.is_empty()) {
                // An empty window has no recoverable contents.
                self.tabs.discard_empty_window(w);
                unsafe { dismiss_window(w.0) };
            }
        }
        self.process(effects);
    }
    fn process(&mut self, effects: Vec<Effect>) {
        for effect in effects {
            if let Effect::Page(request) = effect {
                if let Some(event) = self.engine.request(request) {
                    self.tabs.event(event);
                }
            }
        }
        self.render();
    }
    fn menus(&self) {
        let data = CString::new(self.services.menu().to_string()).expect("escaped JSON");
        unsafe { update_menus(data.as_ptr()) };
    }
    fn service(&mut self, line: &str) -> Result<(), &'static str> {
        let mut fields = line.split('\t');
        match fields.next().unwrap_or("") {
            "menus" => self.menus(),
            "bookmark" => {
                let window = fields
                    .next()
                    .and_then(|v| v.parse().ok())
                    .and_then(|id| self.tabs.window(contracts::WindowId(id)))
                    .ok_or("Open a window first.")?;
                let t = window
                    .tabs
                    .iter()
                    .find(|t| {
                        Some(t.id) == window.selected && t.state == contracts::PageState::Ready
                    })
                    .ok_or("Open a page first.")?;
                self.services.bookmark(&t.url, &t.title)?;
                self.menus();
            }
            "save-positions" => self.save_positions(self.tabs.windows(), false),
            "session-save" => {
                self.save_positions(self.tabs.windows(), false);
                self.services.save(self.tabs.windows())?;
                notice("Saved tab addresses and groups. Unsent text is not included.");
            }
            "session-restore" => {
                let windows = self.services.restore()?;
                let effects = self.tabs.append_session(windows);
                self.process(effects);
            }
            "diagnostics" => notice(&self.services.diagnostics(&self.tabs.windows())),
            _ => {}
        }
        Ok(())
    }
}
fn notice(msg: &str) {
    let msg = CString::new(msg).expect("static or numeric message");
    unsafe { user_notice(msg.as_ptr()) };
}
fn smoke_mode() -> bool {
    std::env::args().any(|a| a == "--smoke-test")
}
thread_local! {
    static APP:RefCell<Browser>=RefCell::new(Browser{services:Services::new(smoke_mode()),tabs:Tabs::default(),engine:Engine::new(Native)});
}

// Only the native menu supplies these strings. Copy the reply synchronously
// into a native review panel, never into script or the command channel.
extern "C" fn draft(
    account: *const c_char,
    conversation: *const c_char,
    text: *const c_char,
    context: *mut std::ffi::c_void,
    reply: DraftReply,
) -> bool {
    let id = DraftIdentity {
        origin: "https://chatgpt.com".into(),
        account: unsafe { CStr::from_ptr(account) }
            .to_string_lossy()
            .into_owned(),
        conversation: unsafe { CStr::from_ptr(conversation) }
            .to_string_lossy()
            .into_owned(),
        field: "prompt-textarea".into(),
    };
    let text = if text.is_null() {
        None
    } else {
        Some(unsafe { CStr::from_ptr(text) }.to_string_lossy())
    };
    match APP.with_borrow_mut(|app| app.services.draft(id, text.as_deref())) {
        Ok(Some(saved)) => {
            let Ok(value) = CString::new(saved) else {
                return false;
            };
            reply(context, value.as_ptr());
            true
        }
        Ok(None) => true,
        Err(message) => {
            notice(message);
            false
        }
    }
}

extern "C" fn command(input: *const c_char) {
    let line = unsafe { CStr::from_ptr(input) }.to_string_lossy();
    APP.with_borrow_mut(|app| {
        if let Some((w, id, action)) = parse_page_control(&line) {
            if let Some(tab) = app.tabs.window(w).and_then(|win| {
                win.tabs
                    .iter()
                    .find(|t| t.id == id && win.selected == Some(id))
            }) {
                let code = match action {
                    PageControl::Back => -1,
                    PageControl::Forward => 1,
                    PageControl::Reload => 0,
                };
                unsafe { page_control(tab.load.0, code) };
            }
        } else if let Some(cmd) = parse_command(&line) {
            app.dispatch(cmd);
        } else if let Err(message) = app.service(&line) {
            notice(message);
        }
    });
}

extern "C" fn report(
    tab: u64,
    load: u64,
    url: *const c_char,
    title: *const c_char,
    failed: bool,
    visit: bool,
) {
    let key = PageKey {
        tab: TabId(tab),
        load: LoadId(load),
    };
    let url = unsafe { CStr::from_ptr(url) }
        .to_string_lossy()
        .into_owned();
    let title = unsafe { CStr::from_ptr(title) }
        .to_string_lossy()
        .into_owned();
    APP.with_borrow_mut(|app| {
        if visit
            && !failed
            && app
                .tabs
                .windows()
                .iter()
                .flat_map(|w| &w.tabs)
                .any(|t| t.id == key.tab && t.load == key.load)
        {
            app.services.visit(key.clone(), &url, &title);
        }
        let event = if failed {
            app.engine.failed(&key, title)
        } else {
            app.engine.committed(&key, url, title)
        };
        if let Some(event) = event {
            app.tabs.event(event);
            app.render();
        }
    });
}

pub fn run() {
    let smoke = smoke_mode();
    let rules = APP.with_borrow_mut(|app| CString::new(app.services.rules()).unwrap());
    let status = unsafe { browser_run(command, report, draft, smoke, rules.as_ptr()) };
    if status != 0 {
        std::process::exit(status)
    }
}

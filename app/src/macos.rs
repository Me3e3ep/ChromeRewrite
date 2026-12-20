//! AppKit owns the main loop. All callbacks arrive on the main thread.
//! The native adapter copies borrowed strings and queues completions to avoid reentry.
use contracts::{Command, Effect, LoadId, PageKey, TabId};
use engine::{Backend, Engine};
use shell::{parse_command, parse_page_control, render_line, PageControl};
use std::{
    cell::RefCell,
    ffi::{c_char, CStr, CString},
};
use tabs::Tabs;

type Report = extern "C" fn(u64, u64, *const c_char, *const c_char, bool);
unsafe extern "C" {
    fn browser_run(command: extern "C" fn(*const c_char), report: Report, smoke: bool) -> i32;
    fn page_open(tab: u64, load: u64, url: *const c_char);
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
    tabs: Tabs,
    engine: Engine<Native>,
}

impl Browser {
    fn render(&self) {
        for w in self.tabs.windows() {
            let selected = w.tabs.iter().find(|t| Some(t.id) == w.selected);
            if let Some(t) = selected {
                let line = CString::new(render_line(&w)).expect("hex-encoded snapshot");
                unsafe { present_window(line.as_ptr(), t.load.0) };
            }
        }
    }

    fn dispatch(&mut self, cmd: Command) {
        let source = match cmd {
            Command::MoveTo(w, ..) | Command::CloseTab(w, _) => Some(w),
            _ => None,
        };
        let effects = self.tabs.command(cmd);
        if let Some(w) = source {
            if self.tabs.window(w).is_some_and(|win| win.tabs.is_empty()) {
                // An empty window has no recoverable contents.
                self.tabs.discard_empty_window(w);
                unsafe { dismiss_window(w.0) };
            }
        }
        for effect in effects {
            if let Effect::Page(request) = effect {
                if let Some(event) = self.engine.request(request) {
                    self.tabs.event(event);
                }
            }
        }
        self.render();
    }
}
thread_local! {
    static APP:RefCell<Browser>=RefCell::new(Browser{tabs:Tabs::default(),engine:Engine::new(Native)});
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
        }
    });
}

extern "C" fn report(tab: u64, load: u64, url: *const c_char, title: *const c_char, failed: bool) {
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
    let smoke = std::env::args().any(|a| a == "--smoke-test");
    let status = unsafe { browser_run(command, report, smoke) };
    if status != 0 {
        std::process::exit(status)
    }
}

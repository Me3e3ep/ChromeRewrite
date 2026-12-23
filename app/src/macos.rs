//! AppKit owns the main loop. All callbacks arrive on the main thread.
//! The native adapter copies borrowed strings and queues completions to avoid reentry.
use crate::services::{web_candidate, Services};
use contracts::{Activity, Command, Effect, LoadId, PageKey, PageRequest, SaveResult, TabId};
use engine::{Backend, Engine};
use recovery::{DraftIdentity, NavigationState, ReadingPosition};
use shell::{parse_command, parse_page_control, render_line_with, PageControl};
use std::{
    cell::RefCell,
    ffi::{c_char, CStr, CString},
};
use tabs::Tabs;

type DraftReply = extern "C" fn(*mut std::ffi::c_void, *const c_char);
type LibraryReply = extern "C" fn(*mut std::ffi::c_void, *const c_char);
type LibraryCall = extern "C" fn(*const c_char, *mut std::ffi::c_void, LibraryReply) -> bool;
// account, conversation, save, text (NULL on review), context, reply.
type DraftAction = extern "C" fn(
    *const c_char,
    *const c_char,
    bool,
    *const c_char,
    *mut std::ffi::c_void,
    DraftReply,
) -> bool;
type WebReady = extern "C" fn(
    u64,
    u64,
    *const c_char,
    f64,
    f64,
    f64,
    bool,
    *const u8,
    usize,
    *const c_char,
    *const c_char,
    u32,
);
type Report = extern "C" fn(u64, u64, *const c_char, *const c_char, bool, bool);
unsafe extern "C" {
    fn browser_run(
        command: extern "C" fn(*const c_char),
        report: Report,
        refresh: extern "C" fn() -> bool,
        draft: DraftAction,
        smoke: bool,
        rules: *const c_char,
        youtube: *const c_char,
        passive: *const c_char,
    ) -> i32;
    fn update_menus(json: *const c_char);
    fn library_set_bridge(call: LibraryCall);
    fn user_notice(message: *const c_char);
    fn page_open(tab: u64, load: u64, url: *const c_char);
    fn page_navigate(tab: u64, from: u64, to: u64, url: *const c_char);
    fn web_invalidate_history();
    fn web_stage_history(tab: u64, url: *const c_char, bytes: *const u8, length: usize);
    fn page_activity(load: u64) -> u32;
    fn web_probe(load: u64, simulate: bool, untouched: bool, ready: WebReady);
    fn web_certified(load: u64) -> bool;
    fn web_ask(load: u64, simulate: bool, signals: u32, ready: WebReady);
    fn web_keep_tab_data(load: u64);
    fn web_forget_tab_data(tab: u64);
    fn web_drop_tab_data();
    fn web_online() -> bool;
    fn web_scroll(load: u64, x: f64, y: f64, zoom: f64);
    fn pdf_eligible(load: u64) -> bool;
    fn pdf_capture(load: u64, pos: *mut ReadingPosition) -> *const c_char;
    fn pdf_park(load: u64, pos: *const ReadingPosition);
    fn pdf_pending(load: u64) -> *const c_char;
    fn schedule_flush();
    fn pdf_restore(load: u64, pos: *const ReadingPosition);
    fn page_close(load: u64);
    fn page_control(load: u64, action: i32);
    fn present_window(snapshot: *const c_char, load: u64);
    fn dismiss_window(id: u64);
    fn offer_restore(windows: u32, tabs: u32);
}

fn activity(key: &PageKey) -> Activity {
    let flags = unsafe { page_activity(key.load.0) };
    Activity {
        playing: flags & 1 != 0,
        call: flags & 2 != 0,
        loading: flags & 4 != 0,
        streaming: flags & 8 != 0,
        transferring: flags & 16 != 0,
        ..Default::default()
    }
}

#[derive(Debug, PartialEq, Eq)]
enum Release {
    Released,
    // A web page's asynchronous check was started.
    Probing,
    // This page cannot be released now.
    Refused,
    // live.enc could not be written.
    Blocked,
}

struct Native;
impl Backend for Native {
    fn open(&mut self, key: &PageKey, url: &str) -> Result<(), String> {
        let url = CString::new(url).map_err(|_| "Invalid URL")?;
        unsafe { page_open(key.tab.0, key.load.0, url.as_ptr()) };
        Ok(())
    }
    fn navigate(&mut self, from: &PageKey, to: &PageKey, url: &str) -> Result<(), String> {
        let url = CString::new(url).map_err(|_| "Invalid URL")?;
        unsafe { page_navigate(to.tab.0, from.load.0, to.load.0, url.as_ptr()) };
        Ok(())
    }
    fn capture(&self, key: &PageKey, _revision: contracts::Revision) -> Option<Vec<u8>> {
        unsafe { pdf_eligible(key.load.0) || web_certified(key.load.0) }.then(Vec::new)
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
    // Keep a tiny per-tab checkpoint even when multiple tabs read the same URL.
    web: std::collections::HashMap<TabId, (PageKey, NavigationState)>,
    positions: std::collections::HashMap<TabId, (LoadId, String, ReadingPosition)>,
    // Show a failed live.enc write once until a later write succeeds.
    flush_warned: bool,
}

impl Browser {
    fn save_positions(&mut self, windows: Vec<contracts::WindowSnapshot>, leaving_only: bool) {
        for w in windows {
            if let Some(t) = w.tabs.iter().find(|t| Some(t.id) == w.selected) {
                let retained = self.tabs.window(w.id).filter(|now| {
                    now.tabs
                        .iter()
                        .any(|tab| tab.id == t.id && tab.load == t.load)
                });
                if leaving_only && retained.is_some_and(|now| now.selected == Some(t.id)) {
                    continue;
                }
                let park = leaving_only && retained.is_some();
                self.positions.remove(&t.id);
                let mut pos = ReadingPosition::default();
                let raw = unsafe { pdf_capture(t.load.0, &mut pos) };
                if let Some(url) = unsafe { native_text(raw) } {
                    // Keep the position in memory and write it shortly after,
                    // in one batch. Parking needs only the in-memory position.
                    if !self.services.queue_pdf(&url, pos) {
                        continue;
                    }
                    unsafe { schedule_flush() };
                    self.positions.insert(t.id, (t.load, url, pos));
                    if park {
                        unsafe { pdf_park(t.load.0, &pos) };
                    }
                }
            }
        }
    }
    /// Write queued PDF positions to live.enc. Required before any release.
    fn flush(&mut self) -> bool {
        self.flush_with(false)
    }
    // Before a release nobody asked for: never shows Keychain UI.
    fn flush_background(&mut self) -> bool {
        self.flush_with(true)
    }
    fn flush_with(&mut self, background: bool) -> bool {
        let flushed = if background {
            self.services.flush_pdf_background()
        } else {
            self.services.flush_pdf()
        };
        match flushed {
            Ok(()) => {
                self.flush_warned = false;
                true
            }
            Err(message) => {
                if !std::mem::replace(&mut self.flush_warned, true) {
                    notice(message);
                }
                false
            }
        }
    }
    fn sweep(&mut self, simulate: bool) {
        self.sweep_with(simulate, std::time::Duration::ZERO);
    }
    // Under memory pressure, one more page than the normal deadline allows
    // may be released per event or per 5 s. Every check below still applies.
    fn sweep_with(&mut self, simulate: bool, advance: std::time::Duration) {
        let windows = self.tabs.windows();
        self.services.observe_activity(&windows, activity);
        // Saving a released page needs the session key. Without it, nothing
        // is released, and no Keychain UI appears for a release nobody asked for.
        if (!self.services.candidates(simulate).is_empty() || self.services.under_pressure())
            && !self.services.background_ready()
        {
            return;
        }
        // A web page released offline could not reload.
        let online = unsafe { web_online() };
        // Pages the normal deadline handles, which the urgent slot skips.
        let mut handled = Vec::new();
        for offer in self.services.idle_plan(simulate, online) {
            let released = self.release(
                offer.key.clone(),
                &windows,
                simulate,
                offer.untouched,
                online,
            );
            // A page past the normal deadline that only passed the passive
            // check, or whose untouched probe waits, stays open to the urgent
            // slot's untouched check.
            if released == Release::Released || !offer.urgent_may_try {
                handled.push(offer.key);
            }
        }
        // A page the native side refuses, such as a parked form PDF, passes
        // the urgent slot to the next candidate in the same tick. Only this
        // slot may release an untouched script page under pressure.
        while let Some(key) = self.services.urgent_candidate(advance, &handled) {
            let untouched = online && self.services.untouched_urgent_due(&key);
            if self.release(key, &windows, simulate, untouched, online) != Release::Refused {
                break;
            }
            self.services.urgent_refused(advance);
        }
    }
    fn release(
        &mut self,
        key: PageKey,
        windows: &[contracts::WindowSnapshot],
        simulate: bool,
        untouched: bool,
        online: bool,
    ) -> Release {
        let Some((load, url, pos)) = self.positions.get(&key.tab) else {
            if online
                && windows
                    .iter()
                    .flat_map(|w| &w.tabs)
                    .any(|t| t.id == key.tab && t.load == key.load && web_candidate(&t.url))
            {
                unsafe { web_probe(key.load.0, simulate, untouched, web_ready) };
                return Release::Probing;
            }
            return Release::Refused;
        };
        if *load != key.load || !unsafe { pdf_eligible(load.0) } {
            return Release::Refused;
        }
        let Some(tab) = windows
            .iter()
            .filter(|w| w.selected != Some(key.tab))
            .flat_map(|w| &w.tabs)
            .find(|t| {
                t.id == key.tab
                    && t.load == key.load
                    && t.url == *url
                    && t.state == contracts::PageState::Ready
            })
        else {
            return Release::Refused;
        };
        let (url, pos) = (url.clone(), *pos);
        for event in self.engine.observe(
            &key,
            false,
            activity(&key),
            tab.revision,
            Some(engine::PdfPosition {
                page: pos.page as usize,
                scale_milli: (pos.zoom * 1000.).round() as u32,
            }),
        ) {
            self.tabs.event(event);
        }
        let requests = self.tabs.request_save(key.tab);
        let [Effect::Page(PageRequest::Save(request, revision))] = requests.as_slice() else {
            return Release::Refused;
        };
        let revision = *revision;
        if request != &key {
            self.tabs.saved(SaveResult::Failed(key));
            return Release::Refused;
        }
        // A failed write stops urgent releases for this tick.
        if !self.flush_background() {
            self.tabs.saved(SaveResult::Failed(key));
            return Release::Blocked;
        }
        // Read the encrypted record back. A newer position for the same file
        // or a changed source must leave the view alive.
        if self.services.saved_pdf(&url) != Some(pos) || !self.engine.confirm_saved(&key, revision)
        {
            self.tabs.saved(SaveResult::Failed(key));
            return Release::Refused;
        }
        let effects = self.tabs.saved(SaveResult::Saved(key, revision));
        self.process(effects);
        Release::Released
    }
    // A WebKit probe can finish after selection, navigation, or close. Recheck
    // the current load, full idle interval and activity before writing anything.
    fn release_web(
        &mut self,
        key: PageKey,
        state: NavigationState,
        simulate: bool,
        signals: memory::Signals,
    ) {
        let windows = self.tabs.windows();
        self.services.observe_activity(&windows, activity);
        // A page whose only veto is a beforeunload handler is asked last.
        let ask = signals.askable();
        let Some(class) = (if ask {
            Some(memory::ReleaseClass::Untouched)
        } else {
            signals.class()
        }) else {
            return;
        };
        if !self.services.releasable_as(&key, simulate, class)
            || !unsafe { web_certified(key.load.0) }
            || !self.flush_background()
        {
            return;
        }
        let Some(tab) = windows
            .iter()
            .filter(|w| w.selected != Some(key.tab))
            .flat_map(|w| &w.tabs)
            .find(|t| {
                t.id == key.tab
                    && t.load == key.load
                    && t.url == state.current
                    && t.state == contracts::PageState::Ready
            })
        else {
            return;
        };
        // Its answer comes back here with the veto cleared, and every check
        // above runs again.
        if ask {
            unsafe { web_ask(key.load.0, simulate, signals.0, web_ready) };
            return;
        }
        for event in self
            .engine
            .observe(&key, false, activity(&key), tab.revision, None)
        {
            self.tabs.event(event);
        }
        let requests = self.tabs.request_save(key.tab);
        let [Effect::Page(PageRequest::Save(request, revision))] = requests.as_slice() else {
            return;
        };
        if request != &key
            || !self.services.save_web(&key, *revision, &state)
            || !self.engine.confirm_saved(&key, *revision)
        {
            self.tabs.saved(SaveResult::Failed(key));
            return;
        }
        let effects = self.tabs.saved(SaveResult::Saved(key.clone(), *revision));
        if matches!(effects.as_slice(), [Effect::Page(PageRequest::Release(..))]) {
            // The tab's sessionStorage, held in memory for its next open.
            unsafe { web_keep_tab_data(key.load.0) };
            self.web.insert(key.tab, (key, state));
            self.process(effects);
        }
    }
    // Reopening an unloaded tab restores its back/forward list with the page.
    fn stage_history(&self, key: &PageKey, url: &str) {
        let Some((_, state)) = self.web.get(&key.tab) else {
            return;
        };
        let (Some(data), Ok(current)) = (&state.interaction, CString::new(url)) else {
            return;
        };
        if state.current == url {
            unsafe { web_stage_history(key.tab.0, current.as_ptr(), data.as_ptr(), data.len()) };
        }
    }
    fn forget_web(&mut self, id: TabId) {
        // Closed, sent elsewhere or reopened: its held data goes too.
        unsafe { web_forget_tab_data(id.0) };
        if let Some((key, _)) = self.web.remove(&id) {
            self.services.forget_web(&key);
        }
    }
    fn render(&mut self) {
        let windows = self.tabs.windows();
        self.services.observe_activity(&windows, activity);
        for id in self.web.keys().copied().collect::<Vec<_>>() {
            if !windows
                .iter()
                .flat_map(|w| &w.tabs)
                .any(|t| t.id == id && t.url == self.web[&id].1.current)
            {
                self.forget_web(id);
            }
        }
        self.positions
            .retain(|id, _| windows.iter().any(|w| w.tabs.iter().any(|t| t.id == *id)));
        for w in windows {
            let selected = w.tabs.iter().find(|t| Some(t.id) == w.selected);
            if let Some(t) = selected {
                // Live activity adds the loading throbber for the whole
                // main-frame load and the speaker for playing tabs.
                let line = CString::new(render_line_with(&w, |t| {
                    activity(&PageKey {
                        tab: t.id,
                        load: t.load,
                    })
                }))
                .expect("hex-encoded snapshot");
                unsafe { present_window(line.as_ptr(), t.load.0) };
                let raw = unsafe { pdf_pending(t.load.0) };
                if let Some(url) = unsafe { native_text(raw) } {
                    let resume = self
                        .positions
                        .remove(&t.id)
                        .filter(|(_, saved, _)| saved == &url)
                        .map(|(_, _, pos)| pos);
                    if let Some(pos) = resume.or_else(|| self.services.pdf(&url)) {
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
                if let PageRequest::Open(key, url) = &request {
                    self.stage_history(key, url);
                }
                if let Some(event) = self.engine.request(request) {
                    self.tabs.event(event);
                }
            }
        }
        self.render();
    }
    /// Serve the native library windows. `star-tab` bookmarks the selected
    /// page of a window, like ⌘D, and returns the editor's data.
    fn library(&mut self, req: serde_json::Value) -> serde_json::Value {
        let req = if req["op"] == "star-tab" {
            let tab = req["window"]
                .as_u64()
                .and_then(|id| self.tabs.window(contracts::WindowId(id)))
                .and_then(|w| {
                    w.tabs.iter().find(|t| {
                        Some(t.id) == w.selected && t.state == contracts::PageState::Ready
                    })
                })
                .map(|t| (t.url.clone(), t.title.clone()));
            match tab {
                Some((url, title)) => serde_json::json!({"op": "star", "url": url, "title": title}),
                None => return serde_json::json!({"error": "Open a page first."}),
            }
        } else {
            req
        };
        let clears_history = matches!(
            req["op"].as_str(),
            Some("history-delete-range" | "history-delete-site" | "history-delete")
        );
        if clears_history {
            // Fail closed before deleting visits if the encrypted checkpoint
            // file cannot be authenticated and rewritten.
            if let Err(error) = self.services.clear_navigation() {
                return serde_json::json!({"error": error});
            }
        }
        match self.services.library(&req) {
            Ok(reply) => {
                if clears_history {
                    // Unloaded tabs retain their current address and reading position.
                    // Opaque WebKit state can contain cleared URLs in either direction.
                    for (_, state) in self.web.values_mut() {
                        crate::services::forget_navigation_history(state);
                    }
                    unsafe { web_invalidate_history() };
                }
                if reply["changed"] == true {
                    self.menus();
                }
                reply
            }
            Err(error) => serde_json::json!({ "error": error }),
        }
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
            "idle" => {
                // Retry a failed write with backoff. The notice is not repeated.
                if self.services.retry_due() {
                    self.flush();
                }
                self.services.prune_tick();
                self.sweep(false);
            }
            "flush-positions" => {
                self.flush();
            }
            "pressure" => {
                let level = fields
                    .next()
                    .and_then(memory::Pressure::parse)
                    .ok_or("Unknown memory pressure level.")?;
                self.services.pressure(level);
                if level != memory::Pressure::Normal {
                    self.sweep(false);
                }
            }
            // Advance the clock past the critical deadline, not the normal one.
            "smoke-pressure" if smoke_mode() => {
                self.services.pressure(memory::Pressure::Critical);
                self.sweep_with(false, std::time::Duration::from_secs(11));
                self.services.pressure(memory::Pressure::Normal);
            }
            "smoke-positions" if smoke_mode() => {
                let saved = self
                    .positions
                    .values()
                    .map(|(_, url, pos)| (url.clone(), *pos))
                    .collect::<Vec<_>>()
                    .into_iter()
                    .filter(|(url, pos)| self.services.saved_pdf(url) == Some(*pos))
                    .count();
                notice(&format!(
                    "positions pending={} saved={saved}",
                    self.services.pending_pdfs()
                ));
            }
            "simulate-idle" if smoke_mode() => self.sweep(true),
            // Move the smoke test's clock forward by this many seconds.
            "smoke-clock" if smoke_mode() => {
                let seconds = fields
                    .next()
                    .and_then(|s| s.parse().ok())
                    .ok_or("Expected seconds.")?;
                self.services
                    .set_smoke_clock(std::time::Duration::from_secs(seconds));
            }
            "smoke-clear-history" if smoke_mode() => {
                let reply = self.library(serde_json::json!({"op":"history-delete-range"}));
                if reply.get("error").is_some() {
                    return Err("Smoke history clear failed.");
                }
            }
            // Sent synchronously on quit: capture and write before exit.
            "save-positions" => {
                self.save_positions(self.tabs.windows(), false);
                self.flush();
            }
            "session-save" => {
                self.save_positions(self.tabs.windows(), false);
                self.flush();
                self.services.save(self.tabs.windows())?;
                notice("Saved tab addresses and groups. Unsent text is not included.");
            }
            // At launch, offer the windows saved at the last quit. Navigation
            // checkpoints of an earlier run, even one that crashed, are unused.
            "launch" => {
                self.services.drop_navigation();
                match self.services.last_summary() {
                    Ok(Some((windows, tabs))) => unsafe {
                        // Quitting before an answer must keep the offered session.
                        self.services.hold_last(true);
                        offer_restore(
                            windows.min(u32::MAX as usize) as u32,
                            tabs.min(u32::MAX as usize) as u32,
                        )
                    },
                    Ok(None) => self.dispatch(Command::NewWindow),
                    Err(_) => {
                        self.services.hold_last(true);
                        unsafe { offer_restore(0, 0) };
                    }
                }
            }
            // Quitting never waits for Keychain errors or unfinished pages.
            // applicationWillTerminate: sends save-positions just before this.
            "session-quit-save" => {
                if let Err(message) = self.services.save_last(self.tabs.windows()) {
                    eprintln!("{message}");
                }
                unsafe { web_drop_tab_data() };
                self.services.drop_navigation();
            }
            "session-restore-last" => {
                // Only each window's selected tab loads; the rest wait for a click.
                let result = self.services.restore_last().and_then(|windows| {
                    let effects = self.tabs.append_session(windows);
                    self.process(effects);
                    self.services.forget_last()
                });
                if self.tabs.windows().is_empty() {
                    self.dispatch(Command::NewWindow);
                }
                result?;
            }
            "session-forget-last" => self.services.forget_last()?,
            "session-restore" => {
                let windows = self.services.restore()?;
                let effects = self.tabs.append_session(windows);
                self.process(effects);
            }
            "diagnostics" => {
                let windows = self.tabs.windows();
                self.services.observe_activity(&windows, activity);
                let busy = windows
                    .iter()
                    .flat_map(|w| &w.tabs)
                    .filter(|t| {
                        activity(&PageKey {
                            tab: t.id,
                            load: t.load,
                        })
                        .busy()
                    })
                    .count();
                notice(&format!(
                    "{}\nTabs reporting activity: {busy}",
                    self.services.diagnostics(&windows)
                ));
            }
            _ => {}
        }
        Ok(())
    }
}
/// Copies a string that native code lends for the duration of one call.
/// NULL gives `None`; invalid UTF-8 becomes U+FFFD.
///
/// # Safety
/// `raw` is NULL or points to a NUL-terminated string valid for this call.
unsafe fn native_text(raw: *const c_char) -> Option<String> {
    (!raw.is_null()).then(|| {
        unsafe { CStr::from_ptr(raw) }
            .to_string_lossy()
            .into_owned()
    })
}

/// The text a draft call saves, or `None` for a review. A save whose text did
/// not arrive fails; it never turns into a review that reports success.
fn draft_request(save: bool, text: Option<String>) -> Result<Option<String>, &'static str> {
    match (save, text) {
        (false, _) => Ok(None),
        (true, Some(text)) => Ok(Some(text)),
        (true, None) => Err("Draft could not be saved. Keep this tab open."),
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
    static APP: RefCell<Browser> = RefCell::new(Browser {
        services: Services::new(smoke_mode()),
        tabs: Tabs::default(),
        engine: Engine::new(Native),
        web: Default::default(),
        positions: Default::default(),
        flush_warned: false,
    });
}

// Only the native menu supplies these strings. Copy the reply synchronously
// into a native review panel, never into script or the command channel.
extern "C" fn draft(
    account: *const c_char,
    conversation: *const c_char,
    save: bool,
    text: *const c_char,
    context: *mut std::ffi::c_void,
    reply: DraftReply,
) -> bool {
    let id = DraftIdentity {
        origin: "https://chatgpt.com".into(),
        account: unsafe { native_text(account) }.unwrap_or_default(),
        conversation: unsafe { native_text(conversation) }.unwrap_or_default(),
        field: "prompt-textarea".into(),
    };
    let text = match draft_request(save, unsafe { native_text(text) }) {
        Ok(text) => text,
        Err(message) => {
            notice(message);
            return false;
        }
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

// Native library windows call this synchronously from user actions. A call
// that arrives while the browser is busy is refused instead of reentering.
extern "C" fn library_call(
    request: *const c_char,
    context: *mut std::ffi::c_void,
    reply: LibraryReply,
) -> bool {
    let Some(Ok(req)) = unsafe { native_text(request) }.map(|r| serde_json::from_str(&r)) else {
        return false;
    };
    let answer = APP.with(|app| match app.try_borrow_mut() {
        Ok(mut app) => app.library(req),
        Err(_) => serde_json::json!({"error": "The browser is busy. Try again."}),
    });
    let Ok(text) = CString::new(answer.to_string()) else {
        return false;
    };
    reply(context, text.as_ptr());
    true
}

extern "C" fn command(input: *const c_char) {
    let Some(line) = (unsafe { native_text(input) }) else {
        return;
    };
    // WebKit's createWebView sends a command synchronously so the new tab can
    // adopt WebKit's configuration. A command arriving while the browser is
    // busy is dropped (the pop-up stays blocked) instead of panicking.
    APP.with(|app| {
        let Ok(mut app) = app.try_borrow_mut() else {
            // Only the verb: commands can carry addresses.
            #[cfg(debug_assertions)]
            eprintln!(
                "Dropped a '{}' command while the browser was busy",
                line.split('\t').next().unwrap_or("")
            );
            return;
        };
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
                    PageControl::ReloadIgnoringCache => 2,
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

fn history_list(raw: *const c_char) -> Vec<String> {
    unsafe { native_text(raw) }
        .unwrap_or_default()
        .split('\n')
        .filter(|url| !url.is_empty())
        .map(str::to_owned)
        .collect()
}

#[allow(clippy::too_many_arguments)]
extern "C" fn web_ready(
    tab: u64,
    load: u64,
    url: *const c_char,
    x: f64,
    y: f64,
    zoom: f64,
    simulate: bool,
    history: *const u8,
    length: usize,
    back: *const c_char,
    forward: *const c_char,
    signals: u32,
) {
    let key = PageKey {
        tab: TabId(tab),
        load: LoadId(load),
    };
    let current = unsafe { native_text(url) }.unwrap_or_default();
    let state = NavigationState {
        current,
        scroll_x: x,
        scroll_y: y,
        zoom,
        back: history_list(back),
        forward: history_list(forward),
        pdf_page: None,
        // WebKit's opaque session history, copied before the callback returns.
        interaction: (!history.is_null() && length > 0)
            .then(|| unsafe { std::slice::from_raw_parts(history, length) }.to_vec()),
    };
    APP.with_borrow_mut(|app| app.release_web(key, state, simulate, memory::Signals(signals)));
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
    let url = unsafe { native_text(url) }.unwrap_or_default();
    let title = unsafe { native_text(title) }.unwrap_or_default();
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
            if let Some((previous, state)) = app.web.get(&key.tab) {
                if previous.load != key.load && state.current == url {
                    unsafe { web_scroll(load, state.scroll_x, state.scroll_y, state.zoom) };
                }
                app.forget_web(key.tab);
            }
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

/// The native host coalesces page loading and playback changes into one call
/// per run-loop turn. The shell redraws only the tabs whose state changed.
/// Returns false while the coordinator is busy, and the host retries shortly.
extern "C" fn refresh() -> bool {
    APP.with(|app| match app.try_borrow_mut() {
        Ok(mut app) => {
            app.render();
            true
        }
        Err(_) => false,
    })
}

pub fn run() {
    let smoke = smoke_mode();
    let rules = APP.with_borrow_mut(|app| CString::new(app.services.rules()).unwrap());
    let youtube = CString::new(include_str!("../native/youtube.js")).unwrap();
    let passive = CString::new(include_str!("../native/passive.js")).unwrap();
    unsafe { library_set_bridge(library_call) };
    let status = unsafe {
        browser_run(
            command,
            report,
            refresh,
            draft,
            smoke,
            rules.as_ptr(),
            youtube.as_ptr(),
            passive.as_ptr(),
        )
    };
    if status != 0 {
        std::process::exit(status)
    }
}

#[cfg(test)]
mod tests {
    use super::{draft_request, native_text};
    use std::ffi::c_char;

    #[test]
    fn native_text_accepts_null_and_invalid_utf8() {
        assert_eq!(unsafe { native_text(std::ptr::null()) }, None);
        assert_eq!(
            unsafe { native_text(c"Offline test".as_ptr()) }.as_deref(),
            Some("Offline test")
        );
        // A lone surrogate encoded as CESU-style bytes is not UTF-8.
        let bad = b"\xED\xA0\x80 lone\0";
        assert_eq!(
            unsafe { native_text(bad.as_ptr() as *const c_char) }.as_deref(),
            Some("\u{FFFD}\u{FFFD}\u{FFFD} lone")
        );
    }

    #[test]
    fn a_save_never_becomes_a_review() {
        assert!(draft_request(true, None).is_err());
        assert_eq!(
            draft_request(true, Some(String::new())),
            Ok(Some(String::new()))
        );
        assert_eq!(
            draft_request(true, Some("Lone \u{FFFD} draft".into())),
            Ok(Some("Lone \u{FFFD} draft".into()))
        );
        assert_eq!(draft_request(false, None), Ok(None));
        assert_eq!(draft_request(false, Some("ignored".into())), Ok(None));
    }
}

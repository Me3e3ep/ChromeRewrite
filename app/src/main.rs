#[cfg(target_os = "macos")]
mod macos;
#[cfg(target_os = "macos")]
mod services;
#[cfg(target_os = "macos")]
fn main() {
    macos::run();
}

#[cfg(not(target_os = "macos"))]
use contracts::{Command, Effect, EngineEvent, PageRequest};
#[cfg(not(target_os = "macos"))]
use tabs::Tabs;

#[cfg(not(target_os = "macos"))]
fn main() {
    let mut tabs = Tabs::default();
    let effects = tabs.command(Command::NewWindow);
    // Simulate the engine until the native adapter is connected.
    for effect in effects {
        if let Effect::Page(PageRequest::Open(key, url)) = effect {
            tabs.event(EngineEvent::Committed(key, url, "New Tab".into()));
        }
    }
    for window in tabs.windows() {
        println!("Window {:?}: {} tab(s)", window.id, window.tabs.len());
    }
}

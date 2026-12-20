//! Headless composition root for the browser state coordinator.
use contracts::{Command, Effect, EngineEvent, PageRequest};
use tabs::Tabs;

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

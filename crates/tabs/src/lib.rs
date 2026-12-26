//! Window and tab state. All mutations go through this coordinator.
use contracts::*;
use std::collections::{BTreeMap, HashMap};

#[derive(Clone)]
enum Closed {
    Tab(WindowId, usize, TabSnapshot, Option<Group>),
    Window(WindowSnapshot),
    Batch(Vec<Closed>),
}

/// Chromium keeps pinned tabs in front and clamps every insertion and move to
/// the tab's own side (TabStripModel::ConstrainInsertionIndex and
/// ConstrainMoveIndex). Partitioning after a change gives the same positions.
/// A pinned tab dropped on a group stays pinned and does not join it.
fn keep_pinned_first(win: &mut WindowSnapshot) {
    for t in &mut win.tabs {
        if t.pinned {
            t.group = None;
        }
    }
    if !win.tabs.is_sorted_by_key(|t| !t.pinned) {
        win.tabs.sort_by_key(|t| !t.pinned);
    }
}

#[derive(Default)]
pub struct Tabs {
    windows: BTreeMap<WindowId, WindowSnapshot>,
    closed: Vec<Closed>,
    next: u64,
    activity: HashMap<TabId, Activity>,
    pending: HashMap<TabId, Revision>,
    releasing: HashMap<TabId, Revision>,
    /// Child → opener for tabs opened from a link, in Chrome's opener order.
    openers: HashMap<TabId, TabId>,
}

impl Tabs {
    fn id(&mut self) -> u64 {
        self.next += 1;
        self.next
    }
    pub fn windows(&self) -> Vec<WindowSnapshot> {
        self.windows.values().cloned().collect()
    }
    pub fn window(&self, id: WindowId) -> Option<&WindowSnapshot> {
        self.windows.get(&id)
    }
    /// Retiring an empty window must not add an empty entry to Reopen.
    pub fn discard_empty_window(&mut self, id: WindowId) {
        if self.windows.get(&id).is_some_and(|w| w.tabs.is_empty()) {
            self.windows.remove(&id);
        }
    }
    pub fn search(&self, query: &str) -> Vec<(WindowId, TabSnapshot)> {
        let q = query.to_lowercase();
        self.windows
            .values()
            .flat_map(|w| {
                w.tabs
                    .iter()
                    .filter(|t| {
                        t.title.to_lowercase().contains(&q) || t.url.to_lowercase().contains(&q)
                    })
                    .map(move |t| (w.id, t.clone()))
            })
            .collect()
    }
    fn locate(&self, tab: TabId) -> Option<(WindowId, usize)> {
        self.windows
            .iter()
            .find_map(|(id, w)| w.tabs.iter().position(|t| t.id == tab).map(|i| (*id, i)))
    }
    fn key(&self, tab: TabId) -> Option<PageKey> {
        let (w, i) = self.locate(tab)?;
        Some(PageKey {
            tab,
            load: self.windows[&w].tabs[i].load,
        })
    }
    fn invalidate(&mut self, tab: TabId) {
        self.pending.remove(&tab);
        self.releasing.remove(&tab);
    }
    fn new_window(&mut self) -> WindowId {
        let id = WindowId(self.id());
        self.windows.insert(
            id,
            WindowSnapshot {
                id,
                tabs: vec![],
                selected: None,
                groups: vec![],
            },
        );
        id
    }
    fn insert_blank(&mut self, w: WindowId, effects: &mut Vec<Effect>) {
        let Some(win) = self.windows.get(&w) else {
            return;
        };
        let pos = win
            .selected
            .and_then(|s| win.tabs.iter().position(|t| t.id == s))
            .map_or(win.tabs.len(), |i| i + 1);
        let tab = TabId(self.id());
        let load = LoadId(self.id());
        let win = self.windows.get_mut(&w).unwrap();
        win.tabs.insert(
            pos,
            TabSnapshot {
                id: tab,
                load,
                url: "about:blank".into(),
                title: "New Tab".into(),
                group: None,
                pinned: false,
                state: PageState::Loading,
                revision: Revision(0),
            },
        );
        win.selected = Some(tab);
        effects.push(Effect::Page(PageRequest::Open(
            PageKey { tab, load },
            "about:blank".into(),
        )));
    }
    /// The user started a different task in this window: forget its openers.
    fn forget_openers(&mut self, w: WindowId) {
        if let Some(win) = self.windows.get(&w) {
            for t in &win.tabs {
                self.openers.remove(&t.id);
            }
        }
    }
    /// Insert a loading page for `url` and request it from the engine.
    fn insert_page(
        &mut self,
        w: WindowId,
        pos: usize,
        url: String,
        group: Option<GroupId>,
        effects: &mut Vec<Effect>,
    ) -> TabId {
        let tab = TabId(self.id());
        let load = LoadId(self.id());
        let win = self.windows.get_mut(&w).unwrap();
        win.tabs.insert(
            pos.min(win.tabs.len()),
            TabSnapshot {
                id: tab,
                load,
                url: url.clone(),
                title: url.clone(),
                group,
                pinned: false,
                state: PageState::Loading,
                revision: Revision(0),
            },
        );
        effects.push(Effect::Page(PageRequest::Open(PageKey { tab, load }, url)));
        tab
    }
    fn open_link(&mut self, opener: TabId, url: String, d: Disposition, e: &mut Vec<Effect>) {
        if d == Disposition::Window {
            let w = self.new_window();
            let tab = self.insert_page(w, 0, url, None, e);
            self.windows.get_mut(&w).unwrap().selected = Some(tab);
            return;
        }
        let Some((w, i)) = self.locate(opener) else {
            return;
        };
        let win = &self.windows[&w];
        let group = win.tabs[i].group;
        // Chromium TabStripModel::DetermineInsertionIndex: a foreground tab
        // goes right after the opener. A background tab goes after the run of
        // tabs the opener opened, directly or through them
        // (GetIndexOfLastWebContentsOpenedBy), but before the first tab in
        // that run from a different group (crbug.com/40789226).
        let pos = match d {
            Disposition::BackgroundTab => {
                let mut family = std::collections::HashSet::from([opener]);
                let mut last = None;
                for (j, t) in win.tabs.iter().enumerate().skip(i + 1) {
                    match self.openers.get(&t.id) {
                        Some(o) if family.contains(o) => {
                            family.insert(t.id);
                            last = Some(j);
                        }
                        // New tabs land after the pinned ones, so look past those.
                        _ if t.pinned => {}
                        _ => break,
                    }
                }
                last.map_or(i + 1, |end| {
                    (i + 1..=end)
                        .find(|&k| win.tabs[k].group != group)
                        .unwrap_or(end + 1)
                })
            }
            _ => i + 1,
        };
        let tab = self.insert_page(w, pos, url, group, e);
        self.openers.insert(tab, opener);
        if d == Disposition::ForegroundTab {
            self.select(w, tab, e);
        }
    }
    fn remove_tab(
        &mut self,
        w: WindowId,
        tab: TabId,
        effects: &mut Vec<Effect>,
    ) -> Option<TabSnapshot> {
        let opener = self.openers.get(&tab).copied();
        let win = self.windows.get_mut(&w)?;
        let i = win.tabs.iter().position(|t| t.id == tab)?;
        let t = win.tabs.remove(i);
        let next = if win.selected == Some(tab) {
            win.selected = None;
            // Chromium TabStripModel::DetermineNewSelectedIndex: prefer a tab
            // this one opened, then one its opener opened (each to the right,
            // then to the left), then the opener. Collapsed tabs are skipped.
            let openers = &self.openers;
            let visible = |t: &TabSnapshot| {
                !win.groups
                    .iter()
                    .any(|g| g.collapsed && Some(g.id) == t.group)
            };
            let opened_by = |by: TabId| {
                let f = |t: &&TabSnapshot| openers.get(&t.id) == Some(&by) && visible(t);
                win.tabs[i..]
                    .iter()
                    .find(f)
                    .or_else(|| win.tabs[..i].iter().rev().find(f))
                    .map(|t| t.id)
            };
            opened_by(tab)
                .or_else(|| opener.and_then(opened_by))
                .or_else(|| opener.filter(|o| win.tabs.iter().any(|t| t.id == *o && visible(t))))
                .or_else(|| {
                    win.tabs
                        .get(i.min(win.tabs.len().saturating_sub(1)))
                        .map(|t| t.id)
                })
        } else {
            None
        };
        // Chromium FixOpeners: the tabs it opened now belong to its opener.
        self.openers.remove(&tab);
        for (child, o) in self.openers.iter_mut() {
            if *o == tab {
                *o = opener.filter(|x| x != child).unwrap_or(*child);
            }
        }
        self.openers.retain(|child, o| child != o);
        win.groups
            .retain(|g| win.tabs.iter().any(|t| t.group == Some(g.id)));
        self.invalidate(tab);
        if let Some(next) = next {
            self.select(w, next, effects);
        }
        Some(t)
    }
    fn open_saved(&mut self, t: &mut TabSnapshot, effects: &mut Vec<Effect>) {
        t.load = LoadId(self.id());
        t.revision = Revision(0);
        t.state = PageState::Loading;
        effects.push(Effect::Page(PageRequest::Open(
            PageKey {
                tab: t.id,
                load: t.load,
            },
            t.url.clone(),
        )));
    }
    fn select(&mut self, w: WindowId, tab: TabId, effects: &mut Vec<Effect>) {
        let Some(win) = self.windows.get_mut(&w) else {
            return;
        };
        let Some(i) = win.tabs.iter().position(|t| t.id == tab) else {
            return;
        };
        win.selected = Some(tab);
        let group = win.tabs[i].group;
        for g in &mut win.groups {
            if Some(g.id) == group {
                g.collapsed = false;
            }
        }
        let unloaded = win.tabs[i].state == PageState::Unloaded;
        self.invalidate(tab);
        if unloaded {
            let mut t = self.windows.get_mut(&w).unwrap().tabs[i].clone();
            self.open_saved(&mut t, effects);
            self.windows.get_mut(&w).unwrap().tabs[i] = t;
        }
    }
    fn finish(&self, effects: &mut Vec<Effect>) {
        effects.extend(self.windows.values().cloned().map(Effect::Window));
    }
    pub fn command(&mut self, cmd: Command) -> Vec<Effect> {
        let mut e = vec![];
        match cmd {
            Command::NewWindow => {
                let w = self.new_window();
                self.insert_blank(w, &mut e);
            }
            Command::NewTab(w) => self.insert_blank(w, &mut e),
            Command::Select(w, t) => {
                // Chromium TabStripModel::OnActiveTabChanged: a user switch
                // between unrelated tabs starts a new task. Moving between a
                // tab and its opener, or between siblings, keeps the openers.
                if let Some(old) = self.windows.get(&w).map(|x| x.selected) {
                    let old_opener = old.and_then(|o| self.openers.get(&o).copied());
                    let new_opener = self.openers.get(&t).copied();
                    if old != Some(t)
                        && new_opener != old_opener
                        && !(old.is_some() && new_opener == old)
                        && old_opener != Some(t)
                    {
                        self.forget_openers(w);
                    }
                }
                self.select(w, t, &mut e)
            }
            Command::OpenLink(opener, url, d) => self.open_link(opener, url, d, &mut e),
            Command::CloseTab(w, t) => {
                let info = self.windows.get(&w).and_then(|win| {
                    win.tabs.iter().position(|x| x.id == t).map(|i| {
                        (
                            i,
                            win.groups
                                .iter()
                                .find(|g| Some(g.id) == win.tabs[i].group)
                                .cloned(),
                        )
                    })
                });
                if let Some((i, g)) = info {
                    if let Some(tab) = self.remove_tab(w, t, &mut e) {
                        self.activity.remove(&t);
                        if tab.state != PageState::Unloaded {
                            e.push(Effect::Page(PageRequest::Close(PageKey {
                                tab: t,
                                load: tab.load,
                            })));
                        }
                        self.closed.push(Closed::Tab(w, i, tab, g));
                    }
                }
            }
            Command::CloseWindow(w) => {
                if let Some(win) = self.windows.remove(&w) {
                    for t in &win.tabs {
                        self.openers.remove(&t.id);
                        self.openers.retain(|_, o| *o != t.id);
                        self.invalidate(t.id);
                        self.activity.remove(&t.id);
                        if t.state != PageState::Unloaded {
                            e.push(Effect::Page(PageRequest::Close(PageKey {
                                tab: t.id,
                                load: t.load,
                            })));
                        }
                    }
                    self.closed.push(Closed::Window(win));
                }
            }
            Command::Reopen => {
                if let Some(item) = self.closed.pop() {
                    match item {
                        Closed::Batch(items) => {
                            // Undo removals in reverse so saved indices stay valid.
                            for item in items.into_iter().rev() {
                                self.closed.push(item);
                                e.extend(self.command(Command::Reopen));
                            }
                        }
                        Closed::Window(mut w) => {
                            for t in &mut w.tabs {
                                if t.state != PageState::Unloaded {
                                    self.open_saved(t, &mut e);
                                }
                            }
                            self.windows.insert(w.id, w);
                        }
                        Closed::Tab(w, i, mut t, g) => {
                            let dest = if self.windows.contains_key(&w) {
                                w
                            } else {
                                self.new_window()
                            };
                            self.open_saved(&mut t, &mut e);
                            let win = self.windows.get_mut(&dest).unwrap();
                            if let Some(g) = g {
                                if !win.groups.iter().any(|x| x.id == g.id) {
                                    win.groups.push(g);
                                }
                            }
                            if let Some(group) = t.group {
                                for g in &mut win.groups {
                                    if g.id == group {
                                        g.collapsed = false;
                                    }
                                }
                            }
                            win.selected = Some(t.id);
                            win.tabs.insert(i.min(win.tabs.len()), t);
                        }
                    }
                }
            }
            Command::Move(w, t, index) => {
                if let Some(win) = self.windows.get_mut(&w) {
                    if let Some(i) = win.tabs.iter().position(|x| x.id == t) {
                        let tab = win.tabs.remove(i);
                        win.tabs.insert(index.min(win.tabs.len()), tab);
                    }
                }
            }
            Command::MoveTo(w, t, d, index) => {
                if w == d {
                    return self.command(Command::Move(w, t, index));
                }
                if self.windows.contains_key(&d) {
                    let group = self.windows.get(&w).and_then(|win| {
                        win.tabs
                            .iter()
                            .find(|x| x.id == t)
                            .and_then(|tab| win.groups.iter().find(|g| Some(g.id) == tab.group))
                            .cloned()
                    });
                    if let Some(mut tab) = self.remove_tab(w, t, &mut e) {
                        let dest = self.windows.get_mut(&d).unwrap();
                        if let Some(g) = group {
                            if !dest.groups.iter().any(|x| x.id == g.id) {
                                dest.groups.push(g);
                            }
                        }
                        tab.group = tab
                            .group
                            .filter(|id| dest.groups.iter().any(|g| g.id == *id));
                        dest.tabs.insert(index.min(dest.tabs.len()), tab);
                        self.select(d, t, &mut e);
                    }
                }
            }
            Command::Navigate(t, url) => {
                if let Some((w, i)) = self.locate(t) {
                    // A typed address starts a new task, as in Chrome.
                    self.forget_openers(w);
                    let old = self.key(t).unwrap();
                    self.invalidate(t);
                    self.activity.remove(&t);
                    let live = self.windows[&w].tabs[i].state != PageState::Unloaded;
                    // A fresh load ID still retires callbacks and checkpoints
                    // for the previous address, even when the view is reused.
                    let load = LoadId(self.id());
                    let tab = &mut self.windows.get_mut(&w).unwrap().tabs[i];
                    tab.load = load;
                    tab.url = url.clone();
                    tab.state = PageState::Loading;
                    tab.revision = Revision(0);
                    let new = PageKey { tab: t, load };
                    e.push(Effect::Page(if live {
                        PageRequest::Navigate(old, new, url)
                    } else {
                        PageRequest::Open(new, url)
                    }));
                }
            }
            Command::SetGroup(w, ids, name, color) => {
                if self.windows.contains_key(&w) {
                    let id = GroupId(self.id());
                    let win = self.windows.get_mut(&w).unwrap();
                    if win.tabs.iter().any(|t| ids.contains(&t.id)) {
                        win.groups.push(Group {
                            id,
                            name,
                            color,
                            collapsed: false,
                        });
                        for t in &mut win.tabs {
                            if ids.contains(&t.id) {
                                // Grouping a pinned tab unpins it, as in Chrome.
                                t.pinned = false;
                                t.group = Some(id);
                            }
                        }
                        win.groups
                            .retain(|g| win.tabs.iter().any(|t| t.group == Some(g.id)));
                    }
                }
            }
            Command::DropTab(w, t, index, group) => {
                if let Some(win) = self.windows.get_mut(&w) {
                    if group.is_none() || win.groups.iter().any(|g| Some(g.id) == group) {
                        if let Some(i) = win.tabs.iter().position(|x| x.id == t) {
                            let mut tab = win.tabs.remove(i);
                            tab.group = group;
                            win.tabs.insert(index.min(win.tabs.len()), tab);
                            win.groups
                                .retain(|g| win.tabs.iter().any(|x| x.group == Some(g.id)));
                        }
                    }
                }
            }
            Command::JoinGroup(w, t, group) => {
                if let Some(win) = self.windows.get_mut(&w) {
                    if group.is_none() || win.groups.iter().any(|g| Some(g.id) == group) {
                        if let Some(i) = win.tabs.iter().position(|x| x.id == t) {
                            let mut tab = win.tabs.remove(i);
                            tab.group = group;
                            tab.pinned &= group.is_none();
                            let pos = group
                                .and_then(|g| win.tabs.iter().rposition(|x| x.group == Some(g)))
                                .map_or(i.min(win.tabs.len()), |n| n + 1);
                            win.tabs.insert(pos, tab);
                            win.groups
                                .retain(|g| win.tabs.iter().any(|x| x.group == Some(g.id)));
                        }
                    }
                }
            }
            Command::SetPinned(w, t, pinned) => {
                if let Some(win) = self.windows.get_mut(&w) {
                    if let Some(tab) = win.tabs.iter_mut().find(|x| x.id == t) {
                        // keep_pinned_first moves it to the border between the
                        // pinned tabs and the others.
                        tab.pinned = pinned;
                        if pinned {
                            tab.group = None;
                        }
                        win.groups
                            .retain(|g| win.tabs.iter().any(|x| x.group == Some(g.id)));
                    }
                }
            }
            Command::EditGroup(w, g, name, color) => {
                if let Some(group) = self
                    .windows
                    .get_mut(&w)
                    .and_then(|win| win.groups.iter_mut().find(|x| x.id == g))
                {
                    group.name = name;
                    group.color = color;
                }
            }
            Command::CollapseGroup(w, g, collapsed) => {
                if let Some(win) = self.windows.get_mut(&w) {
                    if let Some(group) = win.groups.iter_mut().find(|x| x.id == g) {
                        group.collapsed = collapsed;
                    }
                    if collapsed
                        && win
                            .tabs
                            .iter()
                            .any(|t| Some(t.id) == win.selected && t.group == Some(g))
                    {
                        let next = win
                            .tabs
                            .iter()
                            .find(|t| {
                                !win.groups
                                    .iter()
                                    .any(|h| Some(h.id) == t.group && h.collapsed)
                            })
                            .map(|t| t.id);
                        if let Some(tab) = next {
                            self.select(w, tab, &mut e);
                        } else {
                            // The host needs a visible selection to present the new strip.
                            self.insert_blank(w, &mut e);
                        }
                    }
                }
            }
            Command::Ungroup(w, g) => {
                if let Some(win) = self.windows.get_mut(&w) {
                    for t in &mut win.tabs {
                        if t.group == Some(g) {
                            t.group = None;
                        }
                    }
                    win.groups.retain(|x| x.id != g);
                }
            }
            Command::CloseGroup(w, g) => {
                let ids: Vec<_> = self
                    .windows
                    .get(&w)
                    .into_iter()
                    .flat_map(|win| win.tabs.iter())
                    .filter(|t| t.group == Some(g))
                    .map(|t| t.id)
                    .collect();
                let start = self.closed.len();
                for id in ids {
                    e.extend(self.command(Command::CloseTab(w, id)));
                }
                let items = self.closed.split_off(start);
                if !items.is_empty() {
                    self.closed.push(Closed::Batch(items));
                    if self.windows[&w].tabs.is_empty() {
                        self.insert_blank(w, &mut e);
                    }
                }
            }
            Command::GroupTab(w, g) => {
                if let Some(win) = self.windows.get_mut(&w) {
                    if win.groups.iter().any(|x| x.id == g) {
                        if let Some(i) = win.tabs.iter().rposition(|t| t.group == Some(g)) {
                            let tab = TabId(self.id());
                            let load = LoadId(self.id());
                            let win = self.windows.get_mut(&w).unwrap();
                            win.tabs.insert(
                                i + 1,
                                TabSnapshot {
                                    id: tab,
                                    load,
                                    url: "about:blank".into(),
                                    title: "New Tab".into(),
                                    group: Some(g),
                                    pinned: false,
                                    state: PageState::Loading,
                                    revision: Revision(0),
                                },
                            );
                            win.selected = Some(tab);
                            win.groups.iter_mut().find(|x| x.id == g).unwrap().collapsed = false;
                            e.push(Effect::Page(PageRequest::Open(
                                PageKey { tab, load },
                                "about:blank".into(),
                            )));
                        }
                    }
                }
            }
            Command::MoveGroup(w, g, index) => {
                if let Some(win) = self.windows.get_mut(&w) {
                    let (mut group, rest): (Vec<_>, Vec<_>) =
                        win.tabs.drain(..).partition(|t| t.group == Some(g));
                    if !group.is_empty() {
                        let mut rest = rest;
                        let pos = index.min(rest.len());
                        rest.splice(pos..pos, group.drain(..));
                        win.tabs = rest;
                    } else {
                        win.tabs = rest;
                    }
                }
            }
        }
        // Keep each group contiguous in the strip, preserving member order.
        for win in self.windows.values_mut() {
            keep_pinned_first(win);
            if win.groups.is_empty() {
                continue;
            }
            let mut first = HashMap::new();
            let mut slots = HashMap::new();
            for (index, tab) in win.tabs.iter().enumerate() {
                if let Some(id) = tab.group {
                    first.entry(id).or_insert(index);
                    if Some(tab.id) == win.selected {
                        if let Some(g) = win.groups.iter_mut().find(|g| g.id == id) {
                            g.collapsed = false;
                        }
                    }
                }
                slots.insert(tab.id, tab.group.map_or(index, |id| first[&id]));
            }
            // Stable sort by the first member's slot. Ordered strips need no moves.
            win.tabs.sort_by_key(|tab| slots[&tab.id]);
        }
        self.finish(&mut e);
        e
    }
    pub fn event(&mut self, event: EngineEvent) -> Vec<Effect> {
        let key = match &event {
            EngineEvent::Committed(k, ..)
            | EngineEvent::Failed(k, ..)
            | EngineEvent::Activity(k, ..)
            | EngineEvent::Edited(k, ..)
            | EngineEvent::Released(k) => k.clone(),
        };
        if self.key(key.tab).as_ref() != Some(&key) {
            return vec![];
        }
        let (w, i) = self.locate(key.tab).unwrap();
        let mut e = vec![];
        match event {
            EngineEvent::Committed(_, url, title) => {
                let t = &mut self.windows.get_mut(&w).unwrap().tabs[i];
                if t.state == PageState::Unloaded {
                    return e;
                }
                // A live WebKit view can follow links and navigate its history
                // without replacing the engine handle. Refresh the address
                // and title without duplicating the initial visit.
                let initial = t.state == PageState::Loading;
                t.url = url.clone();
                t.title = title.clone();
                t.state = PageState::Ready;
                if initial {
                    e.push(Effect::Visit(Visit { key, url, title }));
                }
            }
            EngineEvent::Failed(_, reason) => {
                let t = &mut self.windows.get_mut(&w).unwrap().tabs[i];
                if t.state == PageState::Unloaded {
                    return e;
                }
                t.state = PageState::Failed(reason);
                self.invalidate(key.tab);
            }
            EngineEvent::Activity(_, a) => {
                if a.busy() {
                    self.invalidate(key.tab);
                }
                self.activity.insert(key.tab, a);
            }
            EngineEvent::Edited(_, rev) => {
                let t = &mut self.windows.get_mut(&w).unwrap().tabs[i];
                if rev <= t.revision {
                    return e;
                }
                t.revision = rev;
                self.invalidate(key.tab);
            }
            EngineEvent::Released(_) => {
                if let Some(rev) = self.releasing.remove(&key.tab) {
                    if self.windows.get(&w).and_then(|x| x.selected) == Some(key.tab) {
                        return e;
                    }
                    let t = &mut self.windows.get_mut(&w).unwrap().tabs[i];
                    if t.revision == rev && !self.activity.get(&key.tab).is_some_and(Activity::busy)
                    {
                        t.state = PageState::Unloaded;
                    }
                }
            }
        }
        self.finish(&mut e);
        e
    }
    /// Called by memory after its clock establishes the idle threshold.
    pub fn request_save(&mut self, tab: TabId) -> Vec<Effect> {
        let Some((w, i)) = self.locate(tab) else {
            return vec![];
        };
        let win = &self.windows[&w];
        let t = &win.tabs[i];
        if win.selected == Some(tab)
            || self.activity.get(&tab).is_some_and(Activity::busy)
            || t.state != PageState::Ready
        {
            return vec![];
        }
        let rev = t.revision;
        self.pending.insert(tab, rev);
        vec![Effect::Page(PageRequest::Save(self.key(tab).unwrap(), rev))]
    }
    pub fn saved(&mut self, result: SaveResult) -> Vec<Effect> {
        let (key, rev) = match result {
            SaveResult::Failed(k) => {
                if self.key(k.tab).as_ref() == Some(&k) {
                    self.pending.remove(&k.tab);
                }
                return vec![];
            }
            SaveResult::Saved(k, r) => (k, r),
        };
        if self.key(key.tab).as_ref() != Some(&key) || self.pending.get(&key.tab) != Some(&rev) {
            return vec![];
        }
        self.pending.remove(&key.tab);
        let (w, i) = self.locate(key.tab).unwrap();
        let win = &self.windows[&w];
        if win.selected == Some(key.tab)
            || win.tabs[i].revision != rev
            || self.activity.get(&key.tab).is_some_and(Activity::busy)
        {
            return vec![];
        }
        self.releasing.insert(key.tab, rev);
        vec![Effect::Page(PageRequest::Release(key, rev))]
    }
}

impl Tabs {
    /// Restore into new windows, preserving existing work. Old IDs belong to
    /// the saved session. Only the selected page gets a live renderer.
    pub fn append_session(&mut self, snapshots: Vec<WindowSnapshot>) -> Vec<Effect> {
        let mut effects = Vec::new();
        for mut window in snapshots {
            if window.tabs.is_empty() {
                continue;
            }
            keep_pinned_first(&mut window);
            let selected = window
                .tabs
                .iter()
                .position(|t| Some(t.id) == window.selected)
                .unwrap_or(0);
            window.id = WindowId(self.id());
            let mut groups = HashMap::new();
            for group in &mut window.groups {
                let fresh = GroupId(self.id());
                groups.insert(group.id, fresh);
                group.id = fresh;
            }
            for tab in &mut window.tabs {
                tab.id = TabId(self.id());
                tab.group = tab.group.and_then(|g| groups.get(&g).copied());
                tab.state = PageState::Unloaded;
                tab.revision = Revision(0);
                tab.load = LoadId(self.id());
            }
            // Filtering unsupported addresses can leave the selected survivor
            // inside a collapsed group. Its tab must remain visible on restore.
            for group in &mut window.groups {
                if Some(group.id) == window.tabs[selected].group {
                    group.collapsed = false;
                }
            }
            window.selected = Some(window.tabs[selected].id);
            self.open_saved(&mut window.tabs[selected], &mut effects);
            self.windows.insert(window.id, window);
        }
        self.finish(&mut effects);
        effects
    }
}

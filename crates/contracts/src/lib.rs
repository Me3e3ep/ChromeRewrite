//! Messages shared by browser modules. IDs remain stable across moves.
pub mod services;

macro_rules! id {
    ($($name:ident),*) => {$(
        #[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, PartialOrd, Ord)]
        pub struct $name(pub u64);
    )*};
}
id!(WindowId, TabId, GroupId, LoadId, Revision);

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct PageKey {
    pub tab: TabId,
    pub load: LoadId,
}
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Activity {
    pub playing: bool,
    pub call: bool,
    pub sharing: bool,
    /// A download this tab started is unfinished, or the user picked files to
    /// upload in a document that is still open on the same origin.
    pub transferring: bool,
    pub streaming: bool,
    /// The main frame is still loading.
    pub loading: bool,
}
impl Activity {
    pub fn busy(&self) -> bool {
        self.playing
            || self.call
            || self.sharing
            || self.transferring
            || self.streaming
            || self.loading
    }
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PageState {
    Loading,
    Ready,
    Failed(String),
    Unloaded,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TabSnapshot {
    pub id: TabId,
    pub load: LoadId,
    pub url: String,
    pub title: String,
    pub group: Option<GroupId>,
    /// Pinned tabs come first in their window and belong to no group.
    pub pinned: bool,
    pub state: PageState,
    pub revision: Revision,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Group {
    pub id: GroupId,
    pub name: String,
    pub color: String,
    pub collapsed: bool,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WindowSnapshot {
    pub id: WindowId,
    pub tabs: Vec<TabSnapshot>,
    pub selected: Option<TabId>,
    pub groups: Vec<Group>,
}
/// Where a page opened from another page goes. Mirrors Chrome's dispositions:
/// ⌘-click and middle-click open a background tab, ⇧⌘-click and
/// `target=_blank` a foreground tab, ⇧-click a new window.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Disposition {
    BackgroundTab,
    ForegroundTab,
    Window,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Command {
    NewWindow,
    NewTab(WindowId),
    Select(WindowId, TabId),
    CloseTab(WindowId, TabId),
    CloseWindow(WindowId),
    Reopen,
    Move(WindowId, TabId, usize),
    MoveTo(WindowId, TabId, WindowId, usize),
    Navigate(TabId, String),
    SetGroup(WindowId, Vec<TabId>, String, String),
    MoveGroup(WindowId, GroupId, usize),
    JoinGroup(WindowId, TabId, Option<GroupId>),
    DropTab(WindowId, TabId, usize, Option<GroupId>),
    EditGroup(WindowId, GroupId, String, String),
    CollapseGroup(WindowId, GroupId, bool),
    Ungroup(WindowId, GroupId),
    CloseGroup(WindowId, GroupId),
    GroupTab(WindowId, GroupId),
    /// Open a URL from the page in `TabId` (the opener). New tabs follow
    /// Chrome's opener order and join the opener's group.
    OpenLink(TabId, String, Disposition),
    /// Pin a tab after the last pinned one, leaving its group, or unpin it
    /// to the first place after the pinned tabs.
    SetPinned(WindowId, TabId, bool),
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PageRequest {
    Open(PageKey, String),
    /// A typed address for a live tab: current key, fresh key, address. The
    /// engine may keep the native page and its back/forward history under the
    /// fresh key. Otherwise it closes the current page and opens a new one.
    Navigate(PageKey, PageKey, String),
    Close(PageKey),
    Save(PageKey, Revision),
    Release(PageKey, Revision),
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum EngineEvent {
    Committed(PageKey, String, String),
    Failed(PageKey, String),
    Activity(PageKey, Activity),
    Edited(PageKey, Revision),
    Released(PageKey),
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Visit {
    pub key: PageKey,
    pub url: String,
    pub title: String,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SaveResult {
    Saved(PageKey, Revision),
    Failed(PageKey),
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Effect {
    Page(PageRequest),
    Visit(Visit),
    Window(WindowSnapshot),
}

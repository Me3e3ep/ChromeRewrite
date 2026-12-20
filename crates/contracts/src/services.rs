//! Boundaries for independent module implementations. The app supplies the
//! concrete services. Never forward credential or request data to telemetry.
use crate::{PageKey, Visit};
use std::time::Duration;

/// C obtains canonical origins from the engine, never from page scripts.
/// D checks both frame and top-level origins. Recheck on navigation before fill.
pub struct LoginContext<'a> {
    pub page: &'a PageKey,
    pub top_origin: &'a str,
    pub frame_origin: &'a str,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FillOffer {
    Unavailable,
    Locked,
    AskUser,
}

/// Only the offer crosses the shared message boundary. Secret handling stays
/// in the private D/C adapter after the user accepts.
pub trait Autofill {
    fn offer(&self, context: LoginContext<'_>) -> FillOffer;
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ResourceKind {
    Document,
    Script,
    Image,
    Media,
    Other,
}

/// Borrowed for a single decision. Do not retain or log request URLs.
pub struct RequestContext<'a> {
    pub top_origin: &'a str,
    pub url: &'a str,
    pub kind: ResourceKind,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Decision {
    Allow,
    Block,
}

/// H provides the current rule set to C before the first navigation.
/// Engines with declarative filtering can use this as a reference in tests.
pub trait RequestFilter {
    fn decide(&self, request: RequestContext<'_>) -> Decision;
}

/// C and B publish numeric samples to I. Times are relative to run start.
/// Process footprints are raw observations and may overlap.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Measurement {
    Process { pid: u32, footprint_bytes: u64 },
    Tabs { loaded: u32, unloaded: u32 },
    Reload { until_interactive: Duration },
    FilterBytes(u64),
}

pub trait MetricsSink {
    fn record(&mut self, elapsed: Duration, sample: Measurement);
}

/// E consumes B's successful navigation events. Replay must be idempotent.
pub trait History {
    type Error;
    fn record_visit(&mut self, visit: &Visit) -> Result<(), Self::Error>;
    fn search(&self, query: &str, limit: usize) -> Result<Vec<Visit>, Self::Error>;
}

/// G records visibility changes against a monotonic clock. Each poll proposes
/// candidates only. B must still match the live load and check current activity.
pub trait IdlePolicy {
    fn observe(&mut self, now: Duration, page: &PageKey, visible: bool, activity: &crate::Activity);
    fn forget(&mut self, page: &PageKey);
    fn candidates(&self, now: Duration) -> Vec<PageKey>;
}

/// F receives an opaque checkpoint from the engine adapter. The implementation
/// reports Saved only after the matching revision is durable.
pub trait CheckpointStore {
    type Checkpoint;
    type Error;
    fn save(
        &mut self,
        page: &PageKey,
        revision: crate::Revision,
        data: Self::Checkpoint,
    ) -> crate::SaveResult;
    fn restore(
        &self,
        page: &PageKey,
        revision: crate::Revision,
    ) -> Result<Option<Self::Checkpoint>, Self::Error>;
}

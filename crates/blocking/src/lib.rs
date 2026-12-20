//! Small, auditable domain filter and WebKit content blocker compiler.
//! Rules match exact hosts and their subdomains. No request data is retained.
pub use contracts::services::{Decision, RequestContext, RequestFilter, ResourceKind};
use std::collections::BTreeSet;

#[derive(Clone, Debug)]
pub struct RuleSet {
    version: String,
    hosts: BTreeSet<String>,
    exceptions: BTreeSet<String>,
}

#[derive(Debug, PartialEq, Eq)]
pub enum RuleError {
    InvalidHost,
    EmptyVersion,
    EmptyRules,
}

fn valid_host(host: &str) -> bool {
    host.len() <= 253
        && host.contains('.')
        && host.split('.').all(|label| {
            !label.is_empty()
                && label.len() <= 63
                && !label.starts_with('-')
                && !label.ends_with('-')
                && label
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b == b'-')
        })
}

// Accept only HTTP(S) URLs with a plain DNS authority, optionally a numeric port.
// Unsupported or malformed authorities are allowed by the reference filter.
fn host_of(url: &str) -> Option<String> {
    let (scheme, rest) = url.split_once("://")?;
    if !scheme.eq_ignore_ascii_case("https") && !scheme.eq_ignore_ascii_case("http") {
        return None;
    }
    let authority = rest.split(['/', '?', '#']).next()?;
    let host = if let Some((host, port)) = authority.split_once(':') {
        if port.is_empty() || !port.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        host
    } else {
        authority
    };
    valid_host(host).then(|| host.to_ascii_lowercase())
}

fn matches_host(host: &str, rule: &str) -> bool {
    host == rule
        || host
            .strip_suffix(rule)
            .is_some_and(|prefix| prefix.ends_with('.'))
}

fn normalize(host: &str) -> Result<String, RuleError> {
    if valid_host(host) {
        Ok(host.to_ascii_lowercase())
    } else {
        Err(RuleError::InvalidHost)
    }
}

impl RuleSet {
    pub fn new(version: &str, hosts: &[&str]) -> Result<Self, RuleError> {
        if version.trim().is_empty() {
            return Err(RuleError::EmptyVersion);
        }
        let hosts = hosts
            .iter()
            .map(|h| normalize(h))
            .collect::<Result<BTreeSet<_>, _>>()?;
        if hosts.is_empty() {
            return Err(RuleError::EmptyRules);
        }
        Ok(Self {
            version: version.into(),
            hosts,
            exceptions: BTreeSet::new(),
        })
    }

    /// Exceptions match the exact top-level host, including its scheme-independent port variants.
    pub fn set_exception(&mut self, host: &str, enabled: bool) -> Result<(), RuleError> {
        let host = normalize(host)?;
        if enabled {
            self.exceptions.insert(host);
        } else {
            self.exceptions.remove(&host);
        }
        Ok(())
    }

    pub fn version(&self) -> &str {
        &self.version
    }

    /// Approximate owned heap payload in bytes, excluding allocator/tree overhead.
    pub fn heap_payload_bytes(&self) -> usize {
        self.version.capacity()
            + self
                .hosts
                .iter()
                .chain(&self.exceptions)
                .map(String::capacity)
                .sum::<usize>()
    }

    /// WebKit content blocker JSON. The rules apply to subresources only.
    /// Compile and install successfully before replacing the active engine rule list.
    pub fn webkit_json(&self) -> String {
        let mut json = String::from("[");
        for (index, host) in self.hosts.iter().enumerate() {
            if index != 0 {
                json.push(',');
            }
            // Host validation restricts characters to ASCII letters, digits, dots and hyphens.
            let escaped = host.replace('.', "[.]");
            json.push_str(&format!(r#"{{"trigger":{{"url-filter":"^https?://([^/]+[.])?{escaped}(:[0-9]+)?/","url-filter-is-case-sensitive":false,"resource-type":["script","image","media","style-sheet","font","raw"]"#));
            if !self.exceptions.is_empty() {
                json.push_str(",\"unless-top-url\":[");
                for (i, exception) in self.exceptions.iter().enumerate() {
                    if i != 0 {
                        json.push(',');
                    }
                    let escaped = exception.replace('.', "[.]");
                    json.push_str(&format!(r#""^https?://{escaped}(:[0-9]+)?/""#));
                }
                json.push(']');
            }
            json.push_str(r#"},"action":{"type":"block"}}"#);
        }
        json.push(']');
        json
    }
}

impl RequestFilter for RuleSet {
    fn decide(&self, request: RequestContext<'_>) -> Decision {
        if request.kind == ResourceKind::Document {
            return Decision::Allow;
        }
        let top = host_of(request.top_origin);
        if top.as_ref().is_some_and(|h| self.exceptions.contains(h)) {
            return Decision::Allow;
        }
        let Some(host) = host_of(request.url) else {
            return Decision::Allow;
        };
        if self.hosts.iter().any(|rule| matches_host(&host, rule)) {
            Decision::Block
        } else {
            Decision::Allow
        }
    }
}

/// A candidate replaces the current rules only after validation and engine installation.
pub struct RuleStore {
    active: RuleSet,
}

impl RuleStore {
    pub fn new(active: RuleSet) -> Self {
        Self { active }
    }

    pub fn active(&self) -> &RuleSet {
        &self.active
    }

    /// The callback must compile and install the candidate atomically on the engine side.
    pub fn install<E>(
        &mut self,
        candidate: RuleSet,
        install: impl FnOnce(&str) -> Result<(), E>,
    ) -> Result<(), E> {
        install(&candidate.webkit_json())?;
        self.active = candidate;
        Ok(())
    }
}

/// Synthetic fixture, suitable for tests and examples only.
pub fn synthetic_rules() -> RuleSet {
    RuleSet::new("synthetic-v1", &["tracker.example", "ads.example"]).expect("valid fixture")
}

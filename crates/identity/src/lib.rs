//! User-mediated credential storage. Origins and page IDs must come from the engine.
pub use contracts::services::{Autofill, FillOffer, LoginContext};
use contracts::PageKey;

#[cfg(target_os = "macos")]
pub mod keychain;

/// Deliberately lacks Debug and Clone to reduce accidental disclosure.
pub struct Credential {
    username: String,
    password: String,
}
impl Credential {
    pub fn new(username: String, password: String) -> Self {
        Self { username, password }
    }
    pub fn expose_to_engine(&self) -> (&str, &str) {
        (&self.username, &self.password)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    InvalidOrigin,
    Stale,
    Cancelled,
    Locked,
    Store,
    Missing,
}

/// One credential per origin in this initial implementation.
pub trait CredentialStore {
    /// Check metadata without retrieving the password.
    fn contains(&self, origin: &str) -> Result<bool, Error>;
    fn get(&self, origin: &str) -> Result<Option<Credential>, Error>;
    fn put(&mut self, origin: &str, credential: &Credential) -> Result<(), Error>;
}

#[derive(Default)]
pub struct MockStore {
    entries: std::collections::HashMap<String, (String, String)>,
    pub locked: bool,
}
impl CredentialStore for MockStore {
    fn contains(&self, origin: &str) -> Result<bool, Error> {
        if self.locked {
            return Err(Error::Locked);
        }
        Ok(self.entries.contains_key(origin))
    }
    fn get(&self, origin: &str) -> Result<Option<Credential>, Error> {
        if self.locked {
            return Err(Error::Locked);
        }
        Ok(self
            .entries
            .get(origin)
            .map(|(u, p)| Credential::new(u.clone(), p.clone())))
    }
    fn put(&mut self, origin: &str, credential: &Credential) -> Result<(), Error> {
        if self.locked {
            return Err(Error::Locked);
        }
        self.entries.insert(
            origin.into(),
            (credential.username.clone(), credential.password.clone()),
        );
        Ok(())
    }
}

// Accept a conservative subset of serialized HTTPS origins. Reject URL syntax,
// Unicode and ambiguous authority forms. The engine supplies canonical origins.
fn origin(s: &str) -> Result<&str, Error> {
    let hostport = s.strip_prefix("https://").ok_or(Error::InvalidOrigin)?;
    let (host, port) = match hostport.split_once(':') {
        Some((h, p)) => (h, Some(p)),
        None => (hostport, None),
    };
    if host.is_empty()
        || host.len() > 253
        || !host.is_ascii()
        || host.split('.').any(|l| {
            l.is_empty()
                || l.len() > 63
                || l.starts_with('-')
                || l.ends_with('-')
                || !l
                    .bytes()
                    .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
        })
        || port.is_some_and(|p| {
            p.is_empty()
                || p.starts_with('0')
                || p.parse::<u16>().is_err()
                || p == "443"
                || !p.bytes().all(|b| b.is_ascii_digit())
        })
    {
        return Err(Error::InvalidOrigin);
    }
    Ok(s)
}
fn verified<'a>(ctx: &LoginContext<'a>) -> Result<&'a str, Error> {
    let top = origin(ctx.top_origin)?;
    if top != origin(ctx.frame_origin)? {
        return Err(Error::InvalidOrigin);
    }
    Ok(top)
}

/// An offer is bound to a specific navigation and origin. Keep it in trusted UI.
pub struct Prompt {
    page: PageKey,
    origin: String,
}
pub struct Identity<S> {
    store: S,
}
impl<S: CredentialStore> Identity<S> {
    pub fn new(store: S) -> Self {
        Self { store }
    }
    pub fn store_mut(&mut self) -> &mut S {
        &mut self.store
    }
    pub fn prompt(&self, ctx: LoginContext<'_>) -> Result<Prompt, Error> {
        Ok(Prompt {
            origin: verified(&ctx)?.into(),
            page: ctx.page.clone(),
        })
    }
    fn recheck<'a>(
        &self,
        prompt: &Prompt,
        ctx: &LoginContext<'a>,
        approved: bool,
    ) -> Result<&'a str, Error> {
        if !approved {
            return Err(Error::Cancelled);
        }
        let o = verified(ctx)?;
        if prompt.page != *ctx.page || prompt.origin != o {
            return Err(Error::Stale);
        }
        Ok(o)
    }
    /// Call only after trusted UI approval, using a fresh engine context.
    pub fn save(
        &mut self,
        prompt: &Prompt,
        ctx: LoginContext<'_>,
        approved: bool,
        credential: &Credential,
    ) -> Result<(), Error> {
        let o = self.recheck(prompt, &ctx, approved)?;
        self.store.put(o, credential)
    }
    /// Deliver immediately to the verified frame, with another engine-side check.
    pub fn fill(
        &self,
        prompt: &Prompt,
        ctx: LoginContext<'_>,
        approved: bool,
    ) -> Result<Credential, Error> {
        let o = self.recheck(prompt, &ctx, approved)?;
        self.store.get(o)?.ok_or(Error::Missing)
    }
}
impl<S: CredentialStore> Autofill for Identity<S> {
    fn offer(&self, ctx: LoginContext<'_>) -> FillOffer {
        let Ok(o) = verified(&ctx) else {
            return FillOffer::Unavailable;
        };
        match self.store.contains(o) {
            Ok(true) => FillOffer::AskUser,
            Err(Error::Locked) => FillOffer::Locked,
            _ => FillOffer::Unavailable,
        }
    }
}

//! macOS login Keychain generic-password adapter. No credentials enter subprocess arguments.
use crate::{origin, Credential, CredentialStore, Error};
use std::{ffi::c_void, ptr};

#[link(name = "Security", kind = "framework")]
extern "C" {
    fn SecKeychainFindGenericPassword(
        k: *const c_void,
        sl: u32,
        s: *const u8,
        al: u32,
        a: *const u8,
        len: *mut u32,
        data: *mut *mut c_void,
        item: *mut *mut c_void,
    ) -> i32;
    fn SecKeychainAddGenericPassword(
        k: *const c_void,
        sl: u32,
        s: *const u8,
        al: u32,
        a: *const u8,
        len: u32,
        data: *const c_void,
        item: *mut *mut c_void,
    ) -> i32;
    fn SecKeychainItemModifyAttributesAndData(
        item: *mut c_void,
        attrs: *const c_void,
        len: u32,
        data: *const c_void,
    ) -> i32;
    fn SecKeychainItemFreeContent(attrs: *mut c_void, data: *mut c_void) -> i32;
    fn SecKeychainGetUserInteractionAllowed(state: *mut u8) -> i32;
    fn SecKeychainSetUserInteractionAllowed(state: u8) -> i32;
}
#[link(name = "CoreFoundation", kind = "framework")]
extern "C" {
    fn CFRelease(value: *const c_void);
}
const ACCOUNT: &[u8] = b"browser-login-v1";
fn status(code: i32) -> Error {
    match code {
        -25308 | -25293 => Error::Locked,
        -128 => Error::Cancelled,
        _ => Error::Store,
    }
}
pub struct Keychain;
impl CredentialStore for Keychain {
    fn contains(&self, o: &str) -> Result<bool, Error> {
        origin(o)?;
        let mut item = ptr::null_mut();
        let code = unsafe {
            SecKeychainFindGenericPassword(
                ptr::null(),
                o.len() as u32,
                o.as_ptr(),
                ACCOUNT.len() as u32,
                ACCOUNT.as_ptr(),
                ptr::null_mut(),
                ptr::null_mut(),
                &mut item,
            )
        };
        match code {
            0 => {
                unsafe {
                    CFRelease(item);
                }
                Ok(true)
            }
            -25300 => Ok(false),
            _ => Err(status(code)),
        }
    }
    fn get(&self, o: &str) -> Result<Option<Credential>, Error> {
        origin(o)?;
        let (mut len, mut data) = (0, ptr::null_mut());
        // Security owns the returned buffer until SecKeychainItemFreeContent.
        let code = unsafe {
            SecKeychainFindGenericPassword(
                ptr::null(),
                o.len() as u32,
                o.as_ptr(),
                ACCOUNT.len() as u32,
                ACCOUNT.as_ptr(),
                &mut len,
                &mut data,
                ptr::null_mut(),
            )
        };
        if code == -25300 {
            return Ok(None);
        }
        if code != 0 {
            return Err(status(code));
        }
        let result = unsafe {
            let bytes = if len == 0 || data.is_null() {
                &[][..]
            } else {
                std::slice::from_raw_parts(data.cast::<u8>(), len as usize)
            };
            let parsed = bytes.get(..4).and_then(|h| {
                let n = u32::from_be_bytes(h.try_into().ok()?) as usize;
                let rest = bytes.get(4..)?;
                Some(Credential::new(
                    std::str::from_utf8(rest.get(..n)?).ok()?.into(),
                    std::str::from_utf8(rest.get(n..)?).ok()?.into(),
                ))
            });
            SecKeychainItemFreeContent(ptr::null_mut(), data);
            parsed
        };
        result.map(Some).ok_or(Error::Store)
    }
    fn put(&mut self, o: &str, c: &Credential) -> Result<(), Error> {
        origin(o)?;
        let n = u32::try_from(c.username.len()).map_err(|_| Error::Store)?;
        let mut bytes = n.to_be_bytes().to_vec();
        bytes.extend_from_slice(c.username.as_bytes());
        bytes.extend_from_slice(c.password.as_bytes());
        let len = u32::try_from(bytes.len()).map_err(|_| Error::Store)?;
        let mut item = ptr::null_mut();
        let found = unsafe {
            SecKeychainFindGenericPassword(
                ptr::null(),
                o.len() as u32,
                o.as_ptr(),
                ACCOUNT.len() as u32,
                ACCOUNT.as_ptr(),
                ptr::null_mut(),
                ptr::null_mut(),
                &mut item,
            )
        };
        let code = unsafe {
            if found == -25300 {
                SecKeychainAddGenericPassword(
                    ptr::null(),
                    o.len() as u32,
                    o.as_ptr(),
                    ACCOUNT.len() as u32,
                    ACCOUNT.as_ptr(),
                    len,
                    bytes.as_ptr().cast(),
                    ptr::null_mut(),
                )
            } else if found == 0 {
                let result = SecKeychainItemModifyAttributesAndData(
                    item,
                    ptr::null(),
                    len,
                    bytes.as_ptr().cast(),
                );
                CFRelease(item);
                result
            } else {
                found
            }
        };
        bytes.fill(0);
        if code == 0 {
            Ok(())
        } else {
            Err(status(code))
        }
    }
}

/// `session_key` for work nobody asked for, such as releasing an idle tab.
/// It never shows Keychain UI: an item that needs a password or an access
/// prompt fails with `Error::Locked` (errSecInteractionNotAllowed) instead.
/// The setting is process-wide: while this runs, a Keychain call on another
/// thread gets no UI either. Call it from the main thread.
pub fn session_key_quiet(create: bool, out: &mut [u8; 32]) -> Result<(), Error> {
    let mut allowed = 1;
    if unsafe { SecKeychainGetUserInteractionAllowed(&mut allowed) } != 0
        || unsafe { SecKeychainSetUserInteractionAllowed(0) } != 0
    {
        return Err(Error::Store);
    }
    let result = session_key(create, out);
    unsafe { SecKeychainSetUserInteractionAllowed(allowed) };
    result
}

/// Separate service from website logins. Generate a key only for a new
/// session file, never to work around locked or missing recovery credentials.
pub fn session_key(create: bool, out: &mut [u8; 32]) -> Result<(), Error> {
    const SERVICE: &[u8] = b"ChromeRewrite.session.v1";
    const USER: &[u8] = b"local-session";
    let (mut len, mut data) = (0, ptr::null_mut());
    // Security returns a borrowed allocation, released below after copying.
    let code = unsafe {
        SecKeychainFindGenericPassword(
            ptr::null(),
            SERVICE.len() as u32,
            SERVICE.as_ptr(),
            USER.len() as u32,
            USER.as_ptr(),
            &mut len,
            &mut data,
            ptr::null_mut(),
        )
    };
    match code {
        0 if !data.is_null() => unsafe {
            if len == 32 {
                ptr::copy_nonoverlapping(data.cast::<u8>(), out.as_mut_ptr(), 32);
            }
            SecKeychainItemFreeContent(ptr::null_mut(), data);
            if len == 32 {
                Ok(())
            } else {
                Err(Error::Store)
            }
        },
        -25300 if create => {
            // A null generator selects the system default.
            unsafe extern "C" {
                fn SecRandomCopyBytes(rng: *const c_void, n: usize, bytes: *mut u8) -> i32;
            }
            if unsafe { SecRandomCopyBytes(ptr::null(), out.len(), out.as_mut_ptr()) } != 0 {
                return Err(Error::Store);
            }
            let added = unsafe {
                SecKeychainAddGenericPassword(
                    ptr::null(),
                    SERVICE.len() as u32,
                    SERVICE.as_ptr(),
                    USER.len() as u32,
                    USER.as_ptr(),
                    32,
                    out.as_ptr().cast(),
                    ptr::null_mut(),
                )
            };
            if added == 0 {
                Ok(())
            } else {
                Err(status(added))
            }
        }
        -25300 => Err(Error::Missing),
        other => Err(status(other)),
    }
}

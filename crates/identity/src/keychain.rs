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

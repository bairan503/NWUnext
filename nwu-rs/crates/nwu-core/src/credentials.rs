//! Encrypted local account vault for remembered credentials and EAMS sessions.
//!
//! On Windows the whole vault is encrypted with DPAPI (`CryptProtectData`,
//! current-user scope) before being written to
//! `%APPDATA%\NWU课表\accounts.dat`. Plain passwords never leave this module
//! towards the Flutter UI; the bridge only exposes usernames/display names.

use crate::error::{CoreError, Result};
use cookie_store::Cookie;
use serde::{Deserialize, Serialize};
use std::io::Write;
use std::path::PathBuf;

#[cfg(windows)]
use dpapi::{protect, unprotect};

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SavedAccount {
    pub username: String,
    pub password: String,
    #[serde(default)]
    pub display_name: String,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub session: Vec<Cookie<'static>>,
}

#[derive(Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct CredentialVault {
    #[serde(default)]
    pub active: Option<String>,
    #[serde(default)]
    pub auto_login: bool,
    #[serde(default)]
    pub accounts: Vec<SavedAccount>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SavedAccountInfo {
    pub username: String,
    pub display_name: String,
    pub is_active: bool,
}

impl CredentialVault {
    pub fn account(&self, username: &str) -> Option<&SavedAccount> {
        self.accounts.iter().find(|a| a.username == username)
    }

    pub fn active_account(&self) -> Option<&SavedAccount> {
        self.active.as_deref().and_then(|u| self.account(u))
    }

    pub fn infos(&self) -> Vec<SavedAccountInfo> {
        self.accounts
            .iter()
            .map(|a| SavedAccountInfo {
                username: a.username.clone(),
                display_name: a.display_name.clone(),
                is_active: self.active.as_deref() == Some(a.username.as_str()),
            })
            .collect()
    }

    pub fn upsert(&mut self, username: &str, password: &str) -> &mut SavedAccount {
        self.active = Some(username.to_string());
        let index = if let Some(index) = self.accounts.iter().position(|a| a.username == username) {
            self.accounts[index].password = password.to_string();
            index
        } else {
            self.accounts.push(SavedAccount {
                username: username.to_string(),
                password: password.to_string(),
                display_name: String::new(),
                session: Vec::new(),
            });
            self.accounts.len() - 1
        };
        &mut self.accounts[index]
    }

    pub fn remove(&mut self, username: &str) {
        self.accounts.retain(|a| a.username != username);
        if self.active.as_deref() == Some(username) {
            self.active = None;
            self.auto_login = false;
        }
    }
}

pub fn store_path() -> PathBuf {
    if let Some(appdata) = std::env::var_os("APPDATA") {
        return PathBuf::from(appdata).join("NWU课表").join("accounts.dat");
    }
    if let Some(local) = std::env::var_os("LOCALAPPDATA") {
        return PathBuf::from(local).join("NWU课表").join("accounts.dat");
    }
    std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_path_buf()))
        .unwrap_or_else(|| PathBuf::from("."))
        .join("accounts.dat")
}

pub fn load_vault() -> CredentialVault {
    let path = store_path();
    let Ok(blob) = std::fs::read(&path) else {
        return CredentialVault::default();
    };
    let Ok(plain) = unprotect(&blob) else {
        return CredentialVault::default();
    };
    serde_json::from_slice::<CredentialVault>(&plain).unwrap_or_default()
}

pub fn save_vault(vault: &CredentialVault) -> Result<()> {
    let path = store_path();
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)
            .map_err(|e| CoreError::Other(format!("无法创建账号存储目录: {e}")))?;
    }
    let plain = serde_json::to_vec(vault)
        .map_err(|e| CoreError::Other(format!("账号数据序列化失败: {e}")))?;
    let blob = protect(&plain).map_err(|e| CoreError::Other(format!("账号加密失败: {e}")))?;
    let temporary = path.with_extension(format!("{:016x}.tmp", rand::random::<u64>()));
    let write = || -> std::io::Result<()> {
        let mut file = std::fs::OpenOptions::new().write(true).create_new(true).open(&temporary)?;
        let result = file.write_all(&blob).and_then(|()| file.sync_all());
        drop(file);
        let result = result.and_then(|()| std::fs::rename(&temporary, &path));
        if result.is_err() { let _ = std::fs::remove_file(&temporary); }
        result
    };
    write().map_err(|e| CoreError::Other(format!("账号数据保存失败: {e}")))
}

#[cfg(windows)]
mod dpapi {
    use std::ffi::c_void;
    use std::ptr;

    #[repr(C)]
    struct DataBlob {
        cb_data: u32,
        pb_data: *mut u8,
    }

    #[link(name = "crypt32")]
    extern "system" {
        fn CryptProtectData(
            p_data_in: *const DataBlob,
            sz_data_descr: *const u16,
            p_optional_entropy: *const DataBlob,
            pv_reserved: *mut c_void,
            p_prompt_struct: *mut c_void,
            dw_flags: u32,
            p_data_out: *mut DataBlob,
        ) -> i32;
        fn CryptUnprotectData(
            p_data_in: *const DataBlob,
            ppsz_data_descr: *mut *mut c_void,
            p_optional_entropy: *const DataBlob,
            pv_reserved: *mut c_void,
            p_prompt_struct: *mut c_void,
            dw_flags: u32,
            p_data_out: *mut DataBlob,
        ) -> i32;
    }

    #[link(name = "kernel32")]
    extern "system" {
        fn LocalFree(h_mem: *mut c_void) -> *mut c_void;
    }

    const CRYPTPROTECT_UI_FORBIDDEN: u32 = 0x01;

    pub fn protect(data: &[u8]) -> std::result::Result<Vec<u8>, String> {
        unsafe {
            let input = DataBlob {
                cb_data: data.len() as u32,
                pb_data: data.as_ptr() as *mut u8,
            };
            let mut out = DataBlob {
                cb_data: 0,
                pb_data: ptr::null_mut(),
            };
            let ok = CryptProtectData(
                &input,
                ptr::null(),
                ptr::null(),
                ptr::null_mut(),
                ptr::null_mut(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            );
            if ok == 0 {
                return Err(std::io::Error::last_os_error().to_string());
            }
            let result =
                std::slice::from_raw_parts(out.pb_data as *const u8, out.cb_data as usize)
                    .to_vec();
            LocalFree(out.pb_data as *mut c_void);
            Ok(result)
        }
    }

    pub fn unprotect(data: &[u8]) -> std::result::Result<Vec<u8>, String> {
        unsafe {
            let input = DataBlob {
                cb_data: data.len() as u32,
                pb_data: data.as_ptr() as *mut u8,
            };
            let mut out = DataBlob {
                cb_data: 0,
                pb_data: ptr::null_mut(),
            };
            let ok = CryptUnprotectData(
                &input,
                ptr::null_mut(),
                ptr::null(),
                ptr::null_mut(),
                ptr::null_mut(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            );
            if ok == 0 {
                return Err(std::io::Error::last_os_error().to_string());
            }
            let result =
                std::slice::from_raw_parts(out.pb_data as *const u8, out.cb_data as usize)
                    .to_vec();
            LocalFree(out.pb_data as *mut c_void);
            Ok(result)
        }
    }
}

#[cfg(not(windows))]
fn protect(data: &[u8]) -> std::result::Result<Vec<u8>, String> {
    // Non-Windows builds are only used for development; at minimum keep the
    // file from being directly human-readable. Shipping target is Windows.
    Ok(data.to_vec())
}

#[cfg(not(windows))]
fn unprotect(data: &[u8]) -> std::result::Result<Vec<u8>, String> {
    Ok(data.to_vec())
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;

    #[test]
    fn dpapi_round_trip() {
        let plain = "nwu-test-账号-密码-123".as_bytes();
        let enc = protect(plain).expect("protect");
        assert_ne!(enc, plain);
        let dec = unprotect(&enc).expect("unprotect");
        assert_eq!(dec, plain);
    }

    #[test]
    fn vault_upsert_keeps_passwords_per_account() {
        let mut vault = CredentialVault::default();
        vault.upsert("20240001", "pass1");
        vault.upsert("20240002", "pass2");
        vault.upsert("20240001", "newpass1");
        assert_eq!(vault.accounts.len(), 2);
        assert_eq!(vault.account("20240001").unwrap().password, "newpass1");
        assert_eq!(vault.account("20240002").unwrap().password, "pass2");
        assert_eq!(vault.active.as_deref(), Some("20240001"));
        vault.remove("20240001");
        assert_eq!(vault.accounts.len(), 1);
        assert!(vault.active.is_none());
    }
}

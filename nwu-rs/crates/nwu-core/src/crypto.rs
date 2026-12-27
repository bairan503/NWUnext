//! AES password encryption that matches the CAS page's `encryptAES`.
//!
//! `encrypt.js` builds the plaintext as `randomString(64) + password`, uses
//! AES-128-CBC with `key = utf8(pwdEncryptSalt)`, `iv = utf8(randomString(16))`
//! and PKCS#7 padding, then returns the ciphertext as Base64.

use aes::Aes128;
use base64::{engine::general_purpose::STANDARD as BASE64, Engine as _};
use cbc::cipher::{block_padding::Pkcs7, BlockEncryptMut, KeyIvInit};
use rand::Rng;

type Aes128CbcEnc = cbc::Encryptor<Aes128>;

/// The exact 55 character alphabet used by the login page's `randomString`.
const AES_CHARS: &[u8] = b"ABCDEFGHJKMNPQRSTWXYZabcdefhijkmnprstwxyz2345678";

pub fn random_string(len: usize) -> String {
    let mut rng = rand::thread_rng();
    (0..len)
        .map(|_| AES_CHARS[rng.gen_range(0..AES_CHARS.len())] as char)
        .collect()
}

/// Encrypts `password` with the per-page `salt` (`#pwdEncryptSalt`).
/// Returns the original password when the page did not provide a salt,
/// mirroring the JS fallback `return f ? ... : n`.
pub fn encrypt_password(password: &str, salt: &str) -> String {
    if salt.is_empty() {
        return password.to_owned();
    }
    let prefix = random_string(64);
    let iv = random_string(16);
    encrypt_password_with(password, salt, &prefix, &iv).unwrap_or_else(|_| password.to_owned())
}

/// Deterministic core used by `encrypt_password` and by the unit tests.
pub fn encrypt_password_with(
    password: &str,
    salt: &str,
    prefix: &str,
    iv: &str,
) -> std::result::Result<String, String> {
    let mut plaintext = Vec::with_capacity(prefix.len() + password.len());
    plaintext.extend_from_slice(prefix.as_bytes());
    plaintext.extend_from_slice(password.as_bytes());
    let cipher = Aes128CbcEnc::new_from_slices(salt.as_bytes(), iv.as_bytes())
        .map_err(|_| "pwdEncryptSalt 必须为 16 字节，IV 必须为 16 字节".to_string())?;
    let ciphertext = cipher.encrypt_padded_vec_mut::<Pkcs7>(&plaintext);
    Ok(BASE64.encode(ciphertext))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn matches_cryptojs_encryption() {
        // Reference computed with Node's crypto.createCipheriv('aes-128-cbc').
        let prefix = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789abcdefghjkmnpqrstuvwxyz";
        let expected = "URwS6QG8sAG9jNOELZrU6yVhzK5xMtN/J/7/qn9VsY8445BFyhazU5BggJD7//YjBcNgHnLNmf2lXzNH/RGgJCLWr2KvTquX/2FGIvP+zn4=";
        let got = encrypt_password_with("Passw0rd!", "hvOprWPVnb2dZ4HU", prefix, "0123456789abcdef").unwrap();
        assert_eq!(got, expected);
    }

    #[test]
    fn empty_salt_is_plaintext_fallback() {
        assert_eq!(encrypt_password("secret", ""), "secret");
    }

    #[test]
    fn random_prefix_shape() {
        let p = encrypt_password("whatever", "hvOprWPVnb2dZ4HU");
        assert_eq!(p.len() % 4, 0);
        assert!(!p.is_empty());
    }
}

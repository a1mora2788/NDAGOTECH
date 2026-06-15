use aes_gcm::{Aes256Gcm, KeyInit, aead::{Aead, OsRng, rand_core::RngCore}};
use aes_gcm::aead::generic_array::GenericArray;
use sha2::{Sha256, Digest};
use base64::{Engine as _, engine::general_purpose::STANDARD as BASE64};
use std::fs;
use crate::error::AppError;

const NONCE_LEN: usize = 12;
const KEY_LEN: usize = 32;

pub fn generate_and_save_key(path: &str) -> Result<(), AppError> {
    let mut key = [0u8; KEY_LEN];
    OsRng.fill_bytes(&mut key);
    let encoded = BASE64.encode(&key);

    if let Some(parent) = std::path::Path::new(path).parent() {
        fs::create_dir_all(parent)
            .map_err(|e| AppError::CryptoError(format!("Cannot create key dir: {}", e)))?;
    }

    fs::write(path, &encoded)
        .map_err(|e| AppError::CryptoError(format!("Cannot write key: {}", e)))?;

    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(path, fs::Permissions::from_mode(0o600))
            .map_err(|e| AppError::CryptoError(e.to_string()))?;
    }

    Ok(())
}

pub fn load_key(path: &str) -> Result<[u8; KEY_LEN], AppError> {
    let encoded = fs::read_to_string(path)
        .map_err(|e| AppError::CryptoError(format!("Cannot read key at {}: {}", path, e)))?;
    let bytes = BASE64.decode(encoded.trim())
        .map_err(|e| AppError::CryptoError(format!("Invalid key encoding: {}", e)))?;
    bytes.try_into()
        .map_err(|_| AppError::CryptoError("Key must be 32 bytes".into()))
}

pub fn encrypt(key: &[u8; KEY_LEN], plaintext: &[u8]) -> Result<Vec<u8>, AppError> {
    let cipher = Aes256Gcm::new(GenericArray::from_slice(key));
    let mut nonce_bytes = [0u8; NONCE_LEN];
    OsRng.fill_bytes(&mut nonce_bytes);
    let nonce = GenericArray::from_slice(&nonce_bytes);
    let ciphertext = cipher.encrypt(nonce, plaintext)
        .map_err(|e| AppError::CryptoError(format!("Encryption failed: {}", e)))?;
    let mut result = nonce_bytes.to_vec();
    result.extend(ciphertext);
    Ok(result)
}

pub fn decrypt(key: &[u8; KEY_LEN], data: &[u8]) -> Result<Vec<u8>, AppError> {
    if data.len() < NONCE_LEN {
        return Err(AppError::CryptoError("Ciphertext too short".into()));
    }
    let (nonce_bytes, ciphertext) = data.split_at(NONCE_LEN);
    let cipher = Aes256Gcm::new(GenericArray::from_slice(key));
    let nonce = GenericArray::from_slice(nonce_bytes);
    cipher.decrypt(nonce, ciphertext)
        .map_err(|e| AppError::CryptoError(format!("Decryption failed: {}", e)))
}

pub fn device_fingerprint() -> String {
    let mut hasher = Sha256::new();
    if let Ok(machine_id) = fs::read_to_string("/etc/machine-id") {
        hasher.update(machine_id.trim().as_bytes());
    }
    if let Ok(hostname) = hostname::get() {
        hasher.update(hostname.to_string_lossy().as_bytes());
    }
    hasher.update(b"ndagotech-agentic-usb-v1");
    format!("{:x}", hasher.finalize())[..16].to_string()
}

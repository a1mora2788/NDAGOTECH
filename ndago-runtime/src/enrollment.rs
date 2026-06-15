use chrono::Utc;
use uuid::Uuid;
use tracing::{info, warn};
use std::fs;

use crate::models::{AppState, EnrollmentInfo};
use crate::crypto;
use crate::error::AppError;

pub async fn run(state: &AppState) -> anyhow::Result<()> {
    info!("Starting AGENTIC USB auto-enrollment...");

    let key_path = &state.config.key_path;
    if !std::path::Path::new(key_path).exists() {
        info!("Generating new device key at {}", key_path);
        crypto::generate_and_save_key(key_path)
            .map_err(|e| anyhow::anyhow!("Key generation failed: {}", e))?;
    }

    let fingerprint = crypto::device_fingerprint();
    let device_id = format!("ndago-{}", fingerprint);
    info!("Device fingerprint: {}", device_id);

    let enrolled_at = Utc::now().to_rfc3339();
    let enrollment_record = serde_json::json!({
        "device_id": device_id,
        "enrolled_at": enrolled_at,
        "runtime_version": "1.0.1",
        "platform": std::env::consts::OS,
        "arch": std::env::consts::ARCH,
    });

    let enrollment_path = format!("{}/enrollment.json", state.config.memory_dir);
    fs::create_dir_all(&state.config.memory_dir)?;
    fs::write(&enrollment_path, serde_json::to_string_pretty(&enrollment_record)?)?;
    info!("Enrollment record saved to {}", enrollment_path);

    if let Some(ref platform_url) = state.config.platform_url {
        info!("Registering with platform at {}", platform_url);
        let client = reqwest::Client::builder()
            .timeout(std::time::Duration::from_secs(10))
            .build()?;
        match client.post(format!("{}/api/devices/enroll", platform_url))
            .json(&enrollment_record)
            .send()
            .await
        {
            Ok(resp) if resp.status().is_success() => {
                info!("Platform registration successful");
            }
            Ok(resp) => {
                warn!("Platform registration returned {}: continuing offline", resp.status());
            }
            Err(e) => {
                warn!("Platform unreachable ({}): continuing in fully offline mode", e);
            }
        }
    } else {
        info!("No platform URL configured — running in standalone offline mode");
    }

    *state.enrollment.write().await = Some(EnrollmentInfo {
        device_id,
        enrolled_at,
    });

    info!("Enrollment complete — runtime is ready");
    Ok(())
}

pub async fn load_existing(state: &AppState) -> bool {
    let enrollment_path = format!("{}/enrollment.json", state.config.memory_dir);
    if let Ok(data) = fs::read_to_string(&enrollment_path) {
        if let Ok(record) = serde_json::from_str::<serde_json::Value>(&data) {
            let device_id = record["device_id"].as_str().unwrap_or("").to_string();
            let enrolled_at = record["enrolled_at"].as_str().unwrap_or("").to_string();
            if !device_id.is_empty() {
                *state.enrollment.write().await = Some(EnrollmentInfo { device_id, enrolled_at });
                return true;
            }
        }
    }
    false
}

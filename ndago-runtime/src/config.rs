use serde::{Deserialize, Serialize};
use std::path::Path;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RuntimeConfig {
    pub device_name: String,
    pub models_dir: String,
    pub memory_dir: String,
    pub key_path: String,
    pub platform_url: Option<String>,
    pub inference_threads: usize,
    pub max_agents: usize,
    pub log_level: String,
}

impl Default for RuntimeConfig {
    fn default() -> Self {
        Self {
            device_name: hostname::get()
                .map(|h| h.to_string_lossy().to_string())
                .unwrap_or_else(|_| "ndago-device".to_string()),
            models_dir: "/opt/ndago/models".to_string(),
            memory_dir: "/opt/ndago/memory".to_string(),
            key_path: "/etc/ndago/device.key".to_string(),
            platform_url: None,
            inference_threads: num_cpus::get().min(4),
            max_agents: 8,
            log_level: "info".to_string(),
        }
    }
}

impl RuntimeConfig {
    pub fn load(path: &str) -> anyhow::Result<Self> {
        if !Path::new(path).exists() {
            tracing::warn!("Config not found at {}, using defaults", path);
            return Ok(Self::default());
        }
        let content = std::fs::read_to_string(path)?;
        let cfg: Self = toml::from_str(&content)?;
        Ok(cfg)
    }
}

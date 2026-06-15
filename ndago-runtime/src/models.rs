use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::Arc;
use tokio::sync::RwLock;
use chrono::Utc;
use once_cell::sync::OnceCell;

use crate::config::RuntimeConfig;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub enum AgentStatus {
    Running,
    Stopped,
    Error,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Agent {
    pub id: String,
    pub name: String,
    pub model: String,
    pub status: AgentStatus,
    pub system_prompt: String,
    pub temperature: f32,
    pub max_tokens: usize,
    pub inference_count: u64,
    pub created_at: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct InferRequest {
    pub prompt: String,
    pub temperature: Option<f32>,
    pub max_tokens: Option<usize>,
    pub system_prompt: Option<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct InferResponse {
    pub agent_id: String,
    pub prompt: String,
    pub response: String,
    pub model: String,
    pub timestamp: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct HealthResponse {
    pub status: String,
    pub version: String,
    pub enrolled: bool,
    pub uptime_secs: u64,
    pub agent_count: usize,
    pub timestamp: String,
}

#[derive(Clone, Debug)]
pub struct EnrollmentInfo {
    pub device_id: String,
    pub enrolled_at: String,
}

#[derive(Clone)]
pub struct AppState {
    pub agents: Arc<RwLock<HashMap<String, Agent>>>,
    pub config: Arc<RuntimeConfig>,
    pub enrollment: Arc<RwLock<Option<EnrollmentInfo>>>,
    pub start_time: std::time::Instant,
    pub memory_store: Arc<RwLock<Vec<MemoryEvent>>>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct MemoryEvent {
    pub id: String,
    pub agent_id: String,
    pub event_type: String,
    pub prompt: String,
    pub response: String,
    pub timestamp: String,
}

impl AppState {
    pub async fn init(cfg: RuntimeConfig) -> anyhow::Result<Self> {
        Ok(Self {
            agents: Arc::new(RwLock::new(HashMap::new())),
            config: Arc::new(cfg),
            enrollment: Arc::new(RwLock::new(None)),
            start_time: std::time::Instant::now(),
            memory_store: Arc::new(RwLock::new(Vec::new())),
        })
    }

    pub async fn is_enrolled(&self) -> bool {
        self.enrollment.read().await.is_some()
    }

    pub async fn uptime_secs(&self) -> u64 {
        self.start_time.elapsed().as_secs()
    }

    pub async fn agent_count(&self) -> usize {
        self.agents.read().await.len()
    }

    pub async fn device_id(&self) -> Option<String> {
        self.enrollment.read().await.as_ref().map(|e| e.device_id.clone())
    }

    pub async fn enrolled_at(&self) -> Option<String> {
        self.enrollment.read().await.as_ref().map(|e| e.enrolled_at.clone())
    }
}

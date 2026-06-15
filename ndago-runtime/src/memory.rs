use chrono::Utc;
use uuid::Uuid;
use crate::models::{AppState, MemoryEvent};

pub async fn record_inference(state: &AppState, agent_id: &str, prompt: &str, response: &str) {
    let event = MemoryEvent {
        id: Uuid::new_v4().to_string(),
        agent_id: agent_id.to_string(),
        event_type: "inference".to_string(),
        prompt: prompt.to_string(),
        response: response.to_string(),
        timestamp: Utc::now().to_rfc3339(),
    };
    let mut store = state.memory_store.write().await;
    store.push(event);
    if store.len() > 1000 {
        let excess = store.len() - 1000;
        store.drain(0..excess);
    }
}

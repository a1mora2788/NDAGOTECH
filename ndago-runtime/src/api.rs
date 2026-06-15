use axum::{
    Router,
    routing::{get, post, delete, put},
    extract::{State, Path, Json},
    response::Json as RespJson,
    http::StatusCode,
};
use serde::{Deserialize, Serialize};
use uuid::Uuid;
use chrono::Utc;

use crate::models::{AppState, Agent, AgentStatus, InferRequest, InferResponse, HealthResponse};
use crate::error::AppError;

pub fn router(state: AppState) -> Router {
    Router::new()
        .route("/health",           get(health))
        .route("/agents",           get(list_agents).post(load_agent))
        .route("/agents/:id",       get(get_agent).delete(unload_agent))
        .route("/agents/:id/infer", post(infer))
        .route("/agents/:id/start", post(start_agent))
        .route("/agents/:id/stop",  post(stop_agent))
        .route("/models",           get(list_models))
        .route("/telemetry",        get(get_telemetry))
        .route("/enrollment",       get(enrollment_status))
        .with_state(state)
}

async fn health(State(state): State<AppState>) -> RespJson<HealthResponse> {
    RespJson(HealthResponse {
        status: "ok".into(),
        version: "1.0.1".into(),
        enrolled: state.is_enrolled().await,
        uptime_secs: state.uptime_secs().await,
        agent_count: state.agent_count().await,
        timestamp: Utc::now().to_rfc3339(),
    })
}

async fn list_agents(State(state): State<AppState>) -> Result<RespJson<Vec<Agent>>, AppError> {
    let agents = state.agents.read().await;
    Ok(RespJson(agents.values().cloned().collect()))
}

#[derive(Deserialize)]
pub struct LoadAgentRequest {
    pub name: String,
    pub model: String,
    pub system_prompt: Option<String>,
    pub temperature: Option<f32>,
    pub max_tokens: Option<usize>,
}

async fn load_agent(
    State(state): State<AppState>,
    Json(req): Json<LoadAgentRequest>,
) -> Result<(StatusCode, RespJson<Agent>), AppError> {
    let agent = Agent {
        id: Uuid::new_v4().to_string(),
        name: req.name.clone(),
        model: req.model.clone(),
        status: AgentStatus::Running,
        system_prompt: req.system_prompt.unwrap_or_default(),
        temperature: req.temperature.unwrap_or(0.7),
        max_tokens: req.max_tokens.unwrap_or(512),
        inference_count: 0,
        created_at: Utc::now().to_rfc3339(),
    };

    crate::inference::verify_model(&agent.model, &state.config).await?;

    let id = agent.id.clone();
    state.agents.write().await.insert(id, agent.clone());
    tracing::info!("Agent '{}' loaded with model '{}'", req.name, req.model);
    Ok((StatusCode::CREATED, RespJson(agent)))
}

async fn get_agent(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<RespJson<Agent>, AppError> {
    let agents = state.agents.read().await;
    agents.get(&id)
        .cloned()
        .map(RespJson)
        .ok_or(AppError::NotFound(format!("Agent {} not found", id)))
}

async fn unload_agent(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<StatusCode, AppError> {
    state.agents.write().await.remove(&id)
        .ok_or(AppError::NotFound(format!("Agent {} not found", id)))?;
    Ok(StatusCode::NO_CONTENT)
}

async fn start_agent(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<RespJson<Agent>, AppError> {
    let mut agents = state.agents.write().await;
    let agent = agents.get_mut(&id)
        .ok_or(AppError::NotFound(format!("Agent {} not found", id)))?;
    agent.status = AgentStatus::Running;
    Ok(RespJson(agent.clone()))
}

async fn stop_agent(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<RespJson<Agent>, AppError> {
    let mut agents = state.agents.write().await;
    let agent = agents.get_mut(&id)
        .ok_or(AppError::NotFound(format!("Agent {} not found", id)))?;
    agent.status = AgentStatus::Stopped;
    Ok(RespJson(agent.clone()))
}

async fn infer(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(req): Json<InferRequest>,
) -> Result<RespJson<InferResponse>, AppError> {
    let agent = {
        let agents = state.agents.read().await;
        agents.get(&id).cloned()
            .ok_or(AppError::NotFound(format!("Agent {} not found", id)))?
    };

    if agent.status != AgentStatus::Running {
        return Err(AppError::BadRequest("Agent is not running".into()));
    }

    let response = crate::inference::run(
        &agent,
        &req.prompt,
        &state.config,
    ).await?;

    if let Some(a) = state.agents.write().await.get_mut(&id) {
        a.inference_count += 1;
    }

    crate::memory::record_inference(&state, &id, &req.prompt, &response).await;

    Ok(RespJson(InferResponse {
        agent_id: id,
        prompt: req.prompt,
        response,
        model: agent.model,
        timestamp: Utc::now().to_rfc3339(),
    }))
}

async fn list_models(State(state): State<AppState>) -> RespJson<Vec<serde_json::Value>> {
    let models = crate::inference::scan_models(&state.config).await;
    RespJson(models)
}

async fn get_telemetry(State(state): State<AppState>) -> RespJson<serde_json::Value> {
    let telem = crate::telemetry::collect().await;
    RespJson(telem)
}

async fn enrollment_status(State(state): State<AppState>) -> RespJson<serde_json::Value> {
    axum::Json(serde_json::json!({
        "enrolled": state.is_enrolled().await,
        "device_id": state.device_id().await,
        "enrolled_at": state.enrolled_at().await,
    }))
}

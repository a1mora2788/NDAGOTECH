use axum::{response::{IntoResponse, Response}, http::StatusCode, Json};
use serde_json::json;
use thiserror::Error;

#[derive(Error, Debug)]
pub enum AppError {
    #[error("Not found: {0}")]
    NotFound(String),
    #[error("Bad request: {0}")]
    BadRequest(String),
    #[error("Inference error: {0}")]
    InferenceError(String),
    #[error("Crypto error: {0}")]
    CryptoError(String),
    #[error("Enrollment error: {0}")]
    EnrollmentError(String),
    #[error("Internal error: {0}")]
    Internal(#[from] anyhow::Error),
}

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        let (status, message) = match &self {
            AppError::NotFound(msg)        => (StatusCode::NOT_FOUND, msg.clone()),
            AppError::BadRequest(msg)      => (StatusCode::BAD_REQUEST, msg.clone()),
            AppError::InferenceError(msg)  => (StatusCode::INTERNAL_SERVER_ERROR, msg.clone()),
            AppError::CryptoError(msg)     => (StatusCode::INTERNAL_SERVER_ERROR, msg.clone()),
            AppError::EnrollmentError(msg) => (StatusCode::SERVICE_UNAVAILABLE, msg.clone()),
            AppError::Internal(e)          => (StatusCode::INTERNAL_SERVER_ERROR, e.to_string()),
        };
        (status, Json(json!({"error": message}))).into_response()
    }
}

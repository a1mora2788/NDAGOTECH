use anyhow::Result;
use std::path::Path;
use serde_json::json;

use crate::models::Agent;
use crate::config::RuntimeConfig;
use crate::error::AppError;

pub async fn verify_model(model_name: &str, config: &RuntimeConfig) -> Result<(), AppError> {
    let model_path = format!("{}/{}.gguf", config.models_dir, model_name);
    if !Path::new(&model_path).exists() {
        let onnx_path = format!("{}/{}.onnx", config.models_dir, model_name);
        if !Path::new(&onnx_path).exists() {
            return Err(AppError::NotFound(format!(
                "Model '{}' not found in {}. Download it with: bash /usr/local/bin/download-model.sh {}",
                model_name, config.models_dir, model_name
            )));
        }
    }
    Ok(())
}

pub async fn run(
    agent: &Agent,
    prompt: &str,
    config: &RuntimeConfig,
) -> Result<String, AppError> {
    let model_path = format!("{}/{}.gguf", config.models_dir, agent.model);

    let full_prompt = if agent.system_prompt.is_empty() {
        format!("User: {}\nAssistant:", prompt)
    } else {
        format!("System: {}\n\nUser: {}\nAssistant:", agent.system_prompt, prompt)
    };

    let output = tokio::process::Command::new("/usr/local/bin/llama-cli")
        .args([
            "-m", &model_path,
            "-p", &full_prompt,
            "-n", &agent.max_tokens.to_string(),
            "--temp", &agent.temperature.to_string(),
            "--top-p", "0.9",
            "--repeat-penalty", "1.1",
            "-t", &config.inference_threads.to_string(),
            "--no-display-prompt",
            "-s", "0",
        ])
        .output()
        .await
        .map_err(|e| AppError::InferenceError(format!("Failed to run llama-cli: {}", e)))?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(AppError::InferenceError(format!("Inference failed: {}", stderr)));
    }

    let response = String::from_utf8_lossy(&output.stdout)
        .trim()
        .to_string();

    if response.is_empty() {
        return Err(AppError::InferenceError("Model returned empty response".into()));
    }

    Ok(response)
}

pub async fn scan_models(config: &RuntimeConfig) -> Vec<serde_json::Value> {
    let mut models = Vec::new();
    let models_dir = Path::new(&config.models_dir);

    if let Ok(entries) = std::fs::read_dir(models_dir) {
        for entry in entries.flatten() {
            let path = entry.path();
            let ext = path.extension().and_then(|e| e.to_str()).unwrap_or("");
            if ext == "gguf" || ext == "onnx" {
                let name = path.file_stem()
                    .and_then(|s| s.to_str())
                    .unwrap_or("unknown")
                    .to_string();
                let size_mb = std::fs::metadata(&path)
                    .map(|m| m.len() / 1_048_576)
                    .unwrap_or(0);
                models.push(json!({
                    "name": name,
                    "format": ext,
                    "size_mb": size_mb,
                    "path": path.to_str().unwrap_or(""),
                    "ready": true,
                }));
            }
        }
    }

    models
}

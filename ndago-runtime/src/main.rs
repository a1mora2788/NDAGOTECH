mod api;
mod auth;
mod crypto;
mod enrollment;
mod inference;
mod memory;
mod models;
mod telemetry;
mod config;
mod error;

use axum::Router;
use std::net::SocketAddr;
use tokio::signal;
use tower_http::cors::{CorsLayer, Any};
use tower_http::trace::TraceLayer;
use tracing::{info, warn};
use tracing_subscriber::{layer::SubscriberExt, util::SubscriberInitExt};
use clap::Parser;

use crate::config::RuntimeConfig;
use crate::models::AppState;

#[derive(Parser, Debug)]
#[command(name = "ndago-runtime", about = "NDAGOTECH Edge AI Runtime v1.0.1")]
struct Args {
    #[arg(long, default_value = "0.0.0.0:8420")]
    bind: String,
    #[arg(long, default_value = "/etc/ndago/config.toml")]
    config: String,
    #[arg(long)]
    generate_key: bool,
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::registry()
        .with(tracing_subscriber::EnvFilter::new(
            std::env::var("RUST_LOG").unwrap_or_else(|_| "ndago_runtime=info,tower_http=debug".into()),
        ))
        .with(tracing_subscriber::fmt::layer().with_target(false))
        .init();

    let args = Args::parse();

    if args.generate_key {
        crypto::generate_and_save_key("/etc/ndago/device.key")?;
        info!("Device key generated at /etc/ndago/device.key");
        return Ok(());
    }

    info!("⚡ NDAGOTECH Edge AI Runtime v1.0.1 starting...");
    info!("   Binding to: {}", args.bind);

    let cfg = RuntimeConfig::load(&args.config)?;
    let state = AppState::init(cfg).await?;

    if !state.is_enrolled().await {
        warn!("Device not enrolled — running auto-enrollment...");
        enrollment::run(&state).await?;
    }

    let cors = CorsLayer::new()
        .allow_origin(Any)
        .allow_methods(Any)
        .allow_headers(Any);

    let app = Router::new()
        .nest("/api", api::router(state.clone()))
        .layer(cors)
        .layer(TraceLayer::new_for_http());

    let listener = tokio::net::TcpListener::bind(&args.bind).await?;
    info!("✅ Runtime ready — listening on http://{}", args.bind);
    info!("   Health: http://{}/api/health", args.bind);

    axum::serve(listener, app)
        .with_graceful_shutdown(shutdown_signal())
        .await?;

    info!("Runtime shut down gracefully.");
    Ok(())
}

async fn shutdown_signal() {
    let ctrl_c = async {
        signal::ctrl_c().await.expect("failed to install Ctrl+C handler");
    };
    #[cfg(unix)]
    let terminate = async {
        signal::unix::signal(signal::unix::SignalKind::terminate())
            .expect("failed to install signal handler")
            .recv()
            .await;
    };
    #[cfg(not(unix))]
    let terminate = std::future::pending::<()>();
    tokio::select! {
        _ = ctrl_c => {},
        _ = terminate => {},
    }
    info!("Shutdown signal received.");
}

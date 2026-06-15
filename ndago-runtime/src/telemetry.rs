use serde_json::{json, Value};
use std::fs;

pub async fn collect() -> Value {
    let cpu_usage = read_cpu_usage().await;
    let mem = read_memory();
    let disk = read_disk();
    let uptime = read_uptime();

    json!({
        "cpu": {
            "usage_percent": cpu_usage,
            "cores": num_cpus::get(),
        },
        "memory": mem,
        "disk": disk,
        "uptime_secs": uptime,
        "timestamp": chrono::Utc::now().to_rfc3339(),
    })
}

async fn read_cpu_usage() -> f64 {
    let s1 = read_proc_stat();
    tokio::time::sleep(std::time::Duration::from_millis(500)).await;
    let s2 = read_proc_stat();

    if let (Some((idle1, total1)), Some((idle2, total2))) = (s1, s2) {
        let idle_diff = idle2 as f64 - idle1 as f64;
        let total_diff = total2 as f64 - total1 as f64;
        if total_diff > 0.0 {
            return ((1.0 - idle_diff / total_diff) * 100.0 * 10.0).round() / 10.0;
        }
    }
    0.0
}

fn read_proc_stat() -> Option<(u64, u64)> {
    let content = fs::read_to_string("/proc/stat").ok()?;
    let line = content.lines().next()?;
    let parts: Vec<u64> = line.split_whitespace()
        .skip(1)
        .filter_map(|s| s.parse().ok())
        .collect();
    if parts.len() >= 4 {
        let idle = parts[3];
        let total: u64 = parts.iter().sum();
        Some((idle, total))
    } else {
        None
    }
}

fn read_memory() -> Value {
    if let Ok(content) = fs::read_to_string("/proc/meminfo") {
        let mut total = 0u64;
        let mut available = 0u64;
        for line in content.lines() {
            if line.starts_with("MemTotal:") {
                total = parse_meminfo_kb(line);
            } else if line.starts_with("MemAvailable:") {
                available = parse_meminfo_kb(line);
            }
        }
        let used = total.saturating_sub(available);
        return json!({
            "total_mb": total / 1024,
            "used_mb": used / 1024,
            "available_mb": available / 1024,
            "usage_percent": if total > 0 { (used * 100 / total) } else { 0 },
        });
    }
    json!({ "error": "unavailable" })
}

fn parse_meminfo_kb(line: &str) -> u64 {
    line.split_whitespace()
        .nth(1)
        .and_then(|s| s.parse().ok())
        .unwrap_or(0)
}

fn read_disk() -> Value {
    json!({ "note": "Use df -h /opt/ndago for disk stats" })
}

fn read_uptime() -> u64 {
    fs::read_to_string("/proc/uptime")
        .ok()
        .and_then(|s| s.split_whitespace().next()
            .and_then(|s| s.parse::<f64>().ok()))
        .map(|f| f as u64)
        .unwrap_or(0)
}

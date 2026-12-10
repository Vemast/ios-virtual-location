use std::collections::VecDeque;
use std::sync::{Mutex, OnceLock};
use std::time::{SystemTime, UNIX_EPOCH};

const MAX_LOG_LINES: usize = 200;

static LOG_BUFFER: OnceLock<Mutex<VecDeque<String>>> = OnceLock::new();

fn buffer() -> &'static Mutex<VecDeque<String>> {
    LOG_BUFFER.get_or_init(|| Mutex::new(VecDeque::with_capacity(MAX_LOG_LINES)))
}

fn utc_hms() -> String {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
        % 86_400;
    let h = secs / 3_600;
    let m = (secs % 3_600) / 60;
    let s = secs % 60;
    format!("{h:02}:{m:02}:{s:02}")
}

pub fn log_info(msg: impl AsRef<str>) {
    let line = format!("[{}] {}", utc_hms(), msg.as_ref());
    if let Ok(mut guard) = buffer().lock() {
        if guard.len() >= MAX_LOG_LINES {
            guard.pop_front();
        }
        guard.push_back(line);
    }
}

pub fn get_logs_json() -> String {
    let lines: Vec<String> = buffer()
        .lock()
        .map(|g| g.iter().cloned().collect())
        .unwrap_or_default();
    serde_json::to_string(&lines).unwrap_or_else(|_| "[]".to_string())
}

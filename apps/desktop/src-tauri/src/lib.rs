//! Tauri shell — dev: `uv run uvicorn`; release: PyInstaller sidecar (M0-05 / M4-06).

use std::net::TcpStream;
use std::sync::Mutex;
use std::thread;
use std::time::{Duration, Instant};

use tauri::Manager;
#[cfg(not(debug_assertions))]
use tauri_plugin_shell::ShellExt;

#[cfg(debug_assertions)]
use std::path::PathBuf;
#[cfg(debug_assertions)]
use std::process::{Command, Stdio};
#[cfg(not(debug_assertions))]
use tauri_plugin_shell::process::CommandChild;

#[cfg(debug_assertions)]
enum SidecarChild {
    Dev(std::process::Child),
}

#[cfg(not(debug_assertions))]
enum SidecarChild {
    Release(CommandChild),
}

struct SidecarState(Mutex<Option<SidecarChild>>);

struct SidecarAuthState {
    token: String,
}

#[tauri::command]
fn dora_e2e_sandbox() -> Option<String> {
    std::env::var("DORA_E2E_SANDBOX")
        .ok()
        .or_else(|| std::env::var("CLUTCH_E2E_SANDBOX").ok())
}

#[tauri::command]
fn clutch_e2e_sandbox() -> Option<String> {
    dora_e2e_sandbox()
}

#[tauri::command]
fn dora_sidecar_token(state: tauri::State<SidecarAuthState>) -> String {
    state.token.clone()
}

#[tauri::command]
fn clutch_sidecar_token(state: tauri::State<SidecarAuthState>) -> String {
    state.token.clone()
}

#[tauri::command]
fn dora_cpu_arch() -> String {
    std::env::consts::ARCH.to_string()
}

#[tauri::command]
fn clutch_cpu_arch() -> String {
    std::env::consts::ARCH.to_string()
}

#[cfg(debug_assertions)]
const SIDECAR_PORT: u16 = 8124;
#[cfg(not(debug_assertions))]
const SIDECAR_PORT: u16 = 8123;

fn ensure_sidecar_port_free(port: u16) -> Result<(), String> {
    let addr = format!("127.0.0.1:{port}");
    if TcpStream::connect(&addr).is_ok() {
        return Err(format!(
            "Sidecar 端口 {port} 已被占用。请先完全退出已有 DORA/Sidecar 实例，或释放该端口后重试。"
        ));
    }
    Ok(())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let mut builder = tauri::Builder::default()
        .plugin(tauri_plugin_shell::init())
        .plugin(tauri_plugin_dialog::init())
        .invoke_handler(tauri::generate_handler![
            dora_e2e_sandbox,
            dora_sidecar_token,
            dora_cpu_arch,
            clutch_e2e_sandbox,
            clutch_sidecar_token,
            clutch_cpu_arch
        ])
        .manage(SidecarState(Mutex::new(None)));

    #[cfg(feature = "e2e-testing")]
    {
        builder = builder.plugin(tauri_plugin_playwright::init_with_config(
            tauri_plugin_playwright::PluginConfig::new()
                .socket_path("/tmp/dora-tauri-playwright.sock"),
        ));
    }

    builder
        .setup(|app| {
            ensure_sidecar_port_free(SIDECAR_PORT)?;
            let token = uuid::Uuid::new_v4().to_string();
            app.manage(SidecarAuthState {
                token: token.clone(),
            });
            let child = spawn_sidecar(app.handle(), &token)?;
            *app.state::<SidecarState>().0.lock().unwrap() = Some(child);
            wait_for_sidecar_port(SIDECAR_PORT, Duration::from_secs(60))?;
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("error while running tauri application");
}

fn spawn_sidecar(app: &tauri::AppHandle, token: &str) -> Result<SidecarChild, String> {
    #[cfg(debug_assertions)]
    {
        return spawn_dev_sidecar(token).map(SidecarChild::Dev);
    }

    #[cfg(not(debug_assertions))]
    {
        let (_rx, child) = app
            .shell()
            .sidecar("orchestrator")
            .map_err(|e| format!("无法加载 Sidecar 二进制：{e}"))?
            .env("DORA_SIDECAR_TOKEN", token)
            .env("CLUTCH_SIDECAR_TOKEN", token)
            .spawn()
            .map_err(|e| format!("无法启动 Sidecar：{e}"))?;
        return Ok(SidecarChild::Release(child));
    }
}

#[cfg(debug_assertions)]
fn orchestrator_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../services/orchestrator")
}

#[cfg(debug_assertions)]
fn spawn_dev_sidecar(token: &str) -> Result<std::process::Child, String> {
    let dir = orchestrator_dir();
    if !dir.join("src/main.py").is_file() {
        return Err(format!(
            "未找到 Sidecar 目录：{}。请从仓库根目录运行 pnpm tauri dev",
            dir.display()
        ));
    }

    let mut cmd = dev_sidecar_command(&dir);
    cmd.args([
        "src.main:app",
        "--host",
        "127.0.0.1",
        "--port",
        "8124",
    ])
    .current_dir(&dir)
    .env("DORA_SIDECAR_TOKEN", token)
    .env("CLUTCH_SIDECAR_TOKEN", token)
    .stdout(Stdio::null())
    .stderr(Stdio::null());

    for (key, value) in std::env::vars()
        .filter(|(k, _)| k.starts_with("DORA_") || k.starts_with("CLUTCH_"))
    {
        if key == "DORA_SIDECAR_TOKEN" || key == "CLUTCH_SIDECAR_TOKEN" {
            continue;
        }
        cmd.env(key, value);
    }

    cmd.spawn()
        .map_err(|e| format!("无法启动 Sidecar（请确认已安装 uv）：{e}"))
}

#[cfg(debug_assertions)]
fn dev_sidecar_command(dir: &PathBuf) -> Command {
    let python = if cfg!(windows) {
        dir.join(".venv").join("Scripts").join("python.exe")
    } else {
        dir.join(".venv").join("bin").join("python")
    };
    if python.is_file() {
        let mut cmd = Command::new(python);
        cmd.args(["-m", "uvicorn"]);
        return cmd;
    }

    let mut cmd = Command::new("uv");
    cmd.args(["run", "uvicorn"]);
    cmd
}

fn wait_for_sidecar_port(port: u16, timeout: Duration) -> Result<(), String> {
    let addr = format!("127.0.0.1:{port}");
    let start = Instant::now();
    while start.elapsed() < timeout {
        if TcpStream::connect(&addr).is_ok() {
            return Ok(());
        }
        thread::sleep(Duration::from_millis(400));
    }
    Err(format!(
        "Sidecar 启动超时：{port} 端口不可达。请检查编排服务是否已内嵌或本机 uv 环境"
    ))
}

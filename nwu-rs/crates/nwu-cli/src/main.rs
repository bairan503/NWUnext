//! `nwu-cli` — newline-delimited JSON bridge over stdin/stdout.
//! Used for smoke tests and usable as a sidecar; the desktop app links
//! `nwu-core` directly inside `nwu-host`.

use nwu_core::bridge::{dispatch_json, new_shared};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};

#[tokio::main(flavor = "current_thread")]
async fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.get(1).map(|s| s.as_str()) == Some("version") {
        println!("nwu-cli {}", env!("CARGO_PKG_VERSION"));
        return;
    }
    let shared = new_shared();
    let stdin = tokio::io::stdin();
    let mut lines = BufReader::new(stdin).lines();
    let mut stdout = tokio::io::stdout();
    let ready = format!(
        "{}\n",
        serde_json::json!({"ready": true, "version": env!("CARGO_PKG_VERSION")})
    );
    let _ = stdout.write_all(ready.as_bytes()).await;
    let _ = stdout.flush().await;

    while let Ok(Some(line)) = lines.next_line().await {
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        let text = dispatch_json(&shared, line).await;
        if stdout
            .write_all(format!("{text}\n").as_bytes())
            .await
            .is_err()
        {
            break;
        }
        let _ = stdout.flush().await;
    }
}

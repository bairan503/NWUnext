#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
//! Native desktop host for 智慧西法大.
//!
//! * Serves the Flutter/prism_ui web bundle from a loopback-only HTTP server.
//! * Exposes the Rust core through same-origin `POST /api/invoke`.
//! * Opens a native Windows WebView2 window (no Electron / Node runtime).
//!
//! Usage:
//!   nwu-host --web-root F:\...\nwu-flutter\build\web
//!   nwu-host --headless --web-root ... --port 18080   (for browser preview / tests)

use nwu_core::bridge::{dispatch_json, new_shared};
use std::fs::File;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;
use tiny_http::{Header, Method, Response, Server, StatusCode};

type Cookies = Vec<(String, String, String)>;
enum Command {
    Window(String),
    CloseForm,
    Form(&'static str, Cookies, tokio::sync::oneshot::Sender<bool>),
}
fn open_form(
    target: &tao::event_loop::EventLoopWindowTarget<Command>,
    route: &str,
    cookies: Cookies,
) -> Option<(wry::WebView, tao::window::Window)> {
    let window = tao::window::WindowBuilder::new()
        .with_title("西北政法大学 · 教务系统办理")
        .with_inner_size(tao::dpi::LogicalSize::new(1160., 800.))
        .build(target)
        .ok()?;
    let view = wry::WebViewBuilder::new()
        .with_incognito(true)
        .with_navigation_handler(|url| {
            url == "about:blank"
                || url.starts_with("https://tam.nwupl.edu.cn/")
                || url.starts_with("https://authserver.nwupl.edu.cn/")
        })
        .build(&window)
        .ok()?;
    for (name, value, path) in cookies {
        let c = wry::cookie::Cookie::build((name, value))
            .domain("tam.nwupl.edu.cn")
            .path(path)
            .secure(true)
            .http_only(true)
            .build();
        view.set_cookie(&c).ok()?;
    }
    view.load_url(&format!("https://tam.nwupl.edu.cn/eams/{route}.action"))
        .ok()?;
    Some((view, window))
}

fn mime_for(path: &Path) -> &'static str {
    match path
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_ascii_lowercase()
        .as_str()
    {
        "html" | "htm" => "text/html; charset=utf-8",
        "js" | "mjs" => "application/javascript; charset=utf-8",
        "json" => "application/json; charset=utf-8",
        "css" => "text/css; charset=utf-8",
        "wasm" => "application/wasm",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "svg" => "image/svg+xml",
        "ico" => "image/x-icon",
        "ttf" => "font/ttf",
        "otf" => "font/otf",
        "woff" | "woff2" => "font/woff2",
        "bin" => "application/octet-stream",
        "frag" => "application/octet-stream",
        _ => "application/octet-stream",
    }
}

fn safe_join(root: &Path, url_path: &str) -> Option<PathBuf> {
    let raw = url_path.split('?').next().unwrap_or("/");
    let raw = raw.trim_start_matches('/');
    let decoded = urlencoding::decode(raw)
        .map(|s| s.into_owned())
        .unwrap_or_else(|_| raw.to_string());
    let rel = if decoded.is_empty() {
        "index.html".to_string()
    } else {
        decoded
    };
    let mut out = root.to_path_buf();
    for seg in rel.split('/') {
        if seg.is_empty() || seg == "." {
            continue;
        }
        if seg == ".." || seg.contains('\\') || seg.contains(':') {
            return None;
        }
        out.push(seg);
    }
    Some(out)
}

fn header(name: &str, value: &str) -> Header {
    Header::from_bytes(name.as_bytes(), value.as_bytes()).expect("valid header")
}

fn serve_static(request: tiny_http::Request, root: &Path) {
    let url = request.url().to_string();
    let Some(path) = safe_join(root, &url) else {
        let _ =
            request.respond(Response::from_string("bad path").with_status_code(StatusCode(400)));
        return;
    };
    match File::open(&path) {
        Ok(file) if path.is_file() => {
            let mut resp = Response::from_file(file);
            let mime = mime_for(&path);
            resp = resp.with_header(header("Content-Type", mime));
            if mime.starts_with("text/html")
                || path.extension().and_then(|e| e.to_str()) == Some("json")
                || path
                    .file_name()
                    .is_some_and(|name| name == "flutter_bootstrap.js")
            {
                resp = resp.with_header(header("Cache-Control", "no-cache"));
            }
            if path.file_name().and_then(|v|v.to_str()).is_some_and(|name| name.split('.').any(|part|part.len()==8 && part.bytes().all(|b|b.is_ascii_hexdigit()))) { resp = resp.with_header(header("Cache-Control","public, max-age=31536000, immutable")); }
            let _ = request.respond(resp);
        }
        _ => {
            let _ = request
                .respond(Response::from_string("404 Not Found").with_status_code(StatusCode(404)));
        }
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let mut web_root: Option<PathBuf> = None;
    let mut headless = false;
    let mut port: Option<u16> = None;
    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--web-root" => {
                i += 1;
                if i < args.len() {
                    web_root = Some(PathBuf::from(&args[i]));
                }
            }
            "--port" => {
                i += 1;
                if i < args.len() {
                    port = args[i].parse::<u16>().ok();
                }
            }
            "--headless" => headless = true,
            "--help" | "-h" => {
                println!("nwu-host [--web-root DIR] [--port PORT] [--headless]");
                return;
            }
            other => {
                eprintln!("unknown argument: {other}");
                std::process::exit(2);
            }
        }
        i += 1;
    }

    let exe_dir = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|p| p.to_path_buf()))
        .unwrap_or_else(|| PathBuf::from("."));
    let web_root = web_root.unwrap_or_else(|| {
        let beside = exe_dir.join("web");
        if beside.is_dir() {
            beside
        } else {
            PathBuf::from("nwu-flutter/build/web")
        }
    });
    let web_root = web_root.canonicalize().unwrap_or(web_root);
    if !web_root.join("index.html").is_file() {
        eprintln!(
            "web root does not contain index.html: {}",
            web_root.display()
        );
        std::process::exit(1);
    }

    let listen = format!("127.0.0.1:{}", port.unwrap_or(0));
    let server = Server::http(&listen).expect("cannot bind loopback server");
    let bound_port = server.server_addr().to_ip().map(|a| a.port()).unwrap_or(0);
    let url = format!("http://127.0.0.1:{bound_port}/");

    let rt = Arc::new(
        tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .build()
            .expect("tokio runtime"),
    );
    let shared = new_shared();
    let rt_server = Arc::clone(&rt);
    let root_server = web_root.clone();
    let events = (!headless)
        .then(|| tao::event_loop::EventLoopBuilder::<Command>::with_user_event().build());
    let proxy = events.as_ref().map(|e| e.create_proxy());
    let origin = format!("http://127.0.0.1:{bound_port}");
    std::thread::spawn(move || {
        for mut request in server.incoming_requests() {
            let path = request.url().split('?').next().unwrap_or("/").to_string();
            if request.method() == &Method::Post && path == "/api/invoke" {
                if request
                    .headers()
                    .iter()
                    .any(|h| h.field.equiv("Origin") && h.value.as_str() != origin)
                    || !request.headers().iter().any(|h| {
                        h.field.equiv("Content-Type")
                            && h.value.as_str().starts_with("application/json")
                    })
                    || request
                        .headers()
                        .iter()
                        .any(|h| h.field.equiv("Host") && h.value.as_str() != &origin[7..])
                {
                    let _ = request.respond(Response::empty(403));
                    continue;
                }
                let mut body = String::new();
                let _ = request.as_reader().read_to_string(&mut body);
                let shared = Arc::clone(&shared);
                let proxy = proxy.clone();
                rt_server.spawn(async move {
                    let message=serde_json::from_str::<serde_json::Value>(&body).unwrap_or_default();
                    let method=message["method"].as_str().unwrap_or("");
                    let reply=if method=="openForm" || method=="openRelease" {
                        let ok=if method=="openRelease" {
                            std::process::Command::new("explorer.exe").arg(format!("https://github.com/{}/releases/latest",nwu_core::campus::REPO)).spawn().is_ok()
                        }else if let (Some(proxy),Some(route))=(proxy,nwu_core::campus::route(message["params"]["key"].as_str().unwrap_or(""))){
                            let guard=shared.lock().await;
                            if let Some(client)=guard.as_ref(){
                                let (tx,rx)=tokio::sync::oneshot::channel();
                                proxy.send_event(Command::Form(route,client.form_session(),tx)).is_ok() && rx.await.unwrap_or(false)
                            }else{false}
                        }else{false};
                        serde_json::json!({"id":message["id"],"ok":ok,"data":ok,"error":"无法打开窗口，请使用桌面版并确认登录状态"}).to_string()
                    }else{
                        if method=="logout"||method=="login"||method=="autoLogin"{
                            if let Some(p)=proxy {let _=p.send_event(Command::CloseForm);}
                        }
                        dispatch_json(&shared,&body).await
                    };
                    let resp = Response::from_string(reply)
                        .with_status_code(StatusCode(200))
                        .with_header(header("Content-Type", "application/json; charset=utf-8"))
                        .with_header(header("Cache-Control", "no-store"));
                    let _ = request.respond(resp);
                });
            } else if request.method() == &Method::Get || request.method() == &Method::Head {
                serve_static(request, &root_server);
            } else {
                let _ = request.respond(
                    Response::from_string("method not allowed").with_status_code(StatusCode(405)),
                );
            }
        }
    });

    println!("NWU_HOST_READY {url}");
    // Make sure the line reaches a parent process reading stdout.
    use std::io::Write;
    let _ = std::io::stdout().flush();

    if headless {
        loop {
            std::thread::sleep(Duration::from_secs(3600));
        }
    }

    // Native WebView2 window. The Flutter/prism_ui UI talks only to the
    // loopback server above; all network/auth logic runs in Rust.
    use tao::dpi::LogicalSize;
    use tao::event::{Event, WindowEvent};
    use tao::event_loop::ControlFlow;
    use tao::window::WindowBuilder;
    let event_loop = events.unwrap();
    let mut form = None;
    let window = WindowBuilder::new()
        .with_title("智慧西法大")
        .with_decorations(false)
        .with_window_icon(tao::window::Icon::from_rgba(include_bytes!("crest.rgba").to_vec(),48,48).ok())
        .with_inner_size(LogicalSize::new(1320.0, 860.0))
        .with_min_inner_size(LogicalSize::new(900.0, 620.0))
        .build(&event_loop)
        .expect("create native window");
    let controls=event_loop.create_proxy();
    let allowed=url.clone();
    let webview = wry::WebViewBuilder::new()
        .with_url(&url)
        .with_navigation_handler(move |target|target.starts_with(&allowed))
        .with_ipc_handler(move |request|{
            if request.uri().authority().map(|a|a.as_str())==Some(&url[7..url.len()-1]) && request.body().len()<=8 {
                let _=controls.send_event(Command::Window(request.into_body()));
            }
        })
        .with_devtools(cfg!(debug_assertions))
        .build(&window);
    if let Err(err) = webview {
        eprintln!("failed to create WebView2 window: {err}");
        std::process::exit(1);
    }
    let _webview = webview.unwrap();

    event_loop.run(move |event, target, control_flow| {
        *control_flow = ControlFlow::Wait;
        match event {
            Event::UserEvent(Command::Window(action)) => {
                use tao::window::ResizeDirection::*;
                match action.as_str(){
                    "minimize"=>window.set_minimized(true),
                    "maximize"=>window.set_maximized(!window.is_maximized()),
                    "close"=>*control_flow=ControlFlow::Exit,
                    "drag"=>{let _=window.drag_window();},
                    edge if !window.is_maximized()=>{
                        let direction = match edge {
                            "n"=>North,"ne"=>NorthEast,"e"=>East,"se"=>SouthEast,
                            "s"=>South,"sw"=>SouthWest,"w"=>West,"nw"=>NorthWest,
                            _=>return
                        };
                        let _=window.drag_resize_window(direction);
                    }
                    _=>{}
                }
            }
            Event::WindowEvent { window_id,event:WindowEvent::Resized(_),.. } if window_id==window.id()=>{
                let _=_webview.evaluate_script(&format!("window.nwuMaxChanged?.({})",window.is_maximized()));
            }
            Event::UserEvent(Command::CloseForm) => form = None,
            Event::UserEvent(Command::Form(route, cookies, tx)) => {
                drop(form.take());
                form = open_form(target, route, cookies);
                let _ = tx.send(form.is_some());
            }
            Event::WindowEvent {
                event: WindowEvent::CloseRequested,
                window_id,
                ..
            } if window_id != window.id() => {
                form = None;
            }
            Event::WindowEvent {
                event: WindowEvent::CloseRequested,
                ..
            } => {
                *control_flow = ControlFlow::Exit;
            }
            _ => {}
        }
    });
}

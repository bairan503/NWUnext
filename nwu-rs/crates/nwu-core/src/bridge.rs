//! JSON bridge shared by the CLI sidecar and the desktop host.
//! Request: `{"id":1,"method":"login","params":{...}}`
//! Response: `{"id":1,"ok":true,"data":...}` or `{"id":1,"ok":false,"error":"..."}`.

use crate::client::NwuClient;
use crate::credentials::{load_vault, save_vault};
use crate::error::{CoreError, Result};
use crate::models::*;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::sync::Arc;
use tokio::sync::Mutex;

pub type SharedClient = Arc<Mutex<Option<NwuClient>>>;

pub fn new_shared() -> SharedClient {
    Arc::new(Mutex::new(None))
}

#[derive(Debug, Deserialize)]
pub struct BridgeRequest {
    #[serde(default)]
    pub id: Value,
    pub method: String,
    #[serde(default)]
    pub params: Value,
}

#[derive(Debug, Serialize)]
pub struct BridgeResponse {
    pub id: Value,
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub data: Option<Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

fn param_str(params: &Value, key: &str) -> Result<String> {
    params
        .get(key)
        .and_then(|v| v.as_str())
        .map(|s| s.to_string())
        .ok_or_else(|| CoreError::Other(format!("缺少参数 {key}")))
}

fn param_opt_i64(params: &Value, key: &str) -> Option<i64> {
    params.get(key).and_then(|v| {
        v.as_i64()
            .or_else(|| v.as_str().and_then(|s| s.parse::<i64>().ok()))
    })
}

fn to_value<T: Serialize>(value: T) -> Result<Value> {
    serde_json::to_value(value).map_err(|e| CoreError::Other(format!("序列化失败: {e}")))
}

pub fn friendly_error(e: &CoreError) -> String {
    e.to_string()
}

pub async fn dispatch(shared: &SharedClient, method: &str, params: &Value) -> Result<Value> {
    match method {
        "appearance" => crate::campus::preferences(None),
        "setAppearance" => crate::campus::preferences(Some(params)),
        "checkUpdate" => crate::campus::update().await,
        "ping" => Ok(json!({ "pong": true, "version": env!("CARGO_PKG_VERSION") })),
        "getSavedAccounts" => {
            let vault = load_vault();
            Ok(json!({
                "accounts": vault.infos(),
                "activeUsername": vault.active,
                "autoLogin": vault.auto_login
            }))
        }
        "autoLogin" => {
            let mut guard = shared.lock().await;
            let mut vault = load_vault();
            let requested = params
                .get("username")
                .and_then(|v| v.as_str())
                .map(|s| s.to_string());
            let username = requested.or_else(|| {
                if vault.auto_login {
                    vault.active.clone()
                } else {
                    None
                }
            });
            let Some(username) = username else {
                return Ok(json!({ "loggedIn": false, "message": "没有已保存的自动登录账号" }));
            };
            let Some(account) = vault.account(&username).cloned() else {
                return Ok(json!({ "loggedIn": false, "message": "已保存的账号不存在" }));
            };
            if guard.as_ref().and_then(NwuClient::username) == Some(username.as_str()) {
                return Ok(json!({ "loggedIn": true, "username": username }));
            }
            let mut client = NwuClient::new()?;
            if !client.restore_session(&username, &account.session).await? {
                if !account.session.is_empty() {
                    if let Some(saved) = vault.accounts.iter_mut().find(|a| a.username == username) {
                        saved.session.clear();
                        let _ = save_vault(&vault);
                    }
                }
                client.login(&username, &account.password).await?;
            }
            if let Some(saved) = vault.accounts.iter_mut().find(|a| a.username == username) {
                saved.session = client.saved_session();
                vault.active = Some(username.clone());
                vault.auto_login = true;
                let _ = save_vault(&vault);
            }
            *guard = Some(client);
            Ok(json!({ "loggedIn": true, "username": username }))
        }
        "login" => {
            let username = param_str(params, "username")?;
            let password = param_str(params, "password")?;
            let remember = params
                .get("remember")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            let mut guard = shared.lock().await;
            let mut client = NwuClient::new()?;
            client.login(&username, &password).await?;
            let mut vault = load_vault();
            if remember {
                vault.upsert(&username, &password).session = client.saved_session();
                vault.auto_login = true;
            } else {
                if vault.account(&username).is_some() {
                    vault.remove(&username);
                }
                vault.auto_login = false;
            }
            let _ = save_vault(&vault);
            let data = json!({ "loggedIn": true, "username": username });
            *guard = Some(client);
            Ok(data)
        }
        "logout" => {
            let mut guard = shared.lock().await;
            let client = guard.take();
            let mut vault = load_vault();
            if params.get("keepSession").and_then(Value::as_bool) != Some(true) {
                if let Some(username) = client.as_ref().and_then(NwuClient::username) {
                    if let Some(account) = vault.accounts.iter_mut().find(|a| a.username == username) {
                        account.session.clear();
                    }
                }
            }
            vault.auto_login = false;
            let _ = save_vault(&vault);
            Ok(json!({ "loggedIn": false }))
        }
        _ => {
            let guard = shared.lock().await;
            let client = guard.as_ref().ok_or(CoreError::NotLoggedIn)?;
            let result = async { match method {
                "campus" => client.campus(params).await,
                "checkLogin" => Ok(json!({ "isLoggedIn": client.check_login().await })),
                "fetchSemesters" => to_value(client.fetch_semesters().await?),
                "fetchCourseTable" => {
                    to_value(client.fetch_course_table(param_opt_i64(params, "semesterId")).await?)
                }
                "fetchStudentDetail" => {
                    let detail = client.fetch_student_detail().await?;
                    persist_session(client, Some(&detail.name));
                    to_value(detail)
                }
                "fetchPlanCompletion" => to_value(client.fetch_plan_completion().await?),
                "fetchProgramPlan" => to_value(client.fetch_program_plan().await?),
                "fetchEvaluateList" => {
                    to_value(client.fetch_evaluate_list(param_opt_i64(params, "semesterId")).await?)
                }
                "fetchEvaluateForm" => {
                    let url = param_str(params, "url")?;
                    to_value(client.fetch_evaluate_form(&url).await?)
                }
                "submitEvaluate" => {
                    let submission: EvaluateSubmission = serde_json::from_value(params.clone())
                        .map_err(|e| CoreError::Other(format!("submitEvaluate 参数错误: {e}")))?;
                    to_value(client.submit_evaluate(&submission).await?)
                }
                "autoEvaluateAll" => to_value(client.auto_evaluate_all().await?),
                "updateDisplayName" => {
                    let display_name = param_str(params, "displayName")?;
                    let username = client.username().unwrap_or("").to_string();
                    let mut vault = load_vault();
                    if let Some(acc) = vault.accounts.iter_mut().find(|a| a.username == username) {
                        if acc.display_name != display_name {
                            acc.display_name = display_name.clone();
                            let _ = save_vault(&vault);
                        }
                    }
                    Ok(json!({ "updated": true }))
                }
                "fetchClassTimetable" => {
                    let semester_id = param_opt_i64(params, "semesterId")
                        .ok_or_else(|| CoreError::Other("缺少参数 semesterId".into()))?;
                    to_value(client.fetch_class_timetable(semester_id).await?)
                }
                "fetchPlanRecommendation" => {
                    let gaps: Option<Vec<CreditGap>> = params
                        .get("creditGaps")
                        .filter(|v| v.is_array())
                        .cloned()
                        .and_then(|v| serde_json::from_value(v).ok());
                    to_value(client.fetch_plan_recommendation(gaps).await?)
                }
                "fetchCourseSelectionInfo" => to_value(client.fetch_course_selection_info().await?),
                "fetchCourseSelectionData" => {
                    let profile_url = param_str(params, "profileUrl")?;
                    to_value(client.fetch_course_selection_data(&profile_url).await?)
                }
                "fetchCourseCounts" => {
                    let profile_id = param_str(params, "profileId")?;
                    let ids: Vec<i64> = serde_json::from_value(params["lessonIds"].clone())
                        .map_err(|_| CoreError::Other("无效的教学班列表".into()))?;
                    to_value(crate::selection::watch_counts(client, &profile_id, &ids).await?)
                }
                "electCourse" | "watchElectCourse" => {
                    let profile_id = param_str(params, "profileId")?;
                    let lesson_id = param_opt_i64(params, "lessonId")
                        .ok_or_else(|| CoreError::Other("缺少参数 lessonId".into()))?;
                    if method == "watchElectCourse" {
                        to_value(crate::selection::watch_elect(client, &profile_id, lesson_id).await?)
                    } else {
                        to_value(client.elect_course(&profile_id, lesson_id).await)
                    }
                }
                "withdrawCourse" => {
                    let profile_id = param_str(params, "profileId")?;
                    let lesson_id = param_opt_i64(params, "lessonId")
                        .ok_or_else(|| CoreError::Other("缺少参数 lessonId".into()))?;
                    to_value(client.withdraw_course(&profile_id, lesson_id).await)
                }
                other => Err(CoreError::Other(format!("未知方法: {other}"))),
            } }.await;
            if result.is_ok() && client.session_changed() {
                persist_session(client, None);
            }
            result
        }
    }
}

fn persist_session(client: &NwuClient, display_name: Option<&str>) {
    let snapshot = client.session_changed().then(|| client.saved_session());
    let Some(username) = client.username() else { return; };
    let mut vault = load_vault();
    let Some(account) = vault.accounts.iter_mut().find(|a| a.username == username) else { return; };
    let mut changed = false;
    if let Some(name) = display_name.map(str::trim).filter(|name| !name.is_empty()) {
        if account.display_name != name {
            account.display_name = name.to_string();
            changed = true;
        }
    }
    if let Some(snapshot) = snapshot {
        if account.session != snapshot {
            account.session = snapshot;
            changed = true;
        }
    }
    if changed {
        let _ = save_vault(&vault);
    }
}

/// Parses one request line and always returns a JSON response line.
/// Passwords in `params` are intentionally never logged or echoed.
pub async fn dispatch_json(shared: &SharedClient, request_json: &str) -> String {
    let response = match serde_json::from_str::<BridgeRequest>(request_json) {
        Ok(req) => match dispatch(shared, &req.method, &req.params).await {
            Ok(data) => BridgeResponse {
                id: req.id,
                ok: true,
                data: Some(data),
                error: None,
            },
            Err(e) => BridgeResponse {
                id: req.id,
                ok: false,
                data: None,
                error: Some(friendly_error(&e)),
            },
        },
        Err(e) => BridgeResponse {
            id: Value::Null,
            ok: false,
            data: None,
            error: Some(format!("请求 JSON 解析失败: {e}")),
        },
    };
    serde_json::to_string(&response).unwrap_or_else(|e| {
        format!(
            "{{\"id\":null,\"ok\":false,\"error\":\"序列化响应失败: {}\"}}",
            e.to_string().replace('"', "'")
        )
    })
}

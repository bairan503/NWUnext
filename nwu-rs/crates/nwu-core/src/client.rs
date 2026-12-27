//! High level EAMS client: authenticates through CAS and queries the academic
//! endpoints on behalf of the UI.

use crate::auth::{
    self, AUTH_BASE, EAMS_BASE, EAMS_SERVICE, USER_AGENT,
};
use crate::crypto::encrypt_password;
use crate::error::{CoreError, Result};
use crate::models::*;
use crate::parsers;
use crate::schedule;
use crate::selection;
use crate::session::{is_eams, SessionCookies};
use cookie_store::Cookie;
use regex::Regex;
use reqwest::header::{ACCEPT, CONTENT_TYPE, ORIGIN, REFERER};
use std::collections::BTreeMap;
use std::sync::{Arc, LazyLock, Mutex};
use std::time::Duration;
use tokio::sync::OnceCell;

const ACCEPT_HTML: &str =
    "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8";

fn eams_login_required(response: &reqwest::Response) -> bool {
    response.status() == reqwest::StatusCode::UNAUTHORIZED
        || response.url().path().starts_with("/authserver/login")
        || (is_eams(response.url()) && response.status().is_redirection())
}

/// Optional diagnostics: when NWU_DEBUG_DUMP_DIR is set, raw EAMS responses
/// are written there so parser mismatches can be inspected. Never used for
/// credentials or cookies.
fn debug_dump(name: &str, content: &str) {
    if let Ok(dir) = std::env::var("NWU_DEBUG_DUMP_DIR") {
        let path = std::path::Path::new(&dir).join(name);
        let _ = std::fs::write(path, content);
    }
}

/// The course-table landing page no longer embeds `semester.id=NNN` as plain
/// HTML. The active semester is the `value:"NNN"` passed to the
/// `semesterCalendar(...)` jQuery plugin (the hidden input itself is filled
/// later by JavaScript). Fall back to the old `semester.id=NNN` form.
fn extract_current_semester_id(html: &str) -> Option<i64> {
    static PLUGIN_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"semesterCalendar\(\{[^}]*?value:"(\d+)""#).unwrap());
    static OLD_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"semester\.id=(\d+)").unwrap());
    PLUGIN_RE
        .captures(html)
        .or_else(|| OLD_RE.captures(html))
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().parse::<i64>().ok())
}

/// The student's `ids` token is set by `searchTable()` via
/// `bg.form.addInput(form,"ids","680765")` in the inline script (the Electron
/// version only saw it because a real browser had executed that script).
fn extract_table_ids(html: &str) -> Option<String> {
    static ADD_INPUT_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"addInput\(form,"ids","(\d+)"\)"#).unwrap());
    static OLD_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"ids=(\d+)").unwrap());
    ADD_INPUT_RE
        .captures(html)
        .or_else(|| OLD_RE.captures(html))
        .and_then(|c| c.get(1).map(|m| m.as_str().to_string()))
}

/// On the timetable landing page the inline `searchTable()` hardcodes the
/// student id for "学生课表" and the administrative class id for "班级课表":
/// `if(...=="std"){addInput(...,"ids","680765")}else{addInput(...,"ids","2817")}`.
fn extract_class_table_ids(html: &str) -> Option<String> {
    static ELSE_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"else\s*\{\s*bg\.form\.addInput\(form,"ids","(\d+)"\)"#).unwrap()
    });
    if let Some(c) = ELSE_RE.captures(html) {
        return Some(c.get(1).unwrap().as_str().to_string());
    }
    static ALL_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"addInput\(form,"ids","(\d+)"\)"#).unwrap());
    let all: Vec<String> = ALL_RE
        .captures_iter(html)
        .map(|c| c.get(1).unwrap().as_str().to_string())
        .collect();
    all.get(1).or_else(|| all.first()).cloned()
}

fn build_http(cookies: Arc<SessionCookies>) -> Result<reqwest::Client> {
    reqwest::Client::builder()
        .cookie_provider(cookies)
        .user_agent(USER_AGENT)
        .gzip(true)
        .brotli(true)
        .deflate(true)
        .connect_timeout(Duration::from_secs(8))
        .timeout(Duration::from_secs(25))
        .redirect(reqwest::redirect::Policy::custom(|attempt| {
            if attempt.previous().first().is_some_and(is_eams) && !is_eams(attempt.url()) {
                return attempt.stop();
            }
            reqwest::redirect::Policy::limited(12).redirect(attempt)
        }))
        .build()
        .map_err(CoreError::Http)
}

pub struct NwuClient {
    http: reqwest::Client,
    cookies: Arc<SessionCookies>,
    username: Option<String>,
    initial_profile: Mutex<Option<StudentDetail>>,
    semesters: OnceCell<SemesterList>,
    pub(crate) selection_context: Mutex<Option<selection::SelectionContext>>,
    /// Cached (student ids token, page semester id) from the timetable landing
    /// page. `fetchSemesters` followed immediately by `fetchCourseTable` used
    /// to GET that page twice in quick succession and trigger EAMS's
    /// "请不要过快点击" guard.
    table_context: Mutex<Option<(String, Option<i64>)>>,
    /// Class id for the "班级课表" mode, parsed from the same landing page.
    class_context: Mutex<Option<String>>,
}

impl NwuClient {
    pub fn new() -> Result<Self> {
        let cookies = Arc::new(SessionCookies::default());
        Ok(Self {
            http: build_http(Arc::clone(&cookies))?,
            cookies,
            username: None,
            initial_profile: Mutex::new(None),
            semesters: OnceCell::new(),
            selection_context: Mutex::new(None),
            table_context: Mutex::new(None),
            class_context: Mutex::new(None),
        })
    }

    pub fn is_logged_in(&self) -> bool {
        self.username.is_some()
    }

    pub fn username(&self) -> Option<&str> {
        self.username.as_deref()
    }

    pub(crate) fn saved_session(&self) -> Vec<Cookie<'static>> {
        self.cookies.snapshot()
    }

    pub(crate) fn session_changed(&self) -> bool {
        self.cookies.changed()
    }

    pub(crate) async fn restore_session(&mut self, username: &str, saved: &[Cookie<'static>]) -> Result<bool> {
        let url = reqwest::Url::parse(&format!("{EAMS_BASE}/eams/stdDetail.action")).unwrap();
        if !self.cookies.restore(saved, &url) {
            return Ok(false);
        }
        self.username = Some(username.to_string());
        match self.fetch_student_detail().await {
            Ok(profile) => {
                *self.initial_profile.lock().unwrap() = Some(profile);
                Ok(true)
            }
            Err(error) => {
                self.username = None;
                match error {
                    CoreError::LoginExpired => Ok(false),
                    other => Err(other),
                }
            }
        }
    }

    /// Performs the complete CAS login:
    /// 1. GET the login page and parse the *password form* (`#pwdFromId`).
    /// 2. Encrypt the password with the page's salt (AES-128-CBC, Base64).
    /// 3. POST the form fields the official page posts and follow redirects
    ///    back to EAMS; the cookie store keeps JSESSIONID/CASTGC for later calls.
    ///
    /// Unlike the old Electron implementation this never relies on duplicate
    /// DOM ids or a submit button selector; it submits exactly the fields of
    /// the password form.
    pub async fn login(&mut self, username: &str, password: &str) -> Result<()> {
        // A CAS fallback must start with a clean jar after an expired session.
        *self = Self::new()?;

        let page_url = auth::login_page_url();
        let resp = self
            .http
            .get(&page_url)
            .header(ACCEPT, ACCEPT_HTML)
            .send()
            .await?;
        let mut final_url = resp.url().to_string();
        if final_url.contains("tam.nwupl.edu.cn/eams") {
            self.username = Some(username.to_string());
            return Ok(());
        }
        let status = resp.status();
        let html = resp.text().await?;
        if status.is_client_error() || status.is_server_error() {
            return Err(CoreError::Auth(format!(
                "CAS 登录页返回 HTTP {}",
                status.as_u16()
            )));
        }
        let form = auth::parse_login_form(&html)?;
        let encrypted = encrypt_password(password, &form.pwd_encrypt_salt);

        let fields: Vec<(&str, String)> = vec![
            ("username", username.to_string()),
            ("password", encrypted),
            ("captcha", String::new()),
            ("_eventId", "submit".to_string()),
            ("cllt", "userNameLogin".to_string()),
            ("dllt", "generalLogin".to_string()),
            ("lt", form.lt.clone()),
            ("execution", form.execution.clone()),
            ("rememberMe", "true".to_string()),
        ];

        let post_base = if form.form_action.starts_with("http") {
            form.form_action.clone()
        } else {
            format!("{AUTH_BASE}{}", form.form_action)
        };
        let sep = if post_base.contains('?') { '&' } else { '?' };
        let post_url = format!(
            "{post_base}{sep}service={}",
            urlencoding::encode(EAMS_SERVICE)
        );
        let resp = self
            .http
            .post(&post_url)
            .header(ACCEPT, ACCEPT_HTML)
            .header(REFERER, &page_url)
            .header(ORIGIN, AUTH_BASE)
            .form(&fields)
            .send()
            .await?;
        let status = resp.status();
        final_url = resp.url().to_string();
        let body = resp.text().await?;

        if final_url.contains("tam.nwupl.edu.cn/eams") {
            self.username = Some(username.to_string());
            return Ok(());
        }
        if status.is_success() && !final_url.contains("authserver/login") {
            // Some CAS deployments use an intermediate HTML redirect page.
            if body.contains("tam.nwupl.edu.cn/eams") && !body.contains("该账号非常用") {
                self.username = Some(username.to_string());
                return Ok(());
            }
        }
        Err(CoreError::Auth(auth::extract_login_error(
            &body,
            status.as_u16(),
        )))
    }

    /// Checks whether the current cookie session is still accepted by EAMS.
    pub async fn check_login(&self) -> bool {
        let Ok(resp) = self
            .http
            .get(format!("{EAMS_BASE}/eams/homeExt.action"))
            .header(ACCEPT, ACCEPT_HTML)
            .send()
            .await
        else {
            return false;
        };
        let url = resp.url().to_string();
        let status = resp.status();
        if url.contains("authserver") || !status.is_success() {
            return false;
        }
        match resp.text().await {
            Ok(text) => !(text.contains("authserver/login") && text.contains("统一身份认证")),
            Err(_) => false,
        }
    }

    fn eams_url(path: &str) -> String {
        if path.starts_with("http://") || path.starts_with("https://") {
            path.to_string()
        } else if path.starts_with('/') {
            format!("{EAMS_BASE}{path}")
        } else {
            format!("{EAMS_BASE}/{path}")
        }
    }

    fn require_login(&self) -> Result<()> {
        if self.is_logged_in() {
            Ok(())
        } else {
            Err(CoreError::NotLoggedIn)
        }
    }

    pub(crate) async fn get_eams(&self, path: &str) -> Result<String> {
        self.require_login()?;
        let resp = self
            .http
            .get(Self::eams_url(path))
            .header(ACCEPT, ACCEPT_HTML)
            .send()
            .await?;
        if eams_login_required(&resp) {
            return Err(CoreError::LoginExpired);
        }
        let status = resp.status();
        let text = resp.text().await?;
        if status.as_u16() == 401
            || (text.contains("authserver/login") && text.contains("统一身份认证"))
        {
            return Err(CoreError::LoginExpired);
        }
        Ok(text)
    }

    pub(crate) async fn post_eams_form(&self, path: &str, fields: &[(&str, String)]) -> Result<String> {
        self.require_login()?;
        let url = Self::eams_url(path);
        let resp = self
            .http
            .post(&url)
            .header(ACCEPT, ACCEPT_HTML)
            .header(REFERER, format!("{EAMS_BASE}/eams/"))
            .form(fields)
            .send()
            .await?;
        if eams_login_required(&resp) {
            return Err(CoreError::LoginExpired);
        }
        let status = resp.status();
        let text = resp.text().await?;
        if status.as_u16() == 401
            || (text.contains("authserver/login") && text.contains("统一身份认证"))
        {
            return Err(CoreError::LoginExpired);
        }
        Ok(text)
    }

    async fn post_eams_raw(&self, url_path: &str, body: String) -> Result<(u16, String, String)> {
        self.require_login()?;
        let url = Self::eams_url(url_path);
        let resp = self
            .http
            .post(&url)
            .header(ACCEPT, ACCEPT_HTML)
            .header(CONTENT_TYPE, "application/x-www-form-urlencoded")
            .header(REFERER, format!("{EAMS_BASE}/eams/"))
            .body(body)
            .send()
            .await?;
        let status = resp.status().as_u16();
        let final_url = resp.url().to_string();
        if eams_login_required(&resp) {
            return Err(CoreError::LoginExpired);
        }
        let text = resp.text().await?;
        Ok((status, text, final_url))
    }

    // ==================== 学期 ====================

    pub async fn fetch_semesters(&self) -> Result<SemesterList> {
        self.semesters.get_or_try_init(|| self.load_semesters()).await.cloned()
    }

    async fn load_semesters(&self) -> Result<SemesterList> {
        let html = self.get_eams("/eams/courseTableForStd.action").await?;
        debug_dump("courseTableForStd.html", &html);
        let current_semester_id = extract_current_semester_id(&html);
        if let Some(ids) = extract_table_ids(&html) {
            if let Ok(mut guard) = self.table_context.lock() {
                *guard = Some((ids, current_semester_id));
            }
        }
        if let Some(class_id) = extract_class_table_ids(&html) {
            if let Ok(mut guard) = self.class_context.lock() {
                *guard = Some(class_id);
            }
        }
        let tag_re = Regex::new(r"semesterBar(\d+)Semester").unwrap();
        let Some(m) = tag_re.captures(&html) else {
            return Err(CoreError::Parse("无法获取学期标识".into()));
        };
        let tag_id = format!("semesterBar{}Semester", m.get(1).unwrap().as_str());
        let fields = vec![
            ("tagId", tag_id),
            ("dataType", "semesterCalendar".to_string()),
            (
                "value",
                current_semester_id.map(|v| v.to_string()).unwrap_or_default(),
            ),
            ("empty", "false".to_string()),
        ];
        let data = self.post_eams_form("/eams/dataQuery.action", &fields).await?;
        debug_dump("dataQuery.txt", &data);
        let semesters = parsers::parse_semester_data(&data);
        if semesters.is_empty() {
            return Err(CoreError::Parse("教务系统未返回学期列表".into()));
        }
        Ok(SemesterList { semesters, current_semester_id })
    }

    // ==================== 课表 ====================

    pub async fn fetch_course_table(&self, semester_id: Option<i64>) -> Result<Vec<Course>> {
        let cached = self
            .table_context
            .lock()
            .ok()
            .and_then(|guard| guard.clone());
        let (ids, page_semester) = match cached {
            Some((ids, sem)) => (ids, sem),
            None => {
                let page = self.get_eams("/eams/courseTableForStd.action").await?;
                debug_dump("courseTablePage.html", &page);
                let Some(ids) = extract_table_ids(&page) else {
                    return Err(CoreError::Parse(
                        "无法从课表页面提取 ids（若刚切换课表模式，请稍等几秒再重试）".into(),
                    ));
                };
                let sem = extract_current_semester_id(&page);
                if let Ok(mut guard) = self.table_context.lock() {
                    *guard = Some((ids.clone(), sem));
                }
                if let Some(class_id) = extract_class_table_ids(&page) {
                    if let Ok(mut guard) = self.class_context.lock() {
                        *guard = Some(class_id);
                    }
                }
                (ids, sem)
            }
        };
        let target = semester_id.or(page_semester);
        let fields = vec![
            ("ignoreHead", "1".to_string()),
            ("setting.kind", "std".to_string()),
            ("startWeek", String::new()),
            (
                "semester.id",
                target.map(|v| v.to_string()).unwrap_or_default(),
            ),
            ("ids", ids),
        ];
        let html = self
            .post_eams_form("/eams/courseTableForStd!courseTable.action", &fields)
            .await?;
        debug_dump("courseTable.html", &html);
        if html.contains("authserver/login") {
            return Err(CoreError::LoginExpired);
        }
        Ok(parsers::parse_course_table_html(&html))
    }

    // ==================== 学籍 / 计划完成 ====================

    pub async fn fetch_student_detail(&self) -> Result<StudentDetail> {
        if let Some(profile) = self.initial_profile.lock().unwrap().take() {
            return Ok(profile);
        }
        match self.load_student_detail().await {
            Err(CoreError::Parse(_)) => {
                tokio::time::sleep(Duration::from_millis(750)).await;
                self.load_student_detail().await
            }
            result => result,
        }
    }

    async fn load_student_detail(&self) -> Result<StudentDetail> {
        let html = self.get_eams("/eams/stdDetail.action").await?;
        debug_dump("stdDetail.html", &html);
        let profile = parsers::parse_student_detail_html(&html);
        if profile.name.is_empty() && profile.student_id.is_empty() && profile.extra.is_empty() {
            return Err(CoreError::Parse("教务系统未返回学籍信息".into()));
        }
        Ok(profile)
    }

    pub async fn fetch_plan_completion(&self) -> Result<PlanCompletion> {
        let html = self.get_eams("/eams/myPlanCompl.action").await?;
        Ok(parsers::parse_plan_completion_html(&html))
    }

    /// 我的 > 培养计划/培养方案（`/eams/myPlan.action`）：完整的课程库，
    /// 包含未修读课程的代码、名称、学分、课程分类和是否必修。
    pub async fn fetch_program_plan(&self) -> Result<ProgramPlan> {
        let html = self.get_eams("/eams/myPlan.action").await?;
        Ok(schedule::parse_program_plan_html(&html))
    }

    // ==================== 评教 ====================

    pub async fn fetch_evaluate_list(
        &self,
        semester_id: Option<i64>,
    ) -> Result<Vec<EvaluateTeacher>> {
        let body = semester_id
            .map(|id| format!("semester.id={id}"))
            .unwrap_or_default();
        let (_, html, _) = self
            .post_eams_raw("/eams/quality/stdEvaluate!innerIndex.action", body)
            .await?;
        Ok(parsers::parse_evaluate_list_html(&html))
    }

    pub async fn fetch_evaluate_form(&self, url: &str) -> Result<EvaluateForm> {
        let html = self.get_eams(url).await?;
        parsers::parse_evaluate_form_html(&html)
            .ok_or_else(|| CoreError::Parse("评教表单解析失败".into()))
    }

    fn build_evaluate_params(
        &self,
        hidden_fields: &[FormField],
        questions: &[EvaluateQuestion],
        answers: &BTreeMap<String, String>,
        subjective_answers: &[FormField],
    ) -> Vec<(String, String)> {
        let mut params: Vec<(String, String)> = Vec::new();
        for f in hidden_fields {
            params.push((f.name.clone(), f.value.clone()));
        }
        let prefix_re = Regex::new(r"^\d+\.\s*").unwrap();
        let mut question_index = 0usize;
        for q in questions.iter() {
            let Some(selected) = answers.get(&q.name) else {
                continue;
            };
            let Some((opt_index, opt)) = q
                .options
                .iter()
                .enumerate()
                .find(|(_, o)| &o.value == selected)
            else {
                continue;
            };
            // Mirrors the official questionnaire AppView.submit():
            // score = question.proportion * option.proportion * 5
            // The old code assumed 0.05 and a fixed 0.2 decrement, which only
            // matched the common 20-question linear questionnaire by accident.
            let selected_num = opt.value.parse::<i32>().unwrap_or(opt_index as i32);
            let question_prop = q.proportion.unwrap_or(0.05);
            let option_prop = opt
                .proportion
                .unwrap_or_else(|| (1.0 - 0.2 * selected_num as f64).max(0.0));
            let score = question_prop * option_prop * 5.0;
            let clean_text = prefix_re.replace(&q.text, "").to_string();
            params.push((
                format!("result1_{question_index}.questionName"),
                clean_text,
            ));
            params.push((
                format!("result1_{question_index}.content"),
                opt.label.clone(),
            ));
            params.push((
                format!("result1_{question_index}.score"),
                score.to_string(),
            ));
            question_index += 1;
        }
        params.push(("result1Num".to_string(), question_index.to_string()));
        let mut subjective_index = 0usize;
        for answer in subjective_answers {
            params.push((
                format!("result2_{subjective_index}.questionName"),
                answer.name.clone(),
            ));
            params.push((
                format!("result2_{subjective_index}.content"),
                answer.value.clone(),
            ));
            subjective_index += 1;
        }
        params.push(("result2Num".to_string(), subjective_index.to_string()));
        params
    }

    pub async fn submit_evaluate(&self, submission: &EvaluateSubmission) -> Result<EvaluationOutcome> {
        let params = self.build_evaluate_params(
            &submission.hidden_fields,
            &submission.questions,
            &submission.answers,
            &submission.subjective_answers,
        );
        let action = submission.form_action.clone();
        let path_to_post = action
            .strip_prefix(EAMS_BASE)
            .unwrap_or(action.as_str())
            .to_string();
        let body = params
            .iter()
            .map(|(k, v)| format!("{}={}", urlencoding::encode(k), urlencoding::encode(v)))
            .collect::<Vec<_>>()
            .join("&");
        let (status, text, final_url) = self.post_eams_raw(&path_to_post, body).await?;
        if text.contains("authserver/login") {
            return Err(CoreError::LoginExpired);
        }
        if status >= 400 {
            return Ok(EvaluationOutcome {
                success: false,
                message: format!("评教提交失败（HTTP {status}）"),
            });
        }
        let plain = Regex::new(r"(?s)<[^>]+>")
            .unwrap()
            .replace_all(&text, " ")
            .replace("&nbsp;", " ");
        let plain = Regex::new(r"\s+").unwrap().replace_all(&plain, " ");
        let plain = plain.trim();
        // Fail closed on explicit server errors instead of treating any
        // HTTP-200 page that happens to contain the word "成功" as success.
        const FAIL_MARKERS: [&str; 14] = [
            "出错",
            "Exception",
            "评教失败",
            "提交失败",
            "操作失败",
            "失败原因",
            "错误原因",
            "参数非法",
            "请求参数非法",
            "请不要过快点击",
            "已经评教",
            "已评教",
            "评教已结束",
            "评教时间已过",
        ];
        if let Some(marker) = FAIL_MARKERS.iter().find(|m| plain.contains(**m)) {
            let detail = if marker == &"Exception" {
                "服务器处理评教提交时发生异常".to_string()
            } else if plain.len() <= 180 {
                plain.to_string()
            } else {
                // Keep a short excerpt around the marker.
                let idx = plain.find(marker).unwrap_or(0);
                let start = plain[..idx]
                    .char_indices()
                    .rev()
                    .nth(60)
                    .map(|(i, _)| i)
                    .unwrap_or(0);
                plain[start..].chars().take(160).collect::<String>()
            };
            return Ok(EvaluationOutcome {
                success: false,
                message: format!("评教提交失败：{detail}"),
            });
        }
        const SUCCESS_MARKERS: [&str; 6] = [
            "评教成功",
            "提交成功",
            "评价成功",
            "保存成功",
            "操作成功",
            "成功提交",
        ];
        if SUCCESS_MARKERS.iter().any(|m| plain.contains(*m)) {
            return Ok(EvaluationOutcome {
                success: true,
                message: "评教提交成功".into(),
            });
        }
        if final_url.contains("stdEvaluate!innerIndex") || (!final_url.contains("finishAnswer")
            && final_url.contains("stdEvaluate"))
        {
            return Ok(EvaluationOutcome {
                success: true,
                message: "评教提交成功".into(),
            });
        }
        Ok(EvaluationOutcome {
            success: false,
            message: "服务器未返回明确的成功提示，请刷新待评列表确认是否已提交".into(),
        })
    }

    pub async fn auto_evaluate_all(&self) -> Result<AutoEvaluateOutcome> {
        let teachers = self.fetch_evaluate_list(None).await?;
        // (display label, evaluate url, provisional success, provisional message)
        let mut attempts: Vec<(String, String, bool, String)> = Vec::new();
        for teacher in teachers.into_iter().filter(|t| !t.evaluated && !t.evaluate_url.is_empty()) {
            let label = if teacher.name.is_empty() {
                teacher.course_name.clone()
            } else {
                teacher.name.clone()
            };
            match self.fetch_evaluate_form(&teacher.evaluate_url).await {
                Ok(form) => {
                    let mut answers = BTreeMap::new();
                    for q in &form.questions {
                        // 一键“非常满意/很符合”：取实际 proportion 最高（若缺失
                        // 则取顺序最靠前）的选项，而不是盲目取数组第一个。
                        if let Some(best) = q.options.iter().max_by(|a, b| {
                            let pa = a.proportion.unwrap_or_else(|| {
                                (1.0 - 0.2 * a.value.parse::<i32>().unwrap_or(9) as f64).max(0.0)
                            });
                            let pb = b.proportion.unwrap_or_else(|| {
                                (1.0 - 0.2 * b.value.parse::<i32>().unwrap_or(9) as f64).max(0.0)
                            });
                            match pa.partial_cmp(&pb) {
                                Some(std::cmp::Ordering::Equal) | None => {
                                    let ia = a.value.parse::<i32>().unwrap_or(i32::MAX);
                                    let ib = b.value.parse::<i32>().unwrap_or(i32::MAX);
                                    ib.cmp(&ia)
                                }
                                Some(ord) => ord,
                            }
                        }) {
                            answers.insert(q.name.clone(), best.value.clone());
                        }
                    }
                    let subjective_answers: Vec<FormField> = form
                        .subjective_questions
                        .iter()
                        .map(|q| FormField {
                            name: q.name.clone(),
                            value: "老师教学认真负责，课堂内容丰富，收获很大。".into(),
                        })
                        .collect();
                    let submission = EvaluateSubmission {
                        form_action: form.form_action.clone(),
                        hidden_fields: form.hidden_fields.clone(),
                        questions: form.questions.clone(),
                        answers,
                        remark_name: form.remark_name.clone(),
                        remark_value: "老师教学认真负责，课堂内容丰富，收获很大。".into(),
                        subjective_answers,
                    };
                    match self.submit_evaluate(&submission).await {
                        Ok(out) => attempts.push((
                            label,
                            teacher.evaluate_url.clone(),
                            out.success,
                            out.message,
                        )),
                        Err(e) => attempts.push((
                            label,
                            teacher.evaluate_url.clone(),
                            false,
                            e.to_string(),
                        )),
                    }
                }
                Err(e) => attempts.push((
                    label,
                    teacher.evaluate_url.clone(),
                    false,
                    e.to_string(),
                )),
            }
            // Be polite to EAMS: sequential submissions with a short gap.
            std::thread::sleep(std::time::Duration::from_millis(700));
        }

        // EAMS removes a completed task's link from innerIndex. Re-reading the
        // pending list is therefore the strongest verification that a
        // submission really took effect, independent of the response body.
        let pending_after: Option<std::collections::HashSet<String>> = self
            .fetch_evaluate_list(None)
            .await
            .ok()
            .map(|list| {
                list.into_iter()
                    .filter(|t| !t.evaluated && !t.evaluate_url.is_empty())
                    .map(|t| t.evaluate_url)
                    .collect()
            });
        let attempted_any = !attempts.is_empty();
        let mut results: Vec<EvaluateResult> = Vec::new();
        for (label, url, provisional_ok, provisional_msg) in attempts {
            let gone = !url.is_empty()
                && pending_after
                    .as_ref()
                    .map(|set| !set.contains(&url))
                    .unwrap_or(false);
            let (success, message) = match &pending_after {
                Some(_) if gone => (true, "评教成功（任务已从待评列表移除）".to_string()),
                Some(_) if provisional_ok => (
                    false,
                    "提交后该任务仍在待评列表中，可能未生效，请刷新后重试".to_string(),
                ),
                Some(_) => (false, provisional_msg),
                None => (provisional_ok, provisional_msg),
            };
            results.push(EvaluateResult {
                teacher: label,
                success,
                message,
            });
        }
        if !attempted_any && results.is_empty() {
            // Keep explicit empty success for UIs that report completion.
            return Ok(AutoEvaluateOutcome {
                success: true,
                message: "当前没有待评教任务".into(),
                results,
            });
        }
        Ok(AutoEvaluateOutcome {
            success: true,
            message: "一键评教完成".into(),
            results,
        })
    }

    // ==================== 选课 ====================

    pub async fn fetch_course_selection_info(&self) -> Result<CourseSelectionInfo> {
        let html = self
            .get_eams("/eams/stdElectCourse!innerIndex.action")
            .await?;
        debug_dump("electInfo.html", &html);
        selection::parse_course_selection_info_html(&html)
            .ok_or_else(|| CoreError::Parse("选课信息解析失败".into()))
    }

    pub async fn fetch_course_selection_data(&self, profile_url: &str) -> Result<CourseSelectionData> {
        selection::fetch_course_selection_data(self, profile_url).await
    }

    pub async fn elect_course(&self, profile_id: &str, lesson_id: i64) -> CourseOperationResult {
        let body = format!(
            "optype=true&operator0={lesson_id}%3Atrue%3A0&lesson0={lesson_id}&schLessonGroup_{lesson_id}=undefined"
        );
        selection::course_operation(self, profile_id, body, true).await
    }

    pub async fn withdraw_course(&self, profile_id: &str, lesson_id: i64) -> CourseOperationResult {
        let body = format!("optype=false&operator0={lesson_id}%3Afalse&lesson0={lesson_id}");
        selection::course_operation(self, profile_id, body, false).await
    }

    // Internal helpers used by the selection module.
    pub(crate) async fn selection_request(&self, profile_id: &str, form: Option<String>, counts: &str) -> Result<(u16, Option<u64>, String)> {
        self.require_login()?;
        let referer = format!("{EAMS_BASE}/eams/stdElectCourse!defaultPage.action?electionProfile.id={profile_id}");
        let request = if let Some(body) = form {
            self.http.post(format!("{EAMS_BASE}/eams/stdElectCourse!batchOperator.action?profileId={profile_id}"))
                .header(CONTENT_TYPE, "application/x-www-form-urlencoded; charset=UTF-8")
                .header("X-Requested-With", "XMLHttpRequest")
                .header(ACCEPT, "text/html, */*; q=0.01")
                .header(ORIGIN, EAMS_BASE)
                .body(body)
        } else {
            self.http.get(Self::eams_url(counts)).header("Cache-Control", "no-cache")
        };
        let resp = request.header(REFERER, referer).send().await?;
        if eams_login_required(&resp) {
            return Err(CoreError::LoginExpired);
        }
        let status = resp.status().as_u16();
        let retry = resp.headers().get("retry-after").and_then(|v| v.to_str().ok())
            .and_then(|s| s.parse::<u64>().ok().or_else(|| {
                let date = httpdate::parse_http_date(s).ok()?;
                let remaining = date.duration_since(std::time::SystemTime::now()).ok()?;
                Some(remaining.as_secs().saturating_add(1))
            }));
        let text = resp.text().await?;
        if text.contains("authserver/login") && text.contains("统一身份认证") {
            return Err(CoreError::LoginExpired);
        }
        Ok((status, retry, text))
    }

    pub(crate) async fn selection_http_get(&self, path: &str) -> Result<String> {
        self.get_eams(path).await
    }

    // ==================== 班级课表（导出接口） / 下学期选课推荐 ====================

    /// Fetches the EAMS "班级课表 -> 导出" grid for one semester. This export
    /// endpoint is the one that actually returns arranged courses for a future
    /// semester even before the personal timetable exists.
    pub async fn fetch_class_timetable(&self, semester_id: i64) -> Result<ClassTimetable> {
        let cached = self
            .class_context
            .lock()
            .ok()
            .and_then(|guard| guard.clone());
        let class_id = match cached {
            Some(id) => id,
            None => {
                let landing = self.get_eams("/eams/courseTableForStd.action").await?;
                if landing.contains("请不要过快点击") {
                    return Err(CoreError::Other("教务系统提示操作过快，请稍后再试".into()));
                }
                let id = extract_class_table_ids(&landing)
                    .ok_or_else(|| CoreError::Parse("无法从课表页面解析班级 ID".into()))?;
                if let Ok(mut guard) = self.class_context.lock() {
                    *guard = Some(id.clone());
                }
                id
            }
        };
        let path = format!(
            "/eams/courseTableForStd!exportStdCourseGrade.action?setting.kind=class&ids={class_id}&semester.id={semester_id}"
        );
        let html = self.get_eams(&path).await?;
        if html.contains("请不要过快点击") {
            return Err(CoreError::Other("教务系统提示操作过快，请稍后再试".into()));
        }
        Ok(schedule::parse_class_timetable_export(
            &html,
            semester_id,
            &class_id,
        ))
    }

    /// Computes next-semester elective recommendations. The section is only
    /// marked available when (a) an active selection profile exists, (b) its
    /// detailed selection data can be read, and (c) the next semester's class
    /// timetable export actually contains courses. Any missing piece yields
    /// `available = false` with a reason so the UI simply hides the section.
    pub async fn fetch_plan_recommendation(
        &self,
        credit_gaps: Option<Vec<CreditGap>>,
    ) -> Result<PlanRecommendation> {
        let semesters = self.fetch_semesters().await?;
        let Some(current_id) = semesters.current_semester_id else {
            return Ok(PlanRecommendation {
                available: false,
                reason: "无法确定当前学期".into(),
                ..Default::default()
            });
        };
        let next = schedule::target_semester(&semesters.semesters, current_id);
        let next_name = next
            .as_ref()
            .map(|s| format!("{} 第{}学期", s.school_year, s.name))
            .unwrap_or_default();
        let mut base = PlanRecommendation {
            available: false,
            next_semester_id: next.as_ref().map(|s| s.id),
            next_semester_name: next_name,
            ..Default::default()
        };
        let Some(next) = next else {
            base.reason = "当前学期之后没有下一学期".into();
            return Ok(base);
        };
        // 前端计划完成页刚取过计划完成数据时会直接把缺口学分传进来，避免
        // 同一 myPlanCompl 接口在短时间内被请求两次触发“请不要过快点击”。
        let plan = if let Some(gaps) = credit_gaps {
            PlanCompletion {
                title: "计划完成情况".into(),
                tables: Vec::new(),
                credit_gaps: gaps,
            }
        } else {
            let mut plan_result = self.fetch_plan_completion().await;
            if plan_result.is_err() {
                std::thread::sleep(std::time::Duration::from_millis(900));
                plan_result = self.fetch_plan_completion().await;
            }
            match plan_result {
                Ok(p) => p,
                Err(CoreError::LoginExpired) => return Err(CoreError::LoginExpired),
                Err(e) => {
                    base.reason = format!("无法读取培养方案完成情况：{e}");
                    return Ok(base);
                }
            }
        };
        // 不主动切换/刷新个人课表的当前学期；已选课程从选课数据里取得，
        // 必修课时段从班级课表导出与培养方案里取得，避免产生额外请求。
        let own_next: Vec<Course> = Vec::new();

        // 1) 仅在当前本地时间确实处于选课开放时间内时，才先尝试详细选课
        //    数据；选课数据优先作为推荐数据源，不可用再走下面的班级课表回退。
        //    未到开放时间/已截止则跳过选课详情请求，直接走班级课表回退。
        let mut open_time = String::new();
        let mut close_time = String::new();
        match self.fetch_course_selection_info().await {
            Ok(info) => {
                open_time = info.open_time.clone();
                close_time = info.close_time.clone();
                base.open_time = open_time.clone();
                base.close_time = close_time.clone();
                let selection_window_open = !open_time.is_empty()
                    && !close_time.is_empty()
                    && schedule::within_selection_window(&open_time, &close_time);
                if selection_window_open && !info.profile_url.is_empty() {
                    match self.fetch_course_selection_data(&info.profile_url).await {
                        Ok(selection) if !selection.electable_courses.is_empty() => {
                            let mut out = schedule::build_recommendation_from_selection(
                                &selection, &plan, &own_next,
                            );
                            out.next_semester_id = Some(next.id);
                            out.next_semester_name = base.next_semester_name.clone();
                            out.open_time = open_time;
                            out.close_time = close_time;
                            return Ok(out);
                        }
                        Err(CoreError::LoginExpired) => return Err(CoreError::LoginExpired),
                        _ => {
                            // 选课详情获取失败时继续走下面的培养方案回退数据源。
                        }
                    }
                }
            }
            Err(CoreError::LoginExpired) => return Err(CoreError::LoginExpired),
            Err(_) => {
                // 选课通知读取失败时仍尝试静态数据源；日期门控由前端保守隐藏。
            }
        }

        // 2) 回退：下学期班级课表导出 ∩ 我的培养方案课程（代码去掉 .xx 后比较），
        //    学分取自培养方案。
        // EAMS has a short-term anti-flood guard ("请不要过快点击"). The plan
        // page used to hide recommendations silently when this transient
        // failure hit the first load, so retry each fallback request once.
        let mut timetable_opt: Option<crate::models::ClassTimetable> = None;
        let mut timetable_reason = String::from("下学期班级课表暂无排课数据");
        for attempt in 0..2 {
            if attempt > 0 {
                std::thread::sleep(std::time::Duration::from_millis(1200));
            }
            match self.fetch_class_timetable(next.id).await {
                Ok(t) if !t.courses.is_empty() => {
                    timetable_opt = Some(t);
                    break;
                }
                Ok(_) => timetable_reason = "下学期班级课表暂无排课数据".into(),
                Err(CoreError::LoginExpired) => return Err(CoreError::LoginExpired),
                Err(e) => timetable_reason = format!("未获取到下学期班级课表：{e}"),
            }
        }
        let Some(timetable) = timetable_opt else {
            base.reason = timetable_reason;
            return Ok(base);
        };
        let mut program_opt: Option<crate::models::ProgramPlan> = None;
        let mut program_reason = String::from("培养方案中暂无课程数据");
        for attempt in 0..2 {
            if attempt > 0 {
                std::thread::sleep(std::time::Duration::from_millis(1200));
            }
            match self.fetch_program_plan().await {
                Ok(p) if !p.courses.is_empty() => {
                    program_opt = Some(p);
                    break;
                }
                Ok(_) => program_reason = "培养方案中暂无课程数据".into(),
                Err(CoreError::LoginExpired) => return Err(CoreError::LoginExpired),
                Err(e) => program_reason = format!("未获取到培养方案课程数据：{e}"),
            }
        }
        let Some(program) = program_opt else {
            base.reason = program_reason;
            return Ok(base);
        };
        let mut out = schedule::build_recommendation_from_program_plan(
            &timetable, &program, &plan, &own_next,
        );
        out.next_semester_id = Some(next.id);
        out.next_semester_name = if timetable.semester_name.is_empty() {
            base.next_semester_name.clone()
        } else {
            timetable.semester_name.clone()
        };
        out.open_time = open_time;
        out.close_time = close_time;
        Ok(out)
    }
}

// Expose this constant so tests / docs can reference the service value.
pub const LOGIN_SERVICE: &str = EAMS_SERVICE;

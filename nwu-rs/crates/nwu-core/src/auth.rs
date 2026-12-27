//! Parsing helpers for the NWUPL unified authentication (CAS) login page.

use crate::error::{CoreError, Result};
use regex::Regex;
use std::sync::LazyLock;

pub const AUTH_BASE: &str = "https://authserver.nwupl.edu.cn";
pub const EAMS_BASE: &str = "https://tam.nwupl.edu.cn";
/// The service URL the official web login uses; after a successful login the
/// CAS server redirects here with a valid EAMS session.
pub const EAMS_SERVICE: &str = "https://tam.nwupl.edu.cn/eams/homeExt.action";

pub const USER_AGENT: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36";

static PWD_FORM_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"(?is)<form[^>]*\bid="pwdFromId"[^>]*>.*?</form>"#).unwrap());
static ACTION_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"(?i)\baction="([^"]*)""#).unwrap());
static VALUE_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"(?i)\bvalue="([^"]*)""#).unwrap());
static TAG_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?s)<[^>]+>").unwrap());
static SCRIPT_STYLE_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?is)<(?:script|style)[^>]*>.*?</(?:script|style)>").unwrap());
static WS_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\s+").unwrap());

pub fn login_page_url() -> String {
    format!(
        "{AUTH_BASE}/authserver/login?service={}",
        urlencoding::encode(EAMS_SERVICE)
    )
}

/// The subset of the username/password form (`#pwdFromId`) needed for a
/// direct HTTP login. The page contains several forms sharing the same input
/// ids, so every lookup must be scoped to this form.
#[derive(Debug, Clone)]
pub struct ParsedLoginForm {
    pub form_action: String,
    pub pwd_encrypt_salt: String,
    pub execution: String,
    pub lt: String,
}

fn extract_input_value(form_html: &str, id: &str) -> Option<String> {
    let tag_re = Regex::new(&format!(
        r#"(?i)<input[^>]*\bid="{}"[^>]*>"#,
        regex::escape(id)
    ))
    .ok()?;
    let tag = tag_re.find(form_html)?.as_str();
    let value = VALUE_RE.captures(tag)?.get(1)?.as_str();
    Some(decode_entities(value))
}

pub fn decode_entities(input: &str) -> String {
    input
        .replace("&nbsp;", " ")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&amp;", "&")
}

/// Converts a fragment of HTML to compact visible text.
pub fn html_to_text(input: &str) -> String {
    let without_hidden = SCRIPT_STYLE_RE.replace_all(input, " ");
    let without_tags = TAG_RE.replace_all(&without_hidden, " ");
    let decoded = decode_entities(&without_tags);
    WS_RE.replace_all(decoded.trim(), " ").into_owned()
}

pub fn parse_login_form(html: &str) -> Result<ParsedLoginForm> {
    let form = PWD_FORM_RE
        .find(html)
        .map(|m| m.as_str())
        .ok_or_else(|| CoreError::Parse("CAS 登录页中找不到密码登录表单 (#pwdFromId)".into()))?;
    let opening_tag = &form[..form.find('>').map(|i| i + 1).unwrap_or(form.len())];
    let form_action = ACTION_RE
        .captures(opening_tag)
        .map(|c| decode_entities(c.get(1).unwrap().as_str()))
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "/authserver/login".to_string());
    let pwd_encrypt_salt = extract_input_value(form, "pwdEncryptSalt")
        .ok_or_else(|| CoreError::Parse("CAS 登录页缺少 #pwdEncryptSalt".into()))?;
    let execution = extract_input_value(form, "execution").unwrap_or_default();
    let lt = extract_input_value(form, "lt").unwrap_or_default();
    Ok(ParsedLoginForm {
        form_action,
        pwd_encrypt_salt,
        execution,
        lt,
    })
}

/// Extracts a human-readable reason from a failed CAS response.
pub fn extract_login_error(body: &str, status: u16) -> String {
    let text = html_to_text(body);
    for pattern in [
        "该账号非常用账号或用户名密码有误",
        "用户名或密码有误",
        "用户名或者密码有误",
        "您提供的用户名或者密码有误",
        "密码错误",
        "验证码错误",
        "验证码有误",
        "动态码错误",
        "账号已被锁定",
        "账号已冻结",
        "用户不存在",
        "密码已过期",
    ] {
        if text.contains(pattern) {
            return pattern.to_string();
        }
    }
    if text.contains("验证码") && (text.contains("请输入") || text.contains("滑块")) {
        return "该账号登录需要验证码/滑块验证，请稍后重试".to_string();
    }
    // Some error variants are rendered into a normally-empty tip span.
    static TIP_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"(?is)id="(?:showErrorTip|showWarnTip|formErrorTip)"[^>]*>([^<]{2,})<"#)
            .unwrap()
    });
    if let Some(c) = TIP_RE.captures(body) {
        let msg = c.get(1).unwrap().as_str().trim();
        if !msg.is_empty() {
            return decode_entities(msg);
        }
    }
    format!("用户名或密码错误（HTTP {status}）")
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE: &str = r#"
      <form class="loginFromClass" method="post" id="loginFromId" action="/authserver/login"><input type="hidden" name="username" value=""></form>
      <form class="loginFromClass" method="post" id="pwdFromId" action="/authserver/login">
        <input id="username" name="username" type="text" value="">
        <input id="password" name="passwordText" type="password">
        <input id="saltPassword" name="password" type="hidden">
        <input type="hidden" id="_eventId" name="_eventId" value="submit" />
        <input type="hidden" id="cllt" name="cllt" value="userNameLogin"/>
        <input type="hidden" name="lt" id="lt" value="" />
        <input type="hidden" id="pwdEncryptSalt" value="hvOprWPVnb2dZ4HU" />
        <input type="hidden" id="execution" name="execution" value="e1s1" />
      </form>
    "#;

    #[test]
    fn parses_password_form_despite_duplicate_ids() {
        let form = parse_login_form(SAMPLE).unwrap();
        assert_eq!(form.form_action, "/authserver/login");
        assert_eq!(form.pwd_encrypt_salt, "hvOprWPVnb2dZ4HU");
        assert_eq!(form.execution, "e1s1");
        assert_eq!(form.lt, "");
    }

    #[test]
    fn recognises_real_error_wording() {
        let html = "<html><body><div>该账号非常用账号或用户名密码有误</div></body></html>";
        assert_eq!(extract_login_error(html, 401), "该账号非常用账号或用户名密码有误");
    }
}

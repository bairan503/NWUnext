use crate::{CoreError, NwuClient, Result};
use regex::Regex;
use serde_json::{json, Value};
use std::sync::LazyLock;

pub fn route(id: &str) -> Option<&'static str> {
    Some(match id {
        "grades" => "teach/grade/course/person",
        "alerts" => "alertInfoForStd",
        "thesis" => "thesis/result/student",
        "pre" => "stdPreSelectedCourse",
        "replace" => "courseReplaceStd",
        "makeup" => "makeUpStdSignUp",
        "delay" => "examDelayApply",
        "retake" => "retakeStdApply",
        "credits" => "gradeTransStd",
        "rooms" => "classroom/apply/std-activity",
        "confirm" => "stopStdConfirm",
        "calendar" => "schoolCalendar",
        "courses" => "stdSyllabus",
        _ => return None,
    })
}

fn clean(s: &str) -> String {
    static TAG: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?is)<[^>]*>|&nbsp;?").unwrap());
    TAG.replace_all(s, " ")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&amp;", "&")
}
fn parse(html: &str) -> Value {
    static HIDDEN: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(
            r"(?is)<script\b.*?</script>|<style\b.*?</style>|<!--.*?-->|<select\b.*?</select>",
        )
        .unwrap()
    });
    static ROW: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?is)<tr\b[^>]*>(.*?)</tr>").unwrap());
    static CELL: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?is)<t[dh]\b([^>]*)>(.*?)</t[dh]>").unwrap());
    static SPAN: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"rowspan\s*=\s*["']?(\d+)"#).unwrap());
    static PAGE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"pageInfo\(\s*(\d+),\s*(\d+),\s*(\d+)").unwrap());
    let page = PAGE
        .captures(html)
        .map(|c| [1, 2, 3].map(|i: usize| c[i].parse::<u32>().unwrap_or(0)))
        .unwrap_or_default();
    let body = HIDDEN.replace_all(html, "");
    let mut rows = Vec::new();
    let mut spans = std::collections::BTreeMap::<usize, (usize, String)>::new();
    for tr in ROW.captures_iter(&body) {
        let mut row = Vec::new();
        let mut pending = spans.clone();
        spans.clear();
        let mut cells = CELL.captures_iter(&tr[1]);
        loop {
            let col = row.len();
            let (n, t) = if let Some(v) = pending.remove(&col) {
                v
            } else if let Some(c) = cells.next() {
                let mut t = clean(&c[2]);
                let a = c[1].to_lowercase();
                if !t.is_empty() {
                    if a.contains("#fef1c5") {
                        t.push_str(" 假")
                    } else if a.contains("#ffd460") {
                        t.push_str(" 今日")
                    }
                }
                (
                    SPAN.captures(&a)
                        .and_then(|s| s[1].parse().ok())
                        .unwrap_or(1),
                    t,
                )
            } else {
                break;
            };
            if n > 1 {
                spans.insert(col, (n - 1, t.clone()));
            }
            row.push(t);
        }
        if row.iter().any(|x| !x.is_empty()) {
            rows.push(row)
        }
    }
    let note = if rows.is_empty() {
        clean(&body).chars().take(280).collect::<String>()
    } else {
        String::new()
    };
    json!({"rows":rows,"note":note,"page":page})
}

impl NwuClient {
    // Only used inside the native process for the short-lived school form window.
    pub fn form_session(&self) -> Vec<(String, String, String)> {
        self.saved_session()
            .iter()
            .map(|c| {
                (
                    c.name().into(),
                    c.value().into(),
                    c.path().unwrap_or("/").into(),
                )
            })
            .collect()
    }
    pub async fn campus(&self, p: &Value) -> Result<Value> {
        let key = p["key"].as_str().unwrap_or("");
        let route = route(key).ok_or_else(|| CoreError::Other("未知教务服务".into()))?;
        let base = format!("/eams/{route}");
        let sem = p["semester"].as_u64().unwrap_or_default();
        let page = p["page"].as_u64().unwrap_or(1).clamp(1, 10000);
        let html = match key {
            "grades" | "confirm" => {
                self.get_eams(&format!(
                    "{base}!search.action?semesterId={sem}&projectType="
                ))
                .await?
            }
            "calendar" => {
                self.get_eams(&format!("{base}!search.action?semester.id={sem}"))
                    .await?
            }
            "courses" => {
                self.post_eams_form(
                    &format!("{base}!search.action"),
                    &[
                        ("lesson.project.id", "1".into()),
                        ("lesson.semester.id", sem.to_string()),
                        (
                            "lesson.course.name",
                            p["course"].as_str().unwrap_or("").into(),
                        ),
                        ("teacher.name", p["teacher"].as_str().unwrap_or("").into()),
                        ("lesson.no", p["number"].as_str().unwrap_or("").into()),
                        ("pageNo", page.to_string()),
                        ("pageSize", "20".into()),
                    ],
                )
                .await?
            }
            "pre" | "delay" => {
                self.post_eams_form(
                    &format!("{base}.action"),
                    &[("project.id", "1".into()), ("semester.id", sem.to_string())],
                )
                .await?;
                let action = if key == "pre" { "search" } else { "examTable" };
                self.get_eams(&format!("{base}!{action}.action")).await?
            }
            "replace" => {
                self.get_eams(&format!("{base}.action")).await?;
                self.get_eams(&format!("{base}!noGradeCourseListInplan.action"))
                    .await?
            }
            "alerts" | "rooms" | "credits" => {
                self.get_eams(&format!("{base}!search.action?pageNo={page}&pageSize=20"))
                    .await?
            }
            _ => self.get_eams(&format!("{base}.action")).await?,
        };
        let mut data = parse(&html);
        if key == "retake" && html.contains("暂未开放重修报名") {
            data["note"] = json!("当前暂未开放重修报名");
        }
        Ok(data)
    }
}

pub fn preferences(p: Option<&Value>) -> Result<Value> {
    let path = crate::credentials::store_path().with_file_name("appearance.json");
    if let Some(v) = p {
        let data = json!({"accent":v["accent"].as_u64().unwrap_or(0).min(5),"mode":v["mode"].as_u64().unwrap_or(0).min(2),"wall":v["wall"].as_u64().unwrap_or(0).min(10)});
        let tmp = path.with_extension(format!("{}.tmp", rand::random::<u64>()));
        std::fs::create_dir_all(path.parent().unwrap())
            .and_then(|_| std::fs::write(&tmp, data.to_string()))
            .and_then(|_| std::fs::rename(tmp, path))
            .map_err(|e| CoreError::Other(e.to_string()))?;
        return Ok(data);
    }
    Ok(std::fs::read(path)
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or(json!({})))
}

pub const REPO: &str = match option_env!("NWU_REPOSITORY") {
    Some(s) => s,
    None => "bairan503/NWUnext",
};
pub async fn update() -> Result<Value> {
    let http = reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .user_agent("NWUnext")
        .timeout(std::time::Duration::from_secs(9))
        .build()?;
    let root = format!("https://github.com/{REPO}/releases");
    if let Ok(response) = http.get(format!("{root}/latest")).send().await {
        if response.status().is_redirection() {
            if let Some(tag) = response
                .headers()
                .get(reqwest::header::LOCATION)
                .and_then(|h| h.to_str().ok())
                .and_then(|s| s.strip_prefix(&format!("{root}/tag/")))
            {
                return Ok(json!({"tag":tag,"current":env!("CARGO_PKG_VERSION")}));
            }
        }
    }
    let resp = http
        .get(format!(
            "https://api.github.com/repos/{REPO}/releases/latest"
        ))
        .send()
        .await?;
    if matches!(resp.status().as_u16(), 403 | 429) {
        return Err(CoreError::Other(
            "GitHub 暂时限制了查询，请稍后重试或打开发布页".into(),
        ));
    }
    if resp.status().as_u16() == 404 {
        return Err(CoreError::Other("尚未找到公开的稳定版本".into()));
    }
    let v: Value = serde_json::from_str(&resp.error_for_status()?.text().await?)
        .map_err(|_| CoreError::Other("版本信息解析失败".into()))?;
    Ok(json!({"tag":v["tag_name"],"current":env!("CARGO_PKG_VERSION")}))
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn local_replay() {
        let Ok(file) = std::env::var("CAMPUS_TABLES") else {
            return;
        };
        let pages: Vec<String> = serde_json::from_slice(&std::fs::read(file).unwrap()).unwrap();
        let counts: Vec<_> = pages
            .iter()
            .map(|s| parse(s)["rows"].as_array().unwrap().len())
            .collect();
        println!("replay rows: {counts:?}");
        assert_eq!(counts.len(), 13);
        assert!(counts[0] > 1 && counts[3] > 1 && counts[5] > 15 && counts[6] > 0);
    }
    #[test]
    fn calendar() {
        let v=parse("<script>secret</script><tr><td rowspan='2'>九月</td><td>1</td></tr><tr><td bgcolor='#FEF1C5'>2</td></tr>");
        assert_eq!(v["rows"][1], json!(["九月", "2 假"]));
        assert!(!v.to_string().contains("secret"));
    }
    #[test]
    fn closed() {
        assert_eq!(
            parse("<style>x</style>缓考申请未开放！")["note"],
            "缓考申请未开放！"
        );
        assert!(route("../").is_none());
    }
}

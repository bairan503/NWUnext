//! Course-selection page parsing and enrolment helpers.
//!
//! The EAMS selection page embeds its data as JavaScript object literals
//! (`var takedLessonsStr = [...]`, `var lessonJSONs = [...]`,
//! `window.lessonId2Counts = {...}`). We parse those literals with a JSON5
//! parser, which accepts the unquoted keys and trailing commas found there,
//! without executing any JavaScript.

use crate::auth::EAMS_BASE;
use crate::client::NwuClient;
use crate::error::{CoreError, Result};
use crate::models::*;
use regex::Regex;
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::sync::LazyLock;

fn str_field(v: &Value, key: &str) -> String {
    match v.get(key) {
        Some(Value::String(s)) => s.clone(),
        Some(Value::Number(n)) => n.to_string(),
        Some(Value::Bool(b)) => b.to_string(),
        _ => String::new(),
    }
}

fn i64_field(v: &Value, key: &str) -> i64 {
    match v.get(key) {
        Some(Value::Number(n)) => n.as_i64().unwrap_or(0),
        Some(Value::String(s)) => s.parse::<i64>().unwrap_or(0),
        _ => 0,
    }
}

fn u32_field(v: &Value, key: &str) -> u32 {
    i64_field(v, key).max(0) as u32
}

fn f64_field(v: &Value, key: &str) -> f64 {
    match v.get(key) {
        Some(Value::Number(n)) => n.as_f64().unwrap_or(0.0),
        Some(Value::String(s)) => s.parse::<f64>().unwrap_or(0.0),
        _ => 0.0,
    }
}

fn parse_arrange_info(v: &Value) -> Vec<ArrangeInfo> {
    let Some(arr) = v.get("arrangeInfo").and_then(|x| x.as_array()) else {
        return Vec::new();
    };
    arr.iter()
        .map(|a| ArrangeInfo {
            week_day: u32_field(a, "weekDay"),
            start_unit: u32_field(a, "startUnit"),
            end_unit: u32_field(a, "endUnit"),
            week_state_digest: str_field(a, "weekStateDigest"),
            rooms: match a.get("rooms") {
                Some(Value::Array(list)) => list
                    .iter()
                    .map(|r| match r {
                        Value::String(s) => s.clone(),
                        other => other.to_string(),
                    })
                    .collect::<Vec<_>>()
                    .join(", "),
                Some(Value::String(s)) => s.clone(),
                _ => String::new(),
            },
        })
        .collect()
}

fn parse_lesson(v: &Value) -> ElectableCourse {
    ElectableCourse {
        id: i64_field(v, "id"),
        no: str_field(v, "no"),
        name: str_field(v, "name"),
        code: str_field(v, "code"),
        credits: f64_field(v, "credits"),
        course_type_id: i64_field(v, "courseTypeId"),
        course_type_name: str_field(v, "courseTypeName"),
        teachers: str_field(v, "teachers"),
        campus_name: str_field(v, "campusName"),
        start_week: u32_field(v, "startWeek"),
        end_week: u32_field(v, "endWeek"),
        week_hour: f64_field(v, "weekHour"),
        period: f64_field(v, "period"),
        withdrawable: v.get("withdrawable").and_then(|x| x.as_bool()).unwrap_or(false),
        remark: str_field(v, "remark"),
        arrange_info: parse_arrange_info(v),
        current_count: None,
        limit_count: None,
        min_count: None,
        electable_type: None,
        elected: None,
        pre_elected: None,
        newly_elected: None,
    }
}

fn parse_js_array(text: &str) -> Vec<Value> {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    match json5::from_str::<Value>(trimmed) {
        Ok(Value::Array(items)) => items,
        _ => Vec::new(),
    }
}

fn parse_lessons_from_script(html: &str, var_name: &str) -> Vec<Value> {
    let re = Regex::new(&format!(r"(?s)var\s+{var_name}\s*=\s*([\s\S]*?)\];")).unwrap();
    let Some(cap) = re.captures(html) else {
        return Vec::new();
    };
    let body = cap.get(1).unwrap().as_str();
    let mut candidate = body.trim().to_string();
    candidate.push(']');
    parse_js_array(&candidate)
}

// ==================== 选课信息页 ====================

pub fn parse_course_selection_info_html(html: &str) -> Option<CourseSelectionInfo> {
    let strip = |s: &str| -> String {
        let no_tags = Regex::new(r"(?s)<[^>]+>").unwrap().replace_all(s, "");
        crate::auth::decode_entities(&no_tags)
            .replace("&nbsp;", " ")
            .trim()
            .to_string()
    };
    let mut title = String::new();
    if let Some(c) = Regex::new(r"(?is)<h2[^>]*>([\s\S]*?)</h2>").unwrap().captures(html) {
        title = strip(c.get(1).unwrap().as_str());
    }
    // Text with tags removed but line-ish whitespace preserved. This avoids the
    // previous bug where "已选:<span>20</span>" and "<br>" separated items broke
    // naive regexes.
    let plain = strip(&html.replace("</p>", "\n").replace("</div>", "\n"));
    let flat = Regex::new(r"\s+").unwrap().replace_all(&plain, " ").to_string();
    let dt = r"(\d{4}[-/年]\d{1,2}[-/月]\d{1,2}[日]?\s*\d{1,2}:\d{2}(?::\d{2})?)";
    let range_for = |label: &str| -> (String, String) {
        let re = Regex::new(&format!(
            r"{}\s*[:：]\s*{}\s*[-–—~至]\s*{}",
            label, dt, dt
        ))
        .unwrap();
        match re.captures(&flat) {
            Some(c) => (
                c.get(1).unwrap().as_str().trim().to_string(),
                c.get(2).unwrap().as_str().trim().to_string(),
            ),
            None => (String::new(), String::new()),
        }
    };
    let (open_time, close_time) = range_for("选课开放时间");
    let (withdraw_open_time, withdraw_close_time) = range_for("退课开放时间");
    let mut open_time = open_time;
    let mut close_time = close_time;
    let mut withdraw_open_time = withdraw_open_time;
    let mut withdraw_close_time = withdraw_close_time;
    if open_time.is_empty() || close_time.is_empty() {
        // Fallback for older notice templates that print two separate
        // timestamps. Only use it when the labelled ranges were not present,
        // so the leading "开放于 …" line cannot shift the indices.
        let time_re = Regex::new(dt).unwrap();
        let times: Vec<String> = time_re
            .captures_iter(&flat)
            .map(|c| c.get(1).unwrap().as_str().trim().to_string())
            .collect();
        if !times.is_empty() {
            let mut unique: Vec<String> = Vec::new();
            for t in times {
                if !unique.contains(&t) {
                    unique.push(t);
                }
            }
            if unique.len() >= 4 {
                if open_time.is_empty() && close_time.is_empty() {
                    open_time = unique[0].clone();
                    close_time = unique[1].clone();
                }
                if withdraw_open_time.is_empty() && withdraw_close_time.is_empty() {
                    withdraw_open_time = unique[2].clone();
                    withdraw_close_time = unique[3].clone();
                }
            }
        }
    }
    let mut restrictions = Vec::new();
    if let Some(c) = Regex::new(r"(?is)选课限制[\s\S]*?<div[^>]*>([\s\S]*?)</div>")
        .unwrap()
        .captures(html)
    {
        let raw = c.get(1).unwrap().as_str();
        let with_breaks = Regex::new(r"(?is)<br\s*/?>|</p>|</li>|</div>")
            .unwrap()
            .replace_all(raw, "\n");
        let items = strip(&with_breaks);
        for item in items.split(|ch: char| {
            ch == '\n' || ch == ';' || ch == '；' || ch == ',' || ch == '，'
        }) {
            let s = item.split_whitespace().collect::<Vec<_>>().join(" ");
            let s = s.trim_matches(|ch: char| ch.is_whitespace() || ",，;；、".contains(ch));
            if !s.is_empty() && s.chars().any(|ch| ch.is_alphanumeric()) {
                restrictions.push(s.to_string());
            }
        }
    }
    let mut profile_id = String::new();
    let mut profile_url = String::new();
    // The notice page mixes attribute quoting styles (the 2026-12-23 notice
    // uses single quotes: href='/eams/stdElectCourse!defaultPage.action?...'),
    // so accept both single and double quotes.
    if let Some(c) = Regex::new(
        r#"(?is)href\s*=\s*["']([^"']*stdElectCourse!defaultPage\.action[^"']*)["']"#,
    )
    .unwrap()
    .captures(html)
    {
        let url = crate::auth::decode_entities(c.get(1).unwrap().as_str());
        if url.starts_with("http") {
            profile_url = url.clone();
        } else if url.starts_with('/') {
            profile_url = format!("{EAMS_BASE}{url}");
        } else {
            profile_url = format!("{EAMS_BASE}/eams/{url}");
        }
        if let Some(idc) = Regex::new(r"electionProfile\.id=(\d+)").unwrap().captures(&url) {
            profile_id = idc.get(1).unwrap().as_str().to_string();
        }
    }
    Some(CourseSelectionInfo {
        title,
        open_time,
        close_time,
        withdraw_open_time,
        withdraw_close_time,
        restrictions,
        profile_id,
        profile_url,
    })
}

// ==================== 选课数据 ====================

#[derive(Debug, serde::Serialize)]
pub(crate) struct CountInfo {
    sc: i64,
    lc: i64,
    mc: String,
}

fn parse_count_map(count_html: &str) -> HashMap<String, CountInfo> {
    let mut map = HashMap::new();
    if count_html.is_empty() {
        return map;
    }
    // Strip block comments, then isolate the object literal after the assignment.
    let cleaned = Regex::new(r"(?s)/\*.*?\*/").unwrap().replace_all(count_html, "");
    let assign_re = Regex::new(r"window\.lessonId2Counts\s*=\s*").unwrap();
    let Some(idx) = assign_re.find(&cleaned) else {
        return map;
    };
    let Some((literal, _)) = cleaned[idx.end()..].rsplit_once('}') else {
        return map;
    };
    let Ok(Value::Object(obj)) = json5::from_str::<Value>(&format!("{literal}}}")) else {
        return map;
    };
    for (id, v) in obj {
        // A missing, negative or malformed number is never evidence of a vacancy.
        let number = |key: &str| {
            let field = v.get(key)?;
            field.as_i64().or_else(|| field.as_str()?.trim().parse::<i64>().ok())
        };
        let (Some(sc), Some(lc)) = (number("sc"), number("lc")) else { continue };
        if sc < 0 || lc < 0 { continue; }
        map.insert(
            id,
            CountInfo {
                sc,
                lc,
                mc: str_field(&v, "mc"),
            },
        );
    }
    map
}

pub(crate) async fn fetch_course_selection_data(
    client: &NwuClient,
    profile_url: &str,
) -> Result<CourseSelectionData> {
    *client.selection_context.lock().unwrap() = None;
    let page_html = client.selection_http_get(profile_url).await?;
    if !page_html.contains("electableIds") && !page_html.contains("electedIds") {
        return Err(CoreError::Parse(parse_operation(200, None, &page_html, true).message));
    }
    if page_html.contains("authserver/login") && page_html.contains("统一身份认证") {
        return Err(CoreError::LoginExpired);
    }

    let credit_plain = crate::auth::decode_entities(
        &Regex::new(r"(?s)<[^>]+>")
            .unwrap()
            .replace_all(&page_html, ""),
    )
    .replace("&nbsp;", " ");
    let (mut credit_limit, mut credits_elected) = (0.0f64, 0.0f64);
    if let Some(c) = Regex::new(
        r"本学期学分上限\s*[：:]\s*([\d.]+)\s*[\(（]\s*已选\s*[：:]\s*([\d.]+)\s*[\)）]",
    )
    .unwrap()
    .captures(&credit_plain)
    {
        credit_limit = c.get(1).unwrap().as_str().parse().unwrap_or(0.0);
        credits_elected = c.get(2).unwrap().as_str().parse().unwrap_or(0.0);
    }

    let mut profile_id = Regex::new(r"electionProfile\.id=(\d+)")
        .unwrap()
        .captures(profile_url)
        .map(|c| c.get(1).unwrap().as_str().to_string())
        .unwrap_or_default();

    let mut electable_ids: HashMap<String, String> = HashMap::new();
    let electable_re =
        Regex::new(r#"electableIds\["l(\d+)"\]\s*=\s*"([^"]*)""#).unwrap();
    for c in electable_re.captures_iter(&page_html) {
        electable_ids.insert(
            c.get(1).unwrap().as_str().to_string(),
            c.get(2).unwrap().as_str().to_string(),
        );
    }
    let mut elected_ids: HashSet<String> = HashSet::new();
    let elected_re = Regex::new(r#"electedIds\["l(\d+)"\]"#).unwrap();
    for c in elected_re.captures_iter(&page_html) {
        elected_ids.insert(c.get(1).unwrap().as_str().to_string());
    }
    let mut pre_elect_ids: Vec<String> = Vec::new();
    let mut pre_elect_set: HashSet<String> = HashSet::new();
    let pre_re = Regex::new(r#"preElectIds\["l(\d+)"\]"#).unwrap();
    for c in pre_re.captures_iter(&page_html) {
        let id = c.get(1).unwrap().as_str().to_string();
        if pre_elect_set.insert(id.clone()) {
            pre_elect_ids.push(id);
        }
    }
    let pre_flag = pre_election_flag(&page_html);
    let is_pre_elect = pre_flag.unwrap_or(!pre_elect_set.is_empty());

    // Selected courses from `takedLessonsStr`.
    let mut selected_courses: Vec<ElectableCourse> = parse_lessons_from_script(&page_html, "takedLessonsStr")
        .iter()
        .map(parse_lesson)
        .collect();

    // Categories from the electable-group table.
    let mut categories: Vec<CourseCategory> = Vec::new();
    let table_re = Regex::new(r#"(?is)id="electGroupResultsTable"[\s\S]*?</table>"#).unwrap();
    if let Some(table) = table_re.find(&page_html) {
        let table_html = table.as_str();
        let tr_re = Regex::new(r"(?is)<tr[^>]*>([\s\S]*?)</tr>").unwrap();
        let td_re = Regex::new(r"(?is)<td[^>]*>([\s\S]*?)</td>").unwrap();
        let attr_re = |name: &str| Regex::new(&format!(r#"(?is){name}="([^"]*)""#)).unwrap();
        let parent_re = attr_re("parentNode");
        let level_re = attr_re("nodeLevel");
        let type_re = Regex::new(r#"(?is)courseTypeId[=:]"?(\d+)"#).unwrap();
        let name_input_re =
            Regex::new(r#"(?is)name="courseTypeNames[^"]*"[^>]*value="([^"]*)""#).unwrap();
        let select_re = Regex::new(r"(?is)<select[^>]*>([\s\S]*?)</select>").unwrap();
        let option_re = Regex::new(r#"(?is)<option[^>]*value="([^"]*)"[^>]*>([\s\S]*?)</option>"#).unwrap();

        for tr in tr_re.captures_iter(table_html) {
            let row = tr.get(1).unwrap().as_str();
            let parent_node = parent_re
                .captures(row)
                .map(|c| c.get(1).unwrap().as_str().to_string())
                .unwrap_or_default();
            let level = level_re
                .captures(row)
                .and_then(|c| c.get(1).unwrap().as_str().parse::<i32>().ok())
                .unwrap_or(0);
            let type_id = type_re
                .captures(row)
                .map(|c| c.get(1).unwrap().as_str().to_string())
                .unwrap_or_default();
            let mut courses: Vec<CourseOption> = Vec::new();
            if let Some(sel) = select_re.captures(row) {
                for opt in option_re.captures_iter(sel.get(1).unwrap().as_str()) {
                    let code = crate::auth::decode_entities(opt.get(1).unwrap().as_str()).trim().to_string();
                    let name = Regex::new(r"(?s)<[^>]+>")
                        .unwrap()
                        .replace_all(opt.get(2).unwrap().as_str(), "")
                        .trim()
                        .to_string();
                    if !code.is_empty() {
                        courses.push(CourseOption { code, name });
                    }
                }
            }
            let mut cat_name = name_input_re
                .captures(row)
                .map(|c| c.get(1).unwrap().as_str().to_string())
                .unwrap_or_default();
            if cat_name.is_empty() {
                if let Some(first_cell) = td_re.captures(row) {
                    cat_name = Regex::new(r"(?s)<[^>]+>")
                        .unwrap()
                        .replace_all(first_cell.get(1).unwrap().as_str(), "")
                        .replace("&nbsp;", " ")
                        .trim()
                        .to_string();
                }
            }
            if !type_id.is_empty() || !cat_name.is_empty() {
                categories.push(CourseCategory {
                    id: type_id,
                    name: cat_name,
                    parent_node,
                    level,
                    courses,
                });
            }
        }
    }

    // Course data (`data.action`).
    if profile_id.is_empty() {
        return Err(CoreError::Parse("无法从选课页面地址获取 profileId".into()));
    }
    let data_path = format!("/eams/stdElectCourse!data.action?profileId={profile_id}");
    let data_html = client.selection_http_get(&data_path).await?;
    let lessons = parse_lessons_from_script(&data_html, "lessonJSONs");
    if lessons.is_empty() && !data_html.contains("lessonJSONs") {
        return Err(CoreError::Parse("教务系统未返回教学班，请稍后刷新".into()));
    }

    // Seat counts (`queryStdCount` script).
    let mut count_map: HashMap<String, CountInfo> = HashMap::new();
    let qr_match = seat_feed(&page_html, &profile_id);
    let query_std_count_url = qr_match.clone().unwrap_or_default();
    if let Some(url) = &qr_match {
        if let Ok((status, _, count_html)) = client.selection_request(&profile_id, None, url).await {
            if status == 200 {
                count_map = parse_count_map(&count_html);
            }
        }
    }

    // Merge lessonJSONs + electableIds + electedIds + preElectIds + counts.
    let mut electable_courses: Vec<ElectableCourse> = Vec::new();
    for lesson in &lessons {
        let mut course = parse_lesson(lesson);
        let id_str = course.id.to_string();
        if let Some(count) = count_map.get(&id_str) {
            course.current_count = Some(count.sc);
            course.limit_count = Some(count.lc);
            course.min_count = Some(count.mc.clone());
        }
        course.electable_type = electable_ids.get(&id_str).cloned();
        if elected_ids.contains(&id_str) {
            course.elected = Some(true);
        }
        if pre_elect_set.contains(&id_str) {
            course.pre_elected = Some(true);
        }
        electable_courses.push(course);
    }

    // Add newly elected / pre-elected lessons not present in takedLessonsStr.
    let mut existing_ids: HashSet<String> = selected_courses.iter().map(|c| c.id.to_string()).collect();
    let mut all_elected: HashSet<String> = elected_ids.clone();
    all_elected.extend(pre_elect_set.iter().cloned());
    for lesson in &lessons {
        let mut course = parse_lesson(lesson);
        let id_str = course.id.to_string();
        if all_elected.contains(&id_str) && !existing_ids.contains(&id_str) {
            course.pre_elected = if pre_elect_set.contains(&id_str) { Some(true) } else { None };
            course.newly_elected = if elected_ids.contains(&id_str) { Some(true) } else { None };
            selected_courses.push(course);
            existing_ids.insert(id_str);
        }
    }
    for course in selected_courses.iter_mut() {
        let id_str = course.id.to_string();
        if pre_elect_set.contains(&id_str) {
            course.pre_elected = Some(true);
        }
        if elected_ids.contains(&id_str) {
            course.elected = Some(true);
        }
    }
    // Keep profileId even if missing from the profile URL (older pages embed it).
    if profile_id.is_empty() {
        profile_id = Regex::new(r#"electionProfile\.id[=:]"?(\d+)"#)
            .unwrap()
            .captures(&page_html)
            .map(|c| c.get(1).unwrap().as_str().to_string())
            .unwrap_or_default();
    }

    let can_watch = pre_flag == Some(false) && !query_std_count_url.is_empty()
        && !profile_id.is_empty() && profile_id.bytes().all(|b| b.is_ascii_digit());
    let eligible = electable_courses.iter()
        .filter(|c| c.electable_type.as_deref() == Some("self") && c.id > 0
            && !existing_ids.contains(&c.id.to_string()) && c.pre_elected != Some(true))
        .map(|c| c.id).collect();
    *client.selection_context.lock().unwrap() = Some(SelectionContext {
        profile_id: profile_id.clone(),
        counts_path: query_std_count_url.clone(),
        eligible,
        available: HashSet::new(),
        can_watch,
    });
    Ok(CourseSelectionData {
        credit_limit,
        credits_elected,
        selected_courses,
        electable_courses,
        categories,
        profile_id,
        query_std_count_url,
        pre_elect_ids,
        is_pre_elect,
        can_watch,
    })
}

// ==================== 选课 / 退课 ====================

// The page supplies the count URL (which includes the actual project and
// semester). Never accept an arbitrary polling destination from the UI.
fn pre_election_flag(page_html: &str) -> Option<bool> {
    // The template always declares `var preElectIds = {};` and always contains
    // the legend word "预选课程", so substring checks misclassified ordinary
    // rounds as pre-election. The real flag is the 15th argument passed to
    // initStdElectCourseDefaultPage (right after the limitCheck object), e.g.
    // `{checkMax:false,checkMin:false}, true, false, courseTypeMap`.
    Regex::new(
        r"(?s)checkMin\s*:[^}]*\}\s*,\s*(true|false)\s*,\s*(?:true|false)\s*,\s*courseTypeMap",
    )
    .unwrap()
    .captures(page_html)
    .map(|c| c.get(1).unwrap().as_str() == "true")
}

fn seat_feed(page_html: &str, profile_id: &str) -> Option<String> {
    Regex::new(r#"(?:global\.qrScriptSrc\s*=\s*|\bsrc\s*=\s*)["']([^"']*stdElectCourse!queryStdCount\.action\?[^"']*)["']"#)
        .unwrap()
        .captures(page_html)
        .map(|c| crate::auth::decode_entities(c.get(1).unwrap().as_str()))
        .and_then(|url| counts_path(&url, profile_id))
}

fn counts_path(raw: &str, profile: &str) -> Option<String> {
    let base = reqwest::Url::parse(&format!("{EAMS_BASE}/eams/")).ok()?;
    let url = base.join(raw).ok()?;
    if url.origin() != base.origin() || url.path() != "/eams/stdElectCourse!queryStdCount.action" {
        return None;
    }
    let ids: Vec<_> = url.query_pairs().filter(|(k, _)| k == "profileId")
        .map(|(_, v)| v.into_owned()).collect();
    if ids.len() != 1 || ids[0] != profile { return None; }
    Some(url.to_string())
}

pub(crate) struct SelectionContext {
    profile_id: String,
    counts_path: String,
    eligible: HashSet<i64>,
    available: HashSet<i64>,
    can_watch: bool,
}

impl SelectionContext {
    fn check(&self, profile_id: &str, ids: &[i64]) -> Result<String> {
        if !self.can_watch || self.profile_id != profile_id {
            return Err(CoreError::Other("选课批次已变更或不在正选阶段，请重新进入选课".into()));
        }
        if ids.is_empty() || ids.iter().any(|id| !self.eligible.contains(id)) {
            return Err(CoreError::Other("教学班已选或不可选，请刷新选课页面".into()));
        }
        Ok(self.counts_path.clone())
    }
}

pub(crate) async fn watch_elect(client: &NwuClient, profile_id: &str, lesson_id: i64) -> Result<CourseOperationResult> {
    {
        let mut context = client.selection_context.lock().unwrap();
        let ctx = context.as_mut().ok_or_else(|| CoreError::Other("请先进入正选批次".into()))?;
        ctx.check(profile_id, &[lesson_id])?;
        if !ctx.available.remove(&lesson_id) {
            return Ok(operation_result("full", "尚未确认余量，等待下次查询", None));
        }
    }
    let mut result = client.elect_course(profile_id, lesson_id).await;
    // Never repeat an uncertain POST. A read-only check can establish success.
    if result.status == "unknown" && result.retry_after.is_none() {
        let path = format!("/eams/stdElectCourse!defaultPage.action?electionProfile.id={profile_id}");
        match client.selection_http_get(&path).await {
            Ok(html) => {
                let elected = Regex::new(&format!(r#"electedIds\[\s*["']l{lesson_id}["']\s*\]\s*=\s*true\b"#)).unwrap();
                if elected.is_match(&html) {
                    result = operation_result("ok", "已核实选课成功", None);
                }
            }
            Err(CoreError::LoginExpired) => return Err(CoreError::LoginExpired),
            Err(_) => {}
        }
    }
    if result.success || !matches!(result.status.as_str(), "full" | "limited") {
        if let Some(ctx) = client.selection_context.lock().unwrap().as_mut() {
            ctx.eligible.remove(&lesson_id);
        }
    }
    Ok(result)
}

#[derive(serde::Serialize)]
#[serde(untagged)]
pub(crate) enum WatchResponse {
    Counts { counts: HashMap<String, CountInfo> },
    Error(CourseOperationResult),
}

pub(crate) async fn watch_counts(client: &NwuClient, profile_id: &str, ids: &[i64]) -> Result<WatchResponse> {
    let path = {
        let mut context = client.selection_context.lock().unwrap();
        let ctx = context.as_mut().ok_or_else(|| CoreError::Other("请先进入正选批次".into()))?;
        ctx.available.clear();
        ctx.check(profile_id, ids)?
    };
    let (code, retry, text) = client.selection_request(profile_id, None, &path).await?;
    if code == 200 {
        let mut counts = parse_count_map(&text);
        if !counts.is_empty() {
            let mut context = client.selection_context.lock().unwrap();
            let ctx = context.as_mut().ok_or_else(|| CoreError::Other("选课批次已变更".into()))?;
            ctx.check(profile_id, ids)?;
            counts.retain(|id, row| {
                let Ok(id) = id.parse::<i64>() else { return false; };
                if !ids.contains(&id) { return false; }
                if row.sc < row.lc {
                    ctx.available.insert(id);
                }
                true
            });
            return Ok(WatchResponse::Counts { counts });
        }
    }
    let mut result = parse_operation(code, retry, &text, true);
    if result.success || result.status == "unknown" {
        result = operation_result("unknown", "教务系统未返回有效人数", None);
    }
    Ok(WatchResponse::Error(result))
}

fn operation_result(status: &str, message: &str, retry_after: Option<u64>) -> CourseOperationResult {
    CourseOperationResult {
        success: status == "ok",
        message: message.chars().take(140).collect(),
        status: status.into(),
        retry_after,
        acc: None,
    }
}

fn visible_result(raw: &str) -> String {
    static BODY: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?is)<body\b[^>]*>").unwrap());
    static HIDDEN: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(?is)<!--.*?-->|<(?:script|style|head)\b[^>]*>.*?(?:</(?:script|style|head)\s*>|\z)").unwrap()
    });
    static MESSAGE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"(?is)<(?:div|font|span|p|li)\b[^>]*(?:color\s*[:=]\s*['"]?\s*(?:red|green|#f00|#ff0000)|class\s*=\s*['"][^'"]*(?:error|message|alert|success))[^>]*>(.*?)</(?:div|font|span|p|li)>"#).unwrap()
    });
    let body = BODY.find(raw).map_or(raw, |m| &raw[m.end()..]);
    let clean = HIDDEN.replace_all(body, " ");
    let fragment = MESSAGE.captures(&clean).and_then(|c| c.get(1)).map_or(clean.as_ref(), |m| m.as_str());
    let plain = crate::auth::html_to_text(fragment);
    if plain.is_empty() {
        static ALERT: LazyLock<Regex> = LazyLock::new(|| {
            Regex::new(r#"(?i)\balert\s*\(\s*["']([^"'<>\\\r\n]{1,120})["']\s*\)"#).unwrap()
        });
        if let Some(c) = ALERT.captures(raw) {
            let msg = &c[1];
            if ["过快", "频繁", "请稍后", "已满", "失败", "请重新登录", "暂时不可用"]
                .iter().any(|p| msg.contains(p)) {
                return msg.to_string();
            }
        }
    }
    if ["window.", "jQuery(", "function(", "function (", "var App", "document.", "location.href", "<script", "$BG_LANG"]
        .iter().any(|s| plain.contains(s)) {
        return String::new();
    }
    plain.chars().take(300).collect()
}

fn parse_operation(code: u16, retry: Option<u64>, raw: &str, elect: bool) -> CourseOperationResult {
    let action = if elect { "选课" } else { "退课" };
    let json = serde_json::from_str::<Value>(raw.trim().trim_start_matches('\u{feff}')).ok();
    let message = match &json {
        Some(v) => ["error", "errorMessage", "message", "msg"].iter()
            .find_map(|k| v.get(k)?.as_str().filter(|s| !s.is_empty()))
            .or_else(|| v.as_str()).map(visible_result).unwrap_or_default(),
        None => visible_result(raw),
    };
    let compact = message.split_whitespace().collect::<String>();
    let contains = |patterns: &[&str]| patterns.iter().any(|p| compact.contains(p));
    if code == 401 || (raw.contains("authserver/login") && raw.contains("统一身份认证"))
        || contains(&["登录已过期", "请重新登录", "请先登录", "会话已过期", "会话失效"]) {
        return operation_result("expired", "登录已过期，请重新登录", None);
    }
    if code == 429 || contains(&["过快", "太快", "频繁", "过于频密", "重复点击", "请求过多", "操作太频", "访问过多"]) {
        return operation_result("limited", "教务系统提示操作过快，请稍后再试", retry);
    }
    if contains(&["未到选课时间", "不在选课时间", "选课已结束", "选课时间已过", "选课已经结束", "选课时间已结束", "批次已关闭", "选课尚未开始"]) {
        return operation_result("closed", "当前选课批次未开放或已结束", None);
    }
    if contains(&["暂时不可用", "暂停服务", "系统维护", "验证码", "访问受限", "禁止访问"]) || code == 403 {
        return operation_result("unavailable", "教务系统暂时不可用，请稍后手动刷新", retry);
    }
    if !(200..300).contains(&code) {
        return operation_result("unknown", &format!("教务系统响应异常（HTTP {code}），请核对已选列表"), retry);
    }
    if elect && contains(&["人数已满", "人数已达上限", "人数已到上限", "人数超过上限", "名额已满", "课已满", "容量已满", "无剩余名额", "已无余量"]) {
        return operation_result("full", "名额已满", None);
    }
    let denied = json.as_ref().is_some_and(|v| v["success"] == false || v["ok"] == false
        || v["error"].is_string() && !v["error"].as_str().unwrap_or_default().is_empty())
        || contains(&["失败", "冲突", "不允许", "不能", "不符合", "不可", "不满足", "超过", "未成功", "请勿", "已选过", "重复选课", "无法", "未选课成功"]);
    if !denied {
        let success = if elect {
            contains(&["选课成功", "预选成功", "选课操作成功", "选课已成功"])
                && !contains(&["退选课成功", "取消选课成功"])
        } else {
            contains(&["退课成功", "退选成功", "退课操作成功", "退课已成功"])
        };
        let acc = json.as_ref().and_then(|v| v.get("acc"))
            .and_then(|v| v.as_i64().or_else(|| v.as_str()?.parse().ok()))
            .filter(|&v| v >= 0);
        if success || (acc.is_some() && message.is_empty()) {
            let mut result = operation_result("ok", &format!("{action}成功"), None);
            result.acc = acc;
            return result;
        }
    }
    if denied && message.is_empty() {
        return operation_result("failed", &format!("教务系统拒绝了本次{action}申请"), None);
    }
    if !message.is_empty() && (denied || contains(&["限制", "学分", "不在", "重修", "先修", "未通过", "请选择", "不具备", "请先", "已选", "已修", "条件"])) {
        return operation_result("failed", &message, None);
    }
    operation_result("unknown", &format!("{action}结果待核实，请刷新已选列表"), None)
}

pub(crate) async fn course_operation(
    client: &NwuClient,
    profile_id: &str,
    body: String,
    is_elect: bool,
) -> CourseOperationResult {
    if profile_id.is_empty() || !profile_id.bytes().all(|b| b.is_ascii_digit()) {
        return operation_result("failed", "批次编号无效，请重新进入选课", None);
    }
    match client.selection_request(profile_id, Some(body), "").await {
        Ok((status, retry, text)) => parse_operation(status, retry, &text, is_elect),
        Err(CoreError::LoginExpired | CoreError::NotLoggedIn) =>
            operation_result("expired", "登录已过期，请重新登录", None),
        Err(_) => operation_result("unknown", "提交后连接中断，请先核对已选列表", None),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recognises_real_pre_election_and_regular_rounds_without_relying_on_legend_text() {
        let page = &match std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../../../defaultpage.action")) { Ok(data)=>data, Err(e) if e.kind()==std::io::ErrorKind::NotFound => return, Err(e)=>panic!("{e}") };
        let profile = parse_course_selection_info_html(&match std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../../../stdelectcourse.action")) { Ok(data)=>data, Err(e) if e.kind()==std::io::ErrorKind::NotFound => return, Err(e)=>panic!("{e}") }).unwrap().profile_id;
        assert_eq!(pre_election_flag(page), Some(true));
        assert!(seat_feed(page, &profile).is_some());
        let regular = "预选课程\n{checkMax:false,checkMin:false}, false,\nfalse, courseTypeMap";
        assert_eq!(pre_election_flag(regular), Some(false));
        assert_eq!(pre_election_flag("var preElectIds = {}; 预选课程"), None);
    }

    #[test]
    fn interprets_visible_batch_results_without_page_scripts() {
        let html = r#"<script>window.$BG_LANG='zh'; var App = {};</script>
            <table><div style="width:85%;color:green;text-align:left;">示例课[demo.01]选课 成功</br></div>
            <script>jQuery('#counter').html('1');</script></table>"#;
        assert!(parse_operation(200, None, html, true).success);
        assert!(!parse_operation(200, None, html, false).success);
        assert!(parse_operation(200, None, &html.replace("选课", "退课"), false).success);
        let failure = html.replace("color:green", "color: red").replace("成功", "失败：时间冲突");
        let result = parse_operation(200, None, &failure, true);
        assert!(!result.success);
        assert_eq!(result.message, "示例课[demo.01]选课 失败：时间冲突");
        let script = "<script>window.$BG_LANG='zh'; var App = {text:'选课成功'};</script>";
        let unconfirmed = parse_operation(200, None, script, true);
        assert_eq!(unconfirmed.status, "unknown");
        assert!(!unconfirmed.message.contains("window"));
    }

    #[test]
    fn separates_limits_failures_and_unconfirmed_submissions() {
        assert_eq!(parse_operation(200, None, "<script>alert('请不要过快点击');</script>", true).status, "limited");
        let limited = parse_operation(429, Some(75), "", true);
        assert_eq!(limited.retry_after, Some(75));
        assert_eq!(limited.status, "limited");
        assert_eq!(parse_operation(503, None, "选课成功", true).status, "unknown");
        assert_eq!(parse_operation(200, None, r#"{"message":"选课人数已满"}"#, true).status, "full");
        assert_eq!(parse_operation(200, None, r#"{"acc":0,"success":false}"#, true).status, "failed");
        assert_eq!(parse_operation(200, None, r#"{"acc":null}"#, true).status, "unknown");
        assert_eq!(parse_operation(200, None, r#"{"acc":2}"#, true).acc, Some(2));
    }

    #[test]
    fn refresh_only_accepts_scoped_counts_and_complete_numbers() {
        let url = "/eams/stdElectCourse!queryStdCount.action?profileId=961&semesterId=213";
        assert!(counts_path(url, "961").is_some());
        assert!(counts_path(url, "962").is_none());
        assert!(counts_path(&format!("https://example.org{url}"), "961").is_none());
        let counts = parse_count_map(&match std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../../../querystdcount.action")) { Ok(data)=>data, Err(e) if e.kind()==std::io::ErrorKind::NotFound => return, Err(e)=>panic!("{e}") });
        assert!(counts.len() > 50);
        let rows = parse_count_map("window.lessonId2Counts={'1':{lc:20},'2':{sc:'0',lc:20},'3':{sc:-1,lc:10}};");
        assert_eq!(rows.len(), 1);
        assert_eq!(rows["2"].sc, 0);
        let mut context = SelectionContext { profile_id: "961".into(), counts_path: url.into(), eligible: HashSet::from([2, 4]), available: HashSet::new(), can_watch: false };
        assert!(context.check("961", &[2]).is_err());
        context.can_watch = true;
        assert!(context.check("961", &[2, 4]).is_ok());
        assert!(context.check("962", &[2]).is_err());
        assert!(context.check("961", &[1, 4]).is_err());
    }

    #[test]
    fn parses_real_selection_notice_times_and_restrictions() {
        let html = &match std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../../../stdelectcourse.action")) { Ok(data)=>data, Err(e) if e.kind()==std::io::ErrorKind::NotFound => return, Err(e)=>panic!("{e}") };
        let info = parse_course_selection_info_html(html).expect("notice should parse");
        assert_eq!(info.title, "2026-2027学年1学期 预选");
        assert_eq!(info.open_time, "2026-06-08 10:00");
        assert_eq!(info.close_time, "2026-06-12 18:00");
        assert_eq!(info.withdraw_open_time, "2026-06-08 10:00");
        assert_eq!(info.withdraw_close_time, "2026-06-12 18:00");
        assert_eq!(info.profile_id, "961");
        assert!(info.profile_url.ends_with("electionProfile.id=961"));
        assert!(info.restrictions.contains(&"是否完成评教检查".to_string()));
        assert!(info.restrictions.contains(&"按学期限制学分上限".to_string()));
        assert!(info.restrictions.contains(&"指定课程不能退课".to_string()));
        assert!(!info.restrictions.iter().any(|r| r == "," || r.is_empty()));
        assert!(info.restrictions.len() >= 7);
    }

    #[test]
    fn credit_gap_is_none_for_closed_notice() {
        let info = parse_course_selection_info_html(
            "<h2>现在未到选课时间，无法选课！</h2><div>现在未到选课时间</div>",
        )
        .unwrap();
        assert_eq!(info.title, "现在未到选课时间，无法选课！");
        assert!(info.profile_url.is_empty());
        assert!(info.open_time.is_empty());
    }

    #[test]
    fn parses_single_quoted_selection_link() {
        let html = r#"
          <h2>2026-2027学年2学期 预选</h2>
          选课开放时间: 2026-12-24 08:00 - 2026-12-24 22:00
          <a style='margin:auto;font-size:16px;'
             href='/eams/stdElectCourse!defaultPage.action?electionProfile.id=1027'
             target='elect_page'>进入选课>>>></a>
        "#;
        let info = parse_course_selection_info_html(html).expect("notice should parse");
        assert_eq!(info.profile_id, "1027");
        assert!(info
            .profile_url
            .ends_with("/eams/stdElectCourse!defaultPage.action?electionProfile.id=1027"));
        assert_eq!(info.open_time, "2026-12-24 08:00");
        assert_eq!(info.close_time, "2026-12-24 22:00");
    }
}

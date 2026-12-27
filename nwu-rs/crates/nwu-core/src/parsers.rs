//! HTML / embedded-JavaScript parsers for the EAMS pages used by NWUPL.
//! These are a faithful port of the parsers that used to live in the Electron
//! main process and the Capacitor adapter.

use crate::auth::{decode_entities, html_to_text};
use crate::models::*;
use regex::Regex;
use std::collections::HashMap;
use std::sync::LazyLock;

fn trim_clean(input: &str) -> String {
    input
        .replace("&nbsp;", " ")
        .replace('\u{00a0}', " ")
        .trim()
        .to_string()
}

/// Lightweight tag stripping that keeps the raw text between tags (used for
/// table cells where double spaces are acceptable).
fn strip_tags(input: &str) -> String {
    static TAG_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?s)<[^>]+>").unwrap());
    let no_tags = TAG_RE.replace_all(input, "");
    trim_clean(&decode_entities(&no_tags))
}

// ==================== 学期 ====================

pub fn parse_semester_data(data: &str) -> Vec<Semester> {
    let mut semesters = Vec::new();
    static OUTER_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(?s)semesters:\s*\{([\s\S]*?)\}\s*,\s*yearIndex").unwrap()
    });
    static GROUP_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"y\d+:\s*\[([\s\S]*?)\]"#).unwrap());
    static SEM_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"(?s)\{id:(\d+),schoolYear:"([^"]+)",name:"([^"]+)"\}"#).unwrap()
    });
    let Some(outer) = OUTER_RE.captures(data) else {
        return semesters;
    };
    let obj = outer.get(1).unwrap().as_str();
    for group in GROUP_RE.captures_iter(obj) {
        let body = group.get(1).unwrap().as_str();
        for cap in SEM_RE.captures_iter(body) {
            let id = cap.get(1).unwrap().as_str().parse::<i64>().unwrap_or(0);
            semesters.push(Semester {
                id,
                school_year: cap.get(2).unwrap().as_str().to_string(),
                name: cap.get(3).unwrap().as_str().to_string(),
            });
        }
    }
    semesters
}

// ==================== 课表 ====================

pub fn parse_valid_weeks(valid_weeks: &str) -> (u32, u32, u32) {
    let bytes = valid_weeks.as_bytes();
    let mut start_week = 0u32;
    let mut end_week = 0u32;
    let mut week_type = 1u32;
    for (i, b) in bytes.iter().enumerate() {
        if *b == b'1' {
            start_week = i as u32 + 1;
            break;
        }
    }
    for (i, b) in bytes.iter().enumerate().rev() {
        if *b == b'1' {
            end_week = i as u32 + 1;
            break;
        }
    }
    let (mut has_odd, mut has_even) = (false, false);
    if start_week > 0 && end_week >= start_week {
        for i in (start_week as usize - 1)..(end_week as usize) {
            if bytes.get(i) == Some(&b'1') {
                if (i + 1) % 2 == 1 {
                    has_odd = true;
                } else {
                    has_even = true;
                }
            }
        }
    }
    if has_odd && !has_even {
        week_type = 2;
    } else if has_even && !has_odd {
        week_type = 3;
    }
    (start_week, end_week, week_type)
}

pub fn parse_course_table_html(html: &str) -> Vec<Course> {
    static ACTIVITY_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?s)activity\s*=\s*new\s+TaskActivity\(([\s\S]*?)\);").unwrap());
    static INDEX_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"index\s*=\s*(\d+)\*unitCount\+(\d+);").unwrap());
    static QUOTED_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#""([^"]*)""#).unwrap());
    static TEACHER_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"join\(','\)\s*,\s*([^,]*?)\s*,\s*""#).unwrap());

    // (captured TaskActivity argument string, byte offset of the call)
    let activities: Vec<(&str, usize)> = ACTIVITY_RE
        .captures_iter(html)
        .map(|c| (c.get(1).unwrap().as_str(), c.get(0).unwrap().start()))
        .collect();
    static ACT_TEACHERS_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"(?s)var\s+actTeachers\s*=\s*\[(.*?)\]\s*;"#).unwrap());
    static ACT_TEACHER_NAME_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"name:\s*"([^"]*)""#).unwrap());
    let indices: Vec<(u32, u32)> = INDEX_RE
        .captures_iter(html)
        .map(|c| {
            (
                c.get(1).unwrap().as_str().parse::<u32>().unwrap_or(0),
                c.get(2).unwrap().as_str().parse::<u32>().unwrap_or(0),
            )
        })
        .collect();

    let mut courses: Vec<Course> = Vec::new();
    let mut key_to_index: HashMap<String, usize> = HashMap::new();
    let mut index_offset: usize = 0;

    for (i, (act, act_start)) in activities.iter().enumerate() {
        let quoted: Vec<&str> = QUOTED_RE
            .captures_iter(act)
            .map(|c| c.get(1).unwrap().as_str())
            .collect();
        if quoted.len() < 5 {
            continue;
        }
        let course_name = quoted[1];
        let room_name = quoted[3];
        let valid_weeks = quoted[4];
        // The TaskActivity call passes `actTeacherName.join(',')` as an
        // expression; the actual names live in the nearest preceding
        // `var actTeachers = [{id:...,name:"..."}];` statement. (The old
        // Electron regex accidentally captured the course code there.)
        let teacher_name = ACT_TEACHERS_RE
            .captures_iter(&html[..*act_start])
            .last()
            .map(|c| {
                ACT_TEACHER_NAME_RE
                    .captures_iter(c.get(1).unwrap().as_str())
                    .map(|n| n.get(1).unwrap().as_str().to_string())
                    .collect::<Vec<_>>()
                    .join("、")
            })
            .filter(|s| !s.is_empty())
            .or_else(|| {
                TEACHER_RE
                    .captures(act)
                    .map(|c| c.get(1).unwrap().as_str().trim().to_string())
            })
            .unwrap_or_default();
        let (start_week, end_week, week_type) = parse_valid_weeks(valid_weeks);

        let idx1 = index_offset;
        let idx2 = index_offset + 1;
        index_offset += 2;
        if idx1 >= indices.len() {
            continue;
        }
        let day_of_week = indices[idx1].0 + 1;
        let start_section = indices[idx1].1 + 1;
        let mut end_section = start_section;
        if idx2 < indices.len() && indices[idx2].0 == indices[idx1].0 {
            end_section = indices[idx2].1 + 1;
        }

        let key = format!("{course_name}_{teacher_name}_{room_name}_{day_of_week}");
        if let Some(&existing_idx) = key_to_index.get(&key) {
            if courses[existing_idx].end_section == start_section.saturating_sub(1) {
                courses[existing_idx].end_section = end_section;
                continue;
            }
        }
        let course = Course {
            id: format!("course-{i}"),
            name: course_name.to_string(),
            teacher: teacher_name,
            location: room_name.to_string(),
            day_of_week,
            start_section,
            end_section,
            start_week,
            end_week,
            week_type,
        };
        key_to_index.insert(key, courses.len());
        courses.push(course);
    }
    courses
}

// ==================== 学籍信息 ====================

pub fn parse_student_detail_html(html: &str) -> StudentDetail {
    static TD_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"(?is)<td([^>]*)>([\s\S]*?)</td>"#).unwrap()
    });
    static TITLE_CLASS_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"(?i)class="[^"]*\btitle\b[^"]*""#).unwrap());
    static ANY_TAG_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?s)<[^>]+>").unwrap());
    let mut info = StudentDetail::default();
    // (text, is_title_label). Only cells with class="title" are labels; the
    // following td is their value (the previous version treated every second
    // value as a label and produced junk keys such as student numbers).
    let cells: Vec<(String, bool)> = TD_RE
        .captures_iter(html)
        .map(|c| {
            let attrs = c.get(1).unwrap().as_str();
            let raw = c.get(2).unwrap().as_str();
            let no_tags = ANY_TAG_RE.replace_all(raw, "");
            (
                decode_entities(&no_tags).trim().to_string(),
                TITLE_CLASS_RE.is_match(attrs),
            )
        })
        .collect();

    for i in 0..cells.len().saturating_sub(1) {
        if !cells[i].1 || cells[i + 1].1 {
            continue;
        }
        let label = cells[i].0.trim_end_matches(['：', ':']).trim();
        let value = &cells[i + 1].0;
        if label.contains("姓名") || label.contains("学生姓名") {
            info.name = value.clone();
        } else if label.contains("学号") {
            info.student_id = value.clone();
        } else if label.contains("院系") || label.contains("学院") || label.contains("所在院系") {
            info.college = value.clone();
        } else if !label.is_empty() && !value.trim().is_empty() && value.chars().count() < 100 {
            info.extra.insert(label.to_string(), value.trim().to_string());
        }
    }
    if info.name.is_empty() {
        if let Some(c) = Regex::new(r"姓名[：:]\s*([^<\s]+)").unwrap().captures(html) {
            info.name = c.get(1).unwrap().as_str().to_string();
        }
    }
    if info.student_id.is_empty() {
        if let Some(c) = Regex::new(r"学号[：:]\s*(\d+)").unwrap().captures(html) {
            info.student_id = c.get(1).unwrap().as_str().to_string();
        }
    }
    if info.college.is_empty() {
        if let Some(c) = Regex::new(r"(?:院系|学院|所在院系)[：:]\s*([^<\n]+)").unwrap().captures(html) {
            info.college = c.get(1).unwrap().as_str().trim().to_string();
        }
    }
    info
}

// ==================== 计划完成情况 ====================

pub fn parse_plan_completion_html(html: &str) -> PlanCompletion {
    static TABLE_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?is)<table[^>]*>([\s\S]*?)</table>").unwrap());
    static TR_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?is)<tr[^>]*>([\s\S]*?)</tr>").unwrap());
    static TD_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?is)<t[dh][^>]*>([\s\S]*?)</t[dh]>").unwrap());
    static TITLE_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?is)<h[1-6][^>]*>([\s\S]*?)</h[1-6]>").unwrap());
    let mut tables: Vec<Vec<Vec<String>>> = Vec::new();
    for table in TABLE_RE.captures_iter(html) {
        let table_html = table.get(1).unwrap().as_str();
        let mut rows: Vec<Vec<String>> = Vec::new();
        for tr in TR_RE.captures_iter(table_html) {
            let row_html = tr.get(1).unwrap().as_str();
            let cells: Vec<String> = TD_RE
                .captures_iter(row_html)
                .map(|c| strip_tags(c.get(1).unwrap().as_str()))
                .collect();
            if !cells.is_empty() {
                rows.push(cells);
            }
        }
        if !rows.is_empty() {
            tables.push(rows);
        }
    }
    let title = TITLE_RE
        .captures(html)
        .map(|c| strip_tags(c.get(1).unwrap().as_str()))
        .filter(|t| !t.is_empty())
        .unwrap_or_else(|| "计划完成情况".to_string());
    let credit_gaps = compute_credit_gaps(&tables);
    PlanCompletion {
        title,
        tables,
        credit_gaps,
    }
}

fn parse_credit_number(raw: &str) -> Option<f64> {
    let s = raw.trim().trim_end_matches('分').trim();
    if s.is_empty() {
        return None;
    }
    s.parse::<f64>().ok()
}

/// Extracts the remaining credits of the two elective categories requested by
/// the plan page. EAMS prints a summary row per category:
/// `[类别, 要求学分, 实修学分, "", 缺x分 ...]`.
fn compute_credit_gaps(tables: &[Vec<Vec<String>>]) -> Vec<CreditGap> {
    const TARGETS: [&str; 2] = ["通识选修课", "专业选修课"];
    fn is_top_level_category(row: &[String]) -> bool {
        if row.len() < 6 {
            return false;
        }
        let raw = row[0].trim();
        if raw.is_empty() || raw.starts_with('(') || raw.starts_with('（') {
            return false;
        }
        raw.chars()
            .next()
            .map(|c| "一二三四五六七八九十".contains(c))
            .unwrap_or(false)
    }
    fn is_in_progress(row: &[String]) -> bool {
        if row.len() < 8 {
            return false;
        }
        let remark: String = row[7].chars().filter(|c| !c.is_whitespace()).collect();
        remark.contains("在读")
            || remark.contains("在修")
            || remark.contains("修读中")
            || remark.contains("学习中")
    }
    let mut out = Vec::new();
    for target in TARGETS {
        let mut found: Option<CreditGap> = None;
        for table in tables {
            for (idx, row) in table.iter().enumerate() {
                if row.len() < 3 {
                    continue;
                }
                let label = row[0].replace(char::is_whitespace, "");
                if !label.contains(target) {
                    continue;
                }
                let (Some(required), Some(earned)) =
                    (parse_credit_number(&row[1]), parse_credit_number(&row[2]))
                else {
                    continue;
                };
                // A category summary row is followed by its detail rows:
                // 序号 | 课程序号 | 课程名称 | 要求学分 | 实修学分 | 成绩 | 是否通过 | 备注
                // Courses marked 在读 are already being studied this term and
                // must not be counted as credits still missing next semester.
                let mut in_progress = 0.0f64;
                for detail in table.iter().skip(idx + 1) {
                    if is_top_level_category(detail) {
                        break;
                    }
                    if is_in_progress(detail) {
                        if let Some(c) = parse_credit_number(&detail[3]) {
                            in_progress += c;
                        }
                    }
                }
                found = Some(CreditGap {
                    category: target.to_string(),
                    required,
                    earned,
                    in_progress,
                    remaining: (required - earned - in_progress).max(0.0),
                });
                break;
            }
            if found.is_some() {
                break;
            }
        }
        if let Some(gap) = found {
            out.push(gap);
        }
    }
    out
}

// ==================== 评教列表 ====================

pub fn parse_evaluate_list_html(html: &str) -> Vec<EvaluateTeacher> {
    static TBODY_ID_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"id="(grid\d+_data)""#).unwrap());
    static TR_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?is)<tr[^>]*>([\s\S]*?)</tr>").unwrap());
    static TD_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?is)<td[^>]*>([\s\S]*?)</td>").unwrap());
    static A_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"(?is)href="([^"]*stdEvaluate[^"]*)"[^>]*>([\s\S]*?)</a>"#).unwrap());
    static TEACHER_ID_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"teacher\.id=(\d+)").unwrap());
    static LESSON_ID_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"evaluationLesson\.id=(\d+)").unwrap());

    let mut teachers = Vec::new();
    let Some(tbody_id_cap) = TBODY_ID_RE.captures(html) else {
        return teachers;
    };
    let tbody_id = tbody_id_cap.get(1).unwrap().as_str();
    let start_re = Regex::new(&format!(r#"(?is)<tbody[^>]*id="{}"[^>]*>"#, regex::escape(tbody_id))).unwrap();
    let Some(start) = start_re.find(html) else {
        return teachers;
    };
    let body_start = start.end();
    let Some(end_rel) = html[body_start..].find("</tbody>") else {
        return teachers;
    };
    let tbody_html = &html[body_start..body_start + end_rel];

    for tr in TR_RE.captures_iter(tbody_html) {
        let row_html = tr.get(1).unwrap().as_str();
        let cells: Vec<String> = TD_RE
            .captures_iter(row_html)
            .map(|c| strip_tags(c.get(1).unwrap().as_str()))
            .collect();
        if cells.len() < 4 {
            continue;
        }
        let course_name = cells[1].clone();
        let links: Vec<(String, String)> = A_RE
            .captures_iter(row_html)
            .map(|c| {
                (
                    decode_entities(c.get(1).unwrap().as_str()),
                    strip_tags(c.get(2).unwrap().as_str()),
                )
            })
            .collect();
        if links.is_empty() {
            let teacher_name = cells.get(3).cloned().unwrap_or_default();
            let id = TEACHER_ID_RE
                .captures(row_html)
                .or_else(|| LESSON_ID_RE.captures(row_html))
                .and_then(|c| c.get(1).map(|m| m.as_str().to_string()))
                .unwrap_or_else(|| teachers.len().to_string());
            teachers.push(EvaluateTeacher {
                id,
                name: teacher_name,
                course_name,
                evaluate_url: String::new(),
                evaluated: true,
            });
            continue;
        }
        for (url, link_text) in links {
            let name_from_link = {
                let no_paren = Regex::new(r"\(.*\)|（.*）").unwrap().replace_all(&link_text, "");
                no_paren.trim().to_string()
            };
            let is_evaluated = link_text.contains("已评");
            let evaluate_url = if url.starts_with("http") {
                url.clone()
            } else {
                format!("https://tam.nwupl.edu.cn{url}")
            };
            let id = TEACHER_ID_RE
                .captures(&url)
                .or_else(|| LESSON_ID_RE.captures(&url))
                .and_then(|c| c.get(1).map(|m| m.as_str().to_string()))
                .unwrap_or_else(|| teachers.len().to_string());
            let teacher_name = if !name_from_link.is_empty() {
                name_from_link
            } else {
                cells.get(3).cloned().unwrap_or_default()
            };
            teachers.push(EvaluateTeacher {
                id,
                name: teacher_name,
                course_name: course_name.clone(),
                evaluate_url,
                evaluated: is_evaluated,
            });
        }
    }
    teachers
}

// ==================== 评教表单 ====================

pub fn parse_evaluate_form_html(html: &str) -> Option<EvaluateForm> {
    static FORM_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"(?is)<form[^>]*action="([^"]*)"[^>]*>"#).unwrap());
    static HIDDEN_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"(?is)<input[^>]*type="hidden"[^>]*>"#).unwrap());
    static NAME_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"(?i)\bname="([^"]*)""#).unwrap());
    static VALUE_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"(?i)\bvalue="([^"]*)""#).unwrap());
    static BASE_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"(?is)<div[^>]*id="base-info"[^>]*>([\s\S]*?)</div>"#).unwrap());
    static TASK_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(?is)评教任务[：:]\s*([^<]*?)(?:\s*<font[^>]*>被评人|$)").unwrap()
    });
    static TEACHER_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?is)被评人[：:]\s*([^<\n]+)").unwrap());
    static EVAL_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?s)eval\('([\s\S]*?)'\)").unwrap());
    static RADIO_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"(?is)<input[^>]*type="radio"[^>]*name="([^"]*)"[^>]*value="([^"]*)"[^>]*\/?>"#)
            .unwrap()
    });
    static TEXTAREA_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"(?is)<textarea[^>]*name="([^"]*)"[^>]*>"#).unwrap());

    let form_action_raw = FORM_RE
        .captures(html)
        .map(|c| decode_entities(c.get(1).unwrap().as_str()))
        .unwrap_or_default();

    let mut hidden_fields = Vec::new();
    for tag in HIDDEN_RE.find_iter(html) {
        let tag = tag.as_str();
        let (Some(name), Some(value)) = (NAME_RE.captures(tag), VALUE_RE.captures(tag)) else {
            continue;
        };
        hidden_fields.push(FormField {
            name: decode_entities(name.get(1).unwrap().as_str()),
            value: decode_entities(value.get(1).unwrap().as_str()),
        });
    }

    let mut teacher_name = String::new();
    let mut course_name = String::new();
    if let Some(base) = BASE_RE.captures(html) {
        let base_html = base.get(1).unwrap().as_str();
        if let Some(c) = TASK_RE.captures(base_html) {
            course_name = c.get(1).unwrap().as_str().replace("&nbsp;", " ").trim().to_string();
        }
        if let Some(c) = TEACHER_RE.captures(base_html) {
            teacher_name = c.get(1).unwrap().as_str().replace("&nbsp;", " ").trim().to_string();
        }
    }

    let mut questions: Vec<EvaluateQuestion> = Vec::new();
    let mut subjective_questions: Vec<SubjectiveQuestion> = Vec::new();
    if let Some(eval_match) = EVAL_RE.captures(html) {
        let raw = eval_match.get(1).unwrap().as_str();
        let json_str = raw.replace("\\\"", "\"");
        let parsed: Option<serde_json::Value> = serde_json::from_str(&json_str).ok();
        if let Some(serde_json::Value::Array(items)) = parsed {
            let mut ordered: Vec<(f64, EvaluateQuestion)> = Vec::new();
            let mut ordered_subjectives: Vec<(f64, SubjectiveQuestion)> = Vec::new();
            for item in items {
                if item.get("type").and_then(|v| v.as_str()) != Some("question") {
                    continue;
                }
                let objective = item.get("objective").map(|v| v.is_truthy()).unwrap_or(false);
                let id = item.get("id").map(json_to_string).unwrap_or_default();
                let index_no = item.get("indexNo").map(json_to_string).unwrap_or_default();
                let name_text = item.get("name").map(json_to_string).unwrap_or_default();
                let order_no = item.get("orderNo").and_then(|v| v.as_f64()).unwrap_or(0.0);
                let required = item.get("required").map(|v| v.is_truthy()).unwrap_or(true);
                if !objective {
                    let raw_name = item.get("name").map(json_to_string).unwrap_or_default();
                    ordered_subjectives.push((
                        order_no,
                        SubjectiveQuestion {
                            name: raw_name,
                            text: if index_no.is_empty() {
                                name_text
                            } else {
                                format!("{index_no}. {name_text}")
                            },
                            required,
                            max_length: item
                                .get("maxLength")
                                .and_then(|v| v.as_u64())
                                .map(|v| v.min(u32::MAX as u64) as u32),
                            input_type: item
                                .get("inputType")
                                .and_then(|v| v.as_str())
                                .unwrap_or("text")
                                .to_string(),
                        },
                    ));
                    continue;
                }
                let options = item.get("options").and_then(|v| v.as_array());
                let Some(options) = options.filter(|o| !o.is_empty()) else {
                    continue;
                };
                ordered.push((
                    order_no,
                    EvaluateQuestion {
                        name: format!("option{id}"),
                        text: format!("{index_no}. {name_text}"),
                        options: options
                            .iter()
                            .map(|opt| EvaluateOption {
                                value: opt.get("index").map(json_to_string).unwrap_or_default(),
                                label: opt.get("name").map(json_to_string).unwrap_or_default(),
                                proportion: opt.get("proportion").and_then(|v| v.as_f64()),
                            })
                            .collect(),
                        proportion: item.get("proportion").and_then(|v| v.as_f64()),
                        required,
                    },
                ));
            }
            ordered.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal));
            ordered_subjectives.sort_by(|a, b| {
                a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal)
            });
            for (_, q) in ordered {
                questions.push(q);
            }
            for (_, q) in ordered_subjectives {
                subjective_questions.push(q);
            }
        }
    }

    // Fallback: plain radio inputs.
    if questions.is_empty() {
        let mut grouped: HashMap<String, usize> = HashMap::new();
        for c in RADIO_RE.captures_iter(html) {
            let name = c.get(1).unwrap().as_str().to_string();
            let value = c.get(2).unwrap().as_str().to_string();
            let label = html_to_text(&format!("<label>{value}</label>"));
            if let Some(&idx) = grouped.get(&name) {
                questions[idx].options.push(EvaluateOption { value, label, proportion: None });
            } else {
                grouped.insert(name.clone(), questions.len());
                questions.push(EvaluateQuestion {
                    name,
                    text: String::new(),
                    options: vec![EvaluateOption { value, label, proportion: None }],
                    proportion: None,
                    required: true,
                });
            }
        }
    }

    let remark_name = TEXTAREA_RE
        .captures(html)
        .map(|c| c.get(1).unwrap().as_str().to_string())
        .unwrap_or_default();

    let form_action = if form_action_raw.is_empty() || form_action_raw.starts_with("http") {
        form_action_raw
    } else if let Some(rest) = form_action_raw.strip_prefix('/') {
        format!("https://tam.nwupl.edu.cn/{rest}")
    } else {
        format!("https://tam.nwupl.edu.cn/eams/quality/{form_action_raw}")
    };

    Some(EvaluateForm {
        teacher_id: String::new(),
        teacher_name,
        course_name,
        form_action,
        hidden_fields,
        questions,
        remark_name,
        subjective_questions,
    })
}

fn json_to_string(value: &serde_json::Value) -> String {
    match value {
        serde_json::Value::String(s) => s.clone(),
        serde_json::Value::Number(n) => n.to_string(),
        serde_json::Value::Bool(b) => b.to_string(),
        serde_json::Value::Null => String::new(),
        other => other.to_string(),
    }
}

/// Minor JSON extension: serde_json's `Value` has no `is_truthy` for numbers.
trait JsonTruthy {
    fn is_truthy(&self) -> bool;
}
impl JsonTruthy for serde_json::Value {
    fn is_truthy(&self) -> bool {
        match self {
            serde_json::Value::Null => false,
            serde_json::Value::Bool(b) => *b,
            serde_json::Value::Number(n) => n.as_f64().map(|v| v != 0.0).unwrap_or(true),
            serde_json::Value::String(s) => !s.is_empty(),
            serde_json::Value::Array(a) => !a.is_empty(),
            serde_json::Value::Object(o) => !o.is_empty(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_real_evaluation_questionnaire_schema() {
        let html = &match std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../../../evaluate.action")) { Ok(data)=>data, Err(e) if e.kind()==std::io::ErrorKind::NotFound => return, Err(e)=>panic!("{e}") };
        let form = parse_evaluate_form_html(html).expect("form should parse");
        assert_eq!(form.questions.len(), 20);
        assert_eq!(form.subjective_questions.len(), 0);
        let hidden: Vec<&str> = form.hidden_fields.iter().map(|f| f.name.as_str()).collect();
        assert_eq!(hidden, vec!["teacher.id", "semester.id", "evaluationLesson.id"]);
        let q = &form.questions[0];
        assert_eq!(q.name, "option3");
        assert_eq!(q.required, true);
        assert!((q.proportion.unwrap() - 0.05).abs() < 1e-12);
        let labels: Vec<&str> = q.options.iter().map(|o| o.label.as_str()).collect();
        assert_eq!(labels, vec!["很符合", "比较符合", "一般", "不太符合", "很不符合"]);
        let proportions: Vec<f64> = q.options.iter().map(|o| o.proportion.unwrap()).collect();
        assert_eq!(proportions.len(), 5);
        assert!((proportions[0] - 1.0).abs() < 1e-12);
        assert!((proportions[1] - 0.8).abs() < 1e-12);
        assert!((proportions[4] - 0.2).abs() < 1e-12);
        // JSON array order in this questionnaire is not indexNo order.
        let texts: Vec<&str> = form.questions.iter().map(|q| q.text.as_str()).collect();
        assert!(texts[0].starts_with("1. 教师具有广博的知识"));
        assert!(texts[19].starts_with("20. 我对课程的总体满意度高"));
    }

    #[test]
    fn extracts_two_elective_credit_gaps_from_plan_table() {
        let tables = vec![vec![
            vec!["序号".into(), "课程序号".into(), "课程名称".into(), "要求学分".into(), "实修学分".into(), "成绩".into(), "是否通过".into(), "备注".into()],
            vec!["一 通识必修课".into(), "42".into(), "41".into(), "".into(), "缺1分".into(), "".into()],
            vec!["二 通识选修课(所有子项至少一项满足要求)".into(), "17".into(), "7".into(), "".into(), "缺10分".into(), "".into()],
            vec!["1".into(), "tx1090008".into(), "已修课程".into(), "2".into(), "2".into(), "97".into(), "是".into(), "".into()],
            vec!["2".into(), "tx1070003".into(), "在读课程".into(), "2".into(), "0".into(), "".into(), "否".into(), "在读".into()],
            vec!["(一) 网络通识课".into(), "0".into(), "0".into(), "".into(), "是".into(), "".into()],
            vec!["1".into(), "tw503056".into(), "未通过课程".into(), "1".into(), "0".into(), "59.29".into(), "否".into(), "".into()],
            vec!["四 专业选修课".into(), "18".into(), "6".into(), "".into(), "缺12分".into(), "".into()],
            vec!["1".into(), "zx1060006".into(), "已修课程".into(), "2".into(), "2".into(), "82".into(), "是".into(), "".into()],
            vec!["2".into(), "zx1040009".into(), "在读课程A".into(), "2".into(), "0".into(), "".into(), "否".into(), "在读".into()],
            vec!["3".into(), "zx1060038".into(), "在读课程B".into(), "2".into(), "0".into(), "".into(), "否".into(), "在读".into()],
            vec!["4".into(), "zx1070011".into(), "在读课程C".into(), "2".into(), "0".into(), "".into(), "否".into(), "在读".into()],
        ]];
        let gaps = compute_credit_gaps(&tables);
        assert_eq!(gaps.len(), 2);
        assert_eq!(gaps[0].category, "通识选修课");
        assert_eq!(gaps[0].required, 17.0);
        assert_eq!(gaps[0].earned, 7.0);
        // 17 - 7(已修) - 2(在读) = 8；不及格/未通过的 1 分不能抵扣。
        assert_eq!(gaps[0].in_progress, 2.0);
        assert_eq!(gaps[0].remaining, 8.0);
        assert_eq!(gaps[1].category, "专业选修课");
        assert_eq!(gaps[1].in_progress, 6.0);
        assert_eq!(gaps[1].remaining, 6.0);
    }
}

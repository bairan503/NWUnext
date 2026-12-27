//! Class-timetable export parsing and next-semester elective recommendations.
//!
//! EAMS renders the "班级课表 -> 导出" page as an HTML grid. Cells may span
//! several periods and contain several courses separated by `<br>`. The
//! recommendation logic only uses courses that are both present in that grid
//! and actually selectable in the live course-selection profile.

use crate::auth::decode_entities;
use crate::models::*;
use regex::Regex;
use std::collections::{HashMap, HashSet};
use std::sync::LazyLock;

fn strip_fragment(raw: &str) -> String {
    let with_breaks = Regex::new(r"(?is)<br\s*/?>")
        .unwrap()
        .replace_all(raw, "\n");
    let text = Regex::new(r"(?is)<[^>]+>")
        .unwrap()
        .replace_all(&with_breaks, "");
    decode_entities(&text)
        .replace("&nbsp;", " ")
        .replace('\r', "")
}

/// Parses `/eams/courseTableForStd!exportStdCourseGrade.action?...&semester.id=…`.
pub fn parse_class_timetable_export(
    html: &str,
    semester_id: i64,
    class_id: &str,
) -> ClassTimetable {
    static TABLE_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"(?is)<table[^>]*id="manualArrangeCourseTable"[^>]*>([\s\S]*?)</table>"#)
            .unwrap()
    });
    static SEM_NAME_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(?is)font-size:\s*1\.5em;[^>]*>\s*([^<]+?)\s*</td>").unwrap()
    });
    static TR_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?is)<tr[^>]*>([\s\S]*?)</tr>").unwrap());
    static TD_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?is)<td([^>]*)>([\s\S]*?)</td>").unwrap());
    static SEC_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"第\s*(\d+)\s*节").unwrap());
    static ROWSPAN_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"(?i)rowspan\s*=\s*["']?(\d+)"#).unwrap());
    static COURSE_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"^(.*?)\s*\(([A-Za-z0-9_]+\.[0-9]+)\)\s*$").unwrap()
    });
    static WRAP_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^\((.*)\)$").unwrap());
    static SCHEDULE_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"^(\S+)\s+(.*?)\(([^()]+)\)\s*$").unwrap());

    let days = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"];
    let semester_name = SEM_NAME_RE
        .captures(html)
        .map(|c| c.get(1).unwrap().as_str().trim().to_string())
        .unwrap_or_default();
    let mut timetable = ClassTimetable {
        semester_id,
        semester_name,
        class_id: class_id.to_string(),
        courses: Vec::new(),
    };
    let Some(table) = TABLE_RE.captures(html) else {
        return timetable;
    };
    let table_html = table.get(1).unwrap().as_str();
    let mut active = [0u32; 7];
    let mut index_by_code: HashMap<String, usize> = HashMap::new();

    for tr in TR_RE.captures_iter(table_html) {
        let row_html = tr.get(1).unwrap().as_str();
        if row_html.contains("<th") || row_html.contains("<TH") {
            continue;
        }
        let cells: Vec<(String, String)> = TD_RE
            .captures_iter(row_html)
            .map(|c| {
                (
                    c.get(1).unwrap().as_str().to_string(),
                    c.get(2).unwrap().as_str().to_string(),
                )
            })
            .collect();
        if cells.is_empty() {
            continue;
        }
        let label = strip_fragment(&cells[0].1);
        let Some(sec_cap) = SEC_RE.captures(&label) else {
            continue;
        };
        let section: u32 = sec_cap
            .get(1)
            .unwrap()
            .as_str()
            .parse::<u32>()
            .unwrap_or(0);
        if section == 0 {
            continue;
        }
        let mut cell_idx = 1usize;
        for day in 0..7usize {
            if active[day] > 0 {
                active[day] -= 1;
                continue;
            }
            if cell_idx >= cells.len() {
                break;
            }
            let (attrs, inner) = &cells[cell_idx];
            cell_idx += 1;
            let rowspan = ROWSPAN_RE
                .captures(attrs)
                .and_then(|c| c.get(1).and_then(|m| m.as_str().parse::<u32>().ok()))
                .unwrap_or(1)
                .max(1);
            if rowspan > 1 {
                active[day] = rowspan - 1;
            }
            let text = strip_fragment(inner);
            let lines: Vec<&str> = text
                .split('\n')
                .map(|line| line.trim())
                .filter(|line| !line.is_empty())
                .collect();
            let mut i = 0usize;
            while i + 2 < lines.len() {
                let course_line = lines[i];
                let teacher_line = lines[i + 1];
                let schedule_line = lines[i + 2];
                i += 3;
                let (name, code) = match COURSE_RE.captures(course_line) {
                    Some(c) => (
                        c.get(1).unwrap().as_str().trim().to_string(),
                        c.get(2).unwrap().as_str().trim().to_string(),
                    ),
                    None => (course_line.to_string(), String::new()),
                };
                if code.is_empty() {
                    continue;
                }
                let teachers_raw = WRAP_RE
                    .captures(teacher_line)
                    .map(|c| c.get(1).unwrap().as_str().to_string())
                    .unwrap_or_else(|| teacher_line.to_string());
                let schedule_raw = WRAP_RE
                    .captures(schedule_line)
                    .map(|c| c.get(1).unwrap().as_str().trim().to_string())
                    .unwrap_or_else(|| schedule_line.to_string());
                let (week_state, room, campus) = match SCHEDULE_RE.captures(&schedule_raw) {
                    Some(c) => (
                        c.get(1).unwrap().as_str().to_string(),
                        c.get(2).unwrap().as_str().trim().to_string(),
                        c.get(3).unwrap().as_str().trim().to_string(),
                    ),
                    None => (schedule_raw, String::new(), String::new()),
                };
                let session = ClassSession {
                    week_day: (day + 1) as u32,
                    day_name: days[day].to_string(),
                    start_unit: section,
                    end_unit: section + rowspan - 1,
                    week_state,
                    room,
                    campus,
                };
                let teachers: Vec<String> = teachers_raw
                    .split([',', '，', '、'])
                    .map(|t| t.trim().to_string())
                    .filter(|t| !t.is_empty())
                    .collect();
                if let Some(&idx) = index_by_code.get(&code) {
                    let course: &mut ScheduledCourse = &mut timetable.courses[idx];
                    if course.name.is_empty() {
                        course.name = name;
                    }
                    if course.teachers.is_empty() {
                        course.teachers = teachers;
                    }
                    // 合并同一教学班的多个周次/教室记录，完全相同的排课只留一条。
                    let duplicate = course.arrange.iter().any(|s| {
                        s.week_day == session.week_day
                            && s.start_unit == session.start_unit
                            && s.end_unit == session.end_unit
                            && s.week_state == session.week_state
                            && s.room == session.room
                    });
                    if !duplicate {
                        course.arrange.push(session);
                    }
                } else {
                    index_by_code.insert(code.clone(), timetable.courses.len());
                    timetable.courses.push(ScheduledCourse {
                        code,
                        name,
                        teachers,
                        arrange: vec![session],
                    });
                }
            }
        }
    }
    timetable
}

/// Returns the chronologically next semester (year 1 -> same year 2,
/// year 2 -> next academic year 1) from the full EAMS semester list.
pub fn next_semester(semesters: &[Semester], current_id: i64) -> Option<Semester> {
    fn key(s: &Semester) -> (i32, i32) {
        let year = s
            .school_year
            .split('-')
            .next()
            .and_then(|y| y.trim().parse::<i32>().ok())
            .unwrap_or(0);
        let term = s.name.trim().parse::<i32>().unwrap_or(0);
        (year, term)
    }
    let mut sorted: Vec<Semester> = semesters.to_vec();
    sorted.sort_by_key(key);
    let pos = sorted.iter().position(|s| s.id == current_id)?;
    sorted.get(pos + 1).cloned()
}

/// 推荐目标学期：优先取当前学期之后的下一学期；当教务系统已经把“当前学期”
/// 指向列表里最新的学期（例如已切到 2026-2027 第 2 学期）时，没有更晚的
/// 学期可返回，此时就以该最新学期本身作为待规划/推荐目标。
pub fn target_semester(semesters: &[Semester], current_id: i64) -> Option<Semester> {
    next_semester(semesters, current_id)
        .or_else(|| semesters.iter().find(|s| s.id == current_id).cloned())
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct LocalDateTime {
    pub year: i32,
    pub month: u32,
    pub day: u32,
    pub hour: u32,
    pub minute: u32,
    pub second: u32,
}

/// Parses timestamps such as `2026-12-24 08:00` or `2026/12/24 8:00:00`.
pub fn parse_local_datetime(raw: &str) -> Option<LocalDateTime> {
    static RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(\d{4})\s*[-/年]\s*(\d{1,2})\s*[-/月]\s*(\d{1,2})\s*日?\s+(\d{1,2})\s*[:：]\s*(\d{2})(?:\s*[:：]\s*(\d{2}))?")
            .unwrap()
    });
    let c = RE.captures(raw.trim())?;
    Some(LocalDateTime {
        year: c.get(1)?.as_str().parse().ok()?,
        month: c.get(2)?.as_str().parse().ok()?,
        day: c.get(3)?.as_str().parse().ok()?,
        hour: c.get(4)?.as_str().parse().ok()?,
        minute: c.get(5)?.as_str().parse().ok()?,
        second: c
            .get(6)
            .and_then(|m| m.as_str().parse().ok())
            .unwrap_or(0),
    })
}

#[cfg(windows)]
fn current_local_datetime() -> Option<LocalDateTime> {
    #[repr(C)]
    struct WinSystemTime {
        year: u16,
        month: u16,
        day_of_week: u16,
        day: u16,
        hour: u16,
        minute: u16,
        second: u16,
        milliseconds: u16,
    }
    #[link(name = "kernel32")]
    extern "system" {
        fn GetLocalTime(lp_system_time: *mut WinSystemTime);
    }
    let mut st = WinSystemTime {
        year: 0,
        month: 0,
        day_of_week: 0,
        day: 0,
        hour: 0,
        minute: 0,
        second: 0,
        milliseconds: 0,
    };
    unsafe { GetLocalTime(&mut st) };
    Some(LocalDateTime {
        year: st.year as i32,
        month: st.month as u32,
        day: st.day as u32,
        hour: st.hour as u32,
        minute: st.minute as u32,
        second: st.second as u32,
    })
}

#[cfg(not(windows))]
fn current_local_datetime() -> Option<LocalDateTime> {
    None
}

pub fn within_selection_window_at(
    open: &str,
    close: &str,
    now: LocalDateTime,
) -> bool {
    match (parse_local_datetime(open), parse_local_datetime(close)) {
        (Some(start), Some(end)) => now >= start && now <= end,
        _ => false,
    }
}

/// Whether the current local clock is inside the selection open/close window.
pub fn within_selection_window(open: &str, close: &str) -> bool {
    match current_local_datetime() {
        Some(now) => within_selection_window_at(open, close, now),
        None => false,
    }
}

fn slot_of(course: &ScheduledCourse) -> Vec<(u32, u32)> {
    let mut out = Vec::new();
    for s in &course.arrange {
        for unit in s.start_unit..=s.end_unit {
            out.push((s.week_day, unit));
        }
    }
    out
}

fn conflicts(slots: &[(u32, u32)], occupied: &HashSet<(u32, u32)>) -> bool {
    slots.iter().any(|slot| occupied.contains(slot))
}

/// 时间相近得分：同一天且与已有安排相邻的加分最高，隔得越远加分越少。
fn proximity_score(slots: &[(u32, u32)], reference: &HashSet<(u32, u32)>) -> (f64, bool) {
    let mut score = 0.0f64;
    let mut adjacent = false;
    for &(day, unit) in slots {
        for &(rday, runit) in reference {
            if rday != day {
                continue;
            }
            let gap = if runit < unit {
                unit - runit
            } else if runit > unit {
                runit - unit
            } else {
                0
            };
            if gap == 1 {
                score += 12.0;
                adjacent = true;
            } else if gap == 2 {
                score += 6.0;
            } else if gap <= 4 {
                score += 3.0;
            } else if gap <= 6 {
                score += 1.0;
            }
        }
    }
    (score, adjacent)
}

struct Candidate {
    course: RecommendedCourse,
    category: String,
    slots: Vec<(u32, u32)>,
}

fn category_of(selection: &ElectableCourse, prefix_code: &str) -> Option<&'static str> {
    if selection.course_type_name.contains("通识选修") || selection.course_type_name.contains("网络通识") {
        return Some("通识选修课");
    }
    if selection.course_type_name.contains("专业选修") {
        return Some("专业选修课");
    }
    if !selection.course_type_name.is_empty() {
        return None;
    }
    if prefix_code.starts_with("tx") {
        Some("通识选修课")
    } else if prefix_code.starts_with("zx") {
        Some("专业选修课")
    } else {
        None
    }
}

fn recommend_for_gaps(
    plan: &PlanCompletion,
    fixed_occupied: &HashSet<(u32, u32)>,
    candidates: &[Candidate],
) -> Vec<CreditRecommendation> {
    let mut out: Vec<CreditRecommendation> = Vec::new();
    for gap in &plan.credit_gaps {
        if gap.remaining <= 0.0 {
            continue;
        }
        let mut occupied = fixed_occupied.clone();
        // 同课程名只推荐一个教学班。
        let mut groups: HashMap<String, Vec<&Candidate>> = HashMap::new();
        for cand in candidates.iter().filter(|c| c.category == gap.category) {
            groups.entry(cand.course.name.clone()).or_default().push(cand);
        }
        let mut names: Vec<String> = groups.keys().cloned().collect();
        names.sort();
        let mut used: HashSet<String> = HashSet::new();
        let mut chosen: Vec<RecommendedCourse> = Vec::new();
        let mut total = 0.0f64;
        while total + 1e-6 < gap.remaining {
            struct Pick<'a> {
                name: String,
                cand: &'a Candidate,
                slots: Vec<(u32, u32)>,
                prox: f64,
                adjacent: bool,
            }
            let mut best: Option<Pick> = None;
            for name in &names {
                if used.contains(name) {
                    continue;
                }
                // For this course choose the feasible section with the best
                // proximity to already occupied periods.
                let mut best_section: Option<(&Candidate, Vec<(u32, u32)>, f64, bool)> = None;
                for cand in &groups[name] {
                    if conflicts(&cand.slots, &occupied) {
                        continue;
                    }
                    let (prox, adjacent) = proximity_score(&cand.slots, &occupied);
                    let better = match &best_section {
                        None => true,
                        Some((_, _, bp, _)) => prox > *bp + 1e-9,
                    };
                    if better {
                        best_section = Some((cand, cand.slots.clone(), prox, adjacent));
                    }
                }
                let Some((cand, slots, prox, adjacent)) = best_section else {
                    continue;
                };
                let better = match &best {
                    None => true,
                    Some(b) => {
                        if cand.course.credits > b.cand.course.credits + 1e-9 {
                            true
                        } else if (cand.course.credits - b.cand.course.credits).abs() <= 1e-9 {
                            if prox > b.prox + 1e-9 {
                                true
                            } else if (prox - b.prox).abs() <= 1e-9 {
                                cand.course.code < b.cand.course.code
                            } else {
                                false
                            }
                        } else {
                            false
                        }
                    }
                };
                if better {
                    best = Some(Pick {
                        name: name.clone(),
                        cand,
                        slots,
                        prox,
                        adjacent,
                    });
                }
            }
            let Some(pick) = best else {
                break;
            };
            used.insert(pick.name);
            for slot in &pick.slots {
                occupied.insert(*slot);
            }
            let mut course = pick.cand.course.clone();
            course.reason = if pick.adjacent {
                "与已有安排同天相邻，通勤/连堂更省时".to_string()
            } else if pick.prox > 0.0 {
                "与已有安排同天且时间较近".to_string()
            } else {
                "学分较高，可用更少课程覆盖学分缺口".to_string()
            };
            total += course.credits;
            chosen.push(course);
        }
        let message = if total + 1e-6 >= gap.remaining {
            format!(
                "按“最少门数 + 时间相近”为「{}」推荐 {} 门、共 {:.1} 学分，可覆盖尚缺的 {:.1} 学分；最终可选范围与学分认定以教务系统为准。",
                gap.category,
                chosen.len(),
                total,
                gap.remaining
            )
        } else if chosen.is_empty() {
            format!(
                "在班级课表与当前选课数据中没有匹配到可推荐的「{}」课程。",
                gap.category
            )
        } else {
            format!(
                "「{}」可匹配到的候选课程有限，仅能推荐 {} 门、共 {:.1} 学分（尚缺 {:.1} 学分）。",
                gap.category,
                chosen.len(),
                total,
                gap.remaining
            )
        };
        out.push(CreditRecommendation {
            category: gap.category.clone(),
            required: gap.required,
            earned: gap.earned,
            gap: gap.remaining,
            recommended_total: total,
            recommended: chosen,
            message,
        });
    }
    out
}

fn day_name_of(week_day: u32) -> String {
    match week_day {
        1 => "周一",
        2 => "周二",
        3 => "周三",
        4 => "周四",
        5 => "周五",
        6 => "周六",
        7 => "周日",
        _ => "",
    }
    .to_string()
}

fn category_from_plan_category(category: &str) -> Option<&'static str> {
    if category.contains("通识选修") {
        Some("通识选修课")
    } else if category.contains("专业选修") {
        Some("专业选修课")
    } else {
        None
    }
}

/// 数据源优先：当前开放选课可以拿到详细课程数据时，直接使用选课数据源
/// （其学分、课程类别、时间安排、容量均为当前批次的权威数据）。
pub fn build_recommendation_from_selection(
    selection: &CourseSelectionData,
    plan: &PlanCompletion,
    own_next_courses: &[Course],
) -> PlanRecommendation {
    let mut fixed_occupied: HashSet<(u32, u32)> = HashSet::new();
    for c in own_next_courses {
        for unit in c.start_section..=c.end_section {
            fixed_occupied.insert((c.day_of_week, unit));
        }
    }
    // 已选/已预选/已分配课程同样占据课表时间，避免推荐冲突。
    for c in &selection.selected_courses {
        for a in &c.arrange_info {
            for unit in a.start_unit..=a.end_unit {
                fixed_occupied.insert((a.week_day, unit));
            }
        }
    }
    let mut candidates: Vec<Candidate> = Vec::new();
    for selected in &selection.electable_courses {
        let is_self = selected
            .electable_type
            .as_deref()
            .map(|t| t == "self")
            .unwrap_or(true);
        let already_elected =
            selected.elected.unwrap_or(false) || selected.pre_elected.unwrap_or(false);
        if !is_self || already_elected || selected.credits <= 0.0 {
            continue;
        }
        let prefix = selected.code.split('.').next().unwrap_or(selected.code.as_str());
        let Some(category) = category_of(selected, prefix) else {
            continue;
        };
        let arrange: Vec<ClassSession> = selected
            .arrange_info
            .iter()
            .map(|a| ClassSession {
                week_day: a.week_day,
                day_name: day_name_of(a.week_day),
                start_unit: a.start_unit,
                end_unit: a.end_unit,
                week_state: a.week_state_digest.clone(),
                room: a.rooms.clone(),
                campus: selected.campus_name.clone(),
            })
            .collect();
        let mut slots = Vec::new();
        for s in &arrange {
            for unit in s.start_unit..=s.end_unit {
                slots.push((s.week_day, unit));
            }
        }
        let teachers: Vec<String> = selected
            .teachers
            .split([',', '，'])
            .map(|t| t.trim().to_string())
            .filter(|t| !t.is_empty())
            .collect();
        candidates.push(Candidate {
            category: category.to_string(),
            slots,
            course: RecommendedCourse {
                code: selected.no.clone(),
                name: selected.name.clone(),
                credits: selected.credits,
                teachers,
                arrange,
                reason: String::new(),
            },
        });
    }
    PlanRecommendation {
        available: true,
        source: "selection".to_string(),
        categories: recommend_for_gaps(plan, &fixed_occupied, &candidates),
        ..Default::default()
    }
}

/// 回退数据源：下学期“班级课表导出” ∩ “我的 > 培养方案（培养计划）”课程。
/// 班级课表教学班代码如 `zx1070032.01`，与培养方案课程代码比较时先去掉
/// `.` 及之后的班级序号，只比较 `zx1070032`；学分取自培养方案。
pub fn build_recommendation_from_program_plan(
    timetable: &ClassTimetable,
    program: &ProgramPlan,
    plan: &PlanCompletion,
    own_next_courses: &[Course],
) -> PlanRecommendation {
    let mut fixed_occupied: HashSet<(u32, u32)> = HashSet::new();
    for c in own_next_courses {
        for unit in c.start_section..=c.end_section {
            fixed_occupied.insert((c.day_of_week, unit));
        }
    }
    let by_code: HashMap<String, &ProgramCourse> = program
        .courses
        .iter()
        .map(|c| (c.code.trim().to_ascii_lowercase(), c))
        .collect();
    let mut candidates: Vec<Candidate> = Vec::new();
    for scheduled in &timetable.courses {
        let base_code = scheduled
            .code
            .split('.')
            .next()
            .unwrap_or(scheduled.code.as_str())
            .trim()
            .to_ascii_lowercase();
        let Some(pc) = by_code.get(&base_code) else {
            continue;
        };
        if pc.required {
            for slot in slot_of(scheduled) {
                fixed_occupied.insert(slot);
            }
            continue;
        }
        let Some(category) = category_from_plan_category(&pc.category) else {
            if pc.category.contains("必修") {
                for slot in slot_of(scheduled) {
                    fixed_occupied.insert(slot);
                }
            }
            continue;
        };
        if pc.credits <= 0.0 {
            continue;
        }
        candidates.push(Candidate {
            category: category.to_string(),
            slots: slot_of(scheduled),
            course: RecommendedCourse {
                code: scheduled.code.clone(),
                name: if pc.name.is_empty() {
                    scheduled.name.clone()
                } else {
                    pc.name.clone()
                },
                credits: pc.credits,
                teachers: scheduled.teachers.clone(),
                arrange: scheduled.arrange.clone(),
                reason: String::new(),
            },
        });
    }
    PlanRecommendation {
        available: true,
        source: "planIntersection".to_string(),
        categories: recommend_for_gaps(plan, &fixed_occupied, &candidates),
        ..Default::default()
    }
}

/// Parses `/eams/myPlan.action` (我的 > 培养计划/培养方案). The main table
/// `planInfoTableNNNN` contains one row per plan course. General elective rows
/// have one extra group column before the course code, so the code column is
/// located by pattern instead of a fixed index.
pub fn parse_program_plan_html(html: &str) -> ProgramPlan {
    static TABLE_RE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"(?is)<table[^>]*id="planInfoTable[^"]*"[^>]*>([\s\S]*?)</table>"#).unwrap()
    });
    static TR_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?is)<tr[^>]*>([\s\S]*?)</tr>").unwrap());
    static TD_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?is)<t[dh][^>]*>([\s\S]*?)</t[dh]>").unwrap());
    static CODE_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"^[A-Za-z]{1,4}\d{5,}$").unwrap());
    static INDEX_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^\d+\s*").unwrap());

    let mut plan = ProgramPlan::default();
    let Some(table) = TABLE_RE.captures(html) else {
        return plan;
    };
    for tr in TR_RE.captures_iter(table.get(1).unwrap().as_str()) {
        let cells: Vec<String> = TD_RE
            .captures_iter(tr.get(1).unwrap().as_str())
            .map(|c| {
                let raw = Regex::new(r"(?is)<br\s*/?>")
                    .unwrap()
                    .replace_all(c.get(1).unwrap().as_str(), " ");
                strip_fragment(&raw)
            })
            .collect();
        if cells.len() < 20 {
            continue;
        }
        let code_idx = (0..cells.len().min(4)).find(|&i| CODE_RE.is_match(cells[i].trim()));
        let Some(ci) = code_idx else {
            continue;
        };
        let Some(credits_raw) = cells.get(ci + 2) else {
            continue;
        };
        let Ok(credits) = credits_raw.trim().parse::<f64>() else {
            continue;
        };
        let Some(required_raw) = cells.get(ci + 18) else {
            continue;
        };
        let mut suggested_semesters = Vec::new();
        for i in 0..8usize {
            if let Some(v) = cells.get(ci + 10 + i) {
                if v.trim() == "√" || v.trim().eq_ignore_ascii_case("y") {
                    suggested_semesters.push((i + 1) as u32);
                }
            }
        }
        let raw_name = cells.get(ci + 1).map(|s| s.trim()).unwrap_or("");
        let name = INDEX_RE.replace(raw_name, "").trim().to_string();
        if name.is_empty() {
            continue;
        }
        plan.courses.push(ProgramCourse {
            code: cells[ci].trim().to_string(),
            name,
            credits,
            category: cells[0].trim().to_string(),
            required: required_raw.trim() == "是",
            suggested_semesters,
        });
    }
    plan
}

#[cfg(test)]
mod tests {
    use super::*;

    fn session(day: u32, start: u32, end: u32, week: &str) -> ClassSession {
        ClassSession {
            week_day: day,
            day_name: ["周一", "周二", "周三", "周四", "周五", "周六", "周日"][(day - 1) as usize]
                .to_string(),
            start_unit: start,
            end_unit: end,
            week_state: week.to_string(),
            room: "a101".to_string(),
            campus: "南校区".to_string(),
        }
    }

    fn scheduled(code: &str, name: &str, day: u32, start: u32, end: u32) -> ScheduledCourse {
        ScheduledCourse {
            code: code.to_string(),
            name: name.to_string(),
            teachers: vec!["测试教师".to_string()],
            arrange: vec![session(day, start, end, "1-18")],
        }
    }

    fn elective(no: &str, name: &str, credits: f64, kind: &str) -> ElectableCourse {
        ElectableCourse {
            id: no.bytes().fold(0i64, |a, b| a + b as i64),
            no: no.to_string(),
            name: name.to_string(),
            code: no.split('.').next().unwrap_or(no).to_string(),
            credits,
            course_type_id: 0,
            course_type_name: kind.to_string(),
            teachers: String::new(),
            campus_name: "南校区".to_string(),
            start_week: 1,
            end_week: 18,
            week_hour: 2.0,
            period: 36.0,
            withdrawable: true,
            remark: String::new(),
            arrange_info: Vec::new(),
            current_count: None,
            limit_count: None,
            min_count: None,
            electable_type: Some("self".to_string()),
            elected: Some(false),
            pre_elected: None,
            newly_elected: None,
        }
    }

    #[test]
    fn parses_rowspan_export_grid() {
        let html = r#"
        <table><tr><td style="font-size: 1.5em;font-weight:bold;text-align:center;">2026-2027学年第二学期</td></tr></table>
        <table width="100%" id="manualArrangeCourseTable" class="gridtable">
          <tr><th>节次</th><th>星期日</th><th>星期一</th><th>星期二</th><th>星期三</th><th>星期四</th><th>星期五</th><th>星期六</th></tr>
          <tr><td>第1节</td><td></td><td></td><td rowspan="2">
            监察法学        (zx1070032.01)
            (吴腾)
            <br>
            (1-18  aj24(南校区))
          </td><td></td><td></td><td></td><td></td></tr>
          <tr><td>第2节</td><td></td><td></td><td></td><td></td><td></td><td></td></tr>
          <tr><td>第3节</td><td></td><td></td><td></td><td></td><td></td><td></td><td></td></tr>
        </table>"#;
        let tt = parse_class_timetable_export(html, 233, "2817");
        assert_eq!(tt.semester_name, "2026-2027学年第二学期");
        assert_eq!(tt.courses.len(), 1);
        let c = &tt.courses[0];
        assert_eq!(c.name, "监察法学");
        assert_eq!(c.code, "zx1070032.01");
        assert_eq!(c.teachers, vec!["吴腾"]);
        assert_eq!(c.arrange.len(), 1);
        let a = &c.arrange[0];
        assert_eq!((a.week_day, a.start_unit, a.end_unit), (3, 1, 2));
        assert_eq!(a.week_state, "1-18");
        assert_eq!(a.room, "aj24");
        assert_eq!(a.campus, "南校区");
    }

    #[test]
    fn picks_next_semester_chronologically() {
        let sems = vec![
            Semester { id: 193, school_year: "2025-2026".into(), name: "1".into() },
            Semester { id: 194, school_year: "2025-2026".into(), name: "2".into() },
            Semester { id: 213, school_year: "2026-2027".into(), name: "1".into() },
            Semester { id: 233, school_year: "2026-2027".into(), name: "2".into() },
        ];
        assert_eq!(next_semester(&sems, 213).unwrap().id, 233);
        assert_eq!(next_semester(&sems, 194).unwrap().id, 213);
        assert!(next_semester(&sems, 233).is_none());
        // 教务把当前学期切到最新的 233 时，推荐目标仍应是 233 本身。
        assert_eq!(target_semester(&sems, 213).unwrap().id, 233);
        assert_eq!(target_semester(&sems, 233).unwrap().id, 233);
    }

    #[test]
    fn compares_selection_window_with_local_clock() {
        let before = parse_local_datetime("2026-12-23 20:30").unwrap();
        let start = "2026-12-24 08:00";
        let end = "2026-12-24 22:00";
        assert!(!within_selection_window_at(start, end, before));
        let inside = parse_local_datetime("2026-12-24 08:00:00").unwrap();
        assert!(within_selection_window_at(start, end, inside));
        let after = parse_local_datetime("2026-12-24 22:01").unwrap();
        assert!(!within_selection_window_at(start, end, after));
        assert!(!within_selection_window_at("", "", before));
    }

    fn with_arrange(mut c: ElectableCourse, day: u32, start: u32, end: u32) -> ElectableCourse {
        c.arrange_info = vec![ArrangeInfo {
            week_day: day,
            start_unit: start,
            end_unit: end,
            week_state_digest: "1-18".into(),
            rooms: "a101".into(),
        }];
        c
    }

    fn sample_plan() -> PlanCompletion {
        PlanCompletion {
            title: "计划完成情况".into(),
            tables: Vec::new(),
            credit_gaps: vec![CreditGap {
                category: "专业选修课".into(),
                required: 18.0,
                earned: 12.0,
                in_progress: 4.0,
                remaining: 2.0,
            }],
        }
    }

    #[test]
    fn selection_source_prefers_adjacent_section_and_avoids_conflicts() {
        let mut required = elective("tb1130010.64", "形势与政策（六）", 0.0, "通识必修课");
        required.electable_type = Some("assign".into());
        required.arrange_info = vec![ArrangeInfo {
            week_day: 3,
            start_unit: 7,
            end_unit: 8,
            week_state_digest: "1-18".into(),
            rooms: "a101".into(),
        }];
        let selection = CourseSelectionData {
            credit_limit: 30.0,
            credits_elected: 10.0,
            selected_courses: vec![required],
            electable_courses: vec![
                with_arrange(elective("zx1070032.01", "冲突课程", 2.0, "专业选修课"), 3, 7, 8),
                with_arrange(elective("zx1040001.01", "周三相邻课程", 2.0, "专业选修课"), 3, 9, 10),
                with_arrange(elective("zx1040002.01", "周一较远课程", 2.0, "专业选修课"), 1, 1, 2),
            ],
            categories: Vec::new(),
            profile_id: "1000".into(),
            query_std_count_url: String::new(),
            pre_elect_ids: Vec::new(),
            is_pre_elect: false,
            can_watch: false,
        };
        let rec = build_recommendation_from_selection(&selection, &sample_plan(), &[]);
        assert!(rec.available);
        assert_eq!(rec.source, "selection");
        assert_eq!(rec.categories.len(), 1);
        let cat = &rec.categories[0];
        assert_eq!(cat.recommended.len(), 1);
        // 与已选必修课周三 7-8 节相邻的是周三 9-10 节；冲突课程被排除。
        assert_eq!(cat.recommended[0].name, "周三相邻课程");
        assert!(cat.recommended[0].reason.contains("相邻"));
        assert!((cat.recommended_total - 2.0).abs() < 1e-9);
    }

    #[test]
    fn fallback_source_uses_timetable_plan_intersection_and_plan_credits() {
        let timetable = ClassTimetable {
            semester_id: 233,
            semester_name: "2026-2027学年第二学期".into(),
            class_id: "2817".into(),
            courses: vec![
                scheduled("tb1130010.64", "形势与政策（六）", 3, 7, 8),
                scheduled("zx1070032.01", "冲突课程", 3, 7, 8),
                scheduled("zx1040001.01", "周三相邻课程", 3, 9, 10),
                scheduled("zx1040002.01", "周一较远课程", 1, 1, 2),
                // 不在培养方案中的教学班必须被忽略。
                scheduled("zx9999999.01", "培养方案外课程", 1, 3, 4),
            ],
        };
        let program = ProgramPlan {
            courses: vec![
                ProgramCourse {
                    code: "tb1130010".into(),
                    name: "形势与政策（六）".into(),
                    credits: 0.0,
                    category: "通识必修课".into(),
                    required: true,
                    suggested_semesters: vec![6],
                },
                ProgramCourse {
                    code: "zx1070032".into(),
                    name: "冲突课程".into(),
                    credits: 2.0,
                    category: "专业选修课".into(),
                    required: false,
                    suggested_semesters: vec![6],
                },
                ProgramCourse {
                    code: "zx1040001".into(),
                    name: "周三相邻课程".into(),
                    credits: 2.0,
                    category: "专业选修课".into(),
                    required: false,
                    suggested_semesters: vec![6],
                },
                ProgramCourse {
                    code: "zx1040002".into(),
                    name: "周一较远课程".into(),
                    credits: 2.0,
                    category: "专业选修课".into(),
                    required: false,
                    suggested_semesters: vec![6],
                },
            ],
        };
        let rec = build_recommendation_from_program_plan(&timetable, &program, &sample_plan(), &[]);
        assert!(rec.available);
        assert_eq!(rec.source, "planIntersection");
        let cat = &rec.categories[0];
        assert_eq!(cat.recommended.len(), 1);
        assert_eq!(cat.recommended[0].name, "周三相邻课程");
        assert!((cat.recommended[0].credits - 2.0).abs() < 1e-9);
        assert!(!cat.recommended.iter().any(|c| c.name == "培养方案外课程"));
    }

    #[test]
    fn parses_program_plan_course_rows_including_extra_group_column() {
        let html = r#"
        <table id="planInfoTable1257" class="planTable">
          <tr><th>分类</th><th>课程代码</th><th>课程名称</th><th>学分</th></tr>
          <tr><td class="group" colspan="2">专业必修课</td><td>zb1140001</td><td class="course">1&nbsp;习近平法治思想概论</td><td class="credit_hour">2</td><td>36</td><td>2</td><td>36</td><td>0</td><td>0</td><td>0</td><td>考试</td><td>√</td><td></td><td></td><td></td><td></td><td></td><td></td><td></td><td>是</td><td>法学院</td><td></td></tr>
          <tr><td class="group" colspan="1">通识选修课</td><td class="group"></td><td>tx1110007</td><td class="course">40 高级英语技能课程二</td><td class="credit_hour">2</td><td>36</td><td>2</td><td>36</td><td>0</td><td>0</td><td>0</td><td>考查</td><td></td><td>√</td><td></td><td></td><td></td><td></td><td></td><td></td><td>否</td><td>外国语学院</td><td></td></tr>
          <tr><td class="group">专业选修课</td><td>zx1070032</td><td class="course">116 监察法学</td><td class="credit_hour">2</td><td>36</td><td>2</td><td>36</td><td>0</td><td>0</td><td>0</td><td>考查</td><td></td><td></td><td></td><td></td><td></td><td>√</td><td></td><td></td><td>否</td><td>法学院</td><td></td></tr>
          <tr><td>通识选修课</td><td>应修学分</td><td>17</td><td>1431</td></tr>
        </table>"#;
        let plan = parse_program_plan_html(html);
        assert_eq!(plan.courses.len(), 3);
        assert_eq!(plan.courses[0].code, "zb1140001");
        assert_eq!(plan.courses[0].name, "习近平法治思想概论");
        assert!(plan.courses[0].required);
        let ge = plan.courses.iter().find(|c| c.code == "tx1110007").unwrap();
        assert_eq!(ge.credits, 2.0);
        assert_eq!(ge.category, "通识选修课");
        assert!(!ge.required);
        let zx = plan.courses.iter().find(|c| c.code == "zx1070032").unwrap();
        assert_eq!(zx.name, "监察法学");
        assert_eq!(zx.category, "专业选修课");
        assert_eq!(zx.suggested_semesters, vec![6]);
    }
}

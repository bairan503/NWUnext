use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Semester {
    pub id: i64,
    pub school_year: String,
    pub name: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SemesterList {
    pub semesters: Vec<Semester>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub current_semester_id: Option<i64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Course {
    pub id: String,
    pub name: String,
    pub teacher: String,
    pub location: String,
    pub day_of_week: u32,
    pub start_section: u32,
    pub end_section: u32,
    pub start_week: u32,
    pub end_week: u32,
    pub week_type: u32,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StudentDetail {
    pub name: String,
    pub student_id: String,
    pub college: String,
    #[serde(flatten)]
    pub extra: BTreeMap<String, String>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanCompletion {
    pub title: String,
    pub tables: Vec<Vec<Vec<String>>>,
    #[serde(default)]
    pub credit_gaps: Vec<CreditGap>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CreditGap {
    pub category: String,
    pub required: f64,
    pub earned: f64,
    /// Credits of courses currently marked 在读/在修. They are not yet passed
    /// but are already being studied, so they must not be counted as still
    /// "missing" for next-semester planning.
    #[serde(default)]
    pub in_progress: f64,
    pub remaining: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FormField {
    pub name: String,
    pub value: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EvaluateTeacher {
    pub id: String,
    pub name: String,
    pub course_name: String,
    pub evaluate_url: String,
    pub evaluated: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EvaluateOption {
    pub value: String,
    pub label: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub proportion: Option<f64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EvaluateQuestion {
    pub name: String,
    pub text: String,
    pub options: Vec<EvaluateOption>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub proportion: Option<f64>,
    #[serde(default = "default_true")]
    pub required: bool,
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SubjectiveQuestion {
    pub name: String,
    pub text: String,
    #[serde(default)]
    pub required: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub max_length: Option<u32>,
    #[serde(default)]
    pub input_type: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EvaluateForm {
    pub teacher_id: String,
    pub teacher_name: String,
    pub course_name: String,
    pub form_action: String,
    pub hidden_fields: Vec<FormField>,
    pub questions: Vec<EvaluateQuestion>,
    pub remark_name: String,
    #[serde(default)]
    pub subjective_questions: Vec<SubjectiveQuestion>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EvaluateResult {
    pub teacher: String,
    pub success: bool,
    pub message: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EvaluateSubmission {
    pub form_action: String,
    pub hidden_fields: Vec<FormField>,
    pub questions: Vec<EvaluateQuestion>,
    pub answers: BTreeMap<String, String>,
    pub remark_name: String,
    pub remark_value: String,
    #[serde(default)]
    pub subjective_answers: Vec<FormField>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EvaluationOutcome {
    pub success: bool,
    pub message: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AutoEvaluateOutcome {
    pub success: bool,
    pub message: String,
    pub results: Vec<EvaluateResult>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CourseSelectionInfo {
    pub title: String,
    pub open_time: String,
    pub close_time: String,
    pub withdraw_open_time: String,
    pub withdraw_close_time: String,
    pub restrictions: Vec<String>,
    pub profile_id: String,
    pub profile_url: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ArrangeInfo {
    pub week_day: u32,
    pub start_unit: u32,
    pub end_unit: u32,
    pub week_state_digest: String,
    pub rooms: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ElectableCourse {
    pub id: i64,
    pub no: String,
    pub name: String,
    pub code: String,
    pub credits: f64,
    pub course_type_id: i64,
    pub course_type_name: String,
    pub teachers: String,
    pub campus_name: String,
    pub start_week: u32,
    pub end_week: u32,
    pub week_hour: f64,
    pub period: f64,
    pub withdrawable: bool,
    pub remark: String,
    pub arrange_info: Vec<ArrangeInfo>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub current_count: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub limit_count: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub min_count: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub electable_type: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub elected: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pre_elected: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub newly_elected: Option<bool>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CourseOption {
    pub code: String,
    pub name: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CourseCategory {
    pub id: String,
    pub name: String,
    pub parent_node: String,
    pub level: i32,
    pub courses: Vec<CourseOption>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CourseSelectionData {
    pub credit_limit: f64,
    pub credits_elected: f64,
    pub selected_courses: Vec<ElectableCourse>,
    pub electable_courses: Vec<ElectableCourse>,
    pub categories: Vec<CourseCategory>,
    pub profile_id: String,
    pub query_std_count_url: String,
    pub pre_elect_ids: Vec<String>,
    pub is_pre_elect: bool,
    /// Only an explicitly identified regular round with a valid counts feed.
    #[serde(default)]
    pub can_watch: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CourseOperationResult {
    pub success: bool,
    pub message: String,
    pub status: String,
    #[serde(rename = "retryAfter", skip_serializing_if = "Option::is_none")]
    pub retry_after: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub acc: Option<i64>,
}

// ==================== 班级课表 / 选课推荐 ====================

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClassSession {
    pub week_day: u32,
    pub day_name: String,
    pub start_unit: u32,
    pub end_unit: u32,
    #[serde(default)]
    pub week_state: String,
    pub room: String,
    pub campus: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ScheduledCourse {
    pub code: String,
    pub name: String,
    pub teachers: Vec<String>,
    pub arrange: Vec<ClassSession>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClassTimetable {
    pub semester_id: i64,
    pub semester_name: String,
    pub class_id: String,
    pub courses: Vec<ScheduledCourse>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProgramCourse {
    pub code: String,
    pub name: String,
    pub credits: f64,
    /// 课程分类，如 通识选修课 / 专业选修课 / 通识必修课
    pub category: String,
    #[serde(default)]
    pub required: bool,
    #[serde(default)]
    pub suggested_semesters: Vec<u32>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProgramPlan {
    #[serde(default)]
    pub courses: Vec<ProgramCourse>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RecommendedCourse {
    pub code: String,
    pub name: String,
    pub credits: f64,
    pub teachers: Vec<String>,
    pub arrange: Vec<ClassSession>,
    pub reason: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CreditRecommendation {
    pub category: String,
    pub required: f64,
    pub earned: f64,
    pub gap: f64,
    pub recommended_total: f64,
    pub recommended: Vec<RecommendedCourse>,
    pub message: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanRecommendation {
    pub available: bool,
    #[serde(default)]
    pub reason: String,
    /// "selection"：直接使用当前开放选课数据；"planIntersection"：班级课表导出 ∩ 培养方案课程。
    #[serde(default)]
    pub source: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub next_semester_id: Option<i64>,
    #[serde(default)]
    pub next_semester_name: String,
    #[serde(default)]
    pub open_time: String,
    #[serde(default)]
    pub close_time: String,
    #[serde(default)]
    pub categories: Vec<CreditRecommendation>,
}

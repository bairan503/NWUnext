int _int(dynamic v, [int fallback = 0]) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

double _double(dynamic v, [double fallback = 0]) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? fallback;
  return fallback;
}

String _str(dynamic v, [String fallback = '']) {
  if (v == null) return fallback;
  return v.toString();
}

class Semester {
  Semester({required this.id, required this.schoolYear, required this.name});
  final int id;
  final String schoolYear;
  final String name;

  factory Semester.fromJson(Map<String, dynamic> j) => Semester(
        id: _int(j['id']),
        schoolYear: _str(j['schoolYear']),
        name: _str(j['name']),
      );

  String get label => '$schoolYear 学年第$name学期';
}

class Course {
  Course({
    required this.id,
    required this.name,
    required this.teacher,
    required this.location,
    required this.dayOfWeek,
    required this.startSection,
    required this.endSection,
    required this.startWeek,
    required this.endWeek,
    required this.weekType,
  });
  final String id;
  final String name;
  final String teacher;
  final String location;
  final int dayOfWeek; // 1 = Monday ... 7 = Sunday
  final int startSection;
  final int endSection;
  final int startWeek;
  final int endWeek;
  final int weekType; // 1 continuous, 2 odd, 3 even

  factory Course.fromJson(Map<String, dynamic> j) => Course(
        id: _str(j['id']),
        name: _str(j['name']),
        teacher: _str(j['teacher']),
        location: _str(j['location']),
        dayOfWeek: _int(j['dayOfWeek'], 1),
        startSection: _int(j['startSection'], 1),
        endSection: _int(j['endSection'], 1),
        startWeek: _int(j['startWeek']),
        endWeek: _int(j['endWeek']),
        weekType: _int(j['weekType'], 1),
      );

  String get weekTypeLabel =>
      weekType == 2 ? '(单周)' : weekType == 3 ? '(双周)' : '';
}

class StudentDetail {
  StudentDetail({
    required this.name,
    required this.studentId,
    required this.college,
    required this.extra,
  });
  final String name;
  final String studentId;
  final String college;
  final Map<String, String> extra;

  factory StudentDetail.fromJson(Map<String, dynamic> j) {
    final extra = <String, String>{};
    for (final e in j.entries) {
      if (e.key == 'name' || e.key == 'studentId' || e.key == 'college') {
        continue;
      }
      if (e.value is String) extra[e.key] = e.value as String;
    }
    return StudentDetail(
      name: _str(j['name']),
      studentId: _str(j['studentId']),
      college: _str(j['college']),
      extra: extra,
    );
  }
}

class PlanCompletion {
  PlanCompletion({required this.title, required this.tables, this.creditGaps = const []});
  final String title;
  final List<List<List<String>>> tables;
  final List<CreditGap> creditGaps;

  factory PlanCompletion.fromJson(Map<String, dynamic> j) {
    final tables = <List<List<String>>>[];
    for (final t in (j['tables'] as List<dynamic>? ?? const [])) {
      final rows = <List<String>>[];
      for (final r in (t as List<dynamic>)) {
        rows.add((r as List<dynamic>).map((c) => _str(c)).toList());
      }
      tables.add(rows);
    }
    final gaps = (j['creditGaps'] as List<dynamic>? ?? const [])
        .map((e) => CreditGap.fromJson(e as Map<String, dynamic>))
        .toList();
    return PlanCompletion(title: _str(j['title']), tables: tables, creditGaps: gaps);
  }
}

class CreditGap {
  CreditGap({
    required this.category,
    required this.required,
    required this.earned,
    required this.inProgress,
    required this.remaining,
  });
  final String category;
  final double required;
  final double earned;
  final double inProgress;
  final double remaining;

  factory CreditGap.fromJson(Map<String, dynamic> j) => CreditGap(
        category: _str(j['category']),
        required: _double(j['required']),
        earned: _double(j['earned']),
        inProgress: _double(j['inProgress']),
        remaining: _double(j['remaining']),
      );

  Map<String, dynamic> toJson() => {
        'category': category,
        'required': required,
        'earned': earned,
        'inProgress': inProgress,
        'remaining': remaining,
      };
}

class FormField {
  FormField({required this.name, required this.value});
  final String name;
  final String value;

  factory FormField.fromJson(Map<String, dynamic> j) =>
      FormField(name: _str(j['name']), value: _str(j['value']));
  Map<String, dynamic> toJson() => {'name': name, 'value': value};
}

class EvaluateTeacher {
  EvaluateTeacher({
    required this.id,
    required this.name,
    required this.courseName,
    required this.evaluateUrl,
    required this.evaluated,
  });
  final String id;
  final String name;
  final String courseName;
  final String evaluateUrl;
  final bool evaluated;

  factory EvaluateTeacher.fromJson(Map<String, dynamic> j) => EvaluateTeacher(
        id: _str(j['id']),
        name: _str(j['name']),
        courseName: _str(j['courseName']),
        evaluateUrl: _str(j['evaluateUrl']),
        evaluated: j['evaluated'] == true,
      );
}

class EvaluateOption {
  EvaluateOption({required this.value, required this.label, this.proportion});
  final String value;
  final String label;
  final double? proportion;

  factory EvaluateOption.fromJson(Map<String, dynamic> j) => EvaluateOption(
        value: _str(j['value']),
        label: _str(j['label']),
        proportion: j['proportion'] == null ? null : _double(j['proportion']),
      );
  Map<String, dynamic> toJson() => {
        'value': value,
        'label': label,
        if (proportion != null) 'proportion': proportion,
      };
}

class EvaluateQuestion {
  EvaluateQuestion({
    required this.name,
    required this.text,
    required this.options,
    this.proportion,
    this.required = true,
  });
  final String name;
  final String text;
  final List<EvaluateOption> options;
  final double? proportion;
  final bool required;

  factory EvaluateQuestion.fromJson(Map<String, dynamic> j) => EvaluateQuestion(
        name: _str(j['name']),
        text: _str(j['text']),
        options: (j['options'] as List<dynamic>? ?? const [])
            .map((e) => EvaluateOption.fromJson(e as Map<String, dynamic>))
            .toList(),
        proportion: j['proportion'] == null ? null : _double(j['proportion']),
        required: j['required'] != false,
      );
  Map<String, dynamic> toJson() => {
        'name': name,
        'text': text,
        'options': options.map((e) => e.toJson()).toList(),
        if (proportion != null) 'proportion': proportion,
        'required': required,
      };
}

class SubjectiveQuestion {
  SubjectiveQuestion({
    required this.name,
    required this.text,
    this.required = false,
    this.maxLength,
    this.inputType = 'text',
  });
  final String name;
  final String text;
  final bool required;
  final int? maxLength;
  final String inputType;

  factory SubjectiveQuestion.fromJson(Map<String, dynamic> j) => SubjectiveQuestion(
        name: _str(j['name']),
        text: _str(j['text']),
        required: j['required'] == true,
        maxLength: j['maxLength'] == null ? null : _int(j['maxLength']),
        inputType: _str(j['inputType'], 'text'),
      );
}

class EvaluateForm {
  EvaluateForm({
    required this.teacherName,
    required this.courseName,
    required this.formAction,
    required this.hiddenFields,
    required this.questions,
    required this.remarkName,
    this.subjectiveQuestions = const [],
  });
  final String teacherName;
  final String courseName;
  final String formAction;
  final List<FormField> hiddenFields;
  final List<EvaluateQuestion> questions;
  final String remarkName;
  final List<SubjectiveQuestion> subjectiveQuestions;

  factory EvaluateForm.fromJson(Map<String, dynamic> j) => EvaluateForm(
        teacherName: _str(j['teacherName']),
        courseName: _str(j['courseName']),
        formAction: _str(j['formAction']),
        hiddenFields: (j['hiddenFields'] as List<dynamic>? ?? const [])
            .map((e) => FormField.fromJson(e as Map<String, dynamic>))
            .toList(),
        questions: (j['questions'] as List<dynamic>? ?? const [])
            .map((e) => EvaluateQuestion.fromJson(e as Map<String, dynamic>))
            .toList(),
        remarkName: _str(j['remarkName']),
        subjectiveQuestions: (j['subjectiveQuestions'] as List<dynamic>? ?? const [])
            .map((e) => SubjectiveQuestion.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class EvaluateSubmission {
  EvaluateSubmission({
    required this.formAction,
    required this.hiddenFields,
    required this.questions,
    required this.answers,
    this.remarkName = '',
    this.remarkValue = '老师教学认真负责，课堂内容丰富，收获很大。',
    this.subjectiveAnswers = const [],
  });
  final String formAction;
  final List<FormField> hiddenFields;
  final List<EvaluateQuestion> questions;
  final Map<String, String> answers;
  final String remarkName;
  final String remarkValue;
  final List<FormField> subjectiveAnswers;

  Map<String, dynamic> toJson() => {
        'formAction': formAction,
        'hiddenFields': hiddenFields.map((e) => e.toJson()).toList(),
        'questions': questions.map((e) => e.toJson()).toList(),
        'answers': answers,
        'remarkName': remarkName,
        'remarkValue': remarkValue,
        'subjectiveAnswers': subjectiveAnswers.map((e) => e.toJson()).toList(),
      };
}

class EvaluationOutcome {
  EvaluationOutcome({required this.success, required this.message});
  final bool success;
  final String message;
  factory EvaluationOutcome.fromJson(Map<String, dynamic> j) =>
      EvaluationOutcome(
        success: j['success'] == true,
        message: _str(j['message']),
      );
}

class EvaluateResult {
  EvaluateResult({required this.teacher, required this.success, required this.message});
  final String teacher;
  final bool success;
  final String message;
  factory EvaluateResult.fromJson(Map<String, dynamic> j) => EvaluateResult(
        teacher: _str(j['teacher']),
        success: j['success'] == true,
        message: _str(j['message']),
      );
}

class AutoEvaluateOutcome {
  AutoEvaluateOutcome({required this.success, required this.message, required this.results});
  final bool success;
  final String message;
  final List<EvaluateResult> results;
  factory AutoEvaluateOutcome.fromJson(Map<String, dynamic> j) => AutoEvaluateOutcome(
        success: j['success'] == true,
        message: _str(j['message']),
        results: (j['results'] as List<dynamic>? ?? const [])
            .map((e) => EvaluateResult.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class CourseSelectionInfo {
  CourseSelectionInfo({
    required this.title,
    required this.openTime,
    required this.closeTime,
    required this.withdrawOpenTime,
    required this.withdrawCloseTime,
    required this.restrictions,
    required this.profileId,
    required this.profileUrl,
  });
  final String title;
  final String openTime;
  final String closeTime;
  final String withdrawOpenTime;
  final String withdrawCloseTime;
  final List<String> restrictions;
  final String profileId;
  final String profileUrl;

  factory CourseSelectionInfo.fromJson(Map<String, dynamic> j) => CourseSelectionInfo(
        title: _str(j['title']),
        openTime: _str(j['openTime']),
        closeTime: _str(j['closeTime']),
        withdrawOpenTime: _str(j['withdrawOpenTime']),
        withdrawCloseTime: _str(j['withdrawCloseTime']),
        restrictions: (j['restrictions'] as List<dynamic>? ?? const []).map(_str).toList(),
        profileId: _str(j['profileId']),
        profileUrl: _str(j['profileUrl']),
      );
}

class ArrangeInfo {
  ArrangeInfo({
    required this.weekDay,
    required this.startUnit,
    required this.endUnit,
    required this.weekStateDigest,
    required this.rooms,
  });
  final int weekDay;
  final int startUnit;
  final int endUnit;
  final String weekStateDigest;
  final String rooms;

  factory ArrangeInfo.fromJson(Map<String, dynamic> j) => ArrangeInfo(
        weekDay: _int(j['weekDay']),
        startUnit: _int(j['startUnit']),
        endUnit: _int(j['endUnit']),
        weekStateDigest: _str(j['weekStateDigest']),
        rooms: _str(j['rooms']),
      );
}

class ElectableCourse {
  ElectableCourse({
    required this.id,
    required this.no,
    required this.name,
    required this.code,
    required this.credits,
    required this.courseTypeName,
    required this.teachers,
    required this.campusName,
    required this.startWeek,
    required this.endWeek,
    required this.withdrawable,
    required this.remark,
    required this.arrangeInfo,
    this.currentCount,
    this.limitCount,
    this.electableType,
    this.elected = false,
    this.preElected = false,
  });
  final int id;
  final String no;
  final String name;
  final String code;
  final double credits;
  final String courseTypeName;
  final String teachers;
  final String campusName;
  final int startWeek;
  final int endWeek;
  final bool withdrawable;
  final String remark;
  final List<ArrangeInfo> arrangeInfo;
  final int? currentCount;
  final int? limitCount;
  final String? electableType;
  final bool elected;
  final bool preElected;

  factory ElectableCourse.fromJson(Map<String, dynamic> j) => ElectableCourse(
        id: _int(j['id']),
        no: _str(j['no']),
        name: _str(j['name']),
        code: _str(j['code']),
        credits: _double(j['credits']),
        courseTypeName: _str(j['courseTypeName']),
        teachers: _str(j['teachers']),
        campusName: _str(j['campusName']),
        startWeek: _int(j['startWeek']),
        endWeek: _int(j['endWeek']),
        withdrawable: j['withdrawable'] == true,
        remark: _str(j['remark']),
        arrangeInfo: (j['arrangeInfo'] as List<dynamic>? ?? const [])
            .map((e) => ArrangeInfo.fromJson(e as Map<String, dynamic>))
            .toList(),
        currentCount: j['currentCount'] == null ? null : _int(j['currentCount']),
        limitCount: j['limitCount'] == null ? null : _int(j['limitCount']),
        electableType: j['electableType'] as String?,
        elected: j['elected'] == true,
        preElected: j['preElected'] == true,
      );

  /// Courses that can be picked in the current round and are not yet chosen.
  bool get canElect => electableType == 'self' && !elected && !preElected;
}

class CourseOption {
  CourseOption({required this.code, required this.name});
  final String code;
  final String name;
  factory CourseOption.fromJson(Map<String, dynamic> j) =>
      CourseOption(code: _str(j['code']), name: _str(j['name']));
}

class CourseCategory {
  CourseCategory({
    required this.id,
    required this.name,
    required this.parentNode,
    required this.level,
    required this.courses,
  });
  final String id;
  final String name;
  final String parentNode;
  final int level;
  final List<CourseOption> courses;
  factory CourseCategory.fromJson(Map<String, dynamic> j) => CourseCategory(
        id: _str(j['id']),
        name: _str(j['name']),
        parentNode: _str(j['parentNode']),
        level: _int(j['level']),
        courses: (j['courses'] as List<dynamic>? ?? const [])
            .map((e) => CourseOption.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class CourseSelectionData {
  CourseSelectionData({
    required this.creditLimit,
    required this.creditsElected,
    required this.selectedCourses,
    required this.electableCourses,
    required this.categories,
    required this.profileId,
    required this.preElectIds,
    required this.isPreElect,
    this.canWatch = false,
  });
  final double creditLimit;
  final double creditsElected;
  final List<ElectableCourse> selectedCourses;
  final List<ElectableCourse> electableCourses;
  final List<CourseCategory> categories;
  final String profileId;
  final List<String> preElectIds;
  final bool isPreElect;
  final bool canWatch;

  factory CourseSelectionData.fromJson(Map<String, dynamic> j) => CourseSelectionData(
        creditLimit: _double(j['creditLimit']),
        creditsElected: _double(j['creditsElected']),
        selectedCourses: (j['selectedCourses'] as List<dynamic>? ?? const [])
            .map((e) => ElectableCourse.fromJson(e as Map<String, dynamic>))
            .toList(),
        electableCourses: (j['electableCourses'] as List<dynamic>? ?? const [])
            .map((e) => ElectableCourse.fromJson(e as Map<String, dynamic>))
            .toList(),
        categories: (j['categories'] as List<dynamic>? ?? const [])
            .map((e) => CourseCategory.fromJson(e as Map<String, dynamic>))
            .toList(),
        profileId: _str(j['profileId']),
        preElectIds: (j['preElectIds'] as List<dynamic>? ?? const []).map(_str).toList(),
        isPreElect: j['isPreElect'] == true,
        canWatch: j['canWatch'] == true && j['isPreElect'] == false,
      );
}

class CourseOperationResult {
  CourseOperationResult({required this.success, required this.message, this.acc, this.status = 'unknown', this.retryAfter});
  final bool success;
  final String message;
  final String status;
  final int? retryAfter;
  final int? acc;
  factory CourseOperationResult.fromJson(Map<String, dynamic> j) =>
      CourseOperationResult(
        success: j['success'] == true,
        message: _str(j['message']),
        acc: j['acc'] == null ? null : _int(j['acc']),
        status: _str(j['status'], j['success'] == true ? 'ok' : 'unknown'),
        retryAfter: (j['retryAfter'] as num?)?.toInt(),
      );
}

typedef SeatCount = ({int used, int limit});

class SeatUpdate {
  const SeatUpdate(this.counts, {this.error});
  final Map<int, SeatCount> counts;
  final CourseOperationResult? error;

  factory SeatUpdate.fromJson(Map<String, dynamic> json) {
    final entries = json['counts'];
    if (entries is! Map) {
      return SeatUpdate(const {}, error: CourseOperationResult.fromJson(json));
    }
    final counts = <int, SeatCount>{};
    for (final item in entries.entries) {
      final id = int.tryParse(item.key.toString());
      final row = item.value;
      if (id == null || row is! Map) continue;
      final used = row['sc'];
      final limit = row['lc'];
      if (used is int && used >= 0 && limit is int && limit > 0) {
        counts[id] = (used: used, limit: limit);
      }
    }
    return SeatUpdate(counts);
  }
}

class SavedAccountInfo {
  SavedAccountInfo({required this.username, required this.displayName, required this.isActive});
  final String username;
  final String displayName;
  final bool isActive;

  factory SavedAccountInfo.fromJson(Map<String, dynamic> j) => SavedAccountInfo(
        username: _str(j['username']),
        displayName: _str(j['displayName']),
        isActive: j['isActive'] == true,
      );
}

class SavedAccountsState {
  SavedAccountsState({required this.accounts, this.activeUsername, required this.autoLogin});
  final List<SavedAccountInfo> accounts;
  final String? activeUsername;
  final bool autoLogin;

  factory SavedAccountsState.fromJson(Map<String, dynamic> j) => SavedAccountsState(
        accounts: (j['accounts'] as List<dynamic>? ?? const [])
            .map((e) => SavedAccountInfo.fromJson(e as Map<String, dynamic>))
            .toList(),
        activeUsername: j['activeUsername'] as String?,
        autoLogin: j['autoLogin'] == true,
      );
}

class CourseSession {
  CourseSession({
    required this.weekDay,
    required this.dayName,
    required this.startUnit,
    required this.endUnit,
    required this.weekState,
    required this.room,
    required this.campus,
  });
  final int weekDay;
  final String dayName;
  final int startUnit;
  final int endUnit;
  final String weekState;
  final String room;
  final String campus;

  factory CourseSession.fromJson(Map<String, dynamic> j) => CourseSession(
        weekDay: _int(j['weekDay']),
        dayName: _str(j['dayName']),
        startUnit: _int(j['startUnit']),
        endUnit: _int(j['endUnit']),
        weekState: _str(j['weekState']),
        room: _str(j['room']),
        campus: _str(j['campus']),
      );

  String get rangeLabel => startUnit == endUnit ? '第$startUnit节' : '第$startUnit-$endUnit节';
}

class RecommendedCourse {
  RecommendedCourse({
    required this.code,
    required this.name,
    required this.credits,
    required this.teachers,
    required this.arrange,
    required this.reason,
  });
  final String code;
  final String name;
  final double credits;
  final List<String> teachers;
  final List<CourseSession> arrange;
  final String reason;

  factory RecommendedCourse.fromJson(Map<String, dynamic> j) => RecommendedCourse(
        code: _str(j['code']),
        name: _str(j['name']),
        credits: _double(j['credits']),
        teachers: (j['teachers'] as List<dynamic>? ?? const []).map(_str).toList(),
        arrange: (j['arrange'] as List<dynamic>? ?? const [])
            .map((e) => CourseSession.fromJson(e as Map<String, dynamic>))
            .toList(),
        reason: _str(j['reason']),
      );
}

class CreditRecommendation {
  CreditRecommendation({
    required this.category,
    required this.required,
    required this.earned,
    required this.gap,
    required this.recommendedTotal,
    required this.recommended,
    required this.message,
  });
  final String category;
  final double required;
  final double earned;
  final double gap;
  final double recommendedTotal;
  final List<RecommendedCourse> recommended;
  final String message;

  factory CreditRecommendation.fromJson(Map<String, dynamic> j) => CreditRecommendation(
        category: _str(j['category']),
        required: _double(j['required']),
        earned: _double(j['earned']),
        gap: _double(j['gap']),
        recommendedTotal: _double(j['recommendedTotal']),
        recommended: (j['recommended'] as List<dynamic>? ?? const [])
            .map((e) => RecommendedCourse.fromJson(e as Map<String, dynamic>))
            .toList(),
        message: _str(j['message']),
      );
}

class PlanRecommendation {
  PlanRecommendation({
    required this.available,
    required this.reason,
    this.source = '',
    this.nextSemesterId,
    required this.nextSemesterName,
    required this.openTime,
    required this.closeTime,
    required this.categories,
  });
  final bool available;
  final String reason;
  final String source;
  final int? nextSemesterId;
  final String nextSemesterName;
  final String openTime;
  final String closeTime;
  final List<CreditRecommendation> categories;

  factory PlanRecommendation.fromJson(Map<String, dynamic> j) => PlanRecommendation(
        available: j['available'] == true,
        reason: _str(j['reason']),
        source: _str(j['source']),
        nextSemesterId: j['nextSemesterId'] == null ? null : _int(j['nextSemesterId']),
        nextSemesterName: _str(j['nextSemesterName']),
        openTime: _str(j['openTime']),
        closeTime: _str(j['closeTime']),
        categories: (j['categories'] as List<dynamic>? ?? const [])
            .map((e) => CreditRecommendation.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

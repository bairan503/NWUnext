import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models.dart';

class ApiException implements Exception {
  ApiException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Shared application-wide API client.
final NwuApi api = NwuApi();

/// Talks to the local Rust host (`nwu-host`). On the web build [Uri.base] is
/// the loopback address the host serves the UI from, so `/api/invoke` is
/// same-origin and no CORS handling is required.
class NwuApi {
  NwuApi({String? baseUrl}) : baseUrl = baseUrl ?? Uri.base.origin;

  final String baseUrl;
  final http.Client _http = http.Client();
  int _seq = 0;
  bool loggedIn = false;
  String username = '';

  Future<dynamic> invoke(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async {
    final uri = Uri.parse('$baseUrl/api/invoke');
    http.Response resp;
    try {
      resp = await _http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'id': ++_seq,
              'method': method,
              'params': params,
            }),
          )
          .timeout(const Duration(seconds: 180));
    } on TimeoutException {
      throw ApiException('请求超时，请检查网络后重试');
    } catch (e) {
      throw ApiException('无法连接本地服务：$e');
    }
    Map<String, dynamic> envelope;
    try {
      envelope = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      throw ApiException('本地服务返回了无法解析的响应（HTTP ${resp.statusCode}）');
    }
    if (envelope['ok'] == true) return envelope['data'];
    throw ApiException(envelope['error']?.toString() ?? '请求失败');
  }

  Future<void> login(String user, String password, {bool remember = true}) async {
    await invoke('login', {
      'username': user,
      'password': password,
      'remember': remember,
    });
    loggedIn = true;
    username = user;
  }

  Future<SavedAccountsState> fetchSavedAccounts() async {
    final data = await invoke('getSavedAccounts');
    return SavedAccountsState.fromJson(data as Map<String, dynamic>);
  }

  /// Restores the EAMS session from the DPAPI-encrypted local vault. Pass
  /// [username] to log into a chosen saved account when switching accounts;
  /// omit it to resume the last remembered account.
  Future<String?> autoLogin({String? username}) async {
    final data = await invoke('autoLogin', {
      'username': ?username,
    }) as Map<String, dynamic>;
    if (data['loggedIn'] == true) {
      loggedIn = true;
      this.username = (data['username'] ?? username ?? '').toString();
      return this.username;
    }
    return null;
  }

  Future<void> logout({bool keepSession = false}) async {
    try {
      await invoke('logout', {if (keepSession) 'keepSession': true});
    } catch (_) {
      // Local state must still be cleared even if the host is unreachable.
    }
    loggedIn = false;
    username = '';
  }

  Future<List<Semester>> fetchSemesters() async {
    final data = await invoke('fetchSemesters') as Map<String, dynamic>;
    final list = data['semesters'] as List<dynamic>? ?? const [];
    return list.map((e) => Semester.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<({List<Semester> semesters, int? currentSemesterId})>
      fetchSemesterList() async {
    final data = await invoke('fetchSemesters') as Map<String, dynamic>;
    final list = data['semesters'] as List<dynamic>? ?? const [];
    return (
      semesters: list
          .map((e) => Semester.fromJson(e as Map<String, dynamic>))
          .toList(),
      currentSemesterId: (data['currentSemesterId'] as num?)?.toInt(),
    );
  }

  Future<List<Course>> fetchCourseTable(int? semesterId) async {
    final data = await invoke(
      'fetchCourseTable',
      {'semesterId': ?semesterId},
    );
    return (data as List<dynamic>)
        .map((e) => Course.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<StudentDetail> fetchStudentDetail() async {
    return StudentDetail.fromJson(
      await invoke('fetchStudentDetail') as Map<String, dynamic>,
    );
  }

  Future<PlanCompletion> fetchPlanCompletion() async {
    return PlanCompletion.fromJson(
      await invoke('fetchPlanCompletion') as Map<String, dynamic>,
    );
  }

  Future<List<EvaluateTeacher>> fetchEvaluateList(int? semesterId) async {
    final data = await invoke(
      'fetchEvaluateList',
      {'semesterId': ?semesterId},
    );
    return (data as List<dynamic>)
        .map((e) => EvaluateTeacher.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<EvaluateForm?> fetchEvaluateForm(String url) async {
    final data = await invoke('fetchEvaluateForm', {'url': url});
    if (data == null) return null;
    return EvaluateForm.fromJson(data as Map<String, dynamic>);
  }

  Future<EvaluationOutcome> submitEvaluate(EvaluateSubmission submission) async {
    final data = await invoke('submitEvaluate', submission.toJson());
    return EvaluationOutcome.fromJson(data as Map<String, dynamic>);
  }

  Future<AutoEvaluateOutcome> autoEvaluateAll() async {
    final data = await invoke('autoEvaluateAll');
    return AutoEvaluateOutcome.fromJson(data as Map<String, dynamic>);
  }

  Future<CourseSelectionInfo> fetchCourseSelectionInfo() async {
    final data = await invoke('fetchCourseSelectionInfo');
    return CourseSelectionInfo.fromJson(data as Map<String, dynamic>);
  }

  Future<CourseSelectionData> fetchCourseSelectionData(String profileUrl) async {
    final data = await invoke('fetchCourseSelectionData', {
      'profileUrl': profileUrl,
    });
    return CourseSelectionData.fromJson(data as Map<String, dynamic>);
  }

  Future<PlanRecommendation> fetchPlanRecommendation({PlanCompletion? plan}) async {
    final data = await invoke('fetchPlanRecommendation', {
      if (plan != null)
        'creditGaps': plan.creditGaps.map((e) => e.toJson()).toList(),
    });
    return PlanRecommendation.fromJson(data as Map<String, dynamic>);
  }

  Future<SeatUpdate> fetchCourseCounts(String profileId, List<int> ids) async {
    final data = await invoke('fetchCourseCounts', {
      'profileId': profileId,
      'lessonIds': ids,
    });
    return SeatUpdate.fromJson(data as Map<String, dynamic>);
  }

  Future<CourseOperationResult> electCourse(String profileId, int lessonId, {bool watching = false}) async {
    final data = await invoke(watching ? 'watchElectCourse' : 'electCourse', {
      'profileId': profileId,
      'lessonId': lessonId,
    });
    return CourseOperationResult.fromJson(data as Map<String, dynamic>);
  }

  Future<CourseOperationResult> withdrawCourse(
    String profileId,
    int lessonId,
  ) async {
    final data = await invoke('withdrawCourse', {
      'profileId': profileId,
      'lessonId': lessonId,
    });
    return CourseOperationResult.fromJson(data as Map<String, dynamic>);
  }
}

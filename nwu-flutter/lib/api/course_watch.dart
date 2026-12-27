import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models.dart';

/// One in-flight request at a time. The next timer starts only after the
/// previous round (including any enrolment attempts) has finished.
class CourseWatch extends ChangeNotifier {
  CourseWatch({
    required this.data,
    required this.readSeats,
    required this.submit,
    required this.onExpired,
    this.open,
    this.close,
  });

  final CourseSelectionData data;
  final Future<SeatUpdate> Function(String, List<int>) readSeats;
  final Future<CourseOperationResult> Function(String, int) submit;
  final VoidCallback onExpired;
  final DateTime? open;
  final DateTime? close;
  final targets = <int, ElectableCourse>{};
  final counts = <int, SeatCount>{};
  final results = <int, String>{};
  final successes = <int>{};
  final _waiting = <int>{};
  Timer? _timer;
  Timer? _deadline;
  bool _disposed = false;
  bool running = false;
  bool busy = false;
  int interval = 15;
  int _failures = 0;
  DateTime? _cooldownUntil;
  String status = '添加目标教学班，再确认自动选课';
  DateTime? checkedAt;
  DateTime? nextCheck;
  int? submitting;

  bool get locked => running || busy;
  int get remaining => _waiting.length;
  bool isWaiting(int id) => _waiting.contains(id);
  bool get inWindow {
    final now = DateTime.now();
    return (open == null || !now.isBefore(open!)) &&
        (close == null || now.isBefore(close!));
  }

  bool eligible(ElectableCourse course) =>
      data.canWatch && !data.isPreElect && course.canElect && course.id > 0 &&
      !data.selectedCourses.any((s) => s.id == course.id);

  void toggle(ElectableCourse course) {
    if (locked) return;
    final id = course.id;
    if (targets.remove(id) != null) {
      results.remove(id);
      counts.remove(id);
      successes.remove(id);
      _waiting.remove(id);
    } else if (eligible(course)) {
      targets[id] = course;
      _waiting.add(id);
    }
    if (targets.isEmpty) {
      status = '添加目标教学班，再确认自动选课';
    } else if (_waiting.isNotEmpty) {
      status = '$remaining 个教学班等待开始';
    }
    notifyListeners();
  }

  void setInterval(int seconds) {
    if (locked || seconds < 5 || seconds > 300) return;
    interval = seconds;
    notifyListeners();
  }

  void start() {
    if (_disposed || locked || _waiting.isEmpty || !data.canWatch || data.isPreElect) return;
    if (!inWindow) {
      stop('当前不在选课开放时间内');
      return;
    }
    final cooldown = _cooldownUntil?.difference(DateTime.now());
    if (cooldown != null && !cooldown.isNegative) {
      stop('教务系统冷却中，请在 ${cooldown.inSeconds + 1} 秒后再开始');
      return;
    }
    _failures = 0;
    running = true;
    if (close != null) {
      _deadline = Timer(close!.difference(DateTime.now()), () => stop('选课时间已结束'));
    }
    unawaited(_poll());
  }

  void stop([String reason = '已停止蹲课']) {
    _timer?.cancel();
    _deadline?.cancel();
    running = false;
    nextCheck = null;
    status = reason;
    if (!_disposed) notifyListeners();
  }

  bool _canContinue() {
    if (_disposed || !running) return false;
    if (!inWindow) {
      stop('当前不在选课开放时间内');
      return false;
    }
    return true;
  }

  void _schedule(int seconds, String message) {
    if (!_canContinue()) return;
    status = message;
    nextCheck = DateTime.now().add(Duration(seconds: seconds));
    _timer = Timer(Duration(seconds: seconds), _poll);
  }

  void _backoff(String message, [int? retryAfter]) {
    if (!_canContinue()) return;
    _failures++;
    final seconds = math.max(retryAfter ?? 0, interval * (1 << _failures));
    _cooldownUntil = DateTime.now().add(Duration(seconds: seconds.clamp(1, 86400)));
    if (_failures >= 4 || (retryAfter ?? 0) > 3600) {
      stop('蹲课暂时不可用，已停止。$message');
      return;
    }
    _schedule(seconds, '$message · 已退避，$seconds 秒后重试（$_failures/4）');
  }

  void _expire() {
    stop('登录已过期');
    if (!_disposed) onExpired();
  }

  Future<void> _poll() async {
    if (!_canContinue() || busy) return;
    busy = true;
    nextCheck = null;
    status = '正在查询余量…';
    notifyListeners();
    try {
      final snapshot = await readSeats(data.profileId, _waiting.toList());
      if (!_canContinue()) return;
      final error = snapshot.error;
      if (error != null) {
        if (error.status == 'expired') {
          _expire();
        } else if (const {'closed', 'unavailable', 'failed'}.contains(error.status)) {
          stop('蹲课暂时不可用，已停止。${error.message}');
        } else {
          _backoff(error.message, error.retryAfter);
        }
        return;
      }
      checkedAt = DateTime.now();
      counts.removeWhere((id, _) => _waiting.contains(id));
      counts.addAll(snapshot.counts);
      final missing = _waiting.any((id) => !snapshot.counts.containsKey(id));
      _cooldownUntil = null;
      for (final id in _waiting.toList()) {
        if (!_canContinue()) return;
        final course = targets[id]!;
        final seat = snapshot.counts[id];
        results.remove(id);
        if (seat == null || seat.limit <= 0 || seat.used >= seat.limit) continue;
        if (!eligible(course)) {
          _waiting.remove(id);
          results[id] = '已选或不可选，已跳过';
          continue;
        }
        submitting = id;
        status = '正在提交 ${course.name}';
        notifyListeners();
        if (!_canContinue()) return;
        final reply = await submit(data.profileId, id);
        if (_disposed) return;
        submitting = null;
        if (reply.success) {
          _waiting.remove(id);
          successes.add(id);
          results[id] = reply.message;
          if (!data.selectedCourses.any((s) => s.id == id)) {
            data.selectedCourses.add(course);
          }
        } else if (reply.status == 'limited') {
          _backoff(reply.message, reply.retryAfter);
          return;
        } else if (reply.status == 'full') {
          // The last vacancy was taken between the read and the submission.
          results[id] = '名额已被选走，继续等待';
        } else if (reply.status == 'expired') {
          _expire();
          return;
        } else if (reply.status == 'closed' || reply.status == 'unavailable') {
          stop('蹲课暂时不可用，已停止。${reply.message}');
          return;
        } else {
          _waiting.remove(id);
          results[id] = reply.message;
          if (reply.status != 'failed') {
            stop('提交结果待核实，已停止，请刷新已选列表');
            return;
          }
        }
      }
      if (!_canContinue()) return;
      if (_waiting.isEmpty) {
        stop('已结束 · ${successes.length} 门成功，其余结果见下方');
      } else if (missing) {
        _backoff('部分教学班缺少有效人数');
      } else {
        _failures = 0;
        _schedule(interval, '正在蹲课 · $remaining 门等待中');
      }
    } catch (error) {
      if (_disposed) return;
      final message = error.toString();
      if (message.contains('登录已过期') || message.contains('尚未登录')) {
        _expire();
      } else if (submitting != null) {
        _waiting.remove(submitting);
        results[submitting!] = '提交结果待核实';
        stop('提交后连接中断，已停止，请刷新已选列表');
      } else if (message.contains('批次') || message.contains('不可选') || message.contains('请先进入')) {
        stop(message);
      } else {
        _backoff('人数查询失败，请检查连接');
      }
    } finally {
      busy = false;
      submitting = null;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}

/// School notices report local China time, independent of the computer's zone.
DateTime? selectionTime(String raw) {
  final parts = RegExp(r'(\d{4})[-/年](\d{1,2})[-/月](\d{1,2})日?\s+(\d{1,2}):(\d{2})(?::(\d{2}))?').firstMatch(raw);
  if (parts == null) return null;
  final date = DateTime.utc(
    int.parse(parts[1]!), int.parse(parts[2]!), int.parse(parts[3]!),
    int.parse(parts[4]!), int.parse(parts[5]!), int.parse(parts[6] ?? '0'),
  );
  return date.subtract(const Duration(hours: 8));
}

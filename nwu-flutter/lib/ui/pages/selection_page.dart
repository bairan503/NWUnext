import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../api/nwu_api.dart';
import '../../api/course_watch.dart';
import '../../models.dart';
import '../widgets.dart';

const _selectionWeekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

class SelectionPage extends StatefulWidget {
  const SelectionPage({super.key, required this.onSessionExpired, this.onWatchChanged});
  final VoidCallback onSessionExpired;
  final ValueChanged<bool>? onWatchChanged;

  @override
  State<SelectionPage> createState() => _SelectionPageState();
}

class _SelectionPageState extends State<SelectionPage> {
  CourseSelectionInfo? _info;
  CourseSelectionData? _data;
  bool _loading = true;
  bool _dataLoading = false;
  bool _entered = false;
  String? _error;
  String? _toast;
  bool _toastError = false;
  int? _operating;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  String _query = '';
  String _category = '全部';
  bool _showSelected = true;
  int _visibleLimit = 80;
  CourseWatch? _watch;
  bool get _locked => _operating != null || _dataLoading || (_watch?.locked ?? false);
  bool get _pre => _data?.isPreElect == true || (_info?.title.contains('预选') ?? false);
  bool _reportedRunning = false;

  @override
  void initState() {
    super.initState();
    _loadInfo();
  }

  @override
  void dispose() {
    _watch?.dispose();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _showToast(String message, {bool error = false}) {
    setState(() {
      _toast = message;
      _toastError = error;
    });
  }

  Future<void> _loadInfo() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await api.fetchCourseSelectionInfo();
      if (!mounted) return;
      setState(() {
        _info = info;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (isSessionExpired(e)) {
        widget.onSessionExpired();
        return;
      }
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _enter({bool quiet = false}) async {
    if (_locked) return;
    final info = _info;
    if (info == null || info.profileUrl.isEmpty) {
      setState(() => _error = '当前没有可用的选课入口（可能不在选课时间内）');
      return;
    }
    setState(() {
      _dataLoading = true;
      _error = null;
      if (!quiet) _toast = null;
    });
    try {
      final data = await api.fetchCourseSelectionData(info.profileUrl);
      if (!mounted) return;
      final old = _watch;
      _watch = null;
      if (data.canWatch && !data.isPreElect && !info.title.contains('预选') &&
          (info.profileId.isEmpty || info.profileId == data.profileId)) {
        final watch = CourseWatch(
          data: data,
          open: selectionTime(info.openTime),
          close: selectionTime(info.closeTime),
          readSeats: api.fetchCourseCounts,
          submit: (profile, id) => api.electCourse(profile, id, watching: true),
          onExpired: widget.onSessionExpired,
        );
        if (old != null && old.data.profileId == data.profileId) {
          watch.setInterval(old.interval);
          for (final course in data.electableCourses) {
            if (old.isWaiting(course.id) && !_hasConflict(course, data)) {
              watch.toggle(course);
            }
          }
        }
        _watch = watch..addListener(_updateWatch);
      }
      old?.dispose();
      setState(() {
        _data = data;
        _entered = true;
        _dataLoading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (isSessionExpired(e)) {
        widget.onSessionExpired();
        return;
      }
      setState(() {
        _dataLoading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _operate(ElectableCourse course, {required bool elect}) async {
    final data = _data;
    if (data == null || _locked) return;
    if (!elect) {
      final ok = await _confirm(
        '退课确认',
        '确定要退选「${course.name}」吗？退课后名额可能被其他同学选走。',
      );
      if (ok != true || !mounted || _locked || data != _data) return;
    }
    setState(() => _operating = course.id);
    try {
      final res = elect
          ? await api.electCourse(data.profileId, course.id)
          : await api.withdrawCourse(data.profileId, course.id);
      if (!mounted) return;
      setState(() => _operating = null);
      if (res.status == 'expired') {
        widget.onSessionExpired();
        return;
      }
      _showToast(
        res.success
            ? '${course.name} · ${elect && _pre ? '预选成功' : res.message}'
            : (res.message.isEmpty ? (elect ? '选课失败' : '退课失败') : res.message),
        error: !res.success,
      );
      if (res.success || res.status == 'unknown') {
        await _enter(quiet: true);
        if (!mounted || res.success || _error != null || _data == null) return;
        final selected = _data!.selectedCourses.any((c) => c.id == course.id);
        if (selected == elect) {
          _showToast('${course.name} · 已核实${elect ? (_pre ? '预选' : '选课') : '退课'}成功');
        }
      }
    } catch (e) {
      if (!mounted) return;
      if (isSessionExpired(e)) {
        widget.onSessionExpired();
        return;
      }
      setState(() => _operating = null);
      _showToast(e.toString(), error: true);
    }
  }

  void _updateWatch() {
    if (!mounted) return;
    final running = _watch?.running ?? false;
    if (_reportedRunning != running) {
      _reportedRunning = running;
      widget.onWatchChanged?.call(running);
    }
    setState(() {});
  }

  Future<void> _startWatch() async {
    final watch = _watch;
    if (watch == null || _pre || _locked || watch.remaining == 0) return;
    final lessons = watch.targets.values.where((c) => watch.isWaiting(c.id)).toList();
    final confirmed = await _confirm(
      '开始正选蹲课？',
      '每 ${watch.interval} 秒查询一次，发现余量后将直接向教务系统提交以下 ${lessons.length} 个教学班的选课申请。切换页面后继续运行。\n\n'
      '${lessons.map((c) => '${c.name} · ${c.no}').join('\n')}',
    );
    if (confirmed == true && mounted && watch == _watch && !_locked) {
      setState(() => _toast = null);
      watch.start();
    }
  }

  Future<bool?> _confirm(String title, String message) {
    final scheme = Theme.of(context).colorScheme;
    return showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭',
      barrierColor: const Color(0x55000000),
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (ctx, animation, secondaryAnimation) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SoftCard(
              padding: const EdgeInsets.all(26),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: scheme.onSurface)),
                  const SizedBox(height: 10),
                  Flexible(child: SingleChildScrollView(
                    child: Text(message, style: TextStyle(fontSize: 14, height: 1.55, color: scheme.onSurfaceVariant)),
                  )),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
                      const SizedBox(width: 8),
                      FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确定')),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      transitionBuilder: (ctx, animation, secondaryAnimation, child) =>
          FadeTransition(opacity: animation, child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_entered) return _buildIntro(context);
    return _buildSelection(context);
  }

  Widget _buildIntro(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final info = _info;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: '选课',
          actions: [
            RefreshButton(onPressed: _loading ? null : _loadInfo),
          ],
        ),
        Expanded(
          child: _loading
              ? const LoadingBox()
              : SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_error != null) ErrorBox(_error!, onRetry: _loadInfo),
                      if (info != null)
                        GlassPanel(
                          padding: const EdgeInsets.fromLTRB(30, 28, 30, 28),
                          radius: 32,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                info.title.isEmpty ? '选课通知' : info.title,
                                style: TextStyle(
                                  fontSize: 25,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.4,
                                  color: scheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 18),
                              _InfoLine('选课开放时间', info.openTime),
                              _InfoLine('选课关闭时间', info.closeTime),
                              _InfoLine('退课开放时间', info.withdrawOpenTime),
                              _InfoLine('退课关闭时间', info.withdrawCloseTime),
                              if (info.restrictions.isNotEmpty) ...[
                                const SizedBox(height: 14),
                                Text(
                                  '选课限制',
                                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: scheme.onSurface),
                                ),
                                const SizedBox(height: 8),
                                for (final r in info.restrictions)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 5),
                                    child: Text('· $r', style: TextStyle(fontSize: 13, height: 1.5, color: scheme.onSurfaceVariant)),
                                  ),
                              ],
                              if (info.title.contains('预选')) ...[
                                const SizedBox(height: 14),
                                Container(
                                  padding: const EdgeInsets.all(13),
                                  decoration: BoxDecoration(
                                    color: scheme.primary.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Text(
                                    '当前为预选阶段：预选不受人数上限限制，后续将由系统抽签。',
                                    style: TextStyle(fontSize: 13, height: 1.5, color: scheme.primary),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 24),
                              SizedBox(
                                height: 48,
                                child: FilledButton(
                                  onPressed: (_dataLoading || info.profileUrl.isEmpty) ? null : () => _enter(),
                                  child: Text(
                                    _dataLoading
                                        ? '正在加载选课页面…'
                                        : info.profileUrl.isEmpty
                                            ? '当前没有可用的选课批次'
                                            : '进入选课  ›',
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                '选课、退课等操作会直接提交到学校教务系统，请谨慎确认。',
                                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        )
                      else if (_error == null)
                        const EmptyBox('当前没有可用的选课信息', hint: '可能不在选课时间内，或教务系统暂未返回数据。'),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildSelection(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final data = _data!;
    final watch = _watch;
    final earned = data.creditsElected + data.selectedCourses
        .where((course) => watch?.successes.contains(course.id) == true)
        .fold(0.0, (sum, course) => sum + course.credits);
    final percent = data.creditLimit > 0
        ? (earned / data.creditLimit * 100).clamp(0, 100).toDouble()
        : 0.0;

    final selectedIds = data.selectedCourses.map((c) => c.id).toSet();
    final electable = data.electableCourses.where((c) => c.canElect && !selectedIds.contains(c.id)).toList();
    final categories = <String>['全部'];
    for (final c in electable) {
      final name = c.courseTypeName.trim();
      if (name.isNotEmpty && !categories.contains(name)) categories.add(name);
    }
    final filtered = electable.where((c) {
      final matchCat = _category == '全部' || c.courseTypeName.trim() == _category;
      final q = _query.trim().toLowerCase();
      final matchQuery = q.isEmpty ||
          c.name.toLowerCase().contains(q) ||
          c.teachers.toLowerCase().contains(q) ||
          c.no.toLowerCase().contains(q) ||
          c.code.toLowerCase().contains(q);
      return matchCat && matchQuery;
    }).toList();
    final hasSchedule = data.selectedCourses.any((c) => c.arrangeInfo.isNotEmpty) ||
        data.electableCourses.any((c) => c.preElected && c.arrangeInfo.isNotEmpty);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: _pre ? '选课 · 预选' : (watch == null ? '选课' : '选课 · 正选'),
          subtitle: '${data.selectedCourses.length} 门已选 · ${electable.length} 门可选',
          actions: [
            if (watch != null && watch.targets.isNotEmpty)
              TextButton.icon(
                onPressed: () => _scroll.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut),
                icon: const Icon(Icons.radar_rounded, size: 17),
                label: Text(watch.running ? '蹲课中 · ${watch.remaining}' : '蹲课列表 · ${watch.targets.length}'),
              ),
            RefreshButton(onPressed: _locked ? null : () => _enter()),
            const SizedBox(width: 6),
            TextButton(
              onPressed: _locked ? null : () => setState(() {
                _watch?.dispose();
                _watch = null;
                _entered = false;
                _data = null;
                _toast = null;
              }),
              child: const Text('返回'),
            ),
          ],
        ),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(bottom: 12), child: ErrorBox(_error!, onRetry: () => _enter())),
        if (_toast != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              decoration: BoxDecoration(
                color: (_toastError ? scheme.errorContainer : const Color(0xFFD9F7E8)).withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _toast!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _toastError ? scheme.onErrorContainer : const Color(0xFF116B4B),
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setState(() => _toast = null),
                    child: Text('关闭', style: TextStyle(fontSize: 12, color: _toastError ? scheme.onErrorContainer : const Color(0xFF116B4B))),
                  ),
                ],
              ),
            ),
          ),
        if (_dataLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: LoadingBox(label: '正在加载选课数据…'),
          ),
        Expanded(
          child: SingleChildScrollView(
            controller: _scroll,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (watch != null) ...[
                  _WatchPanel(watch: watch, disabled: _operating != null || _dataLoading, start: _startWatch),
                  const SizedBox(height: 16),
                ] else if (!_pre) ...[
                  const SoftCard(child: Text('当前批次未提供可核实的正选标识或人数数据，蹲课暂时不可用。')),
                  const SizedBox(height: 16),
                ],
                // Credits
                GlassPanel(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                  radius: 28,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('学分', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
                          const Spacer(),
                          Text(
                            _fmtNum(earned),
                            style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: scheme.primary),
                          ),
                          Text(
                            ' / ${_fmtNum(data.creditLimit)}',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: SizedBox(
                          height: 9,
                          child: Stack(
                            children: [
                              Positioned.fill(child: ColoredBox(color: scheme.surfaceContainerHigh)),
                              FractionallySizedBox(
                                widthFactor: percent / 100,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(999),
                                    gradient: LinearGradient(
                                      colors: percent >= 90
                                          ? const [Color(0xFFE76F51), Color(0xFFE63946)]
                                          : const [Color(0xFF2B6BFF), Color(0xFF7C4DFF)],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (hasSchedule) ...[
                  _SelectionGrid(data: data),
                  const SizedBox(height: 16),
                ],
                // Electable courses
                SoftCard(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '可选课程（${electable.length}）',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: scheme.onSurface),
                            ),
                          ),
                          SizedBox(
                            width: 240,
                            child: TextField(
                              controller: _search,
                              onChanged: (v) => setState(() => _query = v),
                              decoration: const InputDecoration(
                                hintText: '搜索课程 / 教师 / 课序号',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final cat in categories)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: _SelectChip(
                                  label: cat,
                                  selected: _category == cat,
                                  onTap: () => setState(() => _category = cat),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (electable.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          child: Text('当前没有可选的课程', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                        )
                      else if (filtered.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          child: Text('没有匹配的课程，试试调整搜索词或类别', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                        )
                      else ...[
                        for (final c in filtered.take(_visibleLimit))
                          _ElectableRow(
                            course: c,
                            isPreElect: _pre,
                            conflict: _hasConflict(c, data),
                            operating: _operating == c.id,
                            disabled: _locked,
                            watched: watch?.targets.containsKey(c.id) == true,
                            seats: watch?.counts[c.id],
                            onWatch: watch == null || !watch.eligible(c) || _hasConflict(c, data)
                                ? null : () => watch.toggle(c),
                            onElect: () => _operate(c, elect: true),
                          ),
                        if (filtered.length > _visibleLimit)
                          TextButton(
                            onPressed: () => setState(() => _visibleLimit += 80),
                            child: Text('加载更多 · 还有 ${filtered.length - _visibleLimit} 门'),
                          ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                // Selected courses
                SoftCard(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '已选课程（${data.selectedCourses.length}）',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: scheme.onSurface),
                            ),
                          ),
                          TextButton(
                            onPressed: () => setState(() => _showSelected = !_showSelected),
                            child: Text(_showSelected ? '收起' : '展开'),
                          ),
                        ],
                      ),
                      if (_showSelected) ...[
                        const SizedBox(height: 8),
                        if (data.selectedCourses.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text('还没有已选课程', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                          )
                        else
                          for (final c in data.selectedCourses)
                            _SelectedRow(
                              course: c,
                              operating: _operating == c.id,
                              disabled: _locked,
                              onWithdraw: () => _operate(c, elect: false),
                            ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ],
    );
  }

  bool _hasConflict(ElectableCourse course, CourseSelectionData data) {
    if (course.arrangeInfo.isEmpty) return false;
    for (final selected in data.selectedCourses) {
      for (final a in course.arrangeInfo) {
        for (final b in selected.arrangeInfo) {
          if (a.weekDay == b.weekDay &&
              a.startUnit <= b.endUnit &&
              b.startUnit <= a.endUnit) {
            return true;
          }
        }
      }
    }
    return false;
  }
}

String _fmtNum(double v) =>
    v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

String _formatArrange(List<ArrangeInfo> list) {
  if (list.isEmpty) return '时间待定';
  return list.map((a) {
    final day = (a.weekDay >= 1 && a.weekDay <= 7)
        ? _selectionWeekdays[a.weekDay - 1]
        : '第${a.weekDay}天';
    final week = a.weekStateDigest.isEmpty ? '' : '（${a.weekStateDigest}周）';
    final room = a.rooms.isEmpty ? '' : ' ${a.rooms}';
    return '$day ${a.startUnit}-${a.endUnit}节$week$room';
  }).join('；');
}

class _InfoLine extends StatelessWidget {
  const _InfoLine(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    if (value.trim().isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 108,
            child: Text(label, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: scheme.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectChip extends StatelessWidget {
  const _SelectChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: onTap == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? scheme.primary : scheme.surfaceContainerHigh.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? scheme.onPrimary : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

class _WatchPanel extends StatelessWidget {
  const _WatchPanel({required this.watch, required this.disabled, required this.start});
  final CourseWatch watch;
  final bool disabled;
  final VoidCallback start;

  String _time(DateTime when) => when.toLocal().toString().substring(11,19);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final locked = watch.locked || disabled;
    return SoftCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.radar_rounded, size: 22, color: scheme.primary),
              const SizedBox(width: 10),
              Expanded(child: Text('正选蹲课 · ${watch.targets.length} 门', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
              if (watch.running)
                OutlinedButton.icon(
                  icon: const Icon(Icons.stop_circle_outlined, size: 18),
                  onPressed: () => watch.stop(watch.submitting == null ? '已停止蹲课' : '已停止，等待本次提交返回'),
                  label: const Text('停止蹲课'),
                )
              else
                FilledButton(
                  onPressed: locked || watch.remaining == 0 ? null : start,
                  child: Text(watch.busy ? '正在收尾…' : '开始蹲课'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            [watch.status, if (watch.checkedAt != null) '上次查询 ${_time(watch.checkedAt!)}', if (watch.nextCheck != null) '下次 ${_time(watch.nextCheck!)}'].join('   ·   '),
            style: TextStyle(fontSize: 13, color: watch.running ? scheme.primary : scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('查询间隔', style: TextStyle(fontSize: 13)),
              for (final seconds in [5, 10, 15, 30, 60, 120, 300])
                _SelectChip(
                  label: seconds < 60 ? '$seconds 秒' : '${seconds ~/ 60} 分钟',
                  selected: watch.interval == seconds,
                  onTap: locked ? null : () => watch.setInterval(seconds),
                ),
            ],
          ),
          for (final course in watch.targets.values)
            _target(context, course, locked),
        ],
      ),
    );
  }

  Widget _target(BuildContext context, ElectableCourse course, bool locked) {
    final scheme = Theme.of(context).colorScheme;
    final id = course.id;
    final seats = watch.counts[id];
    final result = watch.results[id];
    final used = seats?.used ?? course.currentCount;
    final limit = seats?.limit ?? course.limitCount;
    final label = watch.submitting == id ? '提交中…' : result ??
        (watch.running && seats == null ? '等待有效人数' :
          used == null || limit == null || limit <= 0 ? '人数未知' :
          '已选 $used/$limit · 余 ${math.max(0, limit - used)}');
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: .48),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${course.name} · ${course.no}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                if (course.teachers.isNotEmpty)
                  Text(course.teachers, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(label, textAlign: TextAlign.end, style: TextStyle(
              fontSize: 13, fontWeight: FontWeight.w600,
              color: watch.successes.contains(id) ? scheme.primary :
                result != null && !watch.isWaiting(id) ? scheme.error : scheme.onSurfaceVariant,
            )),
          ),
          if (!locked) TextButton(onPressed: () => watch.toggle(course), child: const Text('移除')),
        ],
      ),
    );
  }
}

class _ElectableRow extends StatelessWidget {
  const _ElectableRow({
    required this.course,
    required this.isPreElect,
    required this.conflict,
    required this.operating,
    required this.disabled,
    required this.onElect,
    required this.watched,
    this.onWatch,
    this.seats,
  });
  final ElectableCourse course;
  final bool isPreElect;
  final bool conflict;
  final bool operating;
  final bool disabled;
  final VoidCallback onElect;
  final bool watched;
  final VoidCallback? onWatch;
  final SeatCount? seats;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final used = seats?.used ?? course.currentCount;
    final limit = seats?.limit ?? course.limitCount;
    final hasCount = used != null && limit != null;
    final full = hasCount && used >= limit;
    final blockedByFull = full && !isPreElect;
    final canClick = !conflict && !blockedByFull && !disabled;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SoftCard(
        padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
        radius: 18,
        color: scheme.surfaceContainerLowest.withValues(alpha: 0.72),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          course.name,
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: scheme.onSurface),
                        ),
                      ),
                      if (course.courseTypeName.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Pill(course.courseTypeName),
                      ],
                      if (conflict) ...[
                        const SizedBox(width: 8),
                        Pill('时间冲突', color: scheme.errorContainer, textColor: scheme.onErrorContainer),
                      ],
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${course.no} · ${_fmtNum(course.credits)} 学分${course.teachers.isEmpty ? '' : ' · ${course.teachers}'}${course.campusName.isEmpty ? '' : ' · ${course.campusName}'}',
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _formatArrange(course.arrangeInfo),
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                  if (hasCount) ...[
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Text(
                          '已选 $used/$limit',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: full && !isPreElect ? FontWeight.w700 : FontWeight.w500,
                            color: full && !isPreElect ? scheme.error : scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: SizedBox(
                              height: 5,
                              child: Stack(
                                children: [
                                  Positioned.fill(child: ColoredBox(color: scheme.surfaceContainerHigh)),
                                  FractionallySizedBox(
                                    heightFactor: 1,
                                    widthFactor: limit > 0
                                        ? (used / limit).clamp(0, 1).toDouble()
                                        : 0,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: full && !isPreElect ? scheme.error : scheme.primary,
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (onWatch != null) ...[
              TextButton.icon(
                onPressed: disabled ? null : onWatch,
                icon: Icon(watched ? Icons.check_circle_outline : Icons.add_circle_outline, size: 17),
                label: Text(watched ? '已加入' : '蹲课'),
              ),
              const SizedBox(width: 8),
            ],
            if (blockedByFull && !conflict)
              Text('已满', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: scheme.error))
            else if (!conflict)
              FilledButton(
                onPressed: canClick ? onElect : null,
                child: Text(operating ? '处理中…' : (isPreElect ? '预选' : '选课')),
              ),
          ],
        ),
      ),
    );
  }
}

class _SelectedRow extends StatelessWidget {
  const _SelectedRow({
    required this.course,
    required this.operating,
    required this.disabled,
    required this.onWithdraw,
  });
  final ElectableCourse course;
  final bool operating;
  final bool disabled;
  final VoidCallback onWithdraw;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final required = !course.withdrawable &&
        (course.courseTypeName.contains('必修') || course.courseTypeName.contains('通识'));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          course.name,
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: scheme.onSurface),
                        ),
                      ),
                      if (required) ...[const SizedBox(width: 8), const Pill('必修')],
                      if (course.preElected) ...[
                        const SizedBox(width: 8),
                        Pill('预选', color: const Color(0xFFD6EBFF), textColor: const Color(0xFF175C9C)),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${_fmtNum(course.credits)} 学分${course.teachers.isEmpty ? '' : ' · ${course.teachers}'} · ${_formatArrange(course.arrangeInfo)}',
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (course.withdrawable)
              TextButton(
                onPressed: (disabled || operating) ? null : onWithdraw,
                child: Text(operating ? '退课中…' : '退课'),
              )
            else
              Text('不可退', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

/// Compact week grid for the selection page: shows required/elected/pre-elected
/// courses without interaction; details and actions live in the lists below.
class _SelectionGrid extends StatelessWidget {
  const _SelectionGrid({required this.data});
  final CourseSelectionData data;

  static const double _slot = 56;
  static const int _sections = 12;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final grid = List.generate(_sections, (_) => List<ElectableCourse?>.filled(7, null));
    final types = List.generate(_sections, (_) => List<String>.filled(7, ''));
    final occupied = <String>{};
    void place(ElectableCourse c, String type) {
      for (final a in c.arrangeInfo) {
        for (var s = a.startUnit; s <= a.endUnit; s++) {
          if (s < 1 || s > _sections) continue;
          final day = a.weekDay - 1;
          if (day < 0 || day >= 7) continue;
          final key = '${day}_$s';
          if (!occupied.contains(key)) {
            occupied.add(key);
            grid[s - 1][day] = c;
            types[s - 1][day] = type;
          }
        }
      }
    }

    for (final c in data.selectedCourses) {
      final required = !c.withdrawable &&
          (c.courseTypeName.contains('必修') || c.courseTypeName.contains('通识'));
      place(c, required ? 'required' : 'elective');
    }
    for (final c in data.electableCourses) {
      if (c.preElected && !c.elected) place(c, 'pre');
    }
    final palette = [
      const Color(0xFF5B8DEF),
      const Color(0xFF4FB8C8),
      const Color(0xFFF29E68),
      const Color(0xFF62C58A),
      const Color(0xFFE77DA6),
      const Color(0xFF9B82F0),
    ];
    final names = <String>[];
    for (final c in data.selectedCourses) {
      if (!names.contains(c.name)) names.add(c.name);
    }

    return SoftCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('本周课表预览', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: scheme.onSurface)),
              const SizedBox(width: 12),
              const Pill('必修', color: Color(0xFFE3E5EA), textColor: Color(0xFF555B66)),
              const SizedBox(width: 6),
              const Pill('已选'),
              const SizedBox(width: 6),
              const Pill('预选', color: Color(0xFFD6EBFF), textColor: Color(0xFF175C9C)),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(builder: (context, constraints) {
            const timeW = 42.0;
            final dayW = math.max(80.0, (constraints.maxWidth - timeW - 6) / 7);
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: timeW + dayW * 7 + 6,
                child: Column(
                  children: [
                    Row(
                      children: [
                        const SizedBox(width: timeW, height: 28),
                        for (final d in _selectionWeekdays)
                          SizedBox(
                            width: dayW,
                            height: 28,
                            child: Center(
                              child: Text(d, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurface)),
                            ),
                          ),
                      ],
                    ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: timeW,
                          child: Column(
                            children: [
                              for (var s = 1; s <= _sections; s++)
                                SizedBox(
                                  height: _slot,
                                  child: Center(
                                    child: Text('$s', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        for (var day = 0; day < 7; day++)
                          SizedBox(
                            width: dayW,
                            child: Column(children: _dayCells(grid, types, day, dayW, names, palette, scheme)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  List<Widget> _dayCells(
    List<List<ElectableCourse?>> grid,
    List<List<String>> types,
    int day,
    double dayW,
    List<String> names,
    List<Color> palette,
    ColorScheme scheme,
  ) {
    final out = <Widget>[];
    var s = 0;
    while (s < _sections) {
      final c = grid[s][day];
      if (c == null) {
        out.add(Container(
          height: _slot,
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLowest.withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.28)),
          ),
        ));
        s++;
        continue;
      }
      var span = 1;
      for (final a in c.arrangeInfo) {
        if (a.weekDay == day + 1 && a.startUnit == s + 1) {
          span = (a.endUnit - a.startUnit + 1).clamp(1, _sections - s);
          break;
        }
      }
      final type = types[s][day];
      final Color bg;
      if (type == 'required') {
        bg = const Color(0xFFD7DAE2);
      } else if (type == 'pre') {
        bg = const Color(0xFF9FCBFF);
      } else {
        final color = palette[names.indexOf(c.name).abs() % palette.length];
        bg = color;
      }
      final fg = type == 'required' ? const Color(0xFF333844) : const Color(0xFFFFFFFF);
      out.add(Container(
        height: _slot * span - 4,
        width: dayW,
        margin: const EdgeInsets.all(2),
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
        child: Text(
          c.name,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, height: 1.25, color: fg),
        ),
      ));
      s += span;
    }
    return out;
  }
}

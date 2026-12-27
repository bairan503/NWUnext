import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../api/nwu_api.dart';
import '../../models.dart';
import '../widgets.dart';

class PlanPage extends StatefulWidget {
  const PlanPage({super.key, required this.onSessionExpired});
  final VoidCallback onSessionExpired;

  @override
  State<PlanPage> createState() => _PlanPageState();
}

class _PlanPageState extends State<PlanPage> {
  PlanCompletion? _data;
  PlanRecommendation? _recommendation;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _recommendation = null;
    });
    try {
      final d = await api.fetchPlanCompletion();
      if (!mounted) return;
      setState(() {
        _data = d;
        _loading = false;
      });
      _loadRecommendation();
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

  Future<void> _loadRecommendation() async {
    try {
      final r = await api.fetchPlanRecommendation(plan: _data);
      if (!mounted) return;
      setState(() => _recommendation = r);
    } catch (e) {
      if (!mounted) return;
      if (isSessionExpired(e)) {
        widget.onSessionExpired();
        return;
      }
      setState(() => _recommendation = null);
    }
  }

  DateTime? _parseDateTime(String raw) {
    final m = RegExp(r'(\d{4})[-/年](\d{1,2})[-/月](\d{1,2})日?\s+(\d{1,2}):(\d{2})(?::(\d{2}))?').firstMatch(raw.trim());
    if (m == null) return null;
    return DateTime(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
      int.parse(m.group(4)!),
      int.parse(m.group(5)!),
      m.group(6) == null ? 0 : int.parse(m.group(6)!),
    );
  }

  /// 展示规则以最新要求为准：
  ///  - 数据源为 planIntersection（选课未开放，或开放但选课数据不可用）时，
  ///    只要后端成功拿到下学期班级课表并生成了推荐就展示；拿不到课表时
  ///    后端会返回 available=false，自然隐藏。
  ///  - 数据源为 selection（选课时间内优先使用）时，若后端返回了开放区间则
  ///    再核对一次当前时间是否仍在区间内。
  bool _shouldShowRecommendation(PlanRecommendation r, DateTime now) {
    if (!r.available || r.categories.isEmpty) return false;
    if (r.source == 'selection') {
      final start = _parseDateTime(r.openTime);
      final end = _parseDateTime(r.closeTime);
      if (start != null && end != null) {
        return !now.isBefore(start) && !now.isAfter(end);
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: '计划完成情况',
          subtitle: d?.title,
          actions: [
            RefreshButton(onPressed: _loading ? null : _load),
          ],
        ),
        Expanded(
          child: _loading
              ? const LoadingBox()
              : _error != null
                  ? Align(alignment: Alignment.topCenter, child: ErrorBox(_error!, onRetry: _load))
                  : d == null || d.tables.isEmpty
                      ? const EmptyBox('暂无计划完成数据')
                      : SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ..._buildSummary(context, d),
                              ..._buildCreditGaps(context, d),
                              if (_recommendation != null &&
                                  _shouldShowRecommendation(_recommendation!, DateTime.now()))
                                _buildRecommendation(context, _recommendation!),
                              for (var i = 0; i < d.tables.length; i++)
                                _PlanTable(rows: d.tables[i], index: i),
                              const SizedBox(height: 24),
                            ],
                          ),
                        ),
        ),
      ],
    );
  }

  List<Widget> _buildSummary(BuildContext context, PlanCompletion d) {
    final scheme = Theme.of(context).colorScheme;
    final items = <(String, String)>[];
    final first = d.tables.first;
    for (final row in first.skip(1)) {
      for (var i = 0; i + 1 < row.length; i++) {
        final cell = row[i];
        final next = row[i + 1];
        if ((cell.contains('学分') || cell.contains('完成') || cell.contains('合计') || cell.contains('总计')) &&
            RegExp(r'^\d').hasMatch(next)) {
          items.add((cell, next));
        }
      }
    }
    if (items.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            for (final (label, value) in items)
              SoftCard(
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                radius: 22,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value,
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(label, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
          ],
        ),
      ),
    ];
  }

  String _fmtCredit(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

  List<Widget> _buildCreditGaps(BuildContext context, PlanCompletion d) {
    final gaps = d.creditGaps;
    if (gaps.isEmpty) return const [];
    final scheme = Theme.of(context).colorScheme;
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            for (final gap in gaps)
              SoftCard(
                padding: const EdgeInsets.fromLTRB(22, 17, 22, 17),
                radius: 22,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      gap.category,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: scheme.onSurface),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          gap.remaining <= 0 ? '已修满' : '尚缺 ${_fmtCredit(gap.remaining)} 学分',
                          style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w800,
                            color: gap.remaining > 0 ? const Color(0xFFE07A2E) : const Color(0xFF19A974),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '要求 ${_fmtCredit(gap.required)} 学分 · 已修 ${_fmtCredit(gap.earned)} 学分'
                      '${gap.inProgress > 0 ? ' · 在读 ${_fmtCredit(gap.inProgress)} 学分' : ''}',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ];
  }

  Widget _buildRecommendation(BuildContext context, PlanRecommendation r) {
    final scheme = Theme.of(context).colorScheme;
    final categories = r.categories.where((c) => c.gap > 0).toList();
    if (categories.isEmpty) return const SizedBox.shrink();
    final nextName = r.nextSemesterName.isEmpty ? '下一学期' : r.nextSemesterName;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: SoftCard(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '$nextName · 选课推荐',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: scheme.onSurface),
                  ),
                ),
                Pill(
                  r.source == 'selection' ? '当前选课数据源' : '班级课表 × 培养方案',
                  color: r.source == 'selection' ? const Color(0xFFD9F7E8) : const Color(0xFFE6ECFF),
                  textColor: r.source == 'selection' ? const Color(0xFF116B4B) : const Color(0xFF2853B8),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              r.source == 'selection'
                  ? '数据源：当前开放选课批次的选课数据（优先使用，包含官方学分、类别与时间安排）。优先用更少课程覆盖学分缺口，并在同等学分下选择与已有安排同天、相邻的时段，自动避开冲突。'
                  : '数据源：下学期班级课表导出 ∩ 我的培养方案课程（教学班代码去掉末尾 .xx 后按课程代码匹配，学分取自培养方案）。优先用更少门数覆盖学分缺口，并选择与已有安排同天、相邻且不冲突的时段。',
              style: TextStyle(fontSize: 12.5, height: 1.5, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            for (final cat in categories) _buildRecommendationCategory(context, cat),
            Text(
              '提示：推荐结果仅用于排课参考，不代表已被录取；实际可选教学班、容量和学分认定以教务系统为准。',
              style: TextStyle(fontSize: 11.5, height: 1.45, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  Widget _buildRecommendationCategory(BuildContext context, CreditRecommendation cat) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.055),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  cat.category,
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: scheme.onSurface),
                ),
              ),
              Pill(
                '尚缺 ${_fmtCredit(cat.gap)} 学分 · 推荐 ${_fmtCredit(cat.recommendedTotal)} 学分',
                color: const Color(0xFFE8853A).withValues(alpha: 0.14),
                textColor: const Color(0xFFB9621F),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(cat.message, style: TextStyle(fontSize: 12.5, height: 1.45, color: scheme.onSurfaceVariant)),
          if (cat.recommended.isNotEmpty) const SizedBox(height: 8),
          for (var i = 0; i < cat.recommended.length; i++)
            _buildRecommendedCourse(context, cat.recommended[i], i + 1),
        ],
      ),
    );
  }

  Widget _buildRecommendedCourse(BuildContext context, RecommendedCourse course, int order) {
    final scheme = Theme.of(context).colorScheme;
    final schedule = course.arrange.map((s) {
      final week = s.weekState.isEmpty ? '' : '${s.weekState}周 ';
      final campus = s.campus.isEmpty ? '' : '(${s.campus})';
      return '${s.dayName} ${s.rangeLabel} $week${s.room}$campus';
    }).join('；');
    final teachers = course.teachers.join('、');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.42)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 24,
                height: 24,
                margin: const EdgeInsets.only(right: 8, top: 1),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text('$order', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: scheme.primary)),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${course.name}${teachers.isEmpty ? '' : ' · $teachers'}',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: scheme.onSurface),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${course.code} · ${_fmtCredit(course.credits)} 学分 · $schedule',
                      style: TextStyle(fontSize: 12, height: 1.45, color: scheme.onSurfaceVariant),
                    ),
                    if (course.reason.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '◆ ${course.reason}',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: scheme.primary),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PlanTable extends StatelessWidget {
  const _PlanTable({required this.rows, required this.index});
  final List<List<String>> rows;
  final int index;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final columns = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    const cellWidth = 170.0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: SoftCard(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '计划表 ${index + 1}',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: scheme.onSurface),
            ),
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        for (var c = 0; c < columns; c++)
                          SizedBox(
                            width: cellWidth,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                              child: Text(
                                c < rows.first.length ? rows.first[c] : '',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  for (final row in rows.skip(1))
                    Container(
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4)),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var c = 0; c < columns; c++)
                            SizedBox(
                              width: cellWidth,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                child: Text(
                                  c < row.length ? row[c] : '',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.35,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

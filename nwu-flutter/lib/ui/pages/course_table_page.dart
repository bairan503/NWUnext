import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../api/nwu_api.dart';
import '../../models.dart';
import '../widgets.dart';

const _weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

const _courseColors = [
  Color(0xFF5B8DEF),
  Color(0xFF4FB8C8),
  Color(0xFFF29E68),
  Color(0xFF62C58A),
  Color(0xFFE77DA6),
  Color(0xFF9B82F0),
  Color(0xFFE4B85A),
  Color(0xFF54C8B8),
  Color(0xFFE58B86),
  Color(0xFF6AA7E8),
];

class CourseTablePage extends StatefulWidget {
  const CourseTablePage({super.key, required this.onSessionExpired});
  final VoidCallback onSessionExpired;

  @override
  State<CourseTablePage> createState() => _CourseTablePageState();
}

class _CourseTablePageState extends State<CourseTablePage> {
  List<Semester> _semesters = [];
  int? _selectedSemesterId;
  List<Course> _courses = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadSemesters();
  }

  Future<void> _loadSemesters() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await api.fetchSemesterList();
      if (!mounted) return;
      setState(() {
        _semesters = res.semesters;
        _selectedSemesterId = res.currentSemesterId ??
            (res.semesters.isNotEmpty ? res.semesters.first.id : null);
      });
      await _loadCourses();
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

  Future<void> _loadCourses() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await api.fetchCourseTable(_selectedSemesterId);
      if (!mounted) return;
      setState(() {
        _courses = data;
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

  void _selectSemester(int id) {
    if (id == _selectedSemesterId) return;
    setState(() => _selectedSemesterId = id);
    _loadCourses();
  }

  String _selectedLabel() {
    for (final s in _semesters) {
      if (s.id == _selectedSemesterId) return s.label;
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: '课程表',
          subtitle: _selectedLabel(),
          actions: [
            RefreshButton(onPressed: _loading ? null : _loadCourses),
          ],
        ),
        if (_semesters.isNotEmpty)
          SemesterPicker(
            semesters: _semesters,
            selectedId: _selectedSemesterId,
            onSelected: _selectSemester,
            busy: _loading,
          ),
        Expanded(
          child: _loading
              ? const LoadingBox()
              : _error != null
                  ? Align(
                      alignment: Alignment.topCenter,
                      child: ErrorBox(_error!, onRetry: _loadSemesters),
                    )
                  : _courses.isEmpty
                      ? const EmptyBox('这个学期暂无课表数据', hint: '可能是学期尚未开始，或当前账号没有课表记录。')
                      : SoftCard(
                          padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
                          child: _Timetable(courses: _courses),
                        ),
        ),
      ],
    );
  }
}

class _Timetable extends StatelessWidget {
  const _Timetable({required this.courses});
  final List<Course> courses;

  static const double _slotHeight = 88;
  static const double _timeWidth = 62;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    var maxSection = 10;
    for (final c in courses) {
      if (c.endSection > maxSection) maxSection = c.endSection;
    }
    maxSection = math.min(math.max(maxSection, 10), 14);

    final colors = <String, Color>{};
    for (final c in courses) {
      colors.putIfAbsent(c.name, () => _courseColors[colors.length % _courseColors.length]);
    }
    Color colorOf(String name) => colors[name]!;

    // grid[sectionIndex][dayIndex]
    final grid = List.generate(maxSection, (_) => List<Course?>.filled(7, null));
    for (final c in courses) {
      final day = c.dayOfWeek - 1;
      if (day < 0 || day >= 7) continue;
      for (var s = c.startSection; s <= c.endSection && s <= maxSection; s++) {
        if (s < 1) continue;
        grid[s - 1][day] ??= c;
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final avail = constraints.maxWidth - _timeWidth - 8;
        final dayWidth = math.max(104.0, avail / 7);
        final totalWidth = _timeWidth + dayWidth * 7 + 8;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: totalWidth,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Header
                  SizedBox(
                    height: 38,
                    child: Row(
                      children: [
                        SizedBox(
                          width: _timeWidth,
                          child: Center(
                            child: Text(
                              '节次',
                              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ),
                        for (final d in _weekdays)
                          SizedBox(
                            width: dayWidth,
                            child: Center(
                              child: Text(
                                d,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // time column
                      SizedBox(
                        width: _timeWidth,
                        child: Column(
                          children: [
                            for (var s = 1; s <= maxSection; s++)
                              SizedBox(
                                height: _slotHeight,
                                child: Center(
                                  child: Text(
                                    '$s',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      for (var day = 0; day < 7; day++)
                        SizedBox(
                          width: dayWidth,
                          child: Column(
                            children: _buildDayCells(
                              context,
                              grid,
                              day,
                              maxSection,
                              colorOf,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSlot(
    BuildContext context,
    Course? course,
    int span,
    Color Function(String) colorOf,
  ) {
    final scheme = Theme.of(context).colorScheme;
    if (course == null) {
      return Container(
        height: _slotHeight - 6,
        margin: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.3)),
        ),
      );
    }
    final color = colorOf(course.name);
    return Container(
      width: double.infinity,
      height: _slotHeight * span - 6,
      margin: const EdgeInsets.all(3),
      padding: const EdgeInsets.fromLTRB(9, 8, 9, 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.19),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.46)),
      ),
      child: ClipRect(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              course.name,
              maxLines: span >= 2 ? 3 : 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                height: 1.25,
              ),
            ),
            if (span >= 2) ...[
              const SizedBox(height: 4),
              if (course.location.isNotEmpty)
                Text(
                  course.location,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 11,
                  ),
                ),
              if (course.teacher.isNotEmpty)
                Text(
                  course.teacher,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 10.5,
                  ),
                ),
            ],
            const Spacer(),
            Text(
              '${course.startWeek}-${course.endWeek}周${course.weekTypeLabel}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Builds one day's column. Covered sections are skipped entirely so the
  /// merged course card occupies exactly `span * slotHeight` of layout height.
  List<Widget> _buildDayCells(
    BuildContext context,
    List<List<Course?>> grid,
    int day,
    int maxSection,
    Color Function(String) colorOf,
  ) {
    final cells = <Widget>[];
    var s = 0;
    while (s < maxSection) {
      final course = grid[s][day];
      var span = 1;
      if (course != null) {
        while (s + span < maxSection && identical(grid[s + span][day], course)) {
          span++;
        }
      }
      cells.add(_buildSlot(context, course, span, colorOf));
      s += span;
    }
    return cells;
  }
}

import 'package:flutter/widgets.dart' hide FormField;
import 'package:prism_ui/prism_ui.dart';

import '../../api/nwu_api.dart';
import '../../models.dart';
import '../widgets.dart';

class EvaluationPage extends StatefulWidget {
  const EvaluationPage({super.key, required this.onSessionExpired});
  final VoidCallback onSessionExpired;

  @override
  State<EvaluationPage> createState() => _EvaluationPageState();
}

class _EvaluationPageState extends State<EvaluationPage> {
  List<Semester> _semesters = [];
  int? _semesterId;
  List<EvaluateTeacher> _teachers = [];
  bool _loading = true;
  String? _error;

  // Selected single evaluation
  EvaluateTeacher? _selected;
  EvaluateForm? _form;
  bool _formLoading = false;
  String? _formError;
  final Map<String, String> _answers = {};
  final Map<String, TextEditingController> _subjectiveControllers = {};
  bool _submitting = false;

  // Batch evaluation
  bool _autoRunning = false;
  List<EvaluateResult> _autoResults = [];

  @override
  void initState() {
    super.initState();
    _loadSemesters();
  }

  Future<void> _loadSemesters() async {
    try {
      final res = await api.fetchSemesterList();
      if (!mounted) return;
      setState(() {
        _semesters = res.semesters;
        _semesterId = res.currentSemesterId ??
            (res.semesters.isNotEmpty ? res.semesters.first.id : null);
      });
    } catch (e) {
      if (isSessionExpired(e)) {
        widget.onSessionExpired();
        return;
      }
      // Fall through to list without a semester id.
    }
    await _loadTeachers();
  }

  Future<void> _loadTeachers() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await api.fetchEvaluateList(_semesterId);
      if (!mounted) return;
      setState(() {
        _teachers = list;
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
    if (id == _semesterId) return;
    setState(() {
      _semesterId = id;
      _autoResults = [];
    });
    _loadTeachers();
  }

  void _disposeSubjectiveControllers() {
    for (final c in _subjectiveControllers.values) {
      c.dispose();
    }
    _subjectiveControllers.clear();
  }

  @override
  void dispose() {
    _disposeSubjectiveControllers();
    super.dispose();
  }

  EvaluateOption? _bestOption(EvaluateQuestion q) {
    if (q.options.isEmpty) return null;
    EvaluateOption best = q.options.first;
    double scoreOf(EvaluateOption o, int idx) {
      if (o.proportion != null) return o.proportion!;
      final v = int.tryParse(o.value) ?? idx;
      return (1.0 - 0.2 * v).clamp(0.0, 1.0).toDouble();
    }
    var bestScore = scoreOf(best, 0);
    for (var i = 1; i < q.options.length; i++) {
      final s = scoreOf(q.options[i], i);
      if (s > bestScore + 1e-9) {
        best = q.options[i];
        bestScore = s;
      }
    }
    return best;
  }

  Future<void> _openTeacher(EvaluateTeacher teacher) async {
    if (teacher.evaluated || teacher.evaluateUrl.isEmpty) return;
    _disposeSubjectiveControllers();
    setState(() {
      _selected = teacher;
      _form = null;
      _formLoading = true;
      _formError = null;
      _answers.clear();
    });
    try {
      final form = await api.fetchEvaluateForm(teacher.evaluateUrl);
      if (!mounted) return;
      if (form == null) {
        setState(() {
          _formLoading = false;
          _formError = '评教表单解析失败';
        });
        return;
      }
      final defaults = <String, String>{};
      for (final q in form.questions) {
        final best = _bestOption(q);
        if (best == null) continue;
        defaults[q.name] = best.value;
      }
      final controllers = <String, TextEditingController>{};
      for (final q in form.subjectiveQuestions) {
        controllers[q.name] = TextEditingController(
          text: '老师教学认真负责，课堂内容丰富，收获很大。',
        );
      }
      if (!mounted) {
        for (final c in controllers.values) {
          c.dispose();
        }
        return;
      }
      _disposeSubjectiveControllers();
      setState(() {
        _form = form;
        _formLoading = false;
        _answers.addAll(defaults);
        _subjectiveControllers.addAll(controllers);
      });
    } catch (e) {
      if (!mounted) return;
      if (isSessionExpired(e)) {
        widget.onSessionExpired();
        return;
      }
      setState(() {
        _formLoading = false;
        _formError = e.toString();
      });
    }
  }

  void _closeModal() {
    if (_submitting) return;
    _disposeSubjectiveControllers();
    setState(() {
      _selected = null;
      _form = null;
      _formError = null;
    });
  }

  void _applyQuickRating(int optionIndex) {
    final form = _form;
    if (form == null) return;
    final next = <String, String>{};
    for (final q in form.questions) {
      if (q.options.isEmpty) continue;
      final idx = optionIndex.clamp(0, q.options.length - 1).toInt();
      next[q.name] = q.options[idx].value;
    }
    setState(() {
      _answers
        ..clear()
        ..addAll(next);
    });
  }

  Future<void> _submitForm() async {
    final form = _form;
    if (form == null || _submitting) return;
    final missingObjective = form.questions.any(
      (q) => q.required && q.options.isNotEmpty && !_answers.containsKey(q.name),
    );
    final missingSubjective = form.subjectiveQuestions.any(
      (q) => q.required && (_subjectiveControllers[q.name]?.text.trim().isEmpty ?? true),
    );
    if (missingObjective || missingSubjective) {
      setState(() => _formError = '还有必答题目未完成，请补充后再提交');
      return;
    }
    setState(() {
      _submitting = true;
      _formError = null;
    });
    try {
      final subjectiveAnswers = <FormField>[];
      for (final q in form.subjectiveQuestions) {
        final text = _subjectiveControllers[q.name]?.text.trim() ?? '';
        if (text.isNotEmpty) {
          subjectiveAnswers.add(FormField(name: q.name, value: text));
        }
      }
      final res = await api.submitEvaluate(
        EvaluateSubmission(
          formAction: form.formAction,
          hiddenFields: form.hiddenFields,
          questions: form.questions,
          answers: Map.of(_answers),
          remarkName: form.remarkName,
          subjectiveAnswers: subjectiveAnswers,
        ),
      );
      if (!mounted) return;
      if (!res.success) {
        setState(() {
          _submitting = false;
          _formError = res.message;
        });
        return;
      }
      setState(() {
        _submitting = false;
        _selected = null;
        _form = null;
      });
      _disposeSubjectiveControllers();
      await _loadTeachers();
    } catch (e) {
      if (!mounted) return;
      if (isSessionExpired(e)) {
        widget.onSessionExpired();
        return;
      }
      setState(() {
        _submitting = false;
        _formError = e.toString();
      });
    }
  }

  Future<void> _autoEvaluate() async {
    if (_autoRunning) return;
    final ok = await _confirm(
      '一键评教（非常满意）',
      '将为所有待评教师自动提交最高评价：每道客观题选择“很符合”等最高档，主观题填写正面评语。提交后会逐门核对任务是否从待评列表移除，结果无法撤销，确定继续吗？',
    );
    if (ok != true) return;
    setState(() {
      _autoRunning = true;
      _autoResults = [];
    });
    try {
      final out = await api.autoEvaluateAll();
      if (!mounted) return;
      setState(() {
        _autoRunning = false;
        _autoResults = out.results;
      });
      await _loadTeachers();
    } catch (e) {
      if (!mounted) return;
      if (isSessionExpired(e)) {
        widget.onSessionExpired();
        return;
      }
      setState(() {
        _autoRunning = false;
        _error = e.toString();
      });
    }
  }

  Future<bool?> _confirm(String title, String message) {
    final scheme = Theme.of(context).colorScheme;
    return showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭',
      barrierColor: const Color(0x00000000),
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (ctx, animation, secondaryAnimation) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SoftCard(color:Theme.of(context).colorScheme.surface, padding: const EdgeInsets.all(26),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: scheme.onSurface),
                  ),
                  const SizedBox(height: 10),
                  Text(message, style: TextStyle(fontSize: 14, height: 1.55, color: scheme.onSurfaceVariant)),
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
    final scheme = Theme.of(context).colorScheme;
    final unevaluated = _teachers.where((t) => !t.evaluated).length;
    final evaluated = _teachers.length - unevaluated;
    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: '教学评教',
              actions: [
                if (unevaluated > 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilledButton(
                      onPressed: _autoRunning ? null : _autoEvaluate,
                      child: Text(_autoRunning ? '评教中…' : '一键评教'),
                    ),
                  ),
                RefreshButton(onPressed: _loading ? null : _loadTeachers),
              ],
            ),
            if (_semesters.isNotEmpty)
              SemesterPicker(
                semesters: _semesters,
                selectedId: _semesterId,
                onSelected: _selectSemester,
                busy: _loading || _autoRunning,
              ),
            if (!_loading && _teachers.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: IgnorePointer(
                  child: Row(
                    children: [
                      _StatCard(label: '总课程', value: '${_teachers.length}', color: scheme.primary),
                      const SizedBox(width: 12),
                      _StatCard(label: '已评教', value: '$evaluated', color: const Color(0xFF19A974)),
                      const SizedBox(width: 12),
                      _StatCard(label: '未评教', value: '$unevaluated', color: const Color(0xFFE8853A)),
                    ],
                  ),
                ),
              ),
            if (_autoResults.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: SoftCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('评教结果', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: scheme.onSurface)),
                      const SizedBox(height: 8),
                      for (final r in _autoResults)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              Expanded(child: Text(r.teacher.isEmpty ? '未知教师' : r.teacher, style: TextStyle(fontSize: 13, color: scheme.onSurface))),
                              Text(
                                r.success ? '成功' : '失败：${r.message}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: r.success ? const Color(0xFF19A974) : scheme.error,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: ErrorBox(_error!, onRetry: _loadTeachers),
              ),
            Expanded(
              child: _loading
                      ? const LoadingBox()
                      : _teachers.isEmpty
                          ? const EmptyBox(
                              '暂无待评教任务',
                              hint: '当前学期没有需要评教的课程、评教尚未开放，或已全部完成。\n已完成的评教会从教务待评列表中消失，这是正常现象。',
                            )
                      : SingleChildScrollView(
                          child: Wrap(
                            spacing: 14,
                            runSpacing: 14,
                            children: [
                              for (final t in _teachers)
                                SizedBox(
                                  width: 310,
                                  child: _TeacherCard(
                                    teacher: t,
                                    onTap: () => _openTeacher(t),
                                  ),
                                ),
                            ],
                          ),
                        ),
            ),
          ],
        ),
        if (_selected != null) _buildModal(context),
      ],
    );
  }

  Widget _buildModal(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final teacher = _selected!;
    final form = _form;
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _closeModal,
        child: ColoredBox(
          color: const Color(0x66000000),
          child: Center(
            child: GestureDetector(
              onTap: () {},
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 660, maxHeight: 760),
                child: SoftCard(
                  padding: const EdgeInsets.fromLTRB(24, 22, 24, 20),
                  color: scheme.surface,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '评教 · ${teacher.name.isEmpty ? '未知教师' : teacher.name}',
                                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: scheme.onSurface),
                                ),
                                if (teacher.courseName.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: Text(teacher.courseName, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
                                  ),
                              ],
                            ),
                          ),
                          TextButton(onPressed: _submitting ? null : _closeModal, child: const Text('关闭')),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (_formLoading)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 36),
                          child: LoadingBox(label: '正在获取评教表单…'),
                        )
                      else if (_formError != null && form == null)
                        ErrorBox(_formError!, onRetry: () => _openTeacher(teacher))
                      else if (form != null) ...[
                        Text(
                          '快捷评分',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (var i = 0; i < _ratingLabels.length; i++)
                              _SmallChoice(
                                label: _ratingLabels[i],
                                selected: _answers.values.isNotEmpty &&
                                    form.questions.isNotEmpty &&
                                    _answers[form.questions.first.name] ==
                                        (form.questions.first.options.isEmpty
                                            ? null
                                            : form.questions.first.options[
                                                    i.clamp(0, form.questions.first.options.length - 1).toInt()]
                                                .value),
                                onTap: () => _applyQuickRating(i),
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Flexible(
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (var qi = 0; qi < form.questions.length; qi++)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 14),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          form.questions[qi].text.isEmpty
                                              ? '问题 ${qi + 1}'
                                              : form.questions[qi].text,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            height: 1.45,
                                            color: scheme.onSurface,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            for (final opt in form.questions[qi].options)
                                              _SmallChoice(
                                                label: opt.label,
                                                selected: _answers[form.questions[qi].name] == opt.value,
                                                onTap: () => setState(() => _answers[form.questions[qi].name] = opt.value),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                if (form.subjectiveQuestions.isNotEmpty) ...[
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4, bottom: 10),
                                    child: Text(
                                      '主观题 / 评语',
                                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
                                    ),
                                  ),
                                  for (final q in form.subjectiveQuestions)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 14),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${q.text}${q.required ? ' *' : ''}',
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                              height: 1.45,
                                              color: scheme.onSurface,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          TextField(
                                            controller: _subjectiveControllers[q.name],
                                            enabled: !_submitting,
                                            decoration: const InputDecoration(hintText: '请输入评语'),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        if (_formError != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(_formError!, style: TextStyle(fontSize: 13, color: scheme.error)),
                          ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 46,
                          child: FilledButton(
                            onPressed: _submitting ? null : _submitForm,
                            child: Text(_submitting ? '提交中…' : '提交评教'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const _ratingLabels = ['很符合', '比较符合', '一般', '不太符合', '很不符合'];

class _SmallChoice extends StatelessWidget {
  const _SmallChoice({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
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
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? scheme.onPrimary : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.label, required this.value, required this.color});
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SoftCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
      radius: 20,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: color)),
          const SizedBox(width: 8),
          Text(label, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class _TeacherCard extends StatelessWidget {
  const _TeacherCard({required this.teacher, required this.onTap});
  final EvaluateTeacher teacher;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final done = teacher.evaluated;
    return MouseRegion(
      cursor: done ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: SoftCard(
          padding: const EdgeInsets.all(18),
          radius: 22,
          color: done
              ? scheme.surface.withValues(alpha: 0.55)
              : scheme.surface.withValues(alpha: 0.86),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      teacher.name.isEmpty ? '未知教师' : teacher.name,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  Pill(
                    done ? '已评教' : '未评教',
                    color: done
                        ? const Color(0xFF19A974).withValues(alpha: 0.13)
                        : const Color(0xFFE8853A).withValues(alpha: 0.14),
                    textColor: done ? const Color(0xFF15855C) : const Color(0xFFB9621F),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                teacher.courseName.isEmpty ? '未知课程' : teacher.courseName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, height: 1.4, color: scheme.onSurfaceVariant),
              ),
              if (!done) ...[
                const SizedBox(height: 10),
                Text(
                  '点击开始评教  ›',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.primary),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

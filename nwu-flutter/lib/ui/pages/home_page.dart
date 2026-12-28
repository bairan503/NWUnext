import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../api/nwu_api.dart';
import '../../models.dart';
import '../widgets.dart';
import '../catalog.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.onSessionExpired,
    required this.onProfile,
    required this.onSelect,
    this.details = false,
  });
  final ValueChanged<int> onSelect;
  final bool details;
  final VoidCallback onSessionExpired;
  final ValueChanged<StudentDetail> onProfile;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  StudentDetail? _detail;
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
    });
    try {
      final d = await api.fetchStudentDetail();
      if (!mounted) return;
      setState(() {
        _detail = d;
        _loading = false;
      });
      widget.onProfile(d);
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

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 6) return '凌晨好';
    if (h < 9) return '早上好';
    if (h < 12) return '上午好';
    if (h < 14) return '中午好';
    if (h < 18) return '下午好';
    return '晚上好';
  }

  static const _groups = <String, List<String>>{
    '学籍信息': [
      '学号',
      '姓名',
      '英文名',
      '性别',
      '年级',
      '学制',
      '项目',
      '学历层次',
      '学生类别',
      '院系',
      '专业',
      '方向',
      '入校时间',
      '毕业时间',
      '行政管理院系',
      '学习形式',
      '是否在籍',
      '是否在校',
      '所属校区',
      '所属班级',
      '学籍生效日期',
      '是否有学籍',
      '学籍状态',
      '是否在职',
      '备注',
    ],
    '基本信息': [
      '曾用名',
      '民族',
      '政治面貌',
      '出生年月',
      '证件类型',
      '证件号码',
      '籍贯',
      '国家地区',
      '婚姻状况',
      '入团(党)时间',
      '开户名',
      '开户银行',
      '银行账号',
    ],
    '联系信息': ['电子邮件', '联系电话', '移动电话', '联系地址', '家庭电话', '家庭地址', '家庭地址邮编', '火车站'],
    '考生信息': [
      '入学层次',
      '生源地',
      '准考证号',
      '考生号',
      '毕业学校编号',
      '毕业学校名称',
      '毕业日期',
      '入学方式',
      '培养方式',
      '生源类别',
      '招生录取总分',
      '其他各科分数',
    ],
  };

  String? _valueOf(StudentDetail d, String key) {
    if (key == '姓名') return d.name;
    if (key == '学号') return d.studentId;
    if (key == '院系') return d.college;
    final v = d.extra[key];
    return (v == null || v.trim().isEmpty) ? null : v;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final d = _detail;
    if (widget.details) {
      return ListView(
        children: [
          PageHeader(
            title: '个人信息',
            actions: [RefreshButton(onPressed: _loading ? null : _load)],
          ),
          if (_loading)
            const LoadingBox()
          else if (_error != null)
            ErrorBox(_error!, onRetry: _load)
          else if (d != null) ...[
            for (final group in _groups.entries)
              _buildGroup(context, d, group.key, group.value),
            _buildRemaining(context, d),
          ],
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 30),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_greeting()}，${d == null || d.name.isEmpty ? '同学' : d.name}',
                    style: TextStyle(
                      fontSize: 31,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurface,
                    ),
                  ),
                  if (d != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        [
                          if (d.college.isNotEmpty) d.college,
                          if (d.studentId.isNotEmpty) d.studentId,
                        ].join('  ·  '),
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 14,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (_loading) const ActivityIndicator(),
          ],
        ),
        if (_error != null) ErrorBox(_error!, onRetry: _load),
        for (final group in groups) ...[
          Padding(
            padding: const EdgeInsets.only(top: 30, bottom: 14),
            child: Text(
              group,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          LayoutBuilder(
            builder: (context, c) {
              final cols = c.maxWidth >= 636 ? 6 : 3;
              return Wrap(
                runSpacing: 12,
                children: [
                  for (final (i, item) in catalog.indexed)
                    if (item.$4 == group)
                      SizedBox(
                        width: c.maxWidth / cols - .1,
                        child: _AppIcon(
                          item: item,
                          index: i,
                          onTap: () => widget.onSelect(i),
                        ),
                      ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _buildGroup(
    BuildContext context,
    StudentDetail d,
    String title,
    List<String> keys,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final items = <(String, String)>[];
    for (final k in keys) {
      final v = _valueOf(d, k);
      if (v != null) items.add((k, v));
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: SoftCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 14,
              runSpacing: 12,
              children: [
                for (final (label, value) in items)
                  SizedBox(
                    width: 260,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          value,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRemaining(BuildContext context, StudentDetail d) {
    final known = <String>{for (final list in _groups.values) ...list};
    final remaining = d.extra.entries
        .where((e) => !known.contains(e.key) && e.value.trim().isNotEmpty)
        .toList();
    if (remaining.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: SoftCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '其他信息',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 14,
              runSpacing: 12,
              children: [
                for (final e in remaining)
                  SizedBox(
                    width: 260,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.key,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          e.value,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AppIcon extends StatefulWidget {
  const _AppIcon({
    required this.item,
    required this.index,
    required this.onTap,
  });
  final Service item;
  final int index;
  final VoidCallback onTap;
  @override
  State<_AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<_AppIcon> {
  bool over = false, down = false;
  static const hues = [
    0xff336ad9,
    0xff0c918b,
    0xff8361d8,
    0xff337da8,
    0xffd66c36,
    0xffbc476b,
  ];
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = Color.lerp(
      Color(hues[(widget.index - 1 + widget.index ~/ 7 * 2) % 6]),
      scheme.primary,
      .12,
    )!;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return FocusableActionDetector(
      onShowFocusHighlight: (v) => setState(() => over = v),
      onShowHoverHighlight: (v) => setState(() => over = v),
      mouseCursor: SystemMouseCursors.click,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap();
            return null;
          },
        ),
      },
      child: Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => down = true),
          onTapUp: (_) => setState(() => down = false),
          onTapCancel: () => setState(() => down = false),
          onTap: widget.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                AnimatedScale(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  scale: down
                      ? .92
                      : over
                      ? 1.09
                      : 1,
                  child: Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color.lerp(tint, const Color(0xffffffff), .32)!,
                          tint,
                          tint.withValues(alpha: .84),
                        ],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: tint.withValues(alpha: over ? .35 : .21),
                          blurRadius: over ? 19 : 12,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned(
                          top: 1,
                          left: 3,
                          right: 3,
                          height: 29,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              gradient: const LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Color(0x4affffff), Color(0x00ffffff)],
                              ),
                            ),
                          ),
                        ),
                        Icon(
                          widget.item.$3,
                          size: 29,
                          color: const Color(0xffffffff),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 11),
                Text(
                  widget.item.$2,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: over ? scheme.primary : scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

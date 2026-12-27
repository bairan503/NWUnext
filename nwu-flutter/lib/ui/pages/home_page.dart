import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../api/nwu_api.dart';
import '../../models.dart';
import '../widgets.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.onSessionExpired, required this.onProfile});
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
      '学号', '姓名', '英文名', '性别', '年级', '学制', '项目', '学历层次', '学生类别',
      '院系', '专业', '方向', '入校时间', '毕业时间', '行政管理院系', '学习形式', '是否在籍',
      '是否在校', '所属校区', '所属班级', '学籍生效日期', '是否有学籍', '学籍状态', '是否在职', '备注',
    ],
    '基本信息': [
      '曾用名', '民族', '政治面貌', '出生年月', '证件类型', '证件号码', '籍贯', '国家地区',
      '婚姻状况', '入团(党)时间', '开户名', '开户银行', '银行账号',
    ],
    '联系信息': ['电子邮件', '联系电话', '移动电话', '联系地址', '家庭电话', '家庭地址', '家庭地址邮编', '火车站'],
    '考生信息': [
      '入学层次', '生源地', '准考证号', '考生号', '毕业学校编号', '毕业学校名称', '毕业日期',
      '入学方式', '培养方式', '生源类别', '招生录取总分', '其他各科分数',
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: '个人概览',
          actions: [
            RefreshButton(onPressed: _loading ? null : _load),
          ],
        ),
        Expanded(
          child: _loading
              ? const LoadingBox()
              : _error != null
                  ? Align(
                      alignment: Alignment.topCenter,
                      child: ErrorBox(_error!, onRetry: _load),
                    )
                  : d == null
                      ? const EmptyBox('暂无学籍信息')
                      : SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              GlassPanel(
                                padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 24),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 52,
                                      height: 52,
                                      decoration: BoxDecoration(
                                        color: scheme.primary.withValues(alpha: .12),
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      child: Icon(Icons.person_outline_rounded, size: 27, color: scheme.primary),
                                    ),
                                    const SizedBox(width: 17),
                                    Expanded(child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${_greeting()}，${d.name.isEmpty ? '同学' : d.name}',
                                          style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700, color: scheme.onSurface),
                                        ),
                                        const SizedBox(height: 5),
                                        Text(
                                          [if (d.college.isNotEmpty) d.college, if (d.studentId.isNotEmpty) d.studentId].join('  ·  '),
                                          style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
                                        ),
                                      ],
                                    )),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 18),
                              for (final group in _groups.entries)
                                _buildGroup(context, d, group.key, group.value),
                              _buildRemaining(context, d),
                              const SizedBox(height: 24),
                            ],
                          ),
                        ),
        ),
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
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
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
    final known = <String>{
      for (final list in _groups.values) ...list,
    };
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
                        Text(e.key, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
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

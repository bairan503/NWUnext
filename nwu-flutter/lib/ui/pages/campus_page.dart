import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../api/nwu_api.dart';
import '../../models.dart';
import '../widgets.dart';

import '../catalog.dart';

class CampusPage extends StatefulWidget {
  const CampusPage({
    super.key,
    required this.onExpired,
    required this.service,
    required this.back,
  });
  final Service service;
  final VoidCallback back;
  final VoidCallback onExpired;
  @override
  State<CampusPage> createState() => _CampusPageState();
}

class _CampusPageState extends State<CampusPage> {
  Service get active => widget.service;
  @override
  void didUpdateWidget(CampusPage old) {
    super.didUpdateWidget(old);
    fetch();
  }

  @override
  void initState() {
    super.initState();
    fetch();
  }

  List<Semester> terms = [];
  int? term;
  int generation = 0, page = 1, total = 0;
  bool busy = false;
  String note = '', error = '';
  List<List<String>> rows = [];
  final fields = List.generate(3, (_) => TextEditingController());
  final cache = <String, (DateTime, Map)>{};
  bool get seasonal => const {
    'grades',
    'pre',
    'delay',
    'courses',
    'calendar',
    'confirm',
  }.contains(active.$1);
  @override
  void dispose() {
    for (final f in fields) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> fetch({int at = 1, bool refresh = false}) async {
    final token = ++generation;
    final key = active.$1;
    setState(() {
      busy = true;
      error = '';
      note = '';
      rows = [];
      page = at;
      total = 0;
    });
    try {
      if (seasonal && terms.isEmpty) {
        final data = await api.fetchSemesterList();
        if (!mounted || token != generation) return;
        terms = data.semesters;
        term = data.currentSemesterId ?? terms.firstOrNull?.id;
      }
      if (seasonal && term == null) throw ApiException('未取得学期，请刷新重试');
      final params = {
        'key': key,
        'page': at,
        if (seasonal) 'semester': term,
        if (key == 'courses') ...{
          'course': fields[0].text.trim(),
          'teacher': fields[1].text.trim(),
          'number': fields[2].text.trim(),
        },
      };
      final id = Uri(queryParameters: params.map((k, v) => MapEntry(k, '$v')))
          .query;
      final hit = cache[id];
      final Map data =
          (!refresh &&
              hit != null &&
              DateTime.now().difference(hit.$1).inSeconds < 45)
          ? hit.$2
          : await api.invoke('campus', params) as Map;
      if (!mounted || generation != token) return;
      if (cache.length >= 24) cache.remove(cache.keys.first);
      if (hit == null || !identical(hit.$2, data)) {
        cache[id] = (DateTime.now(), data);
      }
      rows = [for (final r in data['rows'] as List) List<String>.from(r)];
      note = data['note'] as String;
      final info = List<int>.from(data['page']);
      if (info[1] > 0) total = (info[2] / info[1]).ceil();
      if (key == 'calendar' && rows.length >= 3) {
        note = rows.first.join('  ');
        rows = rows.skip(2).toList();
      }
      if (rows.length < 2 && note.isEmpty) note = '当前暂无记录';
    } catch (e) {
      if (!mounted || generation != token) return;
      if (isSessionExpired(e)) {
        widget.onExpired();
        return;
      }
      error = e.toString();
    } finally {
      if (mounted && generation == token) setState(() => busy = false);
    }
  }

  Future<void> open() async {
    try {
      await api.invoke('openForm', {'key': active.$1});
      cache.clear();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = active;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: s.$2,
          subtitle: '教务服务  /  ${s.$4}',
          actions: [
            RefreshButton(
              onPressed: busy ? null : () => fetch(at: page, refresh: true),
            ),
            TextButton(
              onPressed: () {
                generation++;
                widget.back();
              },
              child: const Text('返回'),
            ),
          ],
        ),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (seasonal)
              SemesterPicker(
                semesters: terms,
                selectedId: term,
                onSelected: (v) {
                  term = v;
                  fetch();
                },
                busy: busy,
              ),
            if (formKeys.contains(s.$1))
              FilledButton.icon(
                onPressed: open,
                icon: const Icon(Icons.open_in_new_rounded, size: 17),
                label: const Text('进入教务系统办理'),
              ),
            if (formKeys.contains(s.$1)) const Text('在学校窗口提交，返回后刷新记录。'),
          ],
        ),
        if (s.$1 == 'courses')
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                for (final (i, v) in ['课程名称', '教师', '课程序号'].indexed)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: TextField(
                        controller: fields[i],
                        decoration: InputDecoration(hintText: v),
                      ),
                    ),
                  ),
                FilledButton(
                  onPressed: busy ? null : () => fetch(refresh: true),
                  child: const Text('查询'),
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        if (error.isNotEmpty)
          Text(error, style: TextStyle(color: scheme.error)),
        if (note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(note),
          ),
        Expanded(
          child: busy
              ? const Center(child: ActivityIndicator())
              : rows.isEmpty
              ? const SizedBox.shrink()
              : SoftCard(
                  padding: const EdgeInsets.all(8),
                  child: LayoutBuilder(
                    builder: (context, c) {
                      final n = rows
                          .map((r) => r.length)
                          .reduce((a, b) => a > b ? a : b);
                      final width = (c.maxWidth / n).clamp(
                        s.$1 == 'calendar' ? 76.0 : 112.0,
                        double.infinity,
                      );
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: width * n,
                          child: ListView.builder(
                            key: ValueKey((s.$1, page, term)),
                            itemCount: rows.length,
                            itemBuilder: (context, i) => Container(
                              decoration: BoxDecoration(
                                color: i == 0
                                    ? scheme.primary.withValues(alpha: .12)
                                    : i.isEven
                                    ? scheme.onSurface.withValues(alpha: .035)
                                    : null,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              child: Row(
                                children: [
                                  for (final v in rows[i])
                                    SizedBox(
                                      width: width,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 9,
                                        ),
                                        child: Text(
                                          v,
                                          style: TextStyle(
                                            fontSize: 14,
                                            color: v.endsWith(' 假')
                                                ? scheme.error
                                                : i == 0 || v.endsWith(' 今日')
                                                ? scheme.primary
                                                : scheme.onSurface,
                                            fontWeight: i == 0
                                                ? FontWeight.bold
                                                : FontWeight.normal,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
        if (total > 1 &&
            ['courses', 'rooms', 'alerts', 'credits'].contains(s.$1))
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: page <= 1 ? null : () => fetch(at: page - 1),
                child: const Text('上一页'),
              ),
              Text('$page / $total'),
              TextButton(
                onPressed: page >= total ? null : () => fetch(at: page + 1),
                child: const Text('下一页'),
              ),
            ],
          ),
        const SizedBox(height: 20),
      ],
    );
  }
}

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../api/nwu_api.dart';
import 'widgets.dart';

final appearance = Appearance();
const wallpapers = [
  '默认渐变',
  '校门晨光',
  '冬雪',
  '校园一隅',
  '绿荫',
  '钟楼',
  '银杏',
  '林间光影',
  '金色大道',
  '秋日林荫',
  '弯径',
];

class Appearance extends ChangeNotifier {
  static const colors = [
    0xffa2232d,
    0xff3168c9,
    0xff087b73,
    0xff6945ae,
    0xffaf5c10,
    0xff425369,
  ];
  int accent = 0, mode = 0, wall = 0;
  String issue = '';
  Future<void> pending = Future.value();
  Future<void> load() async {
    try {
      final data = await api.invoke('appearance');
      accent = (data['accent'] as int? ?? 0).clamp(0, 5);
      mode = (data['mode'] as int? ?? 0).clamp(0, 2);
      wall = (data['wall'] as int? ?? 0).clamp(0, wallpapers.length - 1);
      notifyListeners();
    } catch (_) {
      issue = '未读取到本机偏好，已使用默认外观';
    }
  }

  void save() {
    notifyListeners();
    final data = {'accent': accent, 'mode': mode, 'wall': wall};
    pending = pending.then((_) async {
      try {
        await api.invoke('setAppearance', data);
        issue = '';
      } catch (e) {
        issue = '保存失败：$e';
      }
      notifyListeners();
    });
  }
}

int version(String s) {
  final m = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)$').firstMatch(s);
  if (m == null) throw const FormatException('无法识别发布版本');
  return [1, 2, 3].fold(0, (n, i) => n * 100000 + int.parse(m[i]!));
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String message = '当前版本 0.2.2';
  bool checking = false;
  Future<void> check() async {
    setState(() {
      checking = true;
      message = '正在检查 GitHub Releases…';
    });
    try {
      final data = await api.invoke('checkUpdate');
      message = version(data['tag']) > version(data['current'])
          ? '发现新版本 ${data['tag']}，请打开发布页下载更新'
          : '已是最新版本 · ${data['current']}';
    } catch (e) {
      message = '$e';
    }
    if (mounted) setState(() => checking = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: appearance,
    builder: (context, _) {
      final a = appearance;
      final scheme = Theme.of(context).colorScheme;
      Widget section(String title, Widget child) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 14),
              child,
            ],
          ),
        ),
      );
      return ListView(
        children: [
          const PageHeader(title: '程序设置', subtitle: '外观偏好保存在本机'),
          if (a.issue.isNotEmpty) Text(a.issue),
          section(
            '显示模式',
            Wrap(
              spacing: 12,
              children: [
                for (final (i, name) in ['跟随系统', '浅色', '深色'].indexed)
                  if (i == a.mode)
                    FilledButton(onPressed: () {}, child: Text(name))
                  else
                    OutlinedButton(
                      onPressed: () {
                        a.mode = i;
                        a.save();
                      },
                      child: Text(name),
                    ),
              ],
            ),
          ),
          section(
            '主题色',
            Wrap(
              spacing: 14,
              children: [
                for (final (i, c) in Appearance.colors.indexed)
                  Semantics(
                    label: ['西法大红', '湖蓝', '松绿', '紫藤', '琥珀', '岩灰'][i],
                    button: true,
                    selected: a.accent == i,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () {
                          a.accent = i;
                          a.save();
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: Color(c),
                            shape: BoxShape.circle,
                            border: Border.all(
                              width: a.accent == i ? 3 : 0,
                              color: scheme.onSurface.withValues(alpha: .25),
                            ),
                          ),
                          child: i == a.accent
                              ? const Icon(
                                  Icons.check_rounded,
                                  color: Color(0xffffffff),
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          section(
            '校园壁纸',
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (int i = 0; i < wallpapers.length; i++)
                  Semantics(
                    label: wallpapers[i],
                    button: true,
                    selected: i == a.wall,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () {
                          a.wall = i;
                          a.save();
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: 116,
                          height: 74,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: scheme.surface,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              width: 3,
                              color: a.wall == i
                                  ? scheme.primary
                                  : const Color(0x00000000),
                            ),
                            image: i == 0
                                ? null
                                : DecorationImage(
                                    image: AssetImage('assets/campus/$i.jpg'),
                                    fit: BoxFit.cover,
                                  ),
                          ),
                          child: i == 0 ? const Text('默认渐变') : null,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          section(
            '版本更新',
            Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(message),
                FilledButton(
                  onPressed: checking ? null : check,
                  child: const Text('检查更新'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    try {
                      await api.invoke('openRelease');
                    } catch (e) {
                      if (mounted) setState(() => message = '$e');
                    }
                  },
                  child: const Text('打开发布页'),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

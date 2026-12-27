import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../models.dart';
import 'pages/course_table_page.dart';
import 'pages/evaluation_page.dart';
import 'pages/home_page.dart';
import 'pages/plan_page.dart';
import 'pages/selection_page.dart';
import 'widgets.dart';
import 'pages/campus_page.dart';
import 'appearance.dart';

typedef LogoutCallback = Future<void> Function({String? notice});

class ShellPage extends StatefulWidget {
  const ShellPage({
    super.key,
    required this.onLogout,
    required this.onSwitchAccount,
    required this.onProfile,
    this.displayName,
    this.username = '',
  });

  final LogoutCallback onLogout;
  final Future<void> Function() onSwitchAccount;
  final ValueChanged<StudentDetail> onProfile;
  final String? displayName;
  final String username;

  @override
  State<ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends State<ShellPage> {
  static const _destinations = [
    (Icons.space_dashboard_outlined, '首页'),
    (Icons.calendar_today_outlined, '课程表'),
    (Icons.rule_folder_outlined, '培养计划'),
    (Icons.fact_check_outlined, '教学评教'),
    (Icons.menu_book_outlined, '选课'),
    (Icons.grid_view_rounded, '教务服务'),
    (Icons.settings_outlined, '程序设置'),
  ];

  int _index = 0;
  bool _watching = false;
  bool _watchFinished = false;
  bool _accountMenuOpen = false;
  final Map<int, Widget> _pages = {};

  @override
  void initState() {
    super.initState();
    _pages[0] = _buildPage(0);
  }

  void _onSessionExpired() {
    widget.onLogout(notice: '登录已过期，请重新登录');
  }

  Widget _buildPage(int index) => switch (index) {
    0 => HomePage(
      onSessionExpired: _onSessionExpired,
      onProfile: widget.onProfile,
    ),
    1 => CourseTablePage(onSessionExpired: _onSessionExpired),
    2 => PlanPage(onSessionExpired: _onSessionExpired),
    3 => EvaluationPage(onSessionExpired: _onSessionExpired),
    5 => CampusPage(onExpired: _onSessionExpired),
    6 => const SettingsPage(),
    _ => SelectionPage(
      onSessionExpired: _onSessionExpired,
      onWatchChanged: (running) {
        if (mounted && running != _watching) {
          setState(() {
            _watching = running;
            _watchFinished = !running && _index != 4;
          });
        }
      },
    ),
  };

  void _select(int index) {
    if (index == _index) return;
    setState(() {
      _index = index;
      if (index == 4) _watchFinished = false;
      _pages.putIfAbsent(index, () => _buildPage(index));
    });
  }

  String get _accountName {
    final name = widget.displayName?.trim();
    return name != null && name.isNotEmpty ? name : widget.username;
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 820;
    final scheme = Theme.of(context).colorScheme;
    const insets = 16.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        const AppBackground(),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(insets),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GlassPanel(
                  width: compact ? 70 : 212,
                  padding: EdgeInsets.fromLTRB(
                    compact ? 10 : 12,
                    18,
                    compact ? 10 : 12,
                    12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: compact ? 0 : 6,
                        ),
                        child: Row(
                          mainAxisAlignment: compact
                              ? MainAxisAlignment.center
                              : MainAxisAlignment.start,
                          children: [
                            const BrandMark(size: 38),
                            if (!compact) ...[
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '智慧西法大',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 30),
                      Expanded(
                        child: ListView(
                          padding: EdgeInsets.zero,
                          children: [
                            for (final (index, (icon, label))
                                in _destinations.indexed)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: _RailButton(
                                  icon: icon,
                                  label: index == 4 && _watching
                                      ? '选课 · 蹲课中'
                                      : index == 4 && _watchFinished
                                      ? '选课 · 查看结果'
                                      : label,
                                  compact: compact,
                                  selected: _index == index,
                                  onPressed: () => _select(index),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Container(
                        height: 1,
                        color: scheme.outlineVariant.withValues(alpha: .55),
                      ),
                      const SizedBox(height: 8),
                      _RailButton(
                        icon: Icons.person_outline_rounded,
                        label: _accountName.isEmpty ? '账号' : _accountName,
                        compact: compact,
                        trailing: Icons.unfold_more_rounded,
                        onPressed: () => setState(
                          () => _accountMenuOpen = !_accountMenuOpen,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1440),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          compact ? 0 : 10,
                          22,
                          compact ? 0 : 10,
                          0,
                        ),
                        child: SizedBox.expand(
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0, end: _index.toDouble()),
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 240),
                            builder: (context, value, child) {
                              final distance = (value - _index).abs().clamp(
                                0.0,
                                1.0,
                              );
                              return Transform.translate(
                                offset: Offset(0, 7 * distance),
                                child: Opacity(
                                  opacity: 1 - .25 * distance,
                                  child: child,
                                ),
                              );
                            },
                            child: IndexedStack(
                              index: _index,
                              sizing: StackFit.expand,
                              children: [
                                for (var i = 0; i < _destinations.length; i++)
                                  TickerMode(
                                    enabled: i == _index,
                                    child: _pages[i] ?? const SizedBox.shrink(),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_accountMenuOpen) ...[
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _accountMenuOpen = false),
            child: const SizedBox.expand(),
          ),
          Positioned(
            left: 24,
            bottom: 76,
            width: 232,
            child: SoftCard(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _accountName,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (_accountName != widget.username &&
                            widget.username.isNotEmpty)
                          Text(
                            widget.username,
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  _RailButton(
                    icon: Icons.swap_horiz_rounded,
                    label: '切换账号',
                    onPressed: () {
                      setState(() => _accountMenuOpen = false);
                      widget.onSwitchAccount();
                    },
                  ),
                  _RailButton(
                    icon: Icons.logout_rounded,
                    label: '退出登录',
                    onPressed: () {
                      setState(() => _accountMenuOpen = false);
                      widget.onLogout();
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.trailing,
    this.selected = false,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final IconData? trailing;
  final bool selected;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    final content = SizedBox(
      height: 46,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? scheme.primary.withValues(alpha: .12) : null,
          borderRadius: BorderRadius.circular(14),
          border: selected
              ? Border.all(color: scheme.primary.withValues(alpha: .17))
              : null,
        ),
        child: TextButton(
          onPressed: onPressed,
          child: Row(
            children: [
              Icon(icon, size: 20, color: color),
              if (!compact) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected ? scheme.primary : scheme.onSurface,
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                if (trailing != null) Icon(trailing, size: 15, color: color),
              ],
            ],
          ),
        ),
      ),
    );
    return Semantics(
      selected: selected,
      child: compact ? Tooltip(message: label, child: content) : content,
    );
  }
}

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../models.dart';
import 'pages/course_table_page.dart';
import 'pages/evaluation_page.dart';
import 'pages/home_page.dart';
import 'pages/plan_page.dart';
import 'pages/selection_page.dart';
import 'widgets.dart';
import 'catalog.dart';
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
  static final selection = catalog.indexWhere((e) => e.$1 == 'selection');
  static final campusSlot = catalog.indexWhere((e) => e.$1 == 'pre');
  static final settings = catalog.length - 1;
  static bool isCampus(int index) => !const {
    'home',
    'table',
    'selection',
    'plan',
    'evaluation',
    'profile',
    'settings',
  }.contains(catalog[index].$1);
  int get slot => isCampus(_index) ? campusSlot : _index;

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

  Widget _buildPage(int index) => switch (catalog[index].$1) {
    'home' || 'profile' => HomePage(
      onSessionExpired: _onSessionExpired,
      onProfile: widget.onProfile,
      onSelect: _select,
      details: index != 0,
    ),
    'table' => CourseTablePage(onSessionExpired: _onSessionExpired),
    'plan' => PlanPage(onSessionExpired: _onSessionExpired),
    'evaluation' => EvaluationPage(onSessionExpired: _onSessionExpired),
    'settings' => const SettingsPage(),
    'selection' => SelectionPage(
      onSessionExpired: _onSessionExpired,
      onWatchChanged: (running) {
        if (mounted && running != _watching) {
          setState(() {
            _watching = running;
            _watchFinished = !running && _index != selection;
          });
        }
      },
    ),
    _ => CampusPage(
      onExpired: _onSessionExpired,
      service: catalog[index],
      back: () => _select(0),
    ),
  };

  void _select(int index) {
    if (index == _index) return;
    setState(() {
      _index = index;
      if (index == selection) _watchFinished = false;
      if (isCampus(index)) {
        _pages[campusSlot] = _buildPage(index);
      } else {
        _pages.putIfAbsent(index, () => _buildPage(index));
      }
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
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(insets, 2, insets, insets),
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
                      const SizedBox(height: 2),
                      Expanded(
                        child: ListView(
                          padding: EdgeInsets.zero,
                          children: [
                            for (final (index, item)
                                in catalog.take(settings).indexed) ...[
                              if (index > 0 && item.$4 != catalog[index - 1].$4)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    16,
                                    4,
                                    6,
                                  ),
                                  child: compact
                                      ? const SizedBox.shrink()
                                      : Text(
                                          item.$4,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                        ),
                                ),
                              _RailButton(
                                icon: item.$3,
                                label: index == selection && _watching
                                    ? '选课 · 蹲课中'
                                    : index == selection && _watchFinished
                                    ? '选课 · 查看结果'
                                    : item.$2,
                                compact: compact,
                                selected: _index == index,
                                onPressed: () => _select(index),
                              ),
                            ],
                          ],
                        ),
                      ),
                      _RailButton(
                        icon: catalog.last.$3,
                        label: catalog.last.$2,
                        compact: compact,
                        selected: _index == settings,
                        onPressed: () => _select(settings),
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
                              index: slot,
                              sizing: StackFit.expand,
                              children: [
                                for (var i = 0; i < catalog.length; i++)
                                  TickerMode(
                                    enabled: i == slot,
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
              color: scheme.surface,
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
      height: 40,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? scheme.primary.withValues(alpha: .12) : null,
          borderRadius: BorderRadius.circular(14),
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

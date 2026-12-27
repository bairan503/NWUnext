// ignore: deprecated_member_use
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../models.dart';
import 'appearance.dart';

// ignore: deprecated_member_use
export 'package:flutter/material.dart' show Icons;

class AppBackground extends StatelessWidget {
  const AppBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: appearance,
        builder: (context, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 320),
          decoration: BoxDecoration(
            image: appearance.wall == 0
                ? null
                : DecorationImage(
                    image: AssetImage('assets/campus/${appearance.wall}.jpg'),
                    fit: BoxFit.cover,
                    opacity: dark ? .28 : .32,
                  ),
            gradient: RadialGradient(
              center: const Alignment(0.8, -0.95),
              radius: 1.4,
              colors: dark
                  ? const [
                      Color(0xFF1A2944),
                      Color(0xFF111827),
                      Color(0xFF101522),
                    ]
                  : const [
                      Color(0xFFDCE9FD),
                      Color(0xFFF0F4FA),
                      Color(0xFFF7F9FC),
                    ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Translucent surface with an edge highlight and a single, inexpensive shadow.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(24),
    this.radius = 24,
    this.width,
    this.height,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: width,
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xE626334A), Color(0xD91A2335)]
              : const [Color(0xF7FFFFFF), Color(0xCCDDEAFF)],
        ),
        border: Border.all(
          color: const Color(0xFFFFFFFF).withValues(alpha: dark ? 0.13 : 0.9),
        ),
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: scheme.shadow.withValues(alpha: dark ? 0.19 : 0.07),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: child,
    );
  }
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 40});
  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipOval(
      child: Image.asset(
        'assets/campus/crest.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        semanticLabel: '西北政法大学校徽',
      ),
    );
  }
}

/// Opaque, low-contrast cards for dense or scrollable data.
class SoftCard extends StatelessWidget {
  const SoftCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.radius = 16,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Surface(
      color:
          color ?? (dark ? const Color(0xFF1B2536) : const Color(0xFFFCFDFF)),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.55)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
  });
  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.6,
                    color: scheme.onSurface,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 14,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

class RefreshButton extends StatelessWidget {
  const RefreshButton({super.key, required this.onPressed});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: onPressed,
    icon: const Icon(Icons.refresh_rounded, size: 17),
    label: const Text('刷新'),
  );
}

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.color, this.textColor});
  final String text;
  final Color? color;
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color ?? scheme.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: textColor ?? scheme.primary,
        ),
      ),
    );
  }
}

class ErrorBox extends StatelessWidget {
  const ErrorBox(this.message, {super.key, this.onRetry});
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SoftCard(
      color: scheme.errorContainer.withValues(alpha: 0.82),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: scheme.onErrorContainer, fontSize: 14),
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(width: 12),
            TextButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ],
      ),
    );
  }
}

class LoadingBox extends StatelessWidget {
  const LoadingBox({super.key, this.label = '加载中…'});
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(48),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ActivityIndicator(size: 22, color: scheme.primary),
            const SizedBox(width: 14),
            Text(
              label,
              style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Placeholder shown when a list has no rows.
class EmptyBox extends StatelessWidget {
  const EmptyBox(this.message, {super.key, this.hint});
  final String message;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(44),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: scheme.onSurface,
              ),
            ),
            if (hint != null) ...[
              const SizedBox(height: 8),
              Text(
                hint!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 学年 + 学期 两级下拉选择器。只保留当前结果集里真实存在的学期；
/// 任一项改变都会解析成具体 semester.id 并立即触发回调刷新。
class SemesterPicker extends StatelessWidget {
  const SemesterPicker({
    super.key,
    required this.semesters,
    required this.selectedId,
    required this.onSelected,
    this.busy = false,
  });
  final List<Semester> semesters;
  final int? selectedId;
  final ValueChanged<int> onSelected;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    if (semesters.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    Semester? selected;
    for (final s in semesters) {
      if (s.id == selectedId) {
        selected = s;
        break;
      }
    }
    final years = <String>[];
    for (final s in semesters) {
      if (s.schoolYear.trim().isNotEmpty &&
          !years.contains(s.schoolYear.trim())) {
        years.add(s.schoolYear.trim());
      }
    }
    years.sort((a, b) => b.compareTo(a));
    final year =
        selected?.schoolYear.trim() ?? (years.isEmpty ? '' : years.first);
    final terms = semesters.where((s) => s.schoolYear.trim() == year).toList();
    terms.sort((a, b) => _termOrder(a.name).compareTo(_termOrder(b.name)));
    final termNames = <String>[];
    for (final s in terms) {
      if (!termNames.contains(s.name)) termNames.add(s.name);
    }
    final term = selected != null && selected.schoolYear.trim() == year
        ? selected.name
        : '';

    void pickYear(String nextYear) {
      if (nextYear == year) return;
      final candidates =
          semesters.where((s) => s.schoolYear.trim() == nextYear).toList()
            ..sort((a, b) => _termOrder(a.name).compareTo(_termOrder(b.name)));
      if (candidates.isEmpty) return;
      Semester chosen = candidates.first;
      if (selected != null) {
        chosen = candidates.firstWhere(
          (s) => s.name == selected!.name,
          orElse: () => candidates.first,
        );
      }
      onSelected(chosen.id);
    }

    void pickTerm(String nextTerm) {
      for (final s in terms) {
        if (s.name == nextTerm) {
          if (s.id != selectedId) onSelected(s.id);
          return;
        }
      }
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: SoftCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        radius: 20,
        child: Row(
          children: [
            Expanded(
              child: _SemesterDropdown(
                label: '学年',
                value: year,
                hint: '选择学年',
                items: [for (final y in years) (y, y)],
                enabled: !busy,
                onPick: pickYear,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _SemesterDropdown(
                label: '学期',
                value: term,
                hint: '选择学期',
                items: [for (final n in termNames) (n, '第$n学期')],
                enabled: !busy,
                onPick: pickTerm,
              ),
            ),
            if (busy) ...[
              const SizedBox(width: 8),
              ActivityIndicator(size: 18, color: scheme.primary),
            ],
          ],
        ),
      ),
    );
  }

  static int _termOrder(String name) {
    final n = int.tryParse(name.trim());
    if (n != null) return n;
    return 99;
  }
}

class _SemesterDropdown extends StatelessWidget {
  const _SemesterDropdown({
    required this.label,
    required this.value,
    required this.hint,
    required this.items,
    required this.enabled,
    required this.onPick,
  });
  final String label;
  final String value;
  final String hint;
  final List<(String, String)> items;
  final bool enabled;
  final ValueChanged<String> onPick;

  Future<void> _open(BuildContext context) async {
    if (!enabled || items.isEmpty) return;
    final scheme = Theme.of(context).colorScheme;
    final picked = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭',
      barrierColor: const Color(0x33000000),
      transitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (ctx, animation, secondary) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380, maxHeight: 440),
          child: SoftCard(
            padding: const EdgeInsets.all(16),
            radius: 24,
            color: scheme.surface,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 2, 8, 10),
                  child: Text(
                    '选择$label',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final (raw, display) in items)
                          MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => Navigator.of(ctx).pop(raw),
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                                decoration: BoxDecoration(
                                  color: raw == value
                                      ? scheme.primary.withValues(alpha: 0.14)
                                      : const Color(0x00000000),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        display,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: raw == value
                                              ? FontWeight.w800
                                              : FontWeight.w500,
                                          color: raw == value
                                              ? scheme.primary
                                              : scheme.onSurface,
                                        ),
                                      ),
                                    ),
                                    if (raw == value)
                                      Text(
                                        '✓',
                                        style: TextStyle(
                                          color: scheme.primary,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                  ],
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
        ),
      ),
      transitionBuilder: (ctx, anim, sec, child) =>
          FadeTransition(opacity: anim, child: child),
    );
    if (picked != null && picked != value) onPick(picked);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final display = value.isEmpty
        ? hint
        : items
              .firstWhere((e) => e.$1 == value, orElse: () => (value, value))
              .$2;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _open(context),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh.withValues(alpha: 0.42),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      display,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: value.isEmpty
                            ? scheme.onSurfaceVariant
                            : scheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '▾',
                style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Resends a session-expired error to the root so the login screen returns.
bool isSessionExpired(Object error) {
  final s = error.toString();
  return s.contains('登录已过期') || s.contains('尚未登录');
}

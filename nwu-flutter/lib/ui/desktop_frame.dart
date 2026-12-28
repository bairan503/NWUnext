import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'widgets.dart';
import 'window_stub.dart' if (dart.library.js_interop) 'window_web.dart';

const _barHeight = 46.0;

// Prism paints an opaque route behind home. Align its wallpaper with the frame.
class FrameContent extends StatelessWidget {
  const FrameContent({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      Positioned(
        top: desktop ? -_barHeight : 0,
        bottom: 0,
        left: 0,
        right: 0,
        child: const AppBackground(),
      ),
      child,
    ],
  );
}

class DesktopFrame extends StatefulWidget {
  const DesktopFrame({super.key, required this.child});
  final Widget child;
  @override
  State<DesktopFrame> createState() => _DesktopFrameState();
}

class _DesktopFrameState extends State<DesktopFrame> {
  bool maximized = false;
  @override
  void initState() {
    super.initState();
    if (desktop) {
      observeMax((value) {
        if (mounted && value != maximized) setState(() => maximized = value);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        const AppBackground(),
        Column(
          children: [
            if (desktop)
              SizedBox(
                height: _barHeight,
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (_) => windowAction('drag'),
                        onDoubleTap: () => windowAction('maximize'),
                        child: Padding(
                          padding: const EdgeInsets.only(left: 22),
                          child: Row(
                            children: [
                              const BrandMark(size: 24),
                              const SizedBox(width: 10),
                              Text(
                                '智慧西法大',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                  color: scheme.onSurface,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Text(
                                '西北政法大学',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const _WindowButton(
                      '最小化',
                      'minimize',
                      Icons.horizontal_rule_rounded,
                    ),
                    _WindowButton(
                      maximized ? '还原' : '最大化',
                      'maximize',
                      maximized
                          ? Icons.filter_none_rounded
                          : Icons.crop_square_rounded,
                    ),
                    const _WindowButton('关闭', 'close', Icons.close_rounded),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
            Expanded(child: widget.child),
          ],
        ),
        if (desktop && !maximized)
          for (final edge in ['n', 's', 'e', 'w', 'nw', 'ne', 'sw', 'se'])
            Positioned(
              top: edge.contains('s') ? null : 0,
              bottom: edge.contains('n') ? null : 0,
              left: edge.contains('e') ? null : 0,
              right: edge.contains('w') ? null : 0,
              width: edge.contains('e') || edge.contains('w')
                  ? (edge.length == 1 ? 5 : 9)
                  : null,
              height: edge.contains('n') || edge.contains('s')
                  ? (edge.length == 1 ? 5 : 9)
                  : null,
              child: MouseRegion(
                cursor: switch (edge) {
                  'n' || 's' => SystemMouseCursors.resizeUpDown,
                  'e' || 'w' => SystemMouseCursors.resizeLeftRight,
                  'nw' || 'se' => SystemMouseCursors.resizeUpLeftDownRight,
                  _ => SystemMouseCursors.resizeUpRightDownLeft,
                },
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (e) {
                    if (e.buttons == 1) windowAction(edge);
                  },
                ),
              ),
            ),
      ],
    );
  }
}

class _WindowButton extends StatefulWidget {
  const _WindowButton(this.label, this.action, this.icon);
  final String label, action;
  final IconData icon;
  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool over = false;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final red = widget.action == 'close' && over;
    return Semantics(
      label: widget.label,
      button: true,
      child: MouseRegion(
        onEnter: (_) => setState(() => over = true),
        onExit: (_) => setState(() => over = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => windowAction(widget.action),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 130),
            width: 45,
            height: 33,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              color: red
                  ? const Color(0xffc93440)
                  : scheme.onSurface.withValues(alpha: over ? .1 : 0),
            ),
            child: Icon(
              widget.icon,
              size: widget.label == '还原' ? 15 : 18,
              color: red ? const Color(0xffffffff) : scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

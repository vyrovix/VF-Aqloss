import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:aqloss/l10n/l10n.dart';
import 'package:aqloss/theme/aqloss_tokens.dart';

/// A reset button that only activates after the primary pointer has remained
/// down over it for one continuous second.
///
/// Releasing or cancelling the pointer early resets the progress without
/// invoking [onReset]. The accent fill advances from left to right while held.
class HoldToResetButton extends StatefulWidget {
  final Color accentColor;
  final FutureOr<void> Function() onReset;
  final String? label;
  final double width;
  final double height;

  const HoldToResetButton({
    super.key,
    required this.accentColor,
    required this.onReset,
    this.label,
    this.width = 112,
    this.height = 34,
  });

  @override
  State<HoldToResetButton> createState() => _HoldToResetButtonState();
}

class _HoldToResetButtonState extends State<HoldToResetButton>
    with SingleTickerProviderStateMixin {
  static const _holdDuration = Duration(seconds: 1);

  late final AnimationController _fillController = AnimationController(
    vsync: this,
    duration: _holdDuration,
    reverseDuration: const Duration(milliseconds: 140),
  );

  final _buttonKey = GlobalKey();
  Timer? _holdTimer;
  int? _activePointer;
  bool _holding = false;

  void _onPointerDown(PointerDownEvent event) {
    if (_activePointer != null || (event.buttons & kPrimaryButton) == 0) return;

    _activePointer = event.pointer;
    _holding = true;
    _holdTimer?.cancel();
    _fillController.forward(from: 0);

    _holdTimer = Timer(_holdDuration, _completeHold);
  }

  void _onPointerUp(PointerEvent event) {
    if (_activePointer != event.pointer) return;
    _cancelHold();
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (_activePointer != event.pointer) return;
    _cancelHold();
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_activePointer != event.pointer || !_holding) return;
    final renderObject = _buttonKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox) return;
    final localPosition = renderObject.globalToLocal(event.position);
    if (!renderObject.size.contains(localPosition)) _cancelHold();
  }

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _activePointer = null;
    if (!_holding) return;

    _holding = false;
    _fillController.reverse();
  }

  void _completeHold() {
    _holdTimer = null;
    if (!mounted || !_holding) return;

    _holding = false;
    _fillController.value = 1;
    _fillController.reverse();

    unawaited(Future<void>.sync(widget.onReset));
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _fillController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isM3 = context.isMaterial3Ui;
    final onSurface = isM3
        ? Theme.of(context).colorScheme.onSurface
        : context.aq.onSurface;
    final surface = isM3
        ? Theme.of(context).colorScheme.surface
        : context.aq.surface;
    final border = isM3
        ? Theme.of(context).colorScheme.outlineVariant
        : context.aq.border;
    final accentForeground =
        ThemeData.estimateBrightnessForColor(widget.accentColor) ==
            Brightness.light
        ? Colors.black
        : Colors.white;

    return Tooltip(
      message: tr('reset.hold_hint'),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onPointerDown,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerCancel,
          onPointerMove: _onPointerMove,
          child: AnimatedBuilder(
            animation: _fillController,
            builder: (context, _) {
              final progress = _fillController.value;
              final textColor = Color.lerp(
                onSurface.withValues(alpha: 0.78),
                accentForeground,
                progress,
              )!;

              return Container(
                key: _buttonKey,
                width: widget.width,
                height: widget.height,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: surface.withValues(alpha: 0.08)),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: progress,
                        heightFactor: 1,
                        child: ColoredBox(color: widget.accentColor),
                      ),
                    ),
                    Center(
                      child: Text(
                        widget.label ?? tr('reset.action'),
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: widget.height < 32 ? 10 : 11.5,
                          fontWeight: FontWeight.w600,
                          color: textColor,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Settings-row presentation shared by all full-sized reset actions.
class HoldToResetAction extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color accentColor;
  final FutureOr<void> Function() onReset;

  const HoldToResetAction({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accentColor,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    final isM3 = context.isMaterial3Ui;
    final muted = isM3
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : context.aq.onSurfaceMuted;
    final onSurface = isM3
        ? Theme.of(context).colorScheme.onSurface
        : context.aq.onSurface;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isM3 ? 16 : 14,
        vertical: isM3 ? 10 : 11,
      ),
      child: Row(
        children: [
          Padding(
            padding: EdgeInsets.only(top: isM3 ? 0 : 1),
            child: Icon(
              icon,
              size: isM3 ? 24 : 16,
              color: onSurface.withValues(alpha: 0.38),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: isM3
                      ? Theme.of(context).textTheme.bodyLarge
                      : TextStyle(
                          fontSize: 13,
                          color: onSurface.withValues(alpha: 0.82),
                        ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: isM3 ? null : 11,
                    color: muted,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          HoldToResetButton(accentColor: accentColor, onReset: onReset),
        ],
      ),
    );
  }
}

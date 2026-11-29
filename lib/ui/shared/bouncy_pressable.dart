import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Tactile pressable wrapper that scales smoothly when pressed.
///
/// Lazily allocates its [AnimationController] and [Ticker] only on the first
/// interaction, avoiding dozens of idle animation controllers when used inside
/// scrolling lists on mid-range Helio G CPUs.
class BouncyPressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final double scaleDown;
  final Duration duration;
  final Duration reverseDuration;
  final Curve curve;
  final Curve reverseCurve;
  final bool enableHaptic;
  final HitTestBehavior hitTestBehavior;

  const BouncyPressable({
    super.key,
    required this.child,
    this.onPressed,
    this.onLongPress,
    this.scaleDown = 0.94,
    this.duration = const Duration(milliseconds: 100),
    this.reverseDuration = const Duration(milliseconds: 250),
    this.curve = Curves.easeOutCubic,
    this.reverseCurve = Curves.easeOutBack,
    this.enableHaptic = true,
    this.hitTestBehavior = HitTestBehavior.opaque,
  });

  @override
  State<BouncyPressable> createState() => _BouncyPressableState();
}

class _BouncyPressableState extends State<BouncyPressable>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _scaleAnimation;

  AnimationController _ensureController() {
    if (_controller != null) return _controller!;
    final ctrl = AnimationController(
      vsync: this,
      duration: widget.duration,
      reverseDuration: widget.reverseDuration,
    );
    _controller = ctrl;
    _scaleAnimation = Tween<double>(begin: 1.0, end: widget.scaleDown).animate(
      CurvedAnimation(
        parent: ctrl,
        curve: widget.curve,
        reverseCurve: widget.reverseCurve,
      ),
    );
    if (mounted) setState(() {});
    return ctrl;
  }

  @override
  void didUpdateWidget(covariant BouncyPressable oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ctrl = _controller;
    if (ctrl == null) return;

    if (oldWidget.duration != widget.duration) {
      ctrl.duration = widget.duration;
    }
    if (oldWidget.reverseDuration != widget.reverseDuration) {
      ctrl.reverseDuration = widget.reverseDuration;
    }
    if (oldWidget.scaleDown != widget.scaleDown ||
        oldWidget.curve != widget.curve ||
        oldWidget.reverseCurve != widget.reverseCurve) {
      _scaleAnimation = Tween<double>(begin: 1.0, end: widget.scaleDown).animate(
        CurvedAnimation(
          parent: ctrl,
          curve: widget.curve,
          reverseCurve: widget.reverseCurve,
        ),
      );
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _handleTapDown(TapDownDetails details) {
    if (widget.onPressed != null || widget.onLongPress != null) {
      _ensureController().forward();
    }
  }

  void _handleTapUp(TapUpDetails details) {
    if (widget.onPressed != null) {
      if (widget.enableHaptic) {
        HapticFeedback.lightImpact();
      }
      widget.onPressed!();
    }
    _controller?.reverse();
  }

  void _handleTapCancel() {
    _controller?.reverse();
  }

  void _handleLongPress() {
    if (widget.onLongPress != null) {
      if (widget.enableHaptic) {
        HapticFeedback.mediumImpact();
      }
      widget.onLongPress!();
    }
    _controller?.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final scaleAnim = _scaleAnimation;
    return GestureDetector(
      behavior: widget.hitTestBehavior,
      onTapDown: _handleTapDown,
      onTapUp: _handleTapUp,
      onTapCancel: _handleTapCancel,
      onLongPress: _handleLongPress,
      child: scaleAnim != null
          ? ScaleTransition(
              scale: scaleAnim,
              child: widget.child,
            )
          : widget.child,
    );
  }
}

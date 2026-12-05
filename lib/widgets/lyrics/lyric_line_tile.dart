import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/settings_service.dart';
import '../../utils/lyrics.dart';
import 'lyric_sync_clock.dart';
import 'word_synced_line_painter.dart';

enum LyricTileMode { active, adjacent, near, far }

/// Displays a single synced lyric line.
///
/// - Uses direct text color alpha interpolation instead of [AnimatedOpacity]
///   so transitions require ZERO offscreen GPU `saveLayer` allocations.
/// - Only the currently active line subscribes to [syncClock] when word timings
///   are present; all inactive lines remain completely static at 0% CPU.
class LyricLineTile extends StatefulWidget {
  final int index;
  final LyricLine line;
  final int? nextLineStartMs;
  final ValueListenable<int> activeIndex;
  final LyricSyncClock? syncClock;
  final ValueChanged<Duration> onSeek;

  const LyricLineTile({
    super.key,
    required this.index,
    required this.line,
    this.nextLineStartMs,
    required this.activeIndex,
    this.syncClock,
    required this.onSeek,
  });

  @override
  State<LyricLineTile> createState() => _LyricLineTileState();
}

class _LyricLineTileState extends State<LyricLineTile> {
  late LyricTileMode _mode;

  LyricTileMode _computeMode(int active) {
    final diff = (widget.index - active).abs();
    if (diff == 0) return LyricTileMode.active;
    if (diff == 1) return LyricTileMode.adjacent;
    if (diff == 2) return LyricTileMode.near;
    return LyricTileMode.far;
  }

  void _handleActiveChanged() {
    final next = _computeMode(widget.activeIndex.value);
    if (next == _mode) return;
    if (!mounted) return;
    setState(() => _mode = next);
  }

  @override
  void initState() {
    super.initState();
    _mode = _computeMode(widget.activeIndex.value);
    widget.activeIndex.addListener(_handleActiveChanged);
  }

  @override
  void didUpdateWidget(covariant LyricLineTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeIndex != widget.activeIndex) {
      oldWidget.activeIndex.removeListener(_handleActiveChanged);
      widget.activeIndex.addListener(_handleActiveChanged);
    }
    final next = _computeMode(widget.activeIndex.value);
    if (next != _mode) _mode = next;
  }

  @override
  void dispose() {
    widget.activeIndex.removeListener(_handleActiveChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isActive = _mode == LyricTileMode.active;
    final double alpha;
    final double scale;
    switch (_mode) {
      case LyricTileMode.active:
        alpha = 1.0;
        scale = 1.0;
        break;
      case LyricTileMode.adjacent:
        alpha = 0.56;
        scale = 0.97;
        break;
      case LyricTileMode.near:
        alpha = 0.36;
        scale = 0.94;
        break;
      case LyricTileMode.far:
        alpha = 0.22;
        scale = 0.92;
        break;
    }

    final textAlign = switch (widget.line.voice) {
      LyricVoiceSide.right => TextAlign.right,
      LyricVoiceSide.left || LyricVoiceSide.background => TextAlign.center,
    };

    final useWordSync =
        isActive && widget.line.hasWordTimings && widget.syncClock != null;

    final hasLongBreak = isActive &&
        widget.syncClock != null &&
        widget.nextLineStartMs != null &&
        (widget.nextLineStartMs! - widget.line.endMs) >= 4500;

    final reduceEffects = SettingsService.instance.reduceBlur;
    final baseFontSize = widget.line.voice == LyricVoiceSide.background ? 18.0 : 22.0;

    final Widget mainContent;
    if (useWordSync) {
      mainContent = WordSyncedLyricLine(
        line: widget.line,
        clock: widget.syncClock!,
        textAlign: textAlign,
        enableWordLift: !reduceEffects,
        baseStyle: TextStyle(
          color: Colors.white,
          fontSize: baseFontSize,
          fontWeight: FontWeight.w700,
          height: 1.38,
        ),
        onSeek: widget.onSeek,
      );
    } else {
      final shadows = isActive
          ? <Shadow>[
              if (!reduceEffects)
                Shadow(
                  color: Colors.white.withValues(alpha: 0.35),
                  blurRadius: 12,
                  offset: Offset.zero,
                ),
              Shadow(
                color: Colors.black.withValues(alpha: 0.40),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ]
          : <Shadow>[
              Shadow(
                color: Colors.black.withValues(alpha: 0.24),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ];

      mainContent = AnimatedDefaultTextStyle(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        style: TextStyle(
          color: Colors.white.withValues(alpha: alpha),
          fontSize: baseFontSize,
          fontWeight: FontWeight.w700,
          height: 1.38,
          shadows: shadows,
        ),
        child: Text(
          widget.line.content,
          textAlign: textAlign,
          softWrap: true,
        ),
      );
    }

    final translation = widget.line.translation;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: useWordSync
            ? null // WordSyncedLyricLine handles per-word & line taps directly
            : () {
                HapticFeedback.selectionClick();
                widget.syncClock?.notifySeek(widget.line.time);
                widget.onSeek(widget.line.time);
              },
        borderRadius: BorderRadius.circular(18),
        splashColor: Colors.white12,
        highlightColor: Colors.white.withValues(alpha: 0.05),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
          child: AnimatedScale(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            scale: scale,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                mainContent,
                if (translation != null && translation.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    translation,
                    textAlign: textAlign,
                    softWrap: true,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: isActive ? 0.72 : alpha * 0.75),
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      height: 1.3,
                    ),
                  ),
                ],
                if (hasLongBreak)
                  InstrumentalBreakIndicator(
                    breakStartMs: widget.line.endMs,
                    breakEndMs: widget.nextLineStartMs!,
                    clock: widget.syncClock!,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

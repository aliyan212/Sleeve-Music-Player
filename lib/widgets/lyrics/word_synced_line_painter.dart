import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/models/lyric_models.dart';
import 'lyric_sync_clock.dart';

/// Cached layout geometry for a single [LyricWord] across one or more wrapped lines.
class _WordLayoutBox {
  final LyricWord word;
  final List<Rect> rects;
  final double totalWidth;

  const _WordLayoutBox({
    required this.word,
    required this.rects,
    required this.totalWidth,
  });
}

/// High-performance word-by-word synced lyric renderer.
///
/// Pre-computes [TextPainter] layout and exact word bounding rects ONCE whenever
/// the line content or available width changes, then repaints at 60fps inside a
/// single [RepaintBoundary] + [CustomPaint] using `canvas.clipRect` with ZERO
/// offscreen `saveLayer` / `ShaderMask` passes — maintaining silky 60fps even on
/// MediaTek Helio G35 / G80 / G85 / G99 GPUs.
class WordSyncedLyricLine extends StatefulWidget {
  final LyricLine line;
  final LyricSyncClock clock;
  final TextStyle baseStyle;
  final Color sungColor;
  final Color unsungColor;
  final TextAlign textAlign;
  final bool enableWordLift;
  final ValueChanged<Duration> onSeek;

  const WordSyncedLyricLine({
    super.key,
    required this.line,
    required this.clock,
    required this.baseStyle,
    this.sungColor = Colors.white,
    this.unsungColor = const Color(0x59FFFFFF), // ~35% white
    this.textAlign = TextAlign.center,
    this.enableWordLift = true,
    required this.onSeek,
  });

  @override
  State<WordSyncedLyricLine> createState() => _WordSyncedLyricLineState();
}

class _WordSyncedLyricLineState extends State<WordSyncedLyricLine> {
  TextPainter? _unsungPainter;
  TextPainter? _sungPainter;
  List<_WordLayoutBox> _wordBoxes = const [];
  double _lastMaxWidth = -1;
  String _lastContent = '';
  TextStyle? _lastStyle;
  TextDirection _lastDirection = TextDirection.ltr;
  TextScaler _lastTextScaler = TextScaler.noScaling;

  @override
  void dispose() {
    _unsungPainter?.dispose();
    _sungPainter?.dispose();
    super.dispose();
  }

  void _ensureLayout(
    double maxWidth,
    TextDirection textDirection,
    TextScaler textScaler,
  ) {
    if (_unsungPainter != null &&
        (_lastMaxWidth - maxWidth).abs() < 0.5 &&
        _lastContent == widget.line.content &&
        _lastStyle == widget.baseStyle &&
        _lastDirection == textDirection &&
        _lastTextScaler == textScaler) {
      return;
    }

    _unsungPainter?.dispose();
    _sungPainter?.dispose();

    final unsungStyle = widget.baseStyle.copyWith(
      color: widget.unsungColor,
      shadows: const [
        Shadow(
          color: Color(0x38000000),
          blurRadius: 6,
          offset: Offset(0, 1),
        ),
      ],
    );
    final sungStyle = widget.baseStyle.copyWith(
      color: widget.sungColor,
      shadows: [
        Shadow(
          color: widget.sungColor.withValues(alpha: 0.35),
          blurRadius: 10,
          offset: Offset.zero,
        ),
        const Shadow(
          color: Color(0x55000000),
          blurRadius: 6,
          offset: Offset(0, 2),
        ),
      ],
    );

    final unsung = TextPainter(
      text: TextSpan(text: widget.line.content, style: unsungStyle),
      textAlign: widget.textAlign,
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout(minWidth: maxWidth, maxWidth: maxWidth);

    final sung = TextPainter(
      text: TextSpan(text: widget.line.content, style: sungStyle),
      textAlign: widget.textAlign,
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout(minWidth: maxWidth, maxWidth: maxWidth);

    final boxes = <_WordLayoutBox>[];
    final len = widget.line.content.length;
    for (final w in widget.line.words) {
      final start = w.charStart.clamp(0, len);
      final end = w.charEnd.clamp(start, len);
      if (start == end) continue;

      final textBoxes = sung.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
      );
      if (textBoxes.isEmpty) continue;

      final rects = <Rect>[];
      double totalW = 0.0;
      for (final tb in textBoxes) {
        final r = tb.toRect().inflate(0.5);
        rects.add(r);
        totalW += r.width;
      }
      boxes.add(_WordLayoutBox(word: w, rects: rects, totalWidth: totalW));
    }

    _unsungPainter = unsung;
    _sungPainter = sung;
    _wordBoxes = boxes;
    _lastMaxWidth = maxWidth;
    _lastContent = widget.line.content;
    _lastStyle = widget.baseStyle;
    _lastDirection = textDirection;
    _lastTextScaler = textScaler;
  }

  void _handleTapUp(TapUpDetails details) {
    final pos = details.localPosition;
    for (final wb in _wordBoxes) {
      for (final rect in wb.rects) {
        if (rect.inflate(6).contains(pos)) {
          HapticFeedback.selectionClick();
          final target = Duration(milliseconds: wb.word.startMs);
          widget.clock.notifySeek(target);
          widget.onSeek(target);
          return;
        }
      }
    }
    // Fallback: seek to line start
    HapticFeedback.selectionClick();
    widget.clock.notifySeek(widget.line.time);
    widget.onSeek(widget.line.time);
  }

  @override
  Widget build(BuildContext context) {
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width - 72;
        _ensureLayout(maxWidth, textDirection, textScaler);

        final size = Size(maxWidth, (_sungPainter?.height ?? 32.0) + 4.0);

        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTapUp: _handleTapUp,
          child: RepaintBoundary(
            child: CustomPaint(
              size: size,
              painter: _WordSyncedLinePainter(
                clock: widget.clock,
                unsungPainter: _unsungPainter!,
                sungPainter: _sungPainter!,
                wordBoxes: _wordBoxes,
                enableWordLift: widget.enableWordLift,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WordSyncedLinePainter extends CustomPainter {
  final LyricSyncClock clock;
  final TextPainter unsungPainter;
  final TextPainter sungPainter;
  final List<_WordLayoutBox> wordBoxes;
  final bool enableWordLift;

  _WordSyncedLinePainter({
    required this.clock,
    required this.unsungPainter,
    required this.sungPainter,
    required this.wordBoxes,
    required this.enableWordLift,
  }) : super(repaint: clock);

  @override
  void paint(Canvas canvas, Size size) {
    final nowMs = clock.currentMs;
    const baseOffset = Offset(0, 2);

    // 1. Base pass: draw full unsung line once.
    unsungPainter.paint(canvas, baseOffset);

    if (wordBoxes.isEmpty) return;

    // 2. Paint completed words and smoothly sweep currently active words.
    for (final wb in wordBoxes) {
      final w = wb.word;
      if (nowMs < w.startMs) continue;

      if (nowMs >= w.endMs) {
        // Fully sung word: clip each wrapped rect and paint crisp sung text.
        for (final rect in wb.rects) {
          canvas.save();
          canvas.clipRect(rect.shift(baseOffset).inflate(1.5));
          sungPainter.paint(canvas, baseOffset);
          canvas.restore();
        }
        continue;
      }

      // Actively sung word: smooth eased left-to-right sweep + subtle vertical lift.
      final linear = w.progressAt(nowMs);
      final eased = Curves.easeOut.transform(linear);
      final liftY = enableWordLift ? (-1.8 * math.sin(linear * math.pi)) : 0.0;
      final liftedOffset = Offset(0, baseOffset.dy + liftY);

      double remainingPx = wb.totalWidth * eased;
      for (final rect in wb.rects) {
        if (remainingPx <= 0) break;
        final fillWidth = math.min(rect.width, remainingPx);
        remainingPx -= rect.width;

        final shifted = rect.shift(baseOffset);
        final clip = Rect.fromLTRB(
          shifted.left - 1.5,
          shifted.top - 4.0,
          shifted.left + fillWidth,
          shifted.bottom + 3.0,
        );

        canvas.save();
        canvas.clipRect(clip);
        sungPainter.paint(canvas, liftedOffset);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WordSyncedLinePainter oldDelegate) {
    return oldDelegate.unsungPainter != unsungPainter ||
        oldDelegate.sungPainter != sungPainter ||
        oldDelegate.wordBoxes != wordBoxes ||
        oldDelegate.enableWordLift != enableWordLift;
  }
}

/// Subtle 3-dot breathing indicator displayed during long instrumental breaks
/// (`>= 4.5s`) between the current lyric line and the next vocal entry.
class InstrumentalBreakIndicator extends StatelessWidget {
  final int breakStartMs;
  final int breakEndMs;
  final LyricSyncClock clock;

  const InstrumentalBreakIndicator({
    super.key,
    required this.breakStartMs,
    required this.breakEndMs,
    required this.clock,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: clock,
        builder: (context, _) {
          final now = clock.currentMs;
          if (now < breakStartMs || now >= breakEndMs) {
            return const SizedBox.shrink();
          }
          final duration = math.max(1, breakEndMs - breakStartMs);
          final progress = ((now - breakStartMs) / duration).clamp(0.0, 1.0);

          return Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 2),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(3, (i) {
                final segStart = i / 3.0;
                final segEnd = (i + 1) / 3.0;
                final local = ((progress - segStart) / (segEnd - segStart))
                    .clamp(0.0, 1.0);
                final scale = 0.8 + (0.35 * local);
                final alpha = 0.25 + (0.75 * local);
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Transform.scale(
                    scale: scale,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: alpha),
                      ),
                    ),
                  ),
                );
              }),
            ),
          );
        },
      ),
    );
  }
}

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../services/settings_service.dart';
import '../../utils/lyrics.dart';
import 'lyric_line_tile.dart';
import 'lyric_sync_clock.dart';

/// Full lyrics presentation widget supporting word-by-word karaoke sync,
/// line-by-line sync, and plain unsynced lyrics.
///
/// Optimized for MediaTek Helio G GPUs: eliminates the redundant full-screen
/// `ImageFilter.blur(sigma: 36)` artwork layer (Now Playing already provides
/// the ambient backdrop) and skips the full-viewport `ShaderMask` `saveLayer`
/// when [SettingsService.reduceBlur] is enabled.
class SyncedLyricsView extends StatelessWidget {
  final String? rawLyrics;
  final bool isSynced;
  final List<LyricLine> lrcLines;
  final ValueListenable<int> activeLyricIndex;
  final LyricSyncClock? syncClock;
  final ItemScrollController itemScrollController;
  final ItemPositionsListener itemPositionsListener;
  final Uint8List? displayedArtworkBytes;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onUserScroll;
  final int initialScrollIndex;
  final double initialAlignment;

  const SyncedLyricsView({
    super.key,
    required this.rawLyrics,
    required this.isSynced,
    required this.lrcLines,
    required this.activeLyricIndex,
    this.syncClock,
    required this.itemScrollController,
    required this.itemPositionsListener,
    required this.displayedArtworkBytes,
    required this.onSeek,
    required this.onUserScroll,
    this.initialScrollIndex = 0,
    this.initialAlignment = 0.36,
  });

  @override
  Widget build(BuildContext context) {
    Widget lyricsContent;
    if (rawLyrics == null) {
      lyricsContent = Container(
        alignment: Alignment.center,
        child: const Text(
          "No Lyrics Found",
          style: TextStyle(color: Colors.white54, fontSize: 18),
        ),
      );
    } else if (!isSynced || lrcLines.isEmpty) {
      lyricsContent = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: Text(
            rawLyrics!,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w500,
              height: 1.4,
            ),
          ),
        ),
      );
    } else {
      final reduceBlur = SettingsService.instance.reduceBlur;

      lyricsContent = LayoutBuilder(
        builder: (context, constraints) {
          final topPadding = constraints.maxHeight * 0.32;
          final bottomPadding = constraints.maxHeight * 0.48;

          final listWidget = NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is ScrollStartNotification ||
                  notification is UserScrollNotification) {
                onUserScroll();
              }
              return false;
            },
            child: ScrollablePositionedList.builder(
              itemScrollController: itemScrollController,
              itemPositionsListener: itemPositionsListener,
              initialScrollIndex: initialScrollIndex.clamp(
                0,
                lrcLines.isNotEmpty ? lrcLines.length - 1 : 0,
              ),
              initialAlignment: initialAlignment,
              itemCount: lrcLines.length,
              padding: EdgeInsets.only(
                top: topPadding,
                bottom: bottomPadding,
                left: 20,
                right: 20,
              ),
              physics: const BouncingScrollPhysics(),
              itemBuilder: (context, index) {
                final line = lrcLines[index];
                final nextStartMs = (index + 1 < lrcLines.length)
                    ? lrcLines[index + 1].startMs
                    : null;
                return LyricLineTile(
                  index: index,
                  line: line,
                  nextLineStartMs: nextStartMs,
                  activeIndex: activeLyricIndex,
                  syncClock: syncClock,
                  onSeek: (target) {
                    onUserScroll();
                    onSeek(target);
                  },
                );
              },
            ),
          );

          if (reduceBlur) {
            // Skip full-viewport ShaderMask saveLayer in Smooth / Ultra-Lite modes
            // to keep Mali-G52/G57 rasterization under 4ms during scroll & karaoke fill.
            return listWidget;
          }

          return ShaderMask(
            shaderCallback: (Rect bounds) {
              return const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.white,
                  Colors.white,
                  Colors.transparent,
                ],
                stops: [0.0, 0.12, 0.88, 1.0],
              ).createShader(bounds);
            },
            blendMode: BlendMode.dstIn,
            child: listWidget,
          );
        },
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.20),
          borderRadius: BorderRadius.circular(28),
        ),
        child: lyricsContent,
      ),
    );
  }
}

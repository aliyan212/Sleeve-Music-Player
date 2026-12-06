import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart';
import 'package:on_audio_query/on_audio_query.dart';

import '../../core/motion/app_motion.dart';
import '../../services/settings_service.dart';
import '../../ui/shared/fast_artwork_widget.dart';
import '../../ui/shared/snappy_artwork_scroll_physics.dart';

class NowPlayingArtworkCarousel extends StatelessWidget {
  const NowPlayingArtworkCarousel({
    super.key,
    required this.player,
    required this.isFullscreen,
    required this.sequence,
    required this.effectiveIndices,
    required this.pageController,
    required this.isProgrammaticPageChange,
    required this.onUserSwipedToPage,
    required this.displayedSong,
    required this.artworkPulseController,
    required this.primaryColor,
    required this.alignment,
    this.artworkFrameKey,
    this.deferArtworkLoad = false,
    this.cachedArtworkBytes,
  });

  final AudioPlayer player;
  final bool isFullscreen;
  final List<IndexedAudioSource> sequence;
  final List<int> effectiveIndices;
  final PageController pageController;
  final bool isProgrammaticPageChange;
  final ValueChanged<int> onUserSwipedToPage;
  final SongModel displayedSong;
  final AnimationController artworkPulseController;
  final Color? primaryColor;
  final Alignment alignment;
  final GlobalKey? artworkFrameKey;
  final bool deferArtworkLoad;
  final Uint8List? cachedArtworkBytes;

  Widget _buildNowPlayingArtwork({required double side}) {
    return Container(
      width: side,
      height: side,
      decoration: BoxDecoration(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(32),
      ),
      child: const Icon(
        Icons.music_note,
        size: 100,
        color: Colors.white38,
      ),
    );
  }

  Widget _buildArtworkPageView({
    required double side,
  }) {
    if (sequence.isEmpty) {
      final bytes = cachedArtworkBytes;
      if (bytes != null && bytes.isNotEmpty) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(32),
          child: Image.memory(
            bytes,
            width: side,
            height: side,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
          ),
        );
      }
      return _buildNowPlayingArtwork(side: side);
    }

    final itemCount = effectiveIndices.length;

    return PageView.builder(
      controller: pageController,
      physics: SnappyArtworkScrollPhysics(itemCount: itemCount),
      itemCount: itemCount,
      onPageChanged: (page) {
        if (isProgrammaticPageChange) return;
        if (page < 0 || page >= effectiveIndices.length) return;
        onUserSwipedToPage(page);
        final targetSeqIndex = effectiveIndices[page];
        if (targetSeqIndex != player.currentIndex) {
          player.seek(Duration.zero, index: targetSeqIndex);
        }
      },
      itemBuilder: (context, page) {
        if (page < 0 || page >= effectiveIndices.length) {
          return _buildNowPlayingArtwork(side: side);
        }
        final seqIndex = effectiveIndices[page];
        if (seqIndex < 0 || seqIndex >= sequence.length) {
          return _buildNowPlayingArtwork(side: side);
        }
        final currentSource = sequence[seqIndex];
        final tag = currentSource.tag;

        int? songId;
        if (tag is MediaItem) {
          songId = int.tryParse(tag.id);
        } else if (tag is SongModel) {
          songId = tag.id;
        }

        if (songId == null) {
          return _buildNowPlayingArtwork(side: side);
        }

        // Keep PageView + FastArtworkWidget mounted throughout the opening
        // morph (with `deferFetch: deferArtworkLoad`) so transitioning from
        // opening to settled NEVER unmounts/rebuilds the Image state and
        // upgrading low-res -> high-res is 100% gapless with zero flash.
        final artworkWidget = FastArtworkWidget(
          id: songId,
          type: ArtworkType.AUDIO,
          size: kFullArtworkSize,
          quality: 90,
          width: side,
          height: side,
          keepOldArtwork: true,
          animateTransition: false,
          deferFetch: deferArtworkLoad,
          nullArtworkWidget: Container(
            width: side,
            height: side,
            decoration: BoxDecoration(
              color: Colors.white10,
              borderRadius: BorderRadius.circular(32),
            ),
            child: const Icon(
              Icons.music_note,
              size: 100,
              color: Colors.white38,
            ),
          ),
        );

        return ClipRRect(
          borderRadius: BorderRadius.circular(32),
          child: artworkWidget,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxSide = math.min(constraints.maxWidth, constraints.maxHeight);
        final side = (maxSide.isFinite ? maxSide : 320.0).clamp(160.0, 380.0);

        final disablePulse = SettingsService.instance.disableArtworkPulse;

        final card = RepaintBoundary(
          child: ValueListenableBuilder<bool>(
            valueListenable: NowPlayingMorphAnchor.hideFullArtwork,
            builder: (context, hidden, staticCard) {
              return Opacity(
                opacity: (!isFullscreen && hidden) ? 0.0 : 1.0,
                child: staticCard,
              );
            },
            child: SizedBox(
              key: artworkFrameKey,
              width: side,
              height: side,
              child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(32),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.15),
                  width: 0.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: (primaryColor ?? Colors.black).withValues(
                      alpha: 0.45,
                    ),
                    blurRadius: disablePulse ? 28 : 40,
                    spreadRadius: disablePulse ? 4 : 10,
                    offset: const Offset(0, 14),
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.28),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: _buildArtworkPageView(
                side: side,
              ),
            ),
            ),
          ),
        );

        if (disablePulse) {
          return Align(alignment: alignment, child: card);
        }

        final pulse = Tween<double>(begin: 1.0, end: 1.02).animate(
          CurvedAnimation(
            parent: artworkPulseController,
            curve: Curves.easeInOut,
          ),
        );

        return Align(
          alignment: alignment,
          child: ScaleTransition(
            scale: pulse,
            child: card,
          ),
        );
      },
    );
  }
}

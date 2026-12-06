// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:on_audio_query/on_audio_query.dart';

import '../android_notifications.dart';
import '../core/motion/app_motion.dart';
import '../main.dart';
import '../pages/now_playing_page.dart';
import '../pages/queue_page.dart';
import '../services/playback_controller.dart';
import '../services/settings_service.dart';
import '../ui/shared/fast_artwork_widget.dart';
import '../utils/palette_compute.dart';


class MiniPlayer extends StatefulWidget {
  final PlaybackController controller;
  final List<SongModel> songs;
  final int? currentIndex;
  final void Function(SongModel) onTap;
  final void Function(List<SongModel>) onQueueChanged;
  final bool enableHero;

  const MiniPlayer({
    super.key,
    required this.controller,
    required this.songs,
    this.currentIndex,
    required this.onTap,
    required this.onQueueChanged,
    this.enableHero = true,
  });

  static int? _songIdFromTag(dynamic tag) {
    if (tag is SongModel) return tag.id;
    if (tag is MediaItem) return int.tryParse(tag.id);
    return null;
  }

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer> {
  int? _lastResolvedIndex;

  @override
  Widget build(BuildContext context) {
    if (widget.songs.isEmpty) return const SizedBox.shrink();

    return StreamBuilder<SequenceState?>(
      stream: widget.controller.sequenceStateStream,
      builder: (context, snap) {
        final state = snap.data ?? widget.controller.sequenceState;
        final tag = state?.currentSource?.tag;
        final songId = MiniPlayer._songIdFromTag(tag);

        int? resolvedIndex;
        if (songId != null) {
          final idx = widget.songs.indexWhere((s) => s.id == songId);
          if (idx >= 0) resolvedIndex = idx;
        }

        resolvedIndex ??= widget.currentIndex;
        resolvedIndex ??= widget.controller.currentIndex;

        if (resolvedIndex != null &&
            resolvedIndex >= 0 &&
            resolvedIndex < widget.songs.length) {
          _lastResolvedIndex = resolvedIndex;
        } else {
          resolvedIndex = _lastResolvedIndex;
        }

        final index = resolvedIndex;
        final Widget content =
            (index == null || index < 0 || index >= widget.songs.length)
                ? const SizedBox.shrink(key: ValueKey<String>('mini_hidden'))
                : MiniPlayerTile(
                    key: const ValueKey<String>('mini_visible'),
                    controller: widget.controller,
                    song: widget.songs[index],
                    songs: widget.songs,
                    currentIndex: index,
                    onTap: () => widget.onTap(widget.songs[index]),
                    onDismiss: () {
                      setState(() => _lastResolvedIndex = null);
                      widget.controller.stop();
                    },
                    onQueueChanged: widget.onQueueChanged,
                    enableHero: widget.enableHero,
                  );

        return AnimatedSize(
          duration: AppMotion.medium,
          curve: AppMotion.expressiveSpatial,
          alignment: Alignment.bottomCenter,
          child: AnimatedSwitcher(
            duration: AppMotion.medium,
            switchInCurve: AppMotion.emphasizedDecelerate,
            switchOutCurve: AppMotion.emphasizedAccelerateSmooth,
            transitionBuilder: (child, anim) {
              final slide = Tween<Offset>(
                begin: const Offset(0.0, 0.35),
                end: Offset.zero,
              ).animate(anim);
              return FadeTransition(
                opacity: anim,
                child: SlideTransition(position: slide, child: child),
              );
            },
            child: content,
          ),
        );
      },
    );
  }
}

class MiniPlayerTile extends StatefulWidget {
  final PlaybackController controller;
  final SongModel song;
  final List<SongModel> songs;
  final int currentIndex;
  final VoidCallback onTap;
  final VoidCallback onDismiss;
  final void Function(List<SongModel>) onQueueChanged;
  final bool enableHero;

  const MiniPlayerTile({
    super.key,
    required this.controller,
    required this.song,
    required this.songs,
    required this.currentIndex,
    required this.onTap,
    required this.onDismiss,
    required this.onQueueChanged,
    this.enableHero = true,
  });

  @override
  State<MiniPlayerTile> createState() => _MiniPlayerTileState();
}

class _MiniPlayerTileState extends State<MiniPlayerTile>
    with SingleTickerProviderStateMixin {
  static final LinkedHashMap<int, Color> _bgColorCache = LinkedHashMap<int, Color>();
  static const int _bgColorCacheMax = 40;

  late final AnimationController _dragYController;
  final GlobalKey _miniCardKey = GlobalKey();
  final GlobalKey _miniArtworkKey = GlobalKey();
  Color? _bgColor;
  Uint8List? _artworkBytes;
  Timer? _colorDebounceTimer;
  Timer? _artworkDebounceTimer;
  int _colorToken = 0;
  int _artworkToken = 0;

  @override
  void initState() {
    super.initState();
    _dragYController = AnimationController.unbounded(vsync: this, value: 0.0);
    final cachedColor = _bgColorCache[widget.song.id];
    if (cachedColor != null) {
      _bgColor = cachedColor;
    }
    if (hasCachedArtworkBytes(widget.song.id)) {
      _artworkBytes = peekCachedArtworkBytes(widget.song.id);
    }
    _scheduleUpdateColor();
    _scheduleUpdateArtwork(delay: Duration.zero);
  }

  @override
  void didUpdateWidget(covariant MiniPlayerTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.id != widget.song.id) {
      final cachedColor = _bgColorCache[widget.song.id];
      if (cachedColor != null) {
        _bgColor = cachedColor;
      }
      if (hasCachedArtworkBytes(widget.song.id)) {
        _artworkBytes = peekCachedArtworkBytes(widget.song.id);
      }
      _scheduleUpdateColor();
      _scheduleUpdateArtwork();
    }
  }

  @override
  void dispose() {
    NowPlayingMorphAnchor.unregisterMiniKeys(
      cardKey: _miniCardKey,
      artworkKey: _miniArtworkKey,
    );
    _dragYController.dispose();
    _colorDebounceTimer?.cancel();
    _colorDebounceTimer = null;
    _artworkDebounceTimer?.cancel();
    _artworkDebounceTimer = null;
    super.dispose();
  }

  Future<void> _playWithNotificationPermission() async {
    final ok = await ensureNotificationPermissionIfNeeded();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            "Notifications are blocked, so the player notification can't be shown.",
          ),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Settings',
            onPressed: AndroidNotifications.openAppNotificationSettings,
          ),
        ),
      );
    }
    await widget.controller.play();
  }

  void _scheduleUpdateColor() {
    _colorDebounceTimer?.cancel();

    // Mini player can change tracks quickly (skips). Debounce the palette work.
    final token = ++_colorToken;
    _colorDebounceTimer = Timer(const Duration(milliseconds: 250), () {
      _updateColor(widget.song.id, token);
    });
  }

  void _scheduleUpdateArtwork({Duration delay = const Duration(milliseconds: 60)}) {
    _artworkDebounceTimer?.cancel();
    final token = ++_artworkToken;
    _artworkDebounceTimer = Timer(delay, () {
      _updateArtwork(widget.song.id, token);
    });
  }

  Future<void> _updateArtwork(int songId, int token) async {
    try {
      final bytes = await queryArtworkBytesCached(
        songId,
        size: kThumbArtworkSize,
        quality: 90,
      );
      if (!mounted) return;
      if (token != _artworkToken) return;
      if (songId != widget.song.id) return;
      if (!identical(_artworkBytes, bytes)) {
        setState(() => _artworkBytes = bytes);
      }
      // Quietly pre-warm full-res artwork for the active playing song so
      // opening Now Playing from MiniPlayer starts crisp at high-res immediately.
      if (!hasCachedArtworkBytes(songId, size: kFullArtworkSize)) {
        unawaited(
          queryArtworkBytesCached(
            songId,
            size: kFullArtworkSize,
            quality: 90,
            isStillNeeded: () => mounted && widget.song.id == songId,
          ),
        );
      }
    } catch (_) {
      // Keep existing artwork bytes if retrieval fails.
    }
  }

  Future<void> _updateColor(int songId, int token) async {
    try {
      final cached = _bgColorCache.remove(songId);
      if (cached != null) {
        // LRU: re-insert as most recently used.
        _bgColorCache[songId] = cached;

        if (!mounted) return;
        if (token != _colorToken) return;
        if (songId != widget.song.id) return;

        setState(() => _bgColor = cached);
        return;
      }

      // Reuse the exact same canonical thumbnail tier already fetched for MiniPlayer!
      final bytes = await queryArtworkBytesCached(
        songId,
        size: kThumbArtworkSize,
        quality: 80,
      );

      if (!mounted) return;
      if (token != _colorToken) return;
      if (songId != widget.song.id) return;

      if (bytes == null) {
        setState(() => _bgColor = null);
        return;
      }

      final result = await computePaletteFromBytes(bytes);

      if (!mounted) return;
      if (token != _colorToken) return;
      if (songId != widget.song.id) return;

      final primaryColorInt = result['primary'] ?? 0xFF222222;
      final secondaryColorInt = result['secondary'] ?? primaryColorInt;
      final tertiaryColorInt = result['tertiary'] ?? secondaryColorInt;

      final primary = boostVibrance(
        Color(primaryColorInt),
        extraSaturation: 0.5,
        extraLightness: 0.08,
      );
      final secondary = boostVibrance(
        Color(secondaryColorInt),
        extraSaturation: 0.42,
        extraLightness: -0.02,
      );
      final tertiary = boostVibrance(
        Color(tertiaryColorInt),
        extraSaturation: 0.46,
        extraLightness: 0.04,
      );
      final baseColor = primary;

      _bgColorCache.remove(songId);
      _bgColorCache[songId] = baseColor;
      while (_bgColorCache.length > _bgColorCacheMax) {
        _bgColorCache.remove(_bgColorCache.keys.first);
      }

      NowPlayingPage.paletteCache.remove(songId);
      NowPlayingPage.paletteCache[songId] = (
        primary: primary,
        secondary: secondary,
        tertiary: tertiary,
      );
      while (NowPlayingPage.paletteCache.length >
          NowPlayingPage.paletteCacheMax) {
        NowPlayingPage.paletteCache.remove(
          NowPlayingPage.paletteCache.keys.first,
        );
      }

      setState(() => _bgColor = baseColor);
    } catch (_) {}
  }

  void _handleOpenNowPlaying() {
    NowPlayingMorphAnchor.captureFromMiniPlayer(
      cardKey: _miniCardKey,
      artworkKey: _miniArtworkKey,
      songId: widget.song.id,
      artworkBytes: peekCachedArtworkBytes(widget.song.id, size: kFullArtworkSize) ??
          _artworkBytes,
    );
    widget.onTap();
  }

  void _openQueue() {
    Navigator.push(
      context,
      AppMotion.queueSheetRoute<void>(
        QueuePage(
          player: widget.controller.player,
          songs: widget.songs,
          currentIndex: widget.controller.currentIndex ?? 0,
          onPlayIndex: (index) {
            widget.controller.seek(Duration.zero, index: index);
          },
          onQueueChanged: widget.onQueueChanged,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    NowPlayingMorphAnchor.registerMiniKeys(
      cardKey: _miniCardKey,
      artworkKey: _miniArtworkKey,
    );
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Keep the mini player above system gesture/navigation areas.
    final mq = MediaQuery.of(context);
    final bottomInset = math.max(mq.padding.bottom, mq.systemGestureInsets.bottom);
    // Keep just a small buffer above the system inset so the area under the
    // mini-player stays visually open.
    final extraBottom = (bottomInset * 0.2).clamp(0.0, 8.0);

    Color adjustedBgColor;
    if (_bgColor != null) {
      final hsl = HSLColor.fromColor(_bgColor!);
      if (isDark) {
        adjustedBgColor = hsl
            .withSaturation((hsl.saturation * 0.85).clamp(0.0, 1.0))
            .withLightness((hsl.lightness * 0.45).clamp(0.15, 0.35))
            .toColor();
      } else {
        adjustedBgColor = hsl
            .withSaturation((hsl.saturation * 0.6).clamp(0.0, 1.0))
            .withLightness((hsl.lightness * 0.3 + 0.6).clamp(0.7, 0.9))
            .toColor();
      }
    } else {
      adjustedBgColor = isDark
          ? Theme.of(context).colorScheme.secondaryContainer
          : Theme.of(context).colorScheme.primaryContainer;
    }

    final bgColor = adjustedBgColor;
    final luminance = bgColor.computeLuminance();
    final textColor = luminance > 0.5 ? Colors.black87 : Colors.white;
    final subTextColor = luminance > 0.5 ? Colors.black54 : Colors.white70;

    final reduceBlur = SettingsService.instance.reduceBlur;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final thumbCachePx = (52 * dpr * 1.25).round().clamp(160, 360);

    final Widget miniProgressBar = RepaintBoundary(
      child: ValueListenableBuilder<bool>(
        valueListenable: appIsForeground,
        builder: (context, isFg, _) {
          Widget buildBar(Duration pos) {
            final totalMs = widget.controller.duration?.inMilliseconds ?? 1;
            final progress = (pos.inMilliseconds / (totalMs > 0 ? totalMs : 1))
                .clamp(0.0, 1.0);
            return LinearProgressIndicator(
              value: progress,
              minHeight: 3,
              color: textColor.withValues(alpha: 0.9),
              backgroundColor: Colors.transparent,
            );
          }

          if (!isFg) {
            return buildBar(widget.controller.position ?? Duration.zero);
          }

          return StreamBuilder<Duration>(
            stream: widget.controller.positionStream,
            builder: (context, snap) => buildBar(
              snap.data ?? widget.controller.position ?? Duration.zero,
            ),
          );
        },
      ),
    );

    final Widget backdropLayer = reduceBlur
        ? DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  bgColor.withValues(alpha: isDark ? 0.94 : 0.96),
                  bgColor.withValues(alpha: isDark ? 0.88 : 0.92),
                ],
              ),
              border: Border.all(
                color: (isDark ? Colors.white : Colors.black).withValues(
                  alpha: isDark ? 0.08 : 0.06,
                ),
                width: 0.5,
              ),
              borderRadius: BorderRadius.circular(24),
            ),
          )
        : BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    bgColor.withValues(alpha: 0.48),
                    bgColor.withValues(alpha: 0.36),
                  ],
                ),
              ),
            ),
          );

    return GestureDetector(
      onVerticalDragStart: (_) {
        if (_dragYController.isAnimating) _dragYController.stop();
      },
      onVerticalDragUpdate: (details) {
        final next = _dragYController.value + (details.primaryDelta ?? 0.0) * 0.65;
        _dragYController.value = next.clamp(-28.0, 44.0);
      },
      onVerticalDragEnd: (details) {
        final dy = _dragYController.value;
        final vy = details.velocity.pixelsPerSecond.dy;
        if (vy < -280 || dy < -20) {
          // Swipe up - open now playing
          HapticFeedback.lightImpact();
          _dragYController.value = 0.0;
          _handleOpenNowPlaying();
        } else if (vy > 320 || dy > 32) {
          // Swipe down - dismiss/stop
          HapticFeedback.lightImpact();
          _dragYController.value = 0.0;
          widget.onDismiss();
        } else if (dy != 0.0) {
          _dragYController.animateWith(
            SpringSimulation(AppMotion.expressiveSpring, dy, 0.0, vy / 1000.0),
          );
        }
      },
      onHorizontalDragEnd: (details) {
        if (details.velocity.pixelsPerSecond.dx < -300) {
          // Swipe left - next track
          if (widget.controller.hasNext) {
            HapticFeedback.selectionClick();
            widget.controller.seekToNext();
          }
        } else if (details.velocity.pixelsPerSecond.dx > 300) {
          // Swipe right - previous track
          HapticFeedback.selectionClick();
          final pos = widget.controller.position ?? Duration.zero;
          if (pos > const Duration(seconds: 10)) {
            widget.controller.seek(Duration.zero);
          } else if (widget.controller.hasPrevious) {
            widget.controller.seekToPrevious();
          } else {
            widget.controller.seek(Duration.zero);
          }
        }
      },
      onLongPress: _openQueue,
      child: AnimatedBuilder(
        animation: _dragYController,
        builder: (context, tileChild) {
          final dy = _dragYController.value;
          return dy == 0.0
              ? tileChild!
              : Transform.translate(offset: Offset(0, dy), child: tileChild);
        },
        child: Container(
        height: 80,
        margin: EdgeInsets.fromLTRB(12, 0, 12, 6 + extraBottom),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.14 : 0.08),
              blurRadius: reduceBlur ? 10 : 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          key: _miniCardKey,
          borderRadius: BorderRadius.circular(24),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Static / isolated backdrop layer — never invalidated by 200ms progress ticks!
              Positioned.fill(child: RepaintBoundary(child: backdropLayer)),
              // Decoupled progress bar on its own repaint layer
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: miniProgressBar,
              ),
              Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onVerticalDragEnd: (details) {
                            if (details.primaryVelocity != null &&
                                details.primaryVelocity! < -180) {
                              HapticFeedback.lightImpact();
                              _handleOpenNowPlaying();
                            }
                          },
                          onScaleUpdate: (details) {
                            if (details.scale > 1.08) {
                              HapticFeedback.lightImpact();
                              _handleOpenNowPlaying();
                            }
                          },
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () {
                                HapticFeedback.lightImpact();
                                _handleOpenNowPlaying();
                              },
                              borderRadius: BorderRadius.circular(24),
                              child: Padding(
                                padding: const EdgeInsets.only(left: 10),
                                child: Row(
                                  children: [
                                    Builder(
                                      builder: (context) {
                                        final artworkContainer = ValueListenableBuilder<bool>(
                                          valueListenable: NowPlayingMorphAnchor.hideMiniArtwork,
                                          builder: (context, hidden, artChild) {
                                            return Opacity(
                                              key: _miniArtworkKey,
                                              opacity: hidden ? 0.0 : 1.0,
                                              child: artChild,
                                            );
                                          },
                                          child: Container(
                                            decoration: BoxDecoration(
                                              borderRadius: BorderRadius.circular(14),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black.withValues(alpha: 0.3),
                                                  blurRadius: 8,
                                                  offset: const Offset(0, 2),
                                                ),
                                              ],
                                            ),
                                            child: ClipRRect(
                                              borderRadius: BorderRadius.circular(14),
                                              child: _artworkBytes != null
                                                  ? Image.memory(
                                                      _artworkBytes!,
                                                      width: 52,
                                                      height: 52,
                                                      cacheWidth: thumbCachePx,
                                                      cacheHeight: thumbCachePx,
                                                      fit: BoxFit.cover,
                                                      gaplessPlayback: true,
                                                      filterQuality: FilterQuality.medium,
                                                    )
                                                  : Container(
                                                      width: 52,
                                                      height: 52,
                                                      decoration: BoxDecoration(
                                                        color: Colors.black12,
                                                        borderRadius: BorderRadius.circular(14),
                                                      ),
                                                      child: Icon(
                                                        Icons.music_note,
                                                        color: textColor,
                                                      ),
                                                    ),
                                            ),
                                          ),
                                        );

                                        if (!widget.enableHero) {
                                          return artworkContainer;
                                        }

                                        return Hero(
                                          tag: 'now_playing_artwork_${widget.song.id}',
                                          createRectTween: (begin, end) =>
                                              MaterialRectArcTween(
                                                begin: begin,
                                                end: end,
                                              ),
                                          flightShuttleBuilder: (
                                            flightContext,
                                            animation,
                                            flightDirection,
                                            fromHeroContext,
                                            toHeroContext,
                                          ) {
                                            final curved = CurvedAnimation(
                                              parent: animation,
                                              curve: Curves.easeOutCubic,
                                            );
                                            final toHero = toHeroContext.widget as Hero;
                                            return AnimatedBuilder(
                                              animation: curved,
                                              builder: (context, _) {
                                                final t = flightDirection == HeroFlightDirection.push
                                                    ? curved.value
                                                    : (1.0 - curved.value);
                                                final radius = BorderRadius.lerp(
                                                  BorderRadius.circular(14),
                                                  BorderRadius.circular(28),
                                                  t,
                                                );
                                                return Material(
                                                  type: MaterialType.transparency,
                                                  child: ClipRRect(
                                                    borderRadius: radius ??
                                                        BorderRadius.circular(20),
                                                    child: toHero.child,
                                                  ),
                                                );
                                              },
                                            );
                                          },
                                          child: artworkContainer,
                                        );
                                      },
                                    ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        AnimatedSwitcher(
                                          duration: const Duration(
                                            milliseconds: 240,
                                          ),
                                          transitionBuilder:
                                              (child, animation) {
                                            return SlideTransition(
                                              position: Tween<Offset>(
                                                begin: const Offset(0.0, 0.2),
                                                end: Offset.zero,
                                              ).animate(
                                                CurvedAnimation(
                                                  parent: animation,
                                                  curve: Curves.easeOutCubic,
                                                ),
                                              ),
                                              child: FadeTransition(
                                                opacity: animation,
                                                child: child,
                                              ),
                                            );
                                          },
                                          child: Text(
                                            widget.song.title,
                                            key: ValueKey(
                                              'mini_title_${widget.song.id}',
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontWeight: FontWeight.w700,
                                              color: textColor,
                                              fontSize: 14,
                                              letterSpacing: -0.3,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        AnimatedSwitcher(
                                          duration: const Duration(
                                            milliseconds: 240,
                                          ),
                                          transitionBuilder:
                                              (child, animation) {
                                            return SlideTransition(
                                              position: Tween<Offset>(
                                                begin: const Offset(0.0, 0.2),
                                                end: Offset.zero,
                                              ).animate(
                                                CurvedAnimation(
                                                  parent: animation,
                                                  curve: Curves.easeOutCubic,
                                                ),
                                              ),
                                              child: FadeTransition(
                                                opacity: animation,
                                                child: child,
                                              ),
                                            );
                                          },
                                          child: Text(
                                            widget.song.artist ?? 'Unknown',
                                            key: ValueKey(
                                              'mini_artist_${widget.song.id}',
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: subTextColor,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      ),
                      _buildControlButton(
                        Icons.skip_previous_rounded,
                        textColor,
                        () {
                          final pos = widget.controller.position ?? Duration.zero;
                          if (pos > const Duration(seconds: 10)) {
                            widget.controller.seek(Duration.zero);
                          } else if (widget.controller.hasPrevious) {
                            widget.controller.seekToPrevious();
                          } else {
                            widget.controller.seek(Duration.zero);
                          }
                        },
                      ),
                      StreamBuilder<PlayerState>(
                        stream: widget.controller.playerStateStream,
                        builder: (context, snap) {
                          final playing = (snap.data?.playing ?? false) &&
                              snap.data?.processingState !=
                                  ProcessingState.completed;
                          return _buildControlButton(
                            playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            textColor,
                            playing ? widget.controller.pause : _playWithNotificationPermission,
                            size: 32,
                          );
                        },
                      ),
                      _buildControlButton(
                        Icons.skip_next_rounded,
                        textColor,
                        () => widget.controller.hasNext ? widget.controller.seekToNext() : null,
                      ),
                      const SizedBox(width: 6),
                    ],
                  ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildControlButton(
    IconData icon,
    Color color,
    VoidCallback? onPressed, {
    double size = 24,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onPressed == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onPressed();
              },
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            transitionBuilder: (child, animation) {
              return ScaleTransition(
                scale: CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeOutBack,
                ),
                child: FadeTransition(opacity: animation, child: child),
              );
            },
            child: Icon(
              icon,
              key: ValueKey(icon),
              color: color,
              size: size,
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:async';
import 'dart:math' as math;
import 'dart:collection';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/motion/app_motion.dart';

import '../widgets/now_playing/now_playing_header.dart';
import '../widgets/now_playing/now_playing_artwork_carousel.dart';
import '../widgets/now_playing_lyrics_view.dart';

import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audiotags/audiotags.dart';
import 'package:audio_service/audio_service.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import '../android_notifications.dart';
import '../utils/palette_compute.dart';
import '../ui/shared/fast_artwork_widget.dart';
import '../ui/shared/squiggly_seek_bar.dart';
import '../widgets/now_playing_transport.dart';
import '../utils/lyrics.dart';
import '../utils/format_utils.dart';
import '../main.dart';
import '../services/loved_songs_service.dart';
import '../services/app_state_controller.dart';
import '../widgets/now_playing/now_playing_mesh_background.dart';
import '../widgets/now_playing/now_playing_frosted_background.dart';
import '../widgets/now_playing/now_playing_landscape_view.dart';
import '../widgets/lyrics/lyric_sync_clock.dart';
import '../services/settings_service.dart';
import '../ui/shared/bouncy_pressable.dart';
import 'queue_page.dart';

class NowPlayingPage extends StatefulWidget {
  final AudioPlayer player;
  final SongModel song;
  final List<SongModel> songs;
  final Function(List<SongModel>)? onQueueChanged;
  final void Function(SongModel song) onOpenAlbum;
  final void Function(SongModel song) onOpenArtist;
  final ValueChanged<SongModel>? onSongUpdated;

  static final LinkedHashMap<
    int,
    ({Color primary, Color secondary, Color tertiary})
  >
  paletteCache =
      LinkedHashMap<int, ({Color primary, Color secondary, Color tertiary})>();
  static const int paletteCacheMax = 30;

  const NowPlayingPage({
    super.key,
    required this.player,
    required this.song,
    required this.songs,
    this.onQueueChanged,
    required this.onOpenAlbum,
    required this.onOpenArtist,
    this.onSongUpdated,
  });
  @override
  State<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends State<NowPlayingPage>
    with TickerProviderStateMixin {

  final ItemScrollController _lyricItemScrollController =
      ItemScrollController();
  final ItemPositionsListener _lyricItemPositionsListener =
      ItemPositionsListener.create();
  Color? _primaryColor;
  Color? _secondaryColor;
  Color? _tertiaryColor;
  late SongModel _displayedSong;
  bool _showLyrics = false;
  String? _rawLyrics;
  List<LyricLine> _lrcLines = [];
  List<int> _lrcTimesMs = const <int>[];
  bool _isSynced = false;
  bool _isWordSynced = false;
  int _currentLyricIndex = -1;
  final ValueNotifier<int> _activeLyricIndex = ValueNotifier<int>(0);
  late final LyricSyncClock _lyricSyncClock;
  StreamSubscription<int?>? _indexSub;
  bool _autoScrollEnabled = true;
  Timer? _resumeAutoScrollTimer;

  Timer? _paletteDebounceTimer;
  Timer? _paletteLockTimer;
  Timer? _artworkBytesDebounceTimer;
  int _paletteToken = 0;
  int _artworkBytesToken = 0;
  Uint8List? _displayedArtworkBytes;
  DateTime? _lastPaletteAppliedAt;
  static const Duration _paletteMinDisplayWindow = Duration(milliseconds: 440);
  ({int songId, int token, Color? primary, Color? secondary, Color? tertiary})?
  _pendingPalette;

  late final AnimationController _bgGradientController;
  late final AnimationController _artworkPulseController;
  late PageController _portraitPageController;
  late PageController _fullscreenPageController;
  StreamSubscription<PlayerState>? _nowPlayingPlayerStateSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<bool>? _shuffleSub;
  StreamSubscription<List<int>>? _shuffleIndicesSub;
  bool _isProgrammaticPageChange = false;
  int? _userSwipedToPage;

  bool _disableMotion = false;
  bool _fullscreenLandscape = false;
  bool _fullscreenControlsVisible = false;
  final GlobalKey _fullArtworkKey = GlobalKey();
  final GlobalKey _pageRootKey = GlobalKey();
  bool _openingTransitionDone = false;
  bool _deferredWorkStarted = false;
  Animation<double>? _attachedRouteAnimation;
  Timer? _openingFallbackTimer;

  List<int> _getEffectiveIndices() {
    if (widget.player.shuffleModeEnabled) {
      final sh = widget.player.shuffleIndices;
      if (sh.isNotEmpty) return sh;
    }
    final seqLen = widget.player.sequence.length;
    return List.generate(seqLen, (i) => i);
  }

  int _pageForSequenceIndex(int seqIndex, List<int> effectiveIndices) {
    if (effectiveIndices.isEmpty) return 0;
    final pos = effectiveIndices.indexOf(seqIndex);
    return pos >= 0 ? pos : seqIndex.clamp(0, effectiveIndices.length - 1);
  }

  void _syncSpecificController(
    PageController controller,
    void Function(PageController) onRecreated,
    int targetPage,
  ) {
    if (controller.hasClients) {
      final page = controller.page;
      if (page != null && (page - targetPage).abs() < 0.05) {
        return;
      }
      final currentPage = page?.round() ?? -1;
      if (currentPage != targetPage) {
        _isProgrammaticPageChange = true;
        final isAdjacent = (currentPage - targetPage).abs() == 1;
        if (isAdjacent) {
          controller
              .animateToPage(
                targetPage,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
              )
              .whenComplete(() {
                _isProgrammaticPageChange = false;
              });
        } else {
          controller.jumpToPage(targetPage);
          _isProgrammaticPageChange = false;
        }
      }
    } else {
      controller.dispose();
      onRecreated(PageController(initialPage: targetPage, keepPage: false));
    }
  }

  void _syncPageController(int targetPage) {
    _syncSpecificController(
      _portraitPageController,
      (c) => _portraitPageController = c,
      targetPage,
    );
    _syncSpecificController(
      _fullscreenPageController,
      (c) => _fullscreenPageController = c,
      targetPage,
    );
  }

  @override
  void initState() {
    super.initState();
    NowPlayingMorphAnchor.isLyricsShowing = false;
    _displayedSong = widget.song;
    final cachedPalette = NowPlayingPage.paletteCache[_displayedSong.id];
    if (cachedPalette != null) {
      _primaryColor = cachedPalette.primary;
      _secondaryColor = cachedPalette.secondary;
      _tertiaryColor = cachedPalette.tertiary;
    }

    final initialEffective = _getEffectiveIndices();
    final initialPage = _pageForSequenceIndex(
      widget.player.currentIndex ?? 0,
      initialEffective,
    );
    _portraitPageController = PageController(
      initialPage: initialPage,
      keepPage: false,
    );
    _fullscreenPageController = PageController(
      initialPage: initialPage,
      keepPage: false,
    );
    if (hasCachedArtworkBytes(_displayedSong.id, size: kFullArtworkSize)) {
      _displayedArtworkBytes = peekCachedArtworkBytes(
        _displayedSong.id,
        size: kFullArtworkSize,
      );
    } else if (hasCachedArtworkBytes(_displayedSong.id, size: kThumbArtworkSize)) {
      _displayedArtworkBytes = peekCachedArtworkBytes(
        _displayedSong.id,
        size: kThumbArtworkSize,
      );
    }

    _lyricSyncClock = LyricSyncClock(player: widget.player, vsync: this);
    _lyricSyncClock.addListener(_onLyricClockTick);

    _bgGradientController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 14),
    );

    _artworkPulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    );

    appIsForeground.addListener(_handleForegroundChanged);

    _nowPlayingPlayerStateSub = widget.player.playerStateStream.listen((state) {
      // Keep pulse only while playing and allowed by PerformanceProfile.
      if (_disableMotion || SettingsService.instance.disableArtworkPulse) {
        if (_artworkPulseController.isAnimating) _artworkPulseController.stop();
        return;
      }
      if (!appIsForeground.value) {
        if (_artworkPulseController.isAnimating) _artworkPulseController.stop();
        return;
      }
      final isPlaying =
          state.playing && state.processingState != ProcessingState.completed;
      if (isPlaying && _openingTransitionDone) {
        if (!_artworkPulseController.isAnimating) {
          _artworkPulseController.repeat(reverse: true);
        }
      } else {
        if (_artworkPulseController.isAnimating) {
          _artworkPulseController.stop();
        }
      }
    });

    // Defer lyrics I/O, high-res MediaStore artwork queries, palette isolate
    // computation, and idle pulse/mesh animations until the opening morph
    // finishes (see `_attachOpeningTransitionListener` in didChangeDependencies)
    // so frame 0..25 stay locked at 60fps with zero mid-flight `setState`s.

    _indexSub = widget.player.currentIndexStream.listen((index) {
      if (!mounted) return;
      if (index == null || index < 0) return;

      // Get the current song from the player's sequence to handle queue changes correctly
      final sequence = widget.player.sequence;
      if (index >= sequence.length) return;

      final currentSource = sequence[index];
      final tag = currentSource.tag;

      // Find the song by matching the tag (which contains song id or MediaItem)
      SongModel? newSong;
      if (tag is MediaItem) {
        final songId = int.tryParse(tag.id);
        if (songId != null) {
          newSong = widget.songs.cast<SongModel?>().firstWhere(
            (s) => s?.id == songId,
            orElse: () => null,
          );
        }
      } else if (tag is SongModel) {
        newSong = tag;
      }

      if (newSong == null || newSong.id == _displayedSong.id) return;

      final effective = _getEffectiveIndices();
      final targetPage = _pageForSequenceIndex(index, effective);
      if (_userSwipedToPage == targetPage) {
        // Handled smoothly by active PageView's ongoing drag/ballistic scroll;
        // avoid launching a competing programmatic animation on it,
        // but ensure any inactive controller is updated.
        _userSwipedToPage = null;
        if (!_portraitPageController.hasClients) {
          _portraitPageController.dispose();
          _portraitPageController = PageController(
            initialPage: targetPage,
            keepPage: false,
          );
        }
        if (!_fullscreenPageController.hasClients) {
          _fullscreenPageController.dispose();
          _fullscreenPageController = PageController(
            initialPage: targetPage,
            keepPage: false,
          );
        }
      } else {
        _userSwipedToPage = null;
        _syncPageController(targetPage);
      }

      final hasHighRes = hasCachedArtworkBytes(newSong.id, size: kFullArtworkSize);
      final hasLowRes = hasCachedArtworkBytes(newSong.id, size: kThumbArtworkSize);

      HapticFeedback.mediumImpact();
      setState(() {
        _displayedSong = newSong!;
        if (hasHighRes) {
          _displayedArtworkBytes = peekCachedArtworkBytes(
            newSong.id,
            size: kFullArtworkSize,
          );
        } else if (hasLowRes) {
          _displayedArtworkBytes = peekCachedArtworkBytes(
            newSong.id,
            size: kThumbArtworkSize,
          );
        } else {
          _displayedArtworkBytes = null;
        }
        _showLyrics = false;
        _isWordSynced = false;
        _currentLyricIndex = -1;
      });
      _syncLyricClockEnabled();
      WakelockPlus.disable();
      _scheduleArtworkBytesUpdate(newSong.id);
      _schedulePaletteUpdate(newSong.id);
      _loadLyrics();
    });

    _shuffleSub = widget.player.shuffleModeEnabledStream.listen((_) {
      if (!mounted || _userSwipedToPage != null) return;
      final effective = _getEffectiveIndices();
      final targetPage = _pageForSequenceIndex(
        widget.player.currentIndex ?? 0,
        effective,
      );
      _syncPageController(targetPage);
      setState(() {});
    });

    _shuffleIndicesSub = widget.player.shuffleIndicesStream.listen((_) {
      if (!mounted || _userSwipedToPage != null) return;
      final effective = _getEffectiveIndices();
      final targetPage = _pageForSequenceIndex(
        widget.player.currentIndex ?? 0,
        effective,
      );
      _syncPageController(targetPage);
      setState(() {});
    });

    _positionSub = widget.player.positionStream.listen((position) {
      if (!mounted || !_isSynced || _lrcLines.isEmpty) return;
      if (!appIsForeground.value) return;
      final wantsInlinePreview =
          !_showLyrics && SettingsService.instance.showInlineLyricsPreview;
      if (!_showLyrics && !wantsInlinePreview) return;

      // When word-synced lyrics are visible, _lyricSyncClock drives active-line
      // updates at 60fps for tighter precision; otherwise positionStream handles it.
      if (_showLyrics && _isWordSynced) return;

      _updateActiveLyricForMs(position.inMilliseconds);
    });
    if (!appIsForeground.value) {
      _positionSub?.pause();
    }
  }

  void _onLyricClockTick() {
    if (!mounted || !_isSynced || _lrcLines.isEmpty || !_showLyrics) return;
    _updateActiveLyricForMs(_lyricSyncClock.currentMs);
  }

  void _updateActiveLyricForMs(int ms) {
    final activeIndex = _activeLyricIndexForPosition(
      Duration(milliseconds: ms),
    );
    if (activeIndex != _currentLyricIndex) {
      _currentLyricIndex = activeIndex;
      _activeLyricIndex.value = activeIndex;

      if (_showLyrics && _autoScrollEnabled) {
        _scrollToActiveLine(activeIndex);
      }
    }
  }

  void _syncLyricClockEnabled() {
    final shouldRun =
        mounted &&
        appIsForeground.value &&
        _showLyrics &&
        _isSynced &&
        _lrcLines.isNotEmpty;
    _lyricSyncClock.setEnabled(shouldRun);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disable = MediaQuery.of(context).disableAnimations;
    _disableMotion = disable;
    _attachOpeningTransitionListener();
    _syncMotionControllers();
  }

  void _attachOpeningTransitionListener() {
    final routeAnim =
        NowPlayingMorphRoute.animationOf(context) ?? ModalRoute.of(context)?.animation;
    if (identical(_attachedRouteAnimation, routeAnim)) return;
    _attachedRouteAnimation?.removeStatusListener(_onRouteAnimationStatus);
    _attachedRouteAnimation = routeAnim;

    if (routeAnim == null || routeAnim.isCompleted) {
      _beginPostOpenWork(canSetState: false);
      return;
    }

    routeAnim.addStatusListener(_onRouteAnimationStatus);
    _openingFallbackTimer?.cancel();
    _openingFallbackTimer = Timer(const Duration(milliseconds: 520), () {
      if (mounted) _beginPostOpenWork();
    });
  }

  void _onRouteAnimationStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.completed) {
      _beginPostOpenWork();
    } else if (status == AnimationStatus.reverse) {
      if (_bgGradientController.isAnimating) _bgGradientController.stop();
      if (_artworkPulseController.isAnimating) _artworkPulseController.stop();
    }
  }

  void _beginPostOpenWork({bool canSetState = true}) {
    _openingFallbackTimer?.cancel();
    _openingFallbackTimer = null;
    if (!_openingTransitionDone) {
      if (canSetState && mounted) {
        setState(() => _openingTransitionDone = true);
      } else {
        _openingTransitionDone = true;
      }
    }
    if (!_deferredWorkStarted) {
      _deferredWorkStarted = true;
      _loadLyrics();
      if (!hasCachedArtworkBytes(_displayedSong.id, size: kFullArtworkSize)) {
        _scheduleArtworkBytesUpdate(_displayedSong.id, delay: Duration.zero);
      }
      if (!NowPlayingPage.paletteCache.containsKey(_displayedSong.id)) {
        _schedulePaletteUpdate(_displayedSong.id, delay: Duration.zero);
      }
    }
    _syncMotionControllers();
  }

  void _syncMotionControllers() {
    if (!mounted) return;
    final shouldAnimateBg =
        _openingTransitionDone &&
        appIsForeground.value &&
        !_disableMotion &&
        SettingsService.instance.animateMeshBackground;
    if (shouldAnimateBg) {
      if (!_bgGradientController.isAnimating) {
        _bgGradientController.repeat();
      }
    } else {
      if (_bgGradientController.isAnimating) _bgGradientController.stop();
    }

    final shouldPulse =
        _openingTransitionDone &&
        widget.player.playing &&
        widget.player.processingState != ProcessingState.completed &&
        appIsForeground.value &&
        !_disableMotion &&
        !SettingsService.instance.disableArtworkPulse;
    if (shouldPulse) {
      if (!_artworkPulseController.isAnimating) {
        _artworkPulseController.repeat(reverse: true);
      }
    } else {
      if (_artworkPulseController.isAnimating) _artworkPulseController.stop();
    }
  }

  @override
  void dispose() {
    NowPlayingMorphAnchor.isLyricsShowing = false;
    _openingFallbackTimer?.cancel();
    _openingFallbackTimer = null;
    _attachedRouteAnimation?.removeStatusListener(_onRouteAnimationStatus);
    _attachedRouteAnimation = null;
    _positionSub?.cancel();
    _positionSub = null;

    _indexSub?.cancel();
    _shuffleSub?.cancel();
    _shuffleIndicesSub?.cancel();
    _resumeAutoScrollTimer?.cancel();
    _paletteDebounceTimer?.cancel();
    _paletteDebounceTimer = null;
    _paletteLockTimer?.cancel();
    _paletteLockTimer = null;
    _artworkBytesDebounceTimer?.cancel();
    _artworkBytesDebounceTimer = null;

    if (_fullscreenLandscape) {
      try {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]);
      } catch (_) {
        // Ignore platform-specific failures.
      }
    }

    _activeLyricIndex.dispose();
    _lyricSyncClock.removeListener(_onLyricClockTick);
    _lyricSyncClock.dispose();
    _portraitPageController.dispose();
    _fullscreenPageController.dispose();

    appIsForeground.removeListener(_handleForegroundChanged);
    _bgGradientController.dispose();

    _nowPlayingPlayerStateSub?.cancel();
    _nowPlayingPlayerStateSub = null;
    _artworkPulseController.dispose();

    WakelockPlus.disable();
    super.dispose();
  }

  void _scheduleArtworkBytesUpdate(
    int songId, {
    Duration delay = const Duration(milliseconds: 80),
  }) {
    _artworkBytesDebounceTimer?.cancel();
    final token = ++_artworkBytesToken;
    _artworkBytesDebounceTimer = Timer(delay, () {
      _updateArtworkBytes(songId, token);
    });
  }

  Future<void> _updateArtworkBytes(int songId, int token) async {
    try {
      final bytes = await queryArtworkBytesCached(
        songId,
        type: ArtworkType.AUDIO,
        size: kFullArtworkSize,
        quality: 90,
      );
      if (!mounted) return;
      if (token != _artworkBytesToken) return;
      if (songId != _displayedSong.id) return;
      if (identical(_displayedArtworkBytes, bytes)) return;
      NowPlayingMorphAnchor.updateArtworkBytes(songId, bytes);
      setState(() => _displayedArtworkBytes = bytes);
    } catch (_) {
      // Keep previously rendered artwork if fetch fails.
    }
  }


  void _queueOrApplyPalette({
    required int songId,
    required int token,
    required Color? primary,
    required Color? secondary,
    required Color? tertiary,
  }) {
    if (!mounted) return;
    if (token != _paletteToken) return;
    if (songId != _displayedSong.id) return;

    final now = DateTime.now();
    final last = _lastPaletteAppliedAt;
    final remaining = last == null
        ? Duration.zero
        : _paletteMinDisplayWindow - now.difference(last);

    if (remaining <= Duration.zero) {
      _paletteLockTimer?.cancel();
      _paletteLockTimer = null;
      _pendingPalette = null;
      setState(() {
        _primaryColor = primary;
        _secondaryColor = secondary;
        _tertiaryColor = tertiary;
      });
      _lastPaletteAppliedAt = now;
      return;
    }

    _pendingPalette = (
      songId: songId,
      token: token,
      primary: primary,
      secondary: secondary,
      tertiary: tertiary,
    );

    _paletteLockTimer?.cancel();
    _paletteLockTimer = Timer(remaining, () {
      if (!mounted) return;
      final pending = _pendingPalette;
      if (pending == null) return;
      if (pending.token != _paletteToken) {
        _pendingPalette = null;
        return;
      }
      if (pending.songId != _displayedSong.id) {
        _pendingPalette = null;
        return;
      }
      setState(() {
        _primaryColor = pending.primary;
        _secondaryColor = pending.secondary;
        _tertiaryColor = pending.tertiary;
      });
      _lastPaletteAppliedAt = DateTime.now();
      _pendingPalette = null;
    });
  }

  Future<void> _setFullscreenLandscape(bool enabled) async {
    if (_fullscreenLandscape == enabled) return;
    final effective = _getEffectiveIndices();
    final currentSeqIndex = widget.player.currentIndex ?? 0;
    final targetPage = _pageForSequenceIndex(currentSeqIndex, effective);

    if (enabled) {
      if (!_fullscreenPageController.hasClients) {
        _fullscreenPageController.dispose();
        _fullscreenPageController = PageController(
          initialPage: targetPage,
          keepPage: false,
        );
      }
    } else {
      if (!_portraitPageController.hasClients) {
        _portraitPageController.dispose();
        _portraitPageController = PageController(
          initialPage: targetPage,
          keepPage: false,
        );
      }
    }

    setState(() {
      _fullscreenLandscape = enabled;
      if (enabled) {
        _showLyrics = true;
        _autoScrollEnabled = true;
        _currentLyricIndex = -1;
      }
    });

    try {
      if (enabled) {
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      } else {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]);
      }
    } catch (_) {
      // Ignore platform-specific failures.
    }

    if (!mounted) return;
    if (enabled && _isSynced && _lrcLines.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final idx = _activeLyricIndexForPosition(widget.player.position);
        _scrollToActiveLine(idx);
      });
    }
  }

  void _handleForegroundChanged() {
    if (!mounted) return;
    if (appIsForeground.value) {
      // 1. RESUME: Instant Catch-Up
      if (_showLyrics && _isSynced) {
        _primeLyricsScroll();
      }
      if (_positionSub?.isPaused == true) {
        _positionSub?.resume();
      }
      _syncMotionControllers();
      if (_showLyrics) {
        _setLyricsVisible(true, force: true);
      }
      _syncLyricClockEnabled();
    } else {
      // 2. PAUSE: Deep Sleep Mode
      _positionSub?.pause();
      _lyricSyncClock.setEnabled(false);
      WakelockPlus.disable();
      if (_bgGradientController.isAnimating) _bgGradientController.stop();
      if (_artworkPulseController.isAnimating) _artworkPulseController.stop();
    }
  }

  void _openArtistDetail() {
    widget.onOpenArtist(_displayedSong);
  }

  void _openAlbumDetail() {
    widget.onOpenAlbum(_displayedSong);
  }

  void _setLyricsVisible(bool show, {bool force = false}) {
    if (!force && _showLyrics == show) return;
    if (!show) {
      final effective = _getEffectiveIndices();
      final currentSeqIndex = widget.player.currentIndex ?? 0;
      final targetPage = _pageForSequenceIndex(currentSeqIndex, effective);
      if (!_portraitPageController.hasClients) {
        _portraitPageController.dispose();
        _portraitPageController = PageController(
          initialPage: targetPage,
          keepPage: false,
        );
      }
    }
    NowPlayingMorphAnchor.isLyricsShowing = show;
    setState(() {
      _showLyrics = show;
      if (show) {
        _autoScrollEnabled = true;
        _currentLyricIndex = -1;
      }
    });
    _syncLyricClockEnabled();
    if (show) {
      WakelockPlus.enable();
      if (_rawLyrics == null) {
        _loadLyrics();
      } else {
        _primeLyricsScroll();
      }
    } else {
      WakelockPlus.disable();
    }
  }

  void _primeLyricsScroll() {
    if (!_isSynced || _lrcLines.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final idx = _activeLyricIndexForPosition(widget.player.position);
      if (_lyricItemScrollController.isAttached) {
        _lyricItemScrollController.jumpTo(
          index: idx.clamp(0, _lrcLines.length - 1),
          alignment: _alignmentForLine(idx),
        );
      }
    });
  }

  Future<void> _loadLyrics() async {
    setState(() {
      _rawLyrics = null;
      _lrcLines = [];
      _lrcTimesMs = const <int>[];
      _isSynced = false;
      _isWordSynced = false;
      _currentLyricIndex = -1;
    });
    _syncLyricClockEnabled();
    String? lyrics = await LyricsHelper.getLyrics(_displayedSong.data);
    if (lyrics != null && lyrics.isNotEmpty) {
      final doc = LyricsHelper.parseDocument(lyrics);
      if (doc.isSynced && mounted) {
        setState(() {
          _lrcLines = doc.lines;
          _lrcTimesMs = doc.lines
              .map((e) => e.time.inMilliseconds)
              .toList(growable: false);
          _isSynced = true;
          _isWordSynced = doc.isWordSynced;
          _rawLyrics = lyrics;
        });

        // Seed the active index so long lyric files don't rebuild the whole UI.
        final idx = _activeLyricIndexForPosition(widget.player.position);
        _currentLyricIndex = idx;
        _activeLyricIndex.value = idx;
        _syncLyricClockEnabled();
      } else if (mounted) {
        setState(() {
          _rawLyrics = lyrics;
          _isSynced = false;
          _isWordSynced = false;
          _lrcLines = [];
          _lrcTimesMs = const <int>[];
        });
        _currentLyricIndex = -1;
        _activeLyricIndex.value = 0;
        _syncLyricClockEnabled();
      }
    }
  }

  Future<void> _reloadDisplayedSongMetadata() async {
    try {
      final tag = await AudioTags.read(_displayedSong.data);
      if (!mounted || tag == null) return;

      final updatedMap = Map<dynamic, dynamic>.from(_displayedSong.getMap);
      updatedMap['title'] = tag.title ?? _displayedSong.title;
      updatedMap['artist'] = tag.trackArtist ?? _displayedSong.artist;
      updatedMap['album'] = tag.album ?? _displayedSong.album;
      updatedMap['album_artist'] =
          tag.albumArtist ?? updatedMap['album_artist'];
      updatedMap['genre'] = tag.genre ?? updatedMap['genre'];
      updatedMap['year'] = tag.year ?? updatedMap['year'];
      updatedMap['track'] = tag.trackNumber ?? updatedMap['track'];
      updatedMap['disc_number'] = tag.discNumber ?? updatedMap['disc_number'];
      updatedMap['track_total'] = tag.trackTotal ?? updatedMap['track_total'];
      updatedMap['disc_total'] = tag.discTotal ?? updatedMap['disc_total'];

      setState(() {
        _displayedSong = SongModel(updatedMap);
      });
    } catch (_) {}
  }

  int _activeLyricIndexForPosition(Duration position) {
    final times = _lrcTimesMs;
    if (times.isEmpty) return 0;

    final ms = position.inMilliseconds;
    if (ms <= times.first) return 0;
    if (ms >= times.last) return times.length - 1;

    // Find the last timestamp <= current position.
    int lo = 0;
    int hi = times.length - 1;
    int best = 0;
    while (lo <= hi) {
      final mid = lo + ((hi - lo) >> 1);
      final t = times[mid];
      if (t <= ms) {
        best = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return best;
  }

  void _schedulePaletteUpdate(
    int songId, {
    Duration delay = const Duration(milliseconds: 320),
  }) {
    _paletteDebounceTimer?.cancel();
    final token = ++_paletteToken;
    _paletteDebounceTimer = Timer(delay, () {
      _updatePalette(songId, token);
    });
  }

  Future<void> _updatePalette(int songId, int token) async {
    try {
      final cached = NowPlayingPage.paletteCache.remove(songId);
      if (cached != null) {
        // LRU: re-insert as most recently used.
        NowPlayingPage.paletteCache[songId] = cached;
        if (!mounted) return;
        if (token != _paletteToken) return;
        if (songId != _displayedSong.id) return;
        _queueOrApplyPalette(
          songId: songId,
          token: token,
          primary: cached.primary,
          secondary: cached.secondary,
          tertiary: cached.tertiary,
        );
        return;
      }

      Uint8List? bytes = await queryArtworkBytesCached(
        songId,
        type: ArtworkType.AUDIO,
        size: 200,
      );
      if (!mounted) return;
      if (token != _paletteToken) return;
      if (songId != _displayedSong.id) return;
      if (bytes == null) {
        _queueOrApplyPalette(
          songId: songId,
          token: token,
          primary: null,
          secondary: null,
          tertiary: null,
        );
        return;
      }
      try {
        // Compute a lightweight palette from artwork bytes.
        final Map<String, int> result = await computePaletteFromBytes(bytes);
        if (!mounted) return;
        if (token != _paletteToken) return;
        if (songId != _displayedSong.id) return;

        final primaryColorInt = result['primary'] ?? 0xFF000000;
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
          extraLightness: 0.03,
        );

        _queueOrApplyPalette(
          songId: songId,
          token: token,
          primary: primary,
          secondary: secondary,
          tertiary: tertiary,
        );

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
      } catch (_) {
        // Swallow errors; palette is a nicety, not critical.
      }
    } catch (_) {}
  }

  double _alignmentForLine(int index) {
    // Keep a constant vertical focus anchor so transitioning between single-line
    // and multi-line lyrics never jumps or bounces the scroll offset.
    return 0.32;
  }

  void _scrollToActiveLine(int index) {
    if (!_lyricItemScrollController.isAttached) return;
    if (index < 0 || index >= _lrcLines.length) return;

    // Smooth physics-based gliding scroll with gentle easing curve
    _lyricItemScrollController.scrollTo(
      index: index,
      alignment: _alignmentForLine(index),
      duration: const Duration(milliseconds: 650),
      curve: Curves.easeInOutCubic,
    );
  }

  void _pauseAutoScroll() {
    _autoScrollEnabled = false;
    _resumeAutoScrollTimer?.cancel();
    _resumeAutoScrollTimer = Timer(const Duration(milliseconds: 4500), () {
      if (mounted) setState(() => _autoScrollEnabled = true);
    });
  }

  Widget _buildFullscreenLandscapeView({
    required bool isDark,
    required Color textColor,
    required Color textColorSecondary,
    required Color iconBgColor,
    required Color iconFgColor,
  }) {
    return NowPlayingLandscapeView(
      isDark: isDark,
      textColor: textColor,
      textColorSecondary: textColorSecondary,
      iconBgColor: iconBgColor,
      iconFgColor: iconFgColor,
      primaryColor: _primaryColor,
      displayedSong: _displayedSong,
      player: widget.player,
      artworkPulseAnimation: _artworkPulseController,
      controlsVisible: _fullscreenControlsVisible,
      onToggleControls: () => setState(
        () => _fullscreenControlsVisible = !_fullscreenControlsVisible,
      ),
      artworkPageViewBuilder: (side) => NowPlayingArtworkCarousel(
                                        player: widget.player,
                                        isFullscreen: true,
                                        sequence: widget.player.sequence,
                                        effectiveIndices: _getEffectiveIndices(),
                                        pageController: _fullscreenPageController,
                                        isProgrammaticPageChange: _isProgrammaticPageChange,
                                        onUserSwipedToPage: (p) => _userSwipedToPage = p,
                                        displayedSong: _displayedSong,
                                        artworkPulseController: _artworkPulseController,
                                        primaryColor: _primaryColor,
                                        alignment: Alignment.center,
                                        artworkFrameKey: _fullArtworkKey,
                                        deferArtworkLoad: !_openingTransitionDone,
                                        cachedArtworkBytes: _displayedArtworkBytes,
                                      ),
      lyricsView: NowPlayingLyricsView(
                                        rawLyrics: _rawLyrics,
                                        isSynced: _isSynced,
                                        lrcLines: _lrcLines,
                                        activeLyricIndex: _activeLyricIndex,
                                        syncClock: _lyricSyncClock,
                                        itemScrollController: _lyricItemScrollController,
                                        itemPositionsListener: _lyricItemPositionsListener,
                                        displayedArtworkBytes: _displayedArtworkBytes,
                                        currentLyricIndex: _currentLyricIndex,
                                        player: widget.player,
                                        onPauseAutoScroll: _pauseAutoScroll,
                                        alignmentForLine: _alignmentForLine,
                                      ),
      onOpenArtist: _openArtistDetail,
      onOpenAlbum: _openAlbumDetail,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isOled = themeNotifier.isOled;
    final cs = Theme.of(context).colorScheme;

    // Adjust colors based on theme - lighter in light mode, darker in dark mode
    Color adjustColorForTheme(Color color) {
      final hsl = HSLColor.fromColor(color);
      final isAchromatic = hsl.saturation < 0.06;
      if (isDark) {
        // Deep, rich colors for dark mode.
        return hsl
            .withSaturation(isAchromatic ? 0.0 : (hsl.saturation * 0.95).clamp(0.0, 1.0))
            .withLightness((hsl.lightness * 0.5).clamp(0.20, 0.45))
            .toColor();
      } else {
        // Lighter colors for light mode
        return hsl
            .withSaturation(isAchromatic ? 0.0 : hsl.saturation)
            .withLightness((hsl.lightness * 0.5 + 0.5).clamp(0.6, 0.9))
            .toColor();
      }
    }

    final isPrimaryAchromatic = _primaryColor != null && isColorAchromatic(_primaryColor!);

    // Deep, elegant fallback colors if artwork colors aren't available yet
    final defaultTopColor = isDark
        ? (isOled
            ? Colors.black
            : Color.alphaBlend(
                cs.primary.withValues(alpha: 0.08),
                const Color(0xFF141519),
              ))
        : cs.surfaceContainerHighest;
    final defaultMidColor = isDark
        ? const Color(0xFF0F1014)
        : cs.surfaceContainer;
    final defaultAccentColor = isPrimaryAchromatic
        ? const Color(0xFF484B58)
        : cs.primary;

    final targetTopColor = _primaryColor != null
        ? adjustColorForTheme(_primaryColor!)
        : defaultTopColor;
    final targetMidColor = _secondaryColor != null
        ? adjustColorForTheme(_secondaryColor!)
        : defaultMidColor;
    final targetAccentColor = _tertiaryColor != null
        ? adjustColorForTheme(_tertiaryColor!)
        : (isPrimaryAchromatic
            ? const Color(0xFF55596A)
            : (Color.lerp(targetTopColor, targetMidColor, 0.45) ??
                defaultAccentColor));

    final textColor = isDark ? Colors.white : Colors.black87;
    final textColorSecondary = isDark ? Colors.white70 : Colors.black54;
    final iconBgColor = isDark
        ? Colors.white10
        : Colors.black.withValues(alpha: 0.08);
    final iconFgColor = isDark ? Colors.white : Colors.black87;

    final morphAnim = NowPlayingMorphRoute.animationOf(context);

    Widget morphChrome({
      required Widget child,
      required double start,
      required double end,
      double offsetY = 0.0,
    }) {
      if (morphAnim == null) return child;
      return AnimatedBuilder(
        animation: morphAnim,
        child: child,
        builder: (context, staticChild) {
          final p = NowPlayingMorphRoute.progressOf(context);
          final local = ((p - start) / (end - start)).clamp(0.0, 1.0);
          final dy = offsetY * (1.0 - local);
          if (local >= 0.999) return staticChild!;
          return Opacity(
            opacity: local,
            child: dy.abs() > 0.2
                ? Transform.translate(offset: Offset(0, dy), child: staticChild)
                : staticChild,
          );
        },
      );
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _fullscreenLandscape) return;
      // Measure `_fullArtworkKey` relative to this page's root Scaffold so the
      // exact final (0, 0)-relative artwork rect is captured accurately even on
      // frame 1 while inside the expanding morph container.
      NowPlayingMorphAnchor.updateFullArtworkRect(
        _fullArtworkKey,
        MediaQuery.sizeOf(context),
        ancestorKey: _pageRootKey,
      );
      if (_displayedArtworkBytes != null) {
        NowPlayingMorphAnchor.updateArtworkBytes(
          _displayedSong.id,
          _displayedArtworkBytes,
        );
      }
    });

    final content = Column(
      children: [
                SizedBox(
                  height: MediaQuery.of(context).viewPadding.top > 0
                      ? MediaQuery.of(context).viewPadding.top
                      : (MediaQueryData.fromView(
                                  View.of(context),
                                ).viewPadding.top >
                                0
                            ? MediaQueryData.fromView(
                                View.of(context),
                              ).viewPadding.top
                            : 42.0), // Safe fallback for S10+ and similar devices
                ),
                morphChrome(
                  start: 0.34,
                  end: 0.86,
                  offsetY: -14.0,
                  child: NowPlayingHeader(
                  player: widget.player,
                  songs: widget.songs,
                  displayedSong: _displayedSong,
                  rawLyrics: _rawLyrics,
                  isFullscreenLandscape: _fullscreenLandscape,
                  showLyrics: _showLyrics,
                  isDark: isDark,
                  textColorSecondary: textColorSecondary,
                  iconBgColor: iconBgColor,
                  iconFgColor: iconFgColor,
                  onPop: () => Navigator.pop(context),
                  onQueueChanged: widget.onQueueChanged,
                  onSetLyricsVisible: _setLyricsVisible,
                  onSetFullscreenLandscape: (val) async {
                    await _setFullscreenLandscape(val);
                  },
                  onSongUpdated: (updatedSong) {
                    setState(() {
                      _displayedSong = updatedSong;
                    });
                    widget.onSongUpdated?.call(updatedSong);
                  },
                  onReloadDisplayedSongMetadata: _reloadDisplayedSongMetadata,
                  onLoadLyrics: _loadLyrics,
                ),
                ),
                Expanded(
                  child: _fullscreenLandscape
                      ? _buildFullscreenLandscapeView(
                          isDark: isDark,
                          textColor: textColor,
                          textColorSecondary: textColorSecondary,
                          iconBgColor: iconBgColor,
                          iconFgColor: iconFgColor,
                        )
                      : OrientationBuilder(
                          builder: (context, orientation) {
                            final isLandscape =
                                orientation == Orientation.landscape;

                            Widget artworkOrLyrics() {
                              return GestureDetector(
                                onTap: () => _setLyricsVisible(!_showLyrics),
                                child: AnimatedSwitcher(
                                  duration: AppMotion.detailTransition,
                                  switchInCurve: AppMotion.emphasizedDecelerate,
                                  switchOutCurve: AppMotion.emphasizedAccelerateSmooth,
                                  transitionBuilder: (child, anim) {
                                    final scale = Tween<double>(
                                      begin: 0.96,
                                      end: 1.0,
                                    ).animate(anim);
                                    return FadeTransition(
                                      opacity: anim,
                                      child: ScaleTransition(
                                        scale: scale,
                                        child: child,
                                      ),
                                    );
                                  },
                                  child: _showLyrics
                                      ? NowPlayingLyricsView(
                                        rawLyrics: _rawLyrics,
                                        isSynced: _isSynced,
                                        lrcLines: _lrcLines,
                                        activeLyricIndex: _activeLyricIndex,
                                        syncClock: _lyricSyncClock,
                                        itemScrollController: _lyricItemScrollController,
                                        itemPositionsListener: _lyricItemPositionsListener,
                                        displayedArtworkBytes: _displayedArtworkBytes,
                                        currentLyricIndex: _currentLyricIndex,
                                        player: widget.player,
                                        onPauseAutoScroll: _pauseAutoScroll,
                                        alignmentForLine: _alignmentForLine,
                                      )
                                      : NowPlayingArtworkCarousel(
                                        player: widget.player,
                                        isFullscreen: false,
                                        sequence: widget.player.sequence,
                                        effectiveIndices: _getEffectiveIndices(),
                                        pageController: _portraitPageController,
                                        isProgrammaticPageChange: _isProgrammaticPageChange,
                                        onUserSwipedToPage: (p) => _userSwipedToPage = p,
                                        displayedSong: _displayedSong,
                                        artworkPulseController: _artworkPulseController,
                                        primaryColor: _primaryColor,
                                        alignment: Alignment.center,
                                        artworkFrameKey: _fullArtworkKey,
                                        deferArtworkLoad: !_openingTransitionDone,
                                        cachedArtworkBytes: _displayedArtworkBytes,
                                      ),
                                ),
                              );
                            }

                            Widget songMeta({double titleSize = 22}) {
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _displayedSong.title,
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineSmall
                                        ?.copyWith(
                                          fontWeight: FontWeight.w900,
                                          color: textColor,
                                          letterSpacing: -0.8,
                                          fontSize: titleSize,
                                        ),
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 6),
                                  BouncyPressable(
                                    onPressed: () {
                                      HapticFeedback.selectionClick();
                                      _openArtistDetail();
                                    },
                                    child: Text(
                                      _displayedSong.artist ?? "Unknown Artist",
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            color: textColor.withValues(
                                              alpha: 0.8,
                                            ),
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: -0.3,
                                          ),
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  BouncyPressable(
                                    onPressed: () {
                                      HapticFeedback.selectionClick();
                                      _openAlbumDetail();
                                    },
                                    child: Text(
                                      _displayedSong.album ?? "Unknown Album",
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                            color: textColorSecondary,
                                            fontWeight: FontWeight.w500,
                                          ),
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              );
                            }

                            Widget seekAndTime() {
                              return RepaintBoundary(
                                child: ValueListenableBuilder<bool>(
                                  valueListenable: appIsForeground,
                                builder: (context, isFg, _) {
                                  if (!isFg) {
                                    final position = widget.player.position;
                                    final total =
                                        widget.player.duration ?? Duration.zero;
                                    final isPlaying = widget.player.playing &&
                                        widget.player.processingState !=
                                            ProcessingState.completed;
                                    return Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SquigglySeekBar(
                                          position: position,
                                          duration: total,
                                          isPlaying: isPlaying,
                                          onChanged: (val) {
                                            _lyricSyncClock.notifySeek(val);
                                            widget.player.seek(val);
                                          },
                                          isDark: isDark,
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                          ),
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              Text(
                                                formatTime(
                                                  position.inMilliseconds,
                                                ),
                                                style: TextStyle(
                                                  color: textColorSecondary,
                                                ),
                                              ),
                                              Text(
                                                formatTime(
                                                  total.inMilliseconds,
                                                ),
                                                style: TextStyle(
                                                  color: textColorSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    );
                                  }

                                  return StreamBuilder<PlayerState>(
                                    stream: widget.player.playerStateStream,
                                    builder: (context, playerSnapshot) {
                                      final isPlaying =
                                          (playerSnapshot.data?.playing ??
                                                  false) &&
                                              playerSnapshot
                                                      .data?.processingState !=
                                                  ProcessingState.completed;
                                      return StreamBuilder<Duration>(
                                        stream: widget.player.positionStream,
                                        builder: (context, snapshot) {
                                          final position =
                                              snapshot.data ?? Duration.zero;
                                          final total =
                                              widget.player.duration ??
                                              Duration.zero;
                                          return Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              SquigglySeekBar(
                                                position: position,
                                                duration: total,
                                                isPlaying: isPlaying,
                                                onChanged: (val) {
                                                  _lyricSyncClock.notifySeek(val);
                                                  widget.player.seek(val);
                                                },
                                                isDark: isDark,
                                              ),
                                              Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                    ),
                                                child: Row(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment
                                                          .spaceBetween,
                                                  children: [
                                                    Text(
                                                      formatTime(
                                                        position.inMilliseconds,
                                                      ),
                                                      style: TextStyle(
                                                        color:
                                                            textColorSecondary,
                                                      ),
                                                    ),
                                                    Text(
                                                      formatTime(
                                                        total.inMilliseconds,
                                                      ),
                                                      style: TextStyle(
                                                        color:
                                                            textColorSecondary,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          );
                                        },
                                      );
                                    },
                                  );
                                },
                                ),
                              );
                            }

                            Widget songMetaWithActions({double titleSize = 22}) {
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  ListenableBuilder(
                                    listenable: LovedSongsService.instance,
                                    builder: (context, _) {
                                      final isLoved = LovedSongsService.instance.isLoved(_displayedSong.id);
                                      return IconButton.filledTonal(
                                        tooltip: isLoved ? 'Remove from loved' : 'Love song',
                                        icon: Icon(
                                          isLoved ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                          color: isLoved ? Colors.redAccent : iconFgColor,
                                          size: 22,
                                        ),
                                        onPressed: () {
                                          HapticFeedback.selectionClick();
                                          AppStateController.instance.toggleLikedSong(_displayedSong.id);
                                        },
                                        style: IconButton.styleFrom(
                                          backgroundColor: isLoved
                                              ? Colors.redAccent.withValues(alpha: 0.15)
                                              : iconBgColor,
                                          foregroundColor: isLoved ? Colors.redAccent : iconFgColor,
                                        ),
                                      );
                                    },
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: songMeta(titleSize: titleSize),
                                  ),
                                  const SizedBox(width: 8),
                                  IconButton.filledTonal(
                                    tooltip: 'Add to playlist',
                                    icon: const Icon(Icons.playlist_add_rounded, size: 24),
                                    onPressed: () {
                                      HapticFeedback.selectionClick();
                                      AppStateController.instance.addSongsToPlaylistFlow(context, [_displayedSong.id]);
                                    },
                                    style: IconButton.styleFrom(
                                      backgroundColor: iconBgColor,
                                      foregroundColor: iconFgColor,
                                    ),
                                  ),
                                ],
                              );
                            }

                            Widget inlineLyricPreview() {
                              if (_showLyrics) {
                                // Always offer a 1-tap toggle back to artwork
                                // in the exact same pill slot so lyrics opened
                                // via the pill or artwork can always be closed
                                // even when the header Lyrics button is hidden.
                                return SizedBox(
                                  height: 40,
                                  child: Align(
                                    alignment: Alignment.bottomCenter,
                                    child: GestureDetector(
                                      onTap: () {
                                        HapticFeedback.selectionClick();
                                        _setLyricsVisible(false);
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: iconBgColor,
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.image_rounded,
                                              size: 14,
                                              color: textColorSecondary,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              'Hide lyrics',
                                              style: TextStyle(
                                                color: textColor.withValues(
                                                  alpha: 0.9,
                                                ),
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }
                              if (!SettingsService.instance.showInlineLyricsPreview) {
                                return const SizedBox.shrink();
                              }
                              // Reserve a constant slot height whenever inline
                              // lyric preview is enabled so lyrics finishing
                              // load after opening (or blank instrumental lines)
                              // never shift the artwork container up and down.
                              return SizedBox(
                                height: 40,
                                child: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: (!_isSynced || _lrcLines.isEmpty)
                                      ? const SizedBox.shrink()
                                      : GestureDetector(
                                          onTap: () {
                                            HapticFeedback.selectionClick();
                                            _setLyricsVisible(true);
                                          },
                                          child: ValueListenableBuilder<int>(
                                            valueListenable: _activeLyricIndex,
                                            builder: (context, activeIdx, _) {
                                              final safeIdx = activeIdx.clamp(
                                                0,
                                                _lrcLines.length - 1,
                                              );
                                              final text =
                                                  _lrcLines[safeIdx].content.trim();
                                              return AnimatedOpacity(
                                                duration: const Duration(
                                                  milliseconds: 180,
                                                ),
                                                opacity: text.isEmpty ? 0.0 : 1.0,
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                    horizontal: 14,
                                                    vertical: 6,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: iconBgColor,
                                                    borderRadius:
                                                        BorderRadius.circular(999),
                                                  ),
                                                  child: Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Icon(
                                                        Icons.lyrics_rounded,
                                                        size: 14,
                                                        color: textColorSecondary,
                                                      ),
                                                      const SizedBox(width: 6),
                                                      Flexible(
                                                        child: Text(
                                                          text.isEmpty ? ' ' : text,
                                                          maxLines: 1,
                                                          overflow:
                                                              TextOverflow.ellipsis,
                                                          style: TextStyle(
                                                            color: textColor
                                                                .withValues(
                                                              alpha: 0.9,
                                                            ),
                                                            fontSize: 12.5,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                        ),
                                ),
                              );
                            }

                            Widget optionalAudioFormatBadge() {
                              if (!SettingsService.instance.showAudioQualityBadge) {
                                return const SizedBox.shrink();
                              }
                              final ext = (_displayedSong.fileExtension.isNotEmpty
                                      ? _displayedSong.fileExtension
                                      : _displayedSong.data.split('.').last)
                                  .toUpperCase();
                              if (ext.isEmpty || ext.length > 6) {
                                return const SizedBox.shrink();
                              }
                              final isLossless = ext == 'FLAC' ||
                                  ext == 'ALAC' ||
                                  ext == 'WAV' ||
                                  ext == 'AIFF';
                              return Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: iconBgColor,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: (isLossless ? cs.primary : textColorSecondary)
                                          .withValues(alpha: 0.35),
                                      width: 0.7,
                                    ),
                                  ),
                                  child: Text(
                                    isLossless ? '$ext • LOSSLESS' : ext,
                                    style: TextStyle(
                                      color: isLossless ? cs.primary : textColorSecondary,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.6,
                                    ),
                                  ),
                                ),
                              );
                            }

                            Widget upNextPeekPill() {
                              final effective = _getEffectiveIndices();
                              final curSeqIdx = widget.player.currentIndex;
                              if (curSeqIdx == null || effective.isEmpty) {
                                return const SizedBox.shrink();
                              }
                              final pos = effective.indexOf(curSeqIdx);
                              if (pos < 0 || pos + 1 >= effective.length) {
                                return const SizedBox.shrink();
                              }
                              final nextSeqIdx = effective[pos + 1];
                              final seq = widget.player.sequence;
                              if (nextSeqIdx < 0 || nextSeqIdx >= seq.length) {
                                return const SizedBox.shrink();
                              }
                              final tag = seq[nextSeqIdx].tag;
                              String? nextTitle;
                              if (tag is MediaItem) {
                                nextTitle = tag.title;
                              } else if (tag is SongModel) {
                                nextTitle = tag.title;
                              }
                              if (nextTitle == null || nextTitle.isEmpty) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(top: 14),
                                child: GestureDetector(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    Navigator.push(
                                      context,
                                      AppMotion.queueSheetRoute<void>(
                                        QueuePage(
                                          player: widget.player,
                                          songs: widget.songs,
                                          currentIndex: widget.player.currentIndex ?? 0,
                                          onPlayIndex: (index) {
                                            widget.player.seek(Duration.zero, index: index);
                                          },
                                          onQueueChanged: widget.onQueueChanged ?? (_) {},
                                        ),
                                      ),
                                    );
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: iconBgColor,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.queue_music_rounded,
                                          size: 14,
                                          color: textColorSecondary,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            'Up Next: $nextTitle',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: textColorSecondary,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }

                            if (!isLandscape) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 24.0,
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Expanded(child: artworkOrLyrics()),
                                    morphChrome(
                                      start: 0.28,
                                      end: 0.88,
                                      offsetY: 26.0,
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          inlineLyricPreview(),
                                          const SizedBox(height: 18),
                                          songMetaWithActions(titleSize: 22),
                                          optionalAudioFormatBadge(),
                                          const SizedBox(height: 20),
                                          seekAndTime(),
                                          const SizedBox(height: 18),
                                          NowPlayingTransport(
                                            player: widget.player,
                                            isDark: isDark,
                                            iconFgColor: iconFgColor,
                                            accentColor:
                                                _primaryColor ?? _secondaryColor,
                                            onPlayPressed: () async {
                                              final ok =
                                                  await ensureNotificationPermissionIfNeeded();
                                              if (!ok && context.mounted) {
                                                ScaffoldMessenger.of(
                                                  context,
                                                ).showSnackBar(
                                                  SnackBar(
                                                    content: const Text(
                                                      'Notifications are blocked, so the player notification can\'t be shown.',
                                                    ),
                                                    behavior:
                                                        SnackBarBehavior.floating,
                                                    action: SnackBarAction(
                                                      label: 'Settings',
                                                      onPressed: () =>
                                                          AndroidNotifications.openAppNotificationSettings(),
                                                    ),
                                                  ),
                                                );
                                              }
                                              widget.player.play();
                                            },
                                          ),
                                          upNextPeekPill(),
                                          const SizedBox(height: 20),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }

                            // Landscape: use two columns and allow the right side to scroll if needed.
                            final mediaPadding = MediaQuery.paddingOf(context);
                            return Padding(
                              padding: EdgeInsets.fromLTRB(
                                math.max(16.0, mediaPadding.left),
                                4,
                                math.max(16.0, mediaPadding.right),
                                math.max(12.0, mediaPadding.bottom),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    flex: 5,
                                    child: Center(child: artworkOrLyrics()),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    flex: 6,
                                    child: SingleChildScrollView(
                                      physics: const BouncingScrollPhysics(),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const SizedBox(height: 8),
                                          songMetaWithActions(titleSize: 20),
                                          const SizedBox(height: 16),
                                          seekAndTime(),
                                          const SizedBox(height: 14),
                                          NowPlayingTransport(
                                            player: widget.player,
                                            isDark: isDark,
                                            iconFgColor: iconFgColor,
                                            accentColor:
                                                _primaryColor ??
                                                _secondaryColor,
                                            onPlayPressed: () async {
                                              final ok =
                                                  await ensureNotificationPermissionIfNeeded();
                                              if (!ok && context.mounted) {
                                                ScaffoldMessenger.of(
                                                  context,
                                                ).showSnackBar(
                                                  SnackBar(
                                                    content: const Text(
                                                      'Notifications are blocked, so the player notification can\'t be shown.',
                                                    ),
                                                    behavior: SnackBarBehavior
                                                        .floating,
                                                    action: SnackBarAction(
                                                      label: 'Settings',
                                                      onPressed: () =>
                                                          AndroidNotifications.openAppNotificationSettings(),
                                                    ),
                                                  ),
                                                );
                                              }
                                              widget.player.play();
                                            },
                                          ),
                                          const SizedBox(height: 16),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            );

    final scaffold = Scaffold(
      key: _pageRootKey,
      backgroundColor: isDark
          ? (isOled ? Colors.black : const Color(0xFF101116))
          : cs.surface,
      body: ListenableBuilder(
        listenable: SettingsService.instance,
        builder: (context, _) {
          if (SettingsService.instance.isFrostedGlassBg) {
            return NowPlayingFrostedBackground(
              artworkBytes: _displayedArtworkBytes,
              fallbackColor: targetTopColor,
              isDark: isDark,
              child: content,
            );
          }
          return NowPlayingMeshBackground(
            targetTopColor: targetTopColor,
            targetMidColor: targetMidColor,
            targetAccentColor: targetAccentColor,
            animation: _bgGradientController,
            isDark: isDark,
            animate: SettingsService.instance.animateMeshBackground,
            child: content,
          );
        },
      ),
    );

    return GestureDetector(
      onVerticalDragStart: (_) {
        if (_fullscreenLandscape) return;
        InteractiveSheetRoute.of(context)?.startInteractiveDrag();
      },
      onVerticalDragUpdate: (details) {
        if (_fullscreenLandscape) return;
        final route = InteractiveSheetRoute.of(context);
        if (route == null) return;
        final delta = details.primaryDelta ?? 0.0;
        final h = MediaQuery.sizeOf(context).height;
        route.updateInteractiveDrag(delta, h);
      },
      onVerticalDragEnd: (details) {
        if (_fullscreenLandscape) return;
        final route = InteractiveSheetRoute.of(context);
        if (route == null) return;
        final h = MediaQuery.sizeOf(context).height;
        final velocity = details.primaryVelocity ?? 0.0;
        if (route.dragProgress < 0.80 || velocity > 420.0) {
          HapticFeedback.lightImpact();
        }
        route.endInteractiveDrag(
          velocityPxPerSec: velocity,
          viewportHeight: h,
        );
      },
      child: scaffold,
    );
  }



}


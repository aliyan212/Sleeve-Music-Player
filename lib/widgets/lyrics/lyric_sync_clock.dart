import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:just_audio/just_audio.dart';

/// High-precision 60fps vsync-interpolated playback clock for word-by-word lyrics.
///
/// Android's `just_audio` / ExoPlayer `positionStream` emits only every ~200ms,
/// which is too coarse for smooth per-word karaoke highlighting. This clock
/// anchors to `(player.position, Stopwatch, player.speed)` and smoothly
/// interpolates on vsync frames ONLY while [enabled] is true and audio is playing.
/// When lyrics are hidden, paused, or backgrounded, it stops ticking (0% CPU).
class LyricSyncClock extends ChangeNotifier {
  final AudioPlayer player;
  final TickerProvider vsync;

  Ticker? _ticker;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<double>? _speedSub;

  final Stopwatch _wallClock = Stopwatch()..start();

  int _anchorPosMs = 0;
  int _anchorWallUs = 0;
  double _speed = 1.0;
  bool _isPlaying = false;
  bool _enabled = false;

  int _currentMs = 0;
  int get currentMs => _currentMs;

  LyricSyncClock({
    required this.player,
    required this.vsync,
  }) {
    _anchorPosMs = player.position.inMilliseconds;
    _anchorWallUs = _wallClock.elapsedMicroseconds;
    _currentMs = _anchorPosMs;
    _speed = player.speed;
    _isPlaying = player.playing &&
        player.processingState != ProcessingState.completed;

    _posSub = player.positionStream.listen(_onPlayerPosition);
    _speedSub = player.speedStream.listen((speed) {
      _reanchor(_computeInterpolatedMs());
      _speed = speed;
    });
    _stateSub = player.playerStateStream.listen((state) {
      final playing =
          state.playing && state.processingState != ProcessingState.completed;
      if (playing != _isPlaying) {
        _isPlaying = playing;
        _reanchor(player.position.inMilliseconds);
        _currentMs = _anchorPosMs;
        notifyListeners();
        _syncTicker();
      }
    });
  }

  /// Enable ticking only when the lyrics view is visible in the foreground.
  void setEnabled(bool enabled) {
    if (_enabled == enabled) return;
    _enabled = enabled;
    if (enabled) {
      final posMs = player.position.inMilliseconds;
      _reanchor(posMs);
      _currentMs = posMs;
      notifyListeners();
    }
    _syncTicker();
  }

  /// Immediately snaps the clock on user seeks / word taps for zero latency.
  void notifySeek(Duration target) {
    final ms = target.inMilliseconds;
    _reanchor(ms);
    if (_currentMs != ms) {
      _currentMs = ms;
      notifyListeners();
    }
  }

  void _onPlayerPosition(Duration position) {
    final posMs = position.inMilliseconds;
    final interpolated = _computeInterpolatedMs();
    final drift = (posMs - interpolated).abs();

    if (!_isPlaying || drift > 65) {
      _reanchor(posMs);
      if (_currentMs != posMs) {
        _currentMs = posMs;
        notifyListeners();
      }
    } else if (drift > 18) {
      // Gently pull anchor halfway toward authoritative player clock to prevent micro-jumps.
      _reanchor((interpolated + posMs) ~/ 2);
    }
  }

  void _reanchor(int posMs) {
    _anchorPosMs = posMs;
    _anchorWallUs = _wallClock.elapsedMicroseconds;
  }

  int _computeInterpolatedMs() {
    if (!_isPlaying) return _anchorPosMs;
    final elapsedMs = (_wallClock.elapsedMicroseconds - _anchorWallUs) / 1000.0;
    final advanced = _anchorPosMs + (elapsedMs * _speed).round();
    return advanced < 0 ? 0 : advanced;
  }

  void _syncTicker() {
    final shouldTick = _enabled && _isPlaying;
    if (shouldTick) {
      _ticker ??= vsync.createTicker(_onTick);
      if (!_ticker!.isActive) {
        _ticker!.start();
      }
    } else {
      _ticker?.stop();
    }
  }

  void _onTick(Duration _) {
    final next = _computeInterpolatedMs();
    if (next != _currentMs) {
      _currentMs = next;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _ticker = null;
    _posSub?.cancel();
    _stateSub?.cancel();
    _speedSub?.cancel();
    super.dispose();
  }
}

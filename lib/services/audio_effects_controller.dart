import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/models/equalizer_models.dart';
import 'playback_controller.dart';

typedef ApplyNativeConfigFn = Future<void> Function(Map<String, dynamic> payload);
typedef AttachNativeSessionFn = Future<void> Function(int sessionId);

/// Manages global audio DSP settings (5/10-band EQ, preamp/headroom,
/// anti-clipping limiter, bass boost, stereo width, L/R balance & Mono)
/// and keeps them synchronized with native Android audiofx.
class AudioEffectsController extends ChangeNotifier {
  AudioEffectsController._();
  static final AudioEffectsController instance = AudioEffectsController._();

  static const MethodChannel _channel =
      MethodChannel('com.example.music_player/audio_effects');

  static const String _configStorageKey = 'audio_effects_global_config_v2';
  static const String _compatEngineKey = 'audio_effects_compat_engine_v1';

  Future<void>? _initFuture;
  bool _initialized = false;
  bool _isSupported = false;
  bool _supports10Band = true;
  bool _supportsLimiter = true;
  bool _supportsBalance = true;
  bool _useCompatibilityEngine = false;
  bool _systemMonoEnabled = false;
  String _activeEngine = 'none';
  String? _lastEngineError;

  EqualizerConfig _config = EqualizerConfig.defaults();
  int? _attachedSessionId;

  StreamSubscription<int?>? _sessionSub;
  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<SequenceState?>? _sequenceSub;
  Timer? _saveDebounce;

  @visibleForTesting
  ApplyNativeConfigFn? debugApplyProfileOverride;

  @visibleForTesting
  AttachNativeSessionFn? debugAttachSessionOverride;

  bool get isInitialized => _initialized;
  bool get isSupported => _isSupported;
  bool get supports10Band => _supports10Band && !_useCompatibilityEngine;
  bool get supportsLimiter => _supportsLimiter && !_useCompatibilityEngine;
  bool get supportsBalance => _supportsBalance && !_useCompatibilityEngine;
  bool get useCompatibilityEngine => _useCompatibilityEngine;
  bool get systemMonoEnabled => _systemMonoEnabled;
  String get activeEngine => _activeEngine;
  String? get lastEngineError => _lastEngineError;
  int get attachedSessionId => _attachedSessionId ?? 0;

  EqualizerConfig get config => _config;
  bool get isEnabled => _config.enabled;

  Future<void> init() {
    if (_initialized) return Future.value();
    return _initFuture ??= _initImpl();
  }

  Future<void> _initImpl() async {
    await _loadFromStorage();

    final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    if (isAndroid) {
      await _refreshCapabilities();
      _bindPlayerSession();
    } else {
      _isSupported = false;
    }

    _initialized = true;
    notifyListeners();
  }

  Future<void> refreshStatus() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    await _refreshCapabilities();
    final sid = playbackController.androidAudioSessionId;
    if (sid != null && sid > 0 && sid != _attachedSessionId) {
      await _attachSession(sid);
    } else if ((_attachedSessionId ?? 0) > 0) {
      await _pushToNative();
    }
    notifyListeners();
  }

  Future<void> _refreshCapabilities() async {
    try {
      final caps = await _channel
          .invokeMapMethod<String, dynamic>('getCapabilities')
          .timeout(const Duration(seconds: 3));
      if (caps != null) {
        _isSupported = (caps['supported'] as bool?) ?? true;
        _supports10Band = (caps['supports10Band'] as bool?) ?? false;
        _supportsLimiter = (caps['supportsLimiter'] as bool?) ?? false;
        _supportsBalance = (caps['supportsBalance'] as bool?) ?? false;
        _systemMonoEnabled = (caps['systemMonoEnabled'] as bool?) ?? false;
        _activeEngine = (caps['activeEngine'] as String?) ?? _activeEngine;
      } else {
        _isSupported = true;
      }
    } catch (_) {
      _isSupported = false;
    }
  }

  void _bindPlayerSession() {
    _sessionSub?.cancel();
    _playerStateSub?.cancel();
    _sequenceSub?.cancel();

    void checkAndAttach(int? id) {
      if (id != null && id > 0 && id != _attachedSessionId) {
        unawaited(_attachSession(id));
      }
    }

    checkAndAttach(playbackController.androidAudioSessionId);

    _sessionSub = playbackController.androidAudioSessionIdStream.listen(
      checkAndAttach,
    );
    _playerStateSub = playbackController.playerStateStream.listen((state) {
      if (state.playing) {
        checkAndAttach(playbackController.androidAudioSessionId);
      }
    });
    _sequenceSub = playbackController.sequenceStateStream.listen((_) {
      checkAndAttach(playbackController.androidAudioSessionId);
    });
  }

  void setEnabled(bool enabled) {
    _update(_config.copyWith(enabled: enabled));
  }

  void setUseCompatibilityEngine(bool enabled) {
    if (_useCompatibilityEngine == enabled) return;
    _useCompatibilityEngine = enabled;
    _scheduleSave();
    unawaited(_pushToNative());
    notifyListeners();
  }

  void setBandCount(int count) {
    final target = count == 5 ? 5 : 10;
    if (_config.bandCount == target) return;
    _update(_config.copyWith(bandCount: target));
  }

  void setBandGain(int index, double gainDb) {
    if (index < 0 || index >= _config.bandGainsDb.length) return;
    final next = List<double>.from(_config.bandGainsDb);
    next[index] = double.parse(gainDb.clamp(-15.0, 15.0).toStringAsFixed(1));
    _update(_config.copyWith(bandGainsDb: next, activeCurveName: 'Custom'));
  }

  void setPreampDb(double db) {
    final rounded = double.parse(db.clamp(-12.0, 12.0).toStringAsFixed(1));
    _update(_config.copyWith(preampDb: rounded));
  }

  void setAutoHeadroom(bool enabled) {
    _update(_config.copyWith(autoHeadroom: enabled));
  }

  void setLimiterEnabled(bool enabled) {
    _update(_config.copyWith(limiterEnabled: enabled));
  }

  void setBassBoost(double value) {
    _update(_config.copyWith(bassBoost: value.clamp(0.0, 1.0)));
  }

  void setBassFrequencyHz(int hz) {
    _update(_config.copyWith(bassFrequencyHz: hz));
  }

  void setVirtualizer(double value) {
    _update(_config.copyWith(virtualizer: value.clamp(0.0, 1.0)));
  }

  void setBalance(double value) {
    final snapped = value.abs() < 0.03 ? 0.0 : value.clamp(-1.0, 1.0);
    _update(_config.copyWith(balance: snapped));
  }

  /// Toggles Mono mode (disables Stereo Width in DSP and attempts to toggle
  /// Android system Mono Audio, returning `true` if system Accessibility
  /// settings should be opened).
  Future<bool> toggleMono(bool enabled) async {
    _update(_config.copyWith(monoEnabled: enabled));
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'setSystemMono',
        {'enabled': enabled},
      );
      if (res != null) {
        _systemMonoEnabled = (res['monoEnabled'] as bool?) ?? enabled;
        notifyListeners();
        return (res['needsSystemSettings'] as bool?) == true;
      }
    } catch (_) {}
    return false;
  }

  Future<void> openMonoAudioSettings() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<bool>('openMonoAudioSettings');
    } catch (_) {}
  }

  void applyCurve(EqCurveTemplate template) {
    _update(
      _config.copyWith(
        bandGainsDb: template.gainsForBandCount(_config.bandCount),
        activeCurveName: template.name,
      ),
    );
  }

  void resetAll() {
    _update(
      EqualizerConfig.defaults(bandCount: _config.bandCount)
          .copyWith(enabled: _config.enabled),
    );
  }

  void _update(EqualizerConfig next) {
    _config = next;
    _scheduleSave();
    unawaited(_pushToNative());
    notifyListeners();
  }

  void _consumeNativeStatus(Map<dynamic, dynamic>? status) {
    if (status == null) return;
    final eng = status['engine']?.toString();
    final err = status['error']?.toString();
    final sid = (status['sessionId'] as num?)?.toInt();
    final sysMono = status['systemMonoEnabled'] as bool?;
    bool changed = false;
    if (eng != null && eng != _activeEngine) {
      _activeEngine = eng;
      changed = true;
    }
    if (err != _lastEngineError) {
      _lastEngineError = err;
      changed = true;
    }
    if (sid != null && sid > 0 && sid != _attachedSessionId) {
      _attachedSessionId = sid;
      changed = true;
    }
    if (sysMono != null && sysMono != _systemMonoEnabled) {
      _systemMonoEnabled = sysMono;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  Future<void> _attachSession(int sessionId) async {
    _attachedSessionId = sessionId;
    if (debugAttachSessionOverride != null) {
      await debugAttachSessionOverride!(sessionId);
    } else if (_isSupported) {
      try {
        final res = await _channel.invokeMethod<dynamic>('attachSession', {
          'sessionId': sessionId,
        });
        if (res is Map) _consumeNativeStatus(res);
      } catch (_) {}
    }
    await _pushToNative();
  }

  Future<void> _pushToNative() async {
    final payload = <String, dynamic>{
      ..._config.toNativePayload(),
      'useCompatibilityEngine': _useCompatibilityEngine,
    };
    if (debugApplyProfileOverride != null) {
      await debugApplyProfileOverride!(payload);
      return;
    }
    if (!_isSupported) return;

    if ((_attachedSessionId ?? 0) <= 0) {
      final liveSession = playbackController.androidAudioSessionId;
      if (liveSession != null && liveSession > 0) {
        _attachedSessionId = liveSession;
        try {
          await _channel.invokeMethod<dynamic>('attachSession', {
            'sessionId': liveSession,
          });
        } catch (_) {}
      }
    }

    try {
      final res = await _channel.invokeMethod<dynamic>('applyProfile', payload);
      if (res is Map) _consumeNativeStatus(res);
    } catch (_) {}
  }

  void _scheduleSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_saveToStorage());
    });
  }

  Future<void> _saveToStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_configStorageKey, jsonEncode(_config.toJson()));
      await prefs.setBool(_compatEngineKey, _useCompatibilityEngine);
    } catch (_) {}
  }

  Future<void> _loadFromStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _useCompatibilityEngine = prefs.getBool(_compatEngineKey) ?? false;
      final raw = prefs.getString(_configStorageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _config = EqualizerConfig.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      }
    } catch (_) {}
  }

  @visibleForTesting
  Future<void> flushPersistenceForTesting() async {
    _saveDebounce?.cancel();
    await _saveToStorage();
  }

  @visibleForTesting
  void resetForTesting({bool supported = true}) {
    _saveDebounce?.cancel();
    _sessionSub?.cancel();
    _playerStateSub?.cancel();
    _sequenceSub?.cancel();
    _initFuture = null;
    _initialized = false;
    _isSupported = supported;
    _supports10Band = true;
    _supportsLimiter = true;
    _supportsBalance = true;
    _useCompatibilityEngine = false;
    _systemMonoEnabled = false;
    _activeEngine = 'none';
    _lastEngineError = null;
    _config = EqualizerConfig.defaults();
    _attachedSessionId = null;
    debugApplyProfileOverride = null;
    debugAttachSessionOverride = null;
  }
}

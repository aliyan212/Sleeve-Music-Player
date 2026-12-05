import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Visual performance tiers tailored for both flagship and mid-range
/// MediaTek Helio G / Mali-G52/G57 devices.
enum PerformanceProfile {
  /// Full visual effects (lightweight blur + animated mesh + artwork pulse).
  standard,

  /// Recommended for Helio G / mid-range GPUs: zero live BackdropFilter over
  /// scrolling lists, direct-gradient mesh, static artwork shadow, crisp card borders.
  smooth,

  /// Lowest GPU/battery draw: static tonal backgrounds, instant transitions,
  /// no continuous background animations.
  ultraLite,
}

class SettingsService extends ChangeNotifier {
  static final SettingsService instance = SettingsService._();
  SettingsService._();

  static const String _filterShortTracksKey = 'filter_short_tracks';
  static const String _keepScreenAwakeKey = 'keep_screen_awake';
  static const String _nowPlayingBgStyleKey = 'now_playing_bg_style';
  static const String _performanceProfileKey = 'performance_profile_v1';
  static const String _showAudioQualityBadgeKey = 'show_audio_quality_badge_v1';
  static const String _showInlineLyricsPreviewKey = 'show_inline_lyrics_preview_v1';
  static const String _showNowPlayingQueueButtonKey = 'show_np_queue_button_v1';
  static const String _showNowPlayingLyricsButtonKey = 'show_np_lyrics_button_v1';
  static const String _albumsGridViewKey = 'albums_grid_view_v1';
  static const String _detachedSearchOrbKey = 'detached_search_orb_v1';

  bool _filterShortTracks = false;
  bool _keepScreenAwake = false;
  String _nowPlayingBgStyle = 'mesh'; // 'mesh' or 'frostedGlass'
  PerformanceProfile _performanceProfile = PerformanceProfile.smooth;
  bool _showAudioQualityBadge = false; // Opt-in per user preference
  bool _showInlineLyricsPreview = true;
  bool _showNowPlayingQueueButton = true;
  bool _showNowPlayingLyricsButton = true;
  bool _albumsGridView = false;
  bool _detachedSearchOrb = true;

  bool get filterShortTracks => _filterShortTracks;
  bool get keepScreenAwake => _keepScreenAwake;
  String get nowPlayingBgStyle => _nowPlayingBgStyle;
  bool get isFrostedGlassBg => _nowPlayingBgStyle == 'frostedGlass';

  PerformanceProfile get performanceProfile => _performanceProfile;
  bool get reduceBlur => _performanceProfile != PerformanceProfile.standard;
  bool get disableArtworkPulse => _performanceProfile != PerformanceProfile.standard;
  bool get animateMeshBackground => _performanceProfile != PerformanceProfile.ultraLite;
  bool get reduceListShadows => _performanceProfile != PerformanceProfile.standard;

  bool get showAudioQualityBadge => _showAudioQualityBadge;
  bool get showInlineLyricsPreview => _showInlineLyricsPreview;
  bool get showNowPlayingQueueButton => _showNowPlayingQueueButton;
  bool get showNowPlayingLyricsButton => _showNowPlayingLyricsButton;
  bool get albumsGridView => _albumsGridView;
  bool get detachedSearchOrb => _detachedSearchOrb;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _filterShortTracks = prefs.getBool(_filterShortTracksKey) ?? false;
    _keepScreenAwake = prefs.getBool(_keepScreenAwakeKey) ?? false;
    _nowPlayingBgStyle = prefs.getString(_nowPlayingBgStyleKey) ?? 'mesh';

    final profileRaw = prefs.getString(_performanceProfileKey);
    _performanceProfile = PerformanceProfile.values.firstWhere(
      (p) => p.name == profileRaw,
      orElse: () => PerformanceProfile.smooth,
    );

    _showAudioQualityBadge = prefs.getBool(_showAudioQualityBadgeKey) ?? false;
    _showInlineLyricsPreview = prefs.getBool(_showInlineLyricsPreviewKey) ?? true;
    _showNowPlayingQueueButton = prefs.getBool(_showNowPlayingQueueButtonKey) ?? true;
    _showNowPlayingLyricsButton = prefs.getBool(_showNowPlayingLyricsButtonKey) ?? true;
    _albumsGridView = prefs.getBool(_albumsGridViewKey) ?? false;
    _detachedSearchOrb = prefs.getBool(_detachedSearchOrbKey) ?? true;

    _applyWakelock();
  }

  Future<void> setFilterShortTracks(bool value) async {
    _filterShortTracks = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_filterShortTracksKey, value);
    notifyListeners();
  }

  Future<void> setKeepScreenAwake(bool value) async {
    _keepScreenAwake = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keepScreenAwakeKey, value);
    _applyWakelock();
    notifyListeners();
  }

  Future<void> setNowPlayingBgStyle(String value) async {
    _nowPlayingBgStyle = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_nowPlayingBgStyleKey, value);
    notifyListeners();
  }

  Future<void> setPerformanceProfile(PerformanceProfile profile) async {
    if (_performanceProfile == profile) return;
    _performanceProfile = profile;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_performanceProfileKey, profile.name);
    notifyListeners();
  }

  Future<void> setShowAudioQualityBadge(bool value) async {
    if (_showAudioQualityBadge == value) return;
    _showAudioQualityBadge = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_showAudioQualityBadgeKey, value);
    notifyListeners();
  }

  Future<void> setShowInlineLyricsPreview(bool value) async {
    if (_showInlineLyricsPreview == value) return;
    _showInlineLyricsPreview = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_showInlineLyricsPreviewKey, value);
    notifyListeners();
  }

  Future<void> setShowNowPlayingQueueButton(bool value) async {
    if (_showNowPlayingQueueButton == value) return;
    _showNowPlayingQueueButton = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_showNowPlayingQueueButtonKey, value);
    notifyListeners();
  }

  Future<void> setShowNowPlayingLyricsButton(bool value) async {
    if (_showNowPlayingLyricsButton == value) return;
    _showNowPlayingLyricsButton = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_showNowPlayingLyricsButtonKey, value);
    notifyListeners();
  }

  Future<void> setAlbumsGridView(bool value) async {
    if (_albumsGridView == value) return;
    _albumsGridView = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_albumsGridViewKey, value);
    notifyListeners();
  }

  Future<void> setDetachedSearchOrb(bool value) async {
    if (_detachedSearchOrb == value) return;
    _detachedSearchOrb = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_detachedSearchOrbKey, value);
    notifyListeners();
  }

  void _applyWakelock() {
    if (!kIsWeb) {
      try {
        WakelockPlus.toggle(enable: _keepScreenAwake).ignore();
      } catch (_) {}
    }
  }
}

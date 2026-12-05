import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../android_notifications.dart';
import '../data/models/album_stat.dart';
import '../data/models/app_tab.dart';
import '../data/models/genre_stat.dart';
import '../data/models/isolate_data.dart';
import '../data/models/sort_mode.dart';
import '../dialogs/folder_management_dialog.dart';
import '../main.dart';
import '../services/local_audio_scanner.dart';

import 'settings_service.dart';
import 'playback_controller.dart';
import '../ui/shared/fast_artwork_widget.dart';
import '../utils/album_art_policy.dart';
import '../utils/song_sort_utils.dart';
import 'mixins/navigation_state_mixin.dart';
import 'mixins/playlist_management_mixin.dart';
import 'mixins/tag_editor_state_mixin.dart';

export 'mixins/navigation_state_mixin.dart';
export 'mixins/playlist_management_mixin.dart';
export 'mixins/tag_editor_state_mixin.dart';

const List<String> _defaultExcludedFolderFragments = [
  '/storage/emulated/0/Ringtones',
  '/storage/emulated/0/Android/media',
  '/storage/emulated/0/Recordings',
];

enum LibraryPermissionState { unknown, granted, denied, permanentlyDenied }

class AppStateController extends ChangeNotifier
    with NavigationStateMixin, PlaylistManagementMixin, TagEditorStateMixin {
  static final AppStateController instance = AppStateController._();
  AppStateController._() {
    _controller.attachStreamListeners();
    _controller.onPlayHistoryUpdated = () {
      recomputePlayHistoryStats();
      notifyListeners();
    };
    unawaited(loadSavedSortPreferences());
    unawaited(loadLockedDateAddedPreferences());
  }

  final PlaybackController _controller = playbackController;
  final OnAudioQuery _audioQuery = OnAudioQuery();

  @override
  List<SongModel> songs = [];
  bool isLoading = true;
  LibraryPermissionState permissionState = LibraryPermissionState.unknown;
  AlbumArtistsSort albumArtistsSort = AlbumArtistsSort.nameAsc;
  AlbumsSort albumsSort = AlbumsSort.titleAsc;
  List<String> allFolders = [];
  Set<String> includedFolders = {};
  Set<String> excludedFolders = {};

  static const String _includedFoldersKey = "included_folders";
  static const String _excludedFoldersKey = "excluded_folders";
  static const String _librarySortKey = "library_sort_mode_v1";
  static const String _albumsSortKey = "albums_sort_mode_v1";
  static const String _albumArtistsSortKey = "album_artists_sort_mode_v1";
  static const String _lockedDateAddedKey = "song_locked_date_added_v1";
  static const String _activeTabsKey = "app_active_bottom_tabs_v2";
  static const String _genresSortKey = "genres_sort_mode_v1";
  static const String _artistsViewModeKey = "artists_view_mode_v1";

  static const MethodChannel _mediaStoreChannel =
      MethodChannel('com.example.music_player/media_store');

  final Map<String, int> _lockedDateAddedByPath = {};
  final Map<int, int> _lockedDateAddedById = {};
  bool _dateAddedPreferencesLoaded = false;
  Timer? _lockedDateAddedPersistTimer;
  Future<void>? _permissionLoadInFlight;
  Future<void>? _musicLoadInFlight;

  static final RegExp _genreSplitRegex = RegExp(r'[/;]');

  @override
  List<AppTab> activeTabs = List.of(AppTab.defaultTabs);
  GenreSort genreSort = GenreSort.nameAsc;
  @override
  ArtistsViewMode artistsViewMode = ArtistsViewMode.albumArtists;

  List<AlbumArtistStat> cachedAlbumArtists = <AlbumArtistStat>[];
  List<AlbumArtistStat> cachedTrackArtists = <AlbumArtistStat>[];
  List<AlbumArtistStat> cachedComposers = <AlbumArtistStat>[];
  List<GenreStat> cachedGenres = <GenreStat>[];
  List<AlbumTabStat> cachedAlbums = <AlbumTabStat>[];
  List<SongModel> cachedMostPlayed = <SongModel>[];
  List<SongModel> cachedRecentlyPlayed = <SongModel>[];
  List<SongModel> cachedRecentlyAdded = <SongModel>[];


  

  

  String _displayAlbumTitle(String? raw) {
    final v = (raw ?? '').trim();
    return v.isEmpty ? 'Unknown Album' : v;
  }

  String _displayArtistName(String? raw) {
    final v = (raw ?? '').trim();
    return v.isEmpty ? 'Unknown Artist' : v;
  }

  String _displayComposerName(SongModel song) {
    final raw = (song.composer ?? (song.getMap['composer'] as String?))?.trim();
    return (raw == null || raw.isEmpty) ? 'Unknown Composer' : raw;
  }

  List<String> _extractGenres(SongModel song) {
    final raw = song.genre?.trim();
    if (raw == null || raw.isEmpty) {
      return const ['Unknown Genre'];
    }
    final parts = raw
        .split(_genreSplitRegex)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return parts.isEmpty ? const ['Unknown Genre'] : parts;
  }

  List<AlbumArtistStat> _sortArtistStats(
    List<AlbumArtistStat> list,
    AlbumArtistsSort sort,
  ) {
    return list
      ..sort((a, b) {
        int comp;
        switch (sort) {
          case AlbumArtistsSort.nameAsc:
            comp = compareSortStrings(a.name, b.name);
            break;
          case AlbumArtistsSort.nameDesc:
            comp = compareSortStrings(b.name, a.name);
            break;
          case AlbumArtistsSort.mostAlbums:
            comp = b.albumCount.compareTo(a.albumCount);
            if (comp != 0) break;
            comp = b.trackCount.compareTo(a.trackCount);
            if (comp != 0) break;
            comp = compareSortStrings(a.name, b.name);
            break;
          case AlbumArtistsSort.leastAlbums:
            comp = a.albumCount.compareTo(b.albumCount);
            if (comp != 0) break;
            comp = a.trackCount.compareTo(b.trackCount);
            if (comp != 0) break;
            comp = compareSortStrings(a.name, b.name);
            break;
          case AlbumArtistsSort.mostTracks:
            comp = b.trackCount.compareTo(a.trackCount);
            if (comp != 0) break;
            comp = b.albumCount.compareTo(a.albumCount);
            if (comp != 0) break;
            comp = compareSortStrings(a.name, b.name);
            break;
          case AlbumArtistsSort.leastTracks:
            comp = a.trackCount.compareTo(b.trackCount);
            if (comp != 0) break;
            comp = a.albumCount.compareTo(b.albumCount);
            if (comp != 0) break;
            comp = compareSortStrings(a.name, b.name);
            break;
        }
        if (comp != 0) return comp;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
  }

  List<GenreStat> _sortGenreStats(
    List<GenreStat> list,
    GenreSort sort,
  ) {
    return list
      ..sort((a, b) {
        int comp;
        switch (sort) {
          case GenreSort.nameAsc:
            comp = compareSortStrings(a.name, b.name);
            break;
          case GenreSort.nameDesc:
            comp = compareSortStrings(b.name, a.name);
            break;
          case GenreSort.mostTracks:
            comp = b.trackCount.compareTo(a.trackCount);
            if (comp != 0) break;
            comp = b.albumCount.compareTo(a.albumCount);
            if (comp != 0) break;
            comp = compareSortStrings(a.name, b.name);
            break;
          case GenreSort.leastTracks:
            comp = a.trackCount.compareTo(b.trackCount);
            if (comp != 0) break;
            comp = a.albumCount.compareTo(b.albumCount);
            if (comp != 0) break;
            comp = compareSortStrings(a.name, b.name);
            break;
          case GenreSort.mostAlbums:
            comp = b.albumCount.compareTo(a.albumCount);
            if (comp != 0) break;
            comp = b.trackCount.compareTo(a.trackCount);
            if (comp != 0) break;
            comp = compareSortStrings(a.name, b.name);
            break;
          case GenreSort.leastAlbums:
            comp = a.albumCount.compareTo(b.albumCount);
            if (comp != 0) break;
            comp = a.trackCount.compareTo(b.trackCount);
            if (comp != 0) break;
            comp = compareSortStrings(a.name, b.name);
            break;
        }
        if (comp != 0) return comp;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
  }

  int _yearValueForCompare(int y) => y == 0 ? 99999 : y;

  @override
  void recomputeAllData() {
    recomputeLibraryStructure();
    recomputePlayHistoryStats();
  }

  void recomputeLibraryStructure() {
    final songs = this.songs;
    final byId = <int, SongModel>{for (final s in songs) s.id: s};

    final artistStatByKey = <String, AlbumArtistStat>{};
    final trackArtistStatByKey = <String, AlbumArtistStat>{};
    final composerStatByKey = <String, AlbumArtistStat>{};
    final genreStatByKey = <String, GenreStat>{};

    final representativeByAlbumKey = <String, SongModel>{};
    final trackCountByAlbumKey = <String, int>{};
    final minYearByAlbumKey = <String, int>{};
    final albumYearByKey = computeAlbumYearMap(songs);

    for (final s in songs) {
      final albumKey = albumIdentityKey(s);

      // 1. Album Artist
      final artistName = _displayArtistName(albumArtistFor(s));
      final artistKey = artistName.toLowerCase();
      final artistStat = artistStatByKey.putIfAbsent(
        artistKey,
        () => AlbumArtistStat(name: artistName, representativeSong: s),
      );
      artistStat.trackCount++;
      if (artistStat.representativeSong == null ||
          ((artistStat.representativeSong!.albumId ?? 0) <= 0 && (s.albumId ?? 0) > 0)) {
        artistStat.representativeSong = s;
      }
      artistStat.albumIds.add(albumKey.hashCode);

      // 2. Track Artist
      final trackArtistName = _displayArtistName(s.artist);
      final trackArtistKey = trackArtistName.toLowerCase();
      final trackArtistStat = trackArtistStatByKey.putIfAbsent(
        trackArtistKey,
        () => AlbumArtistStat(name: trackArtistName, representativeSong: s),
      );
      trackArtistStat.trackCount++;
      if (trackArtistStat.representativeSong == null ||
          ((trackArtistStat.representativeSong!.albumId ?? 0) <= 0 && (s.albumId ?? 0) > 0)) {
        trackArtistStat.representativeSong = s;
      }
      trackArtistStat.albumIds.add(albumKey.hashCode);

      // 3. Composer
      final composerName = _displayComposerName(s);
      final composerKey = composerName.toLowerCase();
      final composerStat = composerStatByKey.putIfAbsent(
        composerKey,
        () => AlbumArtistStat(name: composerName, representativeSong: s),
      );
      composerStat.trackCount++;
      if (composerStat.representativeSong == null ||
          ((composerStat.representativeSong!.albumId ?? 0) <= 0 && (s.albumId ?? 0) > 0)) {
        composerStat.representativeSong = s;
      }
      composerStat.albumIds.add(albumKey.hashCode);

      // 4. Genres
      final genres = _extractGenres(s);
      for (final g in genres) {
        final gKey = g.toLowerCase();
        final genreStat = genreStatByKey.putIfAbsent(
          gKey,
          () => GenreStat(name: g, representativeSong: s),
        );
        genreStat.trackCount++;
        genreStat.totalDurationMs += (s.duration ?? 0);
        genreStat.albumIds.add(albumKey.hashCode);
        if (genreStat.representativeSong == null ||
            ((genreStat.representativeSong!.albumId ?? 0) <= 0 && (s.albumId ?? 0) > 0)) {
          genreStat.representativeSong = s;
        }
        if (genreStat.representativeSongs.length < 4) {
          final alreadyHasAlbum = genreStat.representativeSongs.any(
            (rs) => (rs.albumId ?? 0) > 0 && rs.albumId == s.albumId,
          );
          if (!alreadyHasAlbum) {
            genreStat.representativeSongs.add(s);
          }
        }
      }

      final existingRep = representativeByAlbumKey[albumKey];
      if (existingRep == null ||
          ((existingRep.albumId ?? 0) <= 0 && (s.albumId ?? 0) > 0)) {
        representativeByAlbumKey[albumKey] = s;
      }
      trackCountByAlbumKey.update(albumKey, (v) => v + 1, ifAbsent: () => 1);
      final y = yearFromSong(s);
      if (y > 0) {
        final existing = minYearByAlbumKey[albumKey];
        if (existing == null || y < existing) minYearByAlbumKey[albumKey] = y;
      }
    }

    final artists = _sortArtistStats(artistStatByKey.values.toList(growable: false), albumArtistsSort);
    final trackArtists = _sortArtistStats(trackArtistStatByKey.values.toList(growable: false), albumArtistsSort);
    final composers = _sortArtistStats(composerStatByKey.values.toList(growable: false), albumArtistsSort);
    final genreList = _sortGenreStats(genreStatByKey.values.toList(growable: false), genreSort);


    final albums =
        representativeByAlbumKey.keys
            .map((albumKey) {
              final song = representativeByAlbumKey[albumKey]!;
              final album = _controller.albumMap[song.albumId];
              final title = _displayAlbumTitle(song.album ?? album?.album);
              final artist = _displayArtistName(albumArtistFor(song));
              final albumId = (song.albumId != null && song.albumId! > 0)
                  ? song.albumId!
                  : song.id;
              return AlbumTabStat(
                albumId: albumId,
                representativeSong: song,
                title: title,
                artist: artist,
                trackCount: trackCountByAlbumKey[albumKey] ?? 0,
                year: albumYearByKey[albumKey] ?? 0,
              );
            })
            .toList(growable: false)
          ..sort((a, b) {
            int comp;
            switch (albumsSort) {
              case AlbumsSort.titleAsc:
                comp = compareSortStrings(a.title, b.title);
                break;
              case AlbumsSort.titleDesc:
                comp = compareSortStrings(b.title, a.title);
                break;
              case AlbumsSort.artistAsc:
                comp = compareSortStrings(a.artist, b.artist);
                if (comp != 0) break;
                comp = compareSortStrings(a.title, b.title);
                break;
              case AlbumsSort.artistDesc:
                comp = compareSortStrings(b.artist, a.artist);
                if (comp != 0) break;
                comp = compareSortStrings(a.title, b.title);
                break;
              case AlbumsSort.yearAsc:
                comp = _yearValueForCompare(
                  a.year,
                ).compareTo(_yearValueForCompare(b.year));
                if (comp != 0) break;
                comp = compareSortStrings(a.title, b.title);
                break;
              case AlbumsSort.yearDesc:
                comp = _yearValueForCompare(
                  b.year,
                ).compareTo(_yearValueForCompare(a.year));
                if (comp != 0) break;
                comp = compareSortStrings(a.title, b.title);
                break;
              case AlbumsSort.albumArtistYear:
                comp = compareSortStrings(a.artist, b.artist);
                if (comp != 0) break;
                comp = _yearValueForCompare(
                  a.year,
                ).compareTo(_yearValueForCompare(b.year));
                if (comp != 0) break;
                comp = compareSortStrings(a.title, b.title);
                break;
              case AlbumsSort.mostTracks:
                comp = b.trackCount.compareTo(a.trackCount);
                if (comp != 0) break;
                comp = compareSortStrings(a.title, b.title);
                break;
              case AlbumsSort.leastTracks:
                comp = a.trackCount.compareTo(b.trackCount);
                if (comp != 0) break;
                comp = compareSortStrings(a.title, b.title);
                break;
            }
            if (comp != 0) return comp;
            comp = compareSortStrings(a.artist, b.artist);
            if (comp != 0) return comp;
            return a.albumId.compareTo(b.albumId);
          });

    final cutoff = DateTime.now()
        .subtract(const Duration(days: 30))
        .millisecondsSinceEpoch;
    final recentlyAdded =
        songs
            .where((s) {
              final ms = _dateAddedFromSong(s);
              return ms != 0 && ms >= cutoff;
            })
            .toList(growable: false)
          ..sort((a, b) {
            final ad = _dateAddedFromSong(a);
            final bd = _dateAddedFromSong(b);
            final comp = bd.compareTo(ad);
            if (comp != 0) return comp;
            return a.id.compareTo(b.id);
          });

    final userPlaylistTrackCounts = <String, int>{};
    for (final playlist in userPlaylists) {
      var count = 0;
      for (final id in playlist.songIds) {
        if (byId.containsKey(id)) count++;
      }
      userPlaylistTrackCounts[playlist.id] = count;
    }

    cachedAlbumArtists = artists;
    cachedTrackArtists = trackArtists;
    cachedComposers = composers;
    cachedGenres = genreList;
    cachedAlbums = albums;
    cachedRecentlyAdded = recentlyAdded;
    cachedUserPlaylistTrackCounts = userPlaylistTrackCounts;
  }


  void recomputePlayHistoryStats() {
    final songs = this.songs;
    final playCounts = _controller.playCountBySongId;
    final lastPlayed = _controller.lastPlayedMsBySongId;

    final mostPlayed =
        songs.where((s) => (playCounts[s.id] ?? 0) > 0).toList(growable: false)
          ..sort((a, b) {
            final ac = playCounts[a.id] ?? 0;
            final bc = playCounts[b.id] ?? 0;
            final comp = bc.compareTo(ac);
            if (comp != 0) return comp;
            final t = compareSortStrings(a.title, b.title);
            if (t != 0) return t;
            return a.id.compareTo(b.id);
          });

    final recentlyPlayed =
        songs.where((s) => (lastPlayed[s.id] ?? 0) > 0).toList(growable: false)
          ..sort((a, b) {
            final at = lastPlayed[a.id] ?? 0;
            final bt = lastPlayed[b.id] ?? 0;
            final comp = bt.compareTo(at);
            if (comp != 0) return comp;
            return a.id.compareTo(b.id);
          });

    cachedMostPlayed = mostPlayed;
    cachedRecentlyPlayed = recentlyPlayed;
  }

  String _normalizeFolderPath(String path) {
    return path.trim().replaceAll(RegExp(r'/+$'), '');
  }

  int _compareStrings(String a, String b) {
    return a.compareTo(b);
  }

  Future<void> ensureLibraryPermissionAndLoad({
    bool fromUserAction = false,
  }) async {
    if (_permissionLoadInFlight != null) {
      return _permissionLoadInFlight!;
    }
    final fut = _ensureLibraryPermissionAndLoadImpl(
      fromUserAction: fromUserAction,
    );
    _permissionLoadInFlight = fut;
    try {
      await fut;
    } finally {
      if (identical(_permissionLoadInFlight, fut)) {
        _permissionLoadInFlight = null;
      }
    }
  }

  Future<void> _ensureLibraryPermissionAndLoadImpl({
    bool fromUserAction = false,
  }) async {
    Future<void> loadPrefsAndMusic() async {
      try {
        await loadSavedSortPreferences().timeout(const Duration(seconds: 3));
      } catch (_) {}
      try {
        await loadIncludedFolders().timeout(const Duration(seconds: 3));
      } catch (_) {}
      try {
        await loadExcludedFolders().timeout(const Duration(seconds: 3));
      } catch (_) {}
      try {
        await _loadPlayHistory().timeout(const Duration(seconds: 3));
      } catch (_) {}
      try {
        await loadUserPlaylists().timeout(const Duration(seconds: 3));
      } catch (_) {}
      await loadMusic();
    }

    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      permissionState = LibraryPermissionState.granted;
      notifyListeners();
      await loadPrefsAndMusic();
      return;
    }

    try {
      final audioStatus = await Permission.audio.status
          .timeout(const Duration(seconds: 5), onTimeout: () => PermissionStatus.denied);
      final storageStatus = await Permission.storage.status
          .timeout(const Duration(seconds: 5), onTimeout: () => PermissionStatus.denied);

      final hasAccess = audioStatus.isGranted || storageStatus.isGranted;
      if (hasAccess) {
        permissionState = LibraryPermissionState.granted;
        notifyListeners();
        await loadPrefsAndMusic();
        return;
      }

      if (!fromUserAction) {
        permissionState = LibraryPermissionState.denied;
        isLoading = false;
        notifyListeners();
        return;
      }

      final results = await <Permission>[
        Permission.audio,
        Permission.storage,
      ].request().timeout(
        const Duration(seconds: 30),
        onTimeout: () => const <Permission, PermissionStatus>{},
      );
      final audioGranted = results[Permission.audio]?.isGranted ?? false;
      final storageGranted = results[Permission.storage]?.isGranted ?? false;
      final granted = audioGranted || storageGranted;

      final anyPermanent =
          (results[Permission.audio]?.isPermanentlyDenied ?? false) ||
          (results[Permission.storage]?.isPermanentlyDenied ?? false);
      permissionState = granted
          ? LibraryPermissionState.granted
          : (anyPermanent
                ? LibraryPermissionState.permanentlyDenied
                : LibraryPermissionState.denied);
      if (!granted) {
        isLoading = false;
      }
      notifyListeners();

      if (granted) {
        await loadPrefsAndMusic();
      }
    } catch (e) {
      debugPrint('Error in ensureLibraryPermissionAndLoad: $e');
      if (permissionState == LibraryPermissionState.unknown) {
        permissionState = LibraryPermissionState.denied;
      }
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _loadPlayHistory() async {
    await _controller.loadPlayHistory();
    recomputeAllData();
    notifyListeners();
  }

  Future<void> loadLockedDateAddedPreferences() async {
    if (_dateAddedPreferencesLoaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_lockedDateAddedKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final key = entry.key.toString();
            final val = entry.value is int ? entry.value as int : int.tryParse(entry.value.toString());
            if (val != null && val > 0) {
              _lockedDateAddedByPath[key] = val;
              final parsedId = int.tryParse(key);
              if (parsedId != null) {
                _lockedDateAddedById[parsedId] = val;
              }
            }
          }
        }
      }
      _dateAddedPreferencesLoaded = true;
    } catch (e) {
      debugPrint('Error loading locked date added: $e');
    }
  }

  void _persistLockedDateAdded() {
    // Debounce persistence so iterating over thousands of tracks in
    // recomputeLibraryStructure() triggers ONE batched write instead of O(N^2)
    // JSON serializations on the UI isolate.
    _lockedDateAddedPersistTimer?.cancel();
    _lockedDateAddedPersistTimer = Timer(const Duration(seconds: 2), () {
      final snapshot = Map<String, int>.from(_lockedDateAddedByPath);
      SharedPreferences.getInstance().then((prefs) async {
        final encoded = await compute(jsonEncode, snapshot);
        await prefs.setString(_lockedDateAddedKey, encoded);
      }).catchError((_) {});
    });
  }

  void lockSongDateAdded(String path, int id, int timestampMs) {
    if (timestampMs <= 0) return;
    _lockedDateAddedByPath[path] = timestampMs;
    _lockedDateAddedById[id] = timestampMs;
    _persistLockedDateAdded();
  }

  int dateAddedForSong(SongModel s) {
    return _dateAddedFromSong(s);
  }

  int _dateAddedFromSong(SongModel s) {
    // 1. Check locked addition timestamp first so edits never alter it
    final songPath = (s.getMap['_data'] ?? s.getMap['data'])?.toString();
    final locked = (songPath != null ? _lockedDateAddedByPath[songPath] : null) ?? _lockedDateAddedById[s.id];
    if (locked != null && locked > 0) {
      return locked;
    }

    final v =
        s.getMap['date_added'] ??
        s.getMap['dateAdded'] ??
        s.getMap['date_added_ms'];
    if (v == null) return 0;
    final parsed = v is int ? v : int.tryParse(v.toString());
    if (parsed == null) return 0;

    int ms = parsed;
    // Heuristic: MediaStore date_added is usually seconds since epoch.
    // If it looks like seconds, convert to ms.
    if (parsed > 0 && parsed < 1000000000000) {
      // < ~2001-09-09 in ms; likely seconds.
      if (parsed > 1000000000) ms = parsed * 1000;
    }

    if (ms > 0) {
      if (songPath != null && songPath.isNotEmpty) {
        _lockedDateAddedByPath[songPath] = ms;
      }
      _lockedDateAddedById[s.id] = ms;
      _persistLockedDateAdded();
    }
    return ms;
  }

  Future<void> checkNotificationPermission(BuildContext context) async {
    final ok = await ensureNotificationPermissionIfNeeded();
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Notifications are blocked, so the player notification can\'t be shown.',
          ),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Settings',
            onPressed: () => AndroidNotifications.openAppNotificationSettings(),
          ),
        ),
      );
    }
  }

  Future<List<SongModel>> _enrichWithExtendedMediaStoreMetadata(
    List<SongModel> rawSongs,
  ) async {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        rawSongs.isEmpty) {
      return rawSongs;
    }
    try {
      final ext = await _mediaStoreChannel
          .invokeMapMethod<String, dynamic>('queryExtendedAudioMetadata')
          .timeout(const Duration(seconds: 3));
      if (ext == null || ext.isEmpty) return rawSongs;
      return rawSongs.map((song) {
        final rawExtra = ext[song.id.toString()];
        if (rawExtra is! Map) return song;
        final merged = Map<dynamic, dynamic>.from(song.getMap);
        final cdTrack = rawExtra['cd_track_number']?.toString().trim();
        final discNum = rawExtra['disc_number']?.toString().trim();
        final extYear = (rawExtra['year'] as num?)?.toInt();
        final extAlbumArtist = rawExtra['album_artist']?.toString().trim();
        if (cdTrack != null && cdTrack.isNotEmpty) {
          merged['cd_track_number'] = cdTrack;
        }
        if (discNum != null && discNum.isNotEmpty) {
          merged['disc_number'] = discNum;
        }
        if ((merged['year'] == null || merged['year'] == 0) &&
            extYear != null &&
            extYear > 0) {
          merged['year'] = extYear;
        }
        if ((merged['album_artist'] == null ||
                merged['album_artist'].toString().trim().isEmpty) &&
            extAlbumArtist != null &&
            extAlbumArtist.isNotEmpty) {
          merged['album_artist'] = extAlbumArtist;
        }
        return SongModel(merged);
      }).toList(growable: false);
    } catch (_) {
      return rawSongs;
    }
  }

  Future<void> loadMusic() async {
    if (_musicLoadInFlight != null) {
      return _musicLoadInFlight!;
    }
    final fut = _loadMusicImpl();
    _musicLoadInFlight = fut;
    try {
      await fut;
    } finally {
      if (identical(_musicLoadInFlight, fut)) {
        _musicLoadInFlight = null;
      }
    }
  }

  Future<void> _loadMusicImpl() async {
    isLoading = true;
    notifyListeners();
    clearArtworkCache();
    try {
      List<SongModel> rawSongs;
      List<AlbumModel> albums;

      if (!kIsWeb && defaultTargetPlatform != TargetPlatform.android) {
        final result = await LocalAudioScanner.instance
            .scanMusic(
              includedFolders: includedFolders,
              excludedFolders: excludedFolders,
            )
            .timeout(const Duration(seconds: 15));
        rawSongs = result.songs;
        albums = result.albums;
      } else {
        rawSongs = await _audioQuery
            .querySongs(
              uriType: UriType.EXTERNAL,
              ignoreCase: true,
            )
            .timeout(const Duration(seconds: 12));
        albums = await _audioQuery
            .queryAlbums()
            .timeout(const Duration(seconds: 8), onTimeout: () => <AlbumModel>[]);
        rawSongs = await _enrichWithExtendedMediaStoreMetadata(rawSongs);
      }

      LocalAudioScanner.instance.setDedicatedAlbumFolders(
        AlbumArtPolicy.computeDedicatedAlbumFolders(rawSongs),
      );
      for (final song in rawSongs) {
        final isTrusted = AlbumArtPolicy.isTrustedAlbum(song);
        LocalAudioScanner.instance.registerSongPath(song.id, song.data);
        LocalAudioScanner.instance.registerSongTrust(song.id, isTrusted);
        final aId = song.albumId;
        if (isTrusted && aId != null && aId > 0) {
          LocalAudioScanner.instance.registerAlbumRepresentativePath(
            aId,
            song.data,
          );
        }
      }
      for (final album in albums) {
        final art = album.getMap['album_art']?.toString();
        final albumName = (album.album).trim().toLowerCase();
        if (art != null &&
            art.isNotEmpty &&
            !AlbumArtPolicy.isGenericDumpFolder(albumName)) {
          LocalAudioScanner.instance.registerAlbumRepresentativePath(
            album.id,
            art,
          );
        }
      }

      _controller.albumMap = {for (final a in albums) a.id: a};

      allFolders = _extractFolders(rawSongs);

      final processedSongs = await compute(
        _processSongsInBackground,
        IsolateData(
          rawSongs,
          albums,
          excludedFolders.toList(),
          includedFolders.toList(),
          SettingsService.instance.filterShortTracks,
        ),
      ).timeout(const Duration(seconds: 15));

      // Sort first, then build AudioSources ONCE (eliminates duplicate startup buildPlaylist).
      _controller.songs = processedSongs;
      songs = processedSongs;
      await _controller
          .applySort(_controller.sortMode, forceBuildPlaylist: true)
          .timeout(const Duration(seconds: 8), onTimeout: () {});
      _controller.libraryPlaylist = _controller.currentPlaylist;

      songs = _controller.songs;
      recomputeAllData();
    } catch (e) {
      debugPrint('Error in loadMusic: $e');
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  static List<SongModel> _processSongsInBackground(IsolateData data) {
    List<SongModel> songs = data.songs;
    final Map<int, AlbumModel> albumMap = {for (var a in data.albums) a.id: a};

    final List<String> excludedFragments = _defaultExcludedFolderFragments;
    final List<String> excludedPrefixes = data.excludedFolders;
    final List<String> includedPrefixes = data.includedFolders;
    final bool hasInclude = includedPrefixes.isNotEmpty;

    bool isIncluded(String path) {
      if (!hasInclude) return true;
      final normalized = path.replaceAll('\\', '/');
      return includedPrefixes.any((prefix) => normalized.startsWith(prefix));
    }

    bool isExcluded(String path) {
      final normalized = path.replaceAll('\\', '/');
      if (!hasInclude &&
          excludedFragments.any((fragment) => normalized.contains(fragment))) {
        return true;
      }
      if (excludedPrefixes.any((prefix) => normalized.startsWith(prefix))) {
        return true;
      }
      return false;
    }

    songs = songs.where((song) {
      if (!isIncluded(song.data) || isExcluded(song.data)) {
        return false;
      }
      if (data.filterShortTracks && song.duration != null && song.duration! < 60000) {
        return false;
      }
      return true;
    }).toList();

    // Sort: Album Artist → Album Identity → Year (album release) → Album name → Disc/Track
    // Keep comparisons deterministic (Dart's sort is not stable).
    final yearRegex = RegExp(r'\b(19\d{2}|20\d{2})\b');

    String normalize(String v) {
      final t = v.trim();
      if (t.isEmpty) return '';
      final lower = t.toLowerCase();
      // Treat "unknown" values as empty to avoid them dominating sorts.
      if (lower == 'unknown' ||
          lower == 'unknown artist' ||
          lower == 'unknown album') {
        return '';
      }
      return t;
    }

    int compareSortStrings(String a, String b) {
      final aNorm = normalize(a);
      final bNorm = normalize(b);
      final aEmpty = aNorm.isEmpty;
      final bEmpty = bNorm.isEmpty;
      if (aEmpty != bEmpty) return aEmpty ? 1 : -1;

      final aLower = aNorm.toLowerCase();
      final bLower = bNorm.toLowerCase();
      final comp = aLower.compareTo(bLower);
      if (comp != 0) return comp;
      return aNorm.compareTo(bNorm);
    }

    int yearFromSong(SongModel s) {
      final v = s.getMap["year"];
      if (v == null) return 0;
      if (v is int) return v;
      final raw = v.toString();
      final direct = int.tryParse(raw);
      if (direct != null) return direct;
      final match = yearRegex.firstMatch(raw);
      if (match == null) return 0;
      return int.tryParse(match.group(0)!) ?? 0;
    }

    String albumArtistFor(SongModel s, AlbumModel? album) {
      final raw =
          (s.getMap["album_artist"] ?? s.getMap["albumArtist"])?.toString();
      final fromSong = normalize(raw ?? '');
      if (fromSong.isNotEmpty) return fromSong;
      final fromSongArtist = normalize(s.artist ?? '');
      if (fromSongArtist.isNotEmpty) return fromSongArtist;
      final fromAlbum = normalize(album?.artist ?? '');
      if (fromAlbum.isNotEmpty) return fromAlbum;
      return '';
    }

    String albumFor(SongModel s, AlbumModel? album) =>
        album?.album ?? s.album ?? "";

    String albumKeyFor(SongModel s) {
      final artist = albumArtistFor(s, albumMap[s.albumId]);
      final album = normalize(albumFor(s, albumMap[s.albumId]));
      if (album.isNotEmpty) {
        return '${artist.toLowerCase()}\u0000${album.toLowerCase()}';
      }
      final aid = s.albumId;
      if (aid != null && aid > 0) return 'id_$aid';
      return 'song_${s.id}';
    }

    final albumYearMap = <String, int>{};
    final yearsByAlbumKey = <String, List<int>>{};
    for (final s in songs) {
      final key = albumKeyFor(s);
      final y = yearFromSong(s);
      if (y > 0) {
        (yearsByAlbumKey[key] ??= <int>[]).add(y);
      }
    }
    for (final entry in yearsByAlbumKey.entries) {
      albumYearMap[entry.key] = computeAlbumYearFromYears(entry.value);
    }

    songs.sort((a, b) {
      AlbumModel? albumA = albumMap[a.albumId];
      AlbumModel? albumB = albumMap[b.albumId];

      String albumArtistA = albumArtistFor(a, albumA);
      String albumArtistB = albumArtistFor(b, albumB);
      int artistComp = compareSortStrings(albumArtistA, albumArtistB);
      if (artistComp != 0) return artistComp;

      final keyA = albumKeyFor(a);
      final keyB = albumKeyFor(b);
      if (keyA == keyB) {
        return compareDiscAndTrack(a, b);
      }

      int yearA = albumYearMap[keyA] ?? 99999;
      int yearB = albumYearMap[keyB] ?? 99999;
      if (yearA != yearB) return yearA.compareTo(yearB);

      String albumNameA = albumFor(a, albumA);
      String albumNameB = albumFor(b, albumB);
      int albumCompare = compareSortStrings(albumNameA, albumNameB);
      if (albumCompare != 0) return albumCompare;

      return compareDiscAndTrack(a, b);
    });

    return songs;
  }

  List<String> _extractFolders(List<SongModel> songs) {
    final Set<String> folders = {};
    for (final song in songs) {
      final path = song.data.replaceAll('\\', '/');
      final lastSlash = path.lastIndexOf('/');
      if (lastSlash <= 0) continue;
      final dir = path.substring(0, lastSlash + 1);
      folders.add(_normalizeFolderPath(dir));
    }
    final list = folders.toList();
    list.sort(_compareStrings);
    return list;
  }


  Future<void> loadIncludedFolders() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getStringList(_includedFoldersKey) ?? [];
    final normalized = stored.map(_normalizeFolderPath).toSet();
    includedFolders = normalized;
    notifyListeners();
  }

  Future<void> saveIncludedFolders(Set<String> folders) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_includedFoldersKey, folders.toList());
  }

  Future<void> loadExcludedFolders() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getStringList(_excludedFoldersKey) ?? [];
    excludedFolders = stored.toSet();
    notifyListeners();
  }

  Future<void> saveExcludedFolders(Set<String> folders) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_excludedFoldersKey, folders.toList());
  }

  void openManageFoldersDialog(BuildContext context) {
    showManageFoldersDialog(
      context: context,
      initialIncluded: includedFolders,
      initialExcluded: excludedFolders,
      onSave: (included, excluded) async {
        includedFolders = included;
          excludedFolders = excluded;
    notifyListeners();
        await saveIncludedFolders(includedFolders);
        await saveExcludedFolders(excludedFolders);
        await loadMusic();
      },
    );
  }

  Future<void> loadSavedSortPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final libSortName = prefs.getString(_librarySortKey);
      if (libSortName != null) {
        switch (libSortName) {
          case 'artist':
            _controller.sortMode = SortMode.artistAsc;
            break;
          case 'albumArtist':
            _controller.sortMode = SortMode.albumArtistAsc;
            break;
          case 'year':
            _controller.sortMode = SortMode.yearAsc;
            break;
          case 'albumArtistYear':
            _controller.sortMode = SortMode.albumArtistYearAsc;
            break;
          default:
            for (final m in SortMode.values) {
              if (m.name == libSortName) {
                _controller.sortMode = m;
                break;
              }
            }
            break;
        }
      }

      final albumsSortName = prefs.getString(_albumsSortKey);
      if (albumsSortName != null) {
        for (final m in AlbumsSort.values) {
          if (m.name == albumsSortName) {
            albumsSort = m;
            break;
          }
        }
      }

      final albumArtistsSortName = prefs.getString(_albumArtistsSortKey);
      if (albumArtistsSortName != null) {
        for (final m in AlbumArtistsSort.values) {
          if (m.name == albumArtistsSortName) {
            albumArtistsSort = m;
            break;
          }
        }
      }

      final genresSortName = prefs.getString(_genresSortKey);
      if (genresSortName != null) {
        for (final m in GenreSort.values) {
          if (m.name == genresSortName) {
            genreSort = m;
            break;
          }
        }
      }

      final artistsModeName = prefs.getString(_artistsViewModeKey);
      if (artistsModeName != null) {
        for (final m in ArtistsViewMode.values) {
          if (m.name == artistsModeName) {
            artistsViewMode = m;
            break;
          }
        }
      }

      final savedTabs = prefs.getStringList(_activeTabsKey);
      if (savedTabs != null && savedTabs.isNotEmpty) {
        activeTabs = AppTab.parseList(savedTabs);
      }
    } catch (e) {
      debugPrint('Error loading saved sort preferences: $e');
    }
  }

  Future<void> updateActiveTabs(List<AppTab> newTabs) async {
    if (newTabs.length < 3 || newTabs.length > 5) return;
    HapticFeedback.selectionClick();
    activeTabs = List.of(newTabs);
    await saveActiveTabsPreference(newTabs);
    notifyListeners();
  }

  Future<void> saveActiveTabsPreference(List<AppTab> tabs) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_activeTabsKey, tabs.map((t) => t.storageKey).toList());
    } catch (e) {
      debugPrint('Error saving active tabs preference: $e');
    }
  }

  Future<void> saveLibrarySortPreference(SortMode mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_librarySortKey, mode.name);
    } catch (e) {
      debugPrint('Error saving library sort preference: $e');
    }
  }

  Future<void> saveAlbumsSortPreference(AlbumsSort mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_albumsSortKey, mode.name);
    } catch (e) {
      debugPrint('Error saving albums sort preference: $e');
    }
  }

  Future<void> saveAlbumArtistsSortPreference(AlbumArtistsSort mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_albumArtistsSortKey, mode.name);
    } catch (e) {
      debugPrint('Error saving album artists sort preference: $e');
    }
  }

  Future<void> saveGenreSortPreference(GenreSort mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_genresSortKey, mode.name);
    } catch (e) {
      debugPrint('Error saving genre sort preference: $e');
    }
  }

  Future<void> saveArtistsViewModePreference(ArtistsViewMode mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_artistsViewModeKey, mode.name);
    } catch (e) {
      debugPrint('Error saving artists view mode preference: $e');
    }
  }

  Future<void> setArtistsViewMode(ArtistsViewMode mode) async {
    HapticFeedback.selectionClick();
    artistsViewMode = mode;
    await saveArtistsViewModePreference(mode);
    notifyListeners();
  }

  Future<void> applyAlbumArtistsSort(AlbumArtistsSort mode) async {
    HapticFeedback.selectionClick();
    albumArtistsSort = mode;
    await saveAlbumArtistsSortPreference(mode);
    recomputeAllData();
    notifyListeners();
  }

  Future<void> applyGenreSort(GenreSort mode) async {
    HapticFeedback.selectionClick();
    genreSort = mode;
    await saveGenreSortPreference(mode);
    recomputeAllData();
    notifyListeners();
  }

  Future<void> applyAlbumsSort(AlbumsSort mode) async {
    HapticFeedback.selectionClick();
    albumsSort = mode;
    await saveAlbumsSortPreference(mode);
    recomputeAllData();
    notifyListeners();
  }


  Future<void> playQueueShuffled(BuildContext context) async {
    final queue = List<SongModel>.from(songs);
    queue.shuffle();
    await checkNotificationPermission(context);
    await _controller.playFromQueue(queue, initialIndex: 0);
  }

  Future<void> playCustomQueue(
    BuildContext context,
    List<SongModel> newPlaylist,
    int initialIndex,
  ) async {
    if (newPlaylist.isEmpty) return;
    if (initialIndex < 0 || initialIndex >= newPlaylist.length) {
      initialIndex = 0;
    }

    final songId = newPlaylist[initialIndex].id;
    await checkNotificationPermission(context);

    final playlist = _controller.buildPlaylist(newPlaylist);

    _controller.currentPlaylist = playlist;
    final libraryIndex = songs.indexWhere((s) => s.id == songId);
    _controller.currentPlayIndex = libraryIndex >= 0 ? libraryIndex : null;
    _controller.currentSongId = songId;

    try {
      _controller.setSuppressIndexUpdates(true);
      await _controller.player.setAudioSources(
        playlist,
        initialIndex: initialIndex,
      );
      unawaited(_controller.player.play());
      _controller.recordPlayForSongId(songId);
    } catch (e, st) {
      debugPrint('Failed to play custom queue initialIndex=$initialIndex: $e');
      debugPrintStack(stackTrace: st);
      if (context.mounted) {
        _controller.currentPlayIndex = null;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Playback failed: ${e.toString()}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      _controller.setSuppressIndexUpdates(false);
    }
  }

  Future<void> applySort(SortMode mode) async {
    await saveLibrarySortPreference(mode);
    await _controller.applySort(mode);
    songs = _controller.songs;
    recomputeAllData();
    notifyListeners();
  }

  Future<void> playFromQueue(
    BuildContext context,
    List<SongModel> queue, {
    required int initialIndex,
  }) async {
    if (queue.isEmpty) return;
    if (initialIndex < 0 || initialIndex >= queue.length) return;

    await checkNotificationPermission(context);

    final newPlaylist = _controller.buildPlaylist(queue);
    final songId = queue[initialIndex].id;

    _controller.currentPlaylist = newPlaylist;
    final libraryIndex = songs.indexWhere((s) => s.id == songId);
    _controller.currentPlayIndex = libraryIndex >= 0 ? libraryIndex : null;
    _controller.currentSongId = songId;

    try {
      _controller.setSuppressIndexUpdates(true);
      await _controller.player.setAudioSources(
        newPlaylist,
        initialIndex: initialIndex,
      );
      unawaited(_controller.player.play());
      _controller.recordPlayForSongId(songId);
    } catch (e, st) {
      debugPrint('Failed to play custom queue initialIndex=$initialIndex: $e');
      debugPrintStack(stackTrace: st);
      if (context.mounted) {
        _controller.currentPlayIndex = null;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Playback failed: ${e.toString()}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      _controller.setSuppressIndexUpdates(false);
    }
  }

  Future<void> playSong(BuildContext context, int index) async {
    if (index < 0 || index >= songs.length) return;
    await checkNotificationPermission(context);
    await _controller.playSong(index);
  }

  Future<void> insertAllInQueue(BuildContext context, List<SongModel> songsToInsert) async {
    await checkNotificationPermission(context);
    await _controller.insertAllInQueue(songsToInsert);
  }

  Future<void> addAllToQueueEnd(BuildContext context, List<SongModel> songsToAdd) async {
    await checkNotificationPermission(context);
    await _controller.addAllToQueueEnd(songsToAdd);
  }
}


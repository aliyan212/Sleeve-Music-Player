import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:on_audio_query/on_audio_query.dart';

import '../../core/motion/app_motion.dart';
import '../../data/models/album_stat.dart';
import '../../data/models/app_tab.dart';
import '../../data/models/genre_stat.dart';
import '../../main.dart';
import '../../pages/album_page.dart';
import '../../pages/artist_page.dart';
import '../../pages/genre_page.dart';
import '../../pages/now_playing_page.dart';
import '../../ui/shared/fast_artwork_widget.dart';
import '../../utils/song_sort_utils.dart';
import '../../widgets/search/app_search_view.dart';
import '../playback_controller.dart';

/// Describes the directional/hierarchical nature of the most recent detail
/// stack transition so [MyHomePage] can pick the exact Material 3 Expressive
/// animation (horizontal drill-down vs. Z-axis container scale vs. tab exit).
enum DetailTransitionKind {
  none,
  rootToDetail,
  nestedPush,
  nestedPop,
  detailToRoot,
  tabSwitchExit,
  interactiveDismissed,
}

/// Represents a single detail screen hosted inside the persistent [MyHomePage] shell.
class DetailRouteEntry {
  final String id;
  final String title;
  final Widget content;
  final SearchFilter? contextualSearchFilter;
  final List<SongModel>? scopedSongs;
  final String? scopeLabel;
  final DetailMorphOrigin? morphOrigin;

  const DetailRouteEntry({
    required this.id,
    required this.title,
    required this.content,
    this.contextualSearchFilter,
    this.scopedSongs,
    this.scopeLabel,
    this.morphOrigin,
  });

  DetailRouteEntry copyWithOrigin(DetailMorphOrigin? origin) {
    return DetailRouteEntry(
      id: id,
      title: title,
      content: content,
      contextualSearchFilter: contextualSearchFilter,
      scopedSongs: scopedSongs,
      scopeLabel: scopeLabel,
      morphOrigin: origin,
    );
  }
}

/// Mixin managing app-wide navigation state, tabs, multi-level in-shell detail
/// stack, and full-screen / dialog transitions (Now Playing, Albums, Artists, Search).
mixin NavigationStateMixin on ChangeNotifier {
  // Dependencies satisfied by AppStateController or companion mixins:
  List<SongModel> get songs;
  List<AppTab> get activeTabs;
  ArtistsViewMode get artistsViewMode;
  void updateSongMetadataInPlace(SongModel updatedSong);
  void updateSongsMetadataInPlace(List<SongModel> updatedSongs);

  final SearchController searchController = SearchController();

  int selectedTabIndex = 0;
  bool nowPlayingRouteActive = false;
  DateTime? _lastNowPlayingClosedAt;

  bool hideBottomBars = false;
  final List<DetailRouteEntry> _detailStack = <DetailRouteEntry>[];
  DetailTransitionKind _lastDetailTransition = DetailTransitionKind.none;
  DetailMorphOrigin? _lastPoppedMorphOrigin;

  List<DetailRouteEntry> get detailStack => List.unmodifiable(_detailStack);
  bool get hasDetailPages => _detailStack.isNotEmpty;
  int get detailDepth => _detailStack.length;
  DetailTransitionKind get lastDetailTransition => _lastDetailTransition;
  DetailRouteEntry? get currentDetailEntry =>
      _detailStack.isNotEmpty ? _detailStack.last : null;
  DetailRouteEntry? get previousDetailEntry =>
      _detailStack.length >= 2 ? _detailStack[_detailStack.length - 2] : null;

  /// Card origin rect for the currently animating detail push or pop.
  DetailMorphOrigin? get activeDetailMorphOrigin {
    return switch (_lastDetailTransition) {
      DetailTransitionKind.rootToDetail || DetailTransitionKind.nestedPush =>
        currentDetailEntry?.morphOrigin,
      DetailTransitionKind.detailToRoot || DetailTransitionKind.nestedPop =>
        _lastPoppedMorphOrigin,
      DetailTransitionKind.tabSwitchExit ||
      DetailTransitionKind.interactiveDismissed ||
      DetailTransitionKind.none =>
        null,
    };
  }

  /// Backward-compatible accessor returning the top detail page in the stack.
  Widget? get inlineDetailContent =>
      _detailStack.isNotEmpty ? _detailStack.last.content : null;

  /// Backward-compatible setter bridging legacy single-slot detail code/tests.
  set inlineDetailContent(Widget? value) {
    final hadDetail = _detailStack.isNotEmpty;
    _detailStack.clear();
    if (value != null) {
      _lastDetailTransition = DetailTransitionKind.rootToDetail;
      _detailStack.add(
        DetailRouteEntry(
          id: 'inline_${value.hashCode}',
          title: '',
          content: value,
        ),
      );
    } else if (hadDetail) {
      _lastDetailTransition = DetailTransitionKind.detailToRoot;
    }
  }

  bool isSelectionMode = false;
  final Set<int> selectedSongIds = <int>{};

  /// Optional thumb-zone [SelectionActionDock] supplied by an active embedded
  /// detail screen (e.g. `UserPlaylistPage`, `GenrePage`) so it seamlessly
  /// replaces the floating nav pill without overlapping it.
  final ValueNotifier<Widget?> detailSelectionDock = ValueNotifier<Widget?>(null);

  void selectTab(int index) {
    if (selectedTabIndex != index) {
      HapticFeedback.selectionClick();
    }
    if (isSelectionMode) exitSelectionMode();
    if (detailSelectionDock.value != null) {
      detailSelectionDock.value = null;
    }
    if (_detailStack.isNotEmpty) {
      _detailStack.clear();
      _lastPoppedMorphOrigin = null;
      _lastDetailTransition = DetailTransitionKind.tabSwitchExit;
    }
    selectedTabIndex = index;
    notifyListeners();
  }

  void pushDetail(DetailRouteEntry entry) {
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod('TextInput.hide');
    if (_detailStack.isNotEmpty && _detailStack.last.id == entry.id) {
      return;
    }
    if (detailSelectionDock.value != null) {
      detailSelectionDock.value = null;
    }
    final pendingOrigin = AppMotion.consumeDetailOrigin();
    final resolvedEntry =
        entry.morphOrigin != null ? entry : entry.copyWithOrigin(pendingOrigin);
    _lastPoppedMorphOrigin = null;
    _lastDetailTransition = _detailStack.isEmpty
        ? DetailTransitionKind.rootToDetail
        : DetailTransitionKind.nestedPush;
    _detailStack.add(resolvedEntry);
    hideBottomBars = false;
    notifyListeners();
  }

  bool popDetail({bool interactive = false}) {
    if (_detailStack.isEmpty) return false;
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod('TextInput.hide');
    if (detailSelectionDock.value != null) {
      detailSelectionDock.value = null;
    }
    final popped = _detailStack.removeLast();
    _lastPoppedMorphOrigin = interactive ? null : popped.morphOrigin;
    _lastDetailTransition = interactive
        ? DetailTransitionKind.interactiveDismissed
        : (_detailStack.isEmpty
              ? DetailTransitionKind.detailToRoot
              : DetailTransitionKind.nestedPop);
    notifyListeners();
    return true;
  }

  void clearDetails() {
    if (_detailStack.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (detailSelectionDock.value != null) {
      detailSelectionDock.value = null;
    }
    SystemChannels.textInput.invokeMethod('TextInput.hide');
    _detailStack.clear();
    _lastPoppedMorphOrigin = null;
    _lastDetailTransition = DetailTransitionKind.detailToRoot;
    notifyListeners();
  }

  /// Dismisses full-screen modal routes (such as [NowPlayingPage] or search)
  /// back to the root [MyHomePage] shell so every Album/Artist/Genre/Playlist
  /// destination lives in the single unified in-shell detail stack.
  void dismissModalOverlaysForShellNavigation(BuildContext context) {
    if (!nowPlayingRouteActive) return;
    nowPlayingRouteActive = false;
    _lastNowPlayingClosedAt = null;
    if (context.mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  void showInlineDetail(
    Widget detailContent, {
    String? id,
    String title = '',
    SearchFilter? contextualSearchFilter,
    List<SongModel>? scopedSongs,
    String? scopeLabel,
  }) {
    pushDetail(
      DetailRouteEntry(
        id: id ?? 'inline_${detailContent.hashCode}',
        title: title,
        content: detailContent,
        contextualSearchFilter: contextualSearchFilter,
        scopedSongs: scopedSongs,
        scopeLabel: scopeLabel,
      ),
    );
  }

  void closeInlineDetail() {
    popDetail();
  }

  /// Opens bottom-anchored search pre-filtered to match the user's current
  /// tab or open detail screen (e.g. searching inside an open Playlist).
  void openContextualSearch() {
    final topDetail = currentDetailEntry;
    if (topDetail != null) {
      openSearch(
        initialFilter: topDetail.contextualSearchFilter ?? SearchFilter.all,
        scopedSongs: topDetail.scopedSongs,
        scopeLabel: topDetail.scopeLabel,
        preserveDetailStack: topDetail.scopedSongs != null,
      );
      return;
    }

    final tabs = activeTabs;
    final currentTab =
        (selectedTabIndex >= 0 && selectedTabIndex < tabs.length)
            ? tabs[selectedTabIndex]
            : AppTab.songs;

    final filter = switch (currentTab) {
      AppTab.albums => SearchFilter.albums,
      AppTab.artists => switch (artistsViewMode) {
        ArtistsViewMode.albumArtists => SearchFilter.albumArtists,
        ArtistsViewMode.artists => SearchFilter.artists,
        ArtistsViewMode.composers => SearchFilter.composers,
      },
      AppTab.genres => SearchFilter.genres,
      AppTab.songs || AppTab.playlists || AppTab.folders || AppTab.search =>
        SearchFilter.all,
    };

    openSearch(initialFilter: filter);
  }

  void openSearch({
    SearchFilter initialFilter = SearchFilter.all,
    List<SongModel>? scopedSongs,
    String? scopeLabel,
    bool preserveDetailStack = false,
  }) {
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod('TextInput.hide');
    if (!preserveDetailStack && _detailStack.isNotEmpty) {
      _detailStack.clear();
      notifyListeners();
    }
    final ctx = navigatorKey.currentContext;
    if (ctx != null) {
      AppSearchView.show(
        ctx,
        initialFilter: initialFilter,
        bottomAnchored: true,
        scopedSongs: scopedSongs,
        scopeLabel: scopeLabel,
      );
    }
  }

  void enterSelectionMode({int? initialSongId}) {
    if (searchController.isAttached && searchController.isOpen) {
      searchController.closeView(searchController.text);
      FocusManager.instance.primaryFocus?.unfocus();
    }
    isSelectionMode = true;
    selectedSongIds.clear();
    if (initialSongId != null) selectedSongIds.add(initialSongId);
    notifyListeners();
  }

  void exitSelectionMode() {
    if (!isSelectionMode) return;
    isSelectionMode = false;
    selectedSongIds.clear();
    notifyListeners();
  }

  void toggleSelectedSongId(int songId) {
    if (selectedSongIds.contains(songId)) {
      selectedSongIds.remove(songId);
      if (selectedSongIds.isEmpty) isSelectionMode = false;
    } else {
      selectedSongIds.add(songId);
      isSelectionMode = true;
    }
    notifyListeners();
  }

  void selectAllSongs(Iterable<int> songIds) {
    selectedSongIds.addAll(songIds);
    isSelectionMode = selectedSongIds.isNotEmpty;
    notifyListeners();
  }

  void deselectAllSongs() {
    selectedSongIds.clear();
    notifyListeners();
  }

  Future<bool> deleteSelectedSongs(BuildContext context) async {
    final toDelete = songs
        .where((s) => selectedSongIds.contains(s.id))
        .toList(growable: false);
    if (toDelete.isEmpty) return false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${toDelete.length} track${toDelete.length == 1 ? '' : 's'}?'),
        content: const Text(
          'This will permanently delete the selected audio files from your device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true) return false;

    int deletedCount = 0;
    for (final s in toDelete) {
      try {
        final f = File(s.data);
        if (await f.exists()) {
          await f.delete();
          deletedCount++;
        }
      } catch (_) {}
    }

    final deletedIds = toDelete.map((s) => s.id).toSet();
    songs.removeWhere((s) => deletedIds.contains(s.id));
    selectedSongIds.removeWhere(deletedIds.contains);
    if (selectedSongIds.isEmpty) isSelectionMode = false;
    notifyListeners();

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Deleted $deletedCount track${deletedCount == 1 ? '' : 's'}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    return true;
  }

  void openAboutPage(BuildContext context) {
    context.pushNamed('about');
  }

  Future<void> confirmQuit(BuildContext context) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;

    final shouldQuit = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Quit app?'),
          content: const Text('This will completely close the app.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: isDark ? cs.errorContainer : cs.error,
                foregroundColor: isDark ? cs.onErrorContainer : cs.onError,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Quit'),
            ),
          ],
        );
      },
    );

    if (shouldQuit == true) {
      await SystemNavigator.pop();
    }
  }

  Future<void> openNowPlaying(BuildContext context, SongModel song) async {
    if (nowPlayingRouteActive) return;
    final lastClosed = _lastNowPlayingClosedAt;
    if (lastClosed != null &&
        DateTime.now().difference(lastClosed) <
            const Duration(milliseconds: 280)) {
      return;
    }

    nowPlayingRouteActive = true;
    final cachedBytes =
        peekCachedArtworkBytes(song.id, size: kFullArtworkSize) ??
        peekCachedArtworkBytes(song.id, size: kThumbArtworkSize);
    NowPlayingMorphAnchor.updateArtworkBytes(song.id, cachedBytes);
    try {
      await Navigator.of(context).push(
        AppMotion.nowPlayingRoute<void>(
          NowPlayingPage(
            player: playbackController.player,
            song: song,
            songs: songs,
            onQueueChanged: (_) {},
            onOpenAlbum: (s) => openAlbumPageFromSong(context, s),
            onOpenArtist: (s) => openArtistPageFromSong(context, s),
            onSongUpdated: updateSongMetadataInPlace,
          ),
          initialArtworkBytes: cachedBytes,
        ),
      );
    } finally {
      final wasStillActive = nowPlayingRouteActive;
      nowPlayingRouteActive = false;
      if (wasStillActive) {
        _lastNowPlayingClosedAt = DateTime.now();
      }
      FocusManager.instance.primaryFocus?.unfocus();
      SystemChannels.textInput.invokeMethod('TextInput.hide');
    }
  }

  void openAlbumPageFromSong(BuildContext context, SongModel song) {
    final albumId = song.albumId;
    if (albumId == null || albumId <= 0) return;

    final albumTitle = (song.album ?? '').trim().isEmpty
        ? 'Unknown Album'
        : song.album!.trim();
    final albumArtist =
        (song.getMap["album_artist"]?.toString().trim().isNotEmpty ?? false)
            ? song.getMap["album_artist"].toString().trim()
            : ((song.artist ?? '').trim().isEmpty
                ? 'Unknown Artist'
                : song.artist!.trim());

    // Use album identity key to group tracks with the same album artist + album
    // name, even if MediaStore assigned different album IDs (e.g. guest features).
    final targetKey = albumIdentityKey(song);
    final albumSongs = songs
        .where((s) => albumIdentityKey(s) == targetKey)
        .toList();
    albumSongs.sort(compareDiscAndTrack);

    dismissModalOverlaysForShellNavigation(context);
    final shellContext = navigatorKey.currentContext ?? context;

    final albumPage = AlbumPage(
      player: playbackController.player,
      albumId: albumId,
      albumTitle: albumTitle,
      albumArtist: albumArtist,
      songs: albumSongs,
      librarySongs: songs,
      onQueueChanged: (_) {},
      selectedTabIndex: selectedTabIndex,
      onNavigateTab: selectTab,
      embeddedInHome: true,
      onClose: popDetail,
      onOpenNowPlaying: (s) => openNowPlaying(shellContext, s),
      onPlaySong: (s) async {
        final albumIndex = albumSongs.indexWhere((x) => x.id == s.id);
        if (albumIndex == -1) return;
        await playbackController.playFromQueue(albumSongs, initialIndex: albumIndex);
      },
      onShuffle: () async {
        if (albumSongs.isEmpty) return;
        final shuffled = List<SongModel>.from(albumSongs)..shuffle();
        await playbackController.playFromQueue(shuffled, initialIndex: 0);
      },
    );

    pushDetail(
      DetailRouteEntry(
        id: 'album_$targetKey',
        title: albumTitle,
        content: albumPage,
        contextualSearchFilter: SearchFilter.tracks,
        scopedSongs: albumSongs,
        scopeLabel: albumTitle,
      ),
    );
  }

  void openArtistPageFromSong(BuildContext context, SongModel song) {
    final name = (song.artist ?? '').trim().isEmpty
        ? 'Unknown Artist'
        : song.artist!.trim();
    openArtistPageByName(context, name);
  }

  void openArtistPageByName(BuildContext context, String artistName) {
    final normalizedArtist = artistName.trim();
    if (normalizedArtist.isEmpty) return;

    String norm(String? v) => (v ?? '').trim().toLowerCase();
    final target = norm(normalizedArtist);

    final artistSongs = songs
        .where((s) {
          final a = norm(s.artist);
          final aa = norm(albumArtistFor(s));
          return a == target || aa == target;
        })
        .toList(growable: false);

    if (artistSongs.isEmpty) return;

    // Group into albums by identity key (albumArtist + albumName) instead of
    // raw MediaStore albumId to prevent fragmentation from guest features.
    final Map<String, List<SongModel>> songsByAlbumKey = {};
    for (final s in artistSongs) {
      final key = albumIdentityKey(s);
      (songsByAlbumKey[key] ??= <SongModel>[]).add(s);
    }

    final albums = <ArtistAlbum>[];
    for (final entry in songsByAlbumKey.entries) {
      final songs = entry.value;
      songs.sort(compareDiscAndTrack);

      final title = (songs.first.album ?? '').trim().isEmpty
          ? 'Unknown Album'
          : songs.first.album!.trim();
      int year = 0;
      for (final s in songs) {
        final y = yearFromSong(s);
        if (y > 0 && (year == 0 || y < year)) year = y;
      }

      int totalMs = 0;
      for (final s in songs) {
        totalMs += (s.duration ?? 0);
      }

      // Use the first song's albumId as the representative for artwork lookups.
      final repAlbumId = songs.first.albumId ?? 0;

      albums.add(
        ArtistAlbum(
          albumId: repAlbumId,
          title: title,
          year: year,
          trackCount: songs.length,
          totalDurationMs: totalMs,
          representativeSong: songs.first,
        ),
      );
    }

    // Sort artist's albums chronologically by release year.
    albums.sort((a, b) {
      final ay = a.year == 0 ? 9999 : a.year;
      final by = b.year == 0 ? 9999 : b.year;
      final yc = ay.compareTo(by);
      if (yc != 0) return yc;
      final tc = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      if (tc != 0) return tc;
      return a.albumId.compareTo(b.albumId);
    });

    // Build album songs lookup by identity key for Play All.
    final albumKeyForAlbum = <int, String>{};
    for (final entry in songsByAlbumKey.entries) {
      final repId = entry.value.first.albumId ?? 0;
      albumKeyForAlbum[repId] = entry.key;
    }

    dismissModalOverlaysForShellNavigation(context);
    final shellContext = navigatorKey.currentContext ?? context;

    final artistPage = ArtistPage(
      player: playbackController.player,
      artistName: normalizedArtist,
      albums: albums,
      artistSongs: artistSongs,
      librarySongs: songs,
      onQueueChanged: (_) {},
      selectedTabIndex: selectedTabIndex,
      onNavigateTab: selectTab,
      embeddedInHome: true,
      onClose: popDetail,
      onOpenNowPlaying: (s) => openNowPlaying(shellContext, s),
      onOpenAlbum: (s) => openAlbumPageFromSong(shellContext, s),
      onPlayAll: albums.isEmpty
          ? null
          : () async {
              final queue = <SongModel>[];
              for (final a in albums) {
                final key = albumKeyForAlbum[a.albumId] ?? '';
                final list = songsByAlbumKey[key] ?? const <SongModel>[];
                final sorted = List<SongModel>.from(list);
                sorted.sort(compareDiscAndTrack);
                queue.addAll(sorted);
              }
              if (queue.isEmpty) return;
              await playbackController.playFromQueue(queue, initialIndex: 0);
            },
      onShuffleAll: artistSongs.isEmpty
          ? null
          : () async {
              final queue = List<SongModel>.from(artistSongs);
              queue.shuffle();
              await playbackController.playFromQueue(queue, initialIndex: 0);
            },
    );

    pushDetail(
      DetailRouteEntry(
        id: 'artist_$target',
        title: normalizedArtist,
        content: artistPage,
        contextualSearchFilter: SearchFilter.tracks,
        scopedSongs: artistSongs,
        scopeLabel: normalizedArtist,
      ),
    );
  }

  void openComposerPageByName(BuildContext context, String composerName) {
    final normalizedComposer = composerName.trim();
    if (normalizedComposer.isEmpty) return;

    String norm(String? v) => (v ?? '').trim().toLowerCase();
    final target = norm(normalizedComposer);

    final composerSongs = songs
        .where((s) {
          final c = norm(s.composer ?? (s.getMap['composer'] as String?));
          return c == target;
        })
        .toList(growable: false);

    if (composerSongs.isEmpty) return;

    final Map<String, List<SongModel>> songsByAlbumKey = {};
    for (final s in composerSongs) {
      final key = albumIdentityKey(s);
      (songsByAlbumKey[key] ??= <SongModel>[]).add(s);
    }

    final albums = <ArtistAlbum>[];
    for (final entry in songsByAlbumKey.entries) {
      final songs = entry.value;
      songs.sort(compareDiscAndTrack);

      final title = (songs.first.album ?? '').trim().isEmpty
          ? 'Unknown Album'
          : songs.first.album!.trim();
      int year = 0;
      for (final s in songs) {
        final y = yearFromSong(s);
        if (y > 0 && (year == 0 || y < year)) year = y;
      }

      int totalMs = 0;
      for (final s in songs) {
        totalMs += (s.duration ?? 0);
      }

      final repAlbumId = songs.first.albumId ?? 0;

      albums.add(
        ArtistAlbum(
          albumId: repAlbumId,
          title: title,
          year: year,
          trackCount: songs.length,
          totalDurationMs: totalMs,
          representativeSong: songs.first,
        ),
      );
    }

    albums.sort((a, b) {
      final ay = a.year == 0 ? 9999 : a.year;
      final by = b.year == 0 ? 9999 : b.year;
      final yc = ay.compareTo(by);
      if (yc != 0) return yc;
      final tc = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      if (tc != 0) return tc;
      return a.albumId.compareTo(b.albumId);
    });

    final albumKeyForAlbum = <int, String>{};
    for (final entry in songsByAlbumKey.entries) {
      final repId = entry.value.first.albumId ?? 0;
      albumKeyForAlbum[repId] = entry.key;
    }

    dismissModalOverlaysForShellNavigation(context);
    final shellContext = navigatorKey.currentContext ?? context;

    final artistPage = ArtistPage(
      player: playbackController.player,
      artistName: normalizedComposer,
      albums: albums,
      artistSongs: composerSongs,
      librarySongs: songs,
      onQueueChanged: (_) {},
      selectedTabIndex: selectedTabIndex,
      onNavigateTab: selectTab,
      embeddedInHome: true,
      onClose: popDetail,
      onOpenNowPlaying: (s) => openNowPlaying(shellContext, s),
      onOpenAlbum: (s) => openAlbumPageFromSong(shellContext, s),
      onPlayAll: albums.isEmpty
          ? null
          : () async {
              final queue = <SongModel>[];
              for (final a in albums) {
                final key = albumKeyForAlbum[a.albumId] ?? '';
                final list = songsByAlbumKey[key] ?? const <SongModel>[];
                final sorted = List<SongModel>.from(list);
                sorted.sort(compareDiscAndTrack);
                queue.addAll(sorted);
              }
              if (queue.isEmpty) return;
              await playbackController.playFromQueue(queue, initialIndex: 0);
            },
      onShuffleAll: composerSongs.isEmpty
          ? null
          : () async {
              final queue = List<SongModel>.from(composerSongs);
              queue.shuffle();
              await playbackController.playFromQueue(queue, initialIndex: 0);
            },
    );

    pushDetail(
      DetailRouteEntry(
        id: 'composer_$target',
        title: normalizedComposer,
        content: artistPage,
        contextualSearchFilter: SearchFilter.tracks,
        scopedSongs: composerSongs,
        scopeLabel: normalizedComposer,
      ),
    );
  }

  void openGenrePage(BuildContext context, GenreStat genre) {
    dismissModalOverlaysForShellNavigation(context);
    final shellContext = navigatorKey.currentContext ?? context;

    final genrePage = GenrePage(
      genre: genre,
      embeddedInHome: true,
      onClose: popDetail,
      onOpenNowPlaying: (s) => openNowPlaying(shellContext, s),
      onOpenAlbum: (s) => openAlbumPageFromSong(shellContext, s),
      onOpenArtist: (s) => openArtistPageFromSong(shellContext, s),
    );

    pushDetail(
      DetailRouteEntry(
        id: 'genre_${genre.name.toLowerCase()}',
        title: genre.name,
        content: genrePage,
        contextualSearchFilter: SearchFilter.genres,
      ),
    );
  }
}


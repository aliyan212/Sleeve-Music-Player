import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'album_page.dart';
import 'now_playing_page.dart';
import '../core/motion/app_motion.dart';
import '../data/models/album_stat.dart';
import '../dialogs/batch_tag_editor_dialog.dart';
import '../services/app_state_controller.dart';
import '../services/playback_controller.dart';
import '../ui/shared/bottom_bars_gutter.dart';
import '../ui/shared/fast_artwork_widget.dart';
import '../ui/shared/app_action_sheet.dart';
import '../ui/shared/sleeve_detail_scaffold.dart';
import '../utils/format_utils.dart';
import '../utils/palette_compute.dart';
import '../utils/song_sort_utils.dart';
import '../widgets/universal_song_tile.dart';

class ArtistPage extends StatefulWidget {
  final AudioPlayer player;
  final String artistName;
  final List<ArtistAlbum> albums;
  final List<SongModel> librarySongs;
  final List<SongModel>? artistSongs;
  final Function(List<SongModel>) onQueueChanged;
  final int selectedTabIndex;
  final ValueChanged<int> onNavigateTab;
  final bool embeddedInHome;
  final VoidCallback? onClose;
  final Function(SongModel) onOpenNowPlaying;
  final Function(SongModel) onOpenAlbum;
  final Future<void> Function()? onPlayAll;
  final Future<void> Function()? onShuffleAll;

  const ArtistPage({
    super.key,
    required this.player,
    required this.artistName,
    required this.albums,
    required this.librarySongs,
    this.artistSongs,
    required this.onQueueChanged,
    required this.selectedTabIndex,
    required this.onNavigateTab,
    this.embeddedInHome = false,
    this.onClose,
    required this.onOpenNowPlaying,
    required this.onOpenAlbum,
    required this.onPlayAll,
    this.onShuffleAll,
  });

  @override
  State<ArtistPage> createState() => _ArtistPageState();
}

class _ArtistPageState extends State<ArtistPage> {
  static final Map<int, ({Color primary, Color secondary, Color tertiary})>
      _paletteCache = {};
  static const int _paletteCacheMax = 32;

  late final ScrollController _scrollController;
  final ValueNotifier<bool> _isScrolledNotifier = ValueNotifier<bool>(false);
  Future<({Color primary, Color secondary, Color tertiary})?>? _paletteFuture;
  int? _paletteAlbumId;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _scrollController.addListener(_handleScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    _isScrolledNotifier.dispose();
    super.dispose();
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final scrolled = _scrollController.offset > 140;
    if (scrolled != _isScrolledNotifier.value) {
      _isScrolledNotifier.value = scrolled;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final repAlbumId =
        widget.albums.isNotEmpty ? widget.albums.first.albumId : 0;
    if (repAlbumId > 0 && !_paletteCache.containsKey(repAlbumId)) {
      if (AlbumPage.albumPaletteCache.containsKey(repAlbumId)) {
        _paletteCache[repAlbumId] = AlbumPage.albumPaletteCache[repAlbumId]!;
      } else {
        for (final s in _allArtistSongs()) {
          final seeded = NowPlayingPage.paletteCache[s.id];
          if (seeded != null) {
            _paletteCache[repAlbumId] = seeded;
            break;
          }
        }
      }
    }
    if (_paletteFuture == null || _paletteAlbumId != repAlbumId) {
      _paletteAlbumId = repAlbumId;
      _paletteFuture = _loadPalette(repAlbumId, isDark);
    }
  }

  Future<({Color primary, Color secondary, Color tertiary})?> _loadPalette(
    int albumId,
    bool isDark,
  ) async {
    if (albumId <= 0) return null;
    try {
      final cached = _paletteCache.remove(albumId);
      if (cached != null) {
        _paletteCache[albumId] = cached;
        return cached;
      }

      final bytes = await queryArtworkBytesCached(
        albumId,
        type: ArtworkType.ALBUM,
        size: 320,
      );
      if (bytes == null) return null;

      final result = await computePaletteFromBytes(bytes);
      final primaryColorInt = result['primary'] ?? 0xFF303030;
      final secondaryColorInt = result['secondary'] ?? primaryColorInt;
      final tertiaryColorInt = result['tertiary'] ?? secondaryColorInt;

      final primary = boostVibrance(
        Color(primaryColorInt),
        extraSaturation: 0.18,
        extraLightness: 0.04,
      );
      final secondary = boostVibrance(
        Color(secondaryColorInt),
        extraSaturation: 0.14,
        extraLightness: -0.02,
      );
      final tertiary = boostVibrance(
        Color(tertiaryColorInt),
        extraSaturation: 0.14,
        extraLightness: 0.02,
      );

      final value = (
        primary: primary,
        secondary: secondary,
        tertiary: tertiary,
      );
      _paletteCache.remove(albumId);
      _paletteCache[albumId] = value;
      while (_paletteCache.length > _paletteCacheMax) {
        _paletteCache.remove(_paletteCache.keys.first);
      }
      return value;
    } catch (_) {
      return null;
    }
  }

  List<ArtistAlbum> _albumsForSongs(List<SongModel> songs) {
    if (songs.isEmpty) return widget.albums;
    final Map<String, List<SongModel>> songsByAlbumKey = {};
    for (final s in songs) {
      final key = albumIdentityKey(s);
      (songsByAlbumKey[key] ??= <SongModel>[]).add(s);
    }
    final albums = <ArtistAlbum>[];
    for (final entry in songsByAlbumKey.entries) {
      final albumSongs = entry.value;
      albumSongs.sort(compareDiscAndTrack);
      final title = (albumSongs.first.album ?? '').trim().isEmpty
          ? 'Unknown Album'
          : albumSongs.first.album!.trim();
      int year = 0;
      for (final s in albumSongs) {
        final y = yearFromSong(s);
        if (y > 0 && (year == 0 || y < year)) year = y;
      }
      int totalMs = 0;
      for (final s in albumSongs) {
        totalMs += (s.duration ?? 0);
      }
      albums.add(
        ArtistAlbum(
          albumId: albumSongs.first.albumId ?? 0,
          title: title,
          year: year,
          trackCount: albumSongs.length,
          totalDurationMs: totalMs,
          representativeSong: albumSongs.first,
        ),
      );
    }
    albums.sort((a, b) {
      final ay = a.year == 0 ? 9999 : a.year;
      final by = b.year == 0 ? 9999 : b.year;
      final yc = ay.compareTo(by);
      if (yc != 0) return yc;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return albums;
  }

  List<SongModel> _songsForAlbum(ArtistAlbum a) {
    final targetKey = albumIdentityKey(a.representativeSong);
    final songs = AppStateController.instance.songs.isNotEmpty
        ? AppStateController.instance.songs
        : widget.librarySongs;
    final list = songs
        .where((s) => albumIdentityKey(s) == targetKey)
        .toList();
    list.sort(compareDiscAndTrack);
    return list;
  }

  List<SongModel> _allArtistSongs() {
    final songs = AppStateController.instance.songs.isNotEmpty
        ? AppStateController.instance.songs
        : widget.librarySongs;
    final norm = widget.artistName.toLowerCase().trim();
    return songs.where((s) {
      final a = (s.artist ?? '').toLowerCase().trim();
      final aa = albumArtistFor(s).toLowerCase().trim();
      return a == norm || aa == norm;
    }).toList();
  }

  void _showAlbumOptionsModal(BuildContext context, ArtistAlbum album) {
    final cs = Theme.of(context).colorScheme;
    final albumSongs = _songsForAlbum(album);

    final headerThumbnail = ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: FastArtworkWidget(
        id: album.albumId,
        type: ArtworkType.ALBUM,
        width: 48,
        height: 48,
        nullArtworkWidget: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            Icons.album_rounded,
            color: cs.onSurfaceVariant,
          ),
        ),
      ),
    );

    final headerSubtitle =
        '${widget.artistName} • ${album.year > 0 ? '${album.year} • ' : ''}${album.trackCount} tracks';

    showAppActionSheet<void>(
      context: context,
      headerThumbnail: headerThumbnail,
      headerTitle: album.title,
      headerSubtitle: headerSubtitle,
      items: [
        AppActionItem(
          icon: Icons.album_rounded,
          title: 'Open Album',
          subtitle: 'View all tracks in this album',
          onTap: () => widget.onOpenAlbum(album.representativeSong),
        ),
        AppActionItem(
          icon: Icons.play_arrow_rounded,
          title: 'Play Album',
          subtitle: 'Start playback from track 1',
          onTap: () async {
            if (albumSongs.isNotEmpty) {
              await playbackController.playFromQueue(albumSongs, initialIndex: 0);
            }
          },
        ),
        AppActionItem(
          icon: Icons.playlist_add_rounded,
          title: 'Play next',
          subtitle: 'Insert album tracks after current song',
          onTap: () async {
            if (albumSongs.isNotEmpty) {
              await playbackController.insertAllInQueue(albumSongs);
            }
          },
        ),
        AppActionItem(
          icon: Icons.queue_music_rounded,
          title: 'Add to queue',
          subtitle: 'Append album tracks to queue end',
          onTap: () async {
            if (albumSongs.isNotEmpty) {
              await playbackController.addAllToQueueEnd(albumSongs);
            }
          },
        ),
        AppActionItem(
          icon: Icons.shuffle_rounded,
          title: 'Shuffle Album',
          subtitle: 'Shuffle and play tracks in this album',
          onTap: () async {
            if (albumSongs.isNotEmpty) {
              final shuffled = List<SongModel>.from(albumSongs)..shuffle();
              await playbackController.playFromQueue(shuffled, initialIndex: 0);
            }
          },
        ),
        AppActionItem(
          icon: Icons.tune_rounded,
          title: 'Edit Album Tags',
          subtitle: 'Batch edit tags across all album tracks',
          onTap: () async {
            if (albumSongs.isEmpty) return;
            final appState = AppStateController.instance;
            await showDialog<void>(
              context: context,
              builder: (ctx) => BatchTagEditorDialog(
                songs: albumSongs,
                onSaved: () {},
                onSongsUpdated: (updatedSongs) {
                  appState.updateSongsMetadataInPlace(updatedSongs);
                },
                runWithPlaybackSuspended: (action) =>
                    appState.runWithPlaybackSuspendedForBatchTagWrite(
                  action,
                  targetFilePaths:
                      albumSongs.map((s) => s.data).toSet(),
                  itemCount: albumSongs.length,
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Future<void> _openBatchEdit(
    BuildContext context,
    List<SongModel> songs,
  ) async {
    if (songs.isEmpty) return;
    HapticFeedback.selectionClick();
    final appState = AppStateController.instance;
    await showDialog<void>(
      context: context,
      builder: (ctx) => BatchTagEditorDialog(
        songs: songs,
        onSaved: () {},
        onSongsUpdated: (updatedSongs) {
          appState.updateSongsMetadataInPlace(updatedSongs);
        },
        runWithPlaybackSuspended: (action) =>
            appState.runWithPlaybackSuspendedForBatchTagWrite(
          action,
          targetFilePaths: songs.map((s) => s.data).toSet(),
          itemCount: songs.length,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppStateController.instance,
      builder: (context, _) {
        final allSongs = _allArtistSongs();
        final currentAlbums = _albumsForSongs(allSongs);

        final cs = Theme.of(context).colorScheme;
        final isDark = Theme.of(context).brightness == Brightness.dark;

        final totalTracks = currentAlbums.fold<int>(
            0, (sum, a) => sum + a.trackCount);
        final totalMs = currentAlbums.fold<int>(
            0, (sum, a) => sum + a.totalDurationMs);

        final paletteAlbumId =
            currentAlbums.isNotEmpty ? currentAlbums.first.albumId : 0;

        final content = Material(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: FutureBuilder<
              ({Color primary, Color secondary, Color tertiary})?>(
            future: _paletteFuture,
            initialData: _paletteCache[paletteAlbumId],
            builder: (context, snap) {
            final p = snap.data;
        return Stack(
          children: [
            Positioned.fill(
              child: SleeveDetailBackdrop(
                primaryColor: p?.primary,
                secondaryColor: p?.secondary,
                tertiaryColor: p?.tertiary,
              ),
            ),
            StreamBuilder<int?>(
              stream: widget.player.currentIndexStream,
              builder: (context, indexSnap) {
                return StreamBuilder<bool>(
                  stream: widget.player.playingStream,
                  builder: (context, playSnap) {
                    final currentSongId =
                        playbackController.currentSongId;
                    final isAudioPlaying =
                        playSnap.data ?? widget.player.playing;

                    void showArtistMoreSheet() {
                      showAppActionSheet<void>(
                        context: context,
                        headerTitle: widget.artistName,
                        headerSubtitle:
                            '${currentAlbums.length} ${currentAlbums.length == 1 ? 'album' : 'albums'} • $totalTracks tracks',
                        items: [
                          if (allSongs.isNotEmpty)
                            AppActionItem(
                              icon: Icons.playlist_play_rounded,
                              title: 'Play Next',
                              subtitle: 'Insert all tracks after current song',
                              onTap: () =>
                                  playbackController.insertAllInQueue(allSongs),
                            ),
                          if (allSongs.isNotEmpty)
                            AppActionItem(
                              icon: Icons.queue_music_rounded,
                              title: 'Add to Queue',
                              subtitle: 'Append all tracks to queue end',
                              onTap: () =>
                                  playbackController.addAllToQueueEnd(allSongs),
                            ),
                          if (allSongs.isNotEmpty)
                            AppActionItem(
                              icon: Icons.tune_rounded,
                              title: 'Edit Artist Tags',
                              subtitle: 'Batch edit metadata across all tracks',
                              onTap: () => _openBatchEdit(context, allSongs),
                            ),
                        ],
                      );
                    }

                    return CustomScrollView(
                      key: PageStorageKey<String>('artist_${widget.artistName}'),
                      controller: _scrollController,
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SleeveDetailAppBar(
                          title: widget.artistName,
                          isScrolled: _isScrolledNotifier,
                          palettePrimary: p?.primary,
                          showBackButton: widget.embeddedInHome ||
                              Navigator.of(context).canPop(),
                          onBack: widget.onClose ??
                              () => Navigator.of(context).maybePop(),
                          onPlay: widget.onPlayAll,
                          onShuffle: widget.onShuffleAll,
                          onMorePressed:
                              allSongs.isEmpty ? null : showArtistMoreSheet,
                          moreTooltip: 'Artist options',
                        ),
                        SliverToBoxAdapter(
                          child: SleeveDetailHeader(
                            artwork: FastArtworkWidget(
                              id: paletteAlbumId,
                              type: ArtworkType.ALBUM,
                              width: 148,
                              height: 148,
                              size: kFullArtworkSize,
                              quality: 90,
                              artworkFit: BoxFit.cover,
                              nullArtworkWidget: Container(
                                width: 148,
                                height: 148,
                                color: cs.surfaceContainerHighest,
                                child: Icon(
                                  Icons.person_rounded,
                                  color: cs.onSurfaceVariant,
                                  size: 56,
                                ),
                              ),
                            ),
                            artworkSize: 148,
                            circularArtwork: true,
                            shadowColor: p?.primary,
                            title: widget.artistName,
                            metaText:
                                '${currentAlbums.length} ${currentAlbums.length == 1 ? 'album' : 'albums'} • $totalTracks tracks • ${formatPlaylistDuration(totalMs)}',
                            playLabel: 'Play All',
                            onPlay: widget.onPlayAll,
                            onShuffle: widget.onShuffleAll,
                            onMore:
                                allSongs.isEmpty ? null : showArtistMoreSheet,
                            moreTooltip: 'Artist options',
                          ),
                        ),
                        if (currentAlbums.isNotEmpty)
                          const SliverToBoxAdapter(
                            child: SleeveSectionHeader(
                              title: 'Albums',
                              icon: Icons.album_rounded,
                            ),
                          ),
                        SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (context, i) {
                              final a = currentAlbums[i];
                              final yearText =
                                  a.year > 0 ? a.year.toString() : '–';
                              final meta =
                                  '$yearText • ${a.trackCount} ${a.trackCount == 1 ? 'track' : 'tracks'}';

                              final isThisAlbumPlaying = currentSongId !=
                                      null &&
                                  (AppStateController.instance.songs.isNotEmpty
                                          ? AppStateController.instance.songs
                                          : widget.librarySongs)
                                      .any((s) =>
                                          s.id == currentSongId &&
                                          albumIdentityKey(s) ==
                                              albumIdentityKey(
                                                  a.representativeSong));

                              return Builder(
                                builder: (cardContext) => UniversalSongTile(
                                  artworkId: a.albumId,
                                  artworkType: ArtworkType.ALBUM,
                                  artworkSize: 54,
                                  artworkBorderRadius:
                                      BorderRadius.circular(12),
                                  fallbackIcon: Icons.album_rounded,
                                  title: a.title,
                                  subtitle: meta,
                                  showMetaDuration: false,
                                  isCurrent: isThisAlbumPlaying,
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (isThisAlbumPlaying) ...[
                                        Icon(
                                          isAudioPlaying
                                              ? Icons.graphic_eq_rounded
                                              : Icons.pause_rounded,
                                          color: cs.primary,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      Text(
                                        formatPlaylistDuration(a.totalDurationMs),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: isThisAlbumPlaying
                                                  ? cs.primary
                                                  : cs.onSurfaceVariant,
                                              fontWeight: isThisAlbumPlaying
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures()
                                              ],
                                            ),
                                      ),
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        color: cs.onSurfaceVariant
                                            .withValues(alpha: 0.5),
                                        size: 18,
                                      ),
                                    ],
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 3.5,
                                  ),
                                  backgroundColor: isThisAlbumPlaying
                                      ? cs.primaryContainer.withValues(
                                          alpha: isDark ? 0.32 : 0.45)
                                      : Colors.transparent,
                                  borderColor: Colors.transparent,
                                  borderRadius: BorderRadius.circular(16),
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    AppMotion.captureDetailOrigin(
                                      cardContext,
                                      borderRadius: 16.0,
                                    );
                                    widget.onOpenAlbum(a.representativeSong);
                                  },
                                  onLongPress: () {
                                    HapticFeedback.mediumImpact();
                                    _showAlbumOptionsModal(context, a);
                                  },
                                ),
                              );
                            },
                            childCount: currentAlbums.length,
                          ),
                        ),
                        buildBottomBarsGutter(context),
                      ],
                    );
                  },
                );
              },
            ),
          ],
        );
      },
    ),
  );

    if (widget.embeddedInHome) return content;

    return Scaffold(
      extendBody: true,
      bottomNavigationBar: StreamBuilder<int?>(
        stream: widget.player.currentIndexStream,
        builder: (context, snapshot) {
          return buildDetailBottomBars(
            context: context,
            player: widget.player,
            songs: AppStateController.instance.songs,
            currentIndex: snapshot.data ?? widget.player.currentIndex,
            onQueueChanged: widget.onQueueChanged,
            onOpenNowPlaying: widget.onOpenNowPlaying,
            selectedTabIndex: widget.selectedTabIndex,
            onNavigateTab: widget.onNavigateTab,
          );
        },
      ),
      body: content,
    );
      },
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart';
import '../core/motion/app_motion.dart';
import '../data/models/album_stat.dart';
import '../data/models/genre_stat.dart';
import '../services/app_state_controller.dart';
import '../services/playback_controller.dart';
import '../ui/shared/app_action_sheet.dart';
import '../ui/shared/bottom_bars_gutter.dart';
import '../ui/shared/fast_artwork_widget.dart';
import '../ui/shared/floating_bottom_dock.dart';
import '../ui/shared/sleeve_detail_scaffold.dart';
import '../utils/format_utils.dart';
import '../utils/palette_compute.dart';
import '../utils/song_sort_utils.dart';
import '../widgets/genre_collage_artwork.dart';
import '../widgets/universal_song_tile.dart';

class GenrePage extends StatefulWidget {
  final GenreStat genre;
  final bool embeddedInHome;
  final VoidCallback? onClose;
  final Function(SongModel) onOpenNowPlaying;
  final Function(SongModel) onOpenAlbum;
  final Function(SongModel)? onOpenArtist;

  const GenrePage({
    super.key,
    required this.genre,
    this.embeddedInHome = false,
    this.onClose,
    required this.onOpenNowPlaying,
    required this.onOpenAlbum,
    this.onOpenArtist,
  });

  @override
  State<GenrePage> createState() => _GenrePageState();
}

class _GenrePageState extends State<GenrePage> {
  ({Color primary, Color secondary, Color tertiary})? _palette;
  final Set<int> _selectedSongIds = <int>{};
  bool _isSelectionMode = false;
  late final ScrollController _scrollController;
  final ValueNotifier<bool> _isScrolledNotifier = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController()..addListener(_handleScroll);
    _extractPalette();
  }

  @override
  void dispose() {
    if (widget.embeddedInHome &&
        AppStateController.instance.detailSelectionDock.value != null) {
      AppStateController.instance.detailSelectionDock.value = null;
    }
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    _isScrolledNotifier.dispose();
    super.dispose();
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final scrolled = _scrollController.offset > 150;
    if (scrolled != _isScrolledNotifier.value) {
      _isScrolledNotifier.value = scrolled;
    }
  }

  Future<void> _extractPalette() async {
    final rep = widget.genre.representativeSong;
    if (rep == null) return;
    final albumId = rep.albumId ?? rep.id;
    final bytes = await queryArtworkBytesCached(
      albumId,
      type: ArtworkType.ALBUM,
      size: kThumbArtworkSize,
    );
    if (bytes == null || !mounted) return;
    final palette = await computePaletteFromBytes(bytes);
    final pInt = palette['primary'];
    if (pInt != null && mounted) {
      final sInt = palette['secondary'] ?? pInt;
      final tInt = palette['tertiary'] ?? sInt;
      setState(() {
        _palette = (
          primary: boostVibrance(Color(pInt), extraSaturation: 0.2, extraLightness: 0.04),
          secondary: boostVibrance(Color(sInt), extraSaturation: 0.14, extraLightness: -0.02),
          tertiary: boostVibrance(Color(tInt), extraSaturation: 0.14, extraLightness: 0.02),
        );
      });
    }
  }

  List<SongModel> _getGenreSongs(AppStateController appState) {
    final target = widget.genre.name.toLowerCase();
    return appState.songs.where((s) {
      final raw = s.genre?.trim();
      if (raw == null || raw.isEmpty) {
        return target == 'unknown genre';
      }
      final parts = raw
          .split(RegExp(r'[/;]'))
          .map((e) => e.trim().toLowerCase())
          .where((e) => e.isNotEmpty);
      return parts.contains(target);
    }).toList(growable: false);
  }

  List<ArtistAlbum> _getGenreAlbums(List<SongModel> songs) {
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
      final comp = b.trackCount.compareTo(a.trackCount);
      if (comp != 0) return comp;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });

    return albums;
  }

  void _toggleSelectSong(SongModel song) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedSongIds.contains(song.id)) {
        _selectedSongIds.remove(song.id);
        if (_selectedSongIds.isEmpty) _isSelectionMode = false;
      } else {
        _selectedSongIds.add(song.id);
        _isSelectionMode = true;
      }
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _isSelectionMode = false;
      _selectedSongIds.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final appState = AppStateController.instance;
    final genreSongs = _getGenreSongs(appState);
    final albums = _getGenreAlbums(genreSongs);

    Future<void> playAll() async {
      if (genreSongs.isEmpty) return;
      await playbackController.playFromQueue(genreSongs, initialIndex: 0);
    }

    Future<void> shuffleAll() async {
      if (genreSongs.isEmpty) return;
      final shuffled = List<SongModel>.from(genreSongs)..shuffle();
      await playbackController.playFromQueue(shuffled, initialIndex: 0);
    }

    void showGenreMoreSheet() {
      showAppActionSheet<void>(
        context: context,
        headerTitle: widget.genre.name,
        headerSubtitle: '${genreSongs.length} tracks • ${albums.length} albums',
        items: [
          AppActionItem(
            icon: Icons.playlist_play_rounded,
            title: 'Play Next',
            subtitle: 'Insert genre tracks after current song',
            onTap: () {
              if (genreSongs.isNotEmpty) {
                playbackController.insertAllInQueue(genreSongs);
              }
            },
          ),
          AppActionItem(
            icon: Icons.queue_music_rounded,
            title: 'Add to Queue',
            subtitle: 'Append genre tracks to queue end',
            onTap: () {
              if (genreSongs.isNotEmpty) {
                playbackController.addAllToQueueEnd(genreSongs);
              }
            },
          ),
          AppActionItem(
            icon: Icons.checklist_rounded,
            title: 'Select Tracks',
            subtitle: 'Choose tracks to queue or add to playlist',
            onTap: () {
              if (genreSongs.isNotEmpty) {
                setState(() => _isSelectionMode = true);
              }
            },
          ),
        ],
      );
    }

    final metaText =
        '${genreSongs.length} ${genreSongs.length == 1 ? 'track' : 'tracks'}'
        ' • ${albums.length} ${albums.length == 1 ? 'album' : 'albums'}'
        ' • ${formatPlaylistDuration(widget.genre.totalDurationMs)}';

    final body = Material(
      color: theme.scaffoldBackgroundColor,
      child: Stack(
        children: [
          Positioned.fill(
            child: SleeveDetailBackdrop(
              primaryColor: _palette?.primary,
              secondaryColor: _palette?.secondary,
              tertiaryColor: _palette?.tertiary,
            ),
          ),
          StreamBuilder<int?>(
            stream: playbackController.player.currentIndexStream,
            builder: (context, _) {
              return StreamBuilder<bool>(
                stream: playbackController.player.playingStream,
                builder: (context, _) {
                  final currentSongId = playbackController.currentSongId;
                  final isAudioPlaying = playbackController.player.playing;

                  return CustomScrollView(
                    controller: _scrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SleeveDetailAppBar(
                        title: widget.genre.name,
                        isScrolled: _isScrolledNotifier,
                        palettePrimary: _palette?.primary,
                        showBackButton:
                            widget.embeddedInHome || Navigator.of(context).canPop(),
                        onBack: () {
                          if (_isSelectionMode) {
                            _exitSelectionMode();
                          } else if (widget.onClose != null) {
                            widget.onClose!();
                          } else {
                            Navigator.of(context).maybePop();
                          }
                        },
                        titleOverride: _isSelectionMode
                            ? Text(
                                '${_selectedSongIds.length} selected',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              )
                            : null,
                        onPlay: (_isSelectionMode || genreSongs.isEmpty)
                            ? null
                            : playAll,
                        onShuffle: (_isSelectionMode || genreSongs.isEmpty)
                            ? null
                            : shuffleAll,
                        onMorePressed: _isSelectionMode ? null : showGenreMoreSheet,
                        moreTooltip: 'Genre options',
                        extraActions: _isSelectionMode
                            ? [
                                TextButton(
                                  onPressed: () {
                                    setState(() {
                                      if (_selectedSongIds.length == genreSongs.length) {
                                        _selectedSongIds.clear();
                                      } else {
                                        _selectedSongIds.addAll(
                                          genreSongs.map((s) => s.id),
                                        );
                                      }
                                    });
                                  },
                                  child: Text(
                                    _selectedSongIds.length == genreSongs.length
                                        ? 'None'
                                        : 'All',
                                  ),
                                ),
                              ]
                            : null,
                      ),
                      SliverToBoxAdapter(
                        child: SleeveDetailHeader(
                          artwork: GenreCollageArtwork(
                            genre: widget.genre,
                            size: 164,
                            borderRadius: 22,
                          ),
                          artworkSize: 164,
                          shadowColor: _palette?.primary ?? cs.primary,
                          title: widget.genre.name,
                          metaText: metaText,
                          playLabel: 'Play All',
                          onPlay: genreSongs.isEmpty ? null : playAll,
                          onShuffle: genreSongs.isEmpty ? null : shuffleAll,
                          onMore: genreSongs.isEmpty ? null : showGenreMoreSheet,
                          moreTooltip: 'Genre options',
                        ),
                      ),
                      if (albums.length > 1) ...[
                        SliverToBoxAdapter(
                          child: SleeveSectionHeader(
                            title: 'Albums (${albums.length})',
                            icon: Icons.album_rounded,
                          ),
                        ),
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height: 192,
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              itemCount: albums.length,
                              itemBuilder: (context, index) {
                                final album = albums[index];
                                return Builder(
                                  builder: (cardContext) => GestureDetector(
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      AppMotion.captureDetailOrigin(
                                        cardContext,
                                        borderRadius: 16.0,
                                      );
                                      widget.onOpenAlbum(album.representativeSong);
                                    },
                                    child: Container(
                                      width: 136,
                                      margin: const EdgeInsets.symmetric(horizontal: 6),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(16),
                                            child: FastArtworkWidget(
                                              id: album.albumId,
                                              type: ArtworkType.ALBUM,
                                              size: kThumbArtworkSize,
                                              animateTransition: false,
                                              width: 136,
                                              height: 136,
                                              nullArtworkWidget: Container(
                                              width: 136,
                                              height: 136,
                                              color: cs.surfaceContainerHighest,
                                              child: Icon(
                                                Icons.album_rounded,
                                                size: 46,
                                                color: cs.onSurfaceVariant,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          album.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13,
                                          ),
                                        ),
                                        Text(
                                          '${album.trackCount} tracks',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: cs.onSurfaceVariant,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                      const SliverToBoxAdapter(
                        child: SleeveSectionHeader(
                          title: 'Tracks',
                          icon: Icons.music_note_rounded,
                        ),
                      ),
                      SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final song = genreSongs[index];
                            final isSelected = _selectedSongIds.contains(song.id);
                            final isCurrent = currentSongId == song.id;
                            final isPlaying = isCurrent && isAudioPlaying;

                            return UniversalSongTile(
                              key: ValueKey('genre_song_${song.id}'),
                              song: song,
                              isCurrent: isCurrent,
                              isPlaying: isPlaying,
                              isSelectionMode: _isSelectionMode,
                              isSelected: isSelected,
                              margin: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 3,
                              ),
                              onTap: () {
                                if (_isSelectionMode) {
                                  _toggleSelectSong(song);
                                  return;
                                }
                                HapticFeedback.selectionClick();
                                playbackController.playFromQueue(
                                  genreSongs,
                                  initialIndex: index,
                                );
                              },
                              onLongPress: () => _toggleSelectSong(song),
                            );
                          },
                          childCount: genreSongs.length,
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
      ),
    );

    Widget buildSelectionDock() {
      return SelectionActionDock(
        onCancel: _exitSelectionMode,
        actions: [
          SelectionDockAction(
            icon: Icons.playlist_play_rounded,
            label: 'Next',
            onPressed: _selectedSongIds.isEmpty
                ? null
                : () {
                    final selected = genreSongs
                        .where((s) => _selectedSongIds.contains(s.id))
                        .toList(growable: false);
                    playbackController.insertAllInQueue(selected);
                    _exitSelectionMode();
                  },
          ),
          SelectionDockAction(
            icon: Icons.queue_music_rounded,
            label: 'Queue',
            onPressed: _selectedSongIds.isEmpty
                ? null
                : () {
                    final selected = genreSongs
                        .where((s) => _selectedSongIds.contains(s.id))
                        .toList(growable: false);
                    playbackController.addAllToQueueEnd(selected);
                    _exitSelectionMode();
                  },
          ),
          SelectionDockAction(
            icon: Icons.playlist_add_rounded,
            label: 'Playlist',
            onPressed: _selectedSongIds.isEmpty
                ? null
                : () async {
                    final ids = _selectedSongIds.toList(growable: false);
                    final ok = await appState.addSongsToPlaylistFlow(
                      context,
                      ids,
                    );
                    if (ok) _exitSelectionMode();
                  },
          ),
        ],
      );
    }

    if (widget.embeddedInHome) {
      final desiredDock = _isSelectionMode ? buildSelectionDock() : null;
      if (desiredDock != null || appState.detailSelectionDock.value != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          appState.detailSelectionDock.value = desiredDock;
        });
      }
      return PopScope(
        canPop: !_isSelectionMode,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _isSelectionMode) _exitSelectionMode();
        },
        child: body,
      );
    }

    return PopScope(
      canPop: !_isSelectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isSelectionMode) _exitSelectionMode();
      },
      child: Scaffold(
        extendBody: true,
        backgroundColor: theme.scaffoldBackgroundColor,
        bottomNavigationBar: _isSelectionMode
            ? buildSelectionDock()
            : buildDetailBottomBars(
                context: context,
                player: playbackController.player,
                songs: appState.songs,
                currentIndex: playbackController.currentIndex,
                onQueueChanged: (_) {},
                onOpenNowPlaying: widget.onOpenNowPlaying,
                selectedTabIndex: appState.selectedTabIndex,
                onNavigateTab: appState.selectTab,
              ),
        body: body,
      ),
    );
  }
}

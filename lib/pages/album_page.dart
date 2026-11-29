import 'dart:async';
import 'dart:collection';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:just_audio/just_audio.dart';
import 'now_playing_page.dart';
import '../utils/palette_compute.dart';
import '../ui/shared/fast_artwork_widget.dart';
import '../utils/format_utils.dart';
import '../dialogs/batch_tag_editor_dialog.dart';
import '../services/app_state_controller.dart';
import '../utils/song_sort_utils.dart';
import '../services/playback_controller.dart';
import '../ui/shared/app_action_sheet.dart';
import '../ui/shared/bottom_bars_gutter.dart';
import '../ui/shared/sleeve_detail_scaffold.dart';
import '../utils/album_art_policy.dart';
import '../widgets/universal_song_tile.dart';

class AlbumPage extends StatefulWidget {
  final AudioPlayer player;
  final int albumId;
  final String albumTitle;
  final String albumArtist;
  final List<SongModel> songs;
  final List<SongModel> librarySongs;
  final Function(List<SongModel>) onQueueChanged;
  final int selectedTabIndex;
  final ValueChanged<int> onNavigateTab;
  final bool embeddedInHome;
  final VoidCallback? onClose;
  final Function(SongModel) onOpenNowPlaying;
  final Future<void> Function(SongModel song) onPlaySong;
  final Future<void> Function()? onShuffle;

  static final LinkedHashMap<int, ({Color primary, Color secondary, Color tertiary})>
  albumPaletteCache =
      LinkedHashMap<int, ({Color primary, Color secondary, Color tertiary})>();
  static const int _albumPaletteCacheMax = 30;

  const AlbumPage({
    super.key,
    required this.player,
    required this.albumId,
    required this.albumTitle,
    required this.albumArtist,
    required this.songs,
    required this.librarySongs,
    required this.onQueueChanged,
    required this.selectedTabIndex,
    required this.onNavigateTab,
    this.embeddedInHome = false,
    this.onClose,
    required this.onOpenNowPlaying,
    required this.onPlaySong,
    this.onShuffle,
  });

  @override
  State<AlbumPage> createState() => _AlbumPageState();

  static int _normalizedTrackNo(int raw) {
    if (raw <= 0) return 0;
    if (raw >= 1000) {
      final mod = raw % 1000;
      return mod == 0 ? raw : mod;
    }
    return raw;
  }

  static String _formatAlbumDuration(int totalMs) {
    final d = Duration(milliseconds: totalMs);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    if (h > 0) {
      return '$h hr ${m > 0 ? '$m min' : ''}';
    }
    return '$m min';
  }

  static Future<({Color primary, Color secondary, Color tertiary})?> _loadAlbumPalette(
    int albumId,
    bool isDark,
  ) async {
    try {
      final cached = albumPaletteCache.remove(albumId);
      if (cached != null) {
        albumPaletteCache[albumId] = cached;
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
      albumPaletteCache.remove(albumId);
      albumPaletteCache[albumId] = value;
      while (albumPaletteCache.length > _albumPaletteCacheMax) {
        albumPaletteCache.remove(albumPaletteCache.keys.first);
      }
      return value;
    } catch (_) {
      return null;
    }
  }

  int _totalDurationMs(List<SongModel> trackList) {
    int sum = 0;
    for (final s in trackList) {
      sum += (s.duration ?? 0);
    }
    return sum;
  }

  Widget _buildContent(
    BuildContext context,
    Future<({Color primary, Color secondary, Color tertiary})?> paletteFuture, {
    required List<SongModel> currentSongs,
    required String currentTitle,
    required String currentArtist,
    required ValueChanged<List<SongModel>> onBatchUpdated,
    required ScrollController scrollController,
    required ValueNotifier<bool> isScrolledNotifier,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final totalMs = _totalDurationMs(currentSongs);
    final albumYear = computeAlbumYearFromYears(currentSongs.map(yearFromSong));

    final metaParts = <String>[];
    if (albumYear > 0) metaParts.add('$albumYear');
    metaParts.add('${currentSongs.length} ${currentSongs.length == 1 ? 'track' : 'tracks'}');
    if (totalMs > 0) metaParts.add(_formatAlbumDuration(totalMs));
    final metaText = metaParts.join(' • ');

    final hasMultipleDiscs = currentSongs.map(discFromSong).toSet().length > 1;

    Future<void> playAlbum() async {
      if (currentSongs.isEmpty) return;
      await playbackController.playFromQueue(currentSongs, initialIndex: 0);
    }

    Future<void> shuffleAlbum() async {
      if (currentSongs.isEmpty) return;
      final shuffled = List<SongModel>.from(currentSongs)..shuffle();
      await playbackController.playFromQueue(shuffled, initialIndex: 0);
    }

    void showAlbumMoreSheet() {
      final appState = AppStateController.instance;
      showAppActionSheet<void>(
        context: context,
        headerTitle: currentTitle,
        headerSubtitle: '$currentArtist • $metaText',
        items: [
          AppActionItem(
            icon: Icons.playlist_play_rounded,
            title: 'Play Next',
            subtitle: 'Insert album tracks after current song',
            onTap: () {
              if (currentSongs.isNotEmpty) {
                playbackController.insertAllInQueue(currentSongs);
              }
            },
          ),
          AppActionItem(
            icon: Icons.queue_music_rounded,
            title: 'Add to Queue',
            subtitle: 'Append album tracks to queue end',
            onTap: () {
              if (currentSongs.isNotEmpty) {
                playbackController.addAllToQueueEnd(currentSongs);
              }
            },
          ),
          AppActionItem(
            icon: Icons.playlist_add_rounded,
            title: 'Add Album to Playlist',
            subtitle: 'Save all tracks into a playlist',
            onTap: () {
              if (currentSongs.isNotEmpty) {
                appState.addSongsToPlaylistFlow(
                  context,
                  currentSongs.map((s) => s.id).toList(growable: false),
                );
              }
            },
          ),
          AppActionItem(
            icon: Icons.person_rounded,
            title: 'Go to Artist',
            subtitle: currentArtist,
            onTap: () {
              if (currentSongs.isNotEmpty) {
                appState.openArtistPageFromSong(context, currentSongs.first);
              }
            },
          ),
          AppActionItem(
            icon: Icons.tune_rounded,
            title: 'Edit Album Tags',
            subtitle: 'Batch edit metadata & cover art for all tracks',
            onTap: () async {
              final currentAlbumSongs = List<SongModel>.from(currentSongs);
              if (currentAlbumSongs.isEmpty) return;
              await showDialog<void>(
                context: context,
                builder: (ctx) => BatchTagEditorDialog(
                  songs: currentAlbumSongs,
                  onSaved: () {},
                  onSongsUpdated: (updatedSongs) {
                    appState.updateSongsMetadataInPlace(updatedSongs);
                    onBatchUpdated(updatedSongs);
                  },
                  runWithPlaybackSuspended: (action) =>
                      appState.runWithPlaybackSuspendedForBatchTagWrite(
                        action,
                        targetFilePaths:
                            currentAlbumSongs.map((s) => s.data).toSet(),
                        itemCount: currentAlbumSongs.length,
                      ),
                ),
              );
            },
          ),
        ],
      );
    }

    final content = Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: FutureBuilder<({Color primary, Color secondary, Color tertiary})?>(
        future: paletteFuture,
        initialData: AlbumPage.albumPaletteCache[albumId],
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
                stream: player.currentIndexStream,
                builder: (context, indexSnap) {
                  return StreamBuilder<bool>(
                    stream: player.playingStream,
                    builder: (context, playSnap) {
                      final currentSongId = playbackController.currentSongId;
                      final isAudioPlaying = playSnap.data ?? player.playing;

                      final trackListWidgets = <Widget>[];
                      int currentDisc = -1;

                      for (int i = 0; i < currentSongs.length; i++) {
                        final song = currentSongs[i];
                        final disc = discFromSong(song);

                        if (hasMultipleDiscs && disc != currentDisc) {
                          currentDisc = disc;
                          trackListWidgets.add(
                            SleeveSectionHeader(
                              title: 'Disc $disc',
                              icon: Icons.album_rounded,
                            ),
                          );
                        }

                        final isCurrent = currentSongId == song.id;
                        final isPlayingThisSong = isCurrent && isAudioPlaying;
                        final trackNo = AlbumPage._normalizedTrackNo(song.track ?? 0);
                        final dur = song.duration ?? 0;
                        final songArtist = (song.artist ?? '').trim();
                        final isFeaturedArtist = songArtist.isNotEmpty &&
                            songArtist.toLowerCase() != currentArtist.toLowerCase() &&
                            songArtist.toLowerCase() != 'unknown artist';

                        trackListWidgets.add(
                          UniversalSongTile(
                            song: song,
                            title: song.title,
                            subtitle: isFeaturedArtist ? songArtist : null,
                            isCurrent: isCurrent,
                            isPlaying: isPlayingThisSong,
                            showMetaDuration: false,
                            leading: SizedBox(
                              width: 36,
                              height: 36,
                              child: Center(
                                child: isCurrent
                                    ? Icon(
                                        isPlayingThisSong
                                            ? Icons.graphic_eq_rounded
                                            : Icons.pause_rounded,
                                        color: cs.primary,
                                        size: 20,
                                      )
                                    : Text(
                                        trackNo > 0 ? '$trackNo' : '–',
                                        textAlign: TextAlign.center,
                                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                                          color: cs.onSurfaceVariant.withValues(alpha: 0.75),
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: const [FontFeature.tabularFigures()],
                                        ),
                                      ),
                              ),
                            ),
                            trailing: Text(
                              formatTime(dur),
                              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                                color: isCurrent
                                    ? cs.primary
                                    : cs.onSurfaceVariant.withValues(alpha: 0.7),
                                fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2.5),
                            backgroundColor: isCurrent
                                ? cs.primaryContainer.withValues(
                                    alpha: isDark ? 0.32 : 0.50,
                                  )
                                : Colors.transparent,
                            borderColor: Colors.transparent,
                            borderRadius: BorderRadius.circular(14),
                            onTap: () async {
                              HapticFeedback.selectionClick();
                              final index = currentSongs.indexWhere((s) => s.id == song.id);
                              if (index != -1) {
                                await playbackController.playFromQueue(currentSongs, initialIndex: index);
                              }
                            },
                            onLongPress: () {
                              HapticFeedback.selectionClick();
                              AppStateController.instance.showSongOptions(context, song, i);
                            },
                          ),
                        );
                      }

                      return CustomScrollView(
                        controller: scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          SleeveDetailAppBar(
                            title: currentTitle,
                            isScrolled: isScrolledNotifier,
                            palettePrimary: p?.primary,
                            showBackButton: embeddedInHome || Navigator.of(context).canPop(),
                            onBack: onClose ?? () => Navigator.of(context).maybePop(),
                            onPlay: currentSongs.isEmpty ? null : playAlbum,
                            onShuffle: currentSongs.isEmpty ? null : shuffleAlbum,
                            onMorePressed: showAlbumMoreSheet,
                            moreTooltip: 'Album options',
                          ),
                          SliverToBoxAdapter(
                            child: SleeveDetailHeader(
                              artwork: FastArtworkWidget(
                                id: currentSongs.isNotEmpty
                                    ? currentSongs.first.id
                                    : albumId,
                                type: currentSongs.isNotEmpty
                                    ? ArtworkType.AUDIO
                                    : ArtworkType.ALBUM,
                                fallbackId: (currentSongs.isNotEmpty &&
                                        AlbumArtPolicy.canBorrowSiblingArtwork(
                                          currentSongs.first,
                                        ))
                                    ? albumId
                                    : null,
                                fallbackType: ArtworkType.ALBUM,
                                width: 164,
                                height: 164,
                                size: kFullArtworkSize,
                                quality: 90,
                                artworkFit: BoxFit.cover,
                                nullArtworkWidget: Container(
                                  width: 164,
                                  height: 164,
                                  color: cs.surfaceContainerHighest,
                                  child: Icon(
                                    Icons.album_rounded,
                                    color: cs.onSurfaceVariant,
                                    size: 64,
                                  ),
                                ),
                              ),
                              artworkSize: 164,
                              shadowColor: p?.primary,
                              title: currentTitle,
                              subtitle: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  if (currentSongs.isNotEmpty) {
                                    AppStateController.instance
                                        .openArtistPageFromSong(
                                          context,
                                          currentSongs.first,
                                        );
                                  }
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          currentArtist,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                color: cs.primary,
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        size: 18,
                                        color: cs.primary.withValues(alpha: 0.8),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              metaText: metaText,
                              onPlay: currentSongs.isEmpty ? null : playAlbum,
                              onShuffle: currentSongs.isEmpty ? null : shuffleAlbum,
                              onMore: showAlbumMoreSheet,
                              moreTooltip: 'Album options',
                            ),
                          ),
                          SliverList(
                            delegate: SliverChildListDelegate(trackListWidgets),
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

    if (embeddedInHome) return content;

    return Scaffold(
      extendBody: true,
      bottomNavigationBar: StreamBuilder<int?>(
        stream: player.currentIndexStream,
        builder: (context, snapshot) {
          return buildDetailBottomBars(
            context: context,
            player: player,
            songs: librarySongs,
            currentIndex: snapshot.data ?? player.currentIndex,
            onQueueChanged: onQueueChanged,
            onOpenNowPlaying: onOpenNowPlaying,
            selectedTabIndex: selectedTabIndex,
            onNavigateTab: onNavigateTab,
          );
        },
      ),
      body: content,
    );
  }
}

class _AlbumPageState extends State<AlbumPage> {
  late Future<({Color primary, Color secondary, Color tertiary})?> _paletteFuture;
  Brightness? _lastBrightness;
  late List<SongModel> _songs;
  late String _albumTitle;
  late String _albumArtist;
  late final ScrollController _scrollController;
  final ValueNotifier<bool> _isScrolledNotifier = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    _songs = List<SongModel>.from(widget.songs)..sort(compareDiscAndTrack);
    _albumTitle = widget.albumTitle;
    _albumArtist = widget.albumArtist;
    _scrollController = ScrollController()..addListener(_onScroll);
    _lastBrightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    if (!AlbumPage.albumPaletteCache.containsKey(widget.albumId)) {
      for (final s in _songs) {
        final seeded = NowPlayingPage.paletteCache[s.id];
        if (seeded != null) {
          AlbumPage.albumPaletteCache[widget.albumId] = seeded;
          break;
        }
      }
    }
    _paletteFuture = AlbumPage._loadAlbumPalette(
      widget.albumId,
      _lastBrightness == Brightness.dark,
    );
  }

  void _onScroll() {
    final isScrolled = _scrollController.hasClients && _scrollController.offset > 160;
    if (isScrolled != _isScrolledNotifier.value) {
      _isScrolledNotifier.value = isScrolled;
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _isScrolledNotifier.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final brightness = Theme.of(context).brightness;
    if (_lastBrightness == brightness) return;
    _lastBrightness = brightness;
    _paletteFuture = AlbumPage._loadAlbumPalette(
      widget.albumId,
      brightness == Brightness.dark,
    );
  }

  @override
  void didUpdateWidget(covariant AlbumPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.songs != widget.songs) {
      _songs = List<SongModel>.from(widget.songs)..sort(compareDiscAndTrack);
    }
    if (oldWidget.albumTitle != widget.albumTitle) {
      _albumTitle = widget.albumTitle;
    }
    if (oldWidget.albumArtist != widget.albumArtist) {
      _albumArtist = widget.albumArtist;
    }
    if (oldWidget.albumId == widget.albumId) return;
    _paletteFuture = AlbumPage._loadAlbumPalette(
      widget.albumId,
      Theme.of(context).brightness == Brightness.dark,
    );
  }

  void _onBatchUpdated(List<SongModel> updatedSongs) {
    final map = {for (final s in updatedSongs) s.id: s};
    setState(() {
      _songs = _songs.map((s) => map[s.id] ?? s).toList()..sort(compareDiscAndTrack);
      if (updatedSongs.isNotEmpty) {
        final first = updatedSongs.first;
        if ((first.album ?? '').trim().isNotEmpty) {
          _albumTitle = first.album!.trim();
        }
        final a = (first.artist ?? '').trim();
        if (a.isNotEmpty) {
          _albumArtist = a;
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppStateController.instance,
      builder: (context, _) {
        final currentSongs = AppStateController.instance.songs
            .where((s) => s.albumId == widget.albumId)
            .toList()
          ..sort(compareDiscAndTrack);
        
        return widget._buildContent(
          context,
          _paletteFuture,
          currentSongs: currentSongs,
          currentTitle: _albumTitle,
          currentArtist: _albumArtist,
          onBatchUpdated: _onBatchUpdated,
          scrollController: _scrollController,
          isScrolledNotifier: _isScrolledNotifier,
        );
      },
    );
  }
}


import 'dart:async';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import '../../services/app_state_controller.dart';
import '../../data/models/sort_mode.dart';

import 'package:flutter/services.dart';
import '../../services/playback_controller.dart';
import '../../ui/shared/bottom_bars_gutter.dart';
import '../../ui/shared/sleeve_tab_header.dart';
import '../../widgets/universal_song_tile.dart';
import '../../ui/shared/alphabetical_bubble_scroller.dart';
import '../../ui/shared/app_empty_state.dart';
import '../../utils/song_sort_utils.dart';
import '../../ui/shared/app_sort_bottom_sheet.dart';

enum AppMenuAction { selectTracks, refresh, settings, about, quit }

class LibraryTab extends StatelessWidget {
  final ScrollController scrollController;
  final ValueNotifier<bool> showSearchInAppBar;

  const LibraryTab({
    super.key,
    required this.scrollController,
    required this.showSearchInAppBar,
  });

  @override
  Widget build(BuildContext context) {
    final appState = AppStateController.instance;
    final controller = playbackController;
    final isVisible = appState.inlineDetailContent == null;
    final isSelectionMode = appState.isSelectionMode;
    final selectedSongIds = appState.selectedSongIds;
    final songs = appState.songs;

  
    final cs = Theme.of(context).colorScheme;
    final allSelected = songs.isNotEmpty && selectedSongIds.length == songs.length;

    return AlphabeticalBubbleScroller(
      scrollController: scrollController,
      itemCount: songs.length,
      headerHeight: isSelectionMode ? 112.0 : 156.0,
      itemHeight: 106.0,
      sortKey: controller.sortMode,
      isNumericSort: controller.sortMode.isNumeric,
      sectionKeyOf: (index) {
        final s = songs[index];
        final sortMode = controller.sortMode;
        switch (sortMode) {
          case SortMode.titleAsc:
          case SortMode.titleDesc:
            return s.title;
          case SortMode.albumAsc:
          case SortMode.albumDesc:
            return s.album ??
                playbackController.albumMap[s.albumId]?.album ??
                '';
          case SortMode.artistAsc:
          case SortMode.artistDesc:
            return s.artist ?? '';
          case SortMode.albumArtistAsc:
          case SortMode.albumArtistDesc:
          case SortMode.albumArtistYearAsc:
          case SortMode.albumArtistYearDesc:
            return albumArtistFor(s);
          case SortMode.composerAsc:
          case SortMode.composerDesc:
            return composerFromSong(s);
          case SortMode.genreAsc:
          case SortMode.genreDesc:
            return genreFromSong(s);
          case SortMode.yearAsc:
          case SortMode.yearDesc:
            final y = yearFromSong(s);
            return y > 0 ? '$y' : '#';
          case SortMode.durationAsc:
          case SortMode.durationDesc:
            final d = s.duration ?? 0;
            if (d <= 0) return '#';
            final m = (d / 60000).floor();
            return '${m}m';
          case SortMode.trackAsc:
          case SortMode.trackDesc:
            final t = trackFromSong(s);
            return t > 0 ? '$t' : '#';
          case SortMode.mostPlayed:
          case SortMode.leastPlayed:
            final count = controller.playCountBySongId[s.id] ?? 0;
            return '$count';
        }
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        // Balanced cache extent keeps fast scrolling smooth without mounting
        // 25+ heavy offscreen tiles on mid-range Helio G devices.
        cacheExtent: 500,
        controller: scrollController,
        slivers: [
            SleeveTabHeader(
              title: isSelectionMode
                  ? '${selectedSongIds.length} selected'
                  : 'Library',
              showGlobalMenu: !isSelectionMode,
              showSelectTracksOption: true,
              actions: isSelectionMode
                  ? [
                      TextButton.icon(
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          if (allSelected) {
                            appState.deselectAllSongs();
                          } else {
                            appState.selectAllSongs(songs.map((s) => s.id));
                          }
                        },
                        icon: Icon(
                          allSelected
                              ? Icons.deselect_rounded
                              : Icons.select_all_rounded,
                          size: 18,
                        ),
                        label: Text(allSelected ? 'None' : 'All'),
                      ),
                    ]
                  : null,
            ),
            if (!isSelectionMode)
              SleeveTabControlStrip(
                summaryText: '${songs.length} tracks',
                chips: [
                  SleeveControlChip(
                    icon: Icons.sort_rounded,
                    label: controller.sortMode.label,
                    onTap: () {
                      showSongSortBottomSheet(
                        context,
                        currentSort: controller.sortMode,
                        onSortSelected: (mode) => appState.applySort(mode),
                      );
                    },
                  ),
                  if (songs.isNotEmpty)
                    SleeveControlChip(
                      icon: Icons.shuffle_rounded,
                      label: 'Shuffle',
                      onTap: () async {
                        final shuffled = List.of(songs)..shuffle();
                        await controller.playFromQueue(shuffled, initialIndex: 0);
                      },
                    ),
                  if (songs.isNotEmpty)
                    SleeveControlChip(
                      icon: Icons.checklist_rounded,
                      label: 'Select',
                      onTap: () => appState.enterSelectionMode(),
                    ),
                ],
              ),
            if (songs.isEmpty)
              AppEmptyState.sliver(
                icon: Icons.music_off_rounded,
                title: 'No songs found',
                message:
                    'Add music files to your device or scan folders to populate your library.',
                actionLabel: 'Scan Library',
                actionIcon: Icons.refresh_rounded,
                onAction: () => appState.ensureLibraryPermissionAndLoad(),
              )
            else
              SliverFixedExtentList(
                itemExtent: 106.0,
                delegate: SliverChildBuilderDelegate((context, index) {
                  final song = songs[index];
                  final isSelected = selectedSongIds.contains(song.id);

                  // 1. Push the listeners DOWN to the individual item level
                  return ValueListenableBuilder<int?>(
                    valueListenable: controller.currentSongIdNotifier,
                    builder: (context, currentSongId, _) {
                      return ValueListenableBuilder<int?>(
                        valueListenable: controller.currentPlayIndexNotifier,
                        builder: (context, currentPlayIndex, _) {
                          final isCurrent = currentSongId != null
                              ? currentSongId == song.id
                              : currentPlayIndex == index;

                          // 2. ONLY listen to the player state stream if THIS song is the active one!
                          return StreamBuilder<PlayerState>(
                            stream: (isCurrent && isVisible)
                                ? controller.player.playerStateStream
                                : null,
                            builder: (context, snap) {
                              final playing = isCurrent
                                  ? (snap.data?.playing ??
                                        controller.player.playing)
                                  : false;
                              final showPause = isCurrent && playing;
                              final icon = showPause
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded;

                              final artistText =
                                  (song.artist ?? '').trim().isEmpty
                                  ? 'Unknown Artist'
                                  : song.artist!.trim();
                              final albumText = (song.album ?? '').trim().isEmpty
                                  ? 'Unknown Album'
                                  : song.album!.trim();

                              final trailing = isSelectionMode
                                  ? IconButton(
                                      icon: Icon(
                                        isSelected
                                            ? Icons.check_circle_rounded
                                            : Icons.radio_button_unchecked_rounded,
                                        color: isSelected
                                            ? cs.primary
                                            : cs.onSurfaceVariant,
                                      ),
                                      tooltip: isSelected ? 'Deselect' : 'Select',
                                      onPressed: () {
                                        HapticFeedback.selectionClick();
                                        appState.toggleSelectedSongId(song.id);
                                      },
                                    )
                                  : IconButton.filledTonal(
                                      icon: isCurrent
                                          ? AnimatedSwitcher(
                                              duration: const Duration(
                                                milliseconds: 200,
                                              ),
                                              transitionBuilder:
                                                  (child, animation) {
                                                return ScaleTransition(
                                                  scale: CurvedAnimation(
                                                    parent: animation,
                                                    curve: Curves.easeOutBack,
                                                  ),
                                                  child: FadeTransition(
                                                    opacity: animation,
                                                    child: child,
                                                  ),
                                                );
                                              },
                                              child: Icon(
                                                icon,
                                                key: ValueKey(icon),
                                                size: 22,
                                              ),
                                            )
                                          : Icon(icon, size: 22),
                                      tooltip: showPause ? 'Pause' : 'Play',
                                      onPressed: () async {
                                        HapticFeedback.selectionClick();
                                        if (isCurrent) {
                                          if (playing) {
                                            await controller.pause();
                                          } else {
                                             await appState
                                                 .checkNotificationPermission(context);
                                             unawaited(controller.player.play());
                                           }
                                           return;
                                        }
                                        controller.playSong(index);
                                      },
                                    );

                              return UniversalSongTile(
                                song: song,
                                title: song.title,
                                subtitle: artistText,
                                meta: albumText,
                                durationMs: song.duration,
                                isCurrent: isCurrent,
                                isPlaying: playing,
                                isSelected: isSelected,
                                isSelectionMode: isSelectionMode,
                                circularArtwork: true,
                                artworkSize: 52,
                                showArtworkBadges: true,
                                showShadows: true,
                                showMetaDuration: true,
                                borderRadius: BorderRadius.circular(16),
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 4,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10.5,
                                ),
                                trailing: trailing,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  if (isSelectionMode) {
                                    appState.toggleSelectedSongId(song.id);
                                  } else {
                                    controller.playSong(index);
                                  }
                                },
                                onLongPress: () {
                                  HapticFeedback.mediumImpact();
                                  if (isSelectionMode) {
                                    appState.toggleSelectedSongId(song.id);
                                  } else {
                                    appState.showSongOptions(context, song,  index);
                                  }
                                },
                              );
                            },
                          );
                        },
                      );
                    },
                  );
                }, childCount: songs.length),
              ),
            buildBottomBarsGutter(context),
          ],
        ),
      );
  }
}

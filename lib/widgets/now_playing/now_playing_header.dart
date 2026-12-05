import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart';

import '../../core/motion/app_motion.dart';
import '../../pages/equalizer_page.dart';
import '../../pages/queue_page.dart';
import '../../services/audio_effects_controller.dart';
import '../../services/settings_service.dart';
import '../../dialogs/tag_editor_dialog.dart';
import '../../dialogs/lyrics_editor_dialog.dart';
import 'package:just_audio/just_audio.dart';
import '../../services/sleep_timer_service.dart';
import '../../dialogs/song_info_dialog.dart';


import '../../utils/tag_write_access.dart';

class NowPlayingHeader extends StatelessWidget {
  const NowPlayingHeader({
    super.key,
    required this.player,
    required this.songs,
    required this.displayedSong,
    required this.rawLyrics,
    required this.isFullscreenLandscape,
    required this.showLyrics,
    required this.isDark,
    required this.textColorSecondary,
    required this.iconBgColor,
    required this.iconFgColor,
    required this.onPop,
    required this.onQueueChanged,
    required this.onSetLyricsVisible,
    required this.onSetFullscreenLandscape,
    required this.onSongUpdated,
    required this.onReloadDisplayedSongMetadata,
    required this.onLoadLyrics,
  });

  final AudioPlayer player;
  final List<SongModel> songs;
  final SongModel displayedSong;
  final String? rawLyrics;
  final bool isFullscreenLandscape;
  final bool showLyrics;
  final bool isDark;
  final Color textColorSecondary;
  final Color iconBgColor;
  final Color iconFgColor;
  final VoidCallback onPop;
  final ValueChanged<List<SongModel>>? onQueueChanged;
  final ValueChanged<bool> onSetLyricsVisible;
  final ValueChanged<bool> onSetFullscreenLandscape;
  final ValueChanged<SongModel>? onSongUpdated;
  final VoidCallback onReloadDisplayedSongMetadata;
  final VoidCallback onLoadLyrics;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 10,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton.filledTonal(
            icon: const Icon(Icons.keyboard_arrow_down),
            onPressed: onPop,
            style: IconButton.styleFrom(
              backgroundColor: iconBgColor,
              foregroundColor: iconFgColor,
            ),
          ),
          Text(
            "Now Playing",
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: textColorSecondary,
            ),
          ),
          ListenableBuilder(
            listenable: Listenable.merge([
              SettingsService.instance,
              AudioEffectsController.instance,
            ]),
            builder: (context, _) {
              final settings = SettingsService.instance;
              final showQueueBtn = settings.showNowPlayingQueueButton;
              final showLyricsBtn = settings.showNowPlayingLyricsButton;
              final eqEnabled = AudioEffectsController.instance.isEnabled;

              void openQueue() {
                Navigator.push(
                  context,
                  AppMotion.queueSheetRoute<void>(
                    QueuePage(
                      player: player,
                      songs: songs,
                      currentIndex: player.currentIndex ?? 0,
                      onPlayIndex: (index) => player.seek(
                        Duration.zero,
                        index: index,
                      ),
                      onQueueChanged: onQueueChanged ?? (_) {},
                    ),
                  ),
                );
              }

              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!isFullscreenLandscape) ...[
                    if (showQueueBtn) ...[
                      IconButton.filledTonal(
                        tooltip: 'Queue',
                        icon: const Icon(Icons.queue_music_rounded),
                        onPressed: openQueue,
                        style: IconButton.styleFrom(
                          backgroundColor: iconBgColor,
                          foregroundColor: iconFgColor,
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    if (showLyricsBtn) ...[
                      IconButton.filledTonal(
                        tooltip: showLyrics ? 'Show artwork' : 'Show lyrics',
                        icon: Icon(
                          showLyrics
                              ? Icons.image_rounded
                              : Icons.lyrics_rounded,
                        ),
                        onPressed: () => onSetLyricsVisible(!showLyrics),
                        style: IconButton.styleFrom(
                          backgroundColor: iconBgColor,
                          foregroundColor: iconFgColor,
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                  PopupMenuButton<String>(
                    icon: Icon(
                      Icons.more_vert_rounded,
                      color: iconFgColor,
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: iconBgColor,
                      foregroundColor: iconFgColor,
                    ),
                    tooltip: 'More actions',
                    onSelected: (value) async {
                      HapticFeedback.selectionClick();
                      if (value == 'audio_enhancements') {
                        Navigator.of(context).push(
                          AppMotion.expressivePushRoute<void>(
                            const EqualizerPage(),
                          ),
                        );
                      } else if (value == 'open_queue') {
                        openQueue();
                      } else if (value == 'toggle_lyrics') {
                        onSetLyricsVisible(!showLyrics);
                      } else if (value == 'fullscreen_toggle') {
                        onSetFullscreenLandscape(!isFullscreenLandscape);
                      } else if (value == 'edit_tags') {
                        final result = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => TagEditorDialog(
                            song: displayedSong,
                            onSaved: onReloadDisplayedSongMetadata,
                            onSongUpdated: (updatedSong) {
                              onSongUpdated?.call(updatedSong);
                            },
                            runWithPlaybackSuspended: (action) =>
                                runWithPlayerPlaybackSuspended(
                                  player,
                                  player.audioSource,
                                  action,
                                  targetFilePath: displayedSong.data,
                                ),
                          ),
                        );
                        if (result == true) {
                          onReloadDisplayedSongMetadata();
                        }
                      } else if (value == 'sleep_timer') {
                        SleepTimerService.instance.showSleepTimerDialog(context);
                      } else if (value == 'edit_lyrics') {
                        final result = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => LyricsEditorDialog(
                            song: displayedSong,
                            currentLyrics: rawLyrics,
                            onSaved: onLoadLyrics,
                            onLyricsSaved: (lyrics) {
                              onLoadLyrics();
                            },
                            runWithPlaybackSuspended: (action) =>
                                runWithPlayerPlaybackSuspended(
                                  player,
                                  player.audioSource,
                                  action,
                                  targetFilePath: displayedSong.data,
                                ),
                          ),
                        );
                        if (result == true) {
                          onLoadLyrics();
                        }
                      } else if (value == 'song_info') {
                        showSongInfoSheet(context, displayedSong);
                      }
                    },
                    itemBuilder: (context) {
                      final menuTextColor = isDark
                          ? Colors.white
                          : Colors.black87;
                      final menuIconColor = isDark
                          ? Colors.white70
                          : Colors.black54;
                      final fullscreenLabel = isFullscreenLandscape
                          ? 'Exit fullscreen'
                          : 'Fullscreen';
                      final fullscreenIcon = isFullscreenLandscape
                          ? Icons.fullscreen_exit_rounded
                          : Icons.fullscreen_rounded;
                      return [
                        PopupMenuItem(
                          value: 'audio_enhancements',
                          child: Row(
                            children: [
                              Badge(
                                isLabelVisible: eqEnabled,
                                smallSize: 7,
                                child: Icon(
                                  Icons.equalizer_rounded,
                                  size: 20,
                                  color: menuIconColor,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Flexible(
                                child: Text(
                                  'Audio Enhancements',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: menuTextColor),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!isFullscreenLandscape && !showQueueBtn)
                          PopupMenuItem(
                            value: 'open_queue',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.queue_music_rounded,
                                  size: 20,
                                  color: menuIconColor,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  'Queue',
                                  style: TextStyle(color: menuTextColor),
                                ),
                              ],
                            ),
                          ),
                        if (!isFullscreenLandscape && !showLyricsBtn)
                          PopupMenuItem(
                            value: 'toggle_lyrics',
                            child: Row(
                              children: [
                                Icon(
                                  showLyrics
                                      ? Icons.image_rounded
                                      : Icons.lyrics_rounded,
                                  size: 20,
                                  color: menuIconColor,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  showLyrics ? 'Show artwork' : 'Show lyrics',
                                  style: TextStyle(color: menuTextColor),
                                ),
                              ],
                            ),
                          ),
                        PopupMenuItem(
                          value: 'fullscreen_toggle',
                          child: Row(
                            children: [
                              Icon(
                                fullscreenIcon,
                                size: 20,
                                color: menuIconColor,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                fullscreenLabel,
                                style: TextStyle(color: menuTextColor),
                              ),
                            ],
                          ),
                        ),
                        if (!isFullscreenLandscape) ...[
                          PopupMenuItem(
                            value: 'sleep_timer',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.bedtime_rounded,
                                  size: 20,
                                  color: menuIconColor,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  'Sleep Timer',
                                  style: TextStyle(
                                    color: menuTextColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'edit_tags',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.edit_rounded,
                                  size: 20,
                                  color: menuIconColor,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  'Edit Tags',
                                  style: TextStyle(
                                    color: menuTextColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'edit_lyrics',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.lyrics_rounded,
                                  size: 20,
                                  color: menuIconColor,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  'Edit Lyrics',
                                  style: TextStyle(
                                    color: menuTextColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'song_info',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.info_outline_rounded,
                                  size: 20,
                                  color: menuIconColor,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  'Song info',
                                  style: TextStyle(
                                    color: menuTextColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ];
                    },
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}


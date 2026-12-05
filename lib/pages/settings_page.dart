import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/motion/app_motion.dart';
import '../dialogs/customize_tabs_dialog.dart';
import '../main.dart';
import '../services/app_state_controller.dart';
import '../services/audio_effects_controller.dart';
import '../services/settings_service.dart';
import '../services/sleep_timer_service.dart';
import '../ui/shared/fast_artwork_widget.dart';
import '../utils/album_art_policy.dart';
import '../widgets/search/app_search_view.dart';
import 'appearance_settings_page.dart';
import 'equalizer_page.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  String _formatRemaining(Duration? d) {
    if (d == null || d <= Duration.zero) return 'Active';
    final mins = d.inMinutes;
    final secs = d.inSeconds % 60;
    if (mins >= 60) {
      final hrs = mins ~/ 60;
      final remMins = mins % 60;
      return '${hrs}h ${remMins}m left';
    }
    if (mins > 0) return '${mins}m ${secs.toString().padLeft(2, '0')}s left';
    return '${secs}s left';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    Widget buildSectionHeader(String title) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 8),
        child: Text(
          title.toUpperCase(),
          style: textTheme.labelMedium?.copyWith(
            color: cs.primary,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.9,
          ),
        ),
      );
    }

    Widget buildIconBadge(IconData icon, {bool highlighted = false}) {
      return Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: highlighted
              ? cs.primaryContainer
              : cs.surfaceContainerHighest.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Icon(
          icon,
          size: 20,
          color: highlighted ? cs.onPrimaryContainer : cs.onSurfaceVariant,
        ),
      );
    }

    Widget buildStatusPill(String label, {bool active = false}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active
              ? cs.primaryContainer
              : cs.surfaceContainerHighest.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: textTheme.labelSmall?.copyWith(
            color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    }

    Widget buildGroupCard(List<Widget> tiles) {
      final children = <Widget>[];
      for (var i = 0; i < tiles.length; i++) {
        children.add(tiles[i]);
        if (i + 1 < tiles.length) {
          children.add(
            Divider(
              height: 1,
              indent: 70,
              endIndent: 16,
              color: cs.outlineVariant.withValues(alpha: 0.32),
            ),
          );
        }
      }
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: cs.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: BorderSide(
                color: cs.outlineVariant.withValues(alpha: 0.30),
              ),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      );
    }

    Widget buildActionTile({
      required String title,
      required String subtitle,
      required IconData icon,
      required VoidCallback onTap,
      Widget? trailing,
      bool highlightedIcon = false,
    }) {
      return Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 5,
          ),
          leading: buildIconBadge(icon, highlighted: highlightedIcon),
          title: Text(
            title,
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              subtitle,
              style: textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
                height: 1.25,
              ),
            ),
          ),
          trailing: trailing ??
              Icon(
                Icons.chevron_right_rounded,
                color: cs.onSurfaceVariant.withValues(alpha: 0.7),
              ),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
        ),
      );
    }

    Widget buildSwitchTile({
      required String title,
      required String subtitle,
      required IconData icon,
      required bool value,
      required ValueChanged<bool> onChanged,
    }) {
      return Material(
        type: MaterialType.transparency,
        child: SwitchListTile.adaptive(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 4,
          ),
          secondary: buildIconBadge(icon, highlighted: value),
          title: Text(
            title,
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              subtitle,
              style: textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
                height: 1.25,
              ),
            ),
          ),
          value: value,
          onChanged: (val) {
            HapticFeedback.selectionClick();
            onChanged(val);
          },
        ),
      );
    }

    Future<void> handleRepairFolderCovers() async {
      final strayFiles = await AlbumArtPolicy.findStrayDumpFolderCovers(
        AppStateController.instance.songs,
      );
      if (!context.mounted) return;
      if (strayFiles.isEmpty) {
        clearArtworkCache();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No stray folder cover images found. Artwork cache refreshed.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Remove stray folder covers?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'These folder-level images in generic folders can cause untagged songs to share the wrong cover art:',
              ),
              const SizedBox(height: 10),
              ...strayFiles.take(6).map(
                    (f) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '• ${f.path}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
              if (strayFiles.length > 6)
                Text(
                  '…and ${strayFiles.length - 6} more',
                  style: const TextStyle(fontSize: 12),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remove & Refresh'),
            ),
          ],
        ),
      );
      if (confirm != true || !context.mounted) return;
      int removed = 0;
      for (final f in strayFiles) {
        try {
          if (await f.exists()) {
            await f.delete();
            removed++;
          }
        } catch (_) {}
      }
      clearArtworkCache();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Removed $removed stray folder cover${removed == 1 ? '' : 's'} and refreshed artwork cache.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }

    return Scaffold(
      backgroundColor: cs.surface,
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          SliverAppBar.medium(
            backgroundColor: cs.surface,
            surfaceTintColor: Colors.transparent,
            title: const Text(
              'Settings',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.only(bottom: 44),
            sliver: SliverList.list(
              children: [
                buildSectionHeader('Appearance & Navigation'),
                ListenableBuilder(
                  listenable: Listenable.merge([
                    themeNotifier,
                    SettingsService.instance,
                    AppStateController.instance,
                  ]),
                  builder: (context, _) {
                    final tabCount =
                        AppStateController.instance.activeTabs.length;
                    return buildGroupCard([
                      buildActionTile(
                        title: 'Appearance & Theme',
                        subtitle:
                            '${themeNotifier.themeMenuLabel} • AMOLED, blur & accents',
                        icon: Icons.palette_rounded,
                        highlightedIcon: true,
                        onTap: () {
                          Navigator.of(context).push(
                            AppMotion.expressivePushRoute<void>(
                              const AppearanceSettingsPage(),
                            ),
                          );
                        },
                      ),
                      buildActionTile(
                        title: 'Bottom Navigation Bar',
                        subtitle:
                            '$tabCount active tabs • reorder or toggle destinations',
                        icon: Icons.dock_rounded,
                        onTap: () => showCustomizeTabsDialog(context),
                      ),
                      buildSwitchTile(
                        title: 'Keep Screen Awake',
                        subtitle:
                            'Prevent the display from dimming while Sleeve is open',
                        icon: Icons.lightbulb_rounded,
                        value: SettingsService.instance.keepScreenAwake,
                        onChanged: SettingsService.instance.setKeepScreenAwake,
                      ),
                    ]);
                  },
                ),

                buildSectionHeader('Now Playing'),
                ListenableBuilder(
                  listenable: SettingsService.instance,
                  builder: (context, _) {
                    final settings = SettingsService.instance;
                    return buildGroupCard([
                      buildSwitchTile(
                        title: 'Show Queue Button',
                        subtitle:
                            'Top-bar shortcut (queue is also accessible from the Up Next pill)',
                        icon: Icons.queue_music_rounded,
                        value: settings.showNowPlayingQueueButton,
                        onChanged: settings.setShowNowPlayingQueueButton,
                      ),
                      buildSwitchTile(
                        title: 'Show Lyrics Button',
                        subtitle:
                            'Top-bar shortcut (lyrics can also be toggled via artwork or pill)',
                        icon: Icons.lyrics_rounded,
                        value: settings.showNowPlayingLyricsButton,
                        onChanged: settings.setShowNowPlayingLyricsButton,
                      ),
                      buildSwitchTile(
                        title: 'Inline Lyrics Preview',
                        subtitle:
                            'Show live synced lyric pill below album artwork',
                        icon: Icons.subtitles_rounded,
                        value: settings.showInlineLyricsPreview,
                        onChanged: settings.setShowInlineLyricsPreview,
                      ),
                      buildSwitchTile(
                        title: 'Audio Format Badge',
                        subtitle:
                            'Display file format badge (FLAC, WAV, MP3) under track info',
                        icon: Icons.high_quality_rounded,
                        value: settings.showAudioQualityBadge,
                        onChanged: settings.setShowAudioQualityBadge,
                      ),
                    ]);
                  },
                ),

                buildSectionHeader('Audio & Playback'),
                ListenableBuilder(
                  listenable: Listenable.merge([
                    AudioEffectsController.instance,
                    SleepTimerService.instance,
                  ]),
                  builder: (context, _) {
                    final eq = AudioEffectsController.instance;
                    final cfg = eq.config;
                    final monoSuffix = cfg.monoEnabled ? ' • Mono' : '';
                    final eqSubtitle = cfg.enabled
                        ? '${cfg.bandCount}-band • ${cfg.activeCurveName}$monoSuffix'
                        : 'Equalizer, volume boost, bass, stereo & mono';

                    final sleep = SleepTimerService.instance;
                    final sleepActive = sleep.isActive;
                    final sleepSubtitle = sleepActive
                        ? (sleep.isEndOfSong
                              ? 'Pausing at end of current track'
                              : _formatRemaining(sleep.remaining))
                        : 'Automatically pause playback after a set duration';

                    return buildGroupCard([
                      buildActionTile(
                        title: 'Audio Enhancements',
                        subtitle: eqSubtitle,
                        icon: Icons.equalizer_rounded,
                        highlightedIcon: cfg.enabled,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            buildStatusPill(
                              cfg.enabled ? 'ON' : 'OFF',
                              active: cfg.enabled,
                            ),
                            const SizedBox(width: 6),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                            ),
                          ],
                        ),
                        onTap: () {
                          Navigator.of(context).push(
                            AppMotion.expressivePushRoute<void>(
                              const EqualizerPage(),
                            ),
                          );
                        },
                      ),
                      buildActionTile(
                        title: 'Sleep Timer',
                        subtitle: sleepSubtitle,
                        icon: Icons.bedtime_rounded,
                        highlightedIcon: sleepActive,
                        trailing: sleepActive
                            ? buildStatusPill('ACTIVE', active: true)
                            : null,
                        onTap: () =>
                            SleepTimerService.instance.showSleepTimerDialog(
                              context,
                            ),
                      ),
                    ]);
                  },
                ),

                buildSectionHeader('Library & Storage'),
                ListenableBuilder(
                  listenable: Listenable.merge([
                    SettingsService.instance,
                    AppStateController.instance,
                  ]),
                  builder: (context, _) {
                    final trackCount = AppStateController.instance.songs.length;
                    return buildGroupCard([
                      buildSwitchTile(
                        title: 'Filter Short Tracks',
                        subtitle:
                            'Hide audio clips shorter than 60 seconds (requires rescan)',
                        icon: Icons.timer_off_rounded,
                        value: SettingsService.instance.filterShortTracks,
                        onChanged:
                            SettingsService.instance.setFilterShortTracks,
                      ),
                      buildActionTile(
                        title: 'Manage Audio Folders',
                        subtitle:
                            'Choose which directories are scanned for music',
                        icon: Icons.folder_copy_rounded,
                        onTap: () => AppStateController.instance
                            .openManageFoldersDialog(context),
                      ),
                      buildActionTile(
                        title: 'Rescan Library',
                        subtitle: trackCount > 0
                            ? '$trackCount tracks indexed • refresh tags & artwork'
                            : 'Manually refresh tags, covers, and audio files',
                        icon: Icons.refresh_rounded,
                        onTap: () {
                          AppStateController.instance
                              .ensureLibraryPermissionAndLoad();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Library scan initiated.'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        },
                      ),
                      buildActionTile(
                        title: 'Repair Folder Cover Art',
                        subtitle:
                            'Remove stray cover.jpg files in generic folders causing wrong art',
                        icon: Icons.cleaning_services_rounded,
                        onTap: handleRepairFolderCovers,
                      ),
                    ]);
                  },
                ),

                buildSectionHeader('Search & About'),
                buildGroupCard([
                  buildActionTile(
                    title: 'Search Categories',
                    subtitle:
                        'Choose which result sections appear in search',
                    icon: Icons.tune_rounded,
                    onTap: () => SearchCategoryManager.showSettingsSheet(context),
                  ),
                  buildActionTile(
                    title: 'Clear Search History',
                    subtitle: 'Remove all recent search queries',
                    icon: Icons.history_rounded,
                    onTap: () async {
                      await SearchHistoryManager.clearHistory();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Search history cleared.'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    },
                  ),
                  buildActionTile(
                    title: 'About Sleeve Music',
                    subtitle: 'Version info, credits, and open-source licenses',
                    icon: Icons.info_outline_rounded,
                    onTap: () =>
                        AppStateController.instance.openAboutPage(context),
                  ),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

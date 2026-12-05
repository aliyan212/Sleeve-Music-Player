import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/motion/app_motion.dart';
import '../../dialogs/customize_tabs_dialog.dart';
import '../../pages/settings_page.dart';
import '../../services/app_state_controller.dart';
import 'app_action_sheet.dart';

/// Unified, compact root tab header shared across Songs, Albums, Artists,
/// Genres, Playlists, and Folders.
///
/// Reduces top-bar height (`108` vs `164`), removes fragmented per-tab top
/// search icons (search now lives in the bottom dock), and exposes a single
/// consistent overflow menu sheet on every tab.
class SleeveTabHeader extends StatelessWidget {
  final String title;
  final List<Widget>? actions;
  final bool showGlobalMenu;
  final bool showSelectTracksOption;

  const SleeveTabHeader({
    super.key,
    required this.title,
    this.actions,
    this.showGlobalMenu = true,
    this.showSelectTracksOption = false,
  });

  static void showGlobalMenuSheet(
    BuildContext context, {
    bool showSelectTracksOption = false,
  }) {
    final appState = AppStateController.instance;
    showAppActionSheet<void>(
      context: context,
      headerTitle: 'Sleeve Music',
      headerSubtitle: '${appState.songs.length} tracks in library',
      items: [
        if (showSelectTracksOption)
          AppActionItem(
            icon: Icons.checklist_rounded,
            title: 'Select Tracks',
            subtitle: 'Batch queue, tag edit, add to playlist, or delete',
            onTap: () => appState.enterSelectionMode(),
          ),
        AppActionItem(
          icon: Icons.refresh_rounded,
          title: 'Scan / Refresh Library',
          subtitle: 'Reload on-device music files and tags',
          onTap: () => appState.ensureLibraryPermissionAndLoad(),
        ),
        AppActionItem(
          icon: Icons.dock_rounded,
          title: 'Customize Bottom Bar',
          subtitle: 'Reorder tabs or toggle the detached Search button',
          onTap: () => showCustomizeTabsDialog(context),
        ),
        AppActionItem(
          icon: Icons.settings_rounded,
          title: 'Settings',
          subtitle: 'Theme, Helio G performance profile, folders & repair tools',
          onTap: () {
            Navigator.push(
              context,
              AppMotion.expressivePushRoute<void>(const SettingsPage()),
            );
          },
        ),
        AppActionItem(
          icon: Icons.info_outline_rounded,
          title: 'About',
          subtitle: 'Version & licenses',
          onTap: () => appState.openAboutPage(context),
        ),
        AppActionItem(
          icon: Icons.power_settings_new_rounded,
          title: 'Quit',
          subtitle: 'Close Sleeve Music Player',
          isDestructive: true,
          onTap: () => appState.confirmQuit(context),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SliverAppBar.medium(
      title: Text(title),
      expandedHeight: 108,
      backgroundColor: cs.surface.withValues(alpha: 0.94),
      surfaceTintColor: Colors.transparent,
      foregroundColor: cs.onSurface,
      titleTextStyle: Theme.of(context).textTheme.headlineMedium?.copyWith(
            color: cs.onSurface,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
          ),
      actions: [
        if (actions != null) ...actions!,
        if (showGlobalMenu)
          IconButton(
            icon: const Icon(Icons.more_horiz_rounded),
            tooltip: 'Menu & Settings',
            onPressed: () {
              HapticFeedback.selectionClick();
              showGlobalMenuSheet(
                context,
                showSelectTracksOption: showSelectTracksOption,
              );
            },
          ),
        const SizedBox(width: 4),
      ],
    );
  }
}

/// Compact inline tonal pill button used inside root tab control strips.
class SleeveControlChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool isSelected;

  const SleeveControlChip({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.isSelected = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isSelected
        ? cs.primaryContainer.withValues(alpha: isDark ? 0.40 : 0.70)
        : cs.surfaceContainerLow;
    final fg = isSelected ? cs.primary : cs.onSurfaceVariant;

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(
          color: (isSelected ? cs.primary : cs.outlineVariant)
              .withValues(alpha: isSelected ? 0.35 : 0.32),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: isSelected ? cs.primary : cs.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Unified horizontal control strip placed right beneath [SleeveTabHeader].
class SleeveTabControlStrip extends StatelessWidget {
  final String? summaryText;
  final List<Widget> chips;

  const SleeveTabControlStrip({
    super.key,
    this.summaryText,
    required this.chips,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SliverToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (chips.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
              child: Row(
                children: [
                  for (int i = 0; i < chips.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    chips[i],
                  ],
                ],
              ),
            ),
          if (summaryText != null && summaryText!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: Text(
                summaryText!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
        ],
      ),
    );
  }
}

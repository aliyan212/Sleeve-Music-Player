import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart';

import '../../core/motion/app_motion.dart';
import '../../data/models/app_tab.dart';
import '../../dialogs/customize_tabs_dialog.dart';
import '../../services/app_state_controller.dart';
import '../../services/playback_controller.dart';
import '../../services/settings_service.dart';
import '../../widgets/mini_player.dart';
import '../../widgets/search/app_search_view.dart';

/// Action descriptor for the thumb-zone [SelectionActionDock].
class SelectionDockAction {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool isDestructive;

  const SelectionDockAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.isDestructive = false,
  });
}

/// Thumb-zone floating action dock shown in place of the bottom navigation pill
/// whenever multi-selection is active (Library, Playlists, Albums, Genres).
class SelectionActionDock extends StatelessWidget {
  final List<SelectionDockAction> actions;
  final VoidCallback onCancel;

  const SelectionActionDock({
    super.key,
    required this.actions,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceBlur = SettingsService.instance.reduceBlur;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final bottomMargin = bottomInset > 0 ? 4.0 : 10.0;

    final inner = Container(
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: reduceBlur
            ? cs.surfaceContainerHigh.withValues(alpha: isDark ? 0.96 : 0.98)
            : cs.surface.withValues(alpha: isDark ? 0.86 : 0.94),
        border: Border.all(
          color: cs.primary.withValues(alpha: 0.28),
          width: 0.8,
        ),
        borderRadius: BorderRadius.circular(28),
      ),
      child: Row(
        children: [
          for (final action in actions)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: action.onPressed == null
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        action.onPressed!();
                      },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        action.icon,
                        size: 21,
                        color: action.onPressed == null
                            ? cs.onSurfaceVariant.withValues(alpha: 0.35)
                            : (action.isDestructive ? cs.error : cs.onSurface),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        action.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: action.onPressed == null
                                  ? cs.onSurfaceVariant.withValues(alpha: 0.35)
                                  : (action.isDestructive
                                      ? cs.error
                                      : cs.onSurfaceVariant),
                            ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          IconButton(
            tooltip: 'Cancel selection',
            icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant),
            onPressed: () {
              HapticFeedback.selectionClick();
              onCancel();
            },
          ),
        ],
      ),
    );

    return SafeArea(
      top: false,
      child: Container(
        margin: EdgeInsets.fromLTRB(14, 0, 14, bottomMargin),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.32 : 0.12),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: reduceBlur
              ? inner
              : BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                  child: inner,
                ),
        ),
      ),
    );
  }
}

/// Unified floating bottom shell: [MiniPlayer] + thumb-first Navigation Island.
///
/// Features:
/// - Main floating NavigationBar pill (3–5 customizable library tabs)
/// - Detached right-side **Search Orb** (1 tap from every tab and detail page;
///   long-press to customize search categories)
/// - Animated left-side **Back Orb** when inside a detail page (tap to go back
///   1 level; long-press to jump back to root tab)
/// - Smoothly morphs into [SelectionActionDock] when multi-selection is active
class FloatingBottomDock extends StatelessWidget {
  final List<SongModel> songs;
  final int? currentIndex;
  final Function(List<SongModel>) onQueueChanged;
  final Function(SongModel) onOpenNowPlaying;
  final int selectedTabIndex;
  final ValueChanged<int> onNavigateTab;
  final bool enableHero;

  /// When true, renders the compact left-side Back Orb inside the bottom dock.
  final bool showBackOrb;
  final VoidCallback? onBackPressed;
  final VoidCallback? onBackLongPressed;

  /// Triggered when tapping the detached Search Orb.
  final VoidCallback? onSearchPressed;

  /// When true, hides the MiniPlayer & Navigation Pill and shows [selectionDock].
  final bool isSelectionMode;
  final Widget? selectionDock;

  const FloatingBottomDock({
    super.key,
    required this.songs,
    required this.currentIndex,
    required this.onQueueChanged,
    required this.onOpenNowPlaying,
    required this.selectedTabIndex,
    required this.onNavigateTab,
    this.enableHero = false,
    this.showBackOrb = false,
    this.onBackPressed,
    this.onBackLongPressed,
    this.onSearchPressed,
    this.isSelectionMode = false,
    this.selectionDock,
  });

  Widget _buildOrb({
    required BuildContext context,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
    required bool reduceBlur,
    bool isAccent = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final bgColor = isAccent
        ? Color.alphaBlend(
            cs.primaryContainer.withValues(alpha: isDark ? 0.32 : 0.65),
            reduceBlur
                ? cs.surfaceContainerHigh
                : cs.surface.withValues(alpha: isDark ? 0.84 : 0.92),
          )
        : (reduceBlur
            ? cs.surfaceContainerHigh.withValues(alpha: isDark ? 0.96 : 0.97)
            : cs.surface.withValues(alpha: isDark ? 0.84 : 0.92));

    final fgColor = isAccent ? cs.primary : cs.onSurface;

    final surface = Container(
      width: 56,
      height: 64,
      decoration: BoxDecoration(
        color: bgColor,
        border: Border.all(
          color: (isAccent ? cs.primary : cs.outlineVariant).withValues(
            alpha: isAccent ? 0.30 : 0.22,
          ),
          width: 0.6,
        ),
        borderRadius: BorderRadius.circular(28),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Tooltip(
          message: tooltip,
          child: InkWell(
            borderRadius: BorderRadius.circular(28),
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            onLongPress: onLongPress == null
                ? null
                : () {
                    HapticFeedback.mediumImpact();
                    onLongPress();
                  },
            child: Center(
              child: Icon(icon, color: fgColor, size: 24),
            ),
          ),
        ),
      ),
    );

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.10),
            blurRadius: reduceBlur ? 12 : 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: reduceBlur
            ? surface
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                child: surface,
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final bottomMargin = bottomInset > 0 ? 4.0 : 10.0;

    final activeTabs = AppStateController.instance.activeTabs;
    final safeIndex =
        (selectedTabIndex >= 0 && selectedTabIndex < activeTabs.length)
            ? selectedTabIndex
            : 0;

    return ListenableBuilder(
      listenable: SettingsService.instance,
      builder: (context, _) {
        final reduceBlur = SettingsService.instance.reduceBlur;
        final hasSearchTabInPill = activeTabs.contains(AppTab.search);
        final showDetachedSearch =
            SettingsService.instance.detachedSearchOrb &&
            !hasSearchTabInPill &&
            onSearchPressed != null;

        final showCompactLabels =
            activeTabs.length >= 5 && (showBackOrb || showDetachedSearch);

        final navBarInner = Container(
          height: 64,
          decoration: BoxDecoration(
            color: reduceBlur
                ? cs.surfaceContainerHigh.withValues(
                    alpha: isDark ? 0.96 : 0.97,
                  )
                : cs.surface.withValues(alpha: isDark ? 0.84 : 0.92),
            border: Border.all(
              color: cs.outlineVariant.withValues(alpha: 0.22),
              width: 0.5,
            ),
            borderRadius: BorderRadius.circular(28),
          ),
          child: GestureDetector(
            onLongPress: () => showCustomizeTabsDialog(context),
            child: NavigationBarTheme(
              data: NavigationBarThemeData(
                height: 64,
                labelBehavior: showCompactLabels
                    ? NavigationDestinationLabelBehavior.onlyShowSelected
                    : NavigationDestinationLabelBehavior.alwaysShow,
                labelTextStyle: WidgetStateProperty.resolveWith((states) {
                  final selected = states.contains(WidgetState.selected);
                  return TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? cs.primary : cs.onSurfaceVariant,
                  );
                }),
              ),
              child: NavigationBar(
                elevation: 0,
                backgroundColor: Colors.transparent,
                selectedIndex: safeIndex,
                onDestinationSelected: (index) {
                  HapticFeedback.selectionClick();
                  onNavigateTab(index);
                },
                destinations: activeTabs
                    .map(
                      (tab) => NavigationDestination(
                        icon: Icon(tab.icon, size: 22),
                        selectedIcon: Icon(tab.selectedIcon, size: 22),
                        label: tab.label,
                      ),
                    )
                    .toList(),
              ),
            ),
          ),
        );

        final navPill = Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.1),
                blurRadius: reduceBlur ? 12 : 20,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: reduceBlur
                ? navBarInner
                : BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                    child: navBarInner,
                  ),
          ),
        );

        final Widget normalDock = Column(
          key: const ValueKey<String>('normal_floating_dock'),
          mainAxisSize: MainAxisSize.min,
          children: [
            MiniPlayer(
              controller: playbackController,
              songs: songs,
              currentIndex: currentIndex,
              onQueueChanged: onQueueChanged,
              onTap: onOpenNowPlaying,
              enableHero: enableHero,
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(12, 0, 12, bottomMargin),
                child: Row(
                  children: [
                    AnimatedSize(
                      duration: AppMotion.medium,
                      curve: AppMotion.expressiveSpatial,
                      child: (showBackOrb && onBackPressed != null)
                          ? Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: _buildOrb(
                                context: context,
                                icon: Icons.arrow_back_rounded,
                                tooltip: 'Back (hold for root)',
                                onTap: onBackPressed!,
                                onLongPress: onBackLongPressed,
                                reduceBlur: reduceBlur,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    Expanded(child: navPill),
                    if (showDetachedSearch) ...[
                      const SizedBox(width: 8),
                      _buildOrb(
                        context: context,
                        icon: Icons.search_rounded,
                        tooltip: 'Search (hold for filters)',
                        onTap: onSearchPressed!,
                        onLongPress: () =>
                            SearchCategoryManager.showSettingsSheet(context),
                        reduceBlur: reduceBlur,
                        isAccent: true,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );

        final Widget activeChild = (isSelectionMode && selectionDock != null)
            ? KeyedSubtree(
                key: const ValueKey<String>('selection_action_dock'),
                child: selectionDock!,
              )
            : normalDock;

        return AnimatedSwitcher(
          duration: AppMotion.medium,
          switchInCurve: AppMotion.emphasizedDecelerate,
          switchOutCurve: AppMotion.emphasizedAccelerateSmooth,
          transitionBuilder: (child, anim) {
            final slide = Tween<Offset>(
              begin: const Offset(0.0, 0.2),
              end: Offset.zero,
            ).animate(anim);
            return FadeTransition(
              opacity: anim,
              child: SlideTransition(position: slide, child: child),
            );
          },
          child: activeChild,
        );
      },
    );
  }
}

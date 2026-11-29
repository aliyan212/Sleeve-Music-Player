import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:on_audio_query/on_audio_query.dart';
import '../../services/app_state_controller.dart';
import 'floating_bottom_dock.dart';

/// Reserves scrollable space at the bottom of list pages so the last item can
/// be scrolled fully above the mini-player and the navigation dock, which are
/// overlaid on top of the body via `extendBody: true`.
Widget buildBottomBarsGutter(
  BuildContext context, {
  bool includeMiniPlayer = true,
  double extraPadding = 0,
}) {
  const double cardHeight = 80.0;
  const double gutterHeight = cardHeight * 4.0;
  return SliverToBoxAdapter(
    child: SizedBox(height: gutterHeight + extraPadding),
  );
}

/// Legacy compatibility helper delegating directly to [FloatingBottomDock]
/// so any standalone pushed detail routes share the exact same unified dock.
Widget buildDetailBottomBars({
  required BuildContext context,
  required AudioPlayer player,
  required List<SongModel> songs,
  required int? currentIndex,
  required Function(List<SongModel>) onQueueChanged,
  required Function(SongModel) onOpenNowPlaying,
  required int selectedTabIndex,
  required ValueChanged<int> onNavigateTab,
  bool enableHero = false,
}) {
  final canPop = Navigator.of(context).canPop();
  return FloatingBottomDock(
    songs: songs,
    currentIndex: currentIndex,
    onQueueChanged: onQueueChanged,
    onOpenNowPlaying: onOpenNowPlaying,
    selectedTabIndex: selectedTabIndex,
    onNavigateTab: (index) {
      onNavigateTab(index);
      Navigator.of(context).popUntil((route) => route.isFirst);
    },
    enableHero: enableHero,
    showBackOrb: canPop,
    onBackPressed: canPop ? () => Navigator.of(context).maybePop() : null,
    onBackLongPressed: canPop
        ? () => Navigator.of(context).popUntil((route) => route.isFirst)
        : null,
    onSearchPressed: () => AppStateController.instance.openContextualSearch(),
  );
}

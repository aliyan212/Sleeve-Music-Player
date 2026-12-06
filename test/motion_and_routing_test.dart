import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_player/core/motion/app_motion.dart';
import 'package:music_player/services/app_state_controller.dart';
import 'package:music_player/services/playback_controller.dart';
import 'package:music_player/services/settings_service.dart';
import 'package:music_player/ui/shared/alphabetical_bubble_scroller.dart';
import 'package:music_player/widgets/now_playing/now_playing_header.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppStateController.instance.clearDetails();
    AppStateController.instance.selectedTabIndex = 0;
    AppStateController.instance.nowPlayingRouteActive = false;
  });

  group('Depth-aware detail transitions & unified routing', () {
    test('tracks rootToDetail -> nestedPush -> nestedPop -> detailToRoot accurately', () {
      final appState = AppStateController.instance;

      appState.pushDetail(
        const DetailRouteEntry(
          id: 'artist_radiohead',
          title: 'Radiohead',
          content: SizedBox(),
        ),
      );
      expect(appState.detailDepth, 1);
      expect(appState.lastDetailTransition, DetailTransitionKind.rootToDetail);

      appState.pushDetail(
        const DetailRouteEntry(
          id: 'album_in_rainbows',
          title: 'In Rainbows',
          content: SizedBox(),
        ),
      );
      expect(appState.detailDepth, 2);
      expect(appState.lastDetailTransition, DetailTransitionKind.nestedPush);

      expect(appState.popDetail(), isTrue);
      expect(appState.detailDepth, 1);
      expect(appState.currentDetailEntry?.id, 'artist_radiohead');
      expect(appState.lastDetailTransition, DetailTransitionKind.nestedPop);

      expect(appState.popDetail(), isTrue);
      expect(appState.detailDepth, 0);
      expect(appState.lastDetailTransition, DetailTransitionKind.detailToRoot);
    });

    test('selectTab while inside nested detail records tabSwitchExit and clears stack', () {
      final appState = AppStateController.instance;
      appState.pushDetail(
        const DetailRouteEntry(
          id: 'artist_1',
          title: 'Artist',
          content: SizedBox(),
        ),
      );
      appState.pushDetail(
        const DetailRouteEntry(
          id: 'album_1',
          title: 'Album',
          content: SizedBox(),
        ),
      );

      appState.selectTab(2);
      expect(appState.hasDetailPages, isFalse);
      expect(appState.selectedTabIndex, 2);
      expect(appState.lastDetailTransition, DetailTransitionKind.tabSwitchExit);
    });

    testWidgets('InteractiveSheetRoute slides vertically and supports 1:1 drag cancel & dismiss', (tester) async {
      InteractiveSheetRoute<void>? activeRoute;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  final route = AppMotion.queueSheetRoute<void>(
                    const Scaffold(body: Text('Queue Sheet Body')),
                  ) as InteractiveSheetRoute<void>;
                  activeRoute = route;
                  Navigator.of(context).push(route);
                },
                child: const Text('Open Queue'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Queue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      // Mid-transition, FractionalTranslation moves vertically (dx == 0, dy > 0)
      final trans = tester.widget<FractionalTranslation>(
        find.ancestor(
          of: find.text('Queue Sheet Body'),
          matching: find.byType(FractionalTranslation),
        ).first,
      );
      expect(trans.translation.dx, 0.0);
      expect(trans.translation.dy, greaterThan(0.0));

      await tester.pumpAndSettle();
      expect(find.text('Queue Sheet Body'), findsOneWidget);
      expect(activeRoute!.dragProgress, closeTo(1.0, 0.01));

      // Partial drag down + release -> springs smoothly back to 1.0
      activeRoute!.startInteractiveDrag();
      activeRoute!.updateInteractiveDrag(60, 800);
      expect(activeRoute!.dragProgress, closeTo(0.925, 0.01));
      activeRoute!.endInteractiveDrag(velocityPxPerSec: 0, viewportHeight: 800);
      await tester.pumpAndSettle();
      expect(find.text('Queue Sheet Body'), findsOneWidget);
      expect(activeRoute!.dragProgress, closeTo(1.0, 0.01));

      // Drag past dismiss threshold -> pops cleanly
      activeRoute!.startInteractiveDrag();
      activeRoute!.updateInteractiveDrag(260, 800);
      activeRoute!.endInteractiveDrag(velocityPxPerSec: 600, viewportHeight: 800);
      await tester.pumpAndSettle();
      expect(find.text('Queue Sheet Body'), findsNothing);
    });

    testWidgets('dismissModalOverlaysForShellNavigation pops Now Playing cleanly to shell root', (tester) async {
      final appState = AppStateController.instance;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (rootCtx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  appState.nowPlayingRouteActive = true;
                  Navigator.of(rootCtx).push(
                    AppMotion.nowPlayingRoute<void>(
                      Builder(
                        builder: (npCtx) => Scaffold(
                          body: ElevatedButton(
                            onPressed: () {
                              appState.dismissModalOverlaysForShellNavigation(npCtx);
                              appState.pushDetail(
                                const DetailRouteEntry(
                                  id: 'album_from_np',
                                  title: 'Album',
                                  content: SizedBox(),
                                ),
                              );
                            },
                            child: const Text('Go To Album'),
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('Open NP'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open NP'));
      await tester.pumpAndSettle();
      expect(find.text('Go To Album'), findsOneWidget);

      await tester.tap(find.text('Go To Album'));
      await tester.pumpAndSettle();

      expect(appState.nowPlayingRouteActive, isFalse);
      expect(find.text('Go To Album'), findsNothing);
      expect(find.text('Open NP'), findsOneWidget);
      expect(appState.currentDetailEntry?.id, 'album_from_np');
    });

    test('preserves card morphOrigin across push and pop, clearing on tabSwitchExit', () {
      final appState = AppStateController.instance;
      const playlistOrigin = DetailMorphOrigin(
        rect: Rect.fromLTWH(16, 180, 360, 72),
        borderRadius: 22.0,
      );
      const albumOrigin = DetailMorphOrigin(
        rect: Rect.fromLTWH(12, 320, 368, 76),
        borderRadius: 16.0,
      );

      appState.pushDetail(
        const DetailRouteEntry(
          id: 'smart_mostPlayed',
          title: 'Most played',
          content: SizedBox(),
          morphOrigin: playlistOrigin,
        ),
      );
      expect(appState.activeDetailMorphOrigin?.rect, playlistOrigin.rect);

      appState.pushDetail(
        const DetailRouteEntry(
          id: 'album_nested',
          title: 'Nested Album',
          content: SizedBox(),
          morphOrigin: albumOrigin,
        ),
      );
      expect(appState.activeDetailMorphOrigin?.rect, albumOrigin.rect);

      // Popping nested detail collapses back into the popped card's origin
      expect(appState.popDetail(), isTrue);
      expect(appState.activeDetailMorphOrigin?.rect, albumOrigin.rect);

      // Popping root detail collapses back into the root playlist card's origin
      expect(appState.popDetail(), isTrue);
      expect(appState.activeDetailMorphOrigin?.rect, playlistOrigin.rect);

      // Tab switch exit clears morph origin so dismissal is a clean fade/scale
      appState.pushDetail(
        const DetailRouteEntry(
          id: 'playlist_custom',
          title: 'Roadtrip',
          content: SizedBox(),
          morphOrigin: playlistOrigin,
        ),
      );
      appState.selectTab(1);
      expect(appState.activeDetailMorphOrigin, isNull);
    });

    testWidgets('NowPlayingMorphRoute keeps MiniPlayer artwork hidden in flight and restores before dispose without flash', (tester) async {
      NowPlayingMorphRoute<void>? pushedRoute;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  pushedRoute = AppMotion.nowPlayingRoute<void>(
                    Scaffold(
                      body: TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Close NP'),
                      ),
                    ),
                  ) as NowPlayingMorphRoute<void>;
                  Navigator.of(context).push(pushedRoute!);
                },
                child: const Text('Launch NP'),
              ),
            ),
          ),
        ),
      );

      expect(NowPlayingMorphAnchor.hideMiniArtwork.value, isFalse);
      expect(NowPlayingMorphAnchor.hideFullArtwork.value, isFalse);

      await tester.tap(find.text('Launch NP'));
      await tester.pump();
      // Right on install/frame 0 both slots are hidden while flying photo launches
      expect(pushedRoute, isNotNull);
      expect(NowPlayingMorphAnchor.hideMiniArtwork.value, isTrue);
      expect(NowPlayingMorphAnchor.hideFullArtwork.value, isTrue);

      await tester.pumpAndSettle();
      // Settled open: full artwork visible, mini artwork stays hidden underneath
      expect(NowPlayingMorphAnchor.hideFullArtwork.value, isFalse);
      expect(NowPlayingMorphAnchor.hideMiniArtwork.value, isTrue);

      await tester.tap(find.text('Close NP'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      // Mid-close flight: both static slots hidden while flying photo travels
      expect(NowPlayingMorphAnchor.hideFullArtwork.value, isTrue);
      expect(NowPlayingMorphAnchor.hideMiniArtwork.value, isTrue);

      // Track every hideMiniArtwork transition across the final closing frames
      // to guarantee AnimationStatus.dismissed NEVER flips it back to true!
      final endCloseValues = <bool>[];
      void recordMiniFlag() =>
          endCloseValues.add(NowPlayingMorphAnchor.hideMiniArtwork.value);
      NowPlayingMorphAnchor.hideMiniArtwork.addListener(recordMiniFlag);
      try {
        await tester.pumpAndSettle();
      } finally {
        NowPlayingMorphAnchor.hideMiniArtwork.removeListener(recordMiniFlag);
      }
      // Once MiniPlayer unhides near landing, it must never flip back to hidden
      expect(endCloseValues, equals([false]));
      // Completely closed: both flags cleanly reset to visible
      expect(NowPlayingMorphAnchor.hideMiniArtwork.value, isFalse);
      expect(NowPlayingMorphAnchor.hideFullArtwork.value, isFalse);
    });

    testWidgets('NowPlayingMorphRoute closes cleanly without hiding MiniPlayer artwork when lyrics are active', (tester) async {
      NowPlayingMorphAnchor.isLyricsShowing = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push(
                    AppMotion.nowPlayingRoute<void>(
                      Scaffold(
                        body: TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Close Lyrics NP'),
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('Open Lyrics NP'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Lyrics NP'));
      await tester.pumpAndSettle();

      // Switch into lyrics mode before closing
      NowPlayingMorphAnchor.isLyricsShowing = true;
      await tester.tap(find.text('Close Lyrics NP'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      // Closing from lyrics slides down cleanly without hiding MiniPlayer art
      expect(NowPlayingMorphAnchor.hideMiniArtwork.value, isFalse);
      expect(NowPlayingMorphAnchor.hideFullArtwork.value, isFalse);

      await tester.pumpAndSettle();
      NowPlayingMorphAnchor.isLyricsShowing = false;
      expect(find.text('Open Lyrics NP'), findsOneWidget);
    });

    testWidgets('AlphabeticalBubbleScroller computes row-accurate offsets in grid mode', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final letters = <String>[
        'Alpha', 'Amber',
        'Bravo', 'Blue',
        'Charlie', 'Cloud',
        'Delta', 'Dusk',
        'Echo', 'Ember',
        'Foxtrot', 'Frost',
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 400,
              child: AlphabeticalBubbleScroller(
                scrollController: controller,
                itemCount: letters.length,
                headerHeight: 100.0,
                itemHeight: 200.0,
                crossAxisCount: 2,
                sectionKeyOf: (i) => letters[i],
                child: CustomScrollView(
                  controller: controller,
                  slivers: [
                    const SliverToBoxAdapter(child: SizedBox(height: 100)),
                    SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisExtent: 200.0,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => Center(child: Text(letters[index])),
                        childCount: letters.length,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      // Drag to the bottom of the right-edge scrubber rail (section 'F' = idx 10 -> row 5)
      final rail = find.byType(GestureDetector).last;
      final rect = tester.getRect(rail);
      await tester.dragFrom(
        Offset(rect.center.dx, rect.top + 8),
        Offset(0, rect.height - 16),
      );
      await tester.pump();

      // Row 5 -> offset = 100 + 5 * 200 = 1100, clamped to maxScrollExtent (900)
      // (Broken list-mode math would have jumped to 100 + 10 * 200 = 2100.)
      expect(controller.offset, closeTo(controller.position.maxScrollExtent, 1.0));

      // Scroll to row 2 (index 4 = 'Charlie') -> offset = 100 + 2 * 200 = 500
      controller.jumpTo(500.0);
      await tester.pump();
      expect(find.text('Charlie'), findsOneWidget);
    });

    testWidgets('NowPlayingHeader respects Queue/Lyrics visibility toggles and puts Audio Enhancements in 3-dot menu', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await SettingsService.instance.init();
      await SettingsService.instance.setShowNowPlayingQueueButton(false);
      await SettingsService.instance.setShowNowPlayingLyricsButton(false);
      addTearDown(() async {
        await SettingsService.instance.setShowNowPlayingQueueButton(true);
        await SettingsService.instance.setShowNowPlayingLyricsButton(true);
      });

      final player = playbackController.player;
      final song = SongModel({'_id': 1, 'title': 'Test Song', '_data': '/tmp/a.mp3'});

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NowPlayingHeader(
              player: player,
              songs: [song],
              displayedSong: song,
              rawLyrics: null,
              isFullscreenLandscape: false,
              showLyrics: false,
              isDark: true,
              textColorSecondary: Colors.white70,
              iconBgColor: Colors.white10,
              iconFgColor: Colors.white,
              onPop: () {},
              onQueueChanged: (_) {},
              onSetLyricsVisible: (_) {},
              onSetFullscreenLandscape: (_) {},
              onSongUpdated: (_) {},
              onReloadDisplayedSongMetadata: () {},
              onLoadLyrics: () {},
            ),
          ),
        ),
      );

      // Equalizer button is never on the top bar; Queue & Lyrics are hidden by setting
      expect(find.byIcon(Icons.equalizer_rounded), findsNothing);
      expect(find.byIcon(Icons.queue_music_rounded), findsNothing);
      expect(find.byIcon(Icons.lyrics_rounded), findsNothing);

      // Opening 3-dot menu reveals Audio Enhancements and does NOT duplicate Queue/Lyrics
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Audio Enhancements'), findsOneWidget);
      expect(find.text('Queue'), findsNothing);
      expect(find.text('Show lyrics'), findsNothing);
    });

    testWidgets('buildExpressiveDetailTransition slides nested album close to the left', (tester) async {
      final primary = const AlwaysStoppedAnimation<double>(1.0);
      final secondary = const AlwaysStoppedAnimation<double>(0.5);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => AppMotion.buildExpressiveDetailTransition(
                context: context,
                child: const Text('Nested Album Page'),
                primaryAnimation: primary,
                secondaryAnimation: secondary,
                isNested: true,
                isReverse: true,
                isTabSwitchExit: false,
                origin: null,
              ),
            ),
          ),
        ),
      );

      final trans = tester.widget<FractionalTranslation>(
        find
            .ancestor(
              of: find.text('Nested Album Page'),
              matching: find.byType(FractionalTranslation),
            )
            .first,
      );
      expect(trans.translation.dx, lessThan(0.0));
      expect(trans.translation.dy, 0.0);
    });

    testWidgets('InteractiveDetailDismissShell supports 1-to-1 vertical drag cancel & dismiss', (tester) async {
      var dismissed = false;
      var dragActive = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InteractiveDetailDismissShell(
              dismissAxis: Axis.vertical,
              onDragActiveChanged: (v) => dragActive = v,
              onDismissed: () => dismissed = true,
              child: const ColoredBox(
                color: Colors.black,
                child: Center(child: Text('Playlist Detail')),
              ),
            ),
          ),
        ),
      );

      // Small drag down (below threshold) -> springs back, does not dismiss
      final gesture1 = await tester.startGesture(const Offset(200, 120));
      await gesture1.moveBy(const Offset(0, 60));
      await tester.pump();
      expect(dragActive, isTrue);
      await gesture1.up();
      await tester.pumpAndSettle();
      expect(dismissed, isFalse);
      expect(dragActive, isFalse);

      // Large drag down (past 24% threshold) -> glides off and invokes onDismissed
      final gesture2 = await tester.startGesture(const Offset(200, 100));
      await gesture2.moveBy(const Offset(0, 260));
      await tester.pump();
      await gesture2.up();
      await tester.pumpAndSettle();
      expect(dismissed, isTrue);
    });

    testWidgets('InteractiveDetailDismissShell supports 1-to-1 horizontal left swipe dismiss for nested pages', (tester) async {
      var dismissed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InteractiveDetailDismissShell(
              dismissAxis: Axis.horizontal,
              onDismissed: () => dismissed = true,
              child: const ColoredBox(
                color: Colors.black,
                child: Center(child: Text('Nested Album Detail')),
              ),
            ),
          ),
        ),
      );

      // Swipe right must NOT dismiss nested detail
      final rightSwipe = await tester.startGesture(const Offset(100, 200));
      await rightSwipe.moveBy(const Offset(260, 0));
      await tester.pump();
      await rightSwipe.up();
      await tester.pumpAndSettle();
      expect(dismissed, isFalse);

      // Swipe left past threshold glides off left and dismisses
      final leftSwipe = await tester.startGesture(const Offset(360, 200));
      await leftSwipe.moveBy(const Offset(-280, 0));
      await tester.pump();
      await leftSwipe.up();
      await tester.pumpAndSettle();
      expect(dismissed, isTrue);
    });
  });
}

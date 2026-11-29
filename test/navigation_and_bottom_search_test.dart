import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_player/data/models/app_tab.dart';
import 'package:music_player/data/models/sort_mode.dart';
import 'package:music_player/services/app_state_controller.dart';
import 'package:music_player/services/mixins/navigation_state_mixin.dart';
import 'package:music_player/services/settings_service.dart';
import 'package:music_player/ui/shared/floating_bottom_dock.dart';
import 'package:music_player/ui/shared/sleeve_detail_scaffold.dart';
import 'package:music_player/widgets/search/app_search_view.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService.instance.setDetachedSearchOrb(true);
    AppStateController.instance.clearDetails();
    AppStateController.instance.detailSelectionDock.value = null;
    await AppStateController.instance.updateActiveTabs(AppTab.defaultTabs);
  });

  group('Bottom search & AppTab configuration', () {
    test('AppTab.search parses cleanly while preserving 5-tab default', () {
      expect(AppTab.defaultTabs.length, 5);
      expect(AppTab.defaultTabs.contains(AppTab.search), isFalse);
      expect(AppTab.fromStorageKey('search'), AppTab.search);
      expect(AppTab.search.label, 'Search');

      final custom = AppTab.parseList(['songs', 'albums', 'search']);
      expect(custom, [AppTab.songs, AppTab.albums, AppTab.search]);
    });

    test('SettingsService.detachedSearchOrb defaults to true and persists', () async {
      expect(SettingsService.instance.detachedSearchOrb, isTrue);
      await SettingsService.instance.setDetachedSearchOrb(false);
      expect(SettingsService.instance.detachedSearchOrb, isFalse);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('detached_search_orb_v1'), isFalse);

      await SettingsService.instance.setDetachedSearchOrb(true);
      expect(SettingsService.instance.detachedSearchOrb, isTrue);
    });

    test('SortMode provides concise labels for SleeveTabControlStrip', () {
      for (final mode in SortMode.values) {
        expect(mode.label.trim().isNotEmpty, isTrue);
      }
    });
  });

  group('Multi-level in-shell DetailRouteEntry stack', () {
    test('pushDetail, popDetail, clearDetails, and duplicate guard work properly', () {
      final appState = AppStateController.instance;
      expect(appState.hasDetailPages, isFalse);
      expect(appState.detailDepth, 0);
      expect(appState.inlineDetailContent, isNull);

      const artistWidget = SizedBox(key: ValueKey('artist_detail'));
      const albumWidget = SizedBox(key: ValueKey('album_detail'));

      appState.pushDetail(
        const DetailRouteEntry(
          id: 'artist_1',
          title: 'Daft Punk',
          content: artistWidget,
        ),
      );
      expect(appState.hasDetailPages, isTrue);
      expect(appState.detailDepth, 1);
      expect(appState.currentDetailEntry?.id, 'artist_1');
      expect(appState.inlineDetailContent, same(artistWidget));

      // Duplicate top entry ID is ignored
      appState.pushDetail(
        const DetailRouteEntry(
          id: 'artist_1',
          title: 'Daft Punk',
          content: artistWidget,
        ),
      );
      expect(appState.detailDepth, 1);

      // Push level 2 (Artist -> Album)
      appState.pushDetail(
        const DetailRouteEntry(
          id: 'album_1',
          title: 'Discovery',
          content: albumWidget,
          contextualSearchFilter: SearchFilter.tracks,
          scopeLabel: 'Discovery',
        ),
      );
      expect(appState.detailDepth, 2);
      expect(appState.currentDetailEntry?.id, 'album_1');
      expect(appState.inlineDetailContent, same(albumWidget));

      // Pop level 2 returns to Artist (level 1)
      expect(appState.popDetail(), isTrue);
      expect(appState.detailDepth, 1);
      expect(appState.currentDetailEntry?.id, 'artist_1');
      expect(appState.inlineDetailContent, same(artistWidget));

      // Pop level 1 empties stack
      expect(appState.popDetail(), isTrue);
      expect(appState.hasDetailPages, isFalse);
      expect(appState.popDetail(), isFalse);
    });

    test('selectTab clears detail stack and embedded detailSelectionDock', () {
      final appState = AppStateController.instance;
      appState.pushDetail(
        const DetailRouteEntry(
          id: 'genre_rock',
          title: 'Rock',
          content: SizedBox(),
        ),
      );
      appState.detailSelectionDock.value = const SizedBox();
      expect(appState.hasDetailPages, isTrue);

      appState.selectTab(1);
      expect(appState.hasDetailPages, isFalse);
      expect(appState.detailSelectionDock.value, isNull);
    });

    test('legacy inlineDetailContent setter remains backward-compatible', () {
      final appState = AppStateController.instance;
      const legacyWidget = SizedBox(key: ValueKey('legacy'));
      appState.inlineDetailContent = legacyWidget;
      expect(appState.hasDetailPages, isTrue);
      expect(appState.detailDepth, 1);
      expect(appState.inlineDetailContent, same(legacyWidget));

      appState.inlineDetailContent = null;
      expect(appState.hasDetailPages, isFalse);
      expect(appState.inlineDetailContent, isNull);
    });
  });

  group('FloatingBottomDock widget behavior', () {
    testWidgets('shows Detached Search Orb and invokes onSearchPressed', (tester) async {
      var searchTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: FloatingBottomDock(
              songs: const [],
              currentIndex: null,
              onQueueChanged: (_) {},
              onOpenNowPlaying: (_) {},
              selectedTabIndex: 0,
              onNavigateTab: (_) {},
              onSearchPressed: () => searchTapped = true,
            ),
          ),
        ),
      );

      final searchOrb = find.byTooltip('Search (hold for filters)');
      expect(searchOrb, findsOneWidget);

      await tester.tap(searchOrb);
      await tester.pump();
      expect(searchTapped, isTrue);
    });

    testWidgets('auto-hides Detached Search Orb when AppTab.search is inside nav pill', (tester) async {
      await AppStateController.instance.updateActiveTabs([
        AppTab.songs,
        AppTab.albums,
        AppTab.search,
      ]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: FloatingBottomDock(
              songs: const [],
              currentIndex: null,
              onQueueChanged: (_) {},
              onOpenNowPlaying: (_) {},
              selectedTabIndex: 0,
              onNavigateTab: (_) {},
              onSearchPressed: () {},
            ),
          ),
        ),
      );

      expect(find.byTooltip('Search (hold for filters)'), findsNothing);
      expect(find.text('Search'), findsOneWidget);
    });

    testWidgets('renders Back Orb on detail pages and handles tap + long-press', (tester) async {
      var backTapped = false;
      var backLongPressed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: FloatingBottomDock(
              songs: const [],
              currentIndex: null,
              onQueueChanged: (_) {},
              onOpenNowPlaying: (_) {},
              selectedTabIndex: 0,
              onNavigateTab: (_) {},
              showBackOrb: true,
              onBackPressed: () => backTapped = true,
              onBackLongPressed: () => backLongPressed = true,
              onSearchPressed: () {},
            ),
          ),
        ),
      );

      final backOrb = find.byTooltip('Back (hold for root)');
      expect(backOrb, findsOneWidget);

      await tester.tap(backOrb);
      await tester.pump();
      expect(backTapped, isTrue);

      await tester.longPress(backOrb);
      await tester.pump();
      expect(backLongPressed, isTrue);
    });

    testWidgets('morphs into SelectionActionDock during multi-select mode', (tester) async {
      var queueTapped = false;
      var cancelTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: FloatingBottomDock(
              songs: const [],
              currentIndex: null,
              onQueueChanged: (_) {},
              onOpenNowPlaying: (_) {},
              selectedTabIndex: 0,
              onNavigateTab: (_) {},
              isSelectionMode: true,
              selectionDock: SelectionActionDock(
                onCancel: () => cancelTapped = true,
                actions: [
                  SelectionDockAction(
                    icon: Icons.queue_music_rounded,
                    label: 'Queue',
                    onPressed: () => queueTapped = true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('Queue'), findsOneWidget);
      expect(find.byTooltip('Search (hold for filters)'), findsNothing);

      await tester.tap(find.text('Queue'));
      await tester.pump();
      expect(queueTapped, isTrue);

      await tester.tap(find.byTooltip('Cancel selection'));
      await tester.pump();
      expect(cancelTapped, isTrue);
    });
  });

  group('Bottom-anchored AppSearchView & SleeveDetailScaffold', () {
    testWidgets('AppSearchView anchors search input at bottom and toggles contextual scope', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final scopedSong = SongModel({
        '_id': 501,
        'title': 'Neon Drift',
        'artist': 'Synthwave',
        'album': 'Night Drive',
        'duration': 210000,
        '_data': '/music/neon_drift.mp3',
      });
      final libraryOnlySong = SongModel({
        '_id': 502,
        'title': 'Neon Horizon',
        'artist': 'Other Artist',
        'album': 'Dawn',
        'duration': 195000,
        '_data': '/music/neon_horizon.mp3',
      });

      AppStateController.instance.songs = [scopedSong, libraryOnlySong];
      AppStateController.instance.recomputeLibraryStructure();

      await tester.pumpWidget(
        MaterialApp(
          home: AppSearchView(
            initialQuery: 'Neon',
            bottomAnchored: true,
            scopedSongs: [scopedSong],
            scopeLabel: 'Night Drive',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // SearchBar should be anchored in the lower half of the viewport
      final searchBarRect = tester.getRect(find.byType(SearchBar));
      expect(searchBarRect.center.dy, greaterThan(600));

      // Scoped chip is visible and active by default -> only scopedSong matches
      final scopeChip = find.widgetWithText(FilterChip, 'Night Drive');
      expect(scopeChip, findsOneWidget);
      expect(find.text('Neon Drift'), findsOneWidget);
      expect(find.text('Neon Horizon'), findsNothing);

      // Tap scope chip to expand search to full library
      await tester.tap(scopeChip);
      await tester.pumpAndSettle();
      expect(find.text('Neon Drift'), findsOneWidget);
      expect(find.text('Neon Horizon'), findsOneWidget);
    });

    testWidgets('SleeveDetailHeader renders consistent actions and metadata pill', (tester) async {
      var played = false;
      var shuffled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SleeveDetailHeader(
                artwork: const ColoredBox(color: Colors.blue),
                title: 'Discovery',
                metaText: '14 tracks • 60m',
                onPlay: () => played = true,
                onShuffle: () => shuffled = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Discovery'), findsOneWidget);
      expect(find.text('14 tracks • 60m'), findsOneWidget);

      await tester.tap(find.text('Play'));
      await tester.pump();
      expect(played, isTrue);

      await tester.tap(find.text('Shuffle'));
      await tester.pump();
      expect(shuffled, isTrue);
    });
  });
}

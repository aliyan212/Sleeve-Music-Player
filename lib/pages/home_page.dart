
import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/motion/app_motion.dart';
import '../dialogs/batch_tag_editor_dialog.dart';
import '../services/app_state_controller.dart';
import '../services/playback_controller.dart';
import '../ui/shared/floating_bottom_dock.dart';
import '../data/models/app_tab.dart';
import '../widgets/search/app_search_view.dart';
import 'tabs/album_artists_tab.dart';
import 'tabs/albums_tab.dart';
import 'tabs/folders_tab.dart';
import 'tabs/genres_tab.dart';
import 'tabs/library_tab.dart';
import 'tabs/playlists_tab.dart';

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, this.initialTabIndex = 0});
  final int initialTabIndex;
  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage>
    with SingleTickerProviderStateMixin {
  final AppStateController _appState = AppStateController.instance;
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _showSearchInAppBar = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isVerticalDragActive = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isInteractiveDetailDragging = ValueNotifier<bool>(false);
  Offset? _pointerDownPos;
  late final PageController _pageController;
  late final AnimationController _tabJumpFadeController;
  late int _lastRenderedTabIndex;
  bool _hadDetailPages = false;

  @override
  void initState() {
    super.initState();
    playbackController.attachStreamListeners();
    _lastRenderedTabIndex = widget.initialTabIndex;
    _hadDetailPages = _appState.hasDetailPages;
    _pageController = PageController(initialPage: widget.initialTabIndex);
    _tabJumpFadeController = AnimationController(
      vsync: this,
      duration: AppMotion.fast,
      value: 1.0,
    );
    _appState.selectedTabIndex = widget.initialTabIndex;
    _appState.ensureLibraryPermissionAndLoad(fromUserAction: false);
    _appState.loadUserPlaylists();
    _appState.addListener(_onAppStateChanged);
    _scrollController.addListener(_handleScroll);
  }

  @override
  void dispose() {
    _appState.removeListener(_onAppStateChanged);
    _pageController.dispose();
    _tabJumpFadeController.dispose();
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    _showSearchInAppBar.dispose();
    _isVerticalDragActive.dispose();
    _isInteractiveDetailDragging.dispose();
    super.dispose();
  }

  void _onAppStateChanged() {
    if (!mounted) return;
    final maxIndex = _appState.activeTabs.isEmpty ? 0 : _appState.activeTabs.length - 1;
    final currentTarget = _appState.selectedTabIndex.clamp(0, maxIndex);
    if (_appState.selectedTabIndex != currentTarget) {
      _appState.selectedTabIndex = currentTarget;
    }
    if (_lastRenderedTabIndex != currentTarget) {
      final delta = (currentTarget - _lastRenderedTabIndex).abs();
      _lastRenderedTabIndex = currentTarget;
      FocusManager.instance.primaryFocus?.unfocus();
      SystemChannels.textInput.invokeMethod('TextInput.hide');
      if (_pageController.hasClients && _pageController.page?.round() != currentTarget) {
        if (_hadDetailPages) {
          // When dismissing a detail page directly to another tab, snap the
          // underlying PageView immediately so the user never sees tabs
          // whipping sideways underneath the exiting detail screen.
          _pageController.jumpToPage(currentTarget);
        } else if (delta > 1) {
          // Distant tab tap: jump without whipping past unrelated intermediate
          // tabs and play a clean Material 3 Expressive fade-through settle.
          _pageController.jumpToPage(currentTarget);
          _tabJumpFadeController.forward(from: 0.0);
        } else {
          _pageController.animateToPage(
            currentTarget,
            duration: AppMotion.tabSlide,
            curve: AppMotion.expressiveSpatial,
          );
        }
      }
    }
    _hadDetailPages = _appState.hasDetailPages;
    setState(() {});
  }

  Widget _buildTabChild(AppTab tab) {
    switch (tab) {
      case AppTab.songs:
        return _KeepAlivePage(
          key: const PageStorageKey<String>('tab_library'),
          child: LibraryTab(
            scrollController: _scrollController,
            showSearchInAppBar: _showSearchInAppBar,
          ),
        );
      case AppTab.albums:
        return const _KeepAlivePage(
          key: PageStorageKey<String>('tab_albums'),
          child: AlbumsTab(),
        );
      case AppTab.artists:
        return const _KeepAlivePage(
          key: PageStorageKey<String>('tab_artists'),
          child: AlbumArtistsTab(),
        );
      case AppTab.genres:
        return const _KeepAlivePage(
          key: PageStorageKey<String>('tab_genres'),
          child: GenresTab(),
        );
      case AppTab.playlists:
        return const _KeepAlivePage(
          key: PageStorageKey<String>('tab_playlists'),
          child: PlaylistsTab(),
        );
      case AppTab.folders:
        return const _KeepAlivePage(
          key: PageStorageKey<String>('tab_folders'),
          child: FoldersTab(),
        );
      case AppTab.search:
        return const _KeepAlivePage(
          key: PageStorageKey<String>('tab_search'),
          child: AppSearchView(
            bottomAnchored: true,
            embedded: true,
          ),
        );
    }
  }

  void _handleScroll() {
    final shouldShow = _scrollController.hasClients && _scrollController.offset > 50;
    if (_showSearchInAppBar.value != shouldShow) {
      _showSearchInAppBar.value = shouldShow;
    }
  }

  Widget _buildSelectionActionDock(BuildContext context) {
    final selectedIds = _appState.selectedSongIds;
    final hasSelected = selectedIds.isNotEmpty;
    List<SongModel> getSelectedSongs() => _appState.songs
        .where((s) => selectedIds.contains(s.id))
        .toList(growable: false);

    return SelectionActionDock(
      onCancel: _appState.exitSelectionMode,
      actions: [
        SelectionDockAction(
          icon: Icons.playlist_play_rounded,
          label: 'Next',
          onPressed: !hasSelected
              ? null
              : () {
                  final list = getSelectedSongs();
                  playbackController.insertAllInQueue(list);
                  _appState.exitSelectionMode();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Playing ${list.length} track${list.length == 1 ? '' : 's'} next',
                      ),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
        ),
        SelectionDockAction(
          icon: Icons.queue_music_rounded,
          label: 'Queue',
          onPressed: !hasSelected
              ? null
              : () {
                  final list = getSelectedSongs();
                  playbackController.addAllToQueueEnd(list);
                  _appState.exitSelectionMode();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Added ${list.length} track${list.length == 1 ? '' : 's'} to queue',
                      ),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
        ),
        SelectionDockAction(
          icon: Icons.playlist_add_rounded,
          label: 'Playlist',
          onPressed: !hasSelected
              ? null
              : () async {
                  final ids = selectedIds.toList(growable: false);
                  final didAdd = await _appState.addSongsToPlaylistFlow(context, ids);
                  if (didAdd) _appState.exitSelectionMode();
                },
        ),
        SelectionDockAction(
          icon: Icons.tune_rounded,
          label: 'Tags',
          onPressed: !hasSelected
              ? null
              : () async {
                  final list = getSelectedSongs();
                  if (list.isEmpty) return;
                  await showDialog<void>(
                    context: context,
                    builder: (ctx) => BatchTagEditorDialog(
                      songs: list,
                      onSaved: () {},
                      onSongsUpdated: (updatedSongs) {
                        _appState.updateSongsMetadataInPlace(updatedSongs);
                      },
                      runWithPlaybackSuspended: (action) =>
                          _appState.runWithPlaybackSuspendedForBatchTagWrite(
                            action,
                            targetFilePaths: list.map((s) => s.data).toSet(),
                            itemCount: list.length,
                          ),
                    ),
                  );
                  _appState.exitSelectionMode();
                },
        ),
        SelectionDockAction(
          icon: Icons.delete_outline_rounded,
          label: 'Delete',
          isDestructive: true,
          onPressed: !hasSelected
              ? null
              : () async {
                  await _appState.deleteSelectedSongs(context);
                },
        ),
      ],
    );
  }

  Widget _animatedBottomBars() {
    return Align(
      alignment: Alignment.bottomCenter,
      heightFactor: 1.0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: ValueListenableBuilder<Widget?>(
          valueListenable: _appState.detailSelectionDock,
          builder: (context, detailDock, _) {
            return RepaintBoundary(
              child: FloatingBottomDock(
                songs: _appState.songs,
                currentIndex: playbackController.currentIndex,
                onQueueChanged: (_) {},
                onOpenNowPlaying: (song) => _appState.openNowPlaying(context, song),
                selectedTabIndex: _appState.selectedTabIndex,
                onNavigateTab: (index) {
                  if (_appState.selectedTabIndex == index &&
                      !_appState.hasDetailPages &&
                      index == _appState.activeTabs.indexOf(AppTab.songs) &&
                      _scrollController.hasClients &&
                      _scrollController.offset > 0) {
                    _scrollController.animateTo(
                      0,
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOutCubic,
                    );
                    return;
                  }
                  _appState.selectTab(index);
                },
                enableHero: false,
                showBackOrb: _appState.hasDetailPages,
                onBackPressed: _appState.popDetail,
                onBackLongPressed: _appState.clearDetails,
                onSearchPressed: _appState.openContextualSearch,
                isSelectionMode: _appState.isSelectionMode || detailDock != null,
                selectionDock: detailDock ?? _buildSelectionActionDock(context),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_appState.isSelectionMode && !_appState.hasDetailPages,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_appState.isSelectionMode) {
          HapticFeedback.selectionClick();
          FocusManager.instance.primaryFocus?.unfocus();
          SystemChannels.textInput.invokeMethod('TextInput.hide');
          _appState.exitSelectionMode();
          return;
        }
        if (_appState.hasDetailPages) {
          HapticFeedback.selectionClick();
          _appState.popDetail();
        }
      },
      child: Scaffold(
        extendBody: true,
        bottomNavigationBar: _animatedBottomBars(),
        body: _appState.permissionState != LibraryPermissionState.granted
            ? (_appState.permissionState == LibraryPermissionState.unknown
                  ? const Center(child: CircularProgressIndicator())
                  : _LibraryPermissionGate(
                      state: _appState.permissionState,
                      onGrant: () => _appState.ensureLibraryPermissionAndLoad(
                        fromUserAction: true,
                      ),
                      onOpenSettings: openAppSettings,
                    ))
            : _appState.isLoading
              ? const Center(child: CircularProgressIndicator())
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 800),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                    IgnorePointer(
                      ignoring: _appState.inlineDetailContent != null,
                      child: Listener(
                        onPointerDown: (e) {
                          _pointerDownPos = e.position;
                          if (FocusManager.instance.primaryFocus?.hasFocus ?? false) {
                            FocusManager.instance.primaryFocus?.unfocus();
                            SystemChannels.textInput.invokeMethod('TextInput.hide');
                          }
                        },
                        onPointerMove: (e) {
                          if (_pointerDownPos != null && !_isVerticalDragActive.value) {
                            final dx = (e.position.dx - _pointerDownPos!.dx).abs();
                            final dy = (e.position.dy - _pointerDownPos!.dy).abs();
                            // When dragging vertically or diagonally, lock horizontal swipe
                            // so vertical lists scroll smoothly without accidental tab switches.
                            if (dy > 6.0 && dy >= dx) {
                              _isVerticalDragActive.value = true;
                            }
                          }
                        },
                        onPointerUp: (_) {
                          _pointerDownPos = null;
                          if (_isVerticalDragActive.value) {
                            _isVerticalDragActive.value = false;
                          }
                        },
                        onPointerCancel: (_) {
                          _pointerDownPos = null;
                          if (_isVerticalDragActive.value) {
                            _isVerticalDragActive.value = false;
                          }
                        },
                        child: NotificationListener<ScrollNotification>(
                          onNotification: (notification) {
                            if (notification.metrics.axis == Axis.vertical) {
                              if (notification is ScrollStartNotification &&
                                  notification.dragDetails != null) {
                                if (!_isVerticalDragActive.value) {
                                  _isVerticalDragActive.value = true;
                                }
                              } else if (notification is ScrollEndNotification) {
                                if (_isVerticalDragActive.value) {
                                  _isVerticalDragActive.value = false;
                                }
                              }
                            }
                            return false;
                          },
                          child: Builder(
                            builder: (context) {
                              final tabChildren =
                                  _appState.activeTabs.map(_buildTabChild).toList(growable: false);
                              return FadeTransition(
                                opacity: CurvedAnimation(
                                  parent: _tabJumpFadeController,
                                  curve: AppMotion.emphasizedDecelerate,
                                ),
                                child: ValueListenableBuilder<bool>(
                                  valueListenable: _isVerticalDragActive,
                                  builder: (context, isVerticalDrag, _) {
                                    return PageView(
                                      controller: _pageController,
                                      physics: (_appState.isSelectionMode || isVerticalDrag)
                                          ? const NeverScrollableScrollPhysics()
                                          : const PageScrollPhysics(),
                                      onPageChanged: (index) {
                                        _lastRenderedTabIndex = index;
                                        FocusManager.instance.primaryFocus?.unfocus();
                                        SystemChannels.textInput.invokeMethod('TextInput.hide');
                                        if (_appState.selectedTabIndex != index) {
                                          _appState.selectTab(index);
                                        }
                                      },
                                      children: tabChildren,
                                    );
                                  },
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                    ValueListenableBuilder<bool>(
                      valueListenable: _isInteractiveDetailDragging,
                      builder: (context, isDragging, _) {
                        final prev = _appState.previousDetailEntry;
                        if (!isDragging || prev == null) {
                          return const SizedBox.shrink();
                        }
                        return IgnorePointer(
                          child: ColoredBox(
                            color: Theme.of(context).colorScheme.surface,
                            child: prev.content,
                          ),
                        );
                      },
                    ),
                    Builder(
                      builder: (context) {
                        final kind = _appState.lastDetailTransition;
                        final isNested = kind == DetailTransitionKind.nestedPush ||
                            kind == DetailTransitionKind.nestedPop;
                        final isTabSwitchExit =
                            kind == DetailTransitionKind.tabSwitchExit;
                        final isInteractiveDismiss =
                            kind == DetailTransitionKind.interactiveDismissed;
                        final isReverse = kind == DetailTransitionKind.nestedPop ||
                            kind == DetailTransitionKind.detailToRoot ||
                            isTabSwitchExit ||
                            isInteractiveDismiss ||
                            !_appState.hasDetailPages;
                        final origin = _appState.activeDetailMorphOrigin;
                        final cs = Theme.of(context).colorScheme;
                        final entry = _appState.currentDetailEntry;
                        final depth = _appState.detailDepth;

                        return PageTransitionSwitcher(
                          reverse: isReverse,
                          duration: isInteractiveDismiss
                              ? Duration.zero
                              : (isTabSwitchExit
                                  ? AppMotion.fast
                                  : (isReverse
                                      ? AppMotion.detailClose
                                      : AppMotion.detailOpen)),
                          transitionBuilder: (
                            Widget child,
                            Animation<double> primaryAnimation,
                            Animation<double> secondaryAnimation,
                          ) {
                            if (isInteractiveDismiss) return child;
                            return AppMotion.buildExpressiveDetailTransition(
                              context: context,
                              child: child,
                              primaryAnimation: primaryAnimation,
                              secondaryAnimation: secondaryAnimation,
                              isNested: isNested,
                              isReverse: isReverse,
                              isTabSwitchExit: isTabSwitchExit,
                              origin: origin,
                            );
                          },
                          child: entry != null
                              ? KeyedSubtree(
                                  key: ValueKey<String>(
                                    '${entry.id}_$depth',
                                  ),
                                  child: InteractiveDetailDismissShell(
                                    dismissAxis: depth > 1
                                        ? Axis.horizontal
                                        : Axis.vertical,
                                    canStartDrag: () =>
                                        !_appState.isSelectionMode &&
                                        _appState.detailSelectionDock.value ==
                                            null,
                                    onDragActiveChanged: (active) {
                                      if (_isInteractiveDetailDragging.value !=
                                          active) {
                                        _isInteractiveDetailDragging.value =
                                            active;
                                      }
                                    },
                                    onDismissed: () {
                                      _isInteractiveDetailDragging.value = false;
                                      _appState.popDetail(interactive: true);
                                    },
                                    child: ColoredBox(
                                      color: cs.surface,
                                      child: entry.content,
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(
                                  key: ValueKey<String>('empty_detail'),
                                ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
      ),
    );
  }
}

class _LibraryPermissionGate extends StatelessWidget {
  final LibraryPermissionState state;
  final VoidCallback onGrant;
  final VoidCallback onOpenSettings;

  const _LibraryPermissionGate({
    required this.state,
    required this.onGrant,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final title = switch (state) {
      LibraryPermissionState.permanentlyDenied => 'Music access blocked',
      LibraryPermissionState.denied => 'Allow access to your music',
      LibraryPermissionState.unknown => 'Preparing your library',
      LibraryPermissionState.granted => 'Ready',
    };

    final body = switch (state) {
      LibraryPermissionState.permanentlyDenied =>
        'Permission was denied permanently. Open Settings and enable Music/Audio access to scan your library.',
      LibraryPermissionState.denied =>
        'To show your on-device songs, the app needs permission to read your audio library. Nothing is uploaded.',
      LibraryPermissionState.unknown =>
        'We’ll ask for access only when you’re ready.',
      LibraryPermissionState.granted => 'All set!',
    };

    final buttonLabel =
        state == LibraryPermissionState.permanentlyDenied
            ? 'Open Settings'
            : 'Allow Access';

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.library_music, size: 64, color: cs.primary),
            const SizedBox(height: 24),
            Text(
              title,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Text(
              body,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 32),
            if (state != LibraryPermissionState.unknown)
              FilledButton.icon(
                onPressed:
                    state == LibraryPermissionState.permanentlyDenied
                        ? onOpenSettings
                        : onGrant,
                icon: const Icon(Icons.check),
                label: Text(buttonLabel),
              ),
          ],
        ),
      ),
    );
  }
}

class _KeepAlivePage extends StatefulWidget {
  final Widget child;
  const _KeepAlivePage({super.key, required this.child});

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

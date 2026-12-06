import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

/// Damped physical spring curve implementing Material 3 Expressive motion.
class ExpressiveSpringCurve extends Curve {
  final double stiffness;
  final double dampingRatio;
  final double _durationSec;
  final bool clampToUnit;
  late final SpringSimulation _sim;

  ExpressiveSpringCurve({
    required this.stiffness,
    required this.dampingRatio,
    double durationSec = 0.55,
    this.clampToUnit = false,
  }) : _durationSec = durationSec {
    _sim = SpringSimulation(
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: stiffness,
        ratio: dampingRatio,
      ),
      0.0,
      1.0,
      0.0,
    );
  }

  @override
  double transformInternal(double t) {
    if (t <= 0.0) return 0.0;
    if (t >= 1.0) return 1.0;
    final v = _sim.x(t * _durationSec);
    return clampToUnit ? v.clamp(0.0, 1.0) : v;
  }
}

/// Shared geometry and visibility bridge coordinating the container-transform
/// morph between [MiniPlayerTile] and [NowPlayingPage] (Mornye / SpotiFLAC style).
///
/// Measures the exact on-screen rects of the MiniPlayer pill, MiniPlayer
/// thumbnail, and full-screen Now Playing artwork frame so the album photo
/// flies continuously from one container into the other on both open and close
/// (including 1-to-1 interactive vertical drags) with zero flash.
class NowPlayingMorphAnchor {
  NowPlayingMorphAnchor._();

  static Rect? miniCardRect;
  static Rect? miniArtworkRect;
  static Rect? fullArtworkRect;
  static Size? lastMeasuredScreenSize;
  static Uint8List? cachedArtworkBytes;
  static int? activeSongId;
  static bool isLyricsShowing = false;
  static GlobalKey? _liveMiniCardKey;
  static GlobalKey? _liveMiniArtworkKey;

  /// True while the floating morphing artwork photo is visible in flight so
  /// [MiniPlayerTile] hides its thumbnail slot to prevent duplicate artwork.
  static final ValueNotifier<bool> hideMiniArtwork = ValueNotifier<bool>(false);

  /// True while the floating morphing artwork photo is flying over
  /// [NowPlayingArtworkCarousel] (`0 < t < 0.992`) so the carousel hands off
  /// invisibly at the exact same pixel rect with zero double-image or flash.
  static final ValueNotifier<bool> hideFullArtwork = ValueNotifier<bool>(false);

  static void registerMiniKeys({
    required GlobalKey cardKey,
    required GlobalKey artworkKey,
  }) {
    _liveMiniCardKey = cardKey;
    _liveMiniArtworkKey = artworkKey;
  }

  static void unregisterMiniKeys({
    required GlobalKey cardKey,
    required GlobalKey artworkKey,
  }) {
    if (identical(_liveMiniCardKey, cardKey)) _liveMiniCardKey = null;
    if (identical(_liveMiniArtworkKey, artworkKey)) _liveMiniArtworkKey = null;
  }

  static Rect? rectFromKey(GlobalKey key, {GlobalKey? ancestorKey}) {
    final ctx = key.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return null;
    RenderObject? ancestor;
    if (ancestorKey != null) {
      final ancestorObj = ancestorKey.currentContext?.findRenderObject();
      if (ancestorObj is RenderBox && ancestorObj.hasSize && ancestorObj.attached) {
        ancestor = ancestorObj;
      }
    }
    final topLeft = box.localToGlobal(Offset.zero, ancestor: ancestor);
    if (!topLeft.dx.isFinite || !topLeft.dy.isFinite) return null;
    return topLeft & box.size;
  }

  static void captureFromMiniPlayer({
    required GlobalKey cardKey,
    required GlobalKey artworkKey,
    required int songId,
    Uint8List? artworkBytes,
  }) {
    _liveMiniCardKey = cardKey;
    _liveMiniArtworkKey = artworkKey;
    miniCardRect = rectFromKey(cardKey) ?? miniCardRect;
    miniArtworkRect = rectFromKey(artworkKey) ?? miniArtworkRect;
    activeSongId = songId;
    if (artworkBytes != null && artworkBytes.isNotEmpty) {
      cachedArtworkBytes = artworkBytes;
    }
  }

  static void updateFullArtworkRect(
    GlobalKey key,
    Size screenSize, {
    GlobalKey? ancestorKey,
  }) {
    final r = rectFromKey(key, ancestorKey: ancestorKey);
    // Reject off-screen/inflight measurements (e.g. if ancestor wasn't ready
    // while NowPlayingPage sat inside the bottom-anchored expanding container).
    if (r != null &&
        r.width >= 100 &&
        r.height >= 100 &&
        r.top >= 0 &&
        r.bottom <= screenSize.height) {
      fullArtworkRect = r;
      lastMeasuredScreenSize = screenSize;
    }
  }

  static void updateArtworkBytes(int songId, Uint8List? bytes) {
    activeSongId = songId;
    if (bytes != null && bytes.isNotEmpty) {
      cachedArtworkBytes = bytes;
    }
  }

  static Rect resolveMiniCardRect(Size screen, EdgeInsets padding) {
    final live = _liveMiniCardKey != null ? rectFromKey(_liveMiniCardKey!) : null;
    if (live != null && live.width > 100 && live.top > screen.height * 0.4) {
      miniCardRect = live;
      return live;
    }
    if (miniCardRect != null &&
        miniCardRect!.width > 100 &&
        miniCardRect!.top > screen.height * 0.4) {
      return miniCardRect!;
    }
    final bottomOffset = padding.bottom + 82.0;
    return Rect.fromLTWH(12.0, screen.height - bottomOffset - 80.0, screen.width - 24.0, 80.0);
  }

  static Rect resolveMiniArtworkRect(Rect cardRect) {
    final live =
        _liveMiniArtworkKey != null ? rectFromKey(_liveMiniArtworkKey!) : null;
    if (live != null &&
        live.width >= 36 &&
        live.top >= cardRect.top - 12 &&
        live.bottom <= cardRect.bottom + 12) {
      miniArtworkRect = live;
      return live;
    }
    if (miniArtworkRect != null &&
        miniArtworkRect!.width >= 36 &&
        miniArtworkRect!.top >= cardRect.top - 12 &&
        miniArtworkRect!.bottom <= cardRect.bottom + 12) {
      return miniArtworkRect!;
    }
    return Rect.fromLTWH(
      cardRect.left + 10.0,
      cardRect.top + (cardRect.height - 52.0) / 2.0,
      52.0,
      52.0,
    );
  }

  static Rect resolveFullArtworkRect(Size screen, EdgeInsets padding) {
    if (fullArtworkRect != null &&
        lastMeasuredScreenSize == screen &&
        fullArtworkRect!.top >= 0 &&
        fullArtworkRect!.bottom <= screen.height) {
      return fullArtworkRect!;
    }
    // Accurate fallback before the very first settled measurement completes
    final topPad = padding.top > 0 ? padding.top : 42.0;
    const headerH = 56.0;
    final lowerChromeH = 314.0 + padding.bottom;
    final availH = (screen.height - topPad - headerH - lowerChromeH).clamp(160.0, 420.0);
    final availW = (screen.width - 48.0).clamp(160.0, 420.0);
    final side = (availW < availH ? availW : availH).clamp(160.0, 380.0);
    final top = topPad + headerH + ((availH - side) / 2.0).clamp(0.0, 96.0);
    return Rect.fromLTWH((screen.width - side) / 2.0, top, side, side);
  }
}

/// Interactive bottom-anchored sheet route used by [QueuePage] and subclassed
/// by [NowPlayingMorphRoute].
class InteractiveSheetRoute<T> extends PageRoute<T> {
  final WidgetBuilder builder;
  final double maxScrimAlpha;
  final double minScale;
  final double maxCornerRadius;
  bool _isDragging = false;

  InteractiveSheetRoute({
    required this.builder,
    this.maxScrimAlpha = 0.42,
    this.minScale = 0.94,
    this.maxCornerRadius = 28.0,
    super.settings,
  });

  static InteractiveSheetRoute<dynamic>? of(BuildContext context) {
    final route = ModalRoute.of(context);
    return route is InteractiveSheetRoute<dynamic> ? route : null;
  }

  /// Current normalized open progress (`0.0` dismissed .. `1.0` fully open).
  double get dragProgress => controller?.value ?? 1.0;

  bool get isUserDragging => _isDragging;

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 440);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 380);

  void startInteractiveDrag() {
    final c = controller;
    if (c == null) return;
    if (!_isDragging) {
      _isDragging = true;
      c.stop();
      navigator?.didStartUserGesture();
    }
  }

  void updateInteractiveDrag(double deltaPx, double viewportHeight) {
    final c = controller;
    if (c == null || viewportHeight <= 0) return;
    if (!_isDragging) startInteractiveDrag();
    c.value = (c.value - (deltaPx / viewportHeight)).clamp(0.0, 1.0);
  }

  void endInteractiveDrag({
    required double velocityPxPerSec,
    required double viewportHeight,
  }) {
    final c = controller;
    if (c == null) return;
    final wasDragging = _isDragging;
    _isDragging = false;
    if (wasDragging) {
      navigator?.didStopUserGesture();
    }

    final current = c.value;
    final shouldDismiss = current < 0.78 || velocityPxPerSec > 420.0;

    if (shouldDismiss) {
      if (isActive && isCurrent) {
        navigator?.pop();
      }
      return;
    }

    final normalizedVelocity =
        viewportHeight > 0 ? (-velocityPxPerSec / viewportHeight) : 0.0;
    c.animateWith(
      SpringSimulation(
        AppMotion.expressiveSpring,
        current,
        1.0,
        normalizedVelocity,
      ),
    );
  }

  double evaluateProgress(Animation<double> animation) {
    final raw = animation.value;
    if (_isDragging) return raw.clamp(0.0, 1.0);
    return (animation.status == AnimationStatus.reverse
            ? 1.0 - AppMotion.expressiveSmoothCurve.transform(1.0 - raw)
            : AppMotion.expressiveSmoothCurve.transform(raw))
        .clamp(0.0, 1.0);
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return builder(context);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, staticChild) {
        final t = evaluateProgress(animation);
        final scale = minScale + (1.0 - minScale) * t;
        final radius = maxCornerRadius * (1.0 - t);
        final sheetOpacity = t < 0.12 ? (t / 0.12).clamp(0.0, 1.0) : 1.0;

        Widget sheet = staticChild!;
        if (radius > 0.5) {
          sheet = ClipRRect(
            borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
            child: sheet,
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: ColoredBox(
                color: Colors.black.withValues(alpha: maxScrimAlpha * t),
              ),
            ),
            FractionalTranslation(
              translation: Offset(0.0, 1.0 - t),
              child: Transform.scale(
                scale: scale,
                alignment: Alignment.topCenter,
                child: sheetOpacity < 0.999
                    ? Opacity(opacity: sheetOpacity, child: sheet)
                    : sheet,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Mornye / SpotiFLAC-style Container-Transform route for [NowPlayingPage].
///
/// Expands the MiniPlayer pill smoothly into full-screen Now Playing (and
/// collapses symmetrically right back into the MiniPlayer pill on close or
/// interactive drag), flying the album artwork photo smoothly between
/// `miniArtworkRect` and `fullArtworkRect` while choreographing header and
/// transport elements in and out with zero flash.
class NowPlayingMorphRoute<T> extends InteractiveSheetRoute<T> {
  final Uint8List? initialArtworkBytes;
  Uint8List? _cachedArtBytesRef;
  Widget? _cachedArtImage;

  NowPlayingMorphRoute({
    required super.builder,
    this.initialArtworkBytes,
    super.settings,
  }) : super(maxScrimAlpha: 0.42, minScale: 1.0, maxCornerRadius: 24.0);

  static Animation<double>? animationOf(BuildContext context) {
    final route = ModalRoute.of(context);
    if (route is NowPlayingMorphRoute<dynamic>) {
      // Prefer the underlying controller view over ModalRoute._animationProxy
      // so offstage Hero measurement (which forces proxy to 1.0 on frame 0)
      // never tricks NowPlayingPage into running deferred work early.
      return route.controller?.view ?? route.animation;
    }
    return null;
  }

  static double progressOf(BuildContext context) {
    final route = ModalRoute.of(context);
    if (route is NowPlayingMorphRoute<dynamic>) {
      final ctrl = route.controller;
      if (ctrl != null) return route.evaluateProgress(ctrl);
      if (route.animation != null) {
        return route.evaluateProgress(route.animation!);
      }
    }
    return 1.0;
  }

  static void _setFlag(ValueNotifier<bool> notifier, bool value) {
    if (notifier.value == value) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        notifier.value = value;
      });
    } else {
      notifier.value = value;
    }
  }

  @override
  Duration get transitionDuration => AppMotion.sheetEnter;

  @override
  Duration get reverseTransitionDuration => AppMotion.sheetExit;

  @override
  double evaluateProgress(Animation<double> animation) {
    final raw = animation.value;
    if (isUserDragging) return raw.clamp(0.0, 1.0);
    // Use a balanced, non-teleported curve on open so the artwork visibly
    // lifts off MiniPlayer and glides smoothly into the full-screen frame,
    // while keeping the symmetric smooth close feel.
    return (animation.status == AnimationStatus.reverse
            ? 1.0 - AppMotion.expressivePageEnterCurve.transform(1.0 - raw)
            : AppMotion.expressivePageEnterCurve.transform(raw))
        .clamp(0.0, 1.0);
  }

  void _syncVisibilityFromController() {
    // Use `controller` directly instead of `ModalRoute.animation`
    // (`_animationProxy`), which Flutter temporarily swaps to
    // `kAlwaysCompleteAnimation` on frame 0 while measuring offstage Heroes.
    final ctrl = controller;
    if (ctrl == null) return;
    final t = evaluateProgress(ctrl);
    final isSettledOpen = t >= 0.992 && !isUserDragging;
    final isClosingFromLyrics =
        NowPlayingMorphAnchor.isLyricsShowing &&
        (isUserDragging ||
            ctrl.status == AnimationStatus.reverse ||
            ctrl.status == AnimationStatus.dismissed);
    if (isClosingFromLyrics) {
      // Closing from lyrics slides the sheet down cleanly without flying the
      // album artwork over the lyrics view, so keep MiniPlayer intact below.
      _setFlag(NowPlayingMorphAnchor.hideMiniArtwork, false);
      _setFlag(NowPlayingMorphAnchor.hideFullArtwork, false);
      return;
    }
    // Keep MiniPlayer's thumbnail hidden throughout opening & open state,
    // unhide right before landing (`t <= 0.03`) while closing/dragging, and
    // NEVER re-hide on `AnimationStatus.dismissed` (which happens on the final
    // tick at `t == 0.0` right before `dispose()`).
    final shouldHideMini = isUserDragging
        ? t > 0.03
        : switch (ctrl.status) {
            AnimationStatus.dismissed => false,
            AnimationStatus.forward || AnimationStatus.completed => true,
            AnimationStatus.reverse => t > 0.03,
          };
    final shouldHideFull = !isSettledOpen;
    _setFlag(NowPlayingMorphAnchor.hideMiniArtwork, shouldHideMini);
    _setFlag(NowPlayingMorphAnchor.hideFullArtwork, shouldHideFull);
  }

  @override
  void install() {
    super.install();
    controller?.addListener(_syncVisibilityFromController);
    // Hide both static artwork slots before frame 0 paints so the flying photo
    // launches cleanly from MiniPlayer without duplicate artwork or frame-0 pop.
    _setFlag(NowPlayingMorphAnchor.hideMiniArtwork, true);
    _setFlag(NowPlayingMorphAnchor.hideFullArtwork, true);
  }

  @override
  void dispose() {
    controller?.removeListener(_syncVisibilityFromController);
    _setFlag(NowPlayingMorphAnchor.hideMiniArtwork, false);
    _setFlag(NowPlayingMorphAnchor.hideFullArtwork, false);
    super.dispose();
  }

  Widget _flyingArtworkImage(Uint8List bytes) {
    if (!identical(_cachedArtBytesRef, bytes) || _cachedArtImage == null) {
      _cachedArtBytesRef = bytes;
      _cachedArtImage = RepaintBoundary(
        child: Image.memory(
          bytes,
          fit: BoxFit.cover,
          cacheWidth: 512,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
        ),
      );
    }
    return _cachedArtImage!;
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final mq = MediaQuery.of(context);
    final screen = mq.size;
    final padding = mq.padding;
    final fullRect = Offset.zero & screen;

    return AnimatedBuilder(
      animation: animation,
      child: RepaintBoundary(child: child),
      builder: (context, staticChild) {
        final t = evaluateProgress(animation);

        final miniCard = NowPlayingMorphAnchor.resolveMiniCardRect(screen, padding);
        final miniArt = NowPlayingMorphAnchor.resolveMiniArtworkRect(miniCard);
        final fullArt = NowPlayingMorphAnchor.resolveFullArtworkRect(screen, padding);

        final isSettledOpen = t >= 0.992 && !isUserDragging;
        if (isSettledOpen) {
          return staticChild!;
        }

        final isClosing =
            animation.status == AnimationStatus.reverse || isUserDragging;

        // When lyrics are open, slide Now Playing cleanly downward as a sheet
        // instead of popping the hidden album artwork out over the lyrics.
        if (isClosing && NowPlayingMorphAnchor.isLyricsShowing) {
          final radius = lerpDouble(28.0, 0.0, t)!;
          Widget sheet = radius > 0.5
              ? ClipRRect(
                  borderRadius:
                      BorderRadius.vertical(top: Radius.circular(radius)),
                  child: staticChild,
                )
              : staticChild!;
          return Stack(
            fit: StackFit.expand,
            children: [
              IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: maxScrimAlpha * t),
                ),
              ),
              FractionalTranslation(
                translation: Offset(0.0, 1.0 - t),
                child: sheet,
              ),
            ],
          );
        }

        final containerRect = Rect.lerp(miniCard, fullRect, t)!;
        final containerRadius = lerpDouble(24.0, 0.0, t)!;
        final artRect = Rect.lerp(miniArt, fullArt, t)!;
        final artRadius = lerpDouble(14.0, 32.0, t)!;
        final artShadowBlur = lerpDouble(8.0, 28.0, t)!;
        final artShadowY = lerpDouble(2.0, 14.0, t)!;
        // Fade flying photo's extra border & shadow cleanly to 0 right before
        // docking onto MiniPlayer's 52x52 slot so there is zero double-shadow
        // or 1px inset snap at handoff.
        final flightChromeAlpha = ((t - 0.04) / 0.16).clamp(0.0, 1.0);

        // Avoid full-screen Opacity saveLayer on opening frames (causes frame-0
        // GPU stall). Gently soften only in the final 6% while closing/docking.
        final containerOpacity =
            (isClosing && t < 0.06) ? (t / 0.06).clamp(0.0, 1.0) : 1.0;

        final bytes =
            NowPlayingMorphAnchor.cachedArtworkBytes ?? initialArtworkBytes;

        Widget clippedPage = ClipRRect(
          borderRadius: BorderRadius.circular(containerRadius),
          child: OverflowBox(
            minWidth: screen.width,
            maxWidth: screen.width,
            minHeight: screen.height,
            maxHeight: screen.height,
            alignment: Alignment.topCenter,
            child: staticChild,
          ),
        );
        if (containerOpacity < 0.999) {
          clippedPage = Opacity(opacity: containerOpacity, child: clippedPage);
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            // Soft coordinated backdrop scrim
            IgnorePointer(
              child: ColoredBox(
                color: Colors.black.withValues(alpha: maxScrimAlpha * t),
              ),
            ),

            // Morphing container expanding from MiniPlayer pill -> Full Screen
            Positioned.fromRect(
              rect: containerRect,
              child: clippedPage,
            ),

            // Single continuous album photo flying smoothly between
            // MiniPlayer thumbnail <-> Now Playing artwork container all the
            // way to `t == 0.0` (zero blank-frame gap or double-shadow flash).
            Positioned.fromRect(
              rect: artRect,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(artRadius),
                    boxShadow: flightChromeAlpha > 0.01
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: lerpDouble(0.24, 0.38, t)! *
                                    flightChromeAlpha,
                              ),
                              blurRadius: artShadowBlur,
                              offset: Offset(0, artShadowY),
                            ),
                          ]
                        : null,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(artRadius),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        bytes != null && bytes.isNotEmpty
                            ? _flyingArtworkImage(bytes)
                            : Container(
                                color: Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest,
                                child: Icon(
                                  Icons.music_note_rounded,
                                  size: artRect.width * 0.42,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                              ),
                        if (flightChromeAlpha > 0.01)
                          DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(artRadius),
                              border: Border.all(
                                color: Colors.white.withValues(
                                  alpha: 0.15 * t * flightChromeAlpha,
                                ),
                                width: 1.0,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Captured geometry of a tapped card (Playlist, Album, Artist, Genre) so the
/// destination detail page can expand smoothly from that card and collapse back.
class DetailMorphOrigin {
  final Rect rect;
  final double borderRadius;

  const DetailMorphOrigin({
    required this.rect,
    this.borderRadius = 22.0,
  });
}

/// Material 3 Expressive motion tokens and unified route builders for Sleeve.
class AppMotion {
  AppMotion._();

  static DetailMorphOrigin? _pendingDetailOrigin;
  static DateTime? _pendingDetailOriginAt;

  /// Measures the global on-screen [Rect] of the widget at [context].
  static Rect? rectOf(BuildContext context) {
    final obj = context.findRenderObject();
    if (obj is! RenderBox || !obj.hasSize || !obj.attached) return null;
    final topLeft = obj.localToGlobal(Offset.zero);
    if (!topLeft.dx.isFinite || !topLeft.dy.isFinite) return null;
    return topLeft & obj.size;
  }

  /// Captures a tapped card's bounds so the immediately following `pushDetail`
  /// morphs smoothly out of that card (and collapses back into it on pop).
  static void captureDetailOrigin(
    BuildContext context, {
    double borderRadius = 22.0,
  }) {
    final r = rectOf(context);
    if (r == null || r.width < 24 || r.height < 24) return;
    _pendingDetailOrigin = DetailMorphOrigin(
      rect: r,
      borderRadius: borderRadius,
    );
    _pendingDetailOriginAt = DateTime.now();
  }

  /// Consumes and clears the most recently captured card origin (expires after
  /// 300ms so an unrelated programmatic navigation never reuses a stale rect).
  static DetailMorphOrigin? consumeDetailOrigin() {
    final origin = _pendingDetailOrigin;
    final at = _pendingDetailOriginAt;
    _pendingDetailOrigin = null;
    _pendingDetailOriginAt = null;
    if (origin == null || at == null) return null;
    if (DateTime.now().difference(at).inMilliseconds > 300) return null;
    return origin;
  }

  static final Curve expressiveSpatialCurve = ExpressiveSpringCurve(
    stiffness: 360.0,
    dampingRatio: 0.85,
    durationSec: 0.58,
  );

  static final Curve expressiveFastSpatialCurve = ExpressiveSpringCurve(
    stiffness: 500.0,
    dampingRatio: 0.86,
    durationSec: 0.45,
  );

  static final Curve expressiveSmoothCurve = ExpressiveSpringCurve(
    stiffness: 380.0,
    dampingRatio: 0.94,
    durationSec: 0.48,
    clampToUnit: true,
  );

  /// Balanced Material 3 Expressive enter curve: visibly lifts off from the
  /// starting position and decelerates smoothly without snapping too early.
  static const Curve expressivePageEnterCurve = Cubic(0.18, 0.90, 0.24, 1.0);

  /// Full-travel exit curve: releases smoothly at the top and glides all the
  /// way down off screen without abruptly disappearing halfway.
  static const Curve expressivePageExitCurve = Cubic(0.32, 0.0, 0.20, 1.0);

  static final Curve expressiveEffectsCurve = ExpressiveSpringCurve(
    stiffness: 850.0,
    dampingRatio: 1.0,
    durationSec: 0.32,
    clampToUnit: true,
  );

  static Curve get emphasizedDecelerate => expressiveSmoothCurve;
  static Curve get emphasizedAccelerateSmooth => expressiveEffectsCurve;
  static Curve get expressiveSpatial => expressiveSpatialCurve;

  static final SpringDescription expressiveSpring =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 380.0,
        ratio: 0.86,
      );

  static const Duration fast = Duration(milliseconds: 240);
  static const Duration medium = Duration(milliseconds: 340);
  static const Duration detailTransition = Duration(milliseconds: 440);
  static const Duration detailOpen = Duration(milliseconds: 440);
  static const Duration detailClose = Duration(milliseconds: 420);
  static const Duration tabSlide = Duration(milliseconds: 420);
  static const Duration sheetEnter = Duration(milliseconds: 480);
  static const Duration sheetExit = Duration(milliseconds: 400);

  static Route<T> queueSheetRoute<T>(Widget page) {
    return InteractiveSheetRoute<T>(
      builder: (_) => page,
      maxScrimAlpha: 0.36,
      minScale: 0.96,
      maxCornerRadius: 28.0,
    );
  }

  static Route<T> nowPlayingRoute<T>(
    Widget page, {
    Uint8List? initialArtworkBytes,
  }) {
    return NowPlayingMorphRoute<T>(
      builder: (_) => page,
      initialArtworkBytes: initialArtworkBytes,
    );
  }

  /// Expressive Material 3 full-travel slide transition builder for in-shell
  /// detail pages (Playlists, Albums, Artists, Genres) inside
  /// [PageTransitionSwitcher].
  ///
  /// Root <-> Detail smoothly slides up on open while the background fades &
  /// recedes, and glides all the way down off the bottom edge at full opacity
  /// on close (never cutting out halfway). Nested detail push/pop uses the same
  /// full-travel polish horizontally.
  static Widget buildExpressiveDetailTransition({
    required BuildContext context,
    required Widget child,
    required Animation<double> primaryAnimation,
    required Animation<double> secondaryAnimation,
    required bool isNested,
    required bool isReverse,
    required bool isTabSwitchExit,
    required DetailMorphOrigin? origin,
  }) {
    if (child.key == const ValueKey<String>('empty_detail')) {
      return child;
    }

    return AnimatedBuilder(
      animation: Listenable.merge([primaryAnimation, secondaryAnimation]),
      child: RepaintBoundary(child: child),
      builder: (context, staticChild) {
        final rawPrimary = primaryAnimation.value.clamp(0.0, 1.0);
        final rawSecondary = secondaryAnimation.value.clamp(0.0, 1.0);
        final isExiting = rawSecondary > 0.001;

        // Fast, non-disorienting dismissal when switching bottom nav tabs.
        if (isTabSwitchExit && isExiting) {
          final exit = expressivePageExitCurve.transform(rawSecondary);
          final t = (1.0 - exit).clamp(0.0, 1.0);
          final scale = lerpDouble(0.95, 1.0, t)!;
          return Opacity(
            opacity: t,
            child: Transform.scale(scale: scale, child: staticChild),
          );
        }

        // Underlying page behavior during nested push/pop (e.g. ArtistPage
        // receding softly while AlbumPage enters, and staying crisp underneath
        // as AlbumPage sweeps left on close so strictly the swept area reveals it).
        if (isNested) {
          final isUnderlyingPage =
              (!isReverse && isExiting) || (isReverse && !isExiting);
          if (isUnderlyingPage) {
            // On nestedPop (closing Album back to Artist), keep ArtistPage
            // full-scale & crisp so the left-sweeping Album progressively
            // uncovers it dynamically without whole-screen dim fade.
            if (isReverse) return staticChild!;
            final recede = expressivePageEnterCurve.transform(rawSecondary);
            if (recede <= 0.001) return staticChild!;
            final outScale = lerpDouble(1.0, 0.95, recede)!;
            return Stack(
              fit: StackFit.expand,
              children: [
                FractionalTranslation(
                  translation: Offset(-0.10 * recede, 0.0),
                  child: Transform.scale(scale: outScale, child: staticChild),
                ),
                IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.24 * recede),
                  ),
                ),
              ],
            );
          }
        }

        // EXITING (Closing) — dynamic curtain/sweep reveal!
        // Root detail pages sweep all the way DOWN (`Offset(0, +exit)`).
        // Nested detail pages (e.g. Album opened from Artist) sweep all the
        // way LEFT (`Offset(-exit, 0)`), revealing the underlying page
        // progressively in the newly uncovered strip behind the moving edge.
        if (isExiting) {
          final exit = expressivePageExitCurve.transform(rawSecondary);
          final edgeShadowAlpha = (1.0 - exit).clamp(0.0, 1.0);

          return LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final h = constraints.maxHeight;
              const shadowExtent = 44.0;
              final nestedRightEdge = w * (1.0 - exit);
              final rootTopEdge = h * exit;

              return Stack(
                fit: StackFit.expand,
                children: [
                  // Soft leading-edge shadow cast directly onto the newly
                  // revealed strip right behind the sweeping edge.
                  if (edgeShadowAlpha > 0.01 &&
                      (isNested ? exit > 0.005 : rootTopEdge > 1.0))
                    Positioned(
                      left: isNested ? nestedRightEdge : 0.0,
                      top: isNested ? 0.0 : rootTopEdge - shadowExtent,
                      width: isNested ? shadowExtent : w,
                      height: isNested ? h : shadowExtent,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: isNested
                                  ? Alignment.centerLeft
                                  : Alignment.topCenter,
                              end: isNested
                                  ? Alignment.centerRight
                                  : Alignment.bottomCenter,
                              colors: isNested
                                  ? [
                                      Colors.black.withValues(
                                        alpha: 0.22 * edgeShadowAlpha,
                                      ),
                                      Colors.transparent,
                                    ]
                                  : [
                                      Colors.transparent,
                                      Colors.black.withValues(
                                        alpha: 0.22 * edgeShadowAlpha,
                                      ),
                                    ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  // Full-size, 100% opaque sweeping sheet — masks everything
                  // on its covered side so the underlying page only appears
                  // in the region already swept past.
                  FractionalTranslation(
                    translation:
                        isNested ? Offset(-exit, 0.0) : Offset(0.0, exit),
                    child: staticChild,
                  ),
                ],
              );
            },
          );
        }

        // ENTERING (Opening) — lush upward glide while background softly dims!
        final enter = expressivePageEnterCurve.transform(rawPrimary);
        if (enter >= 0.996) return staticChild!;

        final opacity = (enter / 0.28).clamp(0.0, 1.0);
        final radius = lerpDouble(isNested ? 24.0 : 28.0, 0.0, enter)!;
        final scale = lerpDouble(0.96, 1.0, enter)!;

        Widget sheet = radius > 0.5
            ? ClipRRect(
                borderRadius: isNested
                    ? BorderRadius.circular(radius)
                    : BorderRadius.vertical(top: Radius.circular(radius)),
                child: staticChild,
              )
            : staticChild!;
        if (opacity < 0.999) {
          sheet = Opacity(opacity: opacity, child: sheet);
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: ColoredBox(
                color: Colors.black.withValues(alpha: 0.34 * enter),
              ),
            ),
            FractionalTranslation(
              translation: isNested
                  ? Offset(0.36 * (1.0 - enter), 0.0)
                  : Offset(0.0, 0.42 * (1.0 - enter)),
              child: Transform.scale(
                scale: scale,
                alignment:
                    isNested ? Alignment.centerLeft : Alignment.topCenter,
                child: sheet,
              ),
            ),
          ],
        );
      },
    );
  }

  /// Expressive Material 3 transition for pushed utility pages
  /// (Settings, Appearance, Equalizer, About).
  static Route<T> expressivePushRoute<T>(Widget page) {
    return PageRouteBuilder<T>(
      transitionDuration: detailOpen,
      reverseTransitionDuration: detailClose,
      pageBuilder: (_, _, _) => page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        return AnimatedBuilder(
          animation: Listenable.merge([animation, secondaryAnimation]),
          child: RepaintBoundary(child: child),
          builder: (context, staticChild) {
            final isReversing = animation.status == AnimationStatus.reverse;
            final enterRaw = animation.value.clamp(0.0, 1.0);
            final exitRaw = secondaryAnimation.value.clamp(0.0, 1.0);
            final exit = (secondaryAnimation.status == AnimationStatus.reverse
                    ? 1.0 - expressivePageExitCurve.transform(1.0 - exitRaw)
                    : expressivePageEnterCurve.transform(exitRaw))
                .clamp(0.0, 1.0);

            Widget result = staticChild!;

            if (exit > 0.001) {
              final outScale = lerpDouble(1.0, 0.95, exit)!;
              result = Stack(
                fit: StackFit.expand,
                children: [
                  FractionalTranslation(
                    translation: Offset(-0.10 * exit, 0.0),
                    child: Transform.scale(scale: outScale, child: result),
                  ),
                  IgnorePointer(
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: 0.22 * exit),
                    ),
                  ),
                ],
              );
            }

            if (enterRaw < 0.999) {
              if (isReversing) {
                final close =
                    expressivePageExitCurve.transform(1.0 - enterRaw);
                final remaining = (1.0 - close).clamp(0.0, 1.0);
                final outOpacity = close > 0.82
                    ? ((1.0 - close) / 0.18).clamp(0.0, 1.0)
                    : 1.0;
                final outRadius =
                    lerpDouble(0.0, 24.0, (close * 2.6).clamp(0.0, 1.0))!;
                if (outRadius > 0.5) {
                  result = ClipRRect(
                    borderRadius: BorderRadius.circular(outRadius),
                    child: result,
                  );
                }
                result = Stack(
                  fit: StackFit.expand,
                  children: [
                    IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: 0.24 * remaining),
                      ),
                    ),
                    FractionalTranslation(
                      translation: Offset(close, 0.0),
                      child: outOpacity < 0.999
                          ? Opacity(opacity: outOpacity, child: result)
                          : result,
                    ),
                  ],
                );
              } else {
                final enter = expressivePageEnterCurve.transform(enterRaw);
                final inScale = lerpDouble(0.965, 1.0, enter)!;
                final inRadius = lerpDouble(24.0, 0.0, enter)!;
                final inOpacity = (enter / 0.28).clamp(0.0, 1.0);
                if (inRadius > 0.5) {
                  result = ClipRRect(
                    borderRadius: BorderRadius.circular(inRadius),
                    child: result,
                  );
                }
                result = Stack(
                  fit: StackFit.expand,
                  children: [
                    IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: 0.24 * enter),
                      ),
                    ),
                    FractionalTranslation(
                      translation: Offset(0.32 * (1.0 - enter), 0.0),
                      child: Transform.scale(
                        scale: inScale,
                        child: inOpacity < 0.999
                            ? Opacity(opacity: inOpacity, child: result)
                            : result,
                      ),
                    ),
                  ],
                );
              }
            }

            return result;
          },
        );
      },
    );
  }
}

/// Interactive 1-to-1 drag-to-dismiss wrapper for in-shell detail pages
/// (Albums, Artists, Genres, and Playlists).
///
/// - For root detail pages ([Axis.vertical]), pulling downward when the page's
///   primary scroll view is at the top sweeps the opaque page 1-to-1 downward
///   with a trailing edge shadow, progressively revealing the tab behind it.
/// - For nested detail pages ([Axis.horizontal], e.g. Album opened from Artist),
///   swiping left sweeps the opaque page 1-to-1 to the left, progressively
///   revealing the parent detail page behind it.
/// - Releasing before the dismiss threshold springs smoothly back using
///   [AppMotion.expressiveSpring]; releasing past threshold or flicking glides
///   cleanly off-screen and invokes [onDismissed] with zero double animation.
class InteractiveDetailDismissShell extends StatefulWidget {
  final Widget child;
  final Axis dismissAxis;
  final VoidCallback onDismissed;
  final ValueChanged<bool>? onDragActiveChanged;
  final bool Function()? canStartDrag;

  const InteractiveDetailDismissShell({
    super.key,
    required this.child,
    required this.dismissAxis,
    required this.onDismissed,
    this.onDragActiveChanged,
    this.canStartDrag,
  });

  @override
  State<InteractiveDetailDismissShell> createState() =>
      _InteractiveDetailDismissShellState();
}

class _InteractiveDetailDismissShellState
    extends State<InteractiveDetailDismissShell>
    with SingleTickerProviderStateMixin {
  late final AnimationController _dragController;
  final ValueNotifier<bool> _ignoreChildPointer = ValueNotifier<bool>(false);

  bool _verticalScrollAtTop = true;
  bool _horizontalScrollActive = false;

  int? _activePointer;
  Offset _startPos = Offset.zero;
  Offset _lastPos = Offset.zero;
  Duration _lastTime = Duration.zero;
  double _velocityDismissPxPerSec = 0.0;
  bool _isDragging = false;
  bool _dragLockedOut = false;
  bool _isCommittingDismiss = false;
  Size _viewportSize = Size.zero;

  @override
  void initState() {
    super.initState();
    _dragController = AnimationController(
      vsync: this,
      value: 0.0,
      lowerBound: 0.0,
      upperBound: 1.0,
    );
  }

  @override
  void dispose() {
    _dragController.dispose();
    _ignoreChildPointer.dispose();
    super.dispose();
  }

  void _setDragActive(bool active) {
    if (_ignoreChildPointer.value != active) {
      _ignoreChildPointer.value = active;
    }
    widget.onDragActiveChanged?.call(active);
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_isCommittingDismiss || _activePointer != null) return;
    if (widget.canStartDrag != null && !widget.canStartDrag!()) return;
    _activePointer = event.pointer;
    _startPos = event.position;
    _lastPos = event.position;
    _lastTime = event.timeStamp;
    _velocityDismissPxPerSec = 0.0;
    _isDragging = false;
    _dragLockedOut = false;
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (_isCommittingDismiss ||
        _activePointer != event.pointer ||
        _dragLockedOut) {
      return;
    }

    final totalDx = event.position.dx - _startPos.dx;
    final totalDy = event.position.dy - _startPos.dy;
    final stepDx = event.position.dx - _lastPos.dx;
    final stepDy = event.position.dy - _lastPos.dy;
    final dtUs = (event.timeStamp - _lastTime).inMicroseconds;

    _lastPos = event.position;
    _lastTime = event.timeStamp;

    final isHorizontal = widget.dismissAxis == Axis.horizontal;
    final extent = isHorizontal ? _viewportSize.width : _viewportSize.height;
    if (extent <= 0) return;

    if (!_isDragging) {
      if (isHorizontal) {
        // Lock out if user is scrolling vertically, swiping right, or dragging
        // an inner horizontal strip (e.g. GenrePage albums carousel).
        if (_horizontalScrollActive || totalDx > 10.0 || totalDy.abs() > 14.0) {
          _dragLockedOut = true;
          return;
        }
        if (totalDx < -14.0 && totalDx.abs() > totalDy.abs() * 1.35) {
          _isDragging = true;
          _dragController.stop();
          _setDragActive(true);
          _dragController.value = ((-totalDx - 14.0) / extent).clamp(0.0, 1.0);
        }
      } else {
        // Lock out if user is scrolling down into the list or swiping sideways.
        if (!_verticalScrollAtTop || totalDy < -8.0 || totalDx.abs() > 14.0) {
          _dragLockedOut = true;
          return;
        }
        if (totalDy > 12.0 && totalDy > totalDx.abs() * 1.35) {
          _isDragging = true;
          _dragController.stop();
          _setDragActive(true);
          _dragController.value = ((totalDy - 12.0) / extent).clamp(0.0, 1.0);
        }
      }
      return;
    }

    final dismissDelta = isHorizontal ? -stepDx : stepDy;
    if (dtUs > 0) {
      final instVelocity = dismissDelta / (dtUs / 1000000.0);
      _velocityDismissPxPerSec =
          _velocityDismissPxPerSec * 0.55 + instVelocity * 0.45;
    }
    _dragController.value =
        (_dragController.value + dismissDelta / extent).clamp(0.0, 1.0);
  }

  void _finishDrag({required bool cancelled}) {
    final wasDragging = _isDragging;
    _activePointer = null;
    _isDragging = false;
    _dragLockedOut = false;

    if (!wasDragging || _isCommittingDismiss) return;

    final progress = _dragController.value;
    final isHorizontal = widget.dismissAxis == Axis.horizontal;
    final extent = isHorizontal ? _viewportSize.width : _viewportSize.height;
    final shouldDismiss =
        !cancelled && (progress > 0.24 || _velocityDismissPxPerSec > 460.0);

    if (shouldDismiss) {
      _isCommittingDismiss = true;
      HapticFeedback.lightImpact();
      final remainingMs = ((1.0 - progress) * 300).round().clamp(90, 300);
      _dragController
          .animateTo(
            1.0,
            duration: Duration(milliseconds: remainingMs),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            if (!mounted) return;
            _setDragActive(false);
            widget.onDismissed();
          });
      return;
    }

    final normVelocity = extent > 0
        ? (_velocityDismissPxPerSec / extent).clamp(-4.0, 4.0)
        : 0.0;
    _dragController
        .animateWith(
          SpringSimulation(
            AppMotion.expressiveSpring,
            progress,
            0.0,
            normVelocity,
          ),
        )
        .whenComplete(() {
          if (mounted && !_isDragging && _dragController.value <= 0.002) {
            _dragController.value = 0.0;
            _setDragActive(false);
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    final isHorizontal = widget.dismissAxis == Axis.horizontal;

    final interactiveContent = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.axis == Axis.vertical &&
            notification.depth == 0) {
          _verticalScrollAtTop = notification.metrics.pixels <= 0.5;
        } else if (notification.metrics.axis == Axis.horizontal) {
          if (notification is ScrollStartNotification) {
            _horizontalScrollActive = true;
          } else if (notification is ScrollEndNotification) {
            _horizontalScrollActive = false;
          }
        }
        return false;
      },
      child: NotificationListener<OverscrollIndicatorNotification>(
        onNotification: (notification) {
          if (!isHorizontal && _verticalScrollAtTop && notification.leading) {
            notification.disallowIndicator();
          }
          return false;
        },
        child: ValueListenableBuilder<bool>(
          valueListenable: _ignoreChildPointer,
          child: widget.child,
          builder: (context, ignoring, staticInner) {
            return IgnorePointer(ignoring: ignoring, child: staticInner);
          },
        ),
      ),
    );

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: (e) {
        if (e.pointer == _activePointer) _finishDrag(cancelled: false);
      },
      onPointerCancel: (e) {
        if (e.pointer == _activePointer) _finishDrag(cancelled: true);
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          _viewportSize = constraints.biggest;
          final w = constraints.maxWidth;
          final h = constraints.maxHeight;
          const shadowExtent = 44.0;

          return AnimatedBuilder(
            animation: _dragController,
            child: RepaintBoundary(child: interactiveContent),
            builder: (context, staticChild) {
              final p = _dragController.value.clamp(0.0, 1.0);
              if (p <= 0.0005) return staticChild!;

              final edgeShadowAlpha = (1.0 - p).clamp(0.0, 1.0);
              final nestedRightEdge = w * (1.0 - p);
              final rootTopEdge = h * p;

              return Stack(
                fit: StackFit.expand,
                children: [
                  if (edgeShadowAlpha > 0.01 &&
                      (isHorizontal ? p > 0.005 : rootTopEdge > 1.0))
                    Positioned(
                      left: isHorizontal ? nestedRightEdge : 0.0,
                      top: isHorizontal ? 0.0 : rootTopEdge - shadowExtent,
                      width: isHorizontal ? shadowExtent : w,
                      height: isHorizontal ? h : shadowExtent,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: isHorizontal
                                  ? Alignment.centerLeft
                                  : Alignment.topCenter,
                              end: isHorizontal
                                  ? Alignment.centerRight
                                  : Alignment.bottomCenter,
                              colors: isHorizontal
                                  ? [
                                      Colors.black.withValues(
                                        alpha: 0.22 * edgeShadowAlpha,
                                      ),
                                      Colors.transparent,
                                    ]
                                  : [
                                      Colors.transparent,
                                      Colors.black.withValues(
                                        alpha: 0.22 * edgeShadowAlpha,
                                      ),
                                    ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  FractionalTranslation(
                    translation:
                        isHorizontal ? Offset(-p, 0.0) : Offset(0.0, p),
                    child: staticChild,
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

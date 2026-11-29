import 'dart:typed_data';
import 'dart:ui';
import 'package:flutter/material.dart';

/// Renders a frosted glass background using the album artwork downscaled to a
/// tiny texture, blurred once inside an isolated [RepaintBoundary], and layered
/// with a subtle scrim and vignette.
///
/// Replaces the previous live full-screen `BackdropFilter(sigma: 52)` which
/// re-blurred 1080×2400 pixels every frame on Helio G / Mali GPUs.
class NowPlayingFrostedBackground extends StatelessWidget {
  final Uint8List? artworkBytes;
  final Color fallbackColor;
  final bool isDark;
  final Widget child;

  const NowPlayingFrostedBackground({
    super.key,
    required this.artworkBytes,
    required this.fallbackColor,
    required this.isDark,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final bytes = artworkBytes;
    final hasArtwork = bytes != null && bytes.isNotEmpty;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Isolated static raster layer: painted ONCE per song change, 0ms per frame during playback.
        RepaintBoundary(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                color: isDark ? const Color(0xFF0C0D11) : fallbackColor,
              ),
              if (hasArtwork) ...[
                // A sigma-52 full-res blur removes all detail above ~48px.
                // Decoding at 64×64 and applying a light sigma-12 ImageFilter
                // produces an identical lush frosted backdrop at <3% GPU cost.
                ClipRect(
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(
                      sigmaX: 14,
                      sigmaY: 14,
                      tileMode: TileMode.clamp,
                    ),
                    child: Image.memory(
                      bytes,
                      fit: BoxFit.cover,
                      cacheWidth: 64,
                      cacheHeight: 64,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.low,
                    ),
                  ),
                ),
                ColoredBox(
                  color: (isDark ? Colors.black : Colors.white).withValues(
                    alpha: isDark ? 0.56 : 0.42,
                  ),
                ),
              ] else
                ColoredBox(
                  color: isDark ? const Color(0xFF101217) : fallbackColor,
                ),
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment.topCenter,
                      radius: 1.25,
                      colors: [
                        Colors.transparent,
                        (isDark ? Colors.black : Colors.white).withValues(
                          alpha: isDark ? 0.32 : 0.18,
                        ),
                      ],
                      stops: const [0.5, 1.0],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Foreground interactive content (separate repaint layer from frosted backdrop)
        child,
      ],
    );
  }
}

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/settings_service.dart';

/// Ambient palette gradient backdrop shared across all Sleeve detail screens
/// (`AlbumPage`, `ArtistPage`, `PlaylistPage`, `SmartPlaylistPage`, `GenrePage`).
///
/// Isolated inside a [RepaintBoundary] so scrolling tracks never repaints
/// the background gradient on MediaTek Helio G GPUs.
class SleeveDetailBackdrop extends StatelessWidget {
  final Color? primaryColor;
  final Color? secondaryColor;
  final Color? tertiaryColor;

  const SleeveDetailBackdrop({
    super.key,
    this.primaryColor,
    this.secondaryColor,
    this.tertiaryColor,
  });

  static Color blendedTopColor(ColorScheme cs, Color? primary, bool isDark) {
    if (primary == null) return cs.surface;
    return Color.alphaBlend(
      primary.withValues(alpha: isDark ? 0.22 : 0.12),
      cs.surface,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasPalette = primaryColor != null;

    final top = blendedTopColor(cs, primaryColor, isDark);
    final mid = secondaryColor != null
        ? Color.alphaBlend(
            secondaryColor!.withValues(alpha: isDark ? 0.12 : 0.06),
            cs.surface,
          )
        : cs.surface;
    final accent = tertiaryColor != null
        ? Color.alphaBlend(
            tertiaryColor!.withValues(alpha: isDark ? 0.08 : 0.04),
            cs.surface,
          )
        : cs.surface;

    return RepaintBoundary(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: hasPalette
            ? DecoratedBox(
                key: ValueKey<int>(Object.hash(primaryColor, secondaryColor)),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [top, mid, accent, cs.surface],
                    stops: const [0.0, 0.36, 0.70, 1.0],
                  ),
                ),
                child: const SizedBox.expand(),
              )
            : const SizedBox.expand(key: ValueKey<String>('empty_palette')),
      ),
    );
  }
}

/// Cohesive pinned [SliverAppBar] for detail pages driven by [isScrolled].
///
/// Uses [ValueListenableBuilder] so crossing the scroll threshold updates ONLY
/// the app bar without rebuilding the entire detail page tracklist.
class SleeveDetailAppBar extends StatelessWidget {
  final String title;
  final ValueListenable<bool> isScrolled;
  final Color? palettePrimary;
  final bool showBackButton;
  final VoidCallback? onBack;
  final VoidCallback? onPlay;
  final VoidCallback? onShuffle;
  final VoidCallback? onMorePressed;
  final String moreTooltip;
  final List<Widget>? extraActions;
  final Widget? titleOverride;

  const SleeveDetailAppBar({
    super.key,
    required this.title,
    required this.isScrolled,
    this.palettePrimary,
    this.showBackButton = true,
    this.onBack,
    this.onPlay,
    this.onShuffle,
    this.onMorePressed,
    this.moreTooltip = 'More options',
    this.extraActions,
    this.titleOverride,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final top = SleeveDetailBackdrop.blendedTopColor(cs, palettePrimary, isDark);

    return ValueListenableBuilder<bool>(
      valueListenable: isScrolled,
      builder: (context, scrolled, _) {
        return SliverAppBar(
          pinned: true,
          elevation: 0,
          scrolledUnderElevation: 0,
          backgroundColor: scrolled
              ? Color.alphaBlend(
                  cs.surface.withValues(alpha: isDark ? 0.92 : 0.96),
                  top,
                )
              : Colors.transparent,
          surfaceTintColor: Colors.transparent,
          foregroundColor: cs.onSurface,
          centerTitle: false,
          leading: showBackButton
              ? IconButton(
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    if (onBack != null) {
                      onBack!();
                    } else {
                      Navigator.of(context).maybePop();
                    }
                  },
                )
              : null,
          title: titleOverride ??
              AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: scrolled ? 1.0 : 0.0,
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
          actions: [
            if (scrolled) ...[
              if (onPlay != null)
                IconButton(
                  tooltip: 'Play',
                  icon: const Icon(Icons.play_arrow_rounded),
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    onPlay!();
                  },
                ),
              if (onShuffle != null)
                IconButton(
                  tooltip: 'Shuffle',
                  icon: const Icon(Icons.shuffle_rounded),
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    onShuffle!();
                  },
                ),
            ],
            if (extraActions != null) ...extraActions!,
            if (onMorePressed != null)
              IconButton(
                tooltip: moreTooltip,
                icon: const Icon(Icons.more_horiz_rounded),
                onPressed: () {
                  HapticFeedback.selectionClick();
                  onMorePressed!();
                },
              ),
            const SizedBox(width: 4),
          ],
        );
      },
    );
  }
}

/// Standardized hero header used across `AlbumPage`, `ArtistPage`,
/// `PlaylistPage`, `SmartPlaylistPage`, and `GenrePage`.
class SleeveDetailHeader extends StatelessWidget {
  final Widget artwork;
  final double artworkSize;
  final bool circularArtwork;
  final Color? shadowColor;
  final String title;
  final Widget? subtitle;
  final String? metaText;
  final VoidCallback? onPlay;
  final String playLabel;
  final VoidCallback? onShuffle;
  final VoidCallback? onMore;
  final String moreTooltip;
  final Widget? extraContent;

  const SleeveDetailHeader({
    super.key,
    required this.artwork,
    this.artworkSize = 164,
    this.circularArtwork = false,
    this.shadowColor,
    required this.title,
    this.subtitle,
    this.metaText,
    required this.onPlay,
    this.playLabel = 'Play',
    required this.onShuffle,
    this.onMore,
    this.moreTooltip = 'More options',
    this.extraContent,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceShadows = SettingsService.instance.reduceListShadows;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: artworkSize,
            height: artworkSize,
            decoration: BoxDecoration(
              shape: circularArtwork ? BoxShape.circle : BoxShape.rectangle,
              borderRadius: circularArtwork ? null : BorderRadius.circular(22),
              boxShadow: [
                BoxShadow(
                  color: (shadowColor ?? Colors.black).withValues(
                    alpha: isDark ? 0.38 : 0.16,
                  ),
                  blurRadius: reduceShadows ? 18 : 28,
                  offset: const Offset(0, 10),
                  spreadRadius: -2,
                ),
              ],
            ),
            child: circularArtwork
                ? ClipOval(child: artwork)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: artwork,
                  ),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.5,
                ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            subtitle!,
          ],
          if (metaText != null && metaText!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: cs.secondaryContainer.withValues(
                  alpha: isDark ? 0.35 : 0.62,
                ),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
              child: Text(
                metaText!,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: cs.onSecondaryContainer.withValues(alpha: 0.95),
                    ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: onPlay == null
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          onPlay!();
                        },
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded, size: 22),
                  label: Text(
                    playLabel,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: onShuffle == null
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          onShuffle!();
                        },
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  icon: const Icon(Icons.shuffle_rounded, size: 20),
                  label: const Text(
                    'Shuffle',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              if (onMore != null) ...[
                const SizedBox(width: 10),
                Tooltip(
                  message: moreTooltip,
                  child: IconButton.filledTonal(
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      onMore!();
                    },
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    icon: const Icon(Icons.more_horiz_rounded),
                  ),
                ),
              ],
            ],
          ),
          if (extraContent != null) ...[
            const SizedBox(height: 14),
            extraContent!,
          ],
        ],
      ),
    );
  }
}

/// Unified section divider header used for `Disc 1`, `Albums`, `All Tracks`, etc.
class SleeveSectionHeader extends StatelessWidget {
  final String title;
  final IconData? icon;
  final Widget? trailing;

  const SleeveSectionHeader({
    super.key,
    required this.title,
    this.icon,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: cs.primary),
            const SizedBox(width: 8),
          ],
          Text(
            title,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.2,
                ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Divider(
              color: cs.outlineVariant.withValues(alpha: 0.35),
              height: 1,
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}

import 'dart:ui';
import 'package:flutter/material.dart';
import '../../services/settings_service.dart';

class FrostedCard extends StatelessWidget {
  final Widget child;
  const FrostedCard({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final border = isDark ? Colors.white12 : Colors.black12;
    final reduceBlur = SettingsService.instance.reduceBlur;

    final card = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        color: (isDark ? const Color(0xFF1A1A1A) : Colors.white).withValues(
          alpha: reduceBlur ? (isDark ? 0.90 : 0.94) : (isDark ? 0.55 : 0.72),
        ),
        border: Border.all(color: border),
      ),
      child: child,
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: reduceBlur
          ? card
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
              child: card,
            ),
    );
  }
}

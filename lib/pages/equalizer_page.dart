import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models/equalizer_models.dart';
import '../services/audio_effects_controller.dart';

class EqualizerPage extends StatefulWidget {
  const EqualizerPage({super.key});

  @override
  State<EqualizerPage> createState() => _EqualizerPageState();
}

class _EqualizerPageState extends State<EqualizerPage>
    with WidgetsBindingObserver {
  final AudioEffectsController _eq = AudioEffectsController.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bootstrap();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _eq.refreshStatus();
    }
  }

  Future<void> _bootstrap() async {
    final wasInit = _eq.isInitialized;
    await _eq.init();
    if (wasInit) {
      await _eq.refreshStatus();
    }
  }

  String _formatDb(double db) {
    if (db.abs() < 0.05) return '0.0 dB';
    final sign = db > 0 ? '+' : '';
    return '$sign${db.toStringAsFixed(1)} dB';
  }

  String _formatBalance(double b) {
    if (b.abs() < 0.03) return 'Center';
    final pct = (b.abs() * 100).round();
    return b < 0 ? 'Left $pct%' : 'Right $pct%';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return ListenableBuilder(
      listenable: _eq,
      builder: (context, _) {
        final cfg = _eq.config;

        return Scaffold(
          backgroundColor: cs.surface,
          appBar: AppBar(
            title: const Text(
              'Equalizer & Audio',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            centerTitle: false,
            backgroundColor: Colors.transparent,
            elevation: 0,
            actions: [
              IconButton(
                tooltip: 'Reset all',
                icon: const Icon(Icons.restart_alt_rounded),
                onPressed: () {
                  HapticFeedback.selectionClick();
                  _eq.resetAll();
                },
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Switch.adaptive(
                  key: const ValueKey<String>('eq_master_toggle'),
                  value: cfg.enabled,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    _eq.setEnabled(v);
                  },
                ),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
            children: [
              _EngineStatusStrip(
                sessionId: _eq.attachedSessionId,
                activeEngine: _eq.activeEngine,
                lastError: _eq.lastEngineError,
                useCompatibilityEngine: _eq.useCompatibilityEngine,
                onToggleCompat: (v) {
                  HapticFeedback.selectionClick();
                  _eq.setUseCompatibilityEngine(v);
                },
              ),
              const SizedBox(height: 16),

              AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: cfg.enabled ? 1.0 : 0.45,
                child: IgnorePointer(
                  ignoring: !cfg.enabled,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Graphic Equalizer Card
                      _SectionHeader(
                        icon: Icons.equalizer_rounded,
                        title: 'Graphic Equalizer',
                        trailing: _eq.supports10Band
                            ? SegmentedButton<int>(
                                showSelectedIcon: false,
                                style: SegmentedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  padding: const EdgeInsets.symmetric(horizontal: 10),
                                ),
                                segments: const [
                                  ButtonSegment(value: 5, label: Text('5B')),
                                  ButtonSegment(value: 10, label: Text('10B')),
                                ],
                                selected: {cfg.bandCount},
                                onSelectionChanged: (s) {
                                  HapticFeedback.selectionClick();
                                  _eq.setBandCount(s.first);
                                },
                              )
                            : null,
                      ),
                      const SizedBox(height: 8),
                      _CardContainer(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              height: 36,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: kEqCurveTemplates.length,
                                separatorBuilder: (_, _) => const SizedBox(width: 8),
                                itemBuilder: (_, idx) {
                                  final t = kEqCurveTemplates[idx];
                                  final selected = cfg.activeCurveName == t.name;
                                  return ChoiceChip(
                                    label: Text(t.name),
                                    selected: selected,
                                    visualDensity: VisualDensity.compact,
                                    onSelected: (_) {
                                      HapticFeedback.selectionClick();
                                      _eq.applyCurve(t);
                                    },
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 14),
                            _GraphicEqBoard(
                              gains: cfg.bandGainsDb,
                              labels: cfg.bandLabels,
                              onChanged: (idx, db) => _eq.setBandGain(idx, db),
                              onDoubleTapBand: (idx) {
                                HapticFeedback.lightImpact();
                                _eq.setBandGain(idx, 0.0);
                              },
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Double-tap any band to snap to 0.0 dB',
                              textAlign: TextAlign.center,
                              style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 18),

                      // Volume Boost / Headroom / Bass Boost Card
                      const _SectionHeader(
                        icon: Icons.bolt_rounded,
                        title: 'Volume Boost, Headroom & Bass',
                      ),
                      const SizedBox(height: 8),
                      _CardContainer(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _SliderRow(
                              label: 'Volume Boost / Preamp',
                              valueLabel: _formatDb(cfg.preampDb),
                              valueColor: cfg.preampDb > 6.0 ? cs.error : cs.primary,
                              value: cfg.preampDb,
                              min: -12.0,
                              max: 12.0,
                              divisions: 48,
                              onReset: () {
                                HapticFeedback.lightImpact();
                                _eq.setPreampDb(0.0);
                              },
                              onChanged: _eq.setPreampDb,
                            ),
                            if (cfg.preampDb > 6.0)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(
                                  'High volume boost can cause distortion or hearing fatigue.',
                                  style: tt.labelSmall?.copyWith(color: cs.error),
                                ),
                              ),
                            if (_eq.supportsLimiter) ...[
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: const Text(
                                  'Auto-Headroom',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                                subtitle: Text(
                                  cfg.autoHeadroom
                                      ? 'Compensation: ${_formatDb(cfg.computedHeadroomDb)}'
                                      : 'Manual headroom (may clip on heavy boosts)',
                                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                                ),
                                value: cfg.autoHeadroom,
                                onChanged: (v) {
                                  HapticFeedback.selectionClick();
                                  _eq.setAutoHeadroom(v);
                                },
                              ),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: const Text(
                                  'Anti-Clipping Limiter',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                                subtitle: Text(
                                  'Soft-knee ceiling at -0.5 dB',
                                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                                ),
                                value: cfg.limiterEnabled,
                                onChanged: (v) {
                                  HapticFeedback.selectionClick();
                                  _eq.setLimiterEnabled(v);
                                },
                              ),
                            ],
                            const Divider(height: 20),
                            _SliderRow(
                              label: 'Bass Boost',
                              valueLabel: '${(cfg.bassBoost * 100).round()}%',
                              value: cfg.bassBoost,
                              min: 0.0,
                              max: 1.0,
                              divisions: 20,
                              onReset: () {
                                HapticFeedback.lightImpact();
                                _eq.setBassBoost(0.0);
                              },
                              onChanged: _eq.setBassBoost,
                            ),
                            Row(
                              children: [
                                Text(
                                  'Bass Shelf',
                                  style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                                ),
                                const Spacer(),
                                for (final hz in const [60, 80, 100]) ...[
                                  const SizedBox(width: 6),
                                  ChoiceChip(
                                    label: Text('$hz Hz'),
                                    selected: cfg.bassFrequencyHz == hz,
                                    visualDensity: VisualDensity.compact,
                                    onSelected: (_) {
                                      HapticFeedback.selectionClick();
                                      _eq.setBassFrequencyHz(hz);
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 18),

                      // Stereo & Mono Controls Card
                      const _SectionHeader(
                        icon: Icons.surround_sound_rounded,
                        title: 'Stereo & Mono Controls',
                      ),
                      const SizedBox(height: 8),
                      _CardContainer(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SwitchListTile.adaptive(
                              key: const ValueKey<String>('eq_mono_toggle'),
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: const Text(
                                'Mono Audio',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              subtitle: Text(
                                _eq.systemMonoEnabled
                                    ? 'System Mono Audio is active (Virtualizer bypassed)'
                                    : 'Combine left and right channels into mono',
                                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                              ),
                              value: cfg.monoEnabled || _eq.systemMonoEnabled,
                              onChanged: (v) async {
                                HapticFeedback.selectionClick();
                                final needsSettings = await _eq.toggleMono(v);
                                if (needsSettings && context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: const Text(
                                        'Toggle "Mono audio" in Android Audio Adjustment settings.',
                                      ),
                                      behavior: SnackBarBehavior.floating,
                                      action: SnackBarAction(
                                        label: 'Open',
                                        onPressed: _eq.openMonoAudioSettings,
                                      ),
                                    ),
                                  );
                                }
                              },
                            ),
                            const Divider(height: 20),
                            Opacity(
                              opacity: cfg.monoEnabled ? 0.45 : 1.0,
                              child: IgnorePointer(
                                ignoring: cfg.monoEnabled,
                                child: _SliderRow(
                                  label: 'Stereo Width (Virtualizer)',
                                  valueLabel: '${(cfg.virtualizer * 100).round()}%',
                                  value: cfg.virtualizer,
                                  min: 0.0,
                                  max: 1.0,
                                  divisions: 20,
                                  onReset: () {
                                    HapticFeedback.lightImpact();
                                    _eq.setVirtualizer(0.0);
                                  },
                                  onChanged: _eq.setVirtualizer,
                                ),
                              ),
                            ),
                            if (_eq.supportsBalance) ...[
                              const Divider(height: 20),
                              _SliderRow(
                                label: 'Left / Right Balance',
                                valueLabel: _formatBalance(cfg.balance),
                                value: cfg.balance,
                                min: -1.0,
                                max: 1.0,
                                divisions: 40,
                                onReset: () {
                                  HapticFeedback.lightImpact();
                                  _eq.setBalance(0.0);
                                },
                                onChanged: _eq.setBalance,
                              ),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('L', style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                                  Text('Center', style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                                  Text('R', style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _EngineStatusStrip extends StatelessWidget {
  final int sessionId;
  final String activeEngine;
  final String? lastError;
  final bool useCompatibilityEngine;
  final ValueChanged<bool> onToggleCompat;

  const _EngineStatusStrip({
    required this.sessionId,
    required this.activeEngine,
    required this.lastError,
    required this.useCompatibilityEngine,
    required this.onToggleCompat,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    final engineLabel = switch (activeEngine) {
      'dynamicsProcessing' => '10-Band DSP active (Session #$sessionId)',
      'legacyEqualizer' => 'Hardware EQ active (Session #$sessionId)',
      _ => sessionId > 0
          ? 'Attached to Session #$sessionId'
          : 'Play a track to engage audio engine',
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                sessionId > 0
                    ? Icons.check_circle_rounded
                    : Icons.graphic_eq_rounded,
                size: 16,
                color: sessionId > 0 ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  engineLabel,
                  style: tt.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
              ),
              FilterChip(
                label: const Text('Compat EQ'),
                selected: useCompatibilityEngine,
                visualDensity: VisualDensity.compact,
                onSelected: onToggleCompat,
              ),
            ],
          ),
          if (lastError != null && lastError!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                lastError!,
                style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget? trailing;

  const _SectionHeader({
    required this.icon,
    required this.title,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 18, color: cs.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: cs.primary,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.7,
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class _CardContainer extends StatelessWidget {
  final Widget child;
  const _CardContainer({required this.child});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: child,
    );
  }
}

class _SliderRow extends StatelessWidget {
  final String label;
  final String valueLabel;
  final Color? valueColor;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final VoidCallback onReset;
  final ValueChanged<double> onChanged;

  const _SliderRow({
    required this.label,
    required this.valueLabel,
    this.valueColor,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onReset,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onReset,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Text(
                  valueLabel,
                  style: tt.labelLarge?.copyWith(
                    color: valueColor ?? cs.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _GraphicEqBoard extends StatelessWidget {
  final List<double> gains;
  final List<String> labels;
  final void Function(int index, double db) onChanged;
  final ValueChanged<int> onDoubleTapBand;

  const _GraphicEqBoard({
    required this.gains,
    required this.labels,
    required this.onChanged,
    required this.onDoubleTapBand,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    const double sliderHeight = 168.0;

    return SizedBox(
      height: sliderHeight + 44,
      child: Stack(
        children: [
          Positioned(
            left: 12,
            right: 12,
            top: 22,
            height: sliderHeight,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _EqCurvePainter(
                  gains: gains,
                  lineColor: cs.primary,
                  zeroLineColor: cs.outlineVariant.withValues(alpha: 0.45),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (int i = 0; i < gains.length; i++)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onDoubleTap: () => onDoubleTapBand(i),
                    child: Column(
                      children: [
                        SizedBox(
                          height: 20,
                          child: Center(
                            child: Text(
                              gains[i].abs() < 0.05
                                  ? '0'
                                  : '${gains[i] > 0 ? '+' : ''}${gains[i].toStringAsFixed(gains.length > 5 ? 0 : 1)}',
                              style: tt.labelSmall?.copyWith(
                                fontSize: 10,
                                color: gains[i].abs() >= 0.05
                                    ? cs.primary
                                    : cs.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          height: sliderHeight,
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 3,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 7,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 14,
                              ),
                            ),
                            child: RotatedBox(
                              quarterTurns: 3,
                              child: Slider(
                                value: gains[i].clamp(-15.0, 15.0),
                                min: -15.0,
                                max: 15.0,
                                onChanged: (v) => onChanged(i, v),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 20,
                          child: Center(
                            child: Text(
                              i < labels.length ? labels[i] : '',
                              style: tt.labelSmall?.copyWith(
                                fontSize: 10,
                                color: cs.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EqCurvePainter extends CustomPainter {
  final List<double> gains;
  final Color lineColor;
  final Color zeroLineColor;

  _EqCurvePainter({
    required this.gains,
    required this.lineColor,
    required this.zeroLineColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final zeroY = size.height / 2;
    final zeroPaint = Paint()
      ..color = zeroLineColor
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(0, zeroY), Offset(size.width, zeroY), zeroPaint);

    if (gains.length < 2) return;

    final stepX = size.width / (gains.length - 1);
    final points = <Offset>[
      for (int i = 0; i < gains.length; i++)
        Offset(
          i * stepX,
          zeroY - (gains[i].clamp(-15.0, 15.0) / 15.0) * (size.height * 0.44),
        ),
    ];

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (int i = 0; i < points.length - 1; i++) {
      final midX = (points[i].dx + points[i + 1].dx) / 2;
      path.cubicTo(
        midX,
        points[i].dy,
        midX,
        points[i + 1].dy,
        points[i + 1].dx,
        points[i + 1].dy,
      );
    }

    final fillPath = Path.from(path)
      ..lineTo(points.last.dx, zeroY)
      ..lineTo(points.first.dx, zeroY)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          lineColor.withValues(alpha: 0.22),
          lineColor.withValues(alpha: 0.04),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fillPath, fillPaint);

    final strokePaint = Paint()
      ..color = lineColor.withValues(alpha: 0.65)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;
    canvas.drawPath(path, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _EqCurvePainter oldDelegate) {
    if (oldDelegate.lineColor != lineColor ||
        oldDelegate.zeroLineColor != zeroLineColor ||
        oldDelegate.gains.length != gains.length) {
      return true;
    }
    for (int i = 0; i < gains.length; i++) {
      if (oldDelegate.gains[i] != gains[i]) return true;
    }
    return false;
  }
}

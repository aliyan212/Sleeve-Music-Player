import 'dart:math' as math;

class EqualizerConfig {
  static const List<String> bandLabels10 = [
    '31',
    '62',
    '125',
    '250',
    '500',
    '1k',
    '2k',
    '4k',
    '8k',
    '16k',
  ];

  static const List<String> bandLabels5 = [
    '60',
    '230',
    '910',
    '3.6k',
    '14k',
  ];

  final bool enabled;
  final int bandCount; // 5 or 10
  final List<double> bandGainsDb; // -15.0 .. +15.0
  final double preampDb; // -12.0 .. +12.0
  final bool autoHeadroom;
  final bool limiterEnabled;
  final double bassBoost; // 0.0 .. 1.0
  final int bassFrequencyHz; // 60, 80, 100
  final double virtualizer; // 0.0 .. 1.0
  final double balance; // -1.0 (L) .. +1.0 (R)
  final bool monoEnabled;
  final String activeCurveName;

  const EqualizerConfig({
    this.enabled = false,
    this.bandCount = 10,
    required this.bandGainsDb,
    this.preampDb = 0.0,
    this.autoHeadroom = true,
    this.limiterEnabled = true,
    this.bassBoost = 0.0,
    this.bassFrequencyHz = 80,
    this.virtualizer = 0.0,
    this.balance = 0.0,
    this.monoEnabled = false,
    this.activeCurveName = 'Flat',
  });

  factory EqualizerConfig.defaults({int bandCount = 10}) {
    final count = bandCount == 5 ? 5 : 10;
    return EqualizerConfig(
      enabled: false,
      bandCount: count,
      bandGainsDb: List<double>.filled(count, 0.0),
    );
  }

  List<String> get bandLabels => bandCount == 5 ? bandLabels5 : bandLabels10;

  /// Gentle proportional headroom attenuation in dB so positive EQ/bass boosts
  /// remain immediately punchy while the anti-clipping limiter prevents distortion.
  double get computedHeadroomDb {
    if (!autoHeadroom) return 0.0;
    double maxPos = 0.0;
    for (final g in bandGainsDb) {
      if (g > maxPos) maxPos = g;
    }
    final peakBoost = maxPos + (bassBoost * 9.0);
    final excess = peakBoost - 3.0;
    if (excess <= 0.0) return 0.0;
    return -math.min(excess * 0.5, 6.0);
  }

  EqualizerConfig copyWith({
    bool? enabled,
    int? bandCount,
    List<double>? bandGainsDb,
    double? preampDb,
    bool? autoHeadroom,
    bool? limiterEnabled,
    double? bassBoost,
    int? bassFrequencyHz,
    double? virtualizer,
    double? balance,
    bool? monoEnabled,
    String? activeCurveName,
  }) {
    final targetCount = (bandCount ?? this.bandCount) == 5 ? 5 : 10;
    final rawBands = bandGainsDb ?? this.bandGainsDb;
    final normalizedBands = rawBands.length == targetCount
        ? List<double>.unmodifiable(
            rawBands.map((v) => v.clamp(-15.0, 15.0).toDouble()),
          )
        : resampleBands(rawBands, targetCount);

    return EqualizerConfig(
      enabled: enabled ?? this.enabled,
      bandCount: targetCount,
      bandGainsDb: normalizedBands,
      preampDb: (preampDb ?? this.preampDb).clamp(-12.0, 12.0).toDouble(),
      autoHeadroom: autoHeadroom ?? this.autoHeadroom,
      limiterEnabled: limiterEnabled ?? this.limiterEnabled,
      bassBoost: (bassBoost ?? this.bassBoost).clamp(0.0, 1.0).toDouble(),
      bassFrequencyHz: bassFrequencyHz ?? this.bassFrequencyHz,
      virtualizer:
          (virtualizer ?? this.virtualizer).clamp(0.0, 1.0).toDouble(),
      balance: (balance ?? this.balance).clamp(-1.0, 1.0).toDouble(),
      monoEnabled: monoEnabled ?? this.monoEnabled,
      activeCurveName: activeCurveName ?? this.activeCurveName,
    );
  }

  static List<double> resampleBands(List<double> source, int targetCount) {
    if (source.isEmpty) return List<double>.filled(targetCount, 0.0);
    if (source.length == targetCount) {
      return List<double>.unmodifiable(
        source.map((v) => v.clamp(-15.0, 15.0).toDouble()),
      );
    }
    if (source.length == 1) {
      return List<double>.filled(
        targetCount,
        source.first.clamp(-15.0, 15.0).toDouble(),
      );
    }
    return List<double>.generate(targetCount, (i) {
      final pos = (i / (targetCount - 1)) * (source.length - 1);
      final lo = pos.floor();
      final hi = pos.ceil();
      final t = pos - lo;
      final interpolated = source[lo] * (1.0 - t) + source[hi] * t;
      return double.parse(
        interpolated.clamp(-15.0, 15.0).toStringAsFixed(1),
      );
    }, growable: false);
  }

  Map<String, dynamic> toNativePayload() => {
    'enabled': enabled,
    'bandCount': bandCount,
    'bandGainsDb': bandGainsDb,
    'preampDb': preampDb,
    'autoHeadroom': autoHeadroom,
    'limiterEnabled': limiterEnabled,
    'bassBoost': bassBoost,
    'bassFrequencyHz': bassFrequencyHz,
    'virtualizer': monoEnabled ? 0.0 : virtualizer,
    'balance': balance,
    'monoEnabled': monoEnabled,
  };

  Map<String, dynamic> toJson() => {
    ...toNativePayload(),
    'virtualizer': virtualizer,
    'activeCurveName': activeCurveName,
  };

  factory EqualizerConfig.fromJson(Map<String, dynamic> json) {
    final count = ((json['bandCount'] as num?)?.toInt() ?? 10) == 5 ? 5 : 10;
    final rawBands = (json['bandGainsDb'] as List<dynamic>?)
            ?.map((e) => (e as num).toDouble())
            .toList(growable: false) ??
        List<double>.filled(count, 0.0);
    return EqualizerConfig(
      enabled: (json['enabled'] as bool?) ?? false,
      bandCount: count,
      bandGainsDb: resampleBands(rawBands, count),
      preampDb: ((json['preampDb'] as num?)?.toDouble() ?? 0.0)
          .clamp(-12.0, 12.0)
          .toDouble(),
      autoHeadroom: (json['autoHeadroom'] as bool?) ?? true,
      limiterEnabled: (json['limiterEnabled'] as bool?) ?? true,
      bassBoost: ((json['bassBoost'] as num?)?.toDouble() ?? 0.0)
          .clamp(0.0, 1.0)
          .toDouble(),
      bassFrequencyHz: (json['bassFrequencyHz'] as num?)?.toInt() ?? 80,
      virtualizer: ((json['virtualizer'] as num?)?.toDouble() ?? 0.0)
          .clamp(0.0, 1.0)
          .toDouble(),
      balance: ((json['balance'] as num?)?.toDouble() ?? 0.0)
          .clamp(-1.0, 1.0)
          .toDouble(),
      monoEnabled: (json['monoEnabled'] as bool?) ?? false,
      activeCurveName: (json['activeCurveName'] ?? 'Flat').toString(),
    );
  }
}

class EqCurveTemplate {
  final String name;
  final List<double> gains10;

  const EqCurveTemplate(this.name, this.gains10);

  List<double> gainsForBandCount(int bandCount) =>
      EqualizerConfig.resampleBands(gains10, bandCount);
}

const List<EqCurveTemplate> kEqCurveTemplates = [
  EqCurveTemplate('Flat', [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  EqCurveTemplate('Bass Boost', [5.5, 4.5, 3.0, 1.0, 0, 0, 0, 0.5, 1.0, 1.0]),
  EqCurveTemplate('Vocal Clarity', [-2.0, -1.5, -0.5, 1.5, 3.5, 4.0, 3.0, 1.5, 0.5, -0.5]),
  EqCurveTemplate('Warm Vinyl', [3.0, 2.5, 1.5, 0.5, 0, -0.5, -1.0, -1.5, -2.0, -2.5]),
  EqCurveTemplate('Rock', [4.0, 3.0, 1.0, -1.0, -1.5, 0.5, 2.5, 3.5, 4.0, 3.5]),
  EqCurveTemplate('Electronic', [5.0, 4.0, 1.5, 0, -1.5, 0.5, 2.0, 3.5, 4.5, 4.0]),
  EqCurveTemplate('Acoustic', [2.0, 1.5, 1.0, 0.5, 1.5, 2.0, 2.5, 2.0, 1.5, 1.0]),
  EqCurveTemplate('Classical', [3.0, 2.0, 1.0, 0, -0.5, -0.5, 0, 1.5, 2.5, 3.0]),
  EqCurveTemplate('Late Night', [3.5, 2.5, 1.0, -1.0, -1.5, -1.0, 0.5, 2.0, 3.0, 2.5]),
];

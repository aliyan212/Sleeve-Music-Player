import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_player/data/models/equalizer_models.dart';
import 'package:music_player/pages/equalizer_page.dart';
import 'package:music_player/services/audio_effects_controller.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AudioEffectsController.instance.resetForTesting(supported: true);
  });

  group('AudioEffectsController EQ, headroom, Mono & compatibility engine', () {
    test('pushes EQ, preamp, bass boost, stereo width, balance & mono to native', () async {
      final eq = AudioEffectsController.instance;
      final payloads = <Map<String, dynamic>>[];
      eq.debugApplyProfileOverride = (p) async => payloads.add(p);

      eq.setEnabled(true);
      eq.setBandGain(0, 6.0);
      eq.setPreampDb(3.5);
      eq.setBassBoost(0.7);
      eq.setVirtualizer(0.5);
      eq.setBalance(-0.25);
      await Future<void>.delayed(Duration.zero);

      expect(eq.isEnabled, isTrue);
      expect((payloads.last['bandGainsDb'] as List).first, 6.0);
      expect(payloads.last['preampDb'], 3.5);
      expect(payloads.last['bassBoost'], closeTo(0.7, 0.001));
      expect(payloads.last['virtualizer'], closeTo(0.5, 0.001));
      expect(payloads.last['balance'], closeTo(-0.25, 0.001));

      // Enabling Mono automatically zeroes virtualizer in native payload
      await eq.toggleMono(true);
      await Future<void>.delayed(Duration.zero);
      expect(eq.config.monoEnabled, isTrue);
      expect(payloads.last['monoEnabled'], isTrue);
      expect(payloads.last['virtualizer'], 0.0);
    });

    test('computedHeadroomDb is proportional and 5/10 band resampling works', () {
      final cfg = EqualizerConfig.defaults().copyWith(
        enabled: true,
        bandGainsDb: [6.0, 4.0, 2.0, 0, 0, 0, 0, 0, 0, 0],
        bassBoost: 0.5, // +4.5 dB shelf -> peak 10.5 -> excess 7.5 -> -3.75 dB
        autoHeadroom: true,
      );
      expect(cfg.computedHeadroomDb, closeTo(-3.75, 0.01));

      final capped = cfg.copyWith(
        bandGainsDb: [12.0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        bassBoost: 1.0,
      );
      expect(capped.computedHeadroomDb, closeTo(-6.0, 0.01));

      final disabled = capped.copyWith(autoHeadroom: false);
      expect(disabled.computedHeadroomDb, 0.0);

      final fiveBand = cfg.copyWith(bandCount: 5);
      expect(fiveBand.bandGainsDb, hasLength(5));
      expect(fiveBand.bandGainsDb.first, 6.0);
    });

    test('persists EQ settings, mono, and compatibility engine across restarts', () async {
      final eq = AudioEffectsController.instance;
      eq.setEnabled(true);
      eq.setPreampDb(4.0);
      eq.setBassBoost(0.6);
      eq.setUseCompatibilityEngine(true);
      await eq.toggleMono(true);
      await eq.flushPersistenceForTesting();

      eq.resetForTesting(supported: true);
      await eq.init();
      expect(eq.isEnabled, isTrue);
      expect(eq.config.preampDb, 4.0);
      expect(eq.config.bassBoost, closeTo(0.6, 0.001));
      expect(eq.config.monoEnabled, isTrue);
      expect(eq.useCompatibilityEngine, isTrue);
    });
  });

  group('EqualizerPage widget', () {
    testWidgets('renders master toggle, EQ controls, and Mono switch without device picker', (tester) async {
      final eq = AudioEffectsController.instance;

      await tester.pumpWidget(
        const MaterialApp(home: EqualizerPage()),
      );
      await tester.pumpAndSettle();

      expect(find.text('Playback Devices'), findsNothing);
      expect(find.byKey(const ValueKey<String>('eq_master_toggle')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('eq_master_toggle')));
      await tester.pumpAndSettle();
      expect(eq.isEnabled, isTrue);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('eq_mono_toggle')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Mono Audio'), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
    });
  });
}

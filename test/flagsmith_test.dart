// ignore_for_file: avoid_print
import 'package:flutter_test/flutter_test.dart';
import 'package:flagsmith/flagsmith.dart';

void main() {
  test('Flagsmith live API fetch test', () async {
    final flagsmithClient = FlagsmithClient(
      apiKey: '8MssXUVd7b2S3fyqMztsRm',
      config: const FlagsmithConfig(
        enableEvents: false,
        enableAnalytics: false,
      ),
    );

    try {
      final flags = await flagsmithClient.getFeatureFlags();
      print('Flags count: ${flags.length}');
      for (var f in flags) {
        print('Flag: ${f.feature.name}, enabled: ${f.enabled}, stateValue: ${f.stateValue}');
      }

      final hasFlag = await flagsmithClient.hasFeatureFlag('payment_resilience_experience');
      final isEnabled = await flagsmithClient.isFeatureFlagEnabled('payment_resilience_experience');
      final featureValue = await flagsmithClient.getFeatureFlagValue('payment_resilience_experience');

      print('payment_resilience_experience hasFeatureFlag: $hasFlag');
      print('payment_resilience_experience isFeatureFlagEnabled: $isEnabled');
      print('payment_resilience_experience value: $featureValue');

      expect(hasFlag, isTrue);
    } finally {
      await flagsmithClient.close();
    }
  });
}

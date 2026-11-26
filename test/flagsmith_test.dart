// ignore_for_file: avoid_print
import 'package:flutter_test/flutter_test.dart';
import 'package:flagsmith/flagsmith.dart';

void main() {
  const envKey = String.fromEnvironment('FLAGSMITH_ENV_KEY');

  test(
    'Flagsmith live API fetch test',
    () async {
      final flagsmithClient = FlagsmithClient(
        apiKey: envKey,
        config: const FlagsmithConfig(
          enableEvents: false,
          enableAnalytics: false,
        ),
      );

      try {
        final flags = await flagsmithClient.getFeatureFlags();
        print('Flags count: ${flags.length}');
        for (var f in flags) {
          print(
              'Flag: ${f.feature.name}, enabled: ${f.enabled}, stateValue: ${f.stateValue}');
        }

        final hasFlag = await flagsmithClient
            .hasFeatureFlag('payment_resilience_experience');
        expect(hasFlag, isTrue);
      } finally {
        await flagsmithClient.close();
      }
    },
    skip: envKey.isEmpty
        ? 'Provide --dart-define=FLAGSMITH_ENV_KEY=<key> to run live Flagsmith API test.'
        : false,
  );
}

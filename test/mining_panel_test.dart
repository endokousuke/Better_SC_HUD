import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sc_better_hud/hud/mining/wiki_mining_api.dart';
import 'package:sc_better_hud/hud/widgets/mining_panel.dart';
import 'package:sc_better_hud/telemetry/telemetry_frame.dart';

void main() {
  testWidgets(
    'retains probabilities through two retries, then allows manual retry',
    (tester) async {
      final api = _PartialMiningApi();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiningPanel(
              location: const TelemetryLocation(
                hierarchy: [TelemetryLocationName(displayName: 'CRU L1')],
              ),
              api: api,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(api.attempts, [false]);
      expect(find.text('17.8%'), findsOneWidget);
      expect(find.text('正在重试失败项……'), findsOneWidget);
      expect(find.text('重试失败项'), findsNothing);

      for (var count = 1; count <= 2; count++) {
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(api.attempts, hasLength(1 + count));
        expect(find.text('17.8%'), findsOneWidget);
      }
      await tester.pump(const Duration(seconds: 5));
      expect(api.attempts, [false, true, true]);
      expect(find.text('重试失败项'), findsOneWidget);
      await tester.tap(find.text('重试失败项'));
      await tester.pumpAndSettle();
      expect(api.attempts, [false, true, true, true]);
      expect(find.text('34.77%'), findsOneWidget);
      expect(find.text('重试失败项'), findsNothing);
    },
  );

  testWidgets(
    'shows the current location while scanning and ignores old scans',
    (tester) async {
      final oldLocation = Completer<Map<String, dynamic>>();
      final api = WikiMiningApi(
        getJson: (uri) async {
          if (uri.queryParameters['filter[name]'] == 'Lyria') {
            return oldLocation.future;
          }
          if (uri.queryParameters['filter[name]'] == 'Wala') {
            return {
              'data': [
                {
                  'uuid': 'wala-id',
                  'name': 'Wala',
                  'type': {'name': 'Moon'},
                },
              ],
            };
          }
          expect(uri.path, '/api/locations/wala-id/commodities');
          return {'data': []};
        },
      );

      Future<void> show(String name) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiningPanel(
              location: TelemetryLocation(
                hierarchy: [
                  const TelemetryLocationName(displayName: 'Stanton System'),
                  TelemetryLocationName(displayName: name),
                ],
              ),
              api: api,
            ),
          ),
        ),
      );

      await show('Lyria');
      expect(find.text('Lyria'), findsOneWidget);
      expect(find.text('扫描中……'), findsOneWidget);

      await show('Wala');
      await tester.pumpAndSettle();
      expect(find.text('Wala'), findsOneWidget);
      expect(find.text('此地点暂无该方式的矿物数据'), findsOneWidget);

      oldLocation.complete({
        'data': [
          {
            'uuid': 'lyria-id',
            'name': 'Lyria',
            'type': {'name': 'Moon'},
          },
        ],
      });
      await tester.pumpAndSettle();
      expect(find.text('Wala'), findsOneWidget);
      expect(find.text('Lyria'), findsNothing);
    },
  );
}

class _PartialMiningApi extends WikiMiningApi {
  final attempts = <bool>[];

  @override
  Future<MiningLocation?> resolveLocation(TelemetryLocation location) async =>
      const MiningLocation('cru-l1', 'CRU L1');

  @override
  Future<List<MiningMineral>> minerals(
    MiningLocation location,
    MiningMethod method, {
    bool retryFailedDetails = false,
    ValueChanged<List<MiningMineral>>? onProgress,
  }) async {
    attempts.add(retryFailedDetails);
    return [
      const MiningMineral('Iron', 17.8, 17.8),
      if (attempts.length <= 3)
        const MiningMineral('Copper', null, null, detailFailed: true)
      else
        const MiningMineral('Copper', 34.77, 34.77),
    ];
  }
}

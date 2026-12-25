import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sc_better_hud/hud/mining/mining_endpoints.dart';
import 'package:sc_better_hud/hud/mining/wiki_mining_api.dart';
import 'package:sc_better_hud/telemetry/telemetry_frame.dart';

void main() {
  test(
    'uses the backup after a failed primary and keeps a valid empty result',
    () async {
      final requests = <Uri>[];
      final api = WikiMiningApi(
        endpoints: MiningEndpoints(
          primary: Uri.parse('https://primary.example:8080'),
          backup: Uri.parse('https://backup.example'),
        ),
        getJson: (uri) async {
          requests.add(uri);
          if (uri.host == 'primary.example') throw TimeoutException('timeout');
          return {'data': []};
        },
      );
      const location = MiningLocation('lyria', 'Lyria');
      expect(await api.minerals(location, MiningMethod.roc), isEmpty);
      expect(requests.map((uri) => uri.authority), [
        'primary.example:8080',
        'backup.example',
      ]);
      expect(requests.first.path, '/api/locations/lyria/commodities');
      expect(requests.first.queryParameters['filter[ground_vehicle]'], 'true');
      expect(requests.last.query, requests.first.query);

      final emptyPrimary = WikiMiningApi(
        getJson: (uri) async {
          expect(uri.authority, 'sc.mining.tmt.best:8080');
          return {'data': []};
        },
      );
      expect(await emptyPrimary.minerals(location, MiningMethod.ship), isEmpty);
    },
  );

  test('does not query a hierarchy containing only the star system', () async {
    final api = WikiMiningApi(
      getJson: (uri) async {
        fail('Unexpected Wiki request: $uri');
      },
    );
    const location = TelemetryLocation(
      hierarchy: [TelemetryLocationName(displayName: 'Stanton System')],
    );
    expect(WikiMiningApi.hasLocalLocation(location), isFalse);
    expect(await api.resolveLocation(location), isNull);
  });

  test(
    'looks up Grim HEX by name instead of its unlisted telemetry tag',
    () async {
      final api = WikiMiningApi(
        getJson: (uri) async {
          expect(uri.queryParameters['filter[name]'], 'Grim HEX');
          expect(uri.queryParameters['filter[tag]'], isNull);
          return {
            'data': [
              {'uuid': 'grim-hex-id', 'name': 'Grim HEX', 'slug': 'grim-hex'},
            ],
          };
        },
      );
      const location = TelemetryLocation(
        hierarchy: [
          TelemetryLocationName(displayName: 'Stanton System'),
          TelemetryLocationName(displayName: 'Yela'),
          TelemetryLocationName(id: 'GrimHEX', displayName: 'Grim HEX'),
        ],
      );
      expect((await api.resolveLocation(location))?.uuid, 'grim-hex-id');
    },
  );

  test('keeps partial results and retries only failed details', () async {
    final calls = <String>[];
    final copperResponse = Completer<Map<String, dynamic>>();
    final ironReady = Completer<void>();
    final updates = <List<MiningMineral>>[];
    var copperAttempts = 0;
    final api = WikiMiningApi(
      endpoints: MiningEndpoints(
        primary: MiningEndpoints.defaults.primary,
        backup: MiningEndpoints.defaults.primary,
      ),
      getJson: (uri) async {
        calls.add(uri.path);
        if (uri.path == '/api/locations/cru-l1/commodities') {
          return {
            'data': [
              for (final name in ['Iron', 'Copper'])
                {
                  'uuid': name.toLowerCase(),
                  'name': name,
                  'locations': [
                    {
                      'uuid': 'cru-l1',
                      'entries': [
                        {'group_name': MiningMethod.ship.group},
                      ],
                    },
                  ],
                },
            ],
          };
        }
        if (uri.path.endsWith('/copper') && copperAttempts++ == 0) {
          return copperResponse.future;
        }
        return {
          'data': {
            'locations': [
              {
                'uuid': 'cru-l1',
                'resources': [
                  {
                    'group_name': MiningMethod.ship.group,
                    'relative_probability_min_percent': 17.8,
                    'relative_probability_max_percent': 17.8,
                  },
                ],
              },
            ],
          },
        };
      },
    );
    const location = MiningLocation('cru-l1', 'CRU L1');
    final lookup = api.minerals(
      location,
      MiningMethod.ship,
      onProgress: (minerals) {
        updates.add(minerals);
        if (minerals.first.maximumPercent != null && !ironReady.isCompleted) {
          ironReady.complete();
        }
      },
    );
    await ironReady.future;
    expect(updates.first.map((mineral) => mineral.name), ['Iron', 'Copper']);
    expect(updates.first.every((mineral) => mineral.detailPending), isTrue);
    expect(updates.last.first.maximumPercent, 17.8);
    expect(updates.last.last.detailPending, isTrue);
    copperResponse.completeError(TimeoutException('Copper details timed out'));
    final partial = await lookup;
    expect(partial.first.name, 'Iron');
    expect(partial.first.maximumPercent, 17.8);
    expect(partial.last.name, 'Copper');
    expect(partial.last.detailFailed, isTrue);
    expect(partial.last.maximumPercent, isNull);
    final complete = await api.minerals(
      location,
      MiningMethod.ship,
      retryFailedDetails: true,
    );
    expect(complete.every((mineral) => !mineral.detailFailed), isTrue);
    expect(complete.first.maximumPercent, 17.8);
    expect(calls, [
      '/api/locations/cru-l1/commodities',
      '/api/commodities/iron',
      '/api/commodities/copper',
      '/api/commodities/copper',
    ]);
  });

  test(
    'resolves a Lagrange point using its Wiki tag after the raw ID',
    () async {
      final tags = <String?>[];
      final api = WikiMiningApi(
        getJson: (uri) async {
          final tag = uri.queryParameters['filter[tag]'];
          tags.add(tag);
          return {
            'data': [
              if (tag == 'CRU_L1')
                {
                  'uuid': 'cf2fd473-25c6-4ae5-83c7-9d3d479bc8cf',
                  'name': 'CRU L1',
                  'tag': {'name': 'CRU_L1'},
                },
            ],
          };
        },
      );
      const location = TelemetryLocation(
        hierarchy: [
          TelemetryLocationName(displayName: 'Stanton'),
          TelemetryLocationName(id: 'RR_CRU_L1'),
        ],
      );
      final result = await api.resolveLocation(location);
      expect(result?.uuid, 'cf2fd473-25c6-4ae5-83c7-9d3d479bc8cf');
      expect(result?.name, 'CRU L1');
      expect(tags, ['RR_CRU_L1', 'CRU_L1']);
    },
  );

  test('resolves a localized moon through its telemetry tag', () async {
    final calls = <Uri>[];
    final api = WikiMiningApi(
      getJson: (uri) async {
        calls.add(uri);
        final tag = uri.queryParameters['filter[tag]'];
        return {
          'data': [
            if (tag == 'Stanton3a')
              {
                'uuid': 'lyria-uuid',
                'name': 'Lyria',
                'tag': {'name': 'Stanton3a'},
                'type': {'name': 'Moon'},
                'parent': {'name': 'ArcCorp'},
              },
          ],
        };
      },
    );
    const location = TelemetryLocation(
      hierarchy: [
        TelemetryLocationName(displayName: 'ArcCorp'),
        TelemetryLocationName(id: 'Stanton3a', displayName: '莉瑞亚'),
      ],
    );
    final result = await api.resolveLocation(location);
    expect(result?.uuid, 'lyria-uuid');
    expect(result?.name, '莉瑞亚');
    expect(calls.map((uri) => uri.queryParameters['filter[tag]']), [
      'Stanton3a',
    ]);
    await api.resolveLocation(location);
    expect(calls, hasLength(1));
  });

  test('queries only the current location when mining data is empty', () async {
    final requests = <Uri>[];
    final api = WikiMiningApi(
      getJson: (uri) async {
        requests.add(uri);
        if (uri.path == '/api/locations') {
          expect(uri.queryParameters['filter[name]'], 'Outpost');
          return {
            'data': [
              {
                'uuid': 'outpost-id',
                'name': 'Outpost',
                'type': {'name': 'Outpost'},
                'has_resources': false,
              },
            ],
          };
        }
        expect(uri.path, '/api/locations/outpost-id/commodities');
        return {'data': []};
      },
    );
    const location = TelemetryLocation(
      hierarchy: [
        TelemetryLocationName(displayName: 'Lyria'),
        TelemetryLocationName(displayName: 'Outpost'),
      ],
    );
    final resolved = await api.resolveLocation(location);
    expect(resolved?.uuid, 'outpost-id');
    expect(await api.minerals(resolved!, MiningMethod.ship), isEmpty);
    expect(requests, hasLength(2));
  });

  test(
    'does not look up ancestors when the current location is unknown',
    () async {
      final queries = <String?>[];
      final api = WikiMiningApi(
        getJson: (uri) async {
          queries.add(uri.queryParameters['filter[name]']);
          return {'data': []};
        },
      );
      const location = TelemetryLocation(
        hierarchy: [
          TelemetryLocationName(displayName: 'Lyria'),
          TelemetryLocationName(displayName: 'Unknown Outpost'),
        ],
      );
      expect(await api.resolveLocation(location), isNull);
      expect(queries, ['Unknown Outpost']);
    },
  );

  test('uses the selected method and matching deposit probabilities', () async {
    final calls = <Uri>[];
    final api = WikiMiningApi(
      getJson: (uri) async {
        calls.add(uri);
        if (uri.path == '/api/locations/lyria-uuid/commodities') {
          return {
            'data': [
              {
                'uuid': 'ore',
                'name': 'Ore',
                'locations': [
                  {
                    'uuid': 'lyria-uuid',
                    'entries': [
                      for (final method in MiningMethod.values)
                        {'group_name': method.group},
                    ],
                  },
                ],
              },
            ],
          };
        }
        expect(uri.path, '/api/commodities/ore');
        return {
          'data': {
            'locations': [
              {
                'uuid': 'lyria-uuid',
                'relative_probability_percent': 99,
                'resources': [
                  for (final method in MiningMethod.values)
                    {
                      'group_name': method.group,
                      'relative_probability_min_percent': 10 + method.index,
                      'relative_probability_max_percent': 20 + method.index,
                    },
                ],
              },
            ],
          },
        };
      },
    );
    const location = MiningLocation('lyria-uuid', 'Lyria');
    for (final method in MiningMethod.values) {
      final result = await api.minerals(location, method);
      expect(result.single.minimumPercent, 10 + method.index);
      expect(result.single.maximumPercent, 20 + method.index);
      expect(
        calls.where(
          (uri) => uri.queryParameters['filter[${method.filter}]'] == 'true',
        ),
        hasLength(1),
      );
      await api.minerals(location, method);
    }
    expect(calls, hasLength(4));
  });
}

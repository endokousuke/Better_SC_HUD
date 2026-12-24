import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sc_better_hud/hud/state/hud_data.dart';
import 'package:sc_better_hud/hud/widgets/hud_panel.dart';
import 'package:sc_better_hud/hud/widgets/hud_theme.dart';
import 'package:sc_better_hud/telemetry/telemetry_frame.dart';

void main() {
  testWidgets('stopping estimate sits below the last Overlay divider', (
    tester,
  ) async {
    const normal = HudData(role: 1);
    const quantum = HudData(role: 1, quantumTraveling: true);
    Future<void> show(
      HudData data, {
      bool overlay = true,
      bool estimate = true,
      bool combat = false,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HudPanel(
            data: data,
            overlay: overlay,
            combat: combat,
            stoppingEstimate: estimate ? (seconds: 19.0, meters: 9025.0) : null,
          ),
        ),
      ),
    );

    await show(normal);
    final time = find.text('预计停止时间');
    expect(find.text('19.0 s'), findsOneWidget);
    expect(find.text('9025 m'), findsOneWidget);
    expect(
      tester.getTopLeft(time).dy,
      greaterThan(tester.getBottomLeft(find.byType(Divider).last).dy),
    );
    await show(normal, overlay: false);
    expect(time, findsOneWidget);
    for (final overlay in [false, true]) {
      await show(normal, overlay: overlay, combat: true);
      expect(time, findsNothing);
      expect(find.text('预计制动距离'), findsNothing);
    }
    await show(quantum);
    expect(time, findsNothing);
    await show(normal, estimate: false);
    expect(time, findsNothing);
  });

  Widget app(HudData? data, {bool feet = false}) => MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: HudPanel(data: data, feet: feet),
      ),
    ),
  );

  testWidgets('roles, units, warning and landing ETA', (tester) async {
    await tester.pumpWidget(
      app(
        const HudData(
          role: 1,
          radarAltitude: 100,
          verticalSpeed: -5,
          gForce: 10.01,
        ),
        feet: true,
      ),
    );
    expect(find.text('328'), findsOneWidget);
    expect(find.text('ft'), findsOneWidget);
    expect(find.text('-16.4'), findsOneWidget);
    expect(find.text('ft/s'), findsOneWidget);
    expect(find.text('m/s'), findsOneWidget);
    expect(find.text('0:20'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('g-value'))).style!.color,
      hudRed,
    );
    await tester.pumpWidget(app(const HudData(role: 3, gForce: 10)));
    expect(find.text('CREW'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('g-value'))).style!.color,
      Colors.white,
    );
    await tester.pumpWidget(app(const HudData(role: 2, radarAltitude: 100)));
    expect(find.byKey(const ValueKey('hud-panel')), findsNothing);
    await tester.pumpWidget(app(null));
    expect(find.byKey(const ValueKey('hud-panel')), findsNothing);
  });

  testWidgets('health, ETA warning and overlay typography', (tester) async {
    for (final overlay in [false, true]) {
      Future<void> show(double height, double? health) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: HudPanel(
                data: HudData(
                  role: 1,
                  radarAltitude: height,
                  verticalSpeed: -10,
                  speedMetersPerSecond: 100,
                  vehicleHealth: health,
                ),
                overlay: overlay,
              ),
            ),
          ),
        ),
      );
      await show(99, 0.75);
      expect(find.text('飞船健康'), findsOneWidget);
      expect(find.text(overlay ? '75 %' : '75'), findsOneWidget);
      expect(tester.widget<Text>(find.text('0:09')).style!.color, hudRed);
      if (overlay) {
        final value = tester.widget<Text>(find.text('100.0 m/s'));
        final label = tester.widget<Text>(find.text('飞行速度'));
        final heading = tester.widget<Text>(find.text('飞行仪表'));
        expect(value.style!.fontSize, 16.5);
        expect(value.style!.fontWeight, FontWeight.w700);
        expect(label.style!.fontSize, 14.3);
        expect(label.style!.fontWeight, FontWeight.w700);
        expect(heading.style!.fontSize, 14.3);
      }
      await show(100, null);
      expect(
        tester.widget<Text>(find.text('0:10')).style!.color,
        overlay ? hudGreen : Colors.white,
      );
    }
  });

  testWidgets('ordered flight metrics and truncate converted height', (
    tester,
  ) async {
    for (final overlay in [false, true]) {
      for (final feet in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: HudPanel(
                  data: const HudData(
                    role: 1,
                    radarAltitude: 100.9,
                    speedMetersPerSecond: 50,
                    verticalSpeed: -5,
                    gForce: 1,
                  ),
                  overlay: overlay,
                  feet: feet,
                ),
              ),
            ),
          ),
        );
        final panel = find.byKey(const ValueKey('hud-panel'));
        final texts = tester
            .widgetList<Text>(
              find.descendant(of: panel, matching: find.byType(Text)),
            )
            .map((text) => text.data)
            .toList();
        final labels = [
          '当前位置',
          '当前过载',
          '飞行速度',
          '垂直速度',
          '雷达高度',
          '矢量角',
          '起落架',
          '飞行模式',
          '估算落地时间',
        ];
        final positions = labels.map(texts.indexOf).toList();
        expect(positions.every((position) => position >= 0), isTrue);
        for (var i = 1; i < positions.length; i++) {
          expect(positions[i], greaterThan(positions[i - 1]));
        }
        expect(
          find.text(
            overlay ? (feet ? '331 ft' : '100 m') : (feet ? '331' : '100'),
          ),
          findsOneWidget,
        );
        expect(find.text(overlay ? '50.0 m/s' : '50.0'), findsOneWidget);
        expect(find.text('0:20'), findsOneWidget);
      }
    }
  });

  testWidgets('landing gear and combat mode in both presentation styles', (
    tester,
  ) async {
    for (final overlay in [false, true]) {
      for (final (state, expected) in [
        (null, '—'),
        (0, '—'),
        (1, '已收起'),
        (2, '展开中'),
        (3, '已展开'),
        (4, '收起中'),
        (99, '—'),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: HudPanel(
                  data: HudData(
                    role: 1,
                    radarAltitude: 100,
                    speedMetersPerSecond: 100,
                    verticalSpeed: -10,
                    gForce: 11,
                    ifcsCoupled: false,
                    landingGearState: state,
                  ),
                  overlay: overlay,
                ),
              ),
            ),
          ),
        );
        final texts = tester
            .widgetList<Text>(
              find.descendant(
                of: find.byKey(const ValueKey('hud-panel')),
                matching: find.byType(Text),
              ),
            )
            .toList();
        final index = texts.indexWhere((text) => text.data == '起落架');
        expect(texts[index + 1].data, expected);
        expect(
          texts.indexWhere((text) => text.data == '飞行模式'),
          greaterThan(index),
        );
      }
      for (final quantum in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: HudPanel(
                  data: HudData(
                    role: 1,
                    radarAltitude: 100,
                    speedMetersPerSecond: 100,
                    verticalSpeed: -10,
                    gForce: 11,
                    ifcsCoupled: false,
                    landingGearState: 3,
                    quantumTraveling: quantum,
                  ),
                  overlay: overlay,
                  combat: true,
                ),
              ),
            ),
          ),
        );
        for (final label in ['当前位置', '当前过载', '起落架', '飞行模式', '估算落地时间']) {
          expect(find.text(label), findsNothing);
        }
        expect(find.text('飞船健康'), findsOneWidget);
        expect(find.text(quantum ? '量子目的地' : '飞行速度'), findsOneWidget);
        if (!quantum) expect(find.text('雷达高度'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('coupling state is shown in both panels including deep space', (
    tester,
  ) async {
    for (final overlay in [false, true]) {
      for (final (coupled, label, warning) in [
        (true, '耦合', false),
        (false, '解耦', true),
        (null, '—', false),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: HudPanel(
                  data: HudData(role: 1, ifcsCoupled: coupled),
                  overlay: overlay,
                ),
              ),
            ),
          ),
        );
        expect(find.text('飞行模式'), findsOneWidget);
        final panel = find.byKey(const ValueKey('hud-panel'));
        final texts = tester
            .widgetList<Text>(
              find.descendant(of: panel, matching: find.byType(Text)),
            )
            .toList();
        final index = texts.indexWhere((text) => text.data == '飞行模式');
        expect(texts[index + 1].data, label);
        expect(
          texts[index + 1].style?.color,
          warning ? hudRed : (overlay ? hudGreen : Colors.white),
        );
        expect(find.text('估算落地时间'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('quantum information appears only during travel in both modes', (
    tester,
  ) async {
    for (final overlay in [false, true]) {
      Future<void> show({required bool traveling}) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HudPanel(
              overlay: overlay,
              data: HudData(
                role: 1,
                quantumTraveling: traveling,
                destination: 'Hurston',
                quantumEtaSeconds: 90,
              ),
            ),
          ),
        ),
      );
      await show(traveling: false);
      expect(find.text('飞行速度'), findsOneWidget);
      expect(find.text('量子目的地'), findsNothing);
      expect(find.text('预计抵达'), findsNothing);
      await show(traveling: true);
      expect(find.text('Hurston'), findsOneWidget);
      expect(find.text('飞行速度'), findsNothing);
      expect(find.text('1:30'), findsOneWidget);
      await show(traveling: false);
      expect(find.text('飞行速度'), findsOneWidget);
      expect(find.text('Hurston'), findsNothing);
      expect(find.text('预计抵达'), findsNothing);
    }
  });

  testWidgets('switching flight and quantum never retains old fields', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(const HudData(role: 1, radarAltitude: 123, verticalSpeed: -2)),
    );
    expect(find.text('123'), findsOneWidget);
    await tester.pumpWidget(
      app(
        const HudData(
          role: 1,
          quantumTraveling: true,
          destination: 'ArcCorp',
          quantumEtaSeconds: 30,
        ),
      ),
    );
    expect(find.text('ArcCorp'), findsOneWidget);
    expect(find.text('0:30'), findsOneWidget);
    expect(find.text('雷达高度'), findsNothing);
    expect(find.text('矢量角'), findsNothing);
    await tester.pumpWidget(
      app(const HudData(role: 1, quantumTraveling: true)),
    );
    expect(find.text('ArcCorp'), findsNothing);
    expect(find.text('0:30'), findsNothing);
    expect(find.text('—'), findsNWidgets(4));
    await tester.pumpWidget(app(const HudData(role: 1)));
    expect(find.text('量子目的地'), findsNothing);
    expect(find.text('123'), findsNothing);
    expect(find.text('—'), findsNWidgets(6));
  });

  testWidgets(
    'invalid height hides altitude, speed and landing ETA in both modes',
    (tester) async {
      for (final altitude in [
        null,
        -1.0,
        double.nan,
        double.infinity,
        radarAltitudeSentinel,
        radarAltitudeSentinel * 2,
      ]) {
        for (final overlay in [false, true]) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: HudPanel(
                  data: HudData(
                    role: 1,
                    radarAltitude: altitude,
                    verticalSpeed: -5,
                    gForce: 2,
                  ),
                  overlay: overlay,
                ),
              ),
            ),
          );
          expect(find.text('雷达高度'), findsNothing);
          expect(find.text('垂直速度'), findsNothing);
          expect(find.text('矢量角'), findsNothing);
          expect(find.text('估算落地时间'), findsNothing);
          expect(find.text('当前位置'), findsOneWidget);
          expect(find.text('飞行速度'), findsOneWidget);
          expect(
            find.text(overlay ? '— m/s' : '—'),
            overlay ? findsOneWidget : findsNWidgets(5),
          );
        }
      }
    },
  );

  testWidgets('path angle and speed units in normal and overlay panels', (
    tester,
  ) async {
    for (final overlay in [false, true]) {
      for (final feet in [false, true]) {
        Future<void> show(HudData data) => tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: HudPanel(data: data, feet: feet, overlay: overlay),
              ),
            ),
          ),
        );
        await show(
          const HudData(
            role: 1,
            radarAltitude: 100,
            speedMetersPerSecond: 10,
            verticalSpeed: -5,
            gForce: 1,
          ),
        );
        expect(find.text('矢量角'), findsOneWidget);
        expect(find.text(overlay ? '-30.0 °' : '-30.0'), findsOneWidget);
        expect(
          find.text(
            overlay
                ? (feet ? '-16.4 ft/s' : '-5.0 m/s')
                : (feet ? '-16.4' : '-5.0'),
          ),
          findsOneWidget,
        );
        if (!overlay) {
          expect(find.text('m/s'), feet ? findsOneWidget : findsNWidgets(2));
          if (feet) expect(find.text('ft/s'), findsOneWidget);
        }
        for (final total in [null, 0.0, 4.0, double.infinity]) {
          await show(
            HudData(
              role: 1,
              radarAltitude: 100,
              speedMetersPerSecond: total,
              verticalSpeed: -5,
              gForce: 1,
            ),
          );
          expect(find.text('矢量角'), findsOneWidget);
          expect(
            find.text(overlay ? '— °' : '—'),
            overlay
                ? findsOneWidget
                : (total == null || !total.isFinite || total < 0
                      ? findsNWidgets(6)
                      : findsNWidgets(5)),
          );
        }
        await show(
          const HudData(
            role: 1,
            radarAltitude: 100,
            speedMetersPerSecond: 10,
            verticalSpeed: -5,
            quantumTraveling: true,
          ),
        );
        expect(find.text('矢量角'), findsNothing);
        expect(find.text('垂直速度'), findsNothing);
      }
    }
  });

  testWidgets('location uses ordered localized names and ID fallbacks', (
    tester,
  ) async {
    for (final overlay in [false, true]) {
      Future<void> show(HudData data) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HudPanel(data: data, overlay: overlay),
          ),
        ),
      );

      await show(
        const HudData(
          role: 1,
          location: TelemetryLocation(
            hierarchy: [
              TelemetryLocationName(id: 'stanton', displayName: '  斯坦顿  '),
              TelemetryLocationName(id: '  crusader  ', displayName: '  '),
              TelemetryLocationName(),
              TelemetryLocationName(id: ' ', displayName: ''),
              TelemetryLocationName(displayName: '奥里森'),
            ],
          ),
        ),
      );
      expect(find.text('斯坦顿 / crusader / 奥里森'), findsOneWidget);

      await show(
        const HudData(
          role: 1,
          quantumTraveling: true,
          location: TelemetryLocation(
            hierarchy: [TelemetryLocationName(id: 'destination-id')],
          ),
        ),
      );
      expect(find.text('destination-id'), findsOneWidget);
      expect(find.text('斯坦顿 / crusader / 奥里森'), findsNothing);

      for (final location in [
        null,
        const TelemetryLocation(),
        const TelemetryLocation(
          hierarchy: [TelemetryLocationName(id: ' ', displayName: '')],
        ),
      ]) {
        await show(HudData(role: 1, gForce: 1, location: location));
        expect(find.text('当前位置'), findsOneWidget);
        expect(find.text('—'), overlay ? findsNWidgets(4) : findsNWidgets(5));
        expect(find.text('destination-id'), findsNothing);
      }
    }
  });

  testWidgets('overlay is transparent and high G is red in both modes', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: HudPanel(
            data: HudData(
              role: 3,
              radarAltitude: 100,
              verticalSpeed: -5,
              gForce: 11,
            ),
            overlay: true,
          ),
        ),
      ),
    );
    final panel = find.byKey(const ValueKey('hud-panel'));
    for (final container in tester.widgetList<Container>(
      find.descendant(of: panel, matching: find.byType(Container)),
    )) {
      expect(container.color, isNull);
      final decoration = container.decoration;
      if (decoration is BoxDecoration) expect(decoration.color, isNull);
    }
    for (final text in tester.widgetList<Text>(
      find.descendant(of: panel, matching: find.byType(Text)),
    )) {
      expect(
        text.style?.color,
        text.key == const ValueKey('g-value') ? hudRed : hudGreen,
      );
    }
    expect(tester.takeException(), isNull);

    for (final overlay in [false, true]) {
      for (final (g, color) in [
        (9.99, overlay ? hudGreen : Colors.white),
        (10.0, overlay ? hudGreen : Colors.white),
        (10.01, hudRed),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: HudPanel(
                data: HudData(role: 1, gForce: g),
                overlay: overlay,
              ),
            ),
          ),
        );
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('g-value')))
              .style!
              .color,
          color,
        );
      }
    }
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sc_better_hud/hud/state/personal_environment.dart';
import 'package:sc_better_hud/hud/widgets/hud_theme.dart' show hudGreen, hudRed;
import 'package:sc_better_hud/hud/widgets/personal_panel.dart';
import 'package:sc_better_hud/hud/state/vitals_tracker.dart';

const tracking = VitalsReading(
  status: VitalsStatus.tracking,
  percentage: 80.25,
  decreasePerMinute: 1.25,
  timeToTenPercent: Duration(hours: 2, minutes: 5),
);
const unavailable = VitalsReading(
  status: VitalsStatus.unavailable,
  percentage: null,
  decreasePerMinute: null,
  timeToTenPercent: null,
);
const replenishing = VitalsReading(
  status: VitalsStatus.replenishing,
  percentage: 9,
  decreasePerMinute: 2,
  timeToTenPercent: Duration.zero,
);

Widget host(Widget child, {double width = 500}) => MaterialApp(
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: width, child: child),
    ),
  ),
);

Text textAt(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key)));

void main() {
  testWidgets(
    'shows environmental readings above vitals and red radiation below',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final overlay in [false, true]) {
        await tester.pumpWidget(
          host(
            PersonalPanel(
              hunger: tracking,
              thirst: tracking,
              overlay: overlay,
              environment: const PersonalEnvironment(
                breathableAtmosphere: false,
                gravity: 0.5,
                pressure: 0.25,
                externalTemperature: -40,
                radiationRate: 0.125,
              ),
            ),
            width: overlay ? 360 : 1300,
          ),
        );
        final air = find.text('环境：不可呼吸');
        final radiation = find.text('检测到辐射：0.1250');
        for (final icon in [
          Icons.air,
          Icons.public,
          Icons.speed,
          Icons.thermostat,
          Icons.warning_amber_rounded,
        ]) {
          expect(find.byIcon(icon), overlay ? findsNothing : findsOneWidget);
        }
        for (final warning in [air, radiation, find.text('外部温度：-40.0 °C')]) {
          final style = tester.widget<Text>(warning).style!;
          expect(style.color, hudRed);
          expect(style.fontWeight, FontWeight.bold);
          expect(style.fontSize, closeTo(overlay ? 13.915 : 15.4, 1e-8));
        }
        expect(find.text('当前重力：0.50 G'), findsOneWidget);
        expect(find.text('环境气压：0.25 atm'), findsOneWidget);
        expect(find.text('外部温度：-40.0 °C'), findsOneWidget);
        final readings = [
          air,
          find.text('当前重力：0.50 G'),
          find.text('环境气压：0.25 atm'),
          find.text('外部温度：-40.0 °C'),
        ];
        for (var index = 1; index < readings.length; index++) {
          if (overlay) {
            expect(
              tester.getTopLeft(readings[index]).dy,
              greaterThan(tester.getBottomLeft(readings[index - 1]).dy),
            );
          } else {
            expect(
              tester.getCenter(readings[index]).dy,
              tester.getCenter(air).dy,
            );
          }
        }
        final gravity = tester.widget<Text>(readings[1]);
        expect(gravity.style?.fontSize, closeTo(overlay ? 12.65 : 15.4, 1e-8));
        if (!overlay) {
          expect(gravity.style?.color, Colors.white);
          expect(gravity.style?.fontWeight, FontWeight.bold);
        }
        expect(
          tester.getTopLeft(air).dy,
          lessThan(tester.getTopLeft(find.text('NUTRITION')).dy),
        );
        expect(
          tester.getTopLeft(radiation).dy,
          greaterThan(
            tester.getBottomLeft(find.byKey(const ValueKey('thirst-time'))).dy,
          ),
        );

        await tester.pumpWidget(
          host(
            PersonalPanel(
              hunger: unavailable,
              thirst: unavailable,
              overlay: overlay,
              environment: const PersonalEnvironment(
                breathableAtmosphere: true,
                gravity: 1.21,
                externalTemperature: 40.1,
              ),
            ),
            width: 360,
          ),
        );
        expect(find.text('环境：可呼吸'), findsOneWidget);
        expect(find.textContaining('检测到辐射'), findsNothing);
        for (final value in ['当前重力：1.21 G', '外部温度：40.1 °C']) {
          final style = tester.widget<Text>(find.text(value)).style!;
          expect(style.color, hudRed);
          expect(style.fontWeight, FontWeight.bold);
          expect(style.fontSize, closeTo(overlay ? 13.915 : 15.4, 1e-8));
        }
      }
    },
  );

  testWidgets('temperature shows unsigned zero when rounded to zero', (
    tester,
  ) async {
    for (final overlay in [false, true]) {
      for (final temperature in [-0.0, -0.04, 0.04, -0.06]) {
        await tester.pumpWidget(
          host(
            PersonalPanel(
              hunger: unavailable,
              thirst: unavailable,
              overlay: overlay,
              environment: PersonalEnvironment(
                externalTemperature: temperature,
              ),
            ),
          ),
        );
        final expected = temperature == -0.06 ? '-0.1' : '0';
        expect(find.text('外部温度：$expected °C'), findsOneWidget);
      }
    }
  });

  testWidgets('personal values and independent replenishment', (tester) async {
    await tester.pumpWidget(
      host(const PersonalPanel(hunger: tracking, thirst: replenishing)),
    );
    expect(find.text('NUTRITION'), findsOneWidget);
    expect(find.text('HYDRATION'), findsOneWidget);
    expect(textAt(tester, 'hunger-percentage').data, '80.3%');
    expect(textAt(tester, 'hunger-rate').data, '1.25%/分钟');
    expect(textAt(tester, 'hunger-time').data, '2小时5分钟');
    expect(textAt(tester, 'thirst-percentage').data, '9.0%');
    expect(find.byKey(const ValueKey('thirst-replenishing')), findsOneWidget);
    expect(find.byKey(const ValueKey('thirst-rate')), findsNothing);
    expect(find.byKey(const ValueKey('thirst-time')), findsNothing);
    expect(find.byKey(const ValueKey('hunger-replenishing')), findsNothing);

    await tester.pumpWidget(
      host(const PersonalPanel(hunger: replenishing, thirst: tracking)),
    );
    expect(find.byKey(const ValueKey('hunger-rate')), findsNothing);
    expect(textAt(tester, 'thirst-rate').data, '1.25%/分钟');
  });

  testWidgets('window bars use percentage and independent colors', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(const PersonalPanel(hunger: tracking, thirst: replenishing)),
    );
    final food = tester.widget<LinearProgressIndicator>(
      find.byKey(const ValueKey('hunger-progress')),
    );
    final water = tester.widget<LinearProgressIndicator>(
      find.byKey(const ValueKey('thirst-progress')),
    );
    expect(food.value, closeTo(0.8025, 0.00001));
    expect(water.value, closeTo(0.09, 0.00001));
    expect(food.color, const Color(0xFFE6A23C));
    expect(water.color, const Color(0xFF42A5F5));
    expect(find.text('个人状态'), findsOneWidget);
    expect(find.byIcon(Icons.monitor_heart_outlined), findsOneWidget);
    await tester.pumpWidget(
      host(const PersonalPanel(hunger: unavailable, thirst: tracking)),
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const ValueKey('hunger-progress')),
          )
          .value,
      0,
    );
  });

  testWidgets('overlay readings are compact and right aligned', (tester) async {
    await tester.pumpWidget(
      host(
        const PersonalPanel(hunger: tracking, thirst: tracking, overlay: true),
        width: 360,
      ),
    );
    expect(find.text('NUTRITION'), findsOneWidget);
    expect(find.text('HYDRATION'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('NUTRITION')).style?.fontFamily,
      'Consolas',
    );
    expect(
      tester.widget<Text>(find.text('HYDRATION')).style?.fontFamily,
      'Consolas',
    );
    expect(textAt(tester, 'hunger-percentage').style?.fontFamily, 'Consolas');
    expect(textAt(tester, 'hunger-rate').style?.fontFamily, 'Consolas');
    expect(textAt(tester, 'hunger-time').style?.fontFamily, 'Consolas');
    expect(textAt(tester, 'hunger-rate').data, '-1.25%/m');
    expect(textAt(tester, 'hunger-time').data, '2小时5分钟');
    expect(find.text('每分钟消耗'), findsNothing);
    expect(find.text('预计至 10%'), findsNothing);
    expect(find.text('个人状态'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    final sectionRight = tester
        .getTopRight(find.byKey(const ValueKey('hunger-section')))
        .dx;
    expect(
      tester.getTopRight(find.byKey(const ValueKey('hunger-time'))).dx,
      closeTo(sectionRight, 0.1),
    );
    expect(
      tester.getTopLeft(find.text('NUTRITION')).dy,
      closeTo(
        tester.getTopLeft(find.byKey(const ValueKey('hunger-rate'))).dy,
        2,
      ),
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('hunger-time'))).dy,
      greaterThan(tester.getTopLeft(find.text('NUTRITION')).dy),
    );
    expect(
      tester.getTopRight(find.byKey(const ValueKey('thirst-time'))).dx,
      closeTo(sectionRight, 0.1),
    );
    expect(find.byType(Divider), findsNothing);
    expect(
      tester.getSize(find.byKey(const ValueKey('personal-panel'))).height,
      lessThan(70),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('overlay hides replenishing vital independently', (tester) async {
    await tester.pumpWidget(
      host(
        const PersonalPanel(
          hunger: replenishing,
          thirst: tracking,
          overlay: true,
        ),
        width: 360,
      ),
    );
    expect(find.byKey(const ValueKey('hunger-replenishing')), findsNothing);
    expect(find.text('NUTRITION'), findsNothing);
    expect(find.byKey(const ValueKey('hunger-rate')), findsNothing);
    expect(find.byKey(const ValueKey('hunger-time')), findsNothing);
    expect(textAt(tester, 'thirst-rate').data, '-1.25%/m');
    expect(textAt(tester, 'thirst-time').data, '2小时5分钟');
    expect(tester.takeException(), isNull);
  });

  testWidgets('unavailable and malformed values use placeholders', (
    tester,
  ) async {
    const invalid = VitalsReading(
      status: VitalsStatus.tracking,
      percentage: double.nan,
      decreasePerMinute: double.infinity,
      timeToTenPercent: Duration(seconds: -1),
    );
    await tester.pumpWidget(
      host(const PersonalPanel(hunger: unavailable, thirst: invalid)),
    );
    for (final id in ['hunger', 'thirst']) {
      for (final metric in ['percentage', 'rate']) {
        expect(textAt(tester, '$id-$metric').data, '—');
      }
      expect(textAt(tester, '$id-time').data, '—');
    }
    const inconsistent = VitalsReading(
      status: VitalsStatus.unavailable,
      percentage: 90,
      decreasePerMinute: 1,
      timeToTenPercent: Duration.zero,
    );
    await tester.pumpWidget(
      host(const PersonalPanel(hunger: inconsistent, thirst: tracking)),
    );
    expect(textAt(tester, 'hunger-percentage').data, '—');
    expect(textAt(tester, 'hunger-rate').data, '—');
    expect(textAt(tester, 'hunger-time').data, '—');
  });

  testWidgets('countdowns appear only when estimated and remain independent', (
    tester,
  ) async {
    const waiting = VitalsReading(
      status: VitalsStatus.tracking,
      percentage: 80,
      decreasePerMinute: null,
      timeToTenPercent: null,
    );
    const stationary = VitalsReading(
      status: VitalsStatus.tracking,
      percentage: 70,
      decreasePerMinute: 0,
      timeToTenPercent: null,
    );
    for (final overlay in [false, true]) {
      Future<void> show(VitalsReading hunger, VitalsReading thirst) =>
          tester.pumpWidget(
            host(
              PersonalPanel(hunger: hunger, thirst: thirst, overlay: overlay),
              width: 360,
            ),
          );

      await show(waiting, stationary);
      if (overlay) {
        expect(find.byKey(const ValueKey('hunger-section')), findsNothing);
        expect(find.byKey(const ValueKey('thirst-section')), findsNothing);
        expect(find.text('预计至 10%'), findsNothing);
        expect(
          tester.getSize(find.byKey(const ValueKey('personal-panel'))).height,
          0,
        );
      } else {
        expect(textAt(tester, 'hunger-time').data, '—');
        expect(textAt(tester, 'thirst-time').data, '—');
        expect(find.text('预计至 10%'), findsNWidgets(2));
        expect(textAt(tester, 'hunger-percentage').data, '80.0%');
        expect(textAt(tester, 'thirst-rate').data, '0.00%/分钟');
      }

      await show(tracking, stationary);
      expect(textAt(tester, 'hunger-time').data, '2小时5分钟');
      if (overlay) {
        expect(find.byKey(const ValueKey('thirst-section')), findsNothing);
      } else {
        expect(textAt(tester, 'thirst-time').data, '—');
      }
      expect(find.text('预计至 10%'), overlay ? findsNothing : findsNWidgets(2));

      await show(waiting, tracking);
      if (overlay) {
        expect(find.byKey(const ValueKey('hunger-section')), findsNothing);
      } else {
        expect(textAt(tester, 'hunger-time').data, '—');
      }
      expect(textAt(tester, 'thirst-time').data, '2小时5分钟');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('zero and fractional durations are represented correctly', (
    tester,
  ) async {
    const zero = VitalsReading(
      status: VitalsStatus.tracking,
      percentage: 10,
      decreasePerMinute: 0,
      timeToTenPercent: Duration.zero,
    );
    const partial = VitalsReading(
      status: VitalsStatus.tracking,
      percentage: 20,
      decreasePerMinute: 1,
      timeToTenPercent: Duration(hours: 1, seconds: 1),
    );
    await tester.pumpWidget(
      host(const PersonalPanel(hunger: zero, thirst: partial)),
    );
    expect(textAt(tester, 'hunger-rate').data, '0.00%/分钟');
    expect(textAt(tester, 'hunger-time').data, '0小时0分钟');
    expect(textAt(tester, 'thirst-time').data, '1小时1分钟');
  });

  testWidgets(
    'personal overlay is transparent, green and adapts to narrow width',
    (tester) async {
      await tester.pumpWidget(
        host(
          const PersonalPanel(
            hunger: tracking,
            thirst: unavailable,
            overlay: true,
          ),
          width: 120,
        ),
      );
      final surface = tester.widget<Container>(
        find.byKey(const ValueKey('personal-panel')),
      );
      expect(surface.decoration, isNull);
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('personal-panel')),
          matching: find.byType(Text),
        ),
      )) {
        expect(text.style?.color, const Color(0xBF65FF80));
        expect(text.style!.fontSize!, lessThan(14));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        host(
          const PersonalPanel(hunger: tracking, thirst: tracking),
          width: 180,
        ),
      );
      expect(tester.takeException(), isNull);
      final windowSurface = tester.widget<Container>(
        find.byKey(const ValueKey('personal-panel')),
      );
      expect(
        (windowSurface.decoration! as BoxDecoration).color,
        const Color(0xFF10232C),
      );
    },
  );

  testWidgets('balance groups arbitrary integers and colors signed changes', (
    tester,
  ) async {
    final balance = BigInt.parse('123456789012345678901234567890');
    await tester.pumpWidget(
      host(
        BalancePanel(
          balance: balance,
          change: BigInt.parse('12345678901234567890'),
        ),
      ),
    );
    expect(
      textAt(tester, 'balance-value').data,
      '123,456,789,012,345,678,901,234,567,890',
    );
    expect(textAt(tester, 'balance-value').style?.color, Colors.white);
    expect(
      textAt(tester, 'balance-change').data,
      '+12,345,678,901,234,567,890',
    );
    expect(textAt(tester, 'balance-change').style?.color, hudGreen);
    await tester.pumpWidget(
      host(
        BalancePanel(
          balance: BigInt.from(-1234567),
          change: BigInt.from(-1234),
        ),
      ),
    );
    expect(textAt(tester, 'balance-value').data, '-1,234,567');
    expect(textAt(tester, 'balance-change').data, '-1,234');
    expect(textAt(tester, 'balance-change').style?.color, hudRed);
    await tester.pumpWidget(
      host(BalancePanel(balance: BigInt.zero, change: BigInt.zero)),
    );
    expect(textAt(tester, 'balance-value').data, '0');
    expect(textAt(tester, 'balance-change').data, '0');
  });

  testWidgets('overlay balance is prominent without changing window text', (
    tester,
  ) async {
    final balance = BigInt.from(123456);
    await tester.pumpWidget(
      host(
        BalancePanel(balance: balance, change: BigInt.from(100), overlay: true),
        width: 360,
      ),
    );
    expect(tester.widget<Text>(find.text('UEC 余额')).style?.fontSize, 16.5);
    expect(textAt(tester, 'balance-value').style?.fontSize, 20);
    expect(textAt(tester, 'balance-value').style?.color, Colors.white);
    expect(textAt(tester, 'balance-change').style?.fontSize, 20);
    expect(textAt(tester, 'balance-change').style?.color, hudGreen);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      host(
        BalancePanel(
          balance: balance,
          change: BigInt.from(-100),
          overlay: true,
        ),
        width: 100,
      ),
    );
    expect(textAt(tester, 'balance-change').style?.color, hudRed);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      host(BalancePanel(balance: balance, change: BigInt.from(100))),
    );
    expect(tester.widget<Text>(find.text('UEC 余额')).style?.fontSize, isNull);
    expect(textAt(tester, 'balance-value').style?.fontSize, isNull);
    expect(textAt(tester, 'balance-change').style?.fontSize, isNull);
  });

  testWidgets('balance visibility and placeholders follow overlay policy', (
    tester,
  ) async {
    await tester.pumpWidget(host(const BalancePanel(balance: null)));
    expect(textAt(tester, 'balance-value').data, '—');
    expect(find.byKey(const ValueKey('balance-change')), findsNothing);
    await tester.pumpWidget(
      host(const BalancePanel(balance: null, overlay: true)),
    );
    expect(find.byKey(const ValueKey('balance-value')), findsNothing);
    expect(
      tester.getSize(find.byKey(const ValueKey('balance-panel'))).height,
      0,
    );
    await tester.pumpWidget(
      host(
        BalancePanel(balance: null, change: BigInt.zero, overlay: true),
        width: 100,
      ),
    );
    expect(textAt(tester, 'balance-value').data, '—');
    expect(textAt(tester, 'balance-change').data, '0');
    final decoration =
        tester
                .widget<Container>(find.byKey(const ValueKey('balance-panel')))
                .decoration
            as BoxDecoration;
    expect(decoration.borderRadius, const BorderRadius.all(Radius.circular(8)));
    expect(decoration.gradient!.colors.every((color) => color.a < 1), isTrue);
    expect(find.byIcon(Icons.account_balance_wallet_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

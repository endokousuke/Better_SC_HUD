import 'package:flutter_test/flutter_test.dart';
import 'package:sc_better_hud/hud/widgets/wanted_stars.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('wanted stars render filled and hollow artwork on a rounded card', () async {
    final renderer = await WantedStarsRenderer.load();
    addTearDown(renderer.dispose);
    expect(await renderer.render(0, 1), isNull);
    expect(await renderer.render(-1, 1), isNull);
    final frame = (await renderer.render(2, 1))!;
    expect(frame.width, 196);
    expect(frame.height, 52);
    int alpha(int x, int y) => frame.pixels[(y * frame.width + x) * 4 + 3];
    expect(alpha(0, 0), 0);
    expect(alpha(8, 26), 255);
    int red(int x) => frame.pixels[(27 * frame.width + x) * 4];
    expect(red(30), isNot(red(8)));
    expect(red(64), isNot(red(8)));
    expect(red(98), red(8));
    expect(red(132), red(8));
    expect(red(166), red(8));
    expect(frame.pixels.where((value) => value != 0), isNotEmpty);
    for (var i = 0; i < frame.pixels.length; i += 4) {
      expect(frame.pixels[i], lessThanOrEqualTo(frame.pixels[i + 3]));
      expect(frame.pixels[i + 1], lessThanOrEqualTo(frame.pixels[i + 3]));
      expect(frame.pixels[i + 2], lessThanOrEqualTo(frame.pixels[i + 3]));
    }
    final all = (await renderer.render(7, 2))!;
    expect((all.width, all.height), (392, 104));
    expect(all.pixels[(54 * all.width + 332) * 4], isNot(red(8)));
    await expectLater(renderer.render(1, double.nan), throwsArgumentError);
  });
}

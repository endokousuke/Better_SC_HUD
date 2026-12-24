import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sc_better_hud/main.dart' as app;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('sets the Windows minimum window size', (tester) async {
    const channel = MethodChannel('window_manager');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    await app.configureWindowSize();
    expect(calls.map((call) => call.method), [
      'ensureInitialized',
      'setMinimumSize',
    ]);
    final arguments = calls.last.arguments as Map;
    expect(arguments['width'], app.minimumWindowSize.width);
    expect(arguments['height'], app.minimumWindowSize.height);
    expect(arguments['devicePixelRatio'], greaterThan(0));
  });
}

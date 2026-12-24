import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sc_better_hud/telemetry/passphrase_store.dart';

void main() {
  test('file store reads editable files and replaces only on write', () async {
    final directory = await Directory.systemTemp.createTemp(
      'hud-passphrase-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File(
      '${directory.path}${Platform.pathSeparator}credential.txt',
    );
    final store = FilePassphraseStore(file: file);
    expect(await store.read(), isNull);
    await file.writeAsString('\uFEFFfirst\r\n');
    expect(await store.read(), 'first');
    await store.write('second');
    expect(await store.read(), 'second');
    expect(await directory.list().length, 1);
    await file.writeAsString('   \n');
    expect(await store.read(), isNull);
  });

  test('file store rejects oversized input', () async {
    final directory = await Directory.systemTemp.createTemp(
      'hud-passphrase-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File(
      '${directory.path}${Platform.pathSeparator}credential.txt',
    );
    await file.writeAsString('x' * 4097);
    expect(FilePassphraseStore(file: file).read(), throwsFormatException);
  });
}

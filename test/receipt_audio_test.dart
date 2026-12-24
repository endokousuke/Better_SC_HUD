import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sc_better_hud/hud/audio/receipt_audio.dart';

Future<void> settle() => Future<void>.delayed(Duration.zero);

class FakeReceiptSink implements ReceiptAudioSink {
  final amounts = <BigInt>[];
  final volumes = <double>[];
  Completer<void>? active;
  Completer<void>? volumeGate;
  Completer<void>? disposeGate;
  bool failPlay = false;
  bool failVolume = false;
  bool failDispose = false;
  bool overlap = false;
  int disposals = 0;

  @override
  Future<void> play(BigInt amount) async {
    overlap |= active != null;
    amounts.add(amount);
    if (failPlay) {
      failPlay = false;
      throw StateError('play');
    }
    final completion = active = Completer<void>();
    try {
      await completion.future;
    } finally {
      if (identical(active, completion)) active = null;
    }
  }

  void finish() => active!.complete();
  void fail() => active!.completeError(StateError('event'));

  @override
  Future<void> setVolume(double volume) async {
    volumes.add(volume);
    await volumeGate?.future;
    if (failVolume) throw StateError('volume');
  }

  @override
  Future<void> dispose() async {
    disposals++;
    final current = active;
    if (current != null && !current.isCompleted) current.complete();
    await disposeGate?.future;
    if (failDispose) throw StateError('dispose');
  }
}

class TestBundle extends CachingAssetBundle {
  TestBundle(this.loadBytes);
  final Future<ByteData> Function(String key) loadBytes;
  @override
  Future<ByteData> load(String key) => loadBytes(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'positive amounts are queued in order without overlap or loss',
    () async {
      final sink = FakeReceiptSink();
      final controller = ReceiptAudioController(sink: sink);
      controller.announce(BigInt.one);
      controller.setEnabled(true);
      controller.announce(BigInt.zero);
      controller.announce(BigInt.from(-1));
      for (var n = 1; n <= 100; n++) {
        controller.announce(BigInt.from(n));
      }
      await settle();
      for (var n = 1; n <= 100; n++) {
        expect(
          sink.amounts,
          List.generate(n, (index) => BigInt.from(index + 1)),
        );
        sink.finish();
        await settle();
      }
      expect(sink.overlap, isFalse);
      await controller.dispose();
    },
  );

  test(
    'disabling drops queued automatic receipts and preserves demos',
    () async {
      final sink = FakeReceiptSink();
      final controller = ReceiptAudioController(sink: sink)..setEnabled(true);
      controller.announce(BigInt.one);
      await settle();
      controller.announce(BigInt.two);
      controller.announce(BigInt.from(5), demo: true);
      controller.setEnabled(false);
      controller.announce(BigInt.from(3));
      expect(sink.active, isNotNull);
      controller.setEnabled(true);
      controller.announce(BigInt.from(4));
      sink.finish();
      await settle();
      expect(sink.amounts, [BigInt.one, BigInt.from(5)]);
      sink.finish();
      await settle();
      expect(sink.amounts, [BigInt.one, BigInt.from(5), BigInt.from(4)]);
      expect(sink.overlap, isFalse);
      await controller.dispose();
    },
  );

  test('disabling before startup drops queued work', () async {
    final sink = FakeReceiptSink();
    final controller = ReceiptAudioController(sink: sink)..setEnabled(true);
    controller.announce(BigInt.one);
    controller.setEnabled(false);
    controller.setEnabled(true);
    controller.announce(BigInt.two);
    await settle();
    expect(sink.amounts, [BigInt.two]);
    await controller.dispose();
  });

  test(
    'volume changes during play are ordered and invalid values ignored',
    () async {
      final sink = FakeReceiptSink()..volumeGate = Completer<void>();
      final controller = ReceiptAudioController(sink: sink)..setEnabled(true);
      controller.announce(BigInt.one);
      await settle();
      for (final volume in [0.2, 0.8, double.nan, -1.0, 1.1, double.infinity]) {
        controller.setVolume(volume);
      }
      await settle();
      expect(sink.volumes, [0.2]);
      expect(sink.active, isNotNull);
      sink.volumeGate!.complete();
      await settle();
      expect(sink.volumes, [0.2, 0.8]);
      await controller.dispose();
    },
  );

  test('errors are reported and later announcements continue', () async {
    final sink = FakeReceiptSink()..failPlay = true;
    var errors = 0;
    final controller = ReceiptAudioController(
      sink: sink,
      onError: () {
        errors++;
        throw StateError('callback');
      },
    )..setEnabled(true);
    controller.announce(BigInt.one);
    controller.announce(BigInt.two);
    await settle();
    expect(errors, 1);
    sink.fail();
    await settle();
    expect(errors, 2);
    controller.announce(BigInt.from(3));
    await settle();
    expect(sink.amounts, [BigInt.one, BigInt.two, BigInt.from(3)]);
    sink.failVolume = true;
    controller.setVolume(0.5);
    await settle();
    expect(errors, 3);
    sink.failDispose = true;
    await controller.dispose();
    expect(errors, 4);
  });

  test('dispose is idempotent, waits for volume, stop and play', () async {
    final sink = FakeReceiptSink()
      ..volumeGate = Completer<void>()
      ..disposeGate = Completer<void>();
    final controller = ReceiptAudioController(sink: sink)..setEnabled(true);
    controller.announce(BigInt.one);
    controller.announce(BigInt.two);
    controller.setVolume(0.5);
    await settle();
    final done = controller.dispose();
    expect(identical(done, controller.dispose()), isTrue);
    controller.announce(BigInt.from(3));
    controller.setEnabled(true);
    controller.setVolume(0.7);
    await settle();
    expect(sink.disposals, 0);
    sink.volumeGate!.complete();
    await settle();
    expect(sink.disposals, 1);
    var completed = false;
    unawaited(done.then((_) => completed = true));
    await settle();
    expect(completed, isFalse);
    sink.disposeGate!.complete();
    await done;
    expect(sink.amounts, [BigInt.one]);
    expect(sink.volumes, [0.5]);
  });

  test('Chinese unit tokens and arbitrary precision digit fallback', () {
    final cases = <String, String>{
      '1': 'd1',
      '10': 'u10',
      '11': 'u10 d1',
      '20': 'd2 u10',
      '101': 'd1 u100 d0 d1',
      '110': 'd1 u100 d1 u10',
      '1001': 'd1 u1000 d0 d1',
      '1010': 'd1 u1000 d0 d1 u10',
      '10000': 'd1 u10000',
      '10010': 'd1 u10000 d0 d1 u10',
      '100000': 'u10 u10000',
      '100000001': 'd1 u100000000 d0 d1',
      '100010001': 'd1 u100000000 d0 d1 u10000 d0 d1',
      '100000000000': 'd1 u1000 u100000000',
      '1000000000000': 'd1 d0 d0 d0 d0 d0 d0 d0 d0 d0 d0 d0 d0',
    };
    for (final entry in cases.entries) {
      expect(receiptAudioTokens(BigInt.parse(entry.key)), [
        'prefix_daozhang',
        ...entry.value.split(' '),
        'yuan',
      ], reason: entry.key);
    }
    final huge = BigInt.parse('9876543210' * 40);
    final tokens = receiptAudioTokens(huge);
    expect(
      tokens.skip(1).take(400).map((token) => token.substring(1)).join(),
      huge.toString(),
    );
    expect(() => receiptAudioTokens(BigInt.zero), throwsArgumentError);
    expect(() => receiptAudioTokens(BigInt.from(-1)), throwsArgumentError);
  });

  test('all bundled WAV clips are assembled correctly and cached', () async {
    var loads = 0;
    final assembler = ReceiptClipAssembler(
      bundle: TestBundle((key) async {
        loads++;
        return rootBundle.load(key);
      }),
    );
    final bytes = await assembler.build(BigInt.parse('123456789012'));
    final header = ByteData.sublistView(bytes);
    expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
    expect(header.getUint32(4, Endian.little), bytes.length - 8);
    expect(header.getUint32(24, Endian.little), 24000);
    expect(header.getUint16(22, Endian.little), 1);
    expect(header.getUint16(34, Endian.little), 16);
    expect(header.getUint32(40, Endian.little), bytes.length - 44);
    expect(loads, 17); // Prefix, ten digits, five units, and yuan.
    await assembler.build(BigInt.parse('123456789012'));
    expect(loads, 17);
    expect(
      (await rootBundle.load('asset/audio/receipt/dian.wav')).lengthInBytes,
      greaterThan(44),
    );
    expect(
      await rootBundle.loadString('asset/audio/receipt/NOTICE.md'),
      contains('XVoice'),
    );
    expect(
      await rootBundle.loadString(
        'asset/audio/receipt/LICENSE-dsh-cost-voice.txt',
      ),
      contains('MIT License'),
    );
    expect(
      await rootBundle.loadString('asset/audio/receipt/INTEGRATION.md'),
      contains('UEC'),
    );
  });

  test('invalid, truncated, and incompatible WAV assets fail', () async {
    for (final bytes in [
      Uint8List(4),
      Uint8List.fromList('RIFF0000WAVEdata\u00ff\u00ff\u00ff\u00ff'.codeUnits),
    ]) {
      final assembler = ReceiptClipAssembler(
        bundle: TestBundle((_) async => ByteData.sublistView(bytes)),
      );
      await expectLater(assembler.build(BigInt.one), throwsFormatException);
    }
    final assembler = ReceiptClipAssembler(
      bundle: TestBundle((key) async {
        final original = await rootBundle.load(key);
        final copy = Uint8List.fromList(
          original.buffer.asUint8List(
            original.offsetInBytes,
            original.lengthInBytes,
          ),
        );
        if (key.endsWith('/d1.wav')) {
          ByteData.sublistView(copy).setUint32(24, 22050, Endian.little);
        }
        return ByteData.sublistView(copy);
      }),
    );
    await expectLater(assembler.build(BigInt.one), throwsFormatException);
  });

  test(
    'real sink uses Windows bytes source, live volume, completion and stop',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const audio = MethodChannel('xyz.luan/audioplayers');
      const global = MethodChannel('xyz.luan/audioplayers.global');
      const events = MethodChannel('xyz.luan/audioplayers.global/events');
      const codec = StandardMethodCodec();
      String? id;
      var resumes = 0;
      var stops = 0;
      Completer<void>? sourceGate;
      var sourceBlocked = false;
      final volumes = <double>[];
      final sources = <Uint8List>[];
      Future<void> emit(Map<String, Object> event) async {
        await messenger.handlePlatformMessage(
          'xyz.luan/audioplayers/events/$id',
          codec.encodeSuccessEnvelope(event),
          (_) {},
        );
      }

      messenger.setMockMethodCallHandler(global, (_) async => null);
      messenger.setMockMethodCallHandler(events, (_) async => null);
      messenger.setMockMethodCallHandler(audio, (call) async {
        final args = call.arguments as Map;
        switch (call.method) {
          case 'create':
            id = args['playerId'] as String;
            messenger.setMockMethodCallHandler(
              MethodChannel('xyz.luan/audioplayers/events/$id'),
              (_) async => null,
            );
          case 'setSourceBytes':
            sources.add(args['bytes'] as Uint8List);
            if (sourceGate != null) {
              sourceBlocked = true;
              await sourceGate.future;
            }
            await emit({'event': 'audio.onPrepared', 'value': true});
          case 'resume':
            resumes++;
          case 'stop':
            stops++;
          case 'setVolume':
            volumes.add((args['volume'] as num).toDouble());
        }
        return null;
      });
      var errors = 0;
      final controller = ReceiptAudioController(onError: () => errors++)
        ..setEnabled(true);
      addTearDown(() async {
        await controller.dispose();
        messenger.setMockMethodCallHandler(audio, null);
        messenger.setMockMethodCallHandler(global, null);
        messenger.setMockMethodCallHandler(events, null);
        if (id != null) {
          messenger.setMockMethodCallHandler(
            MethodChannel('xyz.luan/audioplayers/events/$id'),
            null,
          );
        }
        debugDefaultTargetPlatformOverride = null;
      });
      Future<void> waitFor(bool Function() condition) async {
        for (var i = 0; i < 200 && !condition(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(condition(), isTrue);
      }

      controller.setVolume(0.3);
      controller.announce(BigInt.one);
      controller.announce(BigInt.two);
      await waitFor(() => resumes == 1);
      expect(volumes.last, 0.3);
      expect(sources.single.sublist(0, 4), 'RIFF'.codeUnits);
      controller.setVolume(0.7);
      await waitFor(() => volumes.last == 0.7);
      expect(resumes, 1);
      await emit({'event': 'audio.onComplete'});
      await waitFor(() => resumes == 2);
      controller.announce(BigInt.from(3));
      await messenger.handlePlatformMessage(
        'xyz.luan/audioplayers/events/$id',
        codec.encodeErrorEnvelope(code: 'playback', message: 'test'),
        (_) {},
      );
      await waitFor(() => errors == 1 && resumes == 3);
      expect(stops, greaterThanOrEqualTo(1));

      sourceGate = Completer<void>();
      controller.announce(BigInt.from(4));
      await emit({'event': 'audio.onComplete'});
      await waitFor(() => sourceBlocked);
      final done = controller.dispose();
      var disposed = false;
      unawaited(done.then((_) => disposed = true));
      await settle();
      expect(disposed, isFalse);
      sourceGate.complete();
      await done;
      expect(resumes, 3);
      await controller.dispose();
      expect(stops, greaterThanOrEqualTo(1));
      expect(errors, 1);
    },
  );
}

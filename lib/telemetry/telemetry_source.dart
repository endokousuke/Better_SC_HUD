import 'dart:async';

import 'package:grpc/grpc.dart';

import 'protocol.dart';

/// A session is owned and closed by TelemetryService; injectable for tests.
abstract interface class TelemetrySession {
  Stream<DecodedTelemetry> get frames;
  Future<void> close();
}

typedef TelemetrySessionFactory = TelemetrySession Function(String passphrase);

class GrpcTelemetrySession implements TelemetrySession {
  GrpcTelemetrySession(String passphrase, {int port = 2942}) {
    _channel = ClientChannel(
      '127.0.0.1',
      port: port,
      options: const ChannelOptions(credentials: ChannelCredentials.insecure()),
    );
    final client = Client(_channel);
    final method = ClientMethod<List<int>, DecodedTelemetry>(
      '/sc.game.telemetry.v1.GameTelemetryService/TelemetryStream',
      (request) => request,
      decodeTelemetry,
    );
    _response = client.$createStreamingCall(
      method,
      Stream.value(<int>[]),
      options: CallOptions(metadata: {'authorization': 'Bearer $passphrase'}),
    );
  }

  late final ClientChannel _channel;
  late final ResponseStream<DecodedTelemetry> _response;

  @override
  Stream<DecodedTelemetry> get frames => _response;

  @override
  Future<void> close() async {
    try {
      await _response.cancel();
    } finally {
      await _channel.terminate();
    }
  }
}

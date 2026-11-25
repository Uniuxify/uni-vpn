import 'dart:async';
import 'dart:io';
import 'dart:math';

const _cookie = [0x21, 0x12, 0xa4, 0x42];

// RFC 8489 Binding success response with an IPv4 XOR-MAPPED-ADDRESS.
String? stunMappedIPv4(List<int> bytes, List<int> transaction) {
  int word(int offset) => (bytes[offset] << 8) | bytes[offset + 1];
  if (bytes.length < 20 ||
      transaction.length != 12 ||
      word(0) != 0x0101 ||
      word(2) != bytes.length - 20) {
    return null;
  }
  for (var i = 0; i < 16; i++) {
    if (bytes[4 + i] != (i < 4 ? _cookie[i] : transaction[i - 4])) {
      return null;
    }
  }
  for (var offset = 20; offset + 4 <= bytes.length;) {
    final size = word(offset + 2);
    final end = offset + 4 + ((size + 3) & ~3);
    if (end > bytes.length) return null;
    if (word(offset) == 0x0020 && size == 8 && bytes[offset + 5] == 1) {
      return List<int>.generate(
        4,
        (i) => bytes[offset + 8 + i] ^ _cookie[i],
      ).join('.');
    }
    offset = end;
  }
  return null;
}

Future<String> probeStunIPv4(InternetAddress server, {int port = 3478}) async {
  final random = Random.secure();
  final transaction = List<int>.generate(12, (_) => random.nextInt(256));
  final request = [0, 1, 0, 0, ..._cookie, ...transaction];
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  final result = Completer<String>();
  final subscription = socket.listen(
    (event) {
      if (event != RawSocketEvent.read) return;
      final packet = socket.receive();
      if (packet == null || packet.address != server || packet.port != port) {
        return;
      }
      final mapped = stunMappedIPv4(packet.data, transaction);
      if (mapped != null && !result.isCompleted) result.complete(mapped);
    },
    onError: (Object error) {
      if (!result.isCompleted) {
        result.completeError(StateError('UDP STUN socket failed.'));
      }
    },
  );
  void send() {
    try {
      socket.send(request, server, port);
    } on SocketException {
      if (!result.isCompleted) {
        result.completeError(StateError('Could not send the UDP STUN probe.'));
      }
    }
  }
  final timer = Timer.periodic(
    const Duration(milliseconds: 500),
    (_) => send(),
  );
  try {
    send();
    return await result.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        throw StateError('No valid IPv4 STUN response was received.');
      },
    );
  } finally {
    timer.cancel();
    socket.close();
    await subscription.cancel();
  }
}

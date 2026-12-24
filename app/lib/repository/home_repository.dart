import 'dart:convert';
import 'dart:io';

class HomeRepository {
  RawDatagramSocket? _socket;
  void Function(int largeMotor, int smallMotor)? onRumble;

  HomeRepository({this.onRumble}) {
    _init();
  }

  Future<void> _init() async {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    _socket = socket;
    socket.listen((event) {
      if (event == RawSocketEvent.read) {
        final dg = socket.receive();
        if (dg == null) return;
        final msg = utf8.decode(dg.data).trim();
        if (msg.startsWith("rumble:")) {
          final parts = msg.split(":");
          if (parts.length >= 3) {
            final large = int.tryParse(parts[1]) ?? 0;
            final small = int.tryParse(parts[2]) ?? 0;
            onRumble?.call(large, small);
          }
        }
      }
    });
  }

  void sendUdpMessage(
    String message,
    String targetIp,
    String targetPort,
  ) {
    final socket = _socket;
    if (socket == null) return;
    final data = utf8.encode(message);
    socket.send(data, InternetAddress(targetIp), int.parse(targetPort));
  }

  void closeUdp() {
    _socket?.close();
    _socket = null;
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'secrets.dart';

// Broker settings live in lib/secrets.dart (not committed). Copy lib/secrets.example.dart to lib/secrets.dart.

class LogEntry {
  final DateTime time;
  final String method; // rfid | keypad | app | otp
  final bool success;
  LogEntry(this.time, this.method, this.success);
}

class LockService extends ChangeNotifier {
  late final MqttServerClient _c;
  bool connected = false;
  bool? locked; // null = unknown
  bool? lockOnline; // is the ESP32 itself alive? null = not known yet
  bool? doorClosed;
  String? alert;
  final List<LogEntry> log = [];
  final Map<String, DateTime> otps = {}; // code -> expiry
  final Map<String, int> otpMinutes =
      {}; // code -> total validity, for the progress bar

  String get _cmd => '$kPrefix/cmd';

  Future<void> connect() async {
    final id = 'app-${Random().nextInt(1 << 32)}';
    _c = MqttServerClient(kBroker, id)
      ..port = 8883
      ..secure = true
      ..keepAlivePeriod = 20
      ..autoReconnect = true
      ..logging(on: false);
    _c.onConnected = () {
      connected = true;
      notifyListeners();
    };
    _c.onAutoReconnected = () {
      connected = true;
      _subscribe();
      notifyListeners();
    };
    _c.onDisconnected = () {
      connected = false;
      lockOnline = null;
      notifyListeners();
    };
    _c.connectionMessage = MqttConnectMessage()
        .withClientIdentifier(id)
        .authenticateAs(kUser, kPass)
        .startClean();
    try {
      await _c.connect();
    } catch (_) {
      _c.disconnect();
      return;
    }
    _subscribe();
    _c.updates!.listen(_onMessage);
  }

  void _subscribe() {
    for (final t in ['state', 'log', 'alert', 'status']) {
      _c.subscribe('$kPrefix/$t', MqttQos.atLeastOnce);
    }
  }

  void _onMessage(List<MqttReceivedMessage<MqttMessage>> msgs) {
    for (final m in msgs) {
      final p = (m.payload as MqttPublishMessage).payload.message;
      final body = utf8.decode(p);
      final topic = m.topic.substring(kPrefix.length + 1);
      if (topic == 'status') {
        // plain text: "online" / "offline" (the broker sends "offline" for us if the ESP32 dies)
        lockOnline = body.trim() == 'online';
        continue;
      }
      Map<String, dynamic> j;
      try {
        j = jsonDecode(body) as Map<String, dynamic>;
      } catch (_) {
        continue;
      }
      if (topic == 'state') {
        locked = j['locked'] as bool?;
        doorClosed = j['door_closed'] as bool?;
      } else if (topic == 'log') {
        final ts = (j['ts'] as num?)?.toInt() ?? 0;
        // ts below ~2023 means the ESP32 clock was not synced yet: use arrival time instead
        final when = ts > 1700000000
            ? DateTime.fromMillisecondsSinceEpoch(ts * 1000)
            : DateTime.now();
        log.insert(
            0,
            LogEntry(when, j['method'] as String? ?? '?',
                j['success'] as bool? ?? false));
      } else if (topic == 'alert') {
        alert = j['msg'] as String? ?? 'Lockout: too many wrong attempts';
      }
    }
    notifyListeners();
  }

  void _publish(String topic, String payload) {
    if (!connected) return;
    final b = MqttClientPayloadBuilder()..addString(payload);
    _c.publishMessage(topic, MqttQos.atLeastOnce, b.payload!);
  }

  void unlock() => _publish(_cmd, jsonEncode({'action': 'unlock'}));
  void lock() => _publish(_cmd, jsonEncode({'action': 'lock'}));
  void clearAlert() {
    alert = null;
    notifyListeners();
  }

  /// Creates a 6-digit guest code that the ESP32 accepts until [minutes] pass.
  String createOtp(int minutes) {
    final code = (100000 + Random.secure().nextInt(900000)).toString();
    final exp = DateTime.now().add(Duration(minutes: minutes));
    otps[code] = exp;
    otpMinutes[code] = minutes;
    _publish(_cmd,
        jsonEncode({'action': 'add_otp', 'code': code, 'ttl_s': minutes * 60}));
    notifyListeners();
    return code;
  }

  void revokeOtp(String code) {
    otps.remove(code);
    _publish(_cmd, jsonEncode({'action': 'del_otp', 'code': code}));
    notifyListeners();
  }
}

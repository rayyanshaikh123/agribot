import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Error reply from the Pi. [statusCode] tells a refusal (e.g. 409: arm busy,
/// 403: not authorised) apart from the robot being unreachable.
class PiException implements Exception {
  PiException(this.statusCode, this.message);
  final int statusCode;
  final String message;
  @override
  String toString() => message;
}

/// Direct local-network client for the Pi's HTTP API (pi/agribot_service.py).
/// Driving goes straight to the robot; the cloud backend is far too slow for it.
class PiClient {
  PiClient(String ip, {int port = 8000}) : base = 'http://$ip:$port';

  final String base;
  final _http = http.Client();

  Future<Uint8List> frame() async {
    final res = await _http.get(Uri.parse('$base/camera/frame.jpg')).timeout(const Duration(seconds: 4));
    if (res.statusCode != 200) throw Exception(_message(res) ?? 'Camera unavailable');
    return res.bodyBytes;
  }

  Future<Map<String, dynamic>> drive(double throttle, double turn) => _post('/drive', {'throttle': throttle, 'turn': turn});

  Future<Map<String, dynamic>> stop() => _post('/drive/stop', {});

  /// "Snap & detect": the robot captures what the live view shows (full quality),
  /// runs the disease model and saves the result to the backend like any scan.
  Future<Map<String, dynamic>> snapScan() async => _data(await _http
      .post(Uri.parse('$base/vision/scan?live=1'), headers: {'Content-Type': 'application/json'}, body: '{}')
      .timeout(const Duration(seconds: 60)));

  /// The last scan's photo with detection boxes drawn on it.
  Future<Uint8List> latestScanImage() async {
    final res = await _http.get(Uri.parse('$base/vision/latest.jpg')).timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) throw Exception(_message(res) ?? 'No scan image');
    return res.bodyBytes;
  }

  /// Arm state (mode, controls.appControl, controls.nudgeAllowed, ...). Throws on Pis without arm support.
  Future<Map<String, dynamic>> arm() async => _data(await _http.get(Uri.parse('$base/arm')).timeout(const Duration(seconds: 3)));

  /// One short, capped Arm Up / Arm Down move (elbow + wrist together). [token] = AGRIBOT_LOCAL_TOKEN on the Pi.
  /// [joint] 'elbow' or 'wrist' moves only that servo; null moves both together.
  Future<Map<String, dynamic>> armNudge(String direction, String token, {String? joint}) async => _data(await _http
      .post(Uri.parse('$base/arm/nudge'),
          headers: {'Content-Type': 'application/json', 'X-AgriBot-Token': token},
          body: jsonEncode({'direction': direction, if (joint != null) 'joint': joint}))
      .timeout(const Duration(seconds: 3)));

  /// Starts the robot's commissioned retract sequence (202 Accepted; poll [arm]).
  /// The Pi only offers it (controls.retractAllowed) for a commissioned, homed arm.
  Future<Map<String, dynamic>> armRetract(String token) async => _data(await _http
      .post(Uri.parse('$base/arm/retract'), headers: {'Content-Type': 'application/json', 'X-AgriBot-Token': token}, body: jsonEncode({}))
      .timeout(const Duration(seconds: 4)));

  /// Stops both arm servos. Always allowed, no token needed.
  Future<Map<String, dynamic>> armStop() => _post('/arm/stop', {});

  Future<Map<String, dynamic>> driveState() async => _data(await _http.get(Uri.parse('$base/drive')).timeout(const Duration(seconds: 3)));

  /// Live readings straight from the Pi: {sensors: {...}, sources: {...}}.
  Future<Map<String, dynamic>> sensors() async => _data(await _http.get(Uri.parse('$base/sensors')).timeout(const Duration(seconds: 5)));

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async => _data(await _http
      .post(Uri.parse('$base$path'), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
      .timeout(const Duration(seconds: 2)));

  Map<String, dynamic> _data(http.Response res) {
    if (res.statusCode < 200 || res.statusCode > 299) throw PiException(res.statusCode, _message(res) ?? 'HTTP ${res.statusCode}');
    return Map<String, dynamic>.from((jsonDecode(res.body) as Map)['data'] as Map);
  }

  String? _message(http.Response res) {
    try {
      return (jsonDecode(res.body) as Map)['message'] as String?;
    } catch (_) {
      return null;
    }
  }

  void close() => _http.close();
}

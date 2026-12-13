// Run with flutter drive and a private --dart-define-from-file containing
// DEMO_API_URL, DEMO_EMAIL and DEMO_PASSWORD. The URL must be the demo backend.
import 'dart:async';

import 'package:agribot/main.dart' as app;
import 'package:agribot/models/assistant.dart';
import 'package:agribot/models/leaf.dart';
import 'package:agribot/screens/home_shell.dart';
import 'package:agribot/screens/leaf_result_sheet.dart';
import 'package:agribot/services/leaf_analyzer.dart';
import 'package:agribot/state/assistant_controller.dart';
import 'package:agribot/state/auth_controller.dart';
import 'package:agribot/state/farm_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';

const _url = String.fromEnvironment('DEMO_API_URL');
const _email = String.fromEnvironment('DEMO_EMAIL');
const _password = String.fromEnvironment('DEMO_PASSWORD');
const _tokenKey = 'AGRIBOT_AUTH_TOKEN';
const _serverKey = 'AGRIBOT_SERVER_URL';

void _checkConfiguration() {
  if (_email.trim().isEmpty || _password.isEmpty || _url.isEmpty) {
    throw StateError('Supply DEMO_API_URL, DEMO_EMAIL and DEMO_PASSWORD in the private dart-define file.');
  }
  final uri = Uri.tryParse(_url);
  if (uri == null || !['http', 'https'].contains(uri.scheme) || uri.host.isEmpty ||
      uri.userInfo.isNotEmpty || (uri.path.isNotEmpty && uri.path != '/') ||
      uri.hasQuery || uri.hasFragment) {
    throw StateError('DEMO_API_URL must be an HTTP(S) origin without credentials or a path.');
  }
  if (uri.host.toLowerCase().replaceFirst(RegExp(r'\.$'), '') == 'agribot-egl8.onrender.com') {
    throw StateError('This device test cannot target the production backend.');
  }
  if (uri.host == 'localhost' || uri.host == '127.0.0.1' || uri.host == '::1') {
    throw StateError('Use a demo backend address reachable from the phone, not its loopback address.');
  }
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
    throw StateError('This test requires a native iOS device with the bundled Core ML model.');
  }
}

Future<void> _wait(WidgetTester tester, bool Function() condition, String description,
    {Duration timeout = const Duration(seconds: 30)}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) throw TestFailure('Timed out waiting for $description.');
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _frames(WidgetTester tester, [int count = 10]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('real demo backend and native Core ML device smoke test', (tester) async {
    _checkConfiguration();
    const storage = FlutterSecureStorage();
    String? oldToken, oldServer;
    await tester.runAsync(() async {
      oldToken = await storage.read(key: _tokenKey);
      oldServer = await storage.read(key: _serverKey);
    });
    addTearDown(() async {
      if (oldToken == null) { await storage.delete(key: _tokenKey); } else { await storage.write(key: _tokenKey, value: oldToken); }
      if (oldServer == null) { await storage.delete(key: _serverKey); } else { await storage.write(key: _serverKey, value: oldServer); }
    });
    await tester.runAsync(() async {
      // Restore must never contact a previously configured backend during this test.
      await storage.delete(key: _tokenKey);
      await storage.write(key: _serverKey, value: _url.replaceAll(RegExp(r'/+$'), ''));
    });

    final checks = <String, Object?>{};
    binding.reportData = {'device_smoke': checks};
    app.main();
    await _wait(tester, () => find.byType(MaterialApp).evaluate().isNotEmpty, 'app startup');
    final root = tester.element(find.byType(MaterialApp));
    final auth = root.read<AuthController>();
    await _wait(tester, () => auth.status != AuthStatus.restoring, 'session restore');
    expect(auth.serverUrl, _url.replaceAll(RegExp(r'/+$'), ''));
    expect(auth.status, AuthStatus.signedOut);
    await tester.runAsync(() => auth.login(_email, _password));
    await _wait(tester, () => find.byType(HomeShell).evaluate().isNotEmpty, 'authenticated dashboard');
    expect(auth.status, AuthStatus.signedIn);
    checks['authenticated'] = true;

    final context = tester.element(find.byType(HomeShell));
    final farm = context.read<FarmController>();
    await _wait(tester, () => !farm.loading && farm.farm != null, 'demo farm');
    expect(farm.farm!.boundary.length, greaterThanOrEqualTo(3));
    checks['farm_boundary_points'] = farm.farm!.boundary.length;
    expect(farm.forecast?.days, isNotEmpty, reason: 'The dashboard forecast must load on the phone');
    checks['forecast_days'] = farm.forecast!.days.length;
    await _frames(tester);
    await binding.takeScreenshot('device_dashboard');

    await tester.tap(find.widgetWithText(NavigationDestination, 'Map'));
    await _frames(tester, 20);
    await binding.takeScreenshot('device_map');

    await tester.tap(find.widgetWithText(NavigationDestination, 'Ask'));
    await _frames(tester);
    final assistant = context.read<AssistantController>();
    const questions = <AssistantLang, String>{
      AssistantLang.en: 'What is my farm name and area? Check my farm profile.',
      AssistantLang.hi: 'मेरे खेत का नाम और क्षेत्रफल क्या है? मेरा खेत प्रोफ़ाइल देखें।',
      AssistantLang.mr: 'माझ्या शेताचे नाव आणि क्षेत्रफळ काय आहे? माझे शेत प्रोफाइल तपासा.',
    };
    final languageChecks = <String, Object?>{};
    for (final entry in questions.entries) {
      assistant.clear();
      assistant.setLang(entry.key);
      final reply = await tester.runAsync(() => assistant.send(entry.value));
      expect(reply, isNotNull, reason: '${entry.key.name} assistant request failed');
      expect(reply!.failed, isFalse);
      expect(reply.text.trim(), isNotEmpty);
      expect(reply.tools, contains('get_farm_profile'), reason: '${entry.key.name} answer must use the demo farm profile');
      languageChecks[entry.key.name] = {'reply_characters': reply.text.length, 'tools': reply.tools};
      await _frames(tester);
    }
    checks['assistant_languages'] = languageChecks;
    await binding.takeScreenshot('device_assistant');

    final bytes = await rootBundle.load('assets/demo/tomato-leaf.jpg');
    final analyzer = context.read<LeafAnalyzer>();
    final LeafAnalysis? result = await tester.runAsync(() => analyzer.analyze(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    ));
    expect(result, isNotNull);
    expect(result!.onDevice, isTrue, reason: 'Native Core ML inference is required');
    checks['on_device'] = result.onDevice;
    checks['detection_count'] = result.boxes.length;
    checks['detected_labels'] = result.boxes.map((box) => box.label).toList();
    checks['expected_photo_label'] = 'Early Blight';
    checks['inference_ms'] = result.inferenceMs;
    expect(result.boxes, isNotEmpty, reason: 'Core ML returned no detections');
    expect(result.boxes.map((b) => b.label), contains('Early Blight'),
        reason: 'The PlantVillage image is labelled Early Blight; report model disagreement as a failure.');
    // This is the actual result sheet, which saves this real inference to the demo backend.
    unawaited(showLeafResult(context, result, onAsk: () {}));
    await _frames(tester, 20);
    expect(find.text('Checked on this phone'), findsOneWidget);
    await _wait(tester, () => find.text('Saved to your scans').evaluate().isNotEmpty, 'native scan persistence');
    checks['native_scan_saved'] = true;
    await binding.takeScreenshot('device_inference');
  }, timeout: const Timeout(Duration(minutes: 8)));
}

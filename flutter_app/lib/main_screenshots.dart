// Standalone, explicitly simulated showcase. Run with:
// flutter run -d chrome -t lib/main_screenshots.dart --web-port 8080
// Select ?screen=dashboard, disease, assistant, or map.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';

import 'core/theme.dart';
import 'models/assistant.dart';
import 'models/farm.dart';
import 'models/robot.dart';
import 'screens/ask_screen.dart';
import 'screens/field_screen.dart';
import 'screens/map_screen.dart';
import 'screens/scan_screen.dart';
import 'services/live_location.dart';
import 'state/assistant_controller.dart';
import 'state/auth_controller.dart';
import 'state/farm_controller.dart';
import 'state/robot_controller.dart';

const _centre = LatLng(20.21489, 73.839412);
const _boundary = [
  LatLng(20.214613, 73.838661), LatLng(20.215222, 73.838661),
  LatLng(20.215147, 73.840216), LatLng(20.214507, 73.840136),
  LatLng(20.214568, 73.839589),
];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  String? photo;
  try {
    final data = await rootBundle.load('assets/demo/tomato-leaf.jpg');
    final raw = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    final decoded = img.decodeImage(raw);
    if (decoded != null) {
      final cropHeight = (decoded.width * .75).round();
      final image = img.copyResize(
        img.copyCrop(decoded, x: 0, y: ((decoded.height - cropHeight) / 2).round(),
            width: decoded.width, height: cropHeight),
        width: 1024, height: 768, interpolation: img.Interpolation.cubic,
      );
      // Illustration only: the box and confidence are simulated, not inference output.
      final green = img.ColorRgb8(234, 179, 8);
      final x1 = (image.width * .12).round(), y1 = (image.height * .15).round();
      final x2 = (image.width * .88).round(), y2 = (image.height * .88).round();
      img.drawRect(image, x1: x1, y1: y1, x2: x2, y2: y2, color: green, thickness: 5);
      img.fillRect(image, x1: x1, y1: y1 - 42, x2: x1 + 280, y2: y1, color: green);
      img.drawString(image, 'Early Blight 94%', font: img.arial24,
          x: x1 + 10, y: y1 - 35, color: img.ColorRgb8(13, 47, 28));
      photo = 'data:image/jpeg;base64,${base64Encode(img.encodeJpg(image, quality: 92))}';
    }
  } catch (_) {
    // The screenshot runner can still show the rest of the app if the asset is absent.
  }
  final now = DateTime.now();
  final auth = AuthController()..user = AuthUser(name: 'Asha Patil', email: 'sample@example.com');
  final robot = _SampleRobot(auth);
  final farm = _SampleFarm(auth);
  final assistant = _SampleAssistant(auth);
  final location = _SampleLocation();
  final scan = CropScan(
    id: 'sample-early-blight', status: 'disease', label: 'Early Blight', confidence: .94,
    detections: [LeafDetection(label: 'Early Blight', confidence: .94)],
    createdAt: now.subtract(const Duration(minutes: 8)), image: photo,
    inferenceMs: 184, source: 'camera', point: const LatLng(20.21509, 73.84005),
  );
  robot
    ..loading = false
    ..socketState = SocketState.live
    ..dashboard = DashboardData.fromJson({
      'sensors': {'temperature': 26.4, 'humidity': 78, 'rainfall': 0, 'ph': 6.5},
      'robot': {'status': 'online', 'lastUpdated': now.toIso8601String()},
      'location': {'latitude': _centre.latitude, 'longitude': _centre.longitude},
    })
    ..presence = RobotPresence.fromJson({
      'online': true, 'lastSeenAt': now.toIso8601String(),
      'info': {'capabilities': {'camera': 'Camera', 'model': true, 'sensors': 'sample', 'position': 'simulated'},
        'location': {'latitude': 20.21487, 'longitude': 73.83951, 'heading': 15}},
    })
    ..latestScan = scan
    ..scans = [scan]
    ..findings = [
      scan,
      _finding('2', 'Late Blight', const LatLng(20.21514, 73.84012), now),
      _finding('3', 'Late Blight', const LatLng(20.21505, 73.83998), now),
      _finding('4', 'Early Blight', const LatLng(20.21484, 73.83908), now),
      _finding('5', 'Bacterial Spot', const LatLng(20.21472, 73.83955), now),
      _finding('6', 'Healthy', const LatLng(20.21504, 73.83888), now),
      _finding('7', 'Healthy', const LatLng(20.21479, 73.8393), now),
      _finding('8', 'Healthy', const LatLng(20.21498, 73.83970), now),
    ]
    ..track = [
      TrackPoint(const LatLng(20.2147, 73.83930), now),
      TrackPoint(const LatLng(20.21503, 73.83930), now),
      TrackPoint(const LatLng(20.21503, 73.83942), now),
      TrackPoint(const LatLng(20.21475, 73.83942), now),
      TrackPoint(const LatLng(20.21475, 73.83951), now),
      TrackPoint(const LatLng(20.21487, 73.83951), now),
    ];
  farm
    ..farm = FarmProfile(name: 'Tomato field, Dindori', latitude: _centre.latitude,
        longitude: _centre.longitude, areaAcres: 2.7,
        plantedAt: now.subtract(const Duration(days: 52)), boundary: _boundary)
    ..forecast = Forecast(
      headlineLevel: RiskLevel.high, headlineDisease: 'Late Blight', headlineDate: now,
      locationSource: 'farm',
      days: List.generate(7, (i) => ForecastDay(
        date: now.add(Duration(days: i)), level: i < 3 ? RiskLevel.high : RiskLevel.medium,
        topDisease: 'Late Blight', minTemp: 20, maxTemp: 28 + (i % 3), rainMm: 2.1,
        rainChance: 65, meanRh: 78, weatherCode: 3,
        risks: [DiseaseRisk('Late Blight', RiskLevel.high, 'Humid weather favours late blight.', 'Sample forecast')],
      )),
    );
  assistant
    ..lang = AssistantLang.mr
    ..messages.addAll([
      ChatMessage.user('मेरे खेत में लेट ब्लाइट का खतरा कैसा है?'),
      ChatMessage.assistant('नमूना मौसम में नमी 78% है और लेट ब्लाइट का खतरा अधिक है। हाल के स्कैन में अर्ली ब्लाइट दिखा है।', tools: ['get_disease_forecast', 'get_recent_scans']),
      ChatMessage.user('मुझे अभी क्या करना चाहिए?'),
      ChatMessage.assistant('प्रभावित पत्तियाँ जाँचें, खेत में हवा का प्रवाह रखें और उपचार से पहले स्थानीय कृषि विशेषज्ञ से सलाह लें।', tools: ['get_field_readings', 'get_farm_profile']),
      ChatMessage.user('माझ्या शेतातील मातीचा pH योग्य आहे का?'),
      ChatMessage.assistant('नमुना सेन्सरनुसार मातीचा pH 6.5 आहे. टोमॅटोसाठी हे योग्य आहे. बाधित पाने तपासा आणि पुढील उपचारासाठी स्थानिक कृषी तज्ज्ञांचा सल्ला घ्या.', tools: ['get_field_readings', 'get_recent_scans']),
    ]);
  runApp(MultiProvider(providers: [
    ChangeNotifierProvider<AuthController>.value(value: auth),
    ChangeNotifierProvider<RobotController>.value(value: robot),
    ChangeNotifierProvider<FarmController>.value(value: farm),
    ChangeNotifierProvider<AssistantController>.value(value: assistant),
    ChangeNotifierProvider<LiveLocation>.value(value: location),
  ], child: const _ShowcaseApp()));
}

CropScan _finding(String id, String label, LatLng point, DateTime now) => CropScan(
  id: id, status: label == 'Healthy' ? 'healthy' : 'disease', label: label,
  confidence: .91, detections: [LeafDetection(label: label, confidence: .91)],
  createdAt: now.subtract(const Duration(hours: 3)), source: 'camera', point: point,
);

class _SampleRobot extends RobotController {
  _SampleRobot(super.auth);
  @override
  Future<void> refresh() async {}
  @override
  Future<void> loadMap({int? days, LatLng? near}) async { findingDays = days ?? findingDays; }
  @override
  Future<List<HistoryPoint>> history(HistoryRange range) async => [];
  @override
  Future<CropScan> scanById(String id) async => findings.firstWhere((s) => s.id == id);
  @override
  Future<void> runCommand(String type) async {}
}

class _SampleFarm extends FarmController {
  _SampleFarm(super.auth);
  @override
  Future<void> load() async {}
  @override
  Future<void> refreshForecast() async {}
  @override
  Future<void> save(FarmProfile profile) async { farm = profile; notifyListeners(); }
}

class _SampleAssistant extends AssistantController {
  _SampleAssistant(super.auth);
  @override
  Future<ChatMessage?> send(String text) async => null;
}

class _SampleLocation extends LiveLocation {
  _SampleLocation() {
    demo = true;
    state = LocationState.live;
    heading = 35;
    fix = Position(
      latitude: 20.21457, longitude: 73.83862,
      timestamp: DateTime.now(), accuracy: 4,
      altitude: 0, altitudeAccuracy: 0, heading: 35,
      headingAccuracy: 0, speed: 0, speedAccuracy: 0,
    );
  }
  @override
  Future<void> start() async {}
  @override
  void stop() {}
}

class _ShowcaseApp extends StatelessWidget {
  const _ShowcaseApp();
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false, theme: buildTheme(),
    home: _ShowcaseShell(screen: Uri.base.queryParameters['screen'] ?? 'dashboard'),
  );
}

class _ShowcaseShell extends StatefulWidget {
  const _ShowcaseShell({required this.screen});
  final String screen;
  @override
  State<_ShowcaseShell> createState() => _ShowcaseShellState();
}

class _ShowcaseShellState extends State<_ShowcaseShell> {
  late int index = switch (widget.screen) { 'map' => 1, 'disease' => 4, 'assistant' => 3, _ => 0 };
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(bottom: false, child: Column(children: [
      Container(
        width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 16),
        color: const Color(0xffe5f2e9),
        child: const Text('SAMPLE DATA  ·  SIMULATED ROBOT', textAlign: TextAlign.center,
          style: TextStyle(color: Color(0xff315b43), fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: .8)),
      ),
      Expanded(child: switch (index) {
        1 => const MapScreen(active: true),
        2 || 4 => const _SampleScan(),
        3 => const AskScreen(),
        _ => const FieldScreen(),
      }),
    ])),
    bottomNavigationBar: NavigationBar(
      selectedIndex: index, onDestinationSelected: (i) => setState(() => index = i),
      destinations: const [
        NavigationDestination(icon: Icon(Icons.grass_outlined), selectedIcon: Icon(Icons.grass), label: 'Field'),
        NavigationDestination(icon: Icon(Icons.satellite_alt_outlined), selectedIcon: Icon(Icons.satellite_alt), label: 'Map'),
        NavigationDestination(icon: Icon(Icons.center_focus_strong_outlined), selectedIcon: Icon(Icons.center_focus_strong), label: 'Lens'),
        NavigationDestination(icon: Icon(Icons.forum_outlined), selectedIcon: Icon(Icons.forum), label: 'Ask'),
        NavigationDestination(icon: Icon(Icons.smart_toy_outlined), selectedIcon: Icon(Icons.smart_toy), label: 'Robot'),
      ],
    ),
  );
}

class _SampleScan extends StatelessWidget {
  const _SampleScan();
  @override
  Widget build(BuildContext context) => Column(children: [
    Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: AgriColors.mint, borderRadius: BorderRadius.circular(99)),
          child: const Text('YOLO26s · Raspberry Pi 5',
              style: TextStyle(color: AgriColors.forest, fontSize: 12, fontWeight: FontWeight.w700)),
        ),
      ]),
    ),
    const Expanded(child: ScanScreen()),
  ]);
}

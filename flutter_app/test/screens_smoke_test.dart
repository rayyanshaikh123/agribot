// Renders the new screens at a small phone size to catch layout overflows and build errors.
// The test font draws every glyph as a full square, so text is wider than on a real phone.
import 'package:agribot/core/theme.dart';
import 'package:agribot/models/assistant.dart';
import 'package:agribot/models/farm.dart';
import 'package:agribot/models/leaf.dart';
import 'package:agribot/models/robot.dart';
import 'package:agribot/screens/ask_screen.dart';
import 'package:agribot/screens/field_screen.dart';
import 'package:agribot/screens/leaf_result_sheet.dart';
import 'package:agribot/screens/lens_screen.dart';
import 'package:agribot/services/leaf_analyzer.dart';
import 'package:agribot/services/live_location.dart';
import 'package:agribot/state/assistant_controller.dart';
import 'package:agribot/state/auth_controller.dart';
import 'package:agribot/state/farm_controller.dart';
import 'package:agribot/state/robot_controller.dart';
import 'package:agribot/widgets/field_map.dart';
import 'package:agribot/widgets/forecast_card.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';

Widget harness(AuthController auth, Widget child, {FarmController? farm, AssistantController? assistant, RobotController? robot}) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider.value(value: robot ?? RobotController(auth)),
        ChangeNotifierProvider.value(value: farm ?? FarmController(auth)),
        ChangeNotifierProvider.value(value: assistant ?? AssistantController(auth)),
        Provider(create: (_) => LeafAnalyzer(auth.api)),
        ChangeNotifierProvider(create: (_) => LiveLocation()),
      ],
      child: MaterialApp(theme: buildTheme(), home: Scaffold(body: child)),
    );

void phoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Forecast sampleForecast() => Forecast(
      locationSource: 'farm',
      headlineLevel: RiskLevel.high,
      headlineDate: DateTime.now(),
      headlineDisease: 'Yellow Leaf Curl Virus',
      days: [
        for (var i = 0; i < 7; i++)
          ForecastDay(
            date: DateTime.now().add(Duration(days: i)),
            level: RiskLevel.values[i % 3],
            topDisease: 'Yellow Leaf Curl Virus',
            maxTemp: 32,
            minTemp: 22,
            rainMm: 0,
            rainChance: 5,
            meanRh: 54,
            risks: [
              DiseaseRisk('Late Blight', RiskLevel.low, '0 h above 90 % humidity, minimum 23 °C', 'Hutton Criteria'),
              DiseaseRisk('Yellow Leaf Curl Virus', RiskLevel.high, 'Hot (32 °C) and dry', 'Heuristic: hot, dry weather favours whiteflies'),
            ],
          ),
      ],
    );

void main() {
  setUp(() => kMapTilesEnabled = false); // no network tiles in tests

  testWidgets('Ask AgriBot: intro, then a conversation with tool chips and a scan chip', (tester) async {
    phoneSize(tester);
    final auth = AuthController();
    final assistant = AssistantController(auth);
    await tester.pumpWidget(harness(auth, const AskScreen(), assistant: assistant));
    expect(find.text('Ask about your crop, the weather or a spray.'), findsOneWidget);
    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text(kSuggestions[AssistantLang.en]!.first), 200, scrollable: scrollable);

    await tester.tap(find.text('हिं'));
    await tester.pump();
    expect(assistant.lang, AssistantLang.hi);
    expect(find.text(kSuggestions[AssistantLang.hi]!.first), findsOneWidget);

    assistant.messages
      ..add(ChatMessage.user('इस हफ्ते किस बीमारी का खतरा है?', scanLabel: 'Early Blight'))
      ..add(ChatMessage.assistant('इस हफ्ते यलो लीफ कर्ल वायरस (Yellow Leaf Curl Virus) का खतरा बहुत अधिक है। ' * 3, tools: ['get_disease_forecast', 'get_treatment']))
      ..add(ChatMessage.error('The free AI limit was reached. Please try again in a minute.'));
    final leaf = img.encodeJpg(img.Image(width: 8, height: 8));
    assistant.attachScan(LeafAnalysis(boxes: const [LeafBox('Early Blight', 0.91, Rect.zero)], image: Uint8List.fromList(leaf), width: 8, height: 8, severity: 18, onDevice: true));
    await tester.pump();
    expect(find.text('Checked weather risk and TNAU guide'), findsOneWidget);
    expect(find.text('Asking about this scan'), findsOneWidget);
    expect(find.textContaining('About your scan: Early Blight'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Field verdict, week strip and a day detail sheet render without overflow', (tester) async {
    phoneSize(tester);
    final auth = AuthController();
    String? asked;
    await tester.pumpWidget(harness(
      auth,
      ListView(padding: const EdgeInsets.symmetric(vertical: 16), children: [
        FieldVerdict(forecast: sampleForecast(), error: '', onRetry: () {}, onScan: () {}, onAsk: (q) => asked = q),
        const SizedBox(height: 20),
        WeekStrip(forecast: sampleForecast()),
      ]),
    ));
    expect(find.text('High leaf curl risk today'), findsOneWidget);
    expect(find.textContaining('Whiteflies, which carry leaf curl virus'), findsOneWidget);
    expect(find.text('Today: hot (32 °C) and dry.'), findsOneWidget);
    // The leaf motif sways forever, so pump for a fixed time instead of pumpAndSettle.
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle(); // the week strip's dots pop in
    await tester.tap(find.text('Ask what to do'));
    expect(asked, 'What should I do about the leaf curl risk this week?');
    await tester.tap(find.text('32°').first); // the first day in the strip
    await settle();
    expect(find.text('Hot (32 °C) and dry'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Field home: weather and crop tiles, week strip and crop journey render without overflow', (tester) async {
    phoneSize(tester);
    final auth = AuthController();
    final farm = FarmController(auth)
      ..farm = FarmProfile(latitude: 20, longitude: 73.79, name: 'Demo tomato field', areaAcres: 2.5, plantedAt: DateTime.now().subtract(const Duration(days: 49)))
      ..forecast = sampleForecast();
    await tester.pumpWidget(harness(auth, const FieldScreen(), farm: farm));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // count-ups and the week strip entrance
    }
    expect(find.text('Demo tomato field'), findsOneWidget);
    expect(find.text('High leaf curl risk today'), findsOneWidget);
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Fruiting in about 11 days'), 200, scrollable: list);
    expect(find.text('Crop age'), findsOneWidget);
    expect(find.text('49'), findsOneWidget, reason: 'the count-up has finished');
    await tester.scrollUntilVisible(find.text('Crop journey'), 300, scrollable: list);
    await tester.scrollUntilVisible(find.text('Flowering, day 49 of about 130.'), 200, scrollable: list);
    expect(find.text('Flowers drop in heat above 35 °C. Water in the evening.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('seeded readings are labelled and do not generate advice before a heartbeat', (tester) async {
    phoneSize(tester);
    final auth = AuthController();
    final robot = _SensorRobot(auth)..dashboard = DashboardData(
      sensors: SensorData(temperature: 42, humidity: 80, rainfall: 70, ph: 4.5),
      status: 'demo: simulated seed readings', lastUpdated: DateTime.now(), latitude: 20, longitude: 73,
    );
    await tester.pumpWidget(harness(auth, const FieldScreen(), robot: robot));
    await tester.pump();
    expect(find.text('Heat stress risk'), findsNothing);
    expect(find.text('Soil is acidic'), findsNothing);
    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Sample data: all robot sensor readings are simulated, not measured.'), 300, scrollable: scrollable);
    expect(find.text('Sample data: all robot sensor readings are simulated, not measured.'), findsOneWidget);
    expect(find.text('Simulated'), findsNWidgets(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Field verdict while loading and after an error', (tester) async {
    phoneSize(tester);
    final auth = AuthController();
    var retried = false;
    await tester.pumpWidget(harness(auth, FieldVerdict(forecast: null, error: 'The weather forecast is unavailable right now.', onRetry: () => retried = true, onScan: () {}, onAsk: (_) {})));
    expect(find.text('Forecast unavailable'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    expect(retried, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Lens result sheet shows the diagnosis, severity and actions', (tester) async {
    phoneSize(tester);
    final auth = AuthController();
    final photo = img.Image(width: 320, height: 240);
    img.fill(photo, color: img.ColorRgb8(60, 140, 50));
    final analysis = LeafAnalysis(
      boxes: const [LeafBox('Early Blight', 0.91, Rect.fromLTRB(0.1, 0.1, 0.8, 0.9)), LeafBox('Healthy', 0.6, Rect.fromLTRB(0.5, 0.2, 0.95, 0.7))],
      image: Uint8List.fromList(img.encodeJpg(photo)),
      width: 320,
      height: 240,
      severity: 18.4,
      inferenceMs: 64,
      onDevice: true,
    );
    var asked = false;
    await tester.pumpWidget(harness(
      auth,
      Builder(builder: (context) => TextButton(onPressed: () => showLeafResult(context, analysis, onAsk: () => asked = true), child: const Text('open'))),
    ));
    // The "saving" spinner never settles in tests, so pump for a fixed time instead of pumpAndSettle.
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(find.text('open'));
    await settle();
    expect(find.text('Early Blight'), findsWidgets);
    expect(find.text('18%'), findsOneWidget);
    expect(find.text('of the leaf affected'), findsOneWidget);
    expect(find.text('Moderate'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('2 leaves found'), 200, scrollable: find.byType(Scrollable).last);
    await tester.scrollUntilVisible(find.text('Ask AgriBot what to do'), 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('Ask AgriBot what to do'));
    await settle();
    expect(asked, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Lens photo mode (web and desktop) renders its actions', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows; // no live camera off the phone
    phoneSize(tester);
    final auth = AuthController();
    await tester.pumpWidget(harness(auth, const LensScreen(active: true)));
    expect(find.text('Lens'), findsOneWidget);
    expect(find.text('Take a photo'), findsOneWidget);
    expect(find.text('Pick a photo'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Yellow Leaf Curl Virus'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('What Lens looks for'), findsOneWidget);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });
}

class _SensorRobot extends RobotController {
  _SensorRobot(super.auth);
  @override
  Future<List<HistoryPoint>> history(HistoryRange range) async => [];
}

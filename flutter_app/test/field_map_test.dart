// Geometry and models behind the field map, then the map screen itself at phone size.
import 'package:agribot/core/geo.dart';
import 'package:agribot/core/theme.dart';
import 'package:agribot/models/farm.dart';
import 'package:agribot/models/robot.dart';
import 'package:agribot/screens/map_screen.dart';
import 'package:agribot/services/leaf_analyzer.dart';
import 'package:agribot/services/live_location.dart';
import 'package:agribot/state/assistant_controller.dart';
import 'package:agribot/state/auth_controller.dart';
import 'package:agribot/state/farm_controller.dart';
import 'package:agribot/state/robot_controller.dart';
import 'package:agribot/widgets/field_map.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:provider/provider.dart';

const field = LatLng(20.0, 73.79);
LatLng north(LatLng p, double m) => offsetBy(p, m, 0);
LatLng east(LatLng p, double m) => offsetBy(p, m, 90);

CropScan pinned(String id, String label, LatLng at, {String source = 'phone'}) => CropScan.fromJson({
      'id': id,
      'summary': {'status': label == 'Healthy' ? 'healthy' : 'disease', 'label': label, 'confidence': 0.9},
      'source': source,
      'createdAt': DateTime.now().subtract(const Duration(hours: 2)).toIso8601String(),
      'location': {'latitude': at.latitude, 'longitude': at.longitude},
    });

void main() {
  test('distance and direction read in plain words', () {
    final there = north(east(field, 30), 30);
    expect(metresBetween(field, there), closeTo(42.4, 0.3));
    expect(compassWord(bearingBetween(field, there)), 'north-east');
    expect(compassWord(bearingBetween(there, field)), 'south-west');
    expect(compassWord(359), 'north');
    expect(distanceText(42.4), '42 m');
    expect(distanceText(1530), '1.5 km');
  });

  test('the area inside a field edge, and whether a point is in it', () {
    // A 100 m square is 10,000 m², about 2.47 acres.
    final square = [field, east(field, 100), north(east(field, 100), 100), north(field, 100)];
    expect(polygonAreaM2(square), closeTo(10000, 30));
    expect(acresText(acresOf(square)), '2.5 acres');
    expect(acresText(0.42), '0.42 acres');
    expect(insidePolygon(north(east(field, 50), 50), square), isTrue);
    expect(insidePolygon(east(field, 150), square), isFalse);
    expect(radiusForAcres(2.47), closeTo(56.4, 0.5));
  });

  test('distance to the field edge, and the demo farmer walking to a find', () {
    final square = [field, east(field, 100), north(east(field, 100), 100), north(field, 100)];
    expect(metresToEdge(offsetBy(field, 10, 270), square), closeTo(10, 0.2), reason: '10 m west of the west edge');
    expect(metresToEdge(north(east(field, 50), 50), square), closeTo(50, 0.3), reason: 'the middle is 50 m from every edge');

    final target = east(field, 5);
    final step = demoStep(field, target);
    expect(metresBetween(field, step), closeTo(2.5, 0.01), reason: 'one second at a brisk walk');
    expect(demoStep(east(field, 4.5), target), target, reason: 'stops on the find');
    expect(demoStep(field, null), field, reason: 'stands still without a target');
  });

  test('outbreak zones group close finds of the same disease', () {
    final spots = findHotspots([
      (field, 'Late Blight'),
      (east(field, 8), 'Late Blight'),
      (east(field, 20), 'Late Blight'), // linked through the second find
      (east(field, 4), 'Early Blight'), // close by, but a different disease and alone
      (east(field, 200), 'Late Blight'), // alone, far away
    ]);
    expect(spots, hasLength(1));
    expect(spots.single.count, 3);
    expect(spots.single.disease, 'Late Blight');
    expect(spots.single.radius, greaterThan(9));
  });

  test('scans, robot presence and the farm carry their positions', () {
    final scan = pinned('a', 'Early Blight', field);
    expect(scan.point, field);
    expect(scan.withoutImage().point, field);
    expect(CropScan.fromJson({'id': 'b', 'location': null}).point, isNull);

    final presence = RobotPresence.fromJson({
      'online': true,
      'info': {
        'capabilities': {'position': 'simulated'},
        'location': {'latitude': 20.0001, 'longitude': 73.79, 'heading': 90},
      },
    });
    expect(presence.point, const LatLng(20.0001, 73.79));
    expect(presence.heading, 90);
    expect(presence.simulatedRoute, isTrue);

    final edge = [field, east(field, 50), north(field, 50)];
    final farm = FarmProfile(latitude: 20, longitude: 73.79, boundary: edge);
    final back = FarmProfile.fromJson(farm.toJson());
    expect(back.boundary, hasLength(3));
    expect(back.boundary[1].longitude, closeTo(edge[1].longitude, 1e-9));
    expect(FarmProfile(latitude: 20, longitude: 73.79).toJson().containsKey('boundary'), isFalse);
    expect(farm.copyWith(name: 'North plot').boundary, hasLength(3), reason: 'copyWith keeps the edge');
  });

  testWidgets('field map: finds, an outbreak zone, the robot, and marking the edge', (tester) async {
    kMapTilesEnabled = false;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final auth = AuthController();
    final robot = RobotController(auth)
      ..findings = [
        pinned('1', 'Late Blight', north(field, 10)),
        pinned('2', 'Late Blight', north(east(field, 6), 14), source: 'camera'),
        pinned('3', 'Late Blight', north(east(field, 12), 10), source: 'camera'),
        pinned('4', 'Healthy', east(field, -40)),
      ]
      ..presence = RobotPresence.fromJson({
        'online': true,
        'info': {
          'capabilities': {'position': 'simulated'},
          'location': {'latitude': 20.0002, 'longitude': 73.7901, 'heading': 90},
        },
      });
    final farm = FarmController(auth)..farm = FarmProfile(latitude: field.latitude, longitude: field.longitude, name: 'Demo tomato field', areaAcres: 2.5);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider.value(value: robot),
        ChangeNotifierProvider.value(value: farm),
        ChangeNotifierProvider(create: (_) => AssistantController(auth)),
        ChangeNotifierProvider(create: (_) => LiveLocation()),
        Provider(create: (_) => LeafAnalyzer(auth.api)),
      ],
      child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: MapScreen(active: false))),
    ));
    await tester.pump(const Duration(milliseconds: 500));

    expect(tester.widget<Text>(find.textContaining('Demo tomato field')).data, 'Demo tomato field');
    expect(find.text('4 finds on the map'), findsOneWidget);
    expect(find.text('3 with disease and 1 healthy. Tap a pin for the photo and the way there.'), findsOneWidget);
    expect(find.byType(FindPin), findsNWidgets(4));
    final sheet = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(find.text('Possible outbreak: 3 late blight finds'), 120, scrollable: sheet);
    await tester.scrollUntilVisible(find.text('AgriBot, on its demo route'), 120, scrollable: sheet);
    expect(find.text('The route is simulated until the rover has GPS.'), findsOneWidget);

    // Mark the edge by tapping three corners on the map.
    await tester.scrollUntilVisible(find.text('Mark your field’s edge'), 120, scrollable: sheet);
    await tester.tap(find.text('Mark your field’s edge'));
    await tester.pump();
    expect(find.text('Save field edge'), findsOneWidget);
    expect(find.text('0 of at least 3 corners.'), findsOneWidget);
    for (final at in const [Offset(120, 330), Offset(280, 330), Offset(200, 470)]) {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 400)); // past the double-tap window
    }
    final area = tester.widget<Text>(find.textContaining('inside 3 corners.')).data!;
    expect(double.parse(area.split(' ').first), greaterThan(0.05), reason: 'each tap adds a corner where it lands: $area');
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(find.text('2 of at least 3 corners.'), findsOneWidget);
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pump();
    expect(find.text('Save field edge'), findsNothing);
    expect(find.text('Mark your field’s edge'), findsOneWidget, reason: 'the sheet is back where it was');
    expect(tester.takeException(), isNull);
  });
}

// The robot's disease alert: which scans raise it, and the banner every tab shows.
import 'package:agribot/core/theme.dart';
import 'package:agribot/models/robot.dart';
import 'package:agribot/state/auth_controller.dart';
import 'package:agribot/state/robot_controller.dart';
import 'package:agribot/widgets/disease_alert.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

CropScan scan(String id, String status, String label, {String source = 'camera', LatLng? point}) => CropScan(
      id: id,
      status: status,
      label: label,
      confidence: 0.97,
      detections: const [],
      createdAt: DateTime.now(),
      source: source,
      point: point,
    );

void main() {
  test('A robot disease raises the alert; healthy, empty and Lens scans do not', () {
    final robot = RobotController(AuthController());
    robot.receiveDetection(scan('a', 'healthy', 'Healthy'));
    robot.receiveDetection(scan('b', 'none', 'No leaves'));
    robot.receiveDetection(scan('c', 'disease', 'Early Blight', source: 'phone'));
    expect(robot.alert, isNull);
    expect(robot.scans.map((s) => s.id), ['c', 'b', 'a']);

    robot.receiveDetection(scan('d', 'disease', 'Late Blight', source: 'upload', point: const LatLng(20.2, 73.8)));
    expect(robot.alert?.id, 'd');
    expect(robot.latestScan?.id, 'd');
    expect(robot.findings.single.id, 'd');

    // A healthy scan after it keeps the alert up until the farmer acts on it.
    robot.receiveDetection(scan('e', 'healthy', 'Healthy'));
    expect(robot.alert?.id, 'd');
    robot.dismissAlert();
    expect(robot.alert, isNull);

    // The same disease again straight away (an auto-scan of the same plant) stays quiet...
    robot.receiveDetection(scan('f', 'disease', 'Late Blight'));
    expect(robot.alert, isNull);
    expect(robot.latestScan?.id, 'f');
    // ...a different one does not...
    robot.receiveDetection(scan('g', 'disease', 'Septoria Leaf Spot'));
    expect(robot.alert?.id, 'g');
    // ...and neither does a scan the farmer asked for.
    robot.commands['scan'] = const CommandState(CommandPhase.pending);
    robot.receiveDetection(scan('h', 'disease', 'Late Blight'));
    expect(robot.alert?.id, 'h');
    robot.dispose(); // cancels the "scan done" reset timer
  });

  test('The map focus is handed over once', () {
    final robot = RobotController(AuthController());
    final find = scan('d', 'disease', 'Late Blight', point: const LatLng(20.2, 73.8));
    robot.focusOnMap(find);
    expect(robot.takeMapFocus()?.id, 'd');
    expect(robot.takeMapFocus(), isNull);
  });

  testWidgets('The banner shows the find, opens it, sends it to the map and closes', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final robot = RobotController(AuthController());
    CropScan? opened, mapped;
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: robot,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: Stack(children: [Positioned(top: 0, left: 0, right: 0, child: DiseaseAlertBanner(onOpen: (s) => opened = s, onMap: (s) => mapped = s))])),
      ),
    ));
    expect(find.textContaining('AgriBot found'), findsNothing);

    robot.receiveDetection(scan('d', 'disease', 'Late Blight', point: const LatLng(20.2, 73.8)));
    await tester.pumpAndSettle();
    expect(find.text('AgriBot found Late Blight'), findsOneWidget);
    expect(find.textContaining('97% sure'), findsOneWidget);
    await tester.tap(find.text('Map'));
    await tester.pumpAndSettle();
    expect(mapped?.id, 'd');
    expect(robot.alert, isNull);
    expect(find.textContaining('AgriBot found'), findsNothing);

    // Without a position there is no Map button; tapping the banner opens the scan.
    robot.receiveDetection(scan('f', 'disease', 'Septoria Leaf Spot'));
    await tester.pumpAndSettle();
    expect(find.text('Map'), findsNothing);
    await tester.tap(find.text('AgriBot found Septoria Leaf Spot'));
    await tester.pumpAndSettle();
    expect(opened?.id, 'f');

    robot.receiveDetection(scan('g', 'disease', 'Early Blight'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(robot.alert, isNull);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3)); // let the "scan done" state reset
  });
}

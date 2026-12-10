import 'dart:typed_data';
import 'dart:ui';

import 'package:agribot/core/crop_stages.dart';
import 'package:agribot/models/farm.dart';
import 'package:agribot/models/leaf.dart';
import 'package:agribot/models/robot.dart';
import 'package:agribot/services/severity.dart';
import 'package:agribot/widgets/field_art.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

// A grey "table" with a green leaf; [lesionShare] of the leaf is painted brown.
img.Image leafImage(double lesionShare) {
  final image = img.Image(width: 200, height: 200);
  img.fill(image, color: img.ColorRgb8(150, 150, 150));
  img.fillRect(image, x1: 50, y1: 50, x2: 149, y2: 149, color: img.ColorRgb8(60, 140, 50));
  final lesionRows = (100 * lesionShare).round();
  if (lesionRows > 0) img.fillRect(image, x1: 50, y1: 50, x2: 149, y2: 50 + lesionRows - 1, color: img.ColorRgb8(120, 75, 30));
  return image;
}

void main() {
  test('crop stages: which stage a crop age falls in, and where the journey marker sits', () {
    expect(stageIndexFor(0), 0);
    expect(stageIndexFor(19), 0);
    expect(stageIndexFor(20), 1);
    expect(stageIndexFor(49), 2, reason: 'day 49 is flowering');
    expect(stageIndexFor(400), kTomatoStages.length - 1);
    expect(journeyProgress(0), 0);
    expect(journeyProgress(49), closeTo((2 + 9 / 20) / 5, 1e-9), reason: 'under the flowering picture');
    expect(journeyProgress(400), 1);
  });

  test('sky illustration from WMO weather codes', () {
    expect(skyFor(0), Sky.clear);
    expect(skyFor(2), Sky.partly);
    expect(skyFor(3), Sky.cloudy);
    expect(skyFor(45), Sky.fog);
    expect(skyFor(61), Sky.rain);
    expect(skyFor(81), Sky.rain);
    expect(skyFor(95), Sky.storm);
    expect(skyFor(null), Sky.partly);
    expect(skyLabel(Sky.storm), 'Thunderstorms');
  });

  test('the field backdrop follows the time of day', () {
    DayPart at(int hour) => dayPartFor(DateTime(2026, 10, 21, hour, 30));
    expect(at(4), DayPart.night);
    expect(at(6), DayPart.morning);
    expect(at(12), DayPart.day);
    expect(at(18), DayPart.evening);
    expect(at(21), DayPart.night);
  });

  test('severity is low on a healthy leaf and tracks the lesion share', () {
    const box = Rect.fromLTRB(0.2, 0.2, 0.8, 0.8); // leaf plus grey margin
    expect(leafSeverity(leafImage(0), box), lessThan(1));
    expect(leafSeverity(leafImage(0.25), box), closeTo(25, 3));
    expect(leafSeverity(leafImage(0.6), box), closeTo(60, 3));
  });

  test('severity ignores the grey background and refuses an empty box', () {
    final image = leafImage(0.3);
    expect(leafSeverity(image, const Rect.fromLTRB(0, 0, 1, 1)), closeTo(30, 3), reason: 'background is not leaf tissue');
    expect(leafSeverity(image, const Rect.fromLTRB(0, 0, 0.1, 0.1)), isNull, reason: 'only background');
    expect(leafSeverity(image, const Rect.fromLTRB(0.5, 0.5, 0.5, 0.5)), isNull, reason: 'zero area');
  });

  test('severity bands', () {
    expect(severityBand(2), 'Mild');
    expect(severityBand(12), 'Moderate');
    expect(severityBand(40), 'Severe');
  });

  test('Lens verdict: any disease wins over a more confident healthy leaf', () {
    final a = LeafAnalysis(
      boxes: const [LeafBox('Healthy', 0.95, Rect.zero), LeafBox('Early Blight', 0.7, Rect.zero)],
      image: Uint8List(0),
      width: 10,
      height: 10,
      severity: 18.4,
      onDevice: true,
    );
    expect(a.status, 'disease');
    expect(a.label, 'Early Blight');
    expect(a.toScanContext(), {'label': 'Early Blight', 'status': 'disease', 'confidence': 0.7, 'severity': 18.4});
    final none = LeafAnalysis(boxes: const [], image: Uint8List(0), width: 1, height: 1, onDevice: false);
    expect(none.status, 'none');
    expect(none.toScanContext().containsKey('severity'), isFalse);
  });

  test('parses the forecast from the backend', () {
    final f = Forecast.fromJson({
      'location': {'source': 'farm'},
      'headline': {'level': 'high', 'date': '2026-10-21', 'disease': 'Yellow Leaf Curl Virus'},
      'days': [
        {
          'date': '2026-10-21',
          'level': 'high',
          'topDisease': 'Yellow Leaf Curl Virus',
          'weather': {'minTemp': 22.7, 'maxTemp': 32.1, 'rainMm': 0, 'rainChance': 5, 'meanRh': 54},
          'risks': {
            'lateBlight': {'level': 'low', 'reason': 'dry', 'basis': 'Hutton Criteria'},
            'leafCurl': {'level': 'high', 'reason': 'Hot and dry', 'basis': 'Heuristic'},
          },
        },
      ],
    });
    expect(f.locationSource, 'farm');
    expect(f.headlineLevel, RiskLevel.high);
    expect(f.days.single.maxTemp, 32.1);
    expect(f.days.single.risks.map((r) => r.disease), ['Late Blight', 'Yellow Leaf Curl Virus']);
    expect(f.days.single.risks.last.level, RiskLevel.high);
  });

  test('farm profile round-trips and omits empty fields', () {
    final farm = FarmProfile.fromJson({'latitude': 20.0, 'longitude': 73.79, 'areaAcres': 2.5, 'plantedAt': '2026-09-01T00:00:00.000Z', 'name': null});
    expect(farm.toJson(), {'latitude': 20.0, 'longitude': 73.79, 'areaAcres': 2.5, 'plantedAt': '2026-09-01'});
    expect(FarmProfile(latitude: 1, longitude: 2).toJson(), {'latitude': 1, 'longitude': 2});
  });

  test('scans carry severity and know when they came from Lens', () {
    final s = CropScan.fromJson({'id': 'p1', 'summary': {'status': 'disease', 'label': 'Late Blight', 'confidence': 0.9}, 'severity': 31.5, 'source': 'phone'});
    expect(s.severity, 31.5);
    expect(s.fromLens, isTrue);
    expect(s.withoutImage().severity, 31.5);
    expect(CropScan.fromJson({'id': 'r', 'source': 'camera'}).fromLens, isFalse);
  });
}

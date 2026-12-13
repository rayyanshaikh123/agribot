import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import '../models/leaf.dart';
import '../models/robot.dart';
import 'api_client.dart';
import 'severity.dart';

/// Platform-specific exports of the same trained Lens model.
const kLensModel = 'assets/models/agribot.tflite';
const kLensCoreMlModel = 'assets/models/agribot.mlpackage.zip';

String lensModelForPlatform(TargetPlatform platform) =>
    platform == TargetPlatform.iOS ? kLensCoreMlModel : kLensModel;
String get lensModelPath => lensModelForPlatform(defaultTargetPlatform);

/// Check the manifest rather than reading a potentially large model into memory.
Future<bool> lensModelBundled({AssetBundle? bundle, String? modelPath}) async {
  final manifest = await AssetManifest.loadFromAssetBundle(bundle ?? rootBundle);
  return manifest.listAssets().contains(modelPath ?? lensModelPath);
}
const kLensConfidence = 0.35;

/// Phones run the model on-device (offline); the web app sends the photo to the backend.
bool get lensOnDevice => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

typedef _Prepared = ({Uint8List jpeg, int width, int height, img.Image image});

// Upright (EXIF applied), at most 1280 px, re-encoded: detection and severity see the same pixels.
_Prepared _prepare(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('That file is not a photo AgriBot can read.');
  var image = img.bakeOrientation(decoded);
  final longest = math.max(image.width, image.height);
  if (longest > 1280) {
    image = image.width >= image.height ? img.copyResize(image, width: 1280) : img.copyResize(image, height: 1280);
  }
  return (jpeg: Uint8List.fromList(img.encodeJpg(image, quality: 88)), width: image.width, height: image.height, image: image);
}

double? _severity((img.Image, Rect) args) => leafSeverity(args.$1, args.$2);

// A smaller copy for the scan history (the backend caps images at 1.5 MB).
Uint8List _thumbnail(img.Image image) {
  final longest = math.max(image.width, image.height);
  final small = longest <= 800 ? image : (image.width >= image.height ? img.copyResize(image, width: 800) : img.copyResize(image, height: 800));
  return Uint8List.fromList(img.encodeJpg(small, quality: 75));
}

class LeafAnalyzer {
  LeafAnalyzer(this.api);
  final ApiClient api;
  YOLO? _yolo;

  Future<YOLO> _model() async {
    final existing = _yolo;
    if (existing != null) return existing;
    if (!await lensModelBundled()) {
      throw Exception('The disease model is not included in this app build. Ask the app provider to add it.');
    }
    final yolo = YOLO(modelPath: lensModelPath, task: YOLOTask.detect);
    try {
      if (!await yolo.loadModel()) throw StateError('Model load failed');
    } catch (_) {
      throw Exception('The disease model could not be loaded on this device.');
    }
    return _yolo = yolo;
  }

  Future<List<LeafBox>> _detectOnDevice(Uint8List jpeg) async {
    final result = await (await _model()).predict(jpeg, confidenceThreshold: kLensConfidence);
    final boxes = <LeafBox>[];
    for (final d in (result['detections'] as List? ?? const [])) {
      final m = Map<String, dynamic>.from(d as Map);
      final n = Map<String, dynamic>.from((m['normalizedBox'] as Map?) ?? const {});
      boxes.add(LeafBox(
        m['className'] as String? ?? '?',
        (m['confidence'] as num?)?.toDouble() ?? 0,
        Rect.fromLTRB((n['left'] as num? ?? 0).toDouble(), (n['top'] as num? ?? 0).toDouble(), (n['right'] as num? ?? 0).toDouble(), (n['bottom'] as num? ?? 0).toDouble()),
      ));
    }
    return boxes;
  }

  Future<(List<LeafBox>, int?)> _detectOnServer(Uint8List jpeg, int width, int height) async {
    final data = Map<String, dynamic>.from(await api.postBytes('/api/scans/detect', jpeg, 'image/jpeg') as Map);
    final boxes = <LeafBox>[
      for (final d in (data['detections'] as List? ?? const []))
        () {
          final m = Map<String, dynamic>.from(d as Map);
          final b = (m['box'] as List).map((v) => (v as num).toDouble()).toList();
          return LeafBox(m['label'] as String? ?? '?', (m['confidence'] as num?)?.toDouble() ?? 0, Rect.fromLTRB(b[0] / width, b[1] / height, b[2] / width, b[3] / height));
        }(),
    ];
    return (boxes, (data['inferenceMs'] as num?)?.toInt());
  }

  /// Detects diseases in a photo and estimates how much of the diagnosed leaf is affected.
  Future<LeafAnalysis> analyze(Uint8List photo) async {
    final prepared = await compute(_prepare, photo);
    final started = DateTime.now();
    List<LeafBox> boxes;
    int? inferenceMs;
    if (lensOnDevice) {
      boxes = await _detectOnDevice(prepared.jpeg);
      inferenceMs = DateTime.now().difference(started).inMilliseconds;
    } else {
      (boxes, inferenceMs) = await _detectOnServer(prepared.jpeg, prepared.width, prepared.height);
    }
    boxes.sort((a, b) => b.confidence.compareTo(a.confidence));
    final draft = LeafAnalysis(boxes: boxes, image: prepared.jpeg, width: prepared.width, height: prepared.height, onDevice: lensOnDevice);
    final top = draft.top;
    final severity = top == null || top.label == 'Healthy' ? null : await compute(_severity, (prepared.image, top.box));
    return LeafAnalysis(
      boxes: boxes,
      image: prepared.jpeg,
      width: prepared.width,
      height: prepared.height,
      severity: severity,
      inferenceMs: inferenceMs,
      onDevice: lensOnDevice,
    );
  }

  /// Saves a scan to the farmer's history so it appears on the Field tab, on the field map
  /// at [position] when known, and for the assistant.
  Future<CropScan> save(LeafAnalysis a, {Position? position}) async {
    final image = img.decodeJpg(a.image);
    final thumb = image == null ? a.image : await compute(_thumbnail, image);
    final data = await api.post('/api/scans', {
      'summary': {'status': a.status, 'label': a.label, 'confidence': a.confidence},
      'detections': [
        for (final b in a.boxes)
          {'label': b.label, 'confidence': b.confidence, 'box': [b.box.left * a.width, b.box.top * a.height, b.box.right * a.width, b.box.bottom * a.height].map((v) => v.round()).toList()},
      ],
      'width': a.width,
      'height': a.height,
      'severity': ?a.severity,
      'inferenceMs': ?a.inferenceMs,
      'source': lensOnDevice ? 'phone' : 'web',
      if (position != null) 'location': {'latitude': position.latitude, 'longitude': position.longitude, 'accuracy': position.accuracy},
      'image': 'data:image/jpeg;base64,${base64Encode(thumb)}',
    });
    return CropScan.fromJson(Map<String, dynamic>.from(data as Map));
  }
}

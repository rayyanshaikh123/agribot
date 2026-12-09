import 'dart:math' as math;
import 'dart:ui';

import 'package:image/image.dart' as img;

enum _Tissue { green, lesion }

/// Classifies one pixel as healthy leaf, lesion (yellow, brown, rust, dark necrosis),
/// or neither (grey/white background, deep shadow, glare). Calibrated on PlantVillage
/// photos: healthy leaves score about 1-2 %, diseased ones up to about 70 %.
_Tissue? _classify(int r, int g, int b) {
  final maxC = math.max(r, math.max(g, b)) / 255;
  final minC = math.min(r, math.min(g, b)) / 255;
  final v = maxC;
  final s = maxC == 0 ? 0.0 : (maxC - minC) / maxC;
  if (v < 0.12 || (s < 0.18 && v > 0.25)) return null;
  double hue;
  final d = maxC - minC;
  if (d == 0) {
    hue = 0;
  } else if (maxC == r / 255) {
    hue = 60 * (((g - b) / 255 / d) % 6);
  } else if (maxC == g / 255) {
    hue = 60 * (((b - r) / 255 / d) + 2);
  } else {
    hue = 60 * (((r - g) / 255 / d) + 4);
  }
  if (hue < 0) hue += 360;
  if (s >= 0.18 && hue >= 65 && hue <= 170) return _Tissue.green;
  if (s >= 0.18 && (hue < 65 || hue > 300)) return _Tissue.lesion;
  if (v < 0.35 && s >= 0.1) return _Tissue.lesion;
  return null;
}

/// Estimated share (0-100) of leaf tissue inside [box] (normalised 0..1) that shows
/// lesions. Returns null when the box holds too little leaf to judge.
double? leafSeverity(img.Image image, Rect box) {
  final x1 = (box.left.clamp(0.0, 1.0) * image.width).floor();
  final y1 = (box.top.clamp(0.0, 1.0) * image.height).floor();
  final x2 = (box.right.clamp(0.0, 1.0) * image.width).ceil();
  final y2 = (box.bottom.clamp(0.0, 1.0) * image.height).ceil();
  final area = (x2 - x1) * (y2 - y1);
  if (area <= 0) return null;
  final step = math.max(1, math.sqrt(area / 40000).floor()); // ~40k samples at most
  var green = 0;
  var lesion = 0;
  for (var y = y1; y < y2; y += step) {
    for (var x = x1; x < x2; x += step) {
      final p = image.getPixel(x, y);
      switch (_classify(p.r.toInt(), p.g.toInt(), p.b.toInt())) {
        case _Tissue.green:
          green++;
        case _Tissue.lesion:
          lesion++;
        case null:
          break;
      }
    }
  }
  final tissue = green + lesion;
  if (tissue < 50) return null;
  return lesion * 100 / tissue;
}

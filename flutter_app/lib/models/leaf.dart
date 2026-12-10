import 'dart:typed_data';
import 'dart:ui';

/// One detected leaf. [box] is normalised to 0..1 of the image size.
class LeafBox {
  const LeafBox(this.label, this.confidence, this.box);
  final String label;
  final double confidence;
  final Rect box;
}

/// The result of scanning one photo with AgriBot Lens.
class LeafAnalysis {
  LeafAnalysis({
    required this.boxes,
    required this.image,
    required this.width,
    required this.height,
    this.severity,
    this.inferenceMs,
    required this.onDevice,
  });

  final List<LeafBox> boxes; // sorted by confidence
  final Uint8List image; // upright JPEG the boxes refer to
  final int width, height;
  final double? severity; // % of the diagnosed leaf showing lesions (estimate)
  final int? inferenceMs;
  final bool onDevice;

  /// One verdict, like the robot's: any disease wins over a healthy leaf.
  LeafBox? get top {
    if (boxes.isEmpty) return null;
    return boxes.firstWhere((b) => b.label != 'Healthy', orElse: () => boxes.first);
  }

  String get status => top == null ? 'none' : (top!.label == 'Healthy' ? 'healthy' : 'disease');
  String get label => top?.label ?? 'No leaves detected';
  double get confidence => top?.confidence ?? 0;

  /// Context sent to Ask AgriBot with a question about this leaf.
  Map<String, dynamic> toScanContext() => {'label': label, 'status': status, 'confidence': confidence, 'severity': ?severity};
}

String severityBand(double severity) => severity < 5 ? 'Mild' : severity < 25 ? 'Moderate' : 'Severe';

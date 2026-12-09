import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../core/geo.dart';
import '../core/theme.dart';
import '../models/robot.dart';

/// Map pieces shared by the field map, the Field tab's preview and the farm sheet: satellite
/// or street tiles with their credit, the field's edge, and markers for the farmer, the robot
/// and each find.

enum MapStyle { satellite, map }

/// Tests turn the network tiles off.
bool kMapTilesEnabled = true;

/// Turns OpenStreetMap tiles into the soft mint field-map look of the design.
const _mintTint = ColorFilter.matrix(<double>[
  0.17, 0.57, 0.06, 0, 40, //
  0.19, 0.64, 0.07, 0, 52,
  0.16, 0.54, 0.05, 0, 30,
  0, 0, 0, 1, 0,
]);

/// Esri World Imagery (free with the credit below), with place names on top, or OSM streets.
List<Widget> baseTileLayers(MapStyle style) {
  if (!kMapTilesEnabled) return const [];
  return switch (style) {
    MapStyle.satellite => [
        TileLayer(
          urlTemplate: 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
          userAgentPackageName: 'com.rayyanshaikh.agribot',
          maxNativeZoom: 18,
          maxZoom: 21,
        ),
        TileLayer(
          urlTemplate: 'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}',
          userAgentPackageName: 'com.rayyanshaikh.agribot',
          maxNativeZoom: 18,
          maxZoom: 21,
        ),
      ],
    MapStyle.map => [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.rayyanshaikh.agribot',
          maxNativeZoom: 19,
          maxZoom: 21,
          tileBuilder: (context, tile, _) => ColorFiltered(colorFilter: _mintTint, child: tile),
        ),
      ],
  };
}

/// The credit each tile licence requires, kept small in a corner.
class MapAttribution extends StatelessWidget {
  const MapAttribution({super.key, this.style = MapStyle.satellite, this.alignment = Alignment.bottomRight});
  final MapStyle style;
  final Alignment alignment;
  @override
  Widget build(BuildContext context) => Align(
        alignment: alignment,
        child: Container(
          margin: const EdgeInsets.all(6),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(color: const Color(0xCCFFFFFF), borderRadius: BorderRadius.circular(6)),
          child: Text(
            style == MapStyle.satellite ? 'Powered by Esri. Imagery: Esri, Maxar, Earthstar Geographics' : '© OpenStreetMap contributors',
            style: const TextStyle(fontSize: 10.5, color: AgriColors.textMuted),
          ),
        ),
      );
}

/// The field's edge, or a dashed circle of the field's size when no edge is marked yet.
Polygon fieldPolygon({required LatLng centre, List<LatLng> boundary = const [], double? areaAcres, bool editing = false}) {
  final marked = boundary.length >= 3;
  final radius = radiusForAcres(areaAcres ?? 1.5);
  return Polygon(
    points: marked ? boundary : [for (var a = 0; a < 360; a += 8) offsetBy(centre, radius, a.toDouble())],
    color: Colors.white.withValues(alpha: marked ? 0.1 : 0.06),
    borderColor: Colors.white.withValues(alpha: marked ? 0.95 : 0.7),
    borderStrokeWidth: editing ? 3 : 2.5,
    pattern: marked && !editing ? const StrokePattern.solid() : StrokePattern.dashed(segments: const [10, 7]),
  );
}

/// Small read-only satellite map of the field for the Field tab.
class FieldMap extends StatelessWidget {
  const FieldMap({super.key, required this.centre, this.boundary = const [], this.areaAcres, this.robotPoint, this.robotOnline = false, this.finds = const []});
  final LatLng centre;
  final List<LatLng> boundary;
  final double? areaAcres;
  final LatLng? robotPoint;
  final bool robotOnline;
  final List<CropScan> finds;

  @override
  Widget build(BuildContext context) {
    final marked = boundary.length >= 3;
    return FlutterMap(
      options: MapOptions(
        initialCenter: marked ? centroidOf(boundary) : centre,
        initialZoom: 17,
        initialCameraFit: marked ? CameraFit.coordinates(coordinates: boundary, padding: const EdgeInsets.all(28)) : null,
        backgroundColor: const Color(0xFF3B4A36),
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.none),
      ),
      children: [
        ...baseTileLayers(MapStyle.satellite),
        PolygonLayer(polygons: [fieldPolygon(centre: centre, boundary: boundary, areaAcres: areaAcres)]),
        MarkerLayer(markers: [
          for (final f in finds.take(60)) Marker(point: f.point!, width: 18, height: 18, child: FindPin(scan: f, size: 18)),
          if (robotPoint != null) Marker(point: robotPoint!, width: 56, height: 56, child: RobotMarker(online: robotOnline, size: 34)),
        ]),
        const MapAttribution(),
      ],
    );
  }
}

/// A find on the map, in its disease's colour.
class FindPin extends StatelessWidget {
  const FindPin({super.key, required this.scan, this.size = 30, this.selected = false});
  final CropScan scan;
  final double size;
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final d = selected ? size + 12 : size;
    return Center(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: d,
        height: d,
        decoration: BoxDecoration(
          color: scan.status == 'healthy' ? AgriColors.leaf : diseaseColor(scan.label),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: selected ? 3.5 : (size < 24 ? 2 : 2.5)),
          boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 6, offset: Offset(0, 2))],
        ),
        child: size < 24 ? null : Icon(scan.fromLens ? Icons.center_focus_strong : Icons.eco, color: Colors.white, size: d * 0.5),
      ),
    );
  }
}

/// The farmer: a blue dot, with a beam the way the phone faces when there is a heading.
class YouMarker extends StatelessWidget {
  const YouMarker({super.key, this.heading});
  final double? heading;
  static const blue = Color(0xFF1A73E8);
  @override
  Widget build(BuildContext context) => Stack(alignment: Alignment.center, children: [
        if (heading != null)
          Transform.rotate(angle: heading! * math.pi / 180, child: const CustomPaint(size: Size(96, 96), painter: _BeamPainter())),
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: blue,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3.5),
            boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 6, offset: Offset(0, 1))],
          ),
        ),
      ]);
}

class _BeamPainter extends CustomPainter {
  const _BeamPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final rect = Rect.fromCircle(center: c, radius: r);
    final beam = Path()
      ..moveTo(c.dx, c.dy)
      ..arcTo(rect, -math.pi / 2 - 0.5, 1.0, false)
      ..close();
    canvas.drawPath(
      beam,
      Paint()..shader = RadialGradient(colors: [YouMarker.blue.withValues(alpha: 0.5), YouMarker.blue.withValues(alpha: 0)]).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_BeamPainter old) => false;
}

/// The robot, pulsing while online, with a notch the way it is driving.
class RobotMarker extends StatefulWidget {
  const RobotMarker({super.key, required this.online, this.heading, this.size = 44});
  final bool online;
  final double? heading;
  final double size;
  @override
  State<RobotMarker> createState() => _RobotMarkerState();
}

class _RobotMarkerState extends State<RobotMarker> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(seconds: 2));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.online && !MediaQuery.disableAnimationsOf(context)) _pulse.repeat();
  }

  @override
  void didUpdateWidget(RobotMarker old) {
    super.didUpdateWidget(old);
    if (widget.online && !_pulse.isAnimating && !MediaQuery.disableAnimationsOf(context)) _pulse.repeat();
    if (!widget.online) _pulse.stop();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final core = Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
      if (widget.heading != null)
        Transform.rotate(
          angle: widget.heading! * math.pi / 180,
          child: SizedBox.square(
            dimension: s + 18,
            child: const Align(alignment: Alignment.topCenter, child: Icon(Icons.navigation, size: 16, color: Colors.white)),
          ),
        ),
      Container(
        width: s,
        height: s,
        decoration: BoxDecoration(
          color: AgriColors.forest,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: s < 40 ? 3 : 4),
          boxShadow: kFloatShadow,
        ),
        child: Icon(Icons.smart_toy, color: AgriColors.mint, size: s * 0.48),
      ),
    ]);
    if (!widget.online) return Center(child: core);
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) => Stack(alignment: Alignment.center, children: [
        Container(
          width: s + 26 * _pulse.value,
          height: s + 26 * _pulse.value,
          decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFF8ACB6E).withValues(alpha: 0.5 * (1 - _pulse.value))),
        ),
        child!,
      ]),
      child: core,
    );
  }
}

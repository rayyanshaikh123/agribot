import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

/// Field geometry for the map: distances and directions in words, the area inside a field
/// edge, and outbreak zones where diseased finds cluster.

const _distance = Distance(roundResult: false);
const kSquareMetresPerAcre = 4046.8564224;
const _earthRadiusM = 6371008.8;

double metresBetween(LatLng a, LatLng b) => _distance.as(LengthUnit.Meter, a, b);

/// Compass bearing from [a] to [b] in degrees: 0 is north, 90 east.
double bearingBetween(LatLng a, LatLng b) => (_distance.bearing(a, b) + 360) % 360;

LatLng offsetBy(LatLng from, double metres, double bearing) => _distance.offset(from, metres, bearing);

String compassWord(double bearing) =>
    const ['north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west'][((bearing % 360) / 45).round() % 8];

String distanceText(double metres) => metres < 1000 ? '${metres.round()} m' : '${(metres / 1000).toStringAsFixed(1)} km';

LatLng centroidOf(List<LatLng> points) => LatLng(
      points.map((p) => p.latitude).reduce((a, b) => a + b) / points.length,
      points.map((p) => p.longitude).reduce((a, b) => a + b) / points.length,
    );

/// Square metres inside a field edge. A field is small enough to flatten around its middle.
double polygonAreaM2(List<LatLng> points) {
  if (points.length < 3) return 0;
  final c = centroidOf(points);
  final k = math.cos(c.latitudeInRad);
  final xy = [for (final p in points) ((p.longitudeInRad - c.longitudeInRad) * _earthRadiusM * k, (p.latitudeInRad - c.latitudeInRad) * _earthRadiusM)];
  var twice = 0.0;
  for (var i = 0; i < xy.length; i++) {
    final (x1, y1) = xy[i];
    final (x2, y2) = xy[(i + 1) % xy.length];
    twice += x1 * y2 - x2 * y1;
  }
  return twice.abs() / 2;
}

double acresOf(List<LatLng> points) => polygonAreaM2(points) / kSquareMetresPerAcre;

String acresText(double acres) => acres < 10 ? '${acres.toStringAsFixed(acres < 1 ? 2 : 1)} acres' : '${acres.round()} acres';

bool insidePolygon(LatLng p, List<LatLng> polygon) {
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final a = polygon[i], b = polygon[j];
    if ((a.latitude > p.latitude) != (b.latitude > p.latitude) &&
        p.longitude < (b.longitude - a.longitude) * (p.latitude - a.latitude) / (b.latitude - a.latitude) + a.longitude) {
      inside = !inside;
    }
  }
  return inside;
}

/// Metres from [p] to the nearest point on a field's edge.
double metresToEdge(LatLng p, List<LatLng> polygon) {
  final k = math.cos(p.latitudeInRad);
  (double, double) local(LatLng q) => ((q.longitudeInRad - p.longitudeInRad) * _earthRadiusM * k, (q.latitudeInRad - p.latitudeInRad) * _earthRadiusM);
  var best = double.infinity;
  for (var i = 0; i < polygon.length; i++) {
    final (ax, ay) = local(polygon[i]);
    final (bx, by) = local(polygon[(i + 1) % polygon.length]);
    final (dx, dy) = (bx - ax, by - ay);
    final lengthSq = dx * dx + dy * dy;
    final t = lengthSq == 0 ? 0.0 : ((-ax * dx - ay * dy) / lengthSq).clamp(0.0, 1.0);
    best = math.min(best, math.sqrt(math.pow(ax + t * dx, 2) + math.pow(ay + t * dy, 2)));
  }
  return best;
}

/// Radius of a round field with this area, for drawing a field that has no edge marked yet.
double radiusForAcres(double acres) => math.sqrt(acres * kSquareMetresPerAcre / math.pi);

/// Several finds of the same disease close together: likely spreading from plant to plant.
class Hotspot {
  const Hotspot(this.centre, this.radius, this.count, this.disease);
  final LatLng centre;
  final double radius; // metres, covering every find in it with a margin
  final int count;
  final String disease;
}

/// For each disease, groups finds that are within [linkMetres] of another find of it, and
/// keeps groups of at least [minCount].
List<Hotspot> findHotspots(List<(LatLng, String)> finds, {double linkMetres = 15, int minCount = 3}) {
  final byDisease = <String, List<LatLng>>{};
  for (final (point, disease) in finds) {
    (byDisease[disease] ??= []).add(point);
  }
  final spots = <Hotspot>[];
  for (final MapEntry(key: disease, value: points) in byDisease.entries) {
    final unvisited = {for (var i = 0; i < points.length; i++) i};
    while (unvisited.isNotEmpty) {
      final seed = unvisited.first;
      unvisited.remove(seed);
      final group = [seed];
      for (var k = 0; k < group.length; k++) {
        final near = unvisited.where((j) => metresBetween(points[group[k]], points[j]) <= linkMetres).toList();
        unvisited.removeAll(near);
        group.addAll(near);
      }
      if (group.length < minCount) continue;
      final members = [for (final i in group) points[i]];
      final centre = centroidOf(members);
      final reach = members.map((p) => metresBetween(centre, p)).reduce(math.max);
      spots.add(Hotspot(centre, math.max(8, reach + 6), group.length, disease));
    }
  }
  return spots;
}

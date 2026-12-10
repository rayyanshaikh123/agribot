// Farm profile and disease forecast (backend/src/routes/farm.routes.js).

import 'package:latlong2/latlong.dart';

double? _dn(dynamic v) => v is num ? v.toDouble() : null;
DateTime? _date(dynamic v) => v is String ? DateTime.tryParse(v) : null;

class FarmProfile {
  FarmProfile({required this.latitude, required this.longitude, this.name, this.areaAcres, this.plantedAt, this.boundary = const []});
  final String? name;
  final double latitude, longitude;
  final double? areaAcres;
  final DateTime? plantedAt;
  final List<LatLng> boundary; // the field's edge, drawn or walked on the map; empty if not marked

  FarmProfile copyWith({String? name, double? latitude, double? longitude, double? areaAcres, DateTime? plantedAt, List<LatLng>? boundary}) => FarmProfile(
        name: name ?? this.name,
        latitude: latitude ?? this.latitude,
        longitude: longitude ?? this.longitude,
        areaAcres: areaAcres ?? this.areaAcres,
        plantedAt: plantedAt ?? this.plantedAt,
        boundary: boundary ?? this.boundary,
      );

  int? get cropAgeDays => plantedAt == null ? null : DateTime.now().difference(plantedAt!).inDays;

  factory FarmProfile.fromJson(Map<String, dynamic> j) => FarmProfile(
        name: j['name'] as String?,
        latitude: _dn(j['latitude']) ?? 0,
        longitude: _dn(j['longitude']) ?? 0,
        areaAcres: _dn(j['areaAcres']),
        plantedAt: _date(j['plantedAt']),
        boundary: [
          for (final p in (j['boundary'] as List?) ?? const [])
            if (p is List && p.length == 2 && p[0] is num && p[1] is num) LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()),
        ],
      );

  Map<String, dynamic> toJson() => {
        if (name != null && name!.isNotEmpty) 'name': name,
        'latitude': latitude,
        'longitude': longitude,
        'areaAcres': ?areaAcres,
        if (plantedAt != null) 'plantedAt': plantedAt!.toIso8601String().substring(0, 10),
        if (boundary.length >= 3) 'boundary': [for (final p in boundary) [p.latitude, p.longitude]],
      };
}

enum RiskLevel { low, medium, high }

RiskLevel _level(dynamic v) => switch (v) { 'high' => RiskLevel.high, 'medium' => RiskLevel.medium, _ => RiskLevel.low };

class DiseaseRisk {
  DiseaseRisk(this.disease, this.level, this.reason, this.basis);
  final String disease, reason, basis;
  final RiskLevel level;
}

class ForecastDay {
  ForecastDay({required this.date, required this.level, required this.risks, this.topDisease, this.minTemp, this.maxTemp, this.rainMm, this.rainChance, this.meanRh, this.weatherCode});
  final DateTime date;
  final RiskLevel level;
  final String? topDisease;
  final List<DiseaseRisk> risks;
  final double? minTemp, maxTemp, rainMm, rainChance, meanRh;
  final int? weatherCode; // WMO code from Open-Meteo: 0 clear, 1-3 cloud, 45-48 fog, 51-82 rain, 95+ storm

  static const diseaseNames = {'lateBlight': 'Late Blight', 'earlyBlight': 'Early Blight', 'bacterialSpot': 'Bacterial Spot', 'leafCurl': 'Yellow Leaf Curl Virus'};

  factory ForecastDay.fromJson(Map<String, dynamic> j) {
    final w = Map<String, dynamic>.from((j['weather'] as Map?) ?? {});
    final risks = Map<String, dynamic>.from((j['risks'] as Map?) ?? {});
    return ForecastDay(
      date: DateTime.parse(j['date'] as String),
      level: _level(j['level']),
      topDisease: j['topDisease'] as String?,
      risks: [
        for (final e in risks.entries)
          DiseaseRisk(diseaseNames[e.key] ?? e.key, _level(e.value['level']), e.value['reason'] as String? ?? '', e.value['basis'] as String? ?? ''),
      ],
      minTemp: _dn(w['minTemp']),
      maxTemp: _dn(w['maxTemp']),
      rainMm: _dn(w['rainMm']),
      rainChance: _dn(w['rainChance']),
      meanRh: _dn(w['meanRh']),
      weatherCode: (w['weatherCode'] as num?)?.toInt(),
    );
  }
}

class Forecast {
  Forecast({required this.days, required this.headlineLevel, this.headlineDate, this.headlineDisease, required this.locationSource});
  final List<ForecastDay> days;
  final RiskLevel headlineLevel;
  final DateTime? headlineDate;
  final String? headlineDisease;
  final String locationSource; // farm | robot | default | query

  factory Forecast.fromJson(Map<String, dynamic> j) {
    final h = Map<String, dynamic>.from((j['headline'] as Map?) ?? {});
    return Forecast(
      days: ((j['days'] as List?) ?? []).map((e) => ForecastDay.fromJson(Map<String, dynamic>.from(e as Map))).toList(),
      headlineLevel: _level(h['level']),
      headlineDate: _date(h['date']),
      headlineDisease: h['disease'] as String?,
      locationSource: (j['location'] as Map?)?['source'] as String? ?? 'default',
    );
  }
}

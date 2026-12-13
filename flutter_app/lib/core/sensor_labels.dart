/// Honest labels for readings that are not live measurements.
///
/// The Pi reports a status per sensor (GET /sensors `status`, and the same map
/// as `sensorStatus` in its heartbeat): ok / stale = measured; simulated =
/// SENSOR_DEMO_MODE or SIMULATE_SENSORS data; placeholder = stand-in value for a
/// sensor that is not installed; uncalibrated = pH voltage without calibration.
/// Keys: dht22 (temperature + humidity), rainfall, ph.
library;

/// Small badge for a metric, or null when the value is a measurement or the
/// status is unknown (older Pi software).
String? readingBadge(String? status) => switch (status) {
      'simulated' => 'Simulated',
      'placeholder' => 'Placeholder',
      'uncalibrated' => 'Uncalibrated',
      'weather' => 'Weather',
      _ => null,
    };

/// Badge for each dashboard metric, from the Pi's status map.
Map<String, String?> metricBadges(Map<String, String> status) => {
      'temperature': readingBadge(status['dht22']),
      'humidity': readingBadge(status['dht22']),
      'rainfall': readingBadge(status['rainfall']),
      'ph': readingBadge(status['ph']),
    };

/// One-sentence notice for the dashboard, or null when every reading is real.
String? sensorNotice(Map<String, String> status) {
  final parts = <String>[];
  if (status['dht22'] == 'simulated') parts.add('Temperature and humidity are simulated (demo mode), not measured.');
  if (status['rainfall'] == 'simulated') parts.add('Rain is simulated.');
  if (status['dht22'] == 'weather') parts.add('Temperature and humidity are the local weather: the DHT22 sensor is not responding.');
  if (status['ph'] == 'uncalibrated') parts.add('Soil pH is an uncalibrated estimate.');
  return parts.isEmpty ? null : parts.join(' ');
}

/// Reads a `{name: status}` map from JSON, ignoring anything malformed.
Map<String, String> parseSensorStatus(Object? json) {
  if (json is! Map) return const {};
  return {
    for (final entry in json.entries)
      if (entry.key is String && entry.value is String) entry.key as String: entry.value as String,
  };
}

/// The stored dashboard status belongs to the reading itself; it may predate
/// the latest heartbeat. Seed data marks every value as simulated, while a Pi
/// climate demo only marks temperature and humidity as simulated.
bool seededReadings(String? dashboardStatus) =>
    dashboardStatus?.trim().toLowerCase().startsWith('demo:') ?? false;

Map<String, String> dashboardSensorStatus(String? dashboardStatus, Map<String, String> presenceStatus, {bool demoMode = false}) {
  if (seededReadings(dashboardStatus)) {
    return const {'dht22': 'simulated', 'rainfall': 'simulated', 'ph': 'simulated'};
  }
  final status = {...presenceStatus};
  if ((dashboardStatus?.toLowerCase().contains('demo: simulated temperature/humidity') ?? false) || demoMode) {
    status['dht22'] = 'simulated';
  }
  return status;
}

bool readingsAreSample(String? dashboardStatus, Map<String, String> sensorStatus, {bool demoMode = false}) =>
    seededReadings(dashboardStatus) || demoMode ||
    dashboardSensorStatus(dashboardStatus, sensorStatus, demoMode: demoMode).values
        .any((status) => const ['simulated', 'placeholder', 'uncalibrated'].contains(status));

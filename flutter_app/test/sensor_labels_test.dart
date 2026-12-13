import 'package:agribot/core/sensor_labels.dart';
import 'package:agribot/models/robot.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('sensor labels', () {
    const demo = {'dht22': 'simulated', 'rainfall': 'ok', 'ph': 'uncalibrated'};

    test('badges mark simulated and placeholder values; pH has no uncalibrated label', () {
      final badges = metricBadges(demo);
      expect(badges['temperature'], 'Simulated');
      expect(badges['humidity'], 'Simulated');
      expect(badges.containsKey('soilMoisture'), isFalse);
      expect(badges['rainfall'], isNull);
      expect(badges['ph'], isNull);
      expect(readingBadge('uncalibrated'), isNull);
      expect(readingBadge('ok'), isNull);
      expect(readingBadge('stale'), isNull);
      expect(readingBadge(null), isNull);
    });

    test('notice explains demo data and is absent for real readings', () {
      final notice = sensorNotice(demo)!;
      expect(notice, contains('simulated'));
      expect(notice, isNot(contains('uncalibrated')));
      expect(sensorNotice({'dht22': 'ok', 'rainfall': 'ok', 'ph': 'ok'}), isNull);
      expect(sensorNotice(const {}), isNull);
    });

    test('seeded readings stay simulated even with a later real heartbeat', () {
      const live = {'dht22': 'ok', 'rainfall': 'ok', 'ph': 'ok'};
      final status = dashboardSensorStatus('demo: simulated seed readings', live);
      expect(metricBadges(status).values.every((value) => value == 'Simulated'), isTrue);
      expect(readingsAreSample('demo: simulated seed readings', const {}), isTrue);
      expect(readingsAreSample('online', live), isFalse);
      expect(readingsAreSample('online', {...live, 'ph': 'uncalibrated'}), isFalse); // pH estimate counts as a reading
    });

    test('climate demo marks only climate and keeps calibrated pH', () {
      final status = dashboardSensorStatus('online (demo: simulated temperature/humidity)',
          {'dht22': 'ok', 'rainfall': 'ok', 'ph': 'ok'});
      final badges = metricBadges(status);
      expect(badges['temperature'], 'Simulated');
      expect(badges['humidity'], 'Simulated');
      expect(badges['ph'], isNull);
      expect(readingsAreSample('online (demo: simulated temperature/humidity)', const {}), isTrue);
    });

    test('weather stand-in for the DHT22 is labelled', () {
      const weather = {'dht22': 'weather', 'rainfall': 'ok', 'ph': 'ok'};
      expect(metricBadges(weather)['temperature'], 'Weather');
      expect(metricBadges(weather)['humidity'], 'Weather');
      expect(sensorNotice(weather), contains('local weather'));
    });

    test('malformed status is ignored', () {
      expect(parseSensorStatus(null), isEmpty);
      expect(parseSensorStatus('x'), isEmpty);
      expect(parseSensorStatus({'dht22': 'simulated', 'bad': 3}), {'dht22': 'simulated'});
    });

    test('presence parses the Pi heartbeat demo flags', () {
      final p = RobotPresence.fromJson({
        'online': true,
        'info': {
          'capabilities': {'sensors': 'demo (simulated climate)'},
          'demoMode': true,
          'sensorStatus': demo,
        },
      });
      expect(p.demoMode, isTrue);
      expect(p.sensors, 'demo (simulated climate)');
      expect(p.sensorStatus['dht22'], 'simulated');
      final old = RobotPresence.fromJson({'online': true, 'info': {}});
      expect(old.demoMode, isFalse);
      expect(old.sensorStatus, isEmpty);
    });
  });
}

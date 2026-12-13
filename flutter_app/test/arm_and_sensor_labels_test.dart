import 'package:agribot/core/arm_controls.dart';
import 'package:agribot/core/sensor_labels.dart';
import 'package:agribot/models/robot.dart';
import 'package:agribot/widgets/common.dart' show PillTone;
import 'package:flutter_test/flutter_test.dart';

/// GET /arm payload shaped like pi/agribot/arm.py Arm.state().
Map<String, dynamic> arm({
  String status = 'manual (uncommissioned)',
  String? operation,
  bool commissioned = false,
  bool appControl = true,
  bool nudgeAllowed = true,
  bool retractAllowed = false,
}) =>
    {
      'status': status,
      'mode': 'manual',
      'commissioned': commissioned,
      'operation': operation,
      'probe': 'unknown',
      'controls': {
        'appControl': appControl,
        'nudgeAllowed': nudgeAllowed,
        'retractAllowed': retractAllowed,
      },
    };

void main() {
  group('ArmPanelState', () {
    test('no arm support or no robot: everything disabled', () {
      final s = ArmPanelState.from(null);
      expect(s.anyEnabled, isFalse);
      expect(s.message, contains('not available'));
    });

    test('robot-side states disable every control with an explanation', () {
      for (final (status, text) in [
        ('esp32 disabled', 'switched off'),
        ('offline', 'offline'),
        ('motion disabled', 'disabled'),
        ('config error', 'settings error'),
      ]) {
        final s = ArmPanelState.from(arm(status: status));
        expect(s.anyEnabled, isFalse, reason: status);
        expect(s.message, contains(text), reason: status);
      }
    });

    test('only a busy arm disables the buttons: no token or app-control gate', () {
      expect(ArmPanelState.from(arm(operation: 'nudge')).anyEnabled, isFalse);
      final noFlag = ArmPanelState.from(arm(appControl: false));
      expect(noFlag.canNudge, isTrue);
    });

    test('manual uncommissioned arm: nudge only, labelled as such', () {
      final s = ArmPanelState.from(arm());
      expect(s.canNudge, isTrue);
      expect(s.canRetract, isFalse);
      expect(s.message, contains('not commissioned'));
      expect(s.tone, PillTone.warn);
    });

    test('arm panel never reports or depends on a wheel lock', () {
      final s = ArmPanelState.from({...arm(), 'probe': 'partial'});
      expect(s.canNudge, isTrue);
      expect(s.message, isNot(contains('Wheels locked')));
    });

    test('Retract only when the robot offers it', () {
      expect(ArmPanelState.from(arm(commissioned: true)).canRetract, isFalse);
      final ready = ArmPanelState.from(arm(commissioned: true, retractAllowed: true));
      expect(ready.canRetract, isTrue);
      expect(ready.message, contains('Hold to move'));
    });

    test('last error is shown but does not grant anything', () {
      final s = ArmPanelState.from(arm(nudgeAllowed: false), error: 'stop was just requested');
      expect(s.message, 'stop was just requested');
      expect(s.tone, PillTone.bad);
      expect(s.canNudge, isFalse);
    });
  });

  group('sensor labels', () {
    const demo = {'dht22': 'simulated', 'rainfall': 'ok', 'ph': 'uncalibrated'};

    test('badges mark simulated, placeholder and uncalibrated values only', () {
      final badges = metricBadges(demo);
      expect(badges['temperature'], 'Simulated');
      expect(badges['humidity'], 'Simulated');
      expect(badges.containsKey('soilMoisture'), isFalse);
      expect(badges['rainfall'], isNull);
      expect(badges['ph'], 'Uncalibrated');
      expect(readingBadge('uncalibrated'), 'Uncalibrated');
      expect(readingBadge('ok'), isNull);
      expect(readingBadge('stale'), isNull);
      expect(readingBadge(null), isNull);
    });

    test('notice explains demo data and is absent for real readings', () {
      final notice = sensorNotice(demo)!;
      expect(notice, contains('simulated'));
      expect(notice, contains('pH is an uncalibrated estimate'));
      expect(sensorNotice({'dht22': 'ok', 'rainfall': 'ok', 'ph': 'ok'}), isNull);
      expect(sensorNotice(const {}), isNull);
    });

    test('seeded readings stay simulated even with a later real heartbeat', () {
      const live = {'dht22': 'ok', 'rainfall': 'ok', 'ph': 'ok'};
      final status = dashboardSensorStatus('demo: simulated seed readings', live);
      expect(metricBadges(status).values.every((value) => value == 'Simulated'), isTrue);
      expect(readingsAreSample('demo: simulated seed readings', const {}), isTrue);
      expect(readingsAreSample('online', live), isFalse);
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

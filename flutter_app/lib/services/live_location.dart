import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../core/geo.dart';

enum LocationState { off, starting, live, denied, serviceOff, unavailable }

/// One second of the demo farmer: walks toward [target] at [speed] m/s and stops on it. Brisker
/// than a real walk, so the way to a find across the field fits in a demo.
LatLng demoStep(LatLng from, LatLng? target, {double seconds = 1, double speed = 2.5}) {
  if (target == null) return from;
  final step = speed * seconds;
  final left = metresBetween(from, target);
  return left <= step ? target : offsetBy(from, step, bearingBetween(from, target));
}

/// The farmer's live position and the way the phone faces, for the field map. Runs only while
/// the map is on screen. Lens scans borrow the latest fix to pin themselves on the map.
///
/// In demo mode (on when built with `--dart-define=DEMO_FIELD=true`, or from the account
/// sheet) the farmer stands by the corner of their field instead of where the phone is, and
/// walks to a find when the map shows the way. The compass still turns the beam.
class LiveLocation extends ChangeNotifier {
  static const demoByDefault = bool.fromEnvironment('DEMO_FIELD');

  bool demo = demoByDefault;
  Position? fix;
  double? heading; // degrees from north: the compass, or the direction of travel without one
  LocationState state = LocationState.off;

  LatLng? demoAnchor; // where the demo farmer stands: just outside the field's first corner
  LatLng? _demoAt, _demoTarget;
  Timer? _demoTimer;
  StreamSubscription<Position>? _positions;
  StreamSubscription<CompassEvent>? _compass;
  bool _hasCompass = false;
  DateTime _headingNotifiedAt = DateTime(0);
  bool _disposed = false;

  LatLng? get point => fix == null ? null : LatLng(fix!.latitude, fix!.longitude);
  bool get fresh => fix != null && DateTime.now().difference(fix!.timestamp) < const Duration(minutes: 2);

  LocationSettings get _settings => defaultTargetPlatform == TargetPlatform.android && !kIsWeb
      ? AndroidSettings(accuracy: LocationAccuracy.best, distanceFilter: 0, intervalDuration: const Duration(seconds: 1))
      : const LocationSettings(accuracy: LocationAccuracy.best, distanceFilter: 0);

  Future<void> start() async {
    if (_positions != null || _demoTimer != null) return;
    _set(LocationState.starting);
    if (demo) return _startDemo();
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return _set(LocationState.serviceOff);
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return _set(LocationState.denied);
      _positions = Geolocator.getPositionStream(locationSettings: _settings).listen(_onFix, onError: (Object _) => _set(LocationState.unavailable));
      if (!kIsWeb) _compass = FlutterCompass.events?.listen(_onCompass, onError: (Object _) {});
    } catch (_) {
      _set(LocationState.unavailable);
    }
  }

  void stop() {
    _positions?.cancel();
    _compass?.cancel();
    _demoTimer?.cancel();
    _positions = null;
    _compass = null;
    _demoTimer = null;
    if (state != LocationState.live) state = LocationState.off;
  }

  /// Switches between the phone's GPS and the demo farmer, keeping location running if it was.
  void setDemo(bool on) {
    if (on == demo) return;
    final running = _positions != null || _demoTimer != null;
    stop();
    demo = on;
    fix = null;
    heading = null;
    _hasCompass = false;
    state = LocationState.off;
    if (running) start();
    _notify();
  }

  /// Puts the demo farmer by the field; they start again from there when it moves.
  void setDemoAnchor(LatLng anchor) {
    if (anchor == demoAnchor) return;
    demoAnchor = anchor;
    _demoAt = anchor;
    _demoTarget = null;
    if (_demoTimer != null) _demoTick();
  }

  /// In demo mode, walks the farmer to [target], or stops them where they are.
  void walkTo(LatLng? target) => _demoTarget = demo ? target : null;

  void _startDemo() {
    _demoAt ??= demoAnchor;
    if (!kIsWeb) _compass = FlutterCompass.events?.listen(_onCompass, onError: (Object _) {});
    _demoTimer = Timer.periodic(const Duration(seconds: 1), (_) => _demoTick());
    _demoTick();
  }

  void _demoTick() {
    final from = _demoAt;
    if (from == null) return;
    final next = demoStep(from, _demoTarget);
    final moving = next != from;
    if (moving && !_hasCompass) heading = bearingBetween(from, next);
    _demoAt = next;
    fix = Position(
      latitude: next.latitude,
      longitude: next.longitude,
      timestamp: DateTime.now(),
      accuracy: 4,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: heading ?? 0,
      headingAccuracy: 0,
      speed: moving ? 2.5 : 0,
      speedAccuracy: 0,
    );
    state = LocationState.live;
    _notify();
  }

  void _onFix(Position p) {
    fix = p;
    state = LocationState.live;
    // Without a compass, point the way the farmer is walking.
    if (!_hasCompass && p.speed > 0.7 && p.heading >= 0) heading = p.heading;
    _notify();
  }

  void _onCompass(CompassEvent e) {
    final h = e.heading;
    if (h == null) return;
    _hasCompass = true;
    final next = (h + 360) % 360;
    final turned = heading == null ? 360.0 : ((next - heading! + 540) % 360 - 180).abs();
    final now = DateTime.now();
    // The sensor fires many times a second; redraw for real turns, about ten times a second.
    if (turned < 2 || now.difference(_headingNotifiedAt) < const Duration(milliseconds: 100)) return;
    heading = next;
    _headingNotifiedAt = now;
    _notify();
  }

  /// A position to pin a Lens scan on the map: the live fix if recent, else a quick one-off fix
  /// when location is already allowed. Never asks for permission, never takes long.
  Future<Position?> positionForScan() async {
    if (demo) {
      final at = _demoAt ?? demoAnchor;
      if (at == null) return null;
      return Position(
          latitude: at.latitude, longitude: at.longitude, timestamp: DateTime.now(), accuracy: 4, altitude: 0, altitudeAccuracy: 0, heading: 0, headingAccuracy: 0, speed: 0, speedAccuracy: 0);
    }
    if (fresh) return fix;
    try {
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.whileInUse && permission != LocationPermission.always) return null;
      return await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 6)));
    } catch (_) {
      return null;
    }
  }

  void _set(LocationState next) {
    state = next;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../core/geo.dart';
import '../core/theme.dart';
import '../models/farm.dart';
import '../models/robot.dart';
import '../services/live_location.dart';
import '../state/assistant_controller.dart';
import '../state/farm_controller.dart';
import '../state/robot_controller.dart';
import '../widgets/common.dart';
import '../widgets/field_map.dart';
import 'home_shell.dart';
import 'scan_image.dart';

enum _Mode { browse, guide, edge }

const _sheetMin = 0.17;
const _sheetStart = 0.32;

/// The field from above: satellite imagery, the farmer's live position, the robot and its
/// route, and every find pinned where it was made, with outbreak zones where diseased finds
/// cluster. It can walk the farmer to a find, and mark the field's edge to work out its area.
class MapScreen extends StatefulWidget {
  const MapScreen({super.key, required this.active});
  final bool active; // the tab is on screen: location runs only then
  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final _map = MapController();
  final _sheet = DraggableScrollableController();
  double _zoom = 17.5;
  MapStyle _style = MapStyle.satellite;
  _Mode _mode = _Mode.browse;
  bool _ready = false;
  bool _follow = false;
  LatLng? _fittedTo; // the farm the camera last framed
  CropScan? _selected; // highlighted find, and where the guide leads
  final List<LatLng> _edge = []; // corners while marking the field's edge
  bool _walking = false; // adds a corner every few metres as the farmer walks the edge
  bool _savingEdge = false;
  late final LiveLocation _location = context.read<LiveLocation>();

  @override
  void initState() {
    super.initState();
    _location.addListener(_onLocation);
    if (widget.active) WidgetsBinding.instance.addPostFrameCallback((_) => _activate());
  }

  @override
  void didUpdateWidget(MapScreen old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _activate();
    if (!widget.active && old.active) _deactivate();
  }

  @override
  void dispose() {
    _location.removeListener(_onLocation);
    if (widget.active) _location.stop();
    _sheet.dispose();
    super.dispose();
  }

  void _activate() {
    if (!mounted) return;
    _location.start();
    final farm = context.read<FarmController>().farm;
    context.read<RobotController>().loadMap(near: farm == null ? null : LatLng(farm.latitude, farm.longitude));
  }

  /// Where the demo farmer stands: a few metres outside the field's first corner, or south of
  /// the field when no edge is marked.
  LatLng _demoSpot(FarmProfile farm) {
    final edge = farm.boundary;
    final centre = LatLng(farm.latitude, farm.longitude);
    if (edge.length < 3) return offsetBy(centre, radiusForAcres(farm.areaAcres ?? 1.5) + 6, 180);
    return offsetBy(edge.first, 6, bearingBetween(centroidOf(edge), edge.first));
  }

  void _deactivate() {
    _location.stop();
    _walking = false;
  }

  void _onLocation() {
    final me = _location.point;
    if (me == null || !mounted) return;
    if (_follow && _ready) _map.move(me, math.max(_map.camera.zoom, 18));
    if (_walking && (_edge.isEmpty || metresBetween(_edge.last, me) >= 4)) setState(() => _edge.add(me));
  }

  LatLng? _robotPoint(RobotController robot) {
    final live = robot.presence?.point;
    if (live != null) return live;
    final d = robot.dashboard;
    return d == null ? null : LatLng(d.latitude, d.longitude);
  }

  // --- camera ---------------------------------------------------------------
  void _fitTo(List<LatLng> points, {double maxZoom = 19}) {
    if (!_ready || points.isEmpty) return;
    setState(() => _follow = false);
    if (points.length == 1) {
      _map.move(points.first, math.min(maxZoom, 19));
      return;
    }
    _map.fitCamera(CameraFit.coordinates(coordinates: points, padding: const EdgeInsets.fromLTRB(48, 170, 48, 260), maxZoom: maxZoom));
  }

  void _fitField(FarmProfile? farm) {
    if (farm == null) return;
    final centre = LatLng(farm.latitude, farm.longitude);
    if (farm.boundary.length >= 3) return _fitTo(farm.boundary);
    final r = radiusForAcres(farm.areaAcres ?? 1.5);
    _fitTo([offsetBy(centre, r, 0), offsetBy(centre, r, 90), offsetBy(centre, r, 180), offsetBy(centre, r, 270)]);
  }

  void _toggleFollow() {
    final me = _location.point;
    if (me == null) {
      _location.start();
      return;
    }
    setState(() => _follow = !_follow);
    if (_follow) _map.move(me, math.max(_map.camera.zoom, 18));
  }

  // --- finds ----------------------------------------------------------------
  void _openFind(CropScan find) {
    setState(() => _selected = find);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: context.read<RobotController>()),
          ChangeNotifierProvider.value(value: _location),
        ],
        child: _FindSheet(find: find, onGuide: () => _startGuide(find), onAsk: () => _askAbout(find)),
      ),
    );
  }

  void _startGuide(CropScan find) {
    Navigator.pop(context);
    _location.start();
    setState(() {
      _selected = find;
      _mode = _Mode.guide;
    });
    _location.walkTo(find.point); // the demo farmer walks there
    final me = _location.point;
    _fitTo([find.point!, ?me]);
  }

  void _stopGuide() {
    _location.walkTo(null);
    setState(() => _mode = _Mode.browse);
  }

  Future<void> _askAbout(CropScan find) async {
    Navigator.pop(context);
    final when = timeAgo(find.createdAt);
    final who = find.fromLens ? 'I scanned' : 'AgriBot found';
    final question = find.status == 'healthy'
        ? 'My field map shows a healthy leaf $who $when. How do I keep the plants around it healthy?'
        : 'My field map shows ${find.label} that $who $when${find.severity != null ? ', about ${find.severity!.round()}% of the leaf affected' : ''}. What should I do there?';
    HomeShell.switchTab(context, HomeShell.askTab);
    await context.read<AssistantController>().send(question);
  }

  // --- field edge -------------------------------------------------------------
  void _startEdge() {
    _location.start();
    setState(() {
      _mode = _Mode.edge;
      _selected = null;
      _edge
        ..clear()
        ..addAll(context.read<FarmController>().farm?.boundary ?? const []);
    });
  }

  void _cancelEdge() => setState(() {
    _mode = _Mode.browse;
    _walking = false;
    _edge.clear();
  });

  Future<void> _saveEdge() async {
    if (_edge.length < 3) return;
    final farmState = context.read<FarmController>();
    final messenger = ScaffoldMessenger.of(context);
    final centre = centroidOf(_edge);
    final acres = (acresOf(_edge) * 100).round() / 100;
    setState(() => _savingEdge = true);
    try {
      final current = farmState.farm;
      await farmState.save(
        current == null
            ? FarmProfile(latitude: centre.latitude, longitude: centre.longitude, areaAcres: acres, boundary: List.of(_edge))
            : current.copyWith(latitude: centre.latitude, longitude: centre.longitude, areaAcres: acres, boundary: List.of(_edge)),
      );
      _cancelEdge();
      messenger.showSnackBar(SnackBar(content: Text('Field edge saved: ${acresText(acres)}. Spray doses now use this area.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not save the field edge: $e')));
    } finally {
      if (mounted) setState(() => _savingEdge = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final robot = context.watch<RobotController>();
    final farm = context.watch<FarmController>().farm;
    final live = context.watch<LiveLocation>();
    final pad = MediaQuery.paddingOf(context);
    final me = live.point;
    final robotPoint = _robotPoint(robot);
    // Only this field's finds: scans from other places (old tests, other farms) stay off it.
    final finds = farm == null ? robot.findings : [for (final f in robot.findings) if (metresBetween(f.point!, LatLng(farm.latitude, farm.longitude)) <= 2000) f];
    final hotspots = findHotspots([
      for (final f in finds)
        if (f.status == 'disease') (f.point!, f.label),
    ]);
    final centre = farm != null ? LatLng(farm.latitude, farm.longitude) : robotPoint ?? me ?? LatLng(DashboardData.sample().latitude, DashboardData.sample().longitude);
    final editing = _mode == _Mode.edge;
    final edge = editing ? _edge : farm?.boundary ?? const <LatLng>[];
    final guiding = _mode == _Mode.guide && _selected != null;

    // Frame the field once it is known, and again if it moves somewhere else.
    final farmAt = farm == null ? null : LatLng(farm.latitude, farm.longitude);
    if (_ready && farmAt != null && (_fittedTo == null || metresBetween(_fittedTo!, farmAt) > 200)) {
      _fittedTo = farmAt;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _fitField(farm);
        context.read<RobotController>().loadMap(near: farmAt);
      });
    }
    // A find another tab asked to show (the disease alert's "Map"): frame it and open it.
    if (widget.active && _ready && robot.mapFocus != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final find = context.read<RobotController>().takeMapFocus();
        if (!mounted || find?.point == null) return;
        _fitTo([find!.point!], maxZoom: 19.5);
        if (_mode == _Mode.edge) return; // keep the edge being marked; the camera alone shows the find
        if (_mode == _Mode.guide) _stopGuide();
        _openFind(find);
      });
    }
    if (farm != null && live.demo && live.demoAnchor != _demoSpot(farm)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _location.setDemoAnchor(_demoSpot(farm)));
    }

    return LayoutBuilder(
      builder: (context, box) {
        // The buttons and the imagery credit ride just above the sheet as it is dragged.
        double floatBottom() => editing ? 196 : (guiding ? 40 : (_sheet.isAttached ? _sheet.size : _sheetStart) * box.maxHeight + 12);
        bool sheetUp() => _mode == _Mode.browse && _sheet.isAttached && _sheet.size > 0.55;
        // Pins shrink as the map zooms out, so close finds do not pile up.
        final pin = _zoom >= 19 ? 30.0 : (_zoom >= 17.5 ? 24.0 : 16.0);
        return Stack(
          children: [
            Positioned.fill(
              child: FlutterMap(
                mapController: _map,
                options: MapOptions(
                  initialCenter: centre,
                  initialZoom: 17.5,
                  minZoom: 3,
                  maxZoom: 21,
                  backgroundColor: const Color(0xFF3B4A36),
                  interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                  onMapReady: () => setState(() => _ready = true),
                  onPositionChanged: (camera, hasGesture) {
                    if (hasGesture && _follow) setState(() => _follow = false);
                    if ((camera.zoom - _zoom).abs() >= 0.4) setState(() => _zoom = camera.zoom);
                  },
                  onTap: (_, point) {
                    if (editing) return setState(() => _edge.add(point));
                    if (_mode == _Mode.browse && _selected != null) setState(() => _selected = null);
                  },
                ),
                children: [
                  ...baseTileLayers(_style),
                  if (farm != null && !(editing && _edge.length < 3))
                    PolygonLayer(
                      polygons: [fieldPolygon(centre: LatLng(farm.latitude, farm.longitude), boundary: edge, areaAcres: farm.areaAcres, editing: editing)],
                    ),
                  if (editing && _edge.length >= 3 && farm == null)
                    PolygonLayer(
                      polygons: [fieldPolygon(centre: centroidOf(_edge), boundary: _edge, editing: true)],
                    ),
                  if (editing && _edge.length == 2)
                    PolylineLayer(
                      polylines: [
                        Polyline(
                          points: _edge,
                          color: Colors.white,
                          strokeWidth: 3,
                          pattern: StrokePattern.dashed(segments: const [10, 7]),
                        ),
                      ],
                    ),
                  CircleLayer(
                    circles: [
                      for (final h in hotspots)
                        CircleMarker(
                          point: h.centre,
                          radius: h.radius,
                          useRadiusInMeter: true,
                          color: AgriColors.necrosis.withValues(alpha: 0.28),
                          borderColor: const Color(0xFFFF8A65),
                          borderStrokeWidth: 2,
                        ),
                      if (me != null && live.fix != null)
                        CircleMarker(
                          point: me,
                          radius: live.fix!.accuracy,
                          useRadiusInMeter: true,
                          color: YouMarker.blue.withValues(alpha: 0.12),
                          borderColor: YouMarker.blue.withValues(alpha: 0.35),
                          borderStrokeWidth: 1,
                        ),
                    ],
                  ),
                  if (robot.track.length > 1)
                    PolylineLayer(
                      polylines: [
                        Polyline(points: [for (final t in robot.track) t.point], color: AgriColors.mintStrong.withValues(alpha: 0.9), strokeWidth: 3, borderColor: AgriColors.forest.withValues(alpha: 0.6), borderStrokeWidth: 1),
                      ],
                    ),
                  if (guiding && me != null)
                    PolylineLayer(
                      polylines: [
                        Polyline(
                          points: [me, _selected!.point!],
                          color: Colors.white,
                          strokeWidth: 4,
                          pattern: StrokePattern.dashed(segments: const [12, 9]),
                        ),
                      ],
                    ),
                  MarkerLayer(
                    markers: [
                      for (final f in finds)
                        Marker(
                          point: f.point!,
                          width: pin + 18,
                          height: pin + 18,
                          child: Semantics(
                            button: true,
                            label: '${f.label}, ${timeAgo(f.createdAt)}',
                            child: GestureDetector(
                              onTap: editing ? null : () => _openFind(f),
                              child: FindPin(scan: f, size: pin, selected: f.id == _selected?.id),
                            ),
                          ),
                        ),
                      if (editing)
                        for (final (i, p) in _edge.indexed)
                          Marker(
                            point: p,
                            width: 20,
                            height: 20,
                            child: Container(
                              decoration: BoxDecoration(
                                color: i == 0 ? AgriColors.chlorosis : Colors.white,
                                shape: BoxShape.circle,
                                border: Border.all(color: AgriColors.forest, width: 2.5),
                              ),
                            ),
                          ),
                      if (robotPoint != null)
                        Marker(
                          point: robotPoint,
                          width: 84,
                          height: 84,
                          child: RobotMarker(online: robot.online, heading: robot.online ? robot.presence?.heading : null),
                        ),
                      if (me != null)
                        Marker(
                          point: me,
                          width: 100,
                          height: 100,
                          child: IgnorePointer(child: YouMarker(heading: live.heading)),
                        ),
                    ],
                  ),
                  ListenableBuilder(
                    listenable: _sheet,
                    builder: (context, _) => Padding(
                      padding: EdgeInsets.only(bottom: floatBottom() - 6),
                      child: MapAttribution(style: _style, alignment: Alignment.bottomLeft),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              top: pad.top + 10,
              left: 12,
              right: 12,
              child: switch (_mode) {
                _Mode.guide when guiding => _GuideCard(target: _selected!, onStop: _stopGuide),
                _Mode.edge => _EdgeCard(corners: _edge, walking: _walking, onCancel: _cancelEdge),
                _ => _FieldCard(farm: farm, onFit: () => _fitField(farm)),
              },
            ),
            ListenableBuilder(
              listenable: _sheet,
              builder: (context, controls) => Positioned(
                right: 12,
                bottom: floatBottom(),
                child: IgnorePointer(
                  ignoring: sheetUp(),
                  child: AnimatedOpacity(opacity: sheetUp() ? 0 : 1, duration: const Duration(milliseconds: 150), child: controls),
                ),
              ),
              child: Column(
                children: [
                  RoundButton(
                    icon: _style == MapStyle.satellite ? Icons.map_outlined : Icons.satellite_alt_outlined,
                    tooltip: _style == MapStyle.satellite ? 'Street map' : 'Satellite view',
                    float: true,
                    onPressed: () => setState(() => _style = _style == MapStyle.satellite ? MapStyle.map : MapStyle.satellite),
                  ),
                  if (robotPoint != null) ...[
                    const SizedBox(height: 10),
                    RoundButton(icon: Icons.smart_toy_outlined, tooltip: 'Show the robot', float: true, onPressed: () => _fitTo([robotPoint])),
                  ],
                  const SizedBox(height: 10),
                  RoundButton(
                    icon: _follow ? Icons.my_location : (me == null ? Icons.location_searching : Icons.near_me_outlined),
                    tooltip: _follow ? 'Stop following me' : 'Show where I am',
                    dark: _follow,
                    float: true,
                    onPressed: _toggleFollow,
                  ),
                ],
              ),
            ),
            // Hidden rather than removed while guiding or marking the edge, so it keeps its
            // scroll position and a tap on one of its rows can finish cleanly.
            Positioned.fill(
              child: Offstage(
                offstage: _mode != _Mode.browse,
                child: DraggableScrollableSheet(
                  controller: _sheet,
                  initialChildSize: _sheetStart,
                  minChildSize: _sheetMin,
                  maxChildSize: 0.86,
                  builder: (context, scroll) => _FindsSheet(
                    scroll: scroll,
                    finds: finds,
                    hotspots: hotspots,
                    me: me,
                    location: live.state,
                    farm: farm,
                    robot: robot,
                    robotPoint: robotPoint,
                    onFind: (f) {
                      _fitTo([f.point!], maxZoom: 19.5);
                      _openFind(f);
                    },
                    onHotspot: (h) => _fitTo([offsetBy(h.centre, h.radius, 0), offsetBy(h.centre, h.radius, 180)], maxZoom: 20),
                    onRobot: robotPoint == null ? null : () => _fitTo([robotPoint]),
                    onEdge: _startEdge,
                    onRange: (days) => robot.loadMap(days: days),
                    onAllowLocation: _location.start,
                  ),
                ),
              ),
            ),
            if (editing)
              Positioned(
                left: 12,
                right: 12,
                bottom: 16,
                child: _EdgeBar(
                  corners: _edge.length,
                  canAddMine: me != null,
                  walking: _walking,
                  saving: _savingEdge,
                  onUndo: _edge.isEmpty ? null : () => setState(() => _edge.removeLast()),
                  onAddMine: me == null ? null : () => setState(() => _edge.add(me)),
                  onWalk: () => setState(() => _walking = !_walking),
                  onSave: _edge.length >= 3 ? _saveEdge : null,
                ),
              ),
          ],
        );
      },
    );
  }
}

// --- top cards --------------------------------------------------------------

class _TopCard extends StatelessWidget {
  const _TopCard({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
    decoration: BoxDecoration(color: AgriColors.surface, borderRadius: BorderRadius.circular(24), boxShadow: kFloatShadow),
    child: child,
  );
}

/// The field's name, its size, and where the farmer is relative to it.
class _FieldCard extends StatelessWidget {
  const _FieldCard({required this.farm, required this.onFit});
  final FarmProfile? farm;
  final VoidCallback onFit;

  @override
  Widget build(BuildContext context) {
    final live = context.watch<LiveLocation>();
    final f = farm;
    final me = live.point;
    String where;
    if (f == null) {
      where = 'Set your field on the Field tab, or mark its edge below.';
    } else if (me == null) {
      where = switch (live.state) {
        LocationState.denied => 'Allow location to see yourself on the map.',
        LocationState.serviceOff => 'Turn on location to see yourself on the map.',
        LocationState.unavailable => 'Your position is unavailable right now.',
        _ => 'Finding your position.',
      };
    } else {
      final field = LatLng(f.latitude, f.longitude);
      final marked = f.boundary.length >= 3;
      final inside = marked ? insidePolygon(me, f.boundary) : metresBetween(me, field) <= radiusForAcres(f.areaAcres ?? 1.5);
      final toEdge = marked ? metresToEdge(me, f.boundary) : metresBetween(me, field) - radiusForAcres(f.areaAcres ?? 1.5);
      where = inside
          ? 'You are in your field.'
          : toEdge <= 15
              ? 'You are at the edge of your field.'
              : 'Your field is ${distanceText(toEdge)} ${compassWord(bearingBetween(me, field))} of you.';
    }
    final size = f?.boundary.length != null && f!.boundary.length >= 3 ? acresText(acresOf(f.boundary)) : (f?.areaAcres != null ? acresText(f!.areaAcres!) : null);
    return _TopCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(f?.name ?? 'Your field', style: AgriText.section.copyWith(fontSize: 22), maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(size == null ? where : '$size. $where', style: AgriText.small.copyWith(color: AgriColors.text)),
              ],
            ),
          ),
          if (f != null)
            IconButton(
              onPressed: onFit,
              tooltip: 'Show the whole field',
              icon: const Icon(Icons.crop_free, color: AgriColors.forest),
            ),
        ],
      ),
    );
  }
}

/// Walks the farmer to a find: how far, which way, and an arrow that turns with the phone.
class _GuideCard extends StatelessWidget {
  const _GuideCard({required this.target, required this.onStop});
  final CropScan target;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final live = context.watch<LiveLocation>();
    final me = live.point;
    final colour = target.status == 'healthy' ? AgriColors.leaf : diseaseColor(target.label);
    if (me == null) {
      return _TopCard(
        child: Row(
          children: [
            const Expanded(child: Text('Finding your position to show the way.', style: AgriText.cardTitle)),
            IconButton(onPressed: onStop, tooltip: 'Stop', icon: const Icon(Icons.close)),
          ],
        ),
      );
    }
    final metres = metresBetween(me, target.point!);
    final bearing = bearingBetween(me, target.point!);
    final arrived = metres <= math.max(5, (live.fix?.accuracy ?? 0) * 0.8);
    // With a compass the arrow points the way to walk from where the phone faces; without
    // one it points on the map, which is north up.
    final arrow = (bearing - (live.heading ?? 0)) * math.pi / 180;
    return _TopCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(color: arrived ? AgriColors.leafTint : colour.withValues(alpha: 0.16), shape: BoxShape.circle),
                child: arrived
                    ? const Icon(Icons.check, color: AgriColors.leafInk, size: 30)
                    : Transform.rotate(
                        angle: arrow,
                        child: Icon(Icons.navigation, color: colour, size: 32),
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(arrived ? 'You are there' : distanceText(metres), style: AgriText.display.copyWith(fontSize: 32)),
                    Text(
                      arrived
                          ? 'The ${target.label.toLowerCase()} find is right here.'
                          : '${compassWord(bearing)[0].toUpperCase()}${compassWord(bearing).substring(1)} to the ${target.label.toLowerCase()} find',
                      style: AgriText.small.copyWith(color: AgriColors.text),
                    ),
                  ],
                ),
              ),
              IconButton(onPressed: onStop, tooltip: 'Stop showing the way', icon: const Icon(Icons.close)),
            ],
          ),
          if (arrived) ...[
            const SizedBox(height: 12),
            PrimaryButton(label: 'Scan this plant again', icon: Icons.center_focus_strong, height: 48, onPressed: () => HomeShell.switchTab(context, HomeShell.lensTab)),
          ],
        ],
      ),
    );
  }
}

class _EdgeCard extends StatelessWidget {
  const _EdgeCard({required this.corners, required this.walking, required this.onCancel});
  final List<LatLng> corners;
  final bool walking;
  final VoidCallback onCancel;
  @override
  Widget build(BuildContext context) {
    final status = corners.length < 3 ? '${corners.length} of at least 3 corners.' : '${acresText(acresOf(corners))} inside ${corners.length} corners.';
    return _TopCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Mark your field’s edge', style: AgriText.section.copyWith(fontSize: 22)),
                const SizedBox(height: 4),
                Text(
                  walking ? 'Walk along the edge. A corner is added every few steps.' : 'Tap each corner on the map, or stand at a corner and add your spot.',
                  style: AgriText.small.copyWith(color: AgriColors.text),
                ),
                const SizedBox(height: 4),
                Text(status, style: AgriText.label.copyWith(color: AgriColors.leafInk)),
              ],
            ),
          ),
          IconButton(onPressed: onCancel, tooltip: 'Cancel', icon: const Icon(Icons.close)),
        ],
      ),
    );
  }
}

class _EdgeBar extends StatelessWidget {
  const _EdgeBar({required this.corners, required this.canAddMine, required this.walking, required this.saving, this.onUndo, this.onAddMine, required this.onWalk, this.onSave});
  final int corners;
  final bool canAddMine, walking, saving;
  final VoidCallback? onUndo, onAddMine, onSave;
  final VoidCallback onWalk;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: AgriColors.surface, borderRadius: BorderRadius.circular(24), boxShadow: kFloatShadow),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: _BarButton(icon: Icons.undo, label: 'Undo', onPressed: onUndo),
            ),
            Expanded(
              child: _BarButton(icon: Icons.add_location_alt_outlined, label: 'Add my spot', onPressed: onAddMine),
            ),
            Expanded(
              child: _BarButton(icon: Icons.directions_walk, label: walking ? 'Stop walking' : 'Walk the edge', onPressed: canAddMine ? onWalk : null, on: walking),
            ),
          ],
        ),
        const SizedBox(height: 8),
        PrimaryButton(label: 'Save field edge', icon: Icons.check, height: 50, loading: saving, onPressed: onSave),
      ],
    ),
  );
}

class _BarButton extends StatelessWidget {
  const _BarButton({required this.icon, required this.label, this.onPressed, this.on = false});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool on;
  @override
  Widget build(BuildContext context) {
    final colour = onPressed == null ? AgriColors.textFaint : (on ? AgriColors.leafInk : AgriColors.forest);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(color: on ? AgriColors.leafTint : null, borderRadius: BorderRadius.circular(16)),
        child: Column(
          children: [
            Icon(icon, color: colour),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: colour),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

String shortName(String disease) => switch (disease) {
  'Yellow Leaf Curl Virus' => 'leaf curl',
  _ => disease.toLowerCase(),
};

// --- the sheet of finds -------------------------------------------------------

class _FindsSheet extends StatelessWidget {
  const _FindsSheet({
    required this.scroll,
    required this.finds,
    required this.hotspots,
    required this.me,
    required this.location,
    required this.farm,
    required this.robot,
    required this.robotPoint,
    required this.onFind,
    required this.onHotspot,
    required this.onRobot,
    required this.onEdge,
    required this.onRange,
    required this.onAllowLocation,
  });
  final ScrollController scroll;
  final List<CropScan> finds;
  final List<Hotspot> hotspots;
  final LatLng? me;
  final LocationState location;
  final FarmProfile? farm;
  final RobotController robot;
  final LatLng? robotPoint;
  final ValueChanged<CropScan> onFind;
  final ValueChanged<Hotspot> onHotspot;
  final VoidCallback? onRobot;
  final VoidCallback onEdge;
  final ValueChanged<int> onRange;
  final VoidCallback onAllowLocation;

  @override
  Widget build(BuildContext context) {
    final diseased = finds.where((f) => f.status == 'disease').toList();
    final counts = <String, int>{};
    for (final f in finds) {
      final key = f.status == 'healthy' ? 'Healthy' : f.label;
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final sorted = [...finds]..sort((a, b) => me != null ? metresBetween(me!, a.point!).compareTo(metresBetween(me!, b.point!)) : (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
    final range = robot.findingDays;
    final marked = (farm?.boundary.length ?? 0) >= 3;

    return Container(
      decoration: const BoxDecoration(
        color: AgriColors.background,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: kFloatShadow,
      ),
      child: ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
        children: [
          Center(
            child: Container(
              width: 40,
              height: 5,
              decoration: BoxDecoration(color: AgriColors.border, borderRadius: BorderRadius.circular(9)),
            ),
          ),
          const SizedBox(height: 14),
          Text(finds.isEmpty ? 'No finds yet' : '${finds.length} finds on the map', style: AgriText.section),
          const SizedBox(height: 4),
          Text(
            finds.isEmpty
                ? 'Each leaf you scan with Lens out in the field, and each one AgriBot scans on its route, is pinned here where it was taken.'
                : '${diseased.length} with disease and ${finds.length - diseased.length} healthy. Tap a pin for the photo and the way there.',
            style: AgriText.body,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (days, label) in const [(7, 'Last 7 days'), (30, 'Last 30 days'), (0, 'All time')])
                ChoiceChip(
                  label: Text(label),
                  selected: range == days,
                  onSelected: (_) => onRange(days),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  selectedColor: AgriColors.forest,
                  labelStyle: TextStyle(fontWeight: FontWeight.w600, color: range == days ? AgriColors.textOnDark : AgriColors.text),
                  side: BorderSide.none,
                  backgroundColor: AgriColors.surface,
                  shape: const StadiumBorder(),
                ),
            ],
          ),
          if (counts.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in counts.entries)
                  Container(
                    padding: const EdgeInsets.fromLTRB(8, 5, 12, 5),
                    decoration: BoxDecoration(color: AgriColors.surface, borderRadius: BorderRadius.circular(99)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(color: e.key == 'Healthy' ? AgriColors.leaf : diseaseColor(e.key), shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 6),
                        Text('${e.value} ${e.key}', style: AgriText.label),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          for (final h in hotspots) ...[
            const SizedBox(height: 12),
            _SheetRow(
              tint: AgriColors.necrosisTint,
              leading: const IconCircle(Icons.coronavirus_outlined, background: AgriColors.necrosis, size: 42),
              title: 'Possible outbreak: ${h.count} ${shortName(h.disease)} finds',
              detail:
                  'All within ${h.radius.round()} m${me != null ? ', ${distanceText(metresBetween(me!, h.centre))} ${compassWord(bearingBetween(me!, h.centre))} of you' : ''}. Check the plants around them.',
              onTap: () => onHotspot(h),
            ),
          ],
          if (robotPoint != null) ...[
            const SizedBox(height: 12),
            _SheetRow(
              leading: const IconCircle(Icons.smart_toy, size: 42, color: AgriColors.mint),
              title: robot.online ? (robot.presence?.simulatedRoute == true ? 'AgriBot, on its demo route' : 'AgriBot, online') : 'AgriBot, offline',
              detail: [
                if (robot.online && robot.presence?.simulatedRoute == true) 'The route is simulated until the rover has GPS.',
                if (!robot.online) 'Last seen ${timeAgo(robot.presence?.lastSeenAt ?? robot.dashboard?.lastUpdated)}.',
                if (me != null) '${distanceText(metresBetween(me!, robotPoint!))} ${compassWord(bearingBetween(me!, robotPoint!))} of you.',
              ].join(' '),
              onTap: onRobot,
            ),
          ],
          const SizedBox(height: 12),
          _SheetRow(
            leading: const IconCircle(Icons.crop_square, size: 42, background: AgriColors.leafTint, color: AgriColors.leafInk),
            title: marked ? 'Field edge marked' : 'Mark your field’s edge',
            detail: marked ? '${acresText(acresOf(farm!.boundary))}, worked out from the edge. Tap to redraw it.' : 'Tap its corners or walk around it. AgriBot works out the area for spray doses.',
            onTap: onEdge,
          ),
          if (me == null && (location == LocationState.denied || location == LocationState.serviceOff || location == LocationState.off)) ...[
            const SizedBox(height: 12),
            _SheetRow(
              leading: const IconCircle(Icons.location_off_outlined, size: 42, background: AgriColors.surfaceMuted, color: AgriColors.forest),
              title: location == LocationState.serviceOff ? 'Location is off' : 'See yourself on the map',
              detail: location == LocationState.serviceOff ? 'Turn on location in the phone’s settings.' : 'Allow location so the map can show where you are and lead you to a find.',
              onTap: onAllowLocation,
            ),
          ],
          if (sorted.isNotEmpty) ...[
            const SizedBox(height: 22),
            Text(me != null ? 'Nearest first' : 'Newest first', style: AgriText.label.copyWith(color: AgriColors.textMuted)),
            const SizedBox(height: 8),
            for (final f in sorted)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _SheetRow(
                  leading: SizedBox(width: 42, child: FindPin(scan: f, size: 32)),
                  title: f.status == 'healthy' ? 'Healthy leaf' : f.label,
                  detail: [
                    '${f.fromLens ? 'Your scan' : 'AgriBot'} ${timeAgo(f.createdAt)}.',
                    if (me != null) '${distanceText(metresBetween(me!, f.point!))} ${compassWord(bearingBetween(me!, f.point!))}.',
                  ].join(' '),
                  onTap: () => onFind(f),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _SheetRow extends StatelessWidget {
  const _SheetRow({required this.leading, required this.title, required this.detail, this.onTap, this.tint = AgriColors.surface});
  final Widget leading;
  final String title, detail;
  final VoidCallback? onTap;
  final Color tint;
  @override
  Widget build(BuildContext context) => Material(
    color: tint,
    borderRadius: BorderRadius.circular(20),
    child: InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AgriText.cardTitle),
                  if (detail.isNotEmpty) Text(detail, style: AgriText.small),
                ],
              ),
            ),
            if (onTap != null) const Icon(Icons.chevron_right, color: AgriColors.textMuted),
          ],
        ),
      ),
    ),
  );
}

// --- one find -----------------------------------------------------------------

class _FindSheet extends StatefulWidget {
  const _FindSheet({required this.find, required this.onGuide, required this.onAsk});
  final CropScan find;
  final VoidCallback onGuide, onAsk;
  @override
  State<_FindSheet> createState() => _FindSheetState();
}

class _FindSheetState extends State<_FindSheet> {
  late final Future<CropScan> _full = context.read<RobotController>().scanById(widget.find.id);

  @override
  Widget build(BuildContext context) {
    final f = widget.find;
    final me = context.watch<LiveLocation>().point;
    final healthy = f.status == 'healthy';
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: AspectRatio(
                aspectRatio: 4 / 3,
                child: FutureBuilder<CropScan>(
                  future: _full,
                  builder: (context, snap) => snap.hasData
                      ? ScanImage(scan: snap.data)
                      : Container(
                          color: AgriColors.mint,
                          child: Center(
                            child: snap.hasError ? const Icon(Icons.image_not_supported_outlined, color: AgriColors.primary) : const CircularProgressIndicator(color: AgriColors.primary),
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(child: Text(healthy ? 'Healthy leaf' : f.label, style: AgriText.section)),
                StatusPill(healthy ? 'Healthy' : 'Disease', tone: healthy ? PillTone.good : PillTone.bad),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              [
                '${f.fromLens ? 'You scanned it with Lens' : 'AgriBot found it on its route'} ${timeAgo(f.createdAt)}, ${percent(f.confidence)} sure.',
                if (f.severity != null) 'About ${f.severity!.round()}% of the leaf affected.',
                if (me != null) 'It is ${distanceText(metresBetween(me, f.point!))} ${compassWord(bearingBetween(me, f.point!))} of you.',
              ].join(' '),
              style: AgriText.text,
            ),
            const SizedBox(height: 18),
            PrimaryButton(label: 'Show the way', icon: Icons.directions_walk, onPressed: widget.onGuide),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: OutlinedButton.icon(
                onPressed: widget.onAsk,
                icon: const Icon(Icons.forum_outlined),
                label: Text(healthy ? 'Ask how to keep it healthy' : 'Ask AgriBot what to do'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AgriColors.forest,
                  side: const BorderSide(color: AgriColors.border, width: 1.5),
                  shape: const StadiumBorder(),
                  textStyle: const TextStyle(fontFamily: 'Anek', fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

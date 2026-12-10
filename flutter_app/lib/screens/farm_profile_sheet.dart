import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../core/geo.dart';
import '../core/theme.dart';
import '../models/farm.dart';
import '../models/robot.dart';
import '../state/farm_controller.dart';
import '../state/robot_controller.dart';
import '../widgets/common.dart';
import '../widgets/field_map.dart';

/// Lets the farmer set the field's location (map or GPS), size and planting date.
Future<void> showFarmProfileSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AgriColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(34))),
      builder: (_) => const _FarmProfileSheet(),
    );

class _FarmProfileSheet extends StatefulWidget {
  const _FarmProfileSheet();
  @override
  State<_FarmProfileSheet> createState() => _FarmProfileSheetState();
}

class _FarmProfileSheetState extends State<_FarmProfileSheet> {
  final _map = MapController();
  late final TextEditingController _name;
  late final TextEditingController _acres;
  late LatLng _point;
  DateTime? _plantedAt;
  bool _saving = false;
  bool _locating = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    final farm = context.read<FarmController>().farm;
    final robot = context.read<RobotController>().dashboard ?? DashboardData.sample();
    _name = TextEditingController(text: farm?.name ?? '');
    _acres = TextEditingController(text: farm?.areaAcres?.toString() ?? '');
    _point = LatLng(farm?.latitude ?? robot.latitude, farm?.longitude ?? robot.longitude);
    _plantedAt = farm?.plantedAt;
  }

  @override
  void dispose() {
    _name.dispose();
    _acres.dispose();
    super.dispose();
  }

  Future<void> _useMyLocation() async {
    setState(() {
      _locating = true;
      _error = '';
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) throw Exception('Turn on location to use your current position.');
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) throw Exception('Location permission was denied. Tap the map instead.');
      final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 15)));
      _point = LatLng(pos.latitude, pos.longitude);
      _map.move(_point, 15);
    } catch (e) {
      _error = e.toString().replaceFirst(RegExp(r'^\w*Exception: '), '');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(context: context, initialDate: _plantedAt ?? now.subtract(const Duration(days: 30)), firstDate: DateTime(now.year - 2), lastDate: now);
    if (picked != null) setState(() => _plantedAt = picked);
  }

  Future<void> _save() async {
    final acresText = _acres.text.trim().replaceAll(',', '.');
    final acres = acresText.isEmpty ? null : double.tryParse(acresText);
    if (acresText.isNotEmpty && (acres == null || acres <= 0)) return setState(() => _error = 'Enter the field size in acres, for example 2.5');
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      final farm = context.read<FarmController>();
      // A field edge marked on the map stays, unless the field was moved somewhere else.
      final edge = farm.farm?.boundary ?? const <LatLng>[];
      final keepEdge = edge.length >= 3 && metresBetween(centroidOf(edge), _point) < 500;
      await farm.save(FarmProfile(
        name: _name.text.trim(),
        latitude: _point.latitude,
        longitude: _point.longitude,
        areaAcres: acres,
        plantedAt: _plantedAt,
        boundary: keepEdge ? edge : const [],
      ));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.92,
        maxChildSize: 0.95,
        builder: (context, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 10, 20, 28), children: [
          Center(child: Container(width: 44, height: 5, decoration: BoxDecoration(color: AgriColors.border, borderRadius: BorderRadius.circular(3)))),
          const SizedBox(height: 14),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Your field', style: AgriText.title),
                SizedBox(height: 4),
                Text('Used for the disease forecast and to scale spray doses to your field.', style: AgriText.body),
              ]),
            ),
            IconButton.filledTonal(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), tooltip: 'Close'),
          ]),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: SizedBox(
              height: 220,
              child: FlutterMap(
                mapController: _map,
                options: MapOptions(
                  initialCenter: _point,
                  initialZoom: 16,
                  backgroundColor: const Color(0xFF3B4A36),
                  interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                  onTap: (_, latLng) => setState(() => _point = latLng),
                ),
                children: [
                  ...baseTileLayers(MapStyle.satellite),
                  MarkerLayer(markers: [
                    Marker(
                      point: _point,
                      width: 44,
                      height: 44,
                      alignment: Alignment.topCenter,
                      child: const Icon(Icons.location_on, color: Colors.white, size: 44, shadows: [Shadow(color: Color(0x88000000), blurRadius: 6)]),
                    ),
                  ]),
                  const MapAttribution(),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            const Expanded(child: Text('Tap the map to move the pin.', style: AgriText.small)),
            TextButton.icon(
              onPressed: _locating ? null : _useMyLocation,
              icon: _locating ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.my_location, size: 18),
              label: const Text('Use my location', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ]),
          AgriTextField(label: 'Field name (optional)', controller: _name, hint: 'e.g. North tomato plot', textCapitalization: TextCapitalization.sentences),
          AgriTextField(label: 'Field size in acres', controller: _acres, hint: 'e.g. 2.5', keyboardType: const TextInputType.numberWithOptions(decimal: true)),
          const SizedBox(height: 14),
          AgriCard(
            padding: const EdgeInsets.all(14),
            onTap: _pickDate,
            color: AgriColors.surfaceMuted,
            child: Row(children: [
              const Icon(Icons.event, color: AgriColors.forest),
              const SizedBox(width: 12),
              Expanded(child: Text(_plantedAt == null ? 'Planting date (optional)' : 'Planted on ${DateFormat.yMMMd().format(_plantedAt!)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
              const Icon(Icons.chevron_right, color: AgriColors.textMuted),
            ]),
          ),
          if (_error.isNotEmpty) ErrorBanner(_error),
          const SizedBox(height: 18),
          PrimaryButton(icon: Icons.check, label: 'Save field', loading: _saving, onPressed: _save),
        ]),
      ),
    );
  }
}

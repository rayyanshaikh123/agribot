import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../services/leaf_analyzer.dart';
import '../state/assistant_controller.dart';
import '../state/robot_controller.dart';
import '../widgets/common.dart';
import 'home_shell.dart';
import 'leaf_result_sheet.dart';

/// What the model can find, with the sign a farmer would see.
const _kLensClasses = [
  ('Healthy', 'Even green leaves with no spots'),
  ('Early Blight', 'Brown spots with target-like rings'),
  ('Late Blight', 'Fast-spreading, water-soaked patches'),
  ('Bacterial Spot', 'Small dark spots with a yellow halo'),
  ('Yellow Leaf Curl Virus', 'Leaves curl upward and turn yellow'),
];

/// AgriBot Lens: live leaf-disease detection in the phone camera, or photo scans on the web.
class LensScreen extends StatefulWidget {
  const LensScreen({super.key, required this.active});

  /// The camera only runs while the Lens tab is showing.
  final bool active;

  @override
  State<LensScreen> createState() => _LensScreenState();
}

class _LensScreenState extends State<LensScreen> {
  final _camera = YOLOViewController();
  final _picker = ImagePicker();
  bool _busy = false;
  bool _torch = false;
  bool? _cameraAllowed;
  bool? _modelBundled;
  ({String label, double confidence})? _live;
  DateTime _liveAt = DateTime(0);

  @override
  void initState() {
    super.initState();
    if (widget.active) _ensureCamera();
  }

  @override
  void didUpdateWidget(LensScreen old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _ensureCamera();
    if (!widget.active) _live = null;
  }

  Future<void> _ensureCamera() async {
    if (!lensOnDevice || _cameraAllowed == true) return;
    bool modelBundled;
    try {
      modelBundled = await lensModelBundled();
    } catch (_) {
      modelBundled = false;
    }
    if (!mounted) return;
    setState(() => _modelBundled = modelBundled);
    if (!modelBundled) return;
    final status = await Permission.camera.request();
    if (mounted) setState(() => _cameraAllowed = status.isGranted);
  }

  void _onResults(List<YOLOResult> results) {
    final now = DateTime.now();
    if (now.difference(_liveAt).inMilliseconds < 250) return; // a few label updates per second is plenty
    _liveAt = now;
    YOLOResult? top;
    for (final r in results) {
      if (top == null || r.confidence > top.confidence) top = r;
    }
    final next = top == null ? null : (label: top.className, confidence: top.confidence);
    if (next?.label != _live?.label || ((next?.confidence ?? 0) - (_live?.confidence ?? 0)).abs() > 0.03) {
      if (mounted) setState(() => _live = next);
    }
  }

  Future<void> _scan(Future<Uint8List?> Function() source) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final photo = await source();
      if (photo == null || !mounted) return;
      final analysis = await context.read<LeafAnalyzer>().analyze(photo);
      if (!mounted) return;
      await showLeafResult(context, analysis, onAsk: () {
        context.read<AssistantController>().attachScan(analysis);
        HomeShell.switchTab(context, HomeShell.askTab);
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst(RegExp(r'^\w*Exception: '), ''))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Uint8List?> _pick(ImageSource source) async {
    final file = await _picker.pickImage(source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 92);
    return file?.readAsBytes();
  }

  @override
  Widget build(BuildContext context) => lensOnDevice ? _liveView(context) : _photoView(context);

  // ---------------------------------------------------------------- phone: live camera
  Widget _liveView(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final live = _live;
    if (_modelBundled == false) {
      return const SafeArea(child: Center(child: Padding(
        padding: EdgeInsets.all(24),
        child: Text('The disease model is not included in this app build. Ask the app provider to add it.', textAlign: TextAlign.center),
      )));
    }
    return ColoredBox(
      color: Colors.black,
      child: Stack(fit: StackFit.expand, children: [
        if (widget.active && _cameraAllowed == true)
          YOLOView(modelPath: lensModelPath, task: YOLOTask.detect, controller: _camera, confidenceThreshold: kLensConfidence, onResult: _onResults)
        else if (_cameraAllowed == false)
          _CameraDenied(onRetry: () => openAppSettings()),
        Positioned(
          top: top + 12,
          left: 16,
          right: 16,
          child: Row(children: [
            const _Scrim(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text('AgriBot Lens', style: TextStyle(fontFamily: 'AnekCondensed', color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700, height: 1.1)),
                Text('Runs on your phone, no internet needed', style: TextStyle(color: Color(0xDDFFFFFF), fontSize: 12.5)),
              ]),
            ),
            const Spacer(),
            _ScrimButton(
              icon: _torch ? Icons.flash_on : Icons.flash_off,
              tooltip: _torch ? 'Turn off the torch' : 'Turn on the torch',
              onTap: () async {
                await _camera.toggleTorch();
                setState(() => _torch = !_torch);
              },
            ),
          ]),
        ),
        Positioned(
          top: top + 84,
          left: 0,
          right: 0,
          child: Center(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: live == null
                  ? const _Scrim(key: ValueKey('hint'), child: Text('Point at one tomato leaf', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)))
                  : _Scrim(
                      key: ValueKey(live.label),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Container(width: 10, height: 10, decoration: BoxDecoration(color: diseaseColor(live.label), shape: BoxShape.circle)),
                        const SizedBox(width: 8),
                        Text('${live.label}, ${percent(live.confidence)}', style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                      ]),
                    ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 28,
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            _ScrimButton(icon: Icons.photo_library_outlined, tooltip: 'Scan a photo from the gallery', onTap: () => _scan(() => _pick(ImageSource.gallery))),
            _Shutter(busy: _busy, onTap: () => _scan(_camera.captureFrame)),
            _ScrimButton(icon: Icons.cameraswitch_outlined, tooltip: 'Switch camera', onTap: _camera.switchCamera),
          ]),
        ),
        if (_busy)
          const ColoredBox(
            color: Color(0x66000000),
            child: Center(child: _Scrim(child: Text('Checking the leaf…', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)))),
          ),
      ]),
    );
  }

  // ---------------------------------------------------------------- web / desktop: photo scans
  Widget _photoView(BuildContext context) {
    final lensScans = context.watch<RobotController>().scans.where((s) => s.fromLens).take(5).toList();
    return SafeArea(
      bottom: false,
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 32), children: [
        const Text('Lens', style: AgriText.title),
        const SizedBox(height: 4),
        const Text('Check a tomato leaf for disease from a photo.', style: AgriText.body),
        const SizedBox(height: 18),
        ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: Container(
            height: 250,
            color: AgriColors.forestDeep,
            child: CustomPaint(
              painter: _ViewfinderPainter(),
              child: Center(
                child: _busy
                    ? const Column(mainAxisSize: MainAxisSize.min, children: [
                        SizedBox(width: 34, height: 34, child: CircularProgressIndicator(color: AgriColors.mint, strokeWidth: 3)),
                        SizedBox(height: 14),
                        Text('Checking the leaf…', style: TextStyle(color: AgriColors.textOnDark, fontSize: 16, fontWeight: FontWeight.w600)),
                      ])
                    : const Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.eco_outlined, size: 54, color: AgriColors.mintStrong),
                        SizedBox(height: 12),
                        Text('One leaf, in daylight,\nfilling the frame', textAlign: TextAlign.center, style: TextStyle(color: AgriColors.textOnDark, fontSize: 17, height: 1.35, fontWeight: FontWeight.w600)),
                      ]),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: PrimaryButton(icon: Icons.photo_camera_outlined, label: 'Take a photo', loading: _busy, onPressed: () => _scan(() => _pick(ImageSource.camera)))),
          const SizedBox(width: 10),
          Expanded(child: PrimaryButton(light: true, icon: Icons.photo_library_outlined, label: 'Pick a photo', onPressed: _busy ? null : () => _scan(() => _pick(ImageSource.gallery)))),
        ]),
        const SizedBox(height: 10),
        const Text('In the phone app, Lens works live in the camera, without internet.', style: AgriText.small),
        const SizedBox(height: 30),
        const SectionHeader('What Lens looks for'),
        AgriCard(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 6),
          child: Column(children: [
            for (final (name, sign) in _kLensClasses)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 11),
                child: Row(children: [
                  Container(width: 12, height: 12, margin: const EdgeInsets.only(right: 14), decoration: BoxDecoration(color: diseaseColor(name), borderRadius: BorderRadius.circular(3))),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(name, style: AgriText.text.copyWith(fontWeight: FontWeight.w600)),
                      Text(sign, style: AgriText.body),
                    ]),
                  ),
                ]),
              ),
          ]),
        ),
        if (lensScans.isNotEmpty) ...[
          const SizedBox(height: 30),
          const SectionHeader('Your recent scans'),
          AgriCard(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 4),
            child: Column(children: [
              for (final s in lensScans)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(children: [
                    Container(width: 12, height: 12, margin: const EdgeInsets.only(right: 14), decoration: BoxDecoration(color: diseaseColor(s.label), borderRadius: BorderRadius.circular(3))),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(s.status == 'none' ? 'No leaf found' : s.label, style: AgriText.text.copyWith(fontWeight: FontWeight.w600)),
                        if (s.severity != null) Text('${s.severity!.round()}% of the leaf affected', style: AgriText.body),
                      ]),
                    ),
                    Text(timeAgo(s.createdAt), style: AgriText.small),
                  ]),
                ),
            ]),
          ),
        ],
      ]),
    );
  }
}

/// Mint corner brackets, like a camera viewfinder.
class _ViewfinderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AgriColors.mintStrong
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    const inset = 28.0;
    const arm = 34.0;
    final r = Rect.fromLTRB(inset, inset, size.width - inset, size.height - inset);
    for (final (corner, dx, dy) in [(r.topLeft, 1.0, 1.0), (r.topRight, -1.0, 1.0), (r.bottomLeft, 1.0, -1.0), (r.bottomRight, -1.0, -1.0)]) {
      canvas.drawLine(corner, corner.translate(arm * dx, 0), paint);
      canvas.drawLine(corner, corner.translate(0, arm * dy), paint);
    }
  }

  @override
  bool shouldRepaint(_ViewfinderPainter oldDelegate) => false;
}

/// A dark scrim behind text on the camera image, so it stays readable on any scene.
class _Scrim extends StatelessWidget {
  const _Scrim({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: const Color(0xB30C2A1D), borderRadius: BorderRadius.circular(18)),
        child: child,
      );
}

class _ScrimButton extends StatelessWidget {
  const _ScrimButton({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Material(
          color: const Color(0xB30C2A1D),
          shape: const CircleBorder(),
          child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: SizedBox(width: 54, height: 54, child: Icon(icon, color: Colors.white))),
        ),
      );
}

class _Shutter extends StatelessWidget {
  const _Shutter({required this.busy, required this.onTap});
  final bool busy;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Check this leaf',
        child: GestureDetector(
          onTap: busy ? null : onTap,
          child: Container(
            width: 80,
            height: 80,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 4)),
            child: Container(
              decoration: const BoxDecoration(color: AgriColors.mint, shape: BoxShape.circle),
              child: busy ? const Padding(padding: EdgeInsets.all(21), child: CircularProgressIndicator(strokeWidth: 3, color: AgriColors.forest)) : const Icon(Icons.eco, color: AgriColors.forest, size: 30),
            ),
          ),
        ),
      );
}

class _CameraDenied extends StatelessWidget {
  const _CameraDenied({required this.onRetry});
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.no_photography_outlined, color: Colors.white, size: 48),
            const SizedBox(height: 12),
            const Text('Lens needs the camera to check leaves.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, style: FilledButton.styleFrom(backgroundColor: AgriColors.mint, foregroundColor: AgriColors.forest), child: const Text('Open settings')),
          ]),
        ),
      );
}

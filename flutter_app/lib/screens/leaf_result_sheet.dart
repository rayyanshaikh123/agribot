import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/crop_advice.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/leaf.dart';
import '../services/api_client.dart';
import '../services/leaf_analyzer.dart';
import '../services/live_location.dart';
import '../state/robot_controller.dart';
import '../widgets/common.dart';

/// Shows a Lens result and saves it to the farmer's scan history.
Future<void> showLeafResult(BuildContext context, LeafAnalysis analysis, {required VoidCallback onAsk}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => _LeafResultSheet(analysis: analysis, onAsk: onAsk),
    );

class _LeafResultSheet extends StatefulWidget {
  const _LeafResultSheet({required this.analysis, required this.onAsk});
  final LeafAnalysis analysis;
  final VoidCallback onAsk;
  @override
  State<_LeafResultSheet> createState() => _LeafResultSheetState();
}

class _LeafResultSheetState extends State<_LeafResultSheet> {
  String _saveState = 'saving'; // saving | saved | failed

  @override
  void initState() {
    super.initState();
    _save();
  }

  Future<void> _save() async {
    final robot = context.read<RobotController>();
    final analyzer = context.read<LeafAnalyzer>();
    final location = context.read<LiveLocation>();
    try {
      final saved = await analyzer.save(widget.analysis, position: await location.positionForScan());
      if (mounted) setState(() => _saveState = 'saved');
      robot.addFinding(saved); // pinned on the field map where the photo was taken
      robot.refresh(); // the Field tab's latest scan updates
    } on ApiException catch (_) {
      if (mounted) setState(() => _saveState = 'failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.analysis;
    final info = kDiseaseInfo[a.label];
    final (statusText, tone) = switch (a.status) {
      'disease' => ('Disease found', PillTone.bad),
      'healthy' => ('Healthy leaf', PillTone.good),
      _ => ('No leaf found', PillTone.warn),
    };
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.9,
      maxChildSize: 0.95,
      builder: (context, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 10, 20, 28), children: [
        Center(child: Container(width: 44, height: 5, decoration: BoxDecoration(color: AgriColors.border, borderRadius: BorderRadius.circular(3)))),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: AspectRatio(
            aspectRatio: a.width / a.height,
            child: Stack(fit: StackFit.expand, children: [
              Image.memory(a.image, fit: BoxFit.cover, gaplessPlayback: true),
              CustomPaint(painter: LeafBoxPainter(a.boxes)),
            ]),
          ),
        ),
        const SizedBox(height: 18),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          StatusPill(statusText, tone: tone),
          StatusPill(a.onDevice ? 'Checked on this phone' : 'Checked by the AgriBot server'),
          _SaveBadge(state: _saveState),
        ]),
        const SizedBox(height: 12),
        Text(a.status == 'none' ? 'No tomato leaf found' : a.label, style: AgriText.title),
        const SizedBox(height: 4),
        Text(
          [
            if (a.confidence > 0) '${percent(a.confidence)} sure',
            if (a.inferenceMs != null) 'checked in ${a.inferenceMs} ms',
          ].join(', ').replaceFirstMapped(RegExp(r'^\w'), (m) => m[0]!.toUpperCase()),
          style: AgriText.body,
        ),
        if (a.status == 'none')
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('Fill the frame with one tomato leaf, in daylight, and try again.', style: AgriText.text),
          ),
        if (a.severity != null) ...[const SizedBox(height: 18), SeverityMeter(severity: a.severity!)],
        if (a.boxes.length > 1) ...[
          const SizedBox(height: 26),
          SectionHeader('${a.boxes.length} leaves found'),
          for (final b in a.boxes.take(6))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(children: [
                Container(width: 12, height: 12, margin: const EdgeInsets.only(right: 12), decoration: BoxDecoration(color: diseaseColor(b.label), borderRadius: BorderRadius.circular(3))),
                Expanded(child: Text(b.label, style: AgriText.text)),
                Text('${percent(b.confidence)} sure', style: AgriText.label),
              ]),
            ),
        ],
        if (info != null) ...[
          const SizedBox(height: 26),
          SectionHeader(a.status == 'healthy' ? 'Keep it healthy' : 'First steps'),
          Text(info.summary, style: AgriText.text),
          const SizedBox(height: 6),
          for (final step in info.actions)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.check_circle, color: AgriColors.leafInk, size: 20)),
                const SizedBox(width: 10),
                Expanded(child: Text(step, style: AgriText.text)),
              ]),
            ),
        ],
        const SizedBox(height: 24),
        if (a.status != 'none')
          PrimaryButton(
            icon: Icons.forum_outlined,
            label: 'Ask AgriBot what to do',
            onPressed: () {
              Navigator.pop(context);
              widget.onAsk();
            },
          ),
        const SizedBox(height: 10),
        PrimaryButton(light: true, icon: Icons.center_focus_strong, label: 'Check another leaf', onPressed: () => Navigator.pop(context)),
      ]),
    );
  }
}

class _SaveBadge extends StatelessWidget {
  const _SaveBadge({required this.state});
  final String state;
  @override
  Widget build(BuildContext context) => switch (state) {
        'saved' => const Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.cloud_done_outlined, size: 17, color: AgriColors.leafInk),
            SizedBox(width: 5),
            Text('Saved to your scans', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AgriColors.leafInk)),
          ]),
        'failed' => const Text('Not saved', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AgriColors.chlorosisInk)),
        _ => const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
      };
}

/// How much of the leaf shows lesions, in the leaf language: mild, moderate, severe.
class SeverityMeter extends StatelessWidget {
  const SeverityMeter({super.key, required this.severity});
  final double severity;

  @override
  Widget build(BuildContext context) {
    final band = severityBand(severity);
    final (color, tone) = switch (band) {
      'Mild' => (AgriColors.leafInk, PillTone.good),
      'Moderate' => (AgriColors.chlorosisInk, PillTone.warn),
      _ => (AgriColors.necrosis, PillTone.bad),
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(color: AgriColors.background, borderRadius: BorderRadius.circular(22)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('${severity.round()}%', style: AgriText.number.copyWith(fontSize: 56, color: color)),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                StatusPill(band, tone: tone),
                const SizedBox(height: 4),
                Text('of the leaf affected', style: AgriText.text.copyWith(fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, c) => Stack(children: [
            Row(children: [
              Expanded(flex: 5, child: Container(height: 10, decoration: const BoxDecoration(color: AgriColors.leafTint, borderRadius: BorderRadius.horizontal(left: Radius.circular(5))))),
              Expanded(flex: 20, child: Container(height: 10, color: AgriColors.chlorosisTint)),
              Expanded(flex: 75, child: Container(height: 10, decoration: const BoxDecoration(color: AgriColors.necrosisTint, borderRadius: BorderRadius.horizontal(right: Radius.circular(5))))),
            ]),
            Container(width: c.maxWidth * (severity.clamp(1, 100) / 100), height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(5))),
          ]),
        ),
        const SizedBox(height: 10),
        const Text('An estimate from the leaf’s colour: healthy green against yellow, brown and dark patches.', style: AgriText.small),
      ]),
    );
  }
}

/// Draws detection boxes (normalised coordinates) over a photo.
class LeafBoxPainter extends CustomPainter {
  LeafBoxPainter(this.boxes);
  final List<LeafBox> boxes;

  @override
  void paint(Canvas canvas, Size size) {
    for (final b in boxes) {
      final color = diseaseColor(b.label);
      final rect = Rect.fromLTRB(b.box.left * size.width, b.box.top * size.height, b.box.right * size.width, b.box.bottom * size.height);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(10)), Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3);
      final text = TextPainter(
        text: TextSpan(text: ' ${b.label} ${(b.confidence * 100).round()}% ', style: const TextStyle(fontFamily: 'Anek', color: Color(0xFF14201A), fontSize: 13, fontWeight: FontWeight.w700)),
        textDirection: TextDirection.ltr,
      )..layout();
      final top = (rect.top - text.height - 4).clamp(0.0, size.height - text.height);
      final tag = Rect.fromLTWH(rect.left, top, text.width + 4, text.height + 4);
      canvas.drawRRect(RRect.fromRectAndRadius(tag, const Radius.circular(6)), Paint()..color = color);
      text.paint(canvas, Offset(tag.left + 2, tag.top + 2));
    }
  }

  @override
  bool shouldRepaint(LeafBoxPainter old) => old.boxes != boxes;
}

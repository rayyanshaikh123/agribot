import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:provider/provider.dart';

import '../core/crop_advice.dart';
import '../core/crop_stages.dart';
import '../core/format.dart';
import '../core/geo.dart';
import '../core/sensor_labels.dart';
import '../core/theme.dart';
import '../models/farm.dart';
import '../models/robot.dart';
import '../state/assistant_controller.dart';
import '../state/auth_controller.dart';
import '../state/farm_controller.dart';
import '../state/robot_controller.dart';
import '../widgets/common.dart';
import '../widgets/field_art.dart';
import '../widgets/field_map.dart';
import '../widgets/forecast_card.dart';
import 'farm_profile_sheet.dart';
import 'home_shell.dart';
import 'scan_image.dart';
import 'scan_screen.dart';

/// The farmer's field, top to bottom: this week's verdict, the week, what to do,
/// the latest scan, where the field is, and the robot's readings when it has any.
class FieldScreen extends StatelessWidget {
  const FieldScreen({super.key});

  Future<void> _askAbout(BuildContext context, String question) async {
    HomeShell.switchTab(context, HomeShell.askTab);
    await context.read<AssistantController>().send(question);
  }

  @override
  Widget build(BuildContext context) {
    final robot = context.watch<RobotController>();
    final farmState = context.watch<FarmController>();
    final farm = farmState.farm;
    final forecast = farmState.forecast;
    final presenceStatus = robot.presence?.sensorStatus ?? const <String, String>{};
    final demoMode = robot.presence?.demoMode ?? false;
    final dashboardStatus = robot.dashboard?.status;
    final sensorStatus = dashboardSensorStatus(dashboardStatus, presenceStatus, demoMode: demoMode);
    final sampleReadings = readingsAreSample(dashboardStatus, presenceStatus, demoMode: demoMode);
    final top = MediaQuery.paddingOf(context).top;
    final firstName = (context.select<AuthController, String?>((a) => a.user?.name) ?? 'Farmer').split(' ').first;
    final now = DateTime.now();
    final greeting = switch (now.hour) { >= 5 && < 12 => 'Good morning', >= 12 && < 17 => 'Good afternoon', _ => 'Good evening' };
    final details = '$greeting, $firstName. ${DateFormat('EEEE d MMMM').format(now)}.';

    return RefreshIndicator(
      color: AgriColors.primary,
      onRefresh: () => Future.wait([robot.refresh(), farmState.refreshForecast()]),
      child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        Stack(clipBehavior: Clip.none, children: [
          // The sky over the field right now, cropped by the top of the screen. The verdict
          // panel below overlaps the bottom of it and stands on its ground.
          Positioned(
            left: 0,
            right: 0,
            bottom: -36,
            height: 560,
            child: IgnorePointer(child: FieldBackdrop(part: dayPartFor(now), sky: skyFor(forecast?.days.firstOrNull?.weatherCode))),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, top + 16, 16, 104),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(farm?.name ?? 'Your field', style: AgriText.title, maxLines: 2),
                  const SizedBox(height: 4),
                  Text(details, style: AgriText.body.copyWith(color: AgriColors.text)),
                ]),
              ),
              const AccountButton(),
            ]),
          ),
        ]),
        FieldVerdict(
          forecast: forecast,
          error: farmState.forecastError,
          onRetry: farmState.refreshForecast,
          onScan: () => HomeShell.switchTab(context, HomeShell.lensTab),
          onAsk: (q) => _askAbout(context, q),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: _TodayTile(day: forecast?.days.firstOrNull)),
              const SizedBox(width: 12),
              Expanded(child: _StageTile(farm: farm)),
            ]),
          ),
        ),
        if (forecast != null) ...[
          const SizedBox(height: 28),
          const _Pad(child: SectionHeader('This week', note: 'Tap a day')),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: WeekStrip(forecast: forecast)),
        ],
        if (farm?.cropAgeDays != null) ...[
          const SizedBox(height: 28),
          _Pad(child: _CropJourney(days: farm!.cropAgeDays!)),
        ],
        const SizedBox(height: 28),
        _Pad(child: _WhatToDo(forecast: forecast, scan: robot.latestScan, readings: sampleReadings ? null : robot.dashboard?.sensors)),
        const SizedBox(height: 28),
        _Pad(
          child: SectionHeader('Latest scan', action: 'Scan a leaf', onAction: () => HomeShell.switchTab(context, HomeShell.lensTab)),
        ),
        _Pad(
          child: _LatestScan(
            scan: robot.latestScan,
            // A robot scan opens its photo and details; with no scan, or a Lens one, the farmer scans a leaf.
            onTap: () => robot.latestScan != null && !robot.latestScan!.fromLens
                ? openScanDetails(context, robot.latestScan!)
                : HomeShell.switchTab(context, HomeShell.lensTab),
          ),
        ),
        if (robot.scans.length > 1) ...[
          const SizedBox(height: 12),
          _Pad(child: _ScanHistory(scans: robot.scans)),
        ],
        const SizedBox(height: 28),
        _Pad(
          child: SectionHeader('Field location', action: farm == null ? 'Set field' : 'Edit', onAction: () => showFarmProfileSheet(context)),
        ),
        _Pad(child: _FieldMapPreview(farm: farm, robot: robot)),
        if (robot.dashboard != null) ...[
          const SizedBox(height: 28),
          _Pad(child: SectionHeader('Robot sensors', note: 'Updated ${timeAgo(robot.dashboard!.lastUpdated)}')),
          _Pad(child: _Readings(data: robot.dashboard!, status: sensorStatus, seeded: seededReadings(dashboardStatus))),
          const SizedBox(height: 12),
          const _Pad(child: TrendCard(selectable: true)),
        ],
      ]),
    );
  }
}

class _Pad extends StatelessWidget {
  const _Pad({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: child);
}

/// Today's weather at the field, with the sky drawn from the forecast's weather code.
class _TodayTile extends StatelessWidget {
  const _TodayTile({required this.day});
  final ForecastDay? day;

  @override
  Widget build(BuildContext context) {
    final d = day;
    final sky = skyFor(d?.weatherCode);
    return Material(
      color: kSkyTint,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: d == null ? null : () => showForecastDay(context, d),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 14, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Expanded(child: Text('Today', style: AgriText.label)),
              WeatherGlyph(sky, size: 46),
            ]),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: d?.maxTemp == null
                  ? Text('–', style: AgriText.number.copyWith(fontSize: 46))
                  : CountUp(d!.maxTemp!, suffix: '°', style: AgriText.number.copyWith(fontSize: 46)),
            ),
            const SizedBox(height: 2),
            Text(skyLabel(sky), style: AgriText.label),
            Text(d == null ? 'Loading the forecast' : 'Low ${d.minTemp?.round() ?? '–'}°, ${(d.rainChance ?? 0).round()}% rain', style: AgriText.small),
          ]),
        ),
      ),
    );
  }
}

/// How old the crop is and which stage it is in.
class _StageTile extends StatelessWidget {
  const _StageTile({required this.farm});
  final FarmProfile? farm;

  @override
  Widget build(BuildContext context) {
    final days = farm?.cropAgeDays;
    final stage = days == null ? 0 : stageIndexFor(days);
    final next = stage + 1 < kTomatoStages.length ? kTomatoStages[stage + 1] : null;
    return Material(
      color: AgriColors.leafTint,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showFarmProfileSheet(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 14, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Expanded(child: Text('Crop age', style: AgriText.label)),
              StageGlyph(stage, size: 46),
            ]),
            if (days == null) ...[
              Text('Add the planting date', style: AgriText.section.copyWith(fontSize: 21)),
              const SizedBox(height: 2),
              const Text('to follow your tomatoes stage by stage.', style: AgriText.small),
            ] else ...[
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  CountUp(days.toDouble(), style: AgriText.number.copyWith(fontSize: 46)),
                  const Padding(padding: EdgeInsets.only(left: 4, bottom: 6), child: Text('days', style: AgriText.label)),
                ]),
              ),
              const SizedBox(height: 2),
              Text(kTomatoStages[stage].name, style: AgriText.label),
              Text(next == null ? 'Late in the season' : '${next.name} in about ${next.startDay - days} days', style: AgriText.small),
            ],
          ]),
        ),
      ),
    );
  }
}

/// The season as five tomato stages, with a marker for today and the stage's tip.
class _CropJourney extends StatelessWidget {
  const _CropJourney({required this.days});
  final int days;

  @override
  Widget build(BuildContext context) {
    final current = stageIndexFor(days);
    final stage = kTomatoStages[current];
    final next = current + 1 < kTomatoStages.length ? kTomatoStages[current + 1] : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SectionHeader('Crop journey', note: 'Typical hybrid tomato'),
      AgriCard(
        padding: const EdgeInsets.fromLTRB(14, 18, 14, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            for (final (i, s) in kTomatoStages.indexed)
              Expanded(
                child: Column(children: [
                  StageGlyph(i, size: 38, dim: i > current),
                  const SizedBox(height: 6),
                  Text(
                    s.name,
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    softWrap: false,
                    style: TextStyle(fontSize: 12.5, fontWeight: i == current ? FontWeight.w700 : FontWeight.w500, color: i == current ? AgriColors.text : AgriColors.textMuted),
                  ),
                ]),
              ),
          ]),
          const SizedBox(height: 12),
          _JourneyBar(progress: journeyProgress(days)),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${stage.name}, day $days of about ${kTomatoStages.last.endDay}.', style: AgriText.text.copyWith(fontWeight: FontWeight.w600)),
              if (next != null) Text('${next.name} starts in about ${next.startDay - days} days.', style: AgriText.body),
            ]),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
            decoration: BoxDecoration(color: AgriColors.background, borderRadius: BorderRadius.circular(16)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(padding: EdgeInsets.only(top: 1), child: Icon(Icons.tips_and_updates_outlined, size: 20, color: AgriColors.leafInk)),
              const SizedBox(width: 10),
              Expanded(child: Text(stage.tip, style: AgriText.text.copyWith(fontSize: 15))),
            ]),
          ),
        ]),
      ),
    ]);
  }
}

/// The journey track, filling to today's position when it first appears.
class _JourneyBar extends StatelessWidget {
  const _JourneyBar({required this.progress});
  final double progress;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: MediaQuery.disableAnimationsOf(context) ? progress : 0, end: progress),
        duration: const Duration(milliseconds: 1200),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) => LayoutBuilder(
          builder: (context, c) => SizedBox(
            height: 18,
            child: Stack(alignment: Alignment.centerLeft, children: [
              Container(height: 8, decoration: BoxDecoration(color: AgriColors.surfaceMuted, borderRadius: BorderRadius.circular(4))),
              Container(width: c.maxWidth * v, height: 8, decoration: BoxDecoration(color: AgriColors.leaf, borderRadius: BorderRadius.circular(4))),
              Positioned(
                left: (c.maxWidth * v - 9).clamp(0.0, c.maxWidth - 18),
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(color: AgriColors.forest, shape: BoxShape.circle, border: Border.all(color: AgriColors.surface, width: 3)),
                ),
              ),
            ]),
          ),
        ),
      );
}

/// The last few scans as small leaves in their result colours, oldest on the left.
class _ScanHistory extends StatelessWidget {
  const _ScanHistory({required this.scans});
  final List<CropScan> scans;

  @override
  Widget build(BuildContext context) {
    final recent = scans.take(8).toList().reversed.toList();
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(color: AgriColors.surface, borderRadius: BorderRadius.circular(18)),
      child: Row(children: [
        Text('Last ${recent.length} scans', style: AgriText.label),
        const Spacer(),
        for (final s in recent)
          Tooltip(
            message: '${s.status == 'none' ? 'No leaf found' : s.label}, ${timeAgo(s.createdAt)}',
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Icon(
                Icons.eco,
                size: 24,
                color: s.status == 'healthy' ? AgriColors.leaf : (s.status == 'none' ? AgriColors.textFaint : diseaseColor(s.label)),
              ),
            ),
          ),
      ]),
    );
  }
}

/// This week's steps: TNAU field steps for the forecast risk, then the latest scan and the robot's readings.
class _WhatToDo extends StatelessWidget {
  const _WhatToDo({required this.forecast, required this.scan, required this.readings});
  final Forecast? forecast;
  final CropScan? scan;
  final SensorData? readings;

  @override
  Widget build(BuildContext context) {
    final items = <(RiskLevel, String, String?)>[];
    final f = forecast;
    if (f != null && f.headlineLevel != RiskLevel.low) {
      final info = kDiseaseInfo[f.headlineDisease];
      for (final action in info?.actions.take(3) ?? const <String>[]) {
        items.add((f.headlineLevel, action, null));
      }
    }
    final s = scan;
    if (s != null && s.status == 'disease' && s.createdAt != null && DateTime.now().difference(s.createdAt!).inDays < 7) {
      items.add((RiskLevel.high, '${s.label} found in a scan ${timeAgo(s.createdAt)}', kDiseaseInfo[s.label]?.actions.first));
    }
    for (final i in buildInsights(readings, null)) {
      final level = switch (i.tone) { InsightTone.alert => RiskLevel.high, InsightTone.watch => RiskLevel.medium, InsightTone.good => RiskLevel.low };
      items.add((level, i.title, i.detail));
    }
    if (items.isEmpty) items.add((RiskLevel.low, 'Scan a few leaves every few days', 'Early spots are easiest to stop.'));

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SectionHeader('What to do'),
      AgriCard(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 6),
        child: Column(children: [
          for (final (level, title, detail) in items.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 12,
                  height: 12,
                  margin: const EdgeInsets.only(top: 5, right: 14),
                  decoration: BoxDecoration(color: kRiskColors[level]!.$1, borderRadius: BorderRadius.circular(3)),
                ),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: AgriText.text.copyWith(fontWeight: FontWeight.w600)),
                    if (detail != null) Text(detail, style: AgriText.body),
                  ]),
                ),
              ]),
            ),
        ]),
      ),
      if (f != null && f.headlineLevel != RiskLevel.low)
        const Padding(padding: EdgeInsets.only(top: 8, left: 4), child: Text('Field steps from the TNAU Agritech Portal. Ask AgriBot for spray doses.', style: AgriText.small)),
    ]);
  }
}

class _LatestScan extends StatelessWidget {
  const _LatestScan({required this.scan, required this.onTap});
  final CropScan? scan;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = scan;
    return AgriCard(
      padding: const EdgeInsets.all(10),
      onTap: onTap,
      child: Row(children: [
        ClipRRect(borderRadius: BorderRadius.circular(16), child: SizedBox(width: 96, height: 96, child: ScanImage(scan: s, iconSize: 30))),
        const SizedBox(width: 14),
        Expanded(
          child: s == null
              ? const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('No scans yet', style: AgriText.cardTitle),
                  SizedBox(height: 4),
                  Text('Point AgriBot Lens at a tomato leaf to check it for disease.', style: AgriText.body),
                ])
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.status == 'none' ? 'No leaf found' : s.label, style: AgriText.section.copyWith(fontSize: 22), maxLines: 2),
                  const SizedBox(height: 4),
                  if (s.severity != null)
                    Text('${s.severity!.round()}% of the leaf affected', style: AgriText.text.copyWith(fontSize: 15))
                  else if (s.confidence > 0)
                    Text('${percent(s.confidence)} sure', style: AgriText.text.copyWith(fontSize: 15)),
                  Text('${s.fromLens ? 'Lens' : 'Robot'} scan, ${timeAgo(s.createdAt)}', style: AgriText.small),
                ]),
        ),
        const Padding(padding: EdgeInsets.only(right: 6), child: Icon(Icons.chevron_right, color: AgriColors.textMuted)),
      ]),
    );
  }
}

class _FieldMapPreview extends StatelessWidget {
  const _FieldMapPreview({required this.farm, required this.robot});
  final FarmProfile? farm;
  final RobotController robot;

  @override
  Widget build(BuildContext context) {
    final f = farm;
    final sample = DashboardData.sample();
    final robotPoint = robot.presence?.point ?? (robot.dashboard == null ? null : LatLng(robot.dashboard!.latitude, robot.dashboard!.longitude));
    final centre = f != null ? LatLng(f.latitude, f.longitude) : robotPoint ?? LatLng(sample.latitude, sample.longitude);
    final finds = [for (final s in robot.findings) if (metresBetween(s.point!, centre) <= 2000) s];
    final diseased = finds.where((s) => s.status == 'disease').length;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: SizedBox(
          height: 200,
          child: Stack(children: [
            Positioned.fill(
              child: FieldMap(centre: centre, boundary: f?.boundary ?? const [], areaAcres: f?.areaAcres, robotPoint: robotPoint, robotOnline: robot.online, finds: finds),
            ),
            Positioned.fill(child: Material(type: MaterialType.transparency, child: InkWell(onTap: () => HomeShell.switchTab(context, HomeShell.mapTab)))),
            Positioned(
              top: 12,
              right: 12,
              child: RoundButton(icon: Icons.open_in_full, tooltip: 'Open the field map', float: true, size: 44, onPressed: () => HomeShell.switchTab(context, HomeShell.mapTab)),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 8),
      Text(
        f == null
            ? 'Approximate location. Set your field for an accurate forecast.'
            : finds.isEmpty
                ? 'Open the map to see yourself, the robot and every find from above.'
                : '${finds.length} finds pinned on the map, $diseased with disease. Open the map to walk to one.',
        style: AgriText.small,
      ),
    ]);
  }
}

class _Readings extends StatelessWidget {
  const _Readings({required this.data, required this.status, required this.seeded});
  final DashboardData data;
  final Map<String, String> status;
  final bool seeded;

  @override
  Widget build(BuildContext context) {
    final s = data.sensors;
    final badges = metricBadges(status);
    final notice = seeded ? 'Sample data: all robot sensor readings are simulated, not measured.' : sensorNotice(status);
    Widget reading(String value, String unit, String label, String key) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text.rich(TextSpan(children: [
            TextSpan(text: value, style: AgriText.number.copyWith(fontSize: 34)),
            TextSpan(text: unit, style: AgriText.label.copyWith(color: AgriColors.textMuted)),
          ])),
          const SizedBox(height: 2),
          Text(label, style: AgriText.small),
          if (badges[key] != null) Text(badges[key]!, style: AgriText.small.copyWith(color: AgriColors.warning)),
        ]);
    return AgriCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(children: [
        Row(children: [
          Expanded(child: reading(s.ph?.toStringAsFixed(1) ?? '—', '', 'Soil pH', 'ph')),
          Expanded(child: reading(round1(s.temperature), '°C', 'Air temperature', 'temperature')),
        ]),
        const SizedBox(height: 18),
        Row(children: [
          Expanded(child: reading(round1(s.humidity), '%', 'Humidity', 'humidity')),
          Expanded(child: reading(s.rainfall >= 50 ? 'Wet' : 'Dry', '', 'Rain sensor', 'rainfall')),
        ]),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(notice, style: AgriText.small)),
      ]),
    );
  }
}

const _metrics = {
  'ph': ('Soil pH', '', Icons.science),
  'temperature': ('Temperature', '°C', Icons.thermostat),
  'humidity': ('Humidity', '%', Icons.cloud),
};

/// Robot sensor history; refetches when the range changes or new readings arrive (at most every 20 s).
class TrendCard extends StatefulWidget {
  const TrendCard({super.key, this.selectable = false});
  final bool selectable;
  @override
  State<TrendCard> createState() => _TrendCardState();
}

class _TrendCardState extends State<TrendCard> {
  HistoryRange _range = HistoryRange.day;
  String _metric = 'ph';
  List<HistoryPoint> _points = [];
  final Map<HistoryRange, List<HistoryPoint>> _lastGood = {}; // per range, kept when a fetch fails
  bool _loading = true;
  DateTime? _lastFetch;
  DateTime? _seenUpdate;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final updated = context.watch<RobotController>().dashboard?.lastUpdated;
    if (_lastFetch == null || (updated != _seenUpdate && DateTime.now().difference(_lastFetch!).inSeconds >= 20)) {
      _seenUpdate = updated;
      _load();
    }
  }

  Future<void> _load({bool showSpinner = false}) async {
    final range = _range;
    _lastFetch = DateTime.now();
    if (showSpinner) setState(() => _loading = true);
    List<HistoryPoint>? points;
    try {
      points = await context.read<RobotController>().history(range);
    } catch (_) {
      // A failed fetch (network blip, robot reconnecting, backend waking up) must not
      // blank the chart: keep what is shown and try again on the next update.
      _lastFetch = null;
    }
    if (!mounted || range != _range) return; // user switched range meanwhile
    setState(() {
      if (points != null) _lastGood[range] = points;
      _points = _lastGood[range] ?? const [];
      _loading = false;
    });
  }

  String _axis(HistoryPoint? p) => p == null ? '' : (_range == HistoryRange.week ? formatDay(p.at) : formatTime(p.at));

  @override
  Widget build(BuildContext context) {
    final (label, unit, _) = _metrics[_metric]!;
    final values = _points.map((p) => p.values[_metric]).toList();
    final nums = values.whereType<double>().toList();
    final latest = nums.isEmpty ? null : nums.last;
    final delta = nums.length > 1 ? nums.last - nums.first : 0.0;

    return AgriCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (widget.selectable) ...[
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in _metrics.entries)
              ChoiceChip(
                selected: e.key == _metric,
                onSelected: (_) => setState(() => _metric = e.key),
                showCheckmark: false,
                avatar: Icon(e.value.$3, size: 16, color: e.key == _metric ? AgriColors.textOnDark : AgriColors.forest),
                label: Text(e.value.$1),
                labelStyle: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: e.key == _metric ? AgriColors.textOnDark : AgriColors.forest),
                backgroundColor: AgriColors.surfaceMuted,
                selectedColor: AgriColors.forest,
                side: BorderSide.none,
                shape: const StadiumBorder(),
              ),
          ]),
          const SizedBox(height: 18),
        ],
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: AgriText.label),
              const SizedBox(height: 4),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(latest == null ? '–' : '${round1(latest)}$unit', style: AgriText.number.copyWith(fontSize: 30)),
                if (nums.length > 1) ...[
                  const SizedBox(width: 8),
                  Icon(delta >= 0 ? Icons.arrow_upward : Icons.arrow_downward, size: 16, color: delta >= 0 ? AgriColors.success : AgriColors.warning),
                  Text(round1(delta.abs()), style: TextStyle(fontWeight: FontWeight.w700, color: delta >= 0 ? AgriColors.success : AgriColors.warning)),
                ],
              ]),
            ]),
          ),
          RoundToggle<HistoryRange>(
            options: const {HistoryRange.hour: 'H', HistoryRange.day: 'D', HistoryRange.week: 'W'},
            value: _range,
            onChanged: (r) {
              setState(() => _range = r);
              unawaited(_load(showSpinner: true));
            },
          ),
        ]),
        const SizedBox(height: 16),
        if (_loading)
          const SizedBox(height: 130, child: Center(child: CircularProgressIndicator()))
        else ...[
          TrendBars(values: values),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(_axis(_points.firstOrNull), style: AgriText.small),
            Text(_axis(_points.lastOrNull), style: AgriText.small),
          ]),
        ],
        if (widget.selectable && nums.isNotEmpty) ...[
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(color: AgriColors.background, borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              for (final (name, value) in [
                ('Lowest', nums.reduce((a, b) => a < b ? a : b)),
                ('Average', nums.reduce((a, b) => a + b) / nums.length),
                ('Highest', nums.reduce((a, b) => a > b ? a : b)),
              ])
                Expanded(
                  child: Column(children: [
                    Text(name, style: AgriText.small),
                    Text('${round1(value)}$unit', style: AgriText.label.copyWith(fontSize: 16)),
                  ]),
                ),
            ]),
          ),
        ],
      ]),
    );
  }
}

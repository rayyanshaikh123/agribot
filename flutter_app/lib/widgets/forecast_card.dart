import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/farm.dart';
import 'common.dart';
import 'field_art.dart';

/// Risk levels in the leaf language: (field colour, text on it, tint, ink on tint, word).
const Map<RiskLevel, (Color, Color, Color, Color, String)> kRiskColors = {
  RiskLevel.low: (AgriColors.leafInk, AgriColors.textOnDark, AgriColors.leafTint, AgriColors.leafInk, 'Low'),
  RiskLevel.medium: (AgriColors.chlorosis, AgriColors.text, AgriColors.chlorosisTint, AgriColors.chlorosisInk, 'Medium'),
  RiskLevel.high: (AgriColors.necrosis, AgriColors.textOnDark, AgriColors.necrosisTint, AgriColors.necrosis, 'High'),
};

/// Why each disease follows the weather, in plain words.
const Map<String, String> kRiskWhy = {
  'Late Blight': 'Cool, very humid days let late blight spread through a field within days.',
  'Early Blight': 'Long wet spells on the leaves let early blight take hold.',
  'Bacterial Spot': 'Warm rain splashes the bacteria from leaf to leaf.',
  'Yellow Leaf Curl Virus': 'Whiteflies, which carry leaf curl virus, multiply fast in hot, dry weather.',
};

String shortDisease(String? disease) => switch (disease) {
      'Yellow Leaf Curl Virus' => 'leaf curl',
      'Late Blight' => 'late blight',
      'Early Blight' => 'early blight',
      'Bacterial Spot' => 'bacterial spot',
      _ => 'disease',
    };

String _when(DateTime? date) {
  if (date == null || DateUtils.isSameDay(date, DateTime.now())) return 'today';
  if (DateUtils.isSameDay(date, DateTime.now().add(const Duration(days: 1)))) return 'tomorrow';
  return 'from ${DateFormat.EEEE().format(date)}';
}

/// Headline for the week, e.g. "High leaf curl risk today".
String forecastHeadline(Forecast f) => switch (f.headlineLevel) {
      RiskLevel.high => 'High ${shortDisease(f.headlineDisease)} risk ${_when(f.headlineDate)}',
      RiskLevel.medium => 'Watch for ${shortDisease(f.headlineDisease)} ${_when(f.headlineDate)}',
      RiskLevel.low => 'Low disease risk this week',
    };

/// The Field screen's one bold element: this week's verdict, in the colour of the risk.
class FieldVerdict extends StatelessWidget {
  const FieldVerdict({super.key, required this.forecast, required this.error, required this.onRetry, required this.onScan, required this.onAsk});
  final Forecast? forecast;
  final String error;
  final VoidCallback onRetry, onScan;
  final ValueChanged<String> onAsk;

  @override
  Widget build(BuildContext context) {
    final f = forecast;
    final level = f?.headlineLevel ?? RiskLevel.low;
    final (field, ink, _, _, _) = f == null ? (AgriColors.forest, AgriColors.textOnDark, null, null, null) : kRiskColors[level]!;
    final soft = ink.withValues(alpha: 0.82);

    String title;
    String why;
    String? today;
    if (f == null) {
      title = error.isEmpty ? 'Checking this week’s weather' : 'Forecast unavailable';
      why = error.isEmpty ? 'AgriBot reads the forecast for your field and works out the disease risk.' : error;
    } else {
      title = forecastHeadline(f);
      why = f.headlineLevel == RiskLevel.low
          ? 'No weather risk this week for the four diseases AgriBot watches. Keep scanning leaves every few days.'
          : kRiskWhy[f.headlineDisease] ?? 'The weather favours disease this week.';
      final day = f.days.where((d) => f.headlineDate == null || DateUtils.isSameDay(d.date, f.headlineDate)).firstOrNull;
      final risk = day?.risks.where((r) => r.disease == f.headlineDisease).firstOrNull;
      if (risk != null && f.headlineLevel != RiskLevel.low) today = '${_when(f.headlineDate) == 'today' ? 'Today' : DateFormat.EEEE().format(day!.date)}: ${risk.reason[0].toLowerCase()}${risk.reason.substring(1)}.';
    }
    final question = f == null || f.headlineLevel == RiskLevel.low
        ? 'How do I keep my tomato crop healthy this week?'
        : 'What should I do about the ${shortDisease(f.headlineDisease)} risk this week?';

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: field, borderRadius: BorderRadius.circular(28)),
      child: Stack(children: [
        // A leaf, tone on tone, reaching in from the right edge.
        Positioned(right: -34, top: 26, child: IgnorePointer(child: LeafMotif(color: ink.withValues(alpha: 0.13), size: 190))),
        Padding(padding: const EdgeInsets.fromLTRB(22, 24, 22, 20), child: _content(f, title, why, today, ink, soft, question)),
      ]),
    );
  }

  Widget _content(Forecast? f, String title, String why, String? today, Color ink, Color soft, String question) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: AgriText.display.copyWith(color: ink, fontSize: 38)),
        const SizedBox(height: 10),
        Text(why, style: AgriText.text.copyWith(color: soft, fontSize: 16.5)),
        if (today != null) ...[
          const SizedBox(height: 6),
          Text(today, style: AgriText.text.copyWith(color: ink, fontWeight: FontWeight.w600, fontSize: 15)),
        ],
        const SizedBox(height: 18),
        if (f == null && error.isNotEmpty)
          PrimaryButton(tone: ButtonTone.white, icon: Icons.refresh, label: 'Try again', height: 50, onPressed: onRetry)
        else if (f == null)
          SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.6, color: ink))
        else
          Row(children: [
            Expanded(child: PrimaryButton(tone: ButtonTone.white, icon: Icons.center_focus_strong, label: 'Scan a leaf', height: 50, onPressed: onScan)),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 50,
                child: OutlinedButton(
                  onPressed: () => onAsk(question),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: ink,
                    side: BorderSide(color: ink.withValues(alpha: 0.55), width: 1.5),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    textStyle: const TextStyle(fontFamily: 'Anek', fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  child: const Text('Ask what to do', overflow: TextOverflow.ellipsis),
                ),
              ),
            ),
          ]),
      ]);
}

/// Seven days as leaf-coloured temperature dots that pop in one after another. Tap a day
/// for each disease's risk.
class WeekStrip extends StatefulWidget {
  const WeekStrip({super.key, required this.forecast});
  final Forecast forecast;
  @override
  State<WeekStrip> createState() => _WeekStripState();
}

class _WeekStripState extends State<WeekStrip> with SingleTickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _intro.value = 1;
    } else if (_intro.value == 0) {
      _intro.forward();
    }
  }

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final days = widget.forecast.days.take(7).toList();
    return Row(children: [
      for (final (i, day) in days.indexed)
        Expanded(
          child: Semantics(
            button: true,
            label: '${DateFormat.EEEE().format(day.date)}: ${kRiskColors[day.level]!.$5} risk, ${round1(day.maxTemp)} degrees',
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => showForecastDay(context, day),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(children: [
                  Text(
                    DateUtils.isSameDay(day.date, DateTime.now()) ? 'Today' : DateFormat.E().format(day.date),
                    style: TextStyle(fontSize: 13, fontWeight: DateUtils.isSameDay(day.date, DateTime.now()) ? FontWeight.w700 : FontWeight.w500, color: AgriColors.textMuted),
                  ),
                  const SizedBox(height: 8),
                  ScaleTransition(
                    scale: CurvedAnimation(parent: _intro, curve: Interval(i * 0.07, (i * 0.07 + 0.5).clamp(0, 1), curve: Curves.easeOutBack)),
                    child: Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: kRiskColors[day.level]!.$1, shape: BoxShape.circle),
                      child: Text(
                        day.maxTemp == null ? '–' : '${day.maxTemp!.round()}°',
                        style: TextStyle(fontFamily: 'AnekCondensed', fontSize: 17, fontWeight: FontWeight.w700, color: kRiskColors[day.level]!.$2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const Icon(Icons.water_drop, size: 11, color: Color(0xFF5B8DB8)),
                    const SizedBox(width: 2),
                    Text('${(day.rainChance ?? 0).round()}%', style: const TextStyle(fontSize: 12, color: AgriColors.textMuted)),
                  ]),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }
}

Future<void> showForecastDay(BuildContext context, ForecastDay day) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(DateFormat.MMMMEEEEd().format(day.date), style: AgriText.title),
            const SizedBox(height: 8),
            Text(
              '${round1(day.minTemp)} to ${round1(day.maxTemp)} °C, ${(day.rainChance ?? 0).round()}% chance of rain (${round1(day.rainMm)} mm), humidity ${round1(day.meanRh)}%.',
              style: AgriText.text,
            ),
            const SizedBox(height: 18),
            for (final r in day.risks) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                decoration: BoxDecoration(color: kRiskColors[r.level]!.$3, borderRadius: BorderRadius.circular(18)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(r.disease, style: AgriText.cardTitle)),
                    Text('${kRiskColors[r.level]!.$5} risk', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: kRiskColors[r.level]!.$4)),
                  ]),
                  const SizedBox(height: 4),
                  Text(r.reason, style: AgriText.text.copyWith(fontSize: 15)),
                  const SizedBox(height: 2),
                  Text('Based on ${r.basis.replaceFirst('Heuristic: ', 'a rule of thumb: ')}', style: AgriText.small),
                ]),
              ),
              const SizedBox(height: 10),
            ],
          ]),
        ),
      ),
    );

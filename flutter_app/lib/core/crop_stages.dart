/// Typical growth stages of a hybrid tomato, in days after transplanting. Real fields
/// vary with variety and season, so the app shows these as a guide, not a schedule.
class CropStage {
  const CropStage(this.name, this.startDay, this.endDay, this.tip);
  final String name;
  final int startDay, endDay;
  final String tip;
}

const List<CropStage> kTomatoStages = [
  CropStage('Seedling', 0, 20, 'Keep the soil evenly moist while the roots establish.'),
  CropStage('Growing', 20, 40, 'Stake the plants and remove side shoots below the first flower cluster.'),
  CropStage('Flowering', 40, 60, 'Flowers drop in heat above 35 °C. Water in the evening.'),
  CropStage('Fruiting', 60, 85, 'Water steadily to avoid cracked fruit and blossom-end rot.'),
  CropStage('Harvest', 85, 130, 'Pick at the breaker stage, when the first pink shows.'),
];

/// The stage index for a crop age in days (the last stage once the season runs past it).
int stageIndexFor(int days) {
  for (var i = 0; i < kTomatoStages.length; i++) {
    if (days < kTomatoStages[i].endDay) return i;
  }
  return kTomatoStages.length - 1;
}

/// Position on the crop journey bar, 0..1. Each stage gets an equal share of the bar so
/// the marker sits under that stage's picture, however long the stage lasts.
double journeyProgress(int days) {
  final i = stageIndexFor(days);
  final s = kTomatoStages[i];
  final within = ((days - s.startDay) / (s.endDay - s.startDay)).clamp(0.0, 1.0);
  return ((i + within) / kTomatoStages.length).clamp(0.0, 1.0);
}

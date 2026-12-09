// A demo farm for presenting AgriBot without the rover: a real 2.5-acre field near Dindori,
// Nashik, traced on Esri World Imagery, with a week of finds that tell one story. The robot
// patrols north-south crop rows; most leaves are healthy, a few diseases are scattered, and
// late blight is building up in the north-east corner, where the farmer has also scanned
// it with Lens. Loaded by src/tools/seed-demo-farm.js.

module.exports = {
  name: 'Tomato field, Dindori',
  cropAgeDays: 52, // flowering, about to fruit
  // [latitude, longitude] corners, starting at the south-west corner by the farm path, where
  // the farmer stands in the app's demo mode.
  boundary: [
    [20.214613, 73.838661],
    [20.215222, 73.838661],
    [20.215147, 73.840216],
    [20.214507, 73.840136],
    [20.214568, 73.839589],
  ],
  // The robot's simulated route. The Pi must run with the same values (the seed prints them).
  route: { latitude: 20.21489, longitude: 73.839412, rows: 13, rowLength: 50, rowGap: 12, speed: 0.8, bearing: 0 },
  // Finds, at [east, north] metres from the route's centre. Robot finds snap to its rows.
  // `photo` is a file in ai/test_images/<label>/; the model's own result is stored.
  finds: [
    // The late blight outbreak in the north-east corner.
    { label: 'Late Blight', photo: 1, at: [60, 20], hoursAgo: 50, by: 'robot' },
    { label: 'Late Blight', photo: 2, at: [72, 16], hoursAgo: 26, by: 'robot' },
    { label: 'Late Blight', photo: 3, at: [64, 14], hoursAgo: 20, by: 'farmer', severity: 24 },
    { label: 'Late Blight', photo: 1, at: [60, 10], hoursAgo: 9, by: 'robot' },
    { label: 'Late Blight', photo: 2, at: [72, 22], hoursAgo: 3, by: 'robot' },
    // Scattered, and not spreading.
    { label: 'Early Blight', photo: 1, at: [-36, 0], hoursAgo: 98, by: 'robot' },
    { label: 'Early Blight', photo: 2, at: [-12, -18], hoursAgo: 70, by: 'robot' },
    { label: 'Early Blight', photo: 3, at: [-44, -4], hoursAgo: 46, by: 'farmer', severity: 9 },
    { label: 'Bacterial Spot', photo: 2, at: [12, -20], hoursAgo: 118, by: 'robot' },
    { label: 'Yellow Leaf Curl Virus', photo: 1, at: [24, 5], hoursAgo: 140, by: 'robot' },
    // Healthy leaves from the week's patrols.
    { label: 'Healthy', photo: 1, at: [-60, 15], hoursAgo: 150, by: 'robot' },
    { label: 'Healthy', photo: 2, at: [-24, 20], hoursAgo: 122, by: 'robot' },
    { label: 'Healthy', photo: 3, at: [0, -10], hoursAgo: 75, by: 'robot' },
    { label: 'Healthy', photo: 1, at: [24, 18], hoursAgo: 72, by: 'robot' },
    { label: 'Healthy', photo: 2, at: [-12, 5], hoursAgo: 49, by: 'robot' },
    { label: 'Healthy', photo: 3, at: [-60, -10], hoursAgo: 30, by: 'robot' },
    { label: 'Healthy', photo: 1, at: [36, -15], hoursAgo: 28, by: 'robot' },
    { label: 'Healthy', photo: 2, at: [-36, -18], hoursAgo: 20, by: 'robot' },
    { label: 'Healthy', photo: 3, at: [48, 8], hoursAgo: 6, by: 'robot' },
    { label: 'Healthy', photo: 1, at: [12, -2], hoursAgo: 4, by: 'robot' },
  ],
};

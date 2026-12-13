# iPhone 15 device verification — 13 December 2026

These four unedited screenshots were captured from the real signed Profile app
on the connected iPhone 15, using a dedicated local demo backend. They show the
dashboard, actual Core ML result, Marathi assistant reply and Esri satellite map.

- [Dashboard](device_dashboard.png)
- [Disease detection](device_inference.png)
- [Multilingual assistant](device_assistant.png)
- [Satellite map](device_map.png)
- [Redacted device report](report.json)

The labeled PlantVillage sample was processed on the phone as Early Blight at
95% confidence; the first analysis took 856 ms including lazy model loading.
The screenshot confirms the result was saved to scan history. English, Hindi
and Marathi requests each used the farm-profile tool. Satellite tiles, field
boundary, seeded disease pins and simulated robot/farmer locations rendered.
Live camera capture, microphone recognition and physical robot hardware were
not exercised by this run. The harness first captures its report and screenshots;
its later source addition explicitly waits for scan persistence as well. That
new wait was reviewed/analyzed but was not included in this captured binary;
persistence was verified separately in the screenshot and database.

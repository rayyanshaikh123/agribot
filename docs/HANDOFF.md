# AgriBot handoff: what is done, what is left

This is the state of AgriBot as of **11 December 2026** (`main` at `4d821fc`), and everything still to do
before the project demo. Read sections 1–3 first; section 4 is the work, in order.

**Contents**

1. [Where things stand](#1-where-things-stand)
2. [What changed in the last round](#2-what-changed-in-the-last-round)
3. [Getting set up](#3-getting-set-up)
4. [Open work, in order](#4-open-work-in-order)
5. [Demo-day checklist](#5-demo-day-checklist)
6. [Known limits and optional follow-ups](#6-known-limits-and-optional-follow-ups)
7. [Reference](#7-reference)

---

## Live setup update: 13 December 2026

The owner supplied the trained checkpoint, Android model and AI keys after the
code-only work below. The following checks have now actually run locally:

| Check | Result |
| --- | --- |
| Trained model | YOLO26s; five expected tomato classes; 640px input |
| Pi ONNX export | Static input, opset 17 / IR 8; 15/15 sample labels matched |
| iOS Core ML | Mac CPU: 15/15 sample labels matched; iPhone 15: bundled Early Blight sample detected at 95.5%, saved with photo/location |
| Android TFLite | Supplied file and class metadata verified; device inference pending |
| Native iOS build | Signed Profile build installed on iPhone 15; physical-device smoke test passed |
| Dedicated demo seed | Dry run and transaction commit: 20 finds, 2,041 simulated readings |
| Real MongoDB transaction test | Passed preservation, repeated seeding and rollback checks |
| Pi tests with supplied model | 161 passed; no skips |
| Backend / tooling checks | 56 backend passed plus separate transaction test; 13 tooling and 9 Core ML packaging tests passed |
| Local backend acceptance | All 12 checks passed, including weather and English/Hindi/Marathi tool calls |
| Robot scan transport | Authenticated scan command, successful result, Socket.IO detection event, annotated JPEG and map location verified |
| Groq provider | Key/catalog access and live assistant tool round trips succeeded |
| Gemini provider | Catalog request returned HTTP 403; fallback access remains unresolved |

The fifteen class-folder photos are smoke-test samples, not a held-out accuracy
benchmark. Matching-head PyTorch/ONNX confidence error was at most `1.64e-5`, with
zero rounded box-pixel difference. Core ML uses the one-to-one head and ONNX the
one-to-many head, so their confidence values can differ. Timings were measured on
Apple M2 CPU, not Raspberry Pi 5 or phones. See [model-validation.json](model-validation.json).

Private local files now include `backend/.env.demo` and `pi/.env.demo`. The local
rehearsal uses `http://127.0.0.1:5001`, the dedicated `agribot_demo` database on a
local replica set at port 27018, the photo-folder camera and a simulated route.
Drive, arm, ESP32 and BLE are disabled. Seeded and live sample sensor readings
remain labeled as simulated. Trained models and credentials remain ignored. The earlier interrupted iOS build
was followed by a successful signed Profile build using two concurrent Xcode jobs
and the existing development certificate. The provisioning profile includes the
connected iPhone and local signature verification passes. Physical iPhone smoke tests subsequently passed: authenticated farm data, seven-day
forecast, English/Hindi/Marathi farm-tool replies and actual Core ML analysis.
The first phone analysis took 856 ms, including model loading; this is not a
steady-state benchmark. Satellite imagery and the saved result were checked
visually. Screenshots and redacted evidence are in
[the iPhone verification folder](screenshots/iphone/README.md).
Original `backend/.env` was preserved. Redacted local acceptance and socket evidence
are in ignored `.demo/local-backend-check.json` and `.demo/scan-evidence.json`. The supplied `best.pt.zip` was already a
PyTorch checkpoint internally; an unchanged copy was saved as `best.pt`.

The public backend `https://agribot-egl8.onrender.com` was checked again: health
returned HTTP 200, but `/api/farm`, `/api/assistant/chat` and `/api/robot/track`
still returned HTTP 404 / "Endpoint not found." The URL supplies no deployment
access. Render access and a hosted MongoDB connection remain needed for a public
demo deployment; the supplied MongoDB URI points to a local machine.

Remaining acceptance work: hosted deployment, Android release/device verification,
iOS live-camera capture and microphone/voice checks, and physical Pi camera,
sensors and robot commissioning. Do not treat the local rehearsal as physical
hardware acceptance. The historical snapshot and earlier deferred-check table
below are retained for context.

---

## Execution update: 13 December 2026

The sections below originally describe the 11 December snapshot. The code-only
follow-up now addresses these gaps; deployment, private model files, provider
verification and physical devices remain deferred at the owner's request.

- **Demo seeding:** dedicated database guard (`agribot_demo` by default), all
  inference/annotation before writes, account-specific `demoDatasetId` tags,
  transaction-backed replacement, and `--dry-run`. Untagged existing data is kept.
  MongoDB Atlas or a local replica set is required; there is no standalone fallback.
- **Assistant:** Groq 120B → Groq 20B → Gemini is the new default. Configured
  `LLM_MODELS` overrides still win. Simulated readings remain explicitly labeled
  in the assistant's tool results instead of becoming apparent physical readings.
  A shared 50-second AI handler budget starts after authentication/rate limiting;
  it covers farm lookup, tool waits and provider responses. Disconnects cancel
  model requests. Underlying database/tool reads may finish independently.
- **Both phone platforms:** Android uses `agribot.tflite`; iOS uses
  `agribot.mlpackage.zip`. The iOS exporter is `ai/scripts/export_coreml.py`.
  A TFLite-only iOS build cannot satisfy Lens acceptance. Missing platform assets
  are reported before starting the detector camera/photo model.
- **Voice:** guidance matches the phone/browser, recognition uses an advertised
  same-language locale, and error/no-result/cancel paths reset the microphone UI.
- **Indoor profile and builds:** `tools/demo.py` provides offline artifact checks,
  an isolated motion-disabled Pi runner, and guarded real-app build commands.
  `render.demo.yaml` is a separate demo-service blueprint. No hosted service was
  changed and no credentials or model weights were committed.
  `AGRIBOT_DEMO=true` enforces the configured dedicated database before connection
  and verifies the connected database as well. The indoor runner forwards only
  essential OS environment values plus its explicit demo configuration; it uses
  `AGRIBOT_ENV_FILE=-` to disable all system/local Pi environment-file loading.

### Code verification

Verified locally on 13 December before the subsequent hosted-verification and
signed-build CLI additions:

| Check | Result |
| --- | --- |
| Backend | 56 passed; 1 opt-in MongoDB replica-set integration test skipped |
| Flutter | Analyzer clean; 53 tests passed |
| Pi | 160 passed; 1 test requiring the absent trained model skipped |
| Demo tooling / Core ML packaging | 13 / 9 tests passed |
| Workflow and Render YAML | Parsed successfully |

Docker is not running locally, so the replica-set integration test was not
executed here. The new CI job configures its own isolated replica set. No live
provider, model inference, native build, deployment or physical-device result is
claimed by this verification.

Run these without private credentials or trained models:

```bash
npm --prefix backend test
cd flutter_app
flutter analyze --no-pub
flutter test --no-pub
# Back at the repository root:
python3 -m unittest discover -s tools/tests -v
python3 -m unittest discover -s ai/tests -v
```

CI additionally starts an isolated MongoDB replica set and exercises actual
transaction rollback/reseeding. Without `DEMO_TEST_MONGODB_URI`, that integration
test is skipped explicitly. Unit tests use fake inference; they do not certify
model accuracy or native voice support.

### Resume the live demo later

1. Supply the ignored trained artifacts, including the new iOS Core ML archive,
   and the private AI/hosting/database configuration. Check provider model access
   before relying on the named Gemini fallback.
2. Repair/redeploy the existing backend, then configure a separate demo service
   and database. Do not seed the existing production database.
3. Copy `backend/demo.env.example` to `backend/.env.demo`; fill it privately.
   Start with `node --env-file=.env.demo src/server.js` from `backend/`. Sign up a
   dedicated demo account through the demo app/server.
4. Install the backend's optional inference dependencies for local seeding and
   copy `best.onnx`. From `backend/`, prepare with
   `node --env-file=.env.demo src/tools/seed-demo-farm.js --dry-run`, then run the
   same command without `--dry-run` after examining the proposed dataset.
5. Copy `pi/demo.env.example` to `pi/.env.demo`; fill the demo URL and matching
   robot key. At the repository root run
   `python3 tools/demo.py run-pi --env pi/.env.demo --dry-run`, then remove
   `--dry-run`. The isolated state file cannot silently reuse production BLE settings.
6. Use `python3 tools/demo.py build android --api-url <demo-url>` and its `ios`
   counterpart after the platform assets and SDKs are installed. The unsigned
   iOS build still needs signing/installation. Then perform the original demo-day
   acceptance checks on both phones and the Pi.

The later code-only continuation also adds `tools/demo.py verify-host` for the
authenticated endpoint checks and optional `--ask` / `--require-robot` evidence.
Credentials go in the ignored `backend/.env.demo`; they are excluded from reports.
The iOS build helper now accepts `--codesign` to use the existing Xcode signing
configuration. These additions received static syntax checks only: execution,
live testing and device operations were skipped at the owner's latest request.

The indoor runner uses manual scanning (`AUTO_SCAN_INTERVAL_SECONDS=0`) and the
seed's exact route settings. It deliberately disables drive, gamepad, arm and
ESP32 operation. No physical commissioning is performed by these commands.

---

## 1. Where things stand

The demo has three priority objectives. The 11 December snapshot reported code for all three done, tested, and on `main`. At that point what remained was
deployment, configuration and demo preparation, not new features.

| Objective | Code | Verified | Left to do |
|---|---|---|---|
| **1. Tomato disease detection** (YOLO26s on the Pi, predictions, confidence, alerts in the app) | Done | 15/15 test photos correct; Pi → backend → app end to end on a laptop | Copy the model files (section 3.2); set up the Pi for the demo (4.4) |
| **2. Multilingual AI assistant** (English, Hindi, Marathi, voice, farm-aware answers) | Done | Live questions in all three languages answered correctly from farm data | Redeploy with keys (4.1); decide the model order (4.2); install phone voices (4.5) |
| **3. Satellite farm map** (Esri imagery, field edge, robot location, disease pins) | Done | Robot position, simulated route and pinned finds verified live | Redeploy (4.1); set the Pi's location to the field (4.4) |

**The one blocker:** the hosted backend (`https://agribot-egl8.onrender.com`) still runs old code. Its health check
works, but `/api/farm`, `/api/assistant/*` and `/api/robot/track` answer "Endpoint not found" (checked
11 December 2026). The app talks to this server by default, so the forecast, the assistant, the field edge
and the robot's route **do not work in the app** until it is redeployed (section 4.1).

---

## 2. What changed in the last round

Six commits on top of the previous integration merge (PR #6, `1f7abdb`):

| Commit | What it does |
|---|---|
| `836c0dd` | **Disease alert banner.** When the robot finds a disease, a banner drops in over every tab. |
| `e14aa3b` | **Robot position again.** The Pi reports its position in every heartbeat, reading and scan, with an optional simulated route and a photo-folder camera. |
| `0ae2b91` | **Demo photos committed.** `ai/test_images/` (15 photos, 3 per class) so `CAMERA=folder` works from a fresh clone. |
| `32967d8` | **Marathi voice fallback.** Without a Marathi voice the phone reads Marathi with the Hindi voice and says so. |
| `8e5b4be` | **Assistant reliability.** Tries the next AI model on failures; plain-text answers; doses with the field total. |
| `b9af47d` | **Gemini first, Groq as backup.** Model chain across providers, with timeouts and pauses. |
| `4d821fc` | README: the two AI keys. |

### 2.1 Disease alerts (objective 1)

- **Banner:** [disease_alert.dart](../flutter_app/lib/widgets/disease_alert.dart), shown by
  [home_shell.dart](../flutter_app/lib/screens/home_shell.dart) above all five tabs. It shows the disease, the
  confidence and when it was found, and the phone vibrates.
  - **Tap** opens the scan with its photo, detections and what to do (`openScanDetails` in
    [scan_screen.dart](../flutter_app/lib/screens/scan_screen.dart)).
  - **Map** switches to the Map tab, frames the find and opens its pin. It only appears when the scan has a position.
  - It stays until the farmer taps or closes it.
- **What raises it:** only robot scans with status `disease`. Healthy scans, "no leaf found", and the farmer's own
  Lens scans don't (`RobotController.receiveDetection` in
  [robot_controller.dart](../flutter_app/lib/state/robot_controller.dart)).
- **Repeats:** with auto-scan on, the same sick plant would alert every scan. The same disease alerts again only
  after **5 minutes**, unless the farmer pressed **Scan leaves now** and is waiting for the result. A different disease
  always alerts.
- **Latest-scan card** on the Field tab: tapping a robot scan now opens that scan (it used to open Lens).
- **Limit:** in-app only. No notification while the app is closed (that would need Firebase Cloud Messaging; see section 6).

### 2.2 Robot position, simulated route, photo-folder camera (objectives 1 and 3)

The rover has **no GPS module**. Its position comes from the Pi's settings:

- **Fixed (default):** `ROBOT_LATITUDE` / `ROBOT_LONGITUDE`. The defaults are a spot in **Mumbai**: if they are not set
  to the field, the robot and all its finds appear far from the field on the map.
- **Simulated route:** `SIMULATE_ROUTE=true` drives a lawnmower pattern along crop rows around that spot (6 rows of
  48 m, 7 m apart, 0.8 m/s by default; `ROUTE_*` settings). The position follows the clock, so a restart doesn't reset it.
  The app labels it "AgriBot, on its demo route" and "The route is simulated until the rover has GPS".
- **Where it is sent:** `status()["location"]` in every heartbeat (the app's robot marker), every reading, and every
  scan (taken at capture time, so finds are pinned where they were "seen"). Code: `position()` and `location()` in
  [agribot_service.py](../pi/agribot_service.py), the route maths in [route.py](../pi/agribot/route.py).
- **`CAMERA=folder`:** scans the photos in `CAMERA_FOLDER` (default `ai/test_images`) one after another in place of a
  camera ([vision.py](../pi/agribot/vision.py), class `Camera`). The Drive screen's live view keeps showing the
  current photo instead of flicking through them.
- **Verified live on a laptop:** with the folder camera, the simulated route at the test field, and auto-scan every 8 s, six
  scans arrived about 6 m apart along a row (four diseases at 94–97 % confidence) and the backend recorded the route.
- The teammate's drive, arm, ESP32 and sensor code was not touched.

### 2.3 The assistant (objective 2)

- **Model order** ([llm.js](../backend/src/services/llm.js)): `gemini:gemini-3.5-flash` → `groq:openai/gpt-oss-120b`
  → `groq:openai/gpt-oss-20b`. A provider without a key is skipped. The order can be changed without code with
  `LLM_MODELS` (section 4.2).
- **When it moves to the next model:** rate limit (429), model withdrawn (404), server error or overload (5xx),
  timeout, empty answer, or Groq's `tool_use_failed` (the model wrote a broken tool call). It does **not** move on for
  a bad key (401) or a bad request (400).
- **Timeouts and pauses:** 8 s per model while another can take over (healthy answers take 1–3 s); 45 s for the last.
  A model is skipped for **1 minute** after a rate limit and **5 minutes** after an overload or timeout, so a struggling
  Gemini delays at most about one question in five minutes.
- **Gemini thought signatures:** Gemini 3 tags each tool call with a signature that must be sent back unchanged.
  The code keeps them for Gemini and strips them for Groq. If an answer moves to Groq part-way, the rest of it stays on Groq.
- **Answers:** markdown is stripped before the reply reaches the app ([assistant.js](../backend/src/services/assistant.js),
  `plainReply`). Spray doses come only from the TNAU table, with the total for the farmer's field, e.g.
  "Cyazofamid 34.5% SC: 80 ml per acre (216 ml for 2.7 acres)".
- **Voice** ([voice.dart](../flutter_app/lib/services/voice.dart)):
  - **Speaking:** each language tries its own voice first. Marathi falls back to the Hindi voice (same script). The
    farmer gets a one-time message saying how to install the missing voice. If there is no voice at all, it shows a
    message instead of reading the text in English.
  - **Listening:** if the phone's speech recogniser can't take Marathi or Hindi, the mic says so instead of producing
    English text.
- **Why Qwen was removed:** on Groq's free tier, `qwen/qwen3.8-27b` misspelled its tool calls in 2 of 6 tries
  (`get_d disease_forecast`, `<function(get_recent_scans>`), and it was rate-limited often.

### 2.4 Measured AI behaviour (10–11 December 2026, free keys)

| | Gemini (user's key) | Groq |
|---|---|---|
| Limit | **5 requests per minute** | **8,000 tokens per minute per model**, about 2 questions a minute each |
| What happened | Almost every Flash model answered 503 "high demand" or timed out. `gemini-3.5-flash` returned a correct tool call twice (1.2 s and 24.7 s). `gemini-2.5-flash` is closed to new keys (404). | `gpt-oss-120b` and `gpt-oss-20b` answered every live question correctly, in 1–6 s |
| Full answer end to end | **Never completed** while testing (overloaded) | Yes, all five test questions in all three languages |

One question takes 2–4 model requests (tool calls, then the answer). The questions used for testing and the
answers they got:

| Question | Data looked up | Answer |
|---|---|---|
| English: this week's disease risk and what to do | forecast, farm, TNAU | High leaf-curl risk; "yellow sticky traps (5 per acre)"; "Thiamethoxam 25 WG: 540 g for 2.7 acres" |
| Hindi: what did the robot find recently? | robot scans | The three diseases found, with confidence |
| Hindi: how big is my field, how old is the crop? | farm profile | 2.7 acres, 52 days |
| Marathi, with a Late Blight scan: what to spray and how much | TNAU | "Cyazofamid 34.5% SC: 80 ml per acre (216 ml for 2.7 acres)" |
| Marathi: temperature and humidity now | robot readings | 27.6 °C, 65 % |

All doses and trap counts match the TNAU table exactly.

---

## 3. Getting set up

### 3.1 Clone and install

```bash
git clone https://github.com/rayyanshaikh123/agribot.git
cd agribot
```

Then follow the README: **Backend Installation**, **Local MongoDB Setup**, **Environment Variables** and **Farmer App
Installation** (Flutter 3.47.1). Work happens directly on `main`.

### 3.2 Files that are not in git (ask Vyom for them)

These are git-ignored because of size or secrecy. Without them the app builds, but Lens and the Pi's detection don't work.

| File | Size | Where it goes | Used by |
|---|---|---|---|
| `best.pt` | 20 MB | `ai/models/weights/best.pt` | Training checkpoint; source for the exports |
| `best.onnx` | 38 MB | `ai/models/weights/best.onnx` on the laptop **and the Pi** | The Pi's detector (`MODEL_PATH`), the backend's photo scans |
| `agribot.tflite` | 19 MB | `flutter_app/assets/models/agribot.tflite` | Android AgriBot Lens (on-device) |
| `agribot.mlpackage.zip` | export-dependent | `flutter_app/assets/models/agribot.mlpackage.zip` | iOS AgriBot Lens (Core ML, on-device) |
| `backend/.env` | – | `backend/.env` | Local backend secrets (copy `.env.example`, ask for the values) |
| `pi/agribot.env` | – | On the Pi: `/etc/agribot.env` | The Pi service's settings and the robot key |

`best.onnx` and `agribot.tflite` can also be re-exported from `best.pt` with
[ai/scripts/export_onnx.py](../ai/scripts/export_onnx.py) and [ai/scripts/export_tflite.py](../ai/scripts/export_tflite.py).

**Never commit or paste keys** (`GEMINI_API_KEY`, `GROQ_API_KEY`, `ROBOT_INGEST_KEY`, `JWT_SECRET`, `MONGODB_URI`).

### 3.3 Run everything on a laptop

```bash
# 1. Backend (port 5000, local MongoDB)
cd backend
npm install
npm test            # expect 30 tests, all passing
npm start

# 2. Pi service on the laptop, as a demo robot (another terminal, from pi/)
#    Set these as environment variables (PowerShell: $env:NAME="value"):
#    AGRIBOT_ENV_FILE=/nonexistent  AGRIBOT_BACKEND_URL=http://127.0.0.1:5000
#    ROBOT_INGEST_KEY=<same as backend/.env>
#    CAMERA=folder  SIMULATE_ROUTE=true  ROBOT_LATITUDE=<field>  ROBOT_LONGITUDE=<field>
#    AUTO_SCAN_INTERVAL_SECONDS=30  SIMULATE_SENSORS=true  SENSOR_DEMO_MODE=true
#    BLE_ENABLED=false  DRIVE_ENABLED=false  GAMEPAD_ENABLED=false  DHT_BACKEND=none  RAIN_ENABLED=false
python -u agribot_service.py

# 3. App, pointed at the laptop: on the login screen set Server to http://<laptop-ip>:5000
cd flutter_app
flutter pub get
flutter run
```

### 3.4 Tests

| Part | Command | Expected (11 Dec 2026) |
|---|---|---|
| Backend | `cd backend && npm test` | 30 tests, all pass |
| Flutter | `cd flutter_app && flutter analyze && flutter test` | No issues; 43 tests pass |
| Pi | `cd pi && python -m unittest discover -s tests` | 161 tests. On **Windows only**, 1 error (`test_overlay_device_names_are_found`, a folder named `iio:device0` is not allowed on Windows). Passes on the Pi. |

CI (GitHub Actions) runs the backend, website, Flutter analyze/test and Pi syntax checks on every push to `main`.

---

## 4. Open work, in order

### 4.1 Redeploy the hosted backend (blocker, do first)

Needs someone with access to the Render account that owns `agribot-backend`.

1. Render → `agribot-backend` → **Manual Deploy → Deploy latest commit** from `main` (or check that auto-deploy is on for `main`).
2. Render → `agribot-backend` → **Environment**, add:
   - `GEMINI_API_KEY`: from aistudio.google.com/apikey
   - `GROQ_API_KEY`: from console.groq.com/keys
   - Check `MONGODB_URI`, `ROBOT_INGEST_KEY`, `JWT_SECRET` are still set.
3. Check each endpoint after the deploy:

```bash
curl https://agribot-egl8.onrender.com/api/health          # "database":"connected"
# Log in to get a token:
curl -X POST https://agribot-egl8.onrender.com/api/auth/login -H "Content-Type: application/json" \
     -d '{"email":"<account>","password":"<password>"}'
# With the token (Authorization: Bearer <token>), each of these must NOT say "Endpoint not found":
#   GET /api/farm
#   GET /api/assistant/status     -> "ready":true, "models":["gemini:...","groq:..."]
#   GET /api/robot/track?hours=1
#   GET /api/robot/detections?located=1&limit=5
```

4. In the app (default server), check:
   - the Field tab forecast
   - an Ask question in each language
   - drawing the field edge on the Map tab
   - the robot's route once the Pi is on

The free Render plan sleeps after 15 minutes without traffic; the first request then takes up to about a minute.
The Pi's heartbeat keeps it awake while the robot is on. Open the app a few minutes before presenting.

### 4.2 Decide the assistant's model order

Gemini is first because that was the request. On the free tier it was overloaded during every test (section 2.4),
so in practice Groq answers. The cost of keeping Gemini first is at most about 8 s on one question every 5 minutes.

- **Keep Gemini first:** nothing to do. Re-check Gemini closer to the demo (4.3).
- **Groq first, Gemini as backup:** no code change. Set this in Render's Environment (and `backend/.env` locally), then redeploy:

  ```text
  LLM_MODELS=groq:openai/gpt-oss-120b,groq:openai/gpt-oss-20b,gemini:gemini-3.5-flash
  ```

Gemini model names change often. List the ones a key can use with:
`curl -H "Authorization: Bearer $GEMINI_API_KEY" https://generativelanguage.googleapis.com/v1beta/openai/models`.

### 4.3 Live check of a full Gemini answer

The Gemini part (tool call → signature sent back → final answer) is covered by tests against a fake server, but has
**never completed against real Gemini** because it was overloaded. When it is less busy:

1. Locally, set `LLM_MODELS=gemini:gemini-3.5-flash` in `backend/.env` (Gemini only) and restart the backend.
2. Ask a question that needs data, e.g. "What disease risk is there on my farm this week?".
3. **Pass:** a sensible answer comes back, and the backend log has no `[llm] ... failed` lines.
   **Fail with HTTP 400 mentioning a thought signature:** the signature handling in `messagesFor()` in
   [llm.js](../backend/src/services/llm.js) needs fixing. Until then, put Groq first (4.2).
4. Remove the `LLM_MODELS` line again.

### 4.4 Set up the Pi for the demo

Settings live in `/etc/agribot.env` on the Pi (template: [pi/agribot.env.example](../pi/agribot.env.example)).
Restart the service after changing it. Hardware commissioning is in [COMMISSIONING.md](COMMISSIONING.md).

**Always:**

```text
ROBOT_LATITUDE=<the field's latitude>     # default is in Mumbai
ROBOT_LONGITUDE=<the field's longitude>
MODEL_PATH=../ai/models/weights/best.onnx  # copy best.onnx there (section 3.2)
AUTO_SCAN_INTERVAL_SECONDS=30              # template default is 900 (15 min), too slow for a demo
```

Use the field's centre, so the robot sits inside the field on the map: `latitude` / `longitude` from
`GET /api/farm` for the farmer's account (saved when the field is set or its edge is marked in the app), or read them
off Google Maps.

**Pick one setup:**

| Setup | Settings | Map shows |
|---|---|---|
| **Real rover outdoors** | `CAMERA=auto` | The robot parked at the configured spot (no GPS); every find pinned there |
| **Indoor demo, no camera or rover** | `CAMERA=folder`, `SIMULATE_ROUTE=true` | The robot driving rows; finds spread along its route (labelled simulated) |
| **Indoor demo with the demo farm** | Run `npm run seed:demo` first (section 5), then `CAMERA=folder`, `SIMULATE_ROUTE=true`, `AUTO_SCAN_INTERVAL_SECONDS=0` | A week of history on the demo field; a new find only when **Scan leaves now** is pressed |

With the real rover and no GPS, three scans of the same disease at the parked spot show up as an "outbreak" ring on
the map (three or more finds of the same disease within 15 m of each other). That is expected with a stationary robot.

**Check on the Pi:**
- `curl http://127.0.0.1:8000/status`: `capabilities.camera` is `picamera`, `usb` or `folder`; `model` is `true`;
  `location` is at the field.
- In the app: Robot tab shows online; Map tab shows the robot on the field.

### 4.5 Prepare the demo phone

- **Voices for reading answers aloud:** Settings → Text-to-speech → Speech Services by Google → Install voice data →
  **Marathi** and **Hindi**. Without Marathi, Marathi answers are read with the Hindi voice (the app says so once).
- **Speech input:** Settings → Google → Voice (or Gboard voice typing) → Languages → add **Marathi** and **Hindi**.
- Allow location (Map tab) and Bluetooth (Wi-Fi sharing with the robot) when asked.
- Test the mic and the speaker in all three languages on the Ask tab before the demo.

### 4.6 Build the demo APK

On a machine that has `flutter_app/assets/models/agribot.tflite` (section 3.2). Without it, Lens doesn't work.

```bash
cd flutter_app
flutter build apk --release
# Output: build/app/outputs/flutter-apk/app-release.apk
# Demo field without real GPS: add --dart-define=DEMO_FIELD=true
```

The app's default server is `https://agribot-egl8.onrender.com` (`API_URL` in
[config.dart](../flutter_app/lib/core/config.dart)); it can be changed on the login screen.
Optional: put the APK at `website/public/downloads/agribot.apk` to enable the website's download button.

---

## 5. Demo-day checklist

**Day before**
- [ ] Hosted backend redeployed and all endpoints checked (4.1)
- [ ] Model order decided; Gemini re-checked (4.2, 4.3)
- [ ] APK built with the model and installed on the demo phone (4.6)
- [ ] Phone voices and speech languages installed and tested (4.5)
- [ ] Pi: `best.onnx` copied, location set to the field, auto-scan set (4.4)
- [ ] Optional demo farm: sign up `demo@agribot.app` in the app, then `npm run seed:demo` in `backend` with
      `MONGODB_URI` pointing at the **dedicated demo** database. It prints the matching Pi settings.

**One hour before**
- [ ] Open the app so Render wakes up; check the Field tab forecast loads
- [ ] If using the demo farm, run `npm run seed:demo` again so "3 h ago" stays true (it replaces its own data)
- [ ] Turn on the Pi; Robot tab shows online; Map tab shows the robot on the field
- [ ] One test scan: the alert banner appears; **Map** opens the pin
- [ ] One question per language on the Ask tab, with voice

**Run order that shows all three objectives**
1. **Field tab:** this week's disease risk from the weather, crop age, what to do.
2. **Robot tab → Scan leaves now:** the photo, the diagnosis and the confidence. The **alert banner** drops in.
3. **Banner → Map:** satellite view, field edge, the find's pin, the robot's position and route, outbreak rings.
4. **Find pin → Ask AgriBot what to do:** the answer with the TNAU dose for the whole field.
5. **Ask tab:** switch to हिंदी and मराठी, ask by voice, the answer is read aloud.
6. **Lens tab:** scan a leaf on the phone itself (works offline).

---

## 6. Known limits and optional follow-ups

| Item | Detail | Effort |
|---|---|---|
| No push notification with the app closed | The alert works while the app is open. Closed-app alerts need Firebase Cloud Messaging (FCM) on the backend and the app. | Large; not needed for the demo |
| No GPS on the rover | Position is the configured spot or the simulated route. A GPS module would feed `position()` in `agribot_service.py`; nothing else needs to change. | Hardware |
| Gemini free tier | 5 requests a minute and often overloaded (2.4). Groq covers it. | Watch; see 4.2 |
| Groq free tier | 8,000 tokens a minute per model (about 2 questions a minute each, about 4 with both models). Fine for one person asking. | – |
| Gemini signature round trip | Tested only against a fake server (4.3). | Small |
| A new alert can't show over an open scan page | The scan page itself shows the newest scan live. | – |
| Assistant rate limit | 30 questions per IP every 10 minutes (protects the free AI quota). A busy demo room on one Wi-Fi shares it. | Change in `assistant.routes.js` if needed |
| Windows-only Pi test error | `iio:device0` folder name; fine on the Pi. | – |
| Soil moisture sensor | Prepared, not installed (COMMISSIONING.md section 6). | Hardware |
| pH probe and arm | Need the commissioning steps in COMMISSIONING.md before use. | Hardware |

---

## 7. Reference

### 7.1 Where the code for each objective lives

| Objective | App (Flutter) | Backend | Pi / AI |
|---|---|---|---|
| **1. Detection and alerts** | `lib/widgets/disease_alert.dart`, `lib/state/robot_controller.dart`, `lib/screens/scan_screen.dart`, `lib/screens/lens_screen.dart`, `lib/services/leaf_analyzer.dart` | `src/routes/robot.routes.js` (`POST /detections`, socket `robot:detection`), `src/services/detections.js` | `pi/agribot/vision.py`, `pi/agribot_service.py` (`scan()`), `ai/` |
| **2. Assistant** | `lib/screens/ask_screen.dart`, `lib/state/assistant_controller.dart`, `lib/services/voice.dart`, `lib/models/assistant.dart` | `src/services/llm.js`, `src/services/assistant.js` (prompt, tools), `src/routes/assistant.routes.js`, `src/data/treatments.js` (TNAU), `src/services/disease-risk.js`, `src/services/weather.js` | – |
| **3. Map** | `lib/screens/map_screen.dart`, `lib/widgets/field_map.dart` (Esri tiles), `lib/services/live_location.dart`, `lib/core/geo.dart` | `src/routes/farm.routes.js`, `src/routes/robot.routes.js` (`/track`, located detections), `src/services/track.js`, `src/services/robot-presence.js` | `pi/agribot/route.py`, `position()` in `pi/agribot_service.py` |

Flutter paths are under `flutter_app/`, backend paths under `backend/`.

### 7.2 New and changed settings

| Setting | Where | Default | Meaning |
|---|---|---|---|
| `GEMINI_API_KEY` | backend | – | Gemini key; without it Gemini is skipped |
| `GROQ_API_KEY` | backend | – | Groq key; without it Groq is skipped |
| `LLM_MODELS` | backend | `groq:openai/gpt-oss-120b,groq:openai/gpt-oss-20b,gemini:gemini-3.5-flash` | Model order, `provider:model` (providers: `gemini`, `groq`, `ollama`) |
| `ROBOT_LATITUDE` / `ROBOT_LONGITUDE` | Pi | 19.047838 / 72.872712 (Mumbai) | Where the robot is |
| `SIMULATE_ROUTE` | Pi | `false` | Drive a simulated route around that spot |
| `ROUTE_ROWS`, `ROUTE_ROW_LENGTH`, `ROUTE_ROW_GAP`, `ROUTE_SPEED`, `ROUTE_BEARING` | Pi | 6, 48 m, 7 m, 0.8 m/s, 90° | Shape of the simulated route |
| `CAMERA` | Pi | `auto` | `auto`, `picamera`, `usb`, `folder` or `none` |
| `CAMERA_FOLDER` | Pi | `ai/test_images` | Photos for `CAMERA=folder` |
| `AUTO_SCAN_INTERVAL_SECONDS` | Pi | `0` in code, `900` in the template | Scan every N seconds (0 = only when the app asks) |

### 7.3 The AI model (for the college report)

- **Model:** YOLO26s (Ultralytics 8.4.55) object detection, 5 classes (Bacterial Spot, Early Blight, Healthy,
  Late Blight, Yellow Leaf Curl Virus). About 9.95 M parameters, end-to-end NMS-free head, 640 px input.
- **Training:** Roboflow Train, September 2026, up to 300 epochs with early stopping (patience 10), batch 31,
  about 77 minutes. Best epoch 170: precision 0.861, recall 0.689, mAP50 0.765, mAP50-95 0.650.
- **Dataset:** "Tomato Leaf Disease" by Bryan on Roboflow Universe
  (`universe.roboflow.com/bryan-b56jm/tomato-leaf-disease-ssoha`), about 4.1k images, CC BY 4.0. Five of its
  classes were used.
- **Deployment:** `best.onnx` (ONNX Runtime) on the Pi and the backend; `agribot.tflite` (float16) on the phone.
- **Not machine learning:** the disease forecast (Hutton Criteria, TOMCAST and weather rules on Open-Meteo data),
  the leaf severity percentage (colour thresholds), and the assistant (a hosted language model calling the app's own
  data tools; doses only from the TNAU table).

### 7.4 Other docs

- [README.md](../README.md): setup, APIs, hosting, troubleshooting, the demo farm
- [COMMISSIONING.md](COMMISSIONING.md): Pi and ESP32 wiring, DHT22, drive test, pH probe, arm
- [PINOUT.md](PINOUT.md): the pin map
- [flutter_app/README.md](../flutter_app/README.md): building the app from a fresh clone

// Server-side tomato leaf detection with the exported YOLO ONNX model, mirroring
// pi/agribot/vision.py. Used for photos sent from browsers (the phone app runs the
// model on-device). onnxruntime-node and sharp are optional dependencies, loaded on first use.
const fs = require('fs');
const path = require('path');

const DEFAULT_MODEL = path.resolve(__dirname, '../../../ai/models/weights/best.onnx');
// Fallback only; the names embedded in the model's metadata win.
const DEFAULT_NAMES = ['Bacterial Spot', 'Early Blight', 'Healthy', 'Late Blight', 'Yellow Leaf Curl Virus'];
const CONFIDENCE = 0.35;
const IOU = 0.45;
const SIZE = 640;

let loading = null;

class DetectorUnavailableError extends Error {}

// Ultralytics stores class names as a Python dict string, e.g. "{0: 'Bacterial Spot', ...}".
function readNames(modelPath) {
  const text = fs.readFileSync(modelPath).toString('latin1');
  const dict = text.match(/\{0: '[^}]*\}/)?.[0];
  if (!dict) return DEFAULT_NAMES;
  const names = [];
  for (const [, id, name] of dict.matchAll(/(\d+): '([^']*)'/g)) names[Number(id)] = name;
  return names.length ? names : DEFAULT_NAMES;
}

function load() {
  loading ??= (async () => {
    let ort;
    let sharp;
    try {
      ort = require('onnxruntime-node');
      sharp = require('sharp');
    } catch {
      throw new DetectorUnavailableError('Server-side scanning is not installed. Run "npm install" in backend (onnxruntime-node and sharp).');
    }
    const modelPath = path.resolve(process.env.MODEL_PATH || DEFAULT_MODEL);
    if (!fs.existsSync(modelPath)) throw new DetectorUnavailableError(`Model not found at ${modelPath}. Export it with ai/scripts/export_onnx.py.`);
    const session = await ort.InferenceSession.create(modelPath, { graphOptimizationLevel: 'all', executionProviders: ['cpu'] });
    return { ort, sharp, session, names: readNames(modelPath) };
  })();
  // A failed load is retried on the next request (e.g. after the model is copied in).
  loading.catch(() => { loading = null; });
  return loading;
}

function iou(a, b) {
  const w = Math.max(0, Math.min(a[2], b[2]) - Math.max(a[0], b[0]));
  const h = Math.max(0, Math.min(a[3], b[3]) - Math.max(a[1], b[1]));
  const inter = w * h;
  return inter / ((a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter + 1e-9);
}

// Candidate boxes in letterbox pixels: [x1, y1, x2, y2, score, classId].
function candidates(output) {
  const [, rows, cols] = output.dims;
  const data = output.data;
  const out = [];
  if (cols === 6) { // end-to-end export (NMS-free head): rows of x1, y1, x2, y2, score, class
    for (let i = 0; i < rows; i += 1) {
      const o = i * 6;
      if (data[o + 4] >= CONFIDENCE) out.push([data[o], data[o + 1], data[o + 2], data[o + 3], data[o + 4], Math.round(data[o + 5])]);
    }
    return out;
  }
  // Standard export: (4 + classes) x anchors with centre/size boxes; needs class-aware NMS.
  const anchors = cols;
  const classes = rows - 4;
  for (let a = 0; a < anchors; a += 1) {
    let best = 0;
    let cls = 0;
    for (let c = 0; c < classes; c += 1) {
      const s = data[(4 + c) * anchors + a];
      if (s > best) { best = s; cls = c; }
    }
    if (best < CONFIDENCE) continue;
    const cx = data[a]; const cy = data[anchors + a]; const w = data[2 * anchors + a]; const h = data[3 * anchors + a];
    out.push([cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2, best, cls]);
  }
  out.sort((p, q) => q[4] - p[4]);
  const kept = [];
  for (const box of out) {
    if (kept.every((k) => k[5] !== box[5] || iou(k, box) <= IOU)) kept.push(box);
    if (kept.length === 100) break;
  }
  return kept;
}

function summarize(detections) {
  if (!detections.length) return { status: 'none', label: 'No leaves detected', confidence: 0 };
  const diseased = detections.filter((d) => d.label !== 'Healthy');
  const top = diseased[0] ?? detections[0];
  return { status: diseased.length ? 'disease' : 'healthy', label: top.label, confidence: top.confidence };
}

// Detects leaves in an image buffer (JPEG/PNG/WebP). Boxes are in original-image pixels.
async function detect(buffer) {
  const { ort, sharp, session, names } = await load();
  let meta;
  try {
    meta = await sharp(buffer).metadata();
  } catch {
    throw new Error('The file is not a readable image.');
  }
  const rotated = (meta.orientation ?? 1) >= 5; // EXIF orientations 5-8 swap width and height
  const width = rotated ? meta.height : meta.width;
  const height = rotated ? meta.width : meta.height;
  const scale = Math.min(SIZE / width, SIZE / height);
  const padX = Math.floor((SIZE - Math.round(width * scale)) / 2);
  const padY = Math.floor((SIZE - Math.round(height * scale)) / 2);

  const { data } = await sharp(buffer)
    .rotate()
    .resize(SIZE, SIZE, { fit: 'contain', background: { r: 114, g: 114, b: 114 } })
    .removeAlpha()
    .raw()
    .toBuffer({ resolveWithObject: true });
  const plane = SIZE * SIZE;
  const input = new Float32Array(3 * plane);
  for (let i = 0; i < plane; i += 1) { // HWC RGB bytes -> CHW floats in 0..1
    input[i] = data[i * 3] / 255;
    input[plane + i] = data[i * 3 + 1] / 255;
    input[2 * plane + i] = data[i * 3 + 2] / 255;
  }

  const started = process.hrtime.bigint();
  const results = await session.run({ [session.inputNames[0]]: new ort.Tensor('float32', input, [1, 3, SIZE, SIZE]) });
  const inferenceMs = Math.round(Number(process.hrtime.bigint() - started) / 1e6);

  const clampX = (v) => Math.min(Math.max((v - padX) / scale, 0), width);
  const clampY = (v) => Math.min(Math.max((v - padY) / scale, 0), height);
  const detections = candidates(results[session.outputNames[0]])
    .map(([x1, y1, x2, y2, score, cls]) => ({
      classId: cls,
      label: names[cls] ?? `class_${cls}`,
      confidence: Math.round(score * 10000) / 10000,
      box: [clampX(x1), clampY(y1), clampX(x2), clampY(y2)].map(Math.round),
    }))
    .sort((a, b) => b.confidence - a.confidence);
  return { summary: summarize(detections), detections, width, height, inferenceMs };
}

module.exports = { detect, summarize, DetectorUnavailableError };

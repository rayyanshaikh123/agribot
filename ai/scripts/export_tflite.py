#!/usr/bin/env python3
"""Export the trained YOLO weights to TFLite (LiteRT) for AgriBot Lens in the phone app.

The app runs the model on the phone with the ultralytics_yolo Flutter plugin, so scans
work offline. Run from the ai/ directory with the venv active (TensorFlow is installed
automatically on first run, about 400 MB):

    python scripts/export_tflite.py                 # models/weights/best.pt -> app asset
    python scripts/export_tflite.py path/to/best.pt

Ultralytics' direct LiteRT export only runs on Linux and macOS, so this goes through the
TensorFlow SavedModel export, which also works on Windows. The model keeps raw outputs
(nms=None) and the plugin runs NMS on the phone. Class names and the task are embedded
in the .tflite, so the app reads them from the file.
"""

import argparse
import os
import shutil
import tempfile
from pathlib import Path

from ultralytics import YOLO

AI_ROOT = Path(__file__).resolve().parent.parent
APP_MODEL = AI_ROOT.parent / "flutter_app" / "assets" / "models" / "agribot.tflite"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("weights", nargs="?", default=str(AI_ROOT / "models" / "weights" / "best.pt"))
    parser.add_argument("--imgsz", type=int, default=640, help="Input size; must match training (default 640).")
    parser.add_argument("--fp32", action="store_true", help="Ship the float32 model instead of float16 (twice the size).")
    args = parser.parse_args()

    # Export from a temporary copy, working inside the temp folder: the SavedModel export
    # also writes an ONNX file next to the weights (which would overwrite the Pi's best.onnx)
    # and a calibration file into the working directory.
    cwd = Path.cwd()
    with tempfile.TemporaryDirectory() as tmp:
        weights = Path(tmp) / "best.pt"
        shutil.copy2(Path(args.weights).resolve(), weights)
        os.chdir(tmp)
        try:
            model = YOLO(str(weights))
            print(f"Classes: {model.names}")
            saved_model = Path(model.export(format="saved_model", nms=None, imgsz=args.imgsz)).resolve()
            tflite = saved_model / f"best_{'float32' if args.fp32 else 'float16'}.tflite"
            APP_MODEL.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(tflite, APP_MODEL)
        finally:
            os.chdir(cwd)

    print(f"\nExported: {APP_MODEL} ({APP_MODEL.stat().st_size / 1e6:.1f} MB)")
    print("Rebuild the Flutter app to bundle it.")


if __name__ == "__main__":
    main()

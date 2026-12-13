#!/usr/bin/env python3
"""Export the trained YOLO weights to ONNX for the Raspberry Pi service.

The Pi runs the model with ONNX Runtime only (no PyTorch), which is far
lighter. Run from the ai/ directory with the venv active:

    python scripts/export_onnx.py                  # models/weights/best.pt -> best.onnx
    python scripts/export_onnx.py path/to/best.pt --imgsz 640

Then copy the .onnx file to the same path on the Pi
(AgriBot-Smart_Farming/ai/models/weights/best.onnx).
"""

import argparse
import os
import shutil
import tempfile
from pathlib import Path

AI_ROOT = Path(__file__).resolve().parent.parent


def export_onnx(weights, *, imgsz=640, opset=17):
    """Export an existing checkpoint in isolation and replace the ONNX atomically."""
    weights = Path(weights).expanduser().resolve()
    if not weights.is_file() or weights.suffix != ".pt" or not weights.stat().st_size:
        raise ValueError("Provide an existing nonempty trained .pt file; no model will be downloaded.")
    if imgsz < 32 or imgsz % 32 or opset < 13:
        raise ValueError("imgsz must be a positive multiple of 32; opset must be at least 13.")
    destination = weights.with_suffix(".onnx")
    if destination.is_symlink() or (destination.exists() and not destination.is_file()):
        raise ValueError("The ONNX destination must be a regular file.")
    from ultralytics import YOLO

    previous = Path.cwd()
    staged = None
    try:
        with tempfile.TemporaryDirectory(prefix="agribot-onnx-") as directory:
            workspace = Path(directory).resolve()
            copied = workspace / "best.pt"
            shutil.copy2(weights, copied)
            os.chdir(workspace)
            try:
                model = YOLO(str(copied))
                print(f"Classes: {model.names}")
                exported = Path(model.export(format="onnx", imgsz=imgsz, opset=opset, simplify=True, dynamic=False)).resolve()
                if not exported.is_relative_to(workspace) or exported.suffix != ".onnx" or not exported.is_file() or not exported.stat().st_size:
                    raise ValueError("The exporter must produce a nonempty ONNX file inside its temporary workspace.")
                with tempfile.NamedTemporaryFile(prefix=".onnx-", suffix=".tmp", dir=destination.parent, delete=False) as temp:
                    staged = Path(temp.name)
                shutil.copyfile(exported, staged)
                staged.replace(destination)
            finally:
                os.chdir(previous)
    finally:
        if staged is not None:
            staged.unlink(missing_ok=True)
    return destination


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("weights", nargs="?", default=str(AI_ROOT / "models" / "weights" / "best.pt"))
    parser.add_argument("--imgsz", type=int, default=640, help="Input size; must match training (default 640).")
    parser.add_argument("--opset", type=int, default=17, help="ONNX opset (default 17 for Pi runtime compatibility).")
    args = parser.parse_args()

    # Static shape + simplify keeps the graph small and fast on the Pi CPU.
    output = export_onnx(args.weights, imgsz=args.imgsz, opset=args.opset)
    print(f"\nExported: {output}\nCopy it to the Pi at ai/models/weights/best.onnx")


if __name__ == "__main__":
    main()

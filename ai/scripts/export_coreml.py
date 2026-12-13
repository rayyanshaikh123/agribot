#!/usr/bin/env python3
"""Export existing trained weights for iOS AgriBot Lens.

Run on macOS with the AI export dependencies installed:
    python scripts/export_coreml.py [models/weights/best.pt]

The complete Core ML package, including metadata and weights, is bundled as
assets/models/agribot.mlpackage.zip. Exporting does not verify device inference.
"""

import argparse
import json
import os
import shutil
import tempfile
import zipfile
from pathlib import Path, PurePosixPath

AI_ROOT = Path(__file__).resolve().parent.parent
APP_MODEL = AI_ROOT.parent / "flutter_app/assets/models/agribot.mlpackage.zip"
ARCHIVE_ROOT = "agribot.mlpackage"


def validate_package(package):
    """Validate package structure without importing Core ML or Ultralytics."""
    package = Path(package)
    if package.is_symlink() or not package.is_dir() or package.suffix != ".mlpackage":
        raise ValueError("The exporter must return a .mlpackage directory.")
    entries = sorted(package.rglob("*"))
    if any(p.is_symlink() or not (p.is_file() or p.is_dir()) for p in entries):
        raise ValueError("Core ML packages must contain regular files and directories, without symlinks.")
    manifest_path = package / "Manifest.json"
    data = package / "Data"
    if not manifest_path.is_file() or not data.is_dir():
        raise ValueError("Core ML package needs Manifest.json and Data/.")
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise ValueError("Core ML Manifest.json must be readable JSON.") from error
    if not isinstance(manifest, dict):
        raise ValueError("Core ML Manifest.json must be an object.")
    items = manifest.get("itemInfoEntries")
    root_id = manifest.get("rootModelIdentifier")
    if not isinstance(items, dict) or not isinstance(root_id, str) or root_id not in items:
        raise ValueError("Core ML manifest must identify its root model.")
    for item in items.values():
        name = item.get("path") if isinstance(item, dict) else None
        if not isinstance(name, str) or not name or "\\" in name or ":" in name:
            raise ValueError("Core ML manifest entries need relative Data/ paths.")
        relative = PurePosixPath(name)
        if relative.is_absolute() or any(part in (".", "..") for part in name.split("/")):
            raise ValueError("Core ML manifest paths must stay inside Data/.")
        if not (data / name).exists():
            raise ValueError(f"Core ML package is missing a manifest entry: {name}")
    model = data / items[root_id]["path"]
    if not model.is_file() or model.suffix != ".mlmodel" or model.stat().st_size == 0:
        raise ValueError("Core ML root model must be a nonempty .mlmodel file inside Data/.")
    return package


def package_model(package, destination):
    """Atomically replace destination only after the complete ZIP is valid."""
    package = validate_package(package)
    destination = Path(destination)
    if destination.is_symlink():
        raise ValueError("The destination must not be a symlink.")
    destination = destination.resolve()
    if not destination.name.endswith(".mlpackage.zip"):
        raise ValueError("The destination must end in .mlpackage.zip.")
    if destination.exists() and not destination.is_file():
        raise ValueError("The destination must be a file.")
    destination.parent.mkdir(parents=True, exist_ok=True)
    staged = None
    try:
        with tempfile.NamedTemporaryFile(prefix=".coreml-", suffix=".zip", dir=destination.parent, delete=False) as temp:
            staged = Path(temp.name)
        with zipfile.ZipFile(staged, "w", compression=zipfile.ZIP_DEFLATED, allowZip64=False) as archive:
            archive.write(package, ARCHIVE_ROOT + "/")
            for entry in sorted(package.rglob("*")):
                archive.write(entry, (Path(ARCHIVE_ROOT) / entry.relative_to(package)).as_posix())
        with zipfile.ZipFile(staged) as archive:
            if archive.testzip() is not None:
                raise ValueError("The generated Core ML ZIP failed its integrity check.")
        staged.replace(destination)
        return destination
    finally:
        if staged is not None:
            staged.unlink(missing_ok=True)


def export_coreml(weights, destination=APP_MODEL, imgsz=640, *, yolo_factory=None):
    """Export a temporary copy; never modify weights or sibling ONNX exports."""
    weights = Path(weights).expanduser().resolve()
    destination = Path(destination).expanduser()
    if destination.is_symlink():
        raise ValueError("The destination must not be a symlink.")
    destination = destination.resolve()
    if not weights.is_file() or weights.suffix != ".pt" or weights.stat().st_size == 0:
        raise ValueError("Provide an existing, nonempty trained .pt file; no model will be downloaded.")
    if isinstance(imgsz, bool) or not isinstance(imgsz, int) or imgsz < 32 or imgsz % 32:
        raise ValueError("imgsz must be a positive multiple of 32 (default 640).")
    if not destination.name.endswith(".mlpackage.zip") or (destination.exists() and not destination.is_file()):
        raise ValueError("The destination must be a .mlpackage.zip file.")
    if yolo_factory is None:
        from ultralytics import YOLO

        yolo_factory = YOLO
    previous = Path.cwd()
    with tempfile.TemporaryDirectory(prefix="agribot-coreml-") as directory:
        workspace = Path(directory).resolve()
        copied_weights = workspace / "best.pt"
        shutil.copy2(weights, copied_weights)
        os.chdir(workspace)
        try:
            result = yolo_factory(str(copied_weights)).export(format="coreml", imgsz=imgsz, nms=False)
            if not isinstance(result, (str, os.PathLike)):
                raise ValueError("The exporter did not return a package path.")
            exported = Path(result)
            if exported.is_symlink():
                raise ValueError("The exporter returned a symlink instead of a package.")
            exported = exported.resolve()
            if not exported.is_relative_to(workspace):
                raise ValueError("The exported package must remain inside the temporary workspace.")
            return package_model(exported, destination)
        finally:
            os.chdir(previous)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("weights", nargs="?", default=str(AI_ROOT / "models/weights/best.pt"))
    parser.add_argument("--imgsz", type=int, default=640, help="Training input size, a multiple of 32 (default 640).")
    args = parser.parse_args()
    try:
        output = export_coreml(args.weights, imgsz=args.imgsz)
    except (OSError, ValueError, ImportError, zipfile.LargeZipFile) as error:
        parser.exit(1, f"Core ML export failed: {error}\n")
    print(f"Exported: {output} ({output.stat().st_size / 1e6:.1f} MB)")
    print("Rebuild the iOS app to bundle it; verify model loading and predictions on the device.")


if __name__ == "__main__":
    main()

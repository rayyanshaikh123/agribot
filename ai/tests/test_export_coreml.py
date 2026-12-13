"""Core ML export contract tests; no ML dependencies or real models required."""

import importlib.util
import json
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/export_coreml.py"
SPEC = importlib.util.spec_from_file_location("export_coreml", SCRIPT)
exporter = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(exporter)


def make_package(root):
    package = root / "best.mlpackage"
    model = package / "Data/com.apple.CoreML/model.mlmodel"
    model.parent.mkdir(parents=True)
    model.write_bytes(b"test-model-protobuf-placeholder")
    weights = model.parent / "weights/weight.bin"
    weights.parent.mkdir()
    weights.write_bytes(b"all-original-weights")
    manifest = {
        "fileFormatVersion": "1.0.0",
        "rootModelIdentifier": "model-id",
        "itemInfoEntries": {
            "model-id": {"path": "com.apple.CoreML/model.mlmodel", "name": "model.mlmodel"},
            "weights-id": {"path": "com.apple.CoreML/weights", "name": "weights"},
        },
    }
    (package / "Manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
    (package / "export-metadata.json").write_text('{"task":"detect","names":["Healthy"]}', encoding="utf-8")
    return package


class ExportCoremlTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.weights = self.root / "trained.pt"
        self.weights.write_bytes(b"trained-checkpoint-placeholder")
        self.output = self.root / "assets/agribot.mlpackage.zip"

    def seed_output(self):
        self.output.parent.mkdir()
        self.output.write_bytes(b"existing-good-output")

    def test_package_preserves_full_tree_and_metadata_under_one_root(self):
        package = make_package(self.root)
        expected = {p.relative_to(package).as_posix(): p.read_bytes() for p in package.rglob("*") if p.is_file()}
        result = exporter.package_model(package, self.output)
        self.assertEqual(result, self.output)
        with zipfile.ZipFile(result) as archive:
            self.assertIsNone(archive.testzip())
            self.assertTrue(all(name.startswith("agribot.mlpackage/") for name in archive.namelist()))
            self.assertTrue(all(item.compress_type in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED) for item in archive.infolist()))
            for name, contents in expected.items():
                self.assertEqual(archive.read("agribot.mlpackage/" + name), contents)
            restored = self.root / "restored"
            archive.extractall(restored)
        exporter.validate_package(restored / "agribot.mlpackage")
        self.assertEqual(list(self.output.parent.glob(".coreml-*")), [])

    def test_missing_manifest_or_data_and_invalid_json_are_rejected(self):
        for malformed in ("manifest", "data", "json"):
            with self.subTest(malformed=malformed):
                folder = self.root / malformed
                folder.mkdir()
                package = make_package(folder)
                if malformed == "manifest":
                    (package / "Manifest.json").unlink()
                elif malformed == "data":
                    (package / "Data").rename(package / "Other")
                else:
                    (package / "Manifest.json").write_text("{broken")
                with self.assertRaises(ValueError):
                    exporter.package_model(package, self.output)
                self.assertFalse(self.output.exists())

    def test_manifest_cannot_reference_missing_or_escaping_model(self):
        package = make_package(self.root)
        manifest_path = package / "Manifest.json"
        for name in ("../outside.mlmodel", "/outside.mlmodel", "C:/outside.mlmodel", "missing.mlmodel"):
            with self.subTest(name=name):
                manifest = json.loads(manifest_path.read_text())
                manifest["itemInfoEntries"]["model-id"]["path"] = name
                manifest_path.write_text(json.dumps(manifest))
                with self.assertRaises(ValueError):
                    exporter.validate_package(package)

    def test_symlink_inside_package_is_rejected(self):
        package = make_package(self.root)
        (package / "external-link").symlink_to(self.weights)
        with self.assertRaisesRegex(ValueError, "symlinks"):
            exporter.validate_package(package)

    def test_invalid_input_fails_before_loading_ml(self):
        for weights, size in ((self.root / "missing.pt", 640), (self.weights, 641), (self.weights, 0)):
            with self.subTest(weights=weights, size=size):
                with self.assertRaises(ValueError):
                    exporter.export_coreml(weights, self.output, size, yolo_factory=lambda _: self.fail("ML should not load"))
        self.weights.write_bytes(b"")
        with self.assertRaises(ValueError):
            exporter.export_coreml(self.weights, self.output, yolo_factory=lambda _: self.fail("ML should not load"))

    def test_export_uses_isolated_copy_and_required_options(self):
        original_cwd = Path.cwd()
        observed = {}
        source = self.weights

        class FakeModel:
            def __init__(self, path):
                copied = Path(path)
                observed["workspace"] = Path.cwd()
                self.assertions = (copied != source, copied.parent == Path.cwd(), copied.read_bytes() == source.read_bytes())
                observed["copy_checks"] = self.assertions

            def export(self, **options):
                observed["options"] = options
                Path("best.onnx").write_bytes(b"temporary-sibling")
                return make_package(Path.cwd()).name

        self.seed_output()
        exporter.export_coreml(self.weights, self.output, yolo_factory=FakeModel)
        self.assertEqual(observed["copy_checks"], (True, True, True))
        self.assertEqual(observed["options"], {"format": "coreml", "imgsz": 640, "nms": False})
        self.assertEqual(Path.cwd(), original_cwd)
        self.assertFalse(observed["workspace"].exists())
        self.assertEqual(self.weights.read_bytes(), b"trained-checkpoint-placeholder")
        self.assertFalse((self.root / "best.onnx").exists())
        self.assertTrue(zipfile.is_zipfile(self.output))

    def test_external_package_is_rejected_without_clobbering_output(self):
        external = make_package(self.root)
        self.seed_output()
        original_cwd = Path.cwd()

        class ExternalModel:
            def __init__(self, _):
                pass

            def export(self, **_):
                return external

        with self.assertRaisesRegex(ValueError, "temporary workspace"):
            exporter.export_coreml(self.weights, self.output, yolo_factory=ExternalModel)
        self.assertEqual(Path.cwd(), original_cwd)
        self.assertEqual(self.output.read_bytes(), b"existing-good-output")

    def test_export_failure_restores_cwd_and_preserves_existing_output(self):
        self.seed_output()
        original_cwd = Path.cwd()

        class FailedModel:
            def __init__(self, _):
                pass

            def export(self, **_):
                raise RuntimeError("export failed")

        with self.assertRaisesRegex(RuntimeError, "export failed"):
            exporter.export_coreml(self.weights, self.output, yolo_factory=FailedModel)
        self.assertEqual(Path.cwd(), original_cwd)
        self.assertEqual(self.output.read_bytes(), b"existing-good-output")

    def test_packaging_failure_preserves_output_and_cleans_partial_zip(self):
        package = make_package(self.root)
        self.seed_output()
        with patch.object(exporter.zipfile.ZipFile, "write", side_effect=OSError("disk full")):
            with self.assertRaisesRegex(OSError, "disk full"):
                exporter.package_model(package, self.output)
        self.assertEqual(self.output.read_bytes(), b"existing-good-output")
        self.assertEqual(list(self.output.parent.glob(".coreml-*")), [])


if __name__ == "__main__":
    unittest.main()

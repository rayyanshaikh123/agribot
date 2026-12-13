import 'package:agribot/services/leaf_analyzer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _ManifestBundle extends CachingAssetBundle {
  _ManifestBundle(this.assets);
  final List<String> assets;

  @override
  Future<ByteData> load(String key) async {
    if (key != 'AssetManifest.bin') throw FlutterError('Missing asset: $key');
    return const StandardMessageCodec().encodeMessage({
      for (final asset in assets) asset: [{'asset': asset}],
    })!;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('mobile model formats match each platform', () {
    expect(lensModelForPlatform(TargetPlatform.android), 'assets/models/agribot.tflite');
    expect(lensModelForPlatform(TargetPlatform.iOS), 'assets/models/agribot.mlpackage.zip');
  });

  test('missing model is reported separately for each platform', () async {
    final bundle = _ManifestBundle([kLensModel]);
    expect(await lensModelBundled(bundle: bundle, modelPath: kLensModel), isTrue);
    expect(await lensModelBundled(bundle: bundle, modelPath: kLensCoreMlModel), isFalse);
  });
}

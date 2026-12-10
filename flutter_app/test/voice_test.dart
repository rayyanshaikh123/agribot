// Which voice reads each language, and what the farmer is told when the phone lacks one.
import 'package:agribot/models/assistant.dart';
import 'package:agribot/services/voice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Every language tries its own voice first; only Marathi falls back to Hindi', () {
    for (final lang in AssistantLang.values) {
      expect(kVoiceFallbacks[lang]!.first, lang.ttsLocale);
    }
    expect(kVoiceFallbacks[AssistantLang.mr], ['mr-IN', 'hi-IN']);
    expect(kVoiceFallbacks[AssistantLang.hi], ['hi-IN']); // never Hindi in an English voice
  });

  test('The farmer hears why a voice was swapped or missing', () {
    expect(voiceNotice(AssistantLang.mr, 'mr-IN'), isNull);
    expect(voiceNotice(AssistantLang.mr, 'hi-IN'), contains('Hindi voice'));
    expect(voiceNotice(AssistantLang.mr, null), contains('no Marathi voice'));
    expect(voiceNotice(AssistantLang.hi, null), contains('no Hindi voice'));
    expect(voiceNotice(AssistantLang.en, 'en-US'), isNull); // another English accent is fine
  });

  test('Speech input in a language the recogniser lists, or when it lists nothing', () {
    expect(recognises(['en_IN', 'hi_IN', 'mr_IN'], AssistantLang.mr), isTrue);
    expect(recognises(['en-US', 'mr-IN'], AssistantLang.mr), isTrue);
    expect(recognises(['en_US', 'hi_IN'], AssistantLang.mr), isFalse);
    expect(recognises(['en_US'], AssistantLang.hi), isFalse);
    expect(recognises(['en_GB'], AssistantLang.en), isTrue);
    expect(recognises([], AssistantLang.mr), isTrue);
  });
}

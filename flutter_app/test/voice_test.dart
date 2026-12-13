// Which voice reads each language, and what the farmer is told when the phone lacks one.
import 'package:agribot/models/assistant.dart';
import 'package:agribot/services/voice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
  test('guidance follows platform and recognition selects a listed locale', () {
    final ios = voiceNotice(AssistantLang.mr, 'hi-IN', platform: TargetPlatform.iOS, web: false)!;
    expect(ios, contains('iPhone'));
    expect(ios, isNot(contains('Google')));
    expect(voiceNotice(AssistantLang.mr, null, platform: TargetPlatform.android, web: true), contains('browser'));
    expect(recognitionLocale(['en-US', 'hi-IN'], AssistantLang.hi), 'hi-IN');
    expect(recognitionLocale(['en-GB', 'en-US'], AssistantLang.en), 'en-GB');
    expect(recognitionLocale(['en-US', 'hi-IN'], AssistantLang.mr), isNull);
  });

  test('recognition failures and no-result statuses end each session once', () async {
    final speech = _FakeSpeech();
    final voice = VoiceService(speech: speech, tts: _FakeTts());
    final endings = <String?>[];
    final done = <String>[];
    Future<String?> start() => voice.listen(AssistantLang.hi, onWords: (_) {}, onDone: done.add, onEnd: endings.add);
    expect(await start(), isNull);
    expect(speech.selected, 'hi-IN');
    speech.errorListener!(SpeechRecognitionError('error_permission', true));
    speech.statusListener!(SpeechToText.doneStatus);
    expect(endings, hasLength(1));
    expect(endings.single, contains('permission'));
    expect(voice.listening, isFalse);
    expect(done, isEmpty);
    expect(await start(), isNull);
    speech.statusListener!(SpeechToText.doneStatus);
    expect(endings.last, contains('No speech'));
    expect(voice.listening, isFalse);
    expect(await start(), isNull);
    await voice.stopListening();
    speech.result!(SpeechRecognitionResult.init([const SpeechRecognitionWords('late result', null, 1)], ResultType.finalResult));
    expect(done, isEmpty);
    expect(voice.listening, isFalse);
  });

  test('a final result is sent once and unsupported language is not substituted', () async {
    final speech = _FakeSpeech();
    final voice = VoiceService(speech: speech, tts: _FakeTts());
    final done = <String>[];
    final ends = <String?>[];
    expect(await voice.listen(AssistantLang.mr, onWords: (_) {}, onDone: done.add, onEnd: ends.add), contains('not available'));
    expect(voice.listening, isFalse);
    expect(await voice.listen(AssistantLang.hi, onWords: (_) {}, onDone: done.add, onEnd: ends.add), isNull);
    speech.result!(SpeechRecognitionResult.init([const SpeechRecognitionWords('नमस्ते', null, 1)], ResultType.finalResult));
    speech.statusListener!(SpeechToText.doneStatus);
    expect(done, ['नमस्ते']);
    expect(ends.last, isNull);
    expect(voice.listening, isFalse);
  });

  test('speech playback errors are reported once and stop remains safe', () async {
    for (final stage in ['stop', 'rate', 'speak']) {
      final voice = VoiceService(speech: _FakeSpeech(), tts: _ThrowingTts(stage));
      expect(await voice.speak('Hello', AssistantLang.en), contains('could not be read aloud'));
      expect(await voice.speak('Hello again', AssistantLang.en), isNull);
      expect(await voice.speak('हैलो', AssistantLang.hi), contains('could not be read aloud'));
      await voice.stopSpeaking();
    }
  });

  test('a missing text-to-speech engine does not block speech input', () async {
    final speech = _FakeSpeech();
    final voice = VoiceService(speech: speech, tts: _ThrowingTts('stop'));
    final received = <String>[];
    expect(await voice.listen(AssistantLang.hi, onWords: (_) {}, onDone: received.add), isNull);
    expect(speech.selected, 'hi-IN');
    expect(voice.listening, isTrue);
    speech.result!(SpeechRecognitionResult.init([const SpeechRecognitionWords('नमस्ते', null, 1)], ResultType.finalResult));
    expect(received, ['नमस्ते']);
    expect(voice.listening, isFalse);
  });

}


class _FakeTts extends FlutterTts {
  @override
  Future<dynamic> stop() async => 1;
}

class _FakeSpeech extends SpeechToText {
  _FakeSpeech() : super.withMethodChannel();
  SpeechResultListener? result;
  String? selected;
  @override
  Future<bool> initialize({SpeechErrorListener? onError, SpeechStatusListener? onStatus,
      debugLogging = false, Duration finalTimeout = SpeechToText.defaultFinalTimeout,
      List<SpeechConfigOption>? options}) async => true;
  @override
  Future<List<LocaleName>> locales() async => [LocaleName('hi-IN', 'Hindi'), LocaleName('en-US', 'English')];
  @override
  Future<dynamic> listen({SpeechResultListener? onResult, Duration? listenFor, Duration? pauseFor,
      String? localeId, SpeechSoundLevelChange? onSoundLevelChange, cancelOnError = false,
      partialResults = true, onDevice = false, ListenMode listenMode = ListenMode.confirmation,
      sampleRate = 0, SpeechListenOptions? listenOptions}) async {
    result = onResult;
    selected = listenOptions?.localeId;
  }
  @override
  Future<void> cancel() async {}
}

class _ThrowingTts extends FlutterTts {
  _ThrowingTts(this.stage);
  final String stage;
  @override
  Future<dynamic> stop() async {
    if (stage == 'stop') throw StateError('No TTS engine');
    return 1;
  }
  @override
  Future<dynamic> setLanguage(String language) async => 1;
  @override
  Future<dynamic> setSpeechRate(double rate) async {
    if (stage == 'rate') throw StateError('No TTS engine');
    return 1;
  }
  @override
  Future<dynamic> speak(String text, {bool focus = false}) async {
    if (stage == 'speak') throw StateError('No TTS engine');
    return 1;
  }
}

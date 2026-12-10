import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../models/assistant.dart';

/// Speech in and out for Ask AgriBot, using the phone's (or browser's) own engines, so it is free.
class VoiceService {
  final _stt = SpeechToText();
  final _tts = FlutterTts();
  bool _sttReady = false;

  bool get listening => _stt.isListening;

  /// Listens once in [lang]. [onWords] gets partial text; [onDone] gets the final text.
  Future<String?> listen(AssistantLang lang, {required void Function(String) onWords, required void Function(String) onDone}) async {
    _sttReady = _sttReady || await _stt.initialize(onError: (_) {});
    if (!_sttReady) return 'Speech recognition is not available on this device.';
    await stopSpeaking();
    var finished = false;
    await _stt.listen(
      onResult: (r) {
        onWords(r.recognizedWords);
        if (r.finalResult && !finished) {
          finished = true;
          onDone(r.recognizedWords);
        }
      },
      listenOptions: SpeechListenOptions(localeId: lang.sttLocale, partialResults: true, pauseFor: const Duration(seconds: 3), listenFor: const Duration(seconds: 30)),
    );
    return null;
  }

  Future<void> stopListening() => _stt.stop();

  /// Reads [text] aloud. Falls back to the device default voice when the language is missing.
  Future<void> speak(String text, AssistantLang lang) async {
    await _tts.stop();
    try {
      await _tts.setLanguage(lang.ttsLocale);
    } catch (_) {}
    await _tts.setSpeechRate(0.5);
    await _tts.speak(_plain(text));
  }

  Future<void> stopSpeaking() => _tts.stop();

  // Markdown symbols sound odd when spoken.
  static String _plain(String text) => text.replaceAll(RegExp(r'[*#_`>]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
}

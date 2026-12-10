import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../models/assistant.dart';

/// The voices to try for each language, best first. Marathi and Hindi share the Devanagari
/// script, so the Hindi voice reads Marathi clearly when the phone has no Marathi voice.
const kVoiceFallbacks = {
  AssistantLang.en: ['en-IN', 'en-US', 'en-GB'],
  AssistantLang.hi: ['hi-IN'],
  AssistantLang.mr: ['mr-IN', 'hi-IN'],
};

/// What to tell the farmer when the [lang] voice was not used: [used] is the voice that read
/// the answer instead, or null when none could.
String? voiceNotice(AssistantLang lang, String? used) {
  if (used == lang.ttsLocale) return null;
  if (used != null && used.startsWith('hi')) {
    return 'This phone has no Marathi voice, so AgriBot reads Marathi with the Hindi voice. '
        'To add it: Settings › Text-to-speech › Speech Services by Google › Install voice data › Marathi.';
  }
  if (used != null) return null; // another English accent is fine
  const names = {AssistantLang.en: 'English', AssistantLang.hi: 'Hindi', AssistantLang.mr: 'Marathi'};
  return 'This phone has no ${names[lang]} voice, so the answer cannot be read aloud. '
      'To add it: Settings › Text-to-speech › Speech Services by Google › Install voice data.';
}

/// True when [locales] (from the speech recogniser) can take speech in [lang]. An empty list
/// means the phone did not say, so it is given the benefit of the doubt.
bool recognises(List<String> locales, AssistantLang lang) {
  if (locales.isEmpty) return true;
  final want = lang.sttLocale.split('_').first.toLowerCase();
  return locales.any((id) => id.toLowerCase().replaceAll('-', '_').split('_').first == want);
}

/// Speech in and out for Ask AgriBot, using the phone's (or browser's) own engines, so it is free.
class VoiceService {
  final _stt = SpeechToText();
  final _tts = FlutterTts();
  bool _sttReady = false;
  List<String>? _sttLocales;
  final Set<String> _noticesShown = {};

  bool get listening => _stt.isListening;

  /// Listens once in [lang]. [onWords] gets partial text; [onDone] gets the final text.
  /// Returns a message for the farmer instead when it cannot listen in [lang].
  Future<String?> listen(AssistantLang lang, {required void Function(String) onWords, required void Function(String) onDone}) async {
    _sttReady = _sttReady || await _stt.initialize(onError: (_) {});
    if (!_sttReady) return 'Speech recognition is not available on this device.';
    try {
      _sttLocales ??= [for (final l in await _stt.locales()) l.localeId];
    } catch (_) {
      _sttLocales = const [];
    }
    if (!recognises(_sttLocales!, lang)) {
      return 'This phone cannot take speech in ${lang.label} yet. Type the question, or add ${lang.label} in '
          'Settings › Google › Voice › Languages (or Gboard voice typing).';
    }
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

  /// Reads [text] aloud in [lang], or in the closest voice the phone has (see [kVoiceFallbacks]).
  /// Returns a message for the farmer the first time a language falls back or cannot be read.
  Future<String?> speak(String text, AssistantLang lang) async {
    await _tts.stop();
    final used = await _pickVoice(lang);
    if (used != null) {
      await _tts.setSpeechRate(0.5);
      await _tts.speak(_plain(text));
    }
    final notice = voiceNotice(lang, used);
    return notice != null && _noticesShown.add('${lang.name}|$used') ? notice : null;
  }

  Future<String?> _pickVoice(AssistantLang lang) async {
    for (final locale in kVoiceFallbacks[lang]!) {
      try {
        // 1 when the language is set; 0 when the phone has no voice for it (Android, iOS).
        if (await _tts.setLanguage(locale) == 1) return locale;
      } catch (_) {}
    }
    return null;
  }

  Future<void> stopSpeaking() => _tts.stop();

  // Markdown symbols sound odd when spoken.
  static String _plain(String text) => text.replaceAll(RegExp(r'[*#_`>]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
}

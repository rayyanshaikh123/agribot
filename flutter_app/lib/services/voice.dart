import 'dart:async';

import 'package:flutter/foundation.dart';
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
String _voiceHelp({TargetPlatform? platform, bool? web}) {
  if (web ?? kIsWeb) return 'Check the voices available in your browser and device settings.';
  switch (platform ?? defaultTargetPlatform) {
    case TargetPlatform.android:
      return 'Check text-to-speech voice data in your device settings.';
    case TargetPlatform.iOS:
      return 'Check spoken content voices in your iPhone settings.';
    default:
      return 'Check the speech voices available in your device settings.';
  }
}

String? voiceNotice(AssistantLang lang, String? used, {TargetPlatform? platform, bool? web}) {
  if (used == lang.ttsLocale) return null;
  if (lang == AssistantLang.mr && used != null && used.toLowerCase().startsWith('hi')) {
    return 'This device has no Marathi voice, so AgriBot reads Marathi with the Hindi voice. ${_voiceHelp(platform: platform, web: web)}';
  }
  if (used != null) return null; // another English accent is fine
  const names = {AssistantLang.en: 'English', AssistantLang.hi: 'Hindi', AssistantLang.mr: 'Marathi'};
  return 'This device has no ${names[lang]} voice, so the answer cannot be read aloud. ${_voiceHelp(platform: platform, web: web)}';
}

/// Return an actual advertised locale, preferring the Indian locale and then the same language.
/// A null means the recognizer explicitly reported that language as unsupported.
String? recognitionLocale(List<String> locales, AssistantLang lang) {
  if (locales.isEmpty) return lang.sttLocale;
  String normalized(String value) => value.toLowerCase().replaceAll('-', '_');
  final target = normalized(lang.sttLocale);
  for (final locale in locales) {
    if (normalized(locale) == target) return locale;
  }
  final language = target.split('_').first;
  for (final locale in locales) {
    if (normalized(locale).split('_').first == language) return locale;
  }
  return null;
}

bool recognises(List<String> locales, AssistantLang lang) => recognitionLocale(locales, lang) != null;

String speechErrorMessage(String error) {
  final lower = error.toLowerCase();
  if (lower.contains('permission') || lower.contains('not_authorized') || lower.contains('not-allowed')) {
    return 'Microphone or speech recognition permission was denied. Check this app’s permissions in your device settings.';
  }
  if (lower.contains('timeout') || lower.contains('no_match') || lower.contains('no-speech')) {
    return 'No speech was recognised. Please try again or type your question.';
  }
  return 'Speech recognition stopped. Please try again or type your question.';
}

/// Speech in and out for Ask AgriBot, using the phone's (or browser's) own engines, so it is free.
class VoiceService {
  VoiceService({SpeechToText? speech, FlutterTts? tts}) : _stt = speech ?? SpeechToText(), _tts = tts ?? FlutterTts();
  final SpeechToText _stt;
  final FlutterTts _tts;
  bool _sttReady = false;
  List<String>? _sttLocales;
  final Set<String> _noticesShown = {};
  int _session = 0;
  bool _active = false;
  Timer? _timeout;
  void Function(String?)? _onEnd;

  bool get listening => _active;

  void _finish(int session, [String? message]) {
    if (!_active || session != _session) return;
    _active = false;
    _timeout?.cancel();
    _timeout = null;
    final callback = _onEnd;
    _onEnd = null;
    callback?.call(message);
  }

  /// Ends once after a final result, recognition error, no-result status or stop.
  Future<String?> listen(AssistantLang lang, {required void Function(String) onWords,
      required void Function(String) onDone, void Function(String?)? onEnd}) async {
    final session = ++_session;
    _active = true;
    _onEnd = onEnd;
    try {
      // SpeechToText is a singleton. Reassign callbacks even if it was initialized by
      // an earlier screen, so an old, disposed screen never receives new events.
      _sttReady = _sttReady || await _stt.initialize();
      if (!_active || session != _session) return null;
      if (!_sttReady) {
        _finish(session);
        return 'Speech recognition is unavailable or permission was denied. Check your device permissions or type your question.';
      }
      _stt.errorListener = (error) {
        if (!_active || session != _session) return;
        _finish(session, speechErrorMessage(error.errorMsg));
        unawaited(_stt.cancel().catchError((_) {}));
      };
      _stt.statusListener = (status) {
        if (status == SpeechToText.doneStatus) {
          _finish(session, 'No speech was recognised. Please try again or type your question.');
        } else if (status == SpeechToText.notListeningStatus && _active && session == _session) {
          // The final result can arrive after the microphone stops.
          _timeout?.cancel();
          _timeout = Timer(const Duration(seconds: 4), () => _finish(session, 'No speech was recognised. Please try again or type your question.'));
        }
      };
      try {
        _sttLocales ??= [for (final locale in await _stt.locales()) locale.localeId];
      } catch (_) {
        _sttLocales = const [];
      }
      if (!_active || session != _session) return null;
      final locale = recognitionLocale(_sttLocales!, lang);
      if (locale == null) {
        _finish(session);
        return 'Speech recognition in ${lang.label} is not available on this device. Type your question or check your device’s speech language settings.';
      }
      await stopSpeaking();
      if (!_active || session != _session) return null;
      _timeout = Timer(const Duration(seconds: 36), () {
        _finish(session, 'Speech recognition timed out. Please try again or type your question.');
        unawaited(_stt.cancel().catchError((_) {}));
      });
      await _stt.listen(
        onResult: (r) {
          if (!_active || session != _session) return;
          onWords(r.recognizedWords);
          if (r.finalResult) {
            final words = r.recognizedWords.trim();
            _finish(session, words.isEmpty ? 'No speech was recognised. Please try again or type your question.' : null);
            if (words.isNotEmpty) onDone(words);
          }
        },
        listenOptions: SpeechListenOptions(localeId: locale, partialResults: true, pauseFor: const Duration(seconds: 3), listenFor: const Duration(seconds: 30)),
      );
      return null;
    } catch (_) {
      if (!_active || session != _session) return null;
      _finish(session);
      return 'Speech recognition could not start. Check permissions or type your question.';
    }
  }

  Future<void> stopListening() async {
    final session = _session;
    _finish(session);
    ++_session;
    try {
      await _stt.cancel();
    } catch (_) {
      // The session is already ended in the UI, even if the engine is unavailable.
    }
  }

  /// Reads [text] aloud in [lang], or in the closest voice the phone has (see [kVoiceFallbacks]).
  /// Returns a message for the farmer the first time a language falls back or cannot be read.
  Future<String?> speak(String text, AssistantLang lang) async {
    try {
      await _tts.stop();
      final used = await _pickVoice(lang);
      if (used != null) {
        final rate = await _tts.setSpeechRate(0.5);
        if (rate == 0) throw StateError('Could not set speech rate');
        final spoken = await _tts.speak(_plain(text));
        if (spoken == 0) throw StateError('Could not start speech');
      }
      final notice = voiceNotice(lang, used);
      return notice != null && _noticesShown.add('${lang.name}|$used') ? notice : null;
    } catch (_) {
      const notice = 'The answer could not be read aloud. Check the speech voices available in your device settings.';
      return _noticesShown.add('playback|${lang.name}') ? notice : null;
    }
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

  Future<void> stopSpeaking() async {
    try {
      await _tts.stop();
    } catch (_) {
      // Speech input and disposal must still work without a text-to-speech engine.
    }
  }

  // Markdown symbols sound odd when spoken.
  static String _plain(String text) => text.replaceAll(RegExp(r'[*#_`>]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
}

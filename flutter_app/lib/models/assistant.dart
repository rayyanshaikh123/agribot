// Ask AgriBot chat (backend/src/routes/assistant.routes.js).

enum AssistantLang {
  en('English', 'EN', 'en-IN', 'en_IN'),
  hi('हिंदी', 'हिं', 'hi-IN', 'hi_IN'),
  mr('मराठी', 'मरा', 'mr-IN', 'mr_IN');

  const AssistantLang(this.label, this.short, this.ttsLocale, this.sttLocale);
  final String label, short, ttsLocale, sttLocale;
}

class ChatMessage {
  ChatMessage.user(this.text, {this.scanLabel}) : fromUser = true, tools = const [], failed = false;
  ChatMessage.assistant(this.text, {this.tools = const []}) : fromUser = false, scanLabel = null, failed = false;
  ChatMessage.error(this.text) : fromUser = false, tools = const [], scanLabel = null, failed = true;

  final bool fromUser, failed;
  final String text;
  final List<String> tools; // tools the agent used, e.g. get_disease_forecast
  final String? scanLabel; // shown on a question asked about a Lens scan

  Map<String, String> toJson() => {'role': fromUser ? 'user' : 'assistant', 'content': text};
}

/// Friendly names for the agent's tools, shown under its answers.
const Map<String, String> kToolLabels = {
  'get_farm_profile': 'Your farm',
  'get_disease_forecast': 'Weather risk',
  'get_treatment': 'TNAU guide',
  'get_recent_scans': 'Scan history',
  'get_field_readings': 'Robot sensors',
};

const Map<AssistantLang, String> kInputHints = {
  AssistantLang.en: 'Ask about your crop…',
  AssistantLang.hi: 'अपनी फसल के बारे में पूछें…',
  AssistantLang.mr: 'तुमच्या पिकाबद्दल विचारा…',
};

/// Starter questions in each language.
const Map<AssistantLang, List<String>> kSuggestions = {
  AssistantLang.en: ['Which disease is a risk this week?', 'Is it a good week to spray?', 'How do I stop leaf curl virus?'],
  AssistantLang.hi: ['इस हफ्ते किस बीमारी का खतरा है?', 'क्या इस हफ्ते छिड़काव करना ठीक है?', 'पत्ती मोड़ने वाले वायरस को कैसे रोकें?'],
  AssistantLang.mr: ['या आठवड्यात कोणत्या रोगाचा धोका आहे?', 'या आठवड्यात फवारणी करावी का?', 'पान वळण्याचा रोग कसा थांबवू?'],
};

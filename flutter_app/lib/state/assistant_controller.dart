import 'package:flutter/foundation.dart';

import '../models/assistant.dart';
import '../models/leaf.dart';
import '../services/api_client.dart';
import 'auth_controller.dart';

/// The Ask AgriBot conversation. The backend agent is stateless, so the history lives here.
class AssistantController extends ChangeNotifier {
  AssistantController(this.auth) {
    auth.addListener(_onAuthChanged);
  }

  final AuthController auth;
  ApiClient get api => auth.api;

  final List<ChatMessage> messages = [];
  AssistantLang lang = AssistantLang.en;
  bool sending = false;
  LeafAnalysis? scan; // a Lens scan the next question is about
  bool _disposed = false;

  void _onAuthChanged() {
    if (auth.status != AuthStatus.signedIn) clear();
  }

  void setLang(AssistantLang value) {
    lang = value;
    _notify();
  }

  void attachScan(LeafAnalysis analysis) {
    scan = analysis;
    _notify();
  }

  void clearScan() {
    scan = null;
    _notify();
  }

  /// Sends a question and returns the answer, or null when it failed (an error bubble is added).
  Future<ChatMessage?> send(String text) async {
    text = text.trim();
    if (text.isEmpty || sending) return null;
    final about = scan;
    messages.add(ChatMessage.user(text, scanLabel: about?.label));
    scan = null; // the question and answer stay in the history for follow-ups
    sending = true;
    _notify();
    try {
      final history = messages.where((m) => !m.failed).toList();
      final start = history.length > 16 ? history.length - 16 : 0;
      final res = await api.request(
        'POST',
        '/api/assistant/chat',
        body: {
          'messages': [for (final m in history.skip(start)) m.toJson()],
          'lang': lang.name,
          if (about != null) 'scan': about.toScanContext(),
        },
        timeout: const Duration(seconds: 60), // the agent may call several tools
      );
      final data = Map<String, dynamic>.from(res['data'] as Map);
      final reply = ChatMessage.assistant(data['reply'] as String? ?? '', tools: List<String>.from((data['tools'] as List?) ?? const []));
      messages.add(reply);
      return reply;
    } on ApiException catch (e) {
      if (e.isUnauthorized) {
        await auth.logout();
        return null;
      }
      messages.add(ChatMessage.error(e.message));
      return null;
    } finally {
      sending = false;
      _notify();
    }
  }

  void clear() {
    messages.clear();
    scan = null;
    sending = false;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    auth.removeListener(_onAuthChanged);
    super.dispose();
  }
}

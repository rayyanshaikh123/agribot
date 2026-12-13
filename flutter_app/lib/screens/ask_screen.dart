import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../models/assistant.dart';
import '../models/leaf.dart';
import '../services/voice.dart';
import '../state/assistant_controller.dart';
import '../widgets/common.dart';

/// Ask AgriBot: chat with the tool-using agronomy assistant, by text or voice.
class AskScreen extends StatefulWidget {
  const AskScreen({super.key});
  @override
  State<AskScreen> createState() => _AskScreenState();
}

class _AskScreenState extends State<AskScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _voice = VoiceService();
  bool _listening = false;
  int _shownCount = 0;

  @override
  void dispose() {
    _voice.stopListening();
    _voice.stopSpeaking();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    });
  }

  Future<void> _send(String text, {bool spoken = false}) async {
    if (text.trim().isEmpty) return;
    _input.clear();
    FocusScope.of(context).unfocus();
    final assistant = context.read<AssistantController>();
    final reply = await assistant.send(text);
    if (reply != null && spoken && mounted) await _speak(reply.text, assistant.lang);
  }

  Future<void> _speak(String text, AssistantLang lang) async {
    final notice = await _voice.speak(text, lang);
    if (notice != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(notice), duration: const Duration(seconds: 8)));
  }

  Future<void> _toggleMic() async {
    if (_listening) {
      await _voice.stopListening();
      if (mounted) setState(() => _listening = false);
      return;
    }
    final lang = context.read<AssistantController>().lang;
    setState(() => _listening = true);
    final error = await _voice.listen(
      lang,
      onWords: (words) { if (mounted) _input.text = words; },
      onEnd: (message) {
        if (!mounted) return;
        setState(() => _listening = false);
        if (message != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      },
      onDone: (words) {
        if (!mounted) return;
        setState(() => _listening = false);
        _send(words, spoken: true);
      },
    );
    if (error != null && mounted) {
      setState(() => _listening = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final assistant = context.watch<AssistantController>();
    final count = assistant.messages.length + (assistant.sending ? 1 : 0);
    if (count != _shownCount) {
      _shownCount = count;
      _scrollToEnd();
    }
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

    return SafeArea(
      bottom: false,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
          child: Row(children: [
            const Expanded(child: Text('Ask AgriBot', style: AgriText.title)),
            if (assistant.messages.isNotEmpty)
              IconButton(tooltip: 'New conversation', onPressed: assistant.clear, icon: const Icon(Icons.restart_alt, color: AgriColors.textMuted)),
            _LangToggle(value: assistant.lang, onChanged: assistant.setLang),
          ]),
        ),
        Expanded(
          child: assistant.messages.isEmpty && !assistant.sending
              ? _Intro(lang: assistant.lang, onAsk: (q) => _send(q))
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  itemCount: count,
                  itemBuilder: (context, i) => i == assistant.messages.length
                      ? const _Thinking()
                      : _Bubble(message: assistant.messages[i], onSpeak: (text) => _speak(text, assistant.lang)),
                ),
        ),
        if (assistant.scan != null) _ScanChip(scan: assistant.scan!, onClear: assistant.clearScan),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 6, 16, keyboardOpen ? 10 : 14),
          child: _InputBar(
            controller: _input,
            hint: kInputHints[assistant.lang]!,
            listening: _listening,
            sending: assistant.sending,
            onMic: _toggleMic,
            onSend: () => _send(_input.text),
          ),
        ),
      ]),
    );
  }
}

class _LangToggle extends StatelessWidget {
  const _LangToggle({required this.value, required this.onChanged});
  final AssistantLang value;
  final ValueChanged<AssistantLang> onChanged;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: AgriColors.surface, borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final lang in AssistantLang.values)
            Semantics(
              button: true,
              selected: lang == value,
              label: lang.label,
              child: GestureDetector(
                onTap: () => onChanged(lang),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                  decoration: BoxDecoration(color: lang == value ? AgriColors.forest : Colors.transparent, borderRadius: BorderRadius.circular(999)),
                  child: Text(lang.short, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: lang == value ? AgriColors.textOnDark : AgriColors.primary)),
                ),
              ),
            ),
        ]),
      );
}

class _Intro extends StatelessWidget {
  const _Intro({required this.lang, required this.onAsk});
  final AssistantLang lang;
  final ValueChanged<String> onAsk;
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 16), children: [
        Text('Ask about your crop, the weather or a spray.', style: AgriText.display.copyWith(fontSize: 34)),
        const SizedBox(height: 12),
        const Text(
          'AgriBot checks your field’s forecast and your scans, and quotes TNAU’s official spray doses worked out for your farm size.',
          style: AgriText.text,
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(color: AgriColors.mint, borderRadius: BorderRadius.circular(18)),
          child: const Row(children: [
            Icon(Icons.mic, color: AgriColors.forest, size: 22),
            SizedBox(width: 10),
            Expanded(child: Text('Tap the mic and speak in English, हिंदी or मराठी. Spoken questions get spoken answers.', style: TextStyle(color: AgriColors.forest, fontSize: 15, height: 1.35, fontWeight: FontWeight.w600))),
          ]),
        ),
        const SizedBox(height: 28),
        const SectionHeader('Try asking'),
        AgriCard(
          padding: EdgeInsets.zero,
          child: Column(children: [
            for (final q in kSuggestions[lang]!)
              InkWell(
                onTap: () => onAsk(q),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
                  child: Row(children: [
                    Expanded(child: Text(q, style: AgriText.text.copyWith(fontWeight: FontWeight.w600, fontSize: 16.5))),
                    const Icon(Icons.arrow_forward, size: 20, color: AgriColors.primary),
                  ]),
                ),
              ),
          ]),
        ),
      ]);
}

/// "weather risk and TNAU guide" from the agent's tool names.
String _joinTools(List<String> tools) {
  final names = [for (final t in tools.toSet()) (kToolLabels[t] ?? t).toLowerCase().replaceFirst('tnau', 'TNAU')];
  return names.length < 2 ? names.join() : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, required this.onSpeak});
  final ChatMessage message;
  final ValueChanged<String> onSpeak;

  @override
  Widget build(BuildContext context) {
    final m = message;
    if (m.fromUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
          margin: const EdgeInsets.only(top: 10, left: 40),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: const BoxDecoration(
            color: AgriColors.forest,
            borderRadius: BorderRadius.only(topLeft: Radius.circular(22), topRight: Radius.circular(22), bottomLeft: Radius.circular(22), bottomRight: Radius.circular(6)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (m.scanLabel != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.center_focus_strong, size: 14, color: AgriColors.mint),
                  const SizedBox(width: 6),
                  Flexible(child: Text('About your scan: ${m.scanLabel}', style: const TextStyle(color: AgriColors.mint, fontSize: 12, fontWeight: FontWeight.w700))),
                ]),
              ),
            Text(m.text, style: const TextStyle(color: AgriColors.textOnDark, fontSize: 15, height: 1.4)),
          ]),
        ),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.86),
        margin: const EdgeInsets.only(top: 10, right: 24),
        padding: const EdgeInsets.fromLTRB(16, 14, 10, 8),
        decoration: BoxDecoration(
          color: m.failed ? AgriColors.necrosisTint : AgriColors.surface,
          borderRadius: const BorderRadius.only(topLeft: Radius.circular(22), topRight: Radius.circular(22), bottomRight: Radius.circular(22), bottomLeft: Radius.circular(6)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: SelectableText(m.text, style: AgriText.text.copyWith(color: m.failed ? AgriColors.necrosis : AgriColors.text)),
          ),
          if (!m.failed)
            Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(
                child: m.tools.isEmpty
                    ? const SizedBox()
                    : Row(children: [
                        const Icon(Icons.check_circle, size: 15, color: AgriColors.leafInk),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Checked ${_joinTools(m.tools)}',
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AgriColors.leafInk),
                          ),
                        ),
                      ]),
              ),
              IconButton(tooltip: 'Read aloud', onPressed: () => onSpeak(m.text), icon: const Icon(Icons.volume_up_outlined, color: AgriColors.primary, size: 22)),
            ])
          else
            const SizedBox(height: 6),
        ]),
      ),
    );
  }
}

class _Thinking extends StatelessWidget {
  const _Thinking();
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(color: AgriColors.surface, borderRadius: BorderRadius.circular(22)),
          child: const Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 10),
            Text('Checking your field and the TNAU guide…', style: TextStyle(fontSize: 14, color: AgriColors.textMuted, fontWeight: FontWeight.w600)),
          ]),
        ),
      );
}

class _ScanChip extends StatelessWidget {
  const _ScanChip({required this.scan, required this.onClear});
  final LeafAnalysis scan;
  final VoidCallback onClear;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        padding: const EdgeInsets.fromLTRB(6, 6, 4, 6),
        decoration: BoxDecoration(color: AgriColors.primarySoft, borderRadius: BorderRadius.circular(20)),
        child: Row(children: [
          ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.memory(scan.image, width: 44, height: 44, fit: BoxFit.cover)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Asking about this scan', style: TextStyle(fontSize: 11, color: AgriColors.textMuted, fontWeight: FontWeight.w700)),
              Text(
                '${scan.label}, ${(scan.confidence * 100).round()}% sure${scan.severity != null ? ', ${scan.severity!.round()}% of leaf affected' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
              ),
            ]),
          ),
          IconButton(tooltip: 'Remove scan', onPressed: onClear, icon: const Icon(Icons.close, size: 20)),
        ]),
      );
}

class _InputBar extends StatelessWidget {
  const _InputBar({required this.controller, required this.hint, required this.listening, required this.sending, required this.onMic, required this.onSend});
  final TextEditingController controller;
  final String hint;
  final bool listening, sending;
  final VoidCallback onMic, onSend;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(18, 6, 6, 6),
        decoration: BoxDecoration(color: AgriColors.surface, borderRadius: BorderRadius.circular(30)),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: controller,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              style: const TextStyle(fontSize: 16),
              decoration: InputDecoration(border: InputBorder.none, hintText: listening ? 'Listening…' : hint, hintStyle: const TextStyle(color: AgriColors.textFaint)),
            ),
          ),
          _CircleAction(
            icon: listening ? Icons.stop_rounded : Icons.mic_rounded,
            tooltip: listening ? 'Stop listening' : 'Speak',
            background: listening ? AgriColors.error : AgriColors.mint,
            color: listening ? AgriColors.textOnDark : AgriColors.forest,
            onTap: sending ? null : onMic,
          ),
          const SizedBox(width: 6),
          _CircleAction(
            icon: Icons.arrow_upward_rounded,
            tooltip: 'Send',
            background: AgriColors.forest,
            color: AgriColors.textOnDark,
            loading: sending,
            onTap: sending ? null : onSend,
          ),
        ]),
      );
}

class _CircleAction extends StatelessWidget {
  const _CircleAction({required this.icon, required this.tooltip, required this.background, required this.color, this.onTap, this.loading = false});
  final IconData icon;
  final String tooltip;
  final Color background, color;
  final VoidCallback? onTap;
  final bool loading;
  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Material(
          color: background.withValues(alpha: onTap == null && !loading ? 0.5 : 1),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 46,
              height: 46,
              child: loading ? Padding(padding: const EdgeInsets.all(13), child: CircularProgressIndicator(strokeWidth: 2.2, color: color)) : Icon(icon, color: color, size: 24),
            ),
          ),
        ),
      );
}

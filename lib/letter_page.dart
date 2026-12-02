import 'package:flutter/services.dart' show MaxLengthEnforcement;
import 'package:material_ui/material_ui.dart';
import 'app_language.dart';
import 'cloud_session.dart';

/// A letter to the developer: a question, an idea, a problem or a thank-you. The server keeps it for the
/// developer to read; the account's email is used only when the writer asks for an answer.
class LetterPage extends StatefulWidget {
  const LetterPage({super.key, required this.session});
  final CloudSession session;
  @override
  State<LetterPage> createState() => _LetterPageState();
}

class _LetterPageState extends State<LetterPage> {
  static const _kinds = ['question', 'idea', 'problem', 'thanks'];
  final _text = TextEditingController();
  String _kind = 'question';
  bool _wantsAnswer = false, _busy = false, _sent = false;
  LetterInfo? _info;
  String? _error;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    widget.session.letterInfo().then((info) { if (mounted) setState(() => _info = info); }, onError: (_) {});
  }
  @override
  void dispose() { _text.dispose(); super.dispose(); }

  String _kindLabel(String kind) {
    final s = context.strings;
    return switch (kind) {
      'idea' => s.letterKindIdea,
      'problem' => s.letterKindProblem,
      'thanks' => s.letterKindThanks,
      _ => s.letterKindQuestion,
    };
  }

  Future<void> _send() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final left = await widget.session.sendLetter(_text.text.trim(), _kind, wantsAnswer: _wantsAnswer);
      if (!mounted) return;
      setState(() { _sent = true; _text.clear(); _info = LetterInfo(left, _info?.maxChars ?? 800); });
    } catch (error) {
      if (mounted) setState(() => _error = error is CloudFailure ? error.message : context.strings.requestFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final max = _info?.maxChars ?? 800;
    final left = _info?.remaining;
    final canSend = !_busy && _text.text.trim().isNotEmpty && _text.text.runes.length <= max && (left ?? 1) > 0;
    return Scaffold(
      appBar: AppBar(title: Text(s.letterTitle)),
      body: SafeArea(child: Align(alignment: Alignment.topCenter, child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_busy) const LinearProgressIndicator(key: Key('letter-progress')),
            Text(s.letterIntro),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final kind in _kinds) ChoiceChip(key: Key('letter-kind-$kind'), label: Text(_kindLabel(kind)),
                selected: _kind == kind, onSelected: _busy ? null : (_) => setState(() => _kind = kind)),
            ]),
            const SizedBox(height: 16),
            TextField(key: const Key('letter-text'), controller: _text, enabled: !_busy, minLines: 6, maxLines: 12,
              maxLength: max, maxLengthEnforcement: MaxLengthEnforcement.enforced, keyboardType: TextInputType.multiline,
              decoration: InputDecoration(border: const OutlineInputBorder(), hintText: s.letterHint)),
            CheckboxListTile(key: const Key('letter-answer'), contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading,
              value: _wantsAnswer, onChanged: _busy ? null : (v) => setState(() => _wantsAnswer = v ?? false),
              title: Text(s.letterWantAnswer)),
            Text(s.letterPrivacy, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 16),
            if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, key: const Key('letter-error'), style: TextStyle(color: Theme.of(context).colorScheme.error))),
            if (_sent && _error == null) Padding(padding: const EdgeInsets.only(bottom: 12),
              child: Text(s.letterSent, key: const Key('letter-sent'))),
            FilledButton.icon(key: const Key('letter-send'), onPressed: canSend ? _send : null,
              icon: const Icon(Icons.send_outlined), label: Text(s.letterSend)),
            if (left != null) Padding(padding: const EdgeInsets.only(top: 12),
              child: Text(s.lettersLeft(left), key: const Key('letters-left'), textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall)),
          ]),
        ),
      ))),
    );
  }
}

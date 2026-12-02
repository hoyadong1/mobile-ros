import 'package:flutter/services.dart' show MaxLengthEnforcement;
import 'package:material_ui/material_ui.dart';
import 'app_info.dart';
import 'app_language.dart';
import 'cloud_robots_page.dart';
import 'cloud_session.dart';

/// A letter to the developer: a question, an idea, a problem or a thank-you. The server keeps it for the
/// developer to read; the account's email is used only when the writer asks for an answer.
/// Without an account the page offers to sign in first, then comes back to the letter.
class LetterPage extends StatefulWidget {
  const LetterPage({super.key, required this.session, this.diagnostics});
  final CloudSession session;
  /// The line "attach the app version and system" adds (tests); the app's own by default.
  final String Function(String languageCode)? diagnostics;
  @override
  State<LetterPage> createState() => _LetterPageState();
}

class _LetterPageState extends State<LetterPage> {
  static const _kinds = ['question', 'idea', 'problem', 'thanks'];
  final _text = TextEditingController();
  String _kind = 'question';
  bool _wantsAnswer = false, _attach = false, _busy = false, _sent = false;
  /// A sign-in kept on this device is picked up before the page decides the person is signed out.
  late bool _restoring = !widget.session.signedIn;
  LetterInfo? _info;
  String? _error;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    if (_restoring) {
      widget.session.restore().catchError((Object _) {}).whenComplete(() {
        if (!mounted) return;
        setState(() => _restoring = false);
        _loadInfo();
      });
    } else {
      _loadInfo();
    }
  }
  @override
  void dispose() { _text.dispose(); super.dispose(); }

  void _loadInfo() {
    if (!widget.session.signedIn) return;
    widget.session.letterInfo().then((info) { if (mounted) setState(() => _info = info); }, onError: (_) {});
  }

  String get _footer => (widget.diagnostics ?? diagnosticLine)(Localizations.localeOf(context).languageCode);
  /// What goes after the person's words when they chose to attach the system line.
  String get _attachment => _attach ? '\n\n— $_footer' : '';
  int get _room => (_info?.maxChars ?? 800) - _attachment.runes.length;

  String _kindLabel(String kind) {
    final s = context.strings;
    return switch (kind) {
      'idea' => s.letterKindIdea,
      'problem' => s.letterKindProblem,
      'thanks' => s.letterKindThanks,
      _ => s.letterKindQuestion,
    };
  }

  /// Leaving with words written asks first; a letter that was sent or is empty leaves at once.
  Future<void> _leave(bool didPop) async {
    if (didPop) return;
    final s = context.strings;
    final navigator = Navigator.of(context);
    final discard = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(s.letterDiscardTitle), content: Text(s.letterDiscardBody),
      actions: [
        TextButton(key: const Key('letter-keep'), onPressed: () => Navigator.pop(context, false), child: Text(s.letterKeepWriting)),
        TextButton(key: const Key('letter-discard'), onPressed: () => Navigator.pop(context, true), child: Text(s.letterDiscard)),
      ]));
    if (discard == true && mounted) navigator.pop();
  }

  Future<void> _signIn() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => CloudRobotsPage(session: widget.session, signInOnly: true)));
    if (!mounted) return;
    setState(() {});
    _loadInfo();
  }

  Future<void> _send() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final left = await widget.session.sendLetter('${_text.text.trim()}$_attachment', _kind, wantsAnswer: _wantsAnswer);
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
    if (_restoring) return Scaffold(appBar: AppBar(title: Text(s.letterTitle)), body: const Center(child: CircularProgressIndicator()));
    if (!widget.session.signedIn) {
      return Scaffold(appBar: AppBar(title: Text(s.letterTitle)),
        body: SafeArea(child: Align(alignment: Alignment.topCenter, child: SingleChildScrollView(padding: const EdgeInsets.all(20),
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(s.letterIntro), const SizedBox(height: 12),
              Text(s.letterNeedsAccount, key: const Key('letter-needs-account')), const SizedBox(height: 20),
              FilledButton.icon(key: const Key('letter-sign-in'), onPressed: _signIn,
                icon: const Icon(Icons.login), label: Text(s.letterSignIn)),
            ]))))));
    }
    final option = Theme.of(context).textTheme.bodyMedium;
    final left = _info?.remaining;
    final canSend = !_busy && _text.text.trim().isNotEmpty && _text.text.runes.length <= _room && (left ?? 1) > 0;
    return PopScope(canPop: _busy ? false : _text.text.trim().isEmpty, onPopInvokedWithResult: (didPop, _) { if (!_busy) _leave(didPop); },
      child: Scaffold(
      appBar: AppBar(title: Text(s.letterTitle)),
      body: SafeArea(child: Align(alignment: Alignment.topCenter, child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_busy) const LinearProgressIndicator(key: Key('letter-progress')),
            Text(s.letterIntro),
            const SizedBox(height: 16),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final kind in _kinds) ChoiceChip(key: Key('letter-kind-$kind'), label: Text(_kindLabel(kind)),
                labelPadding: const EdgeInsets.symmetric(horizontal: 2), visualDensity: VisualDensity.compact,
                selected: _kind == kind, onSelected: _busy ? null : (_) => setState(() {
                  _kind = kind;
                  _attach = kind == 'problem'; // a problem usually needs it; the person can untick
                })),
            ]),
            const SizedBox(height: 16),
            TextField(key: const Key('letter-text'), controller: _text, enabled: !_busy, minLines: 6, maxLines: 12,
              maxLength: _room, maxLengthEnforcement: MaxLengthEnforcement.enforced, keyboardType: TextInputType.multiline,
              decoration: InputDecoration(border: const OutlineInputBorder(), hintText: s.letterHint)),
            CheckboxListTile(key: const Key('letter-attach'), contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading,
              value: _attach, onChanged: _busy ? null : (v) => setState(() => _attach = v ?? false),
              title: Text(s.letterAttach, style: option), subtitle: Text(_footer, key: const Key('letter-attach-line'))),
            CheckboxListTile(key: const Key('letter-answer'), contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading,
              value: _wantsAnswer, onChanged: _busy ? null : (v) => setState(() => _wantsAnswer = v ?? false),
              title: Text(s.letterWantAnswer, style: option)),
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
    ));
  }
}

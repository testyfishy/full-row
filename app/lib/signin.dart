import 'dart:async';

import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'main.dart';
import 'model.dart';
import 'state.dart';
import 'ui.dart';

const _red = Color(0xFFD23B2F);
const source = 'https://github.com/testyfishy/personal-library';

/// Find the server, then sign in. The first time, or with a lost password, the recovery key makes a new sign-in.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});
  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final url = TextEditingController(), key_ = TextEditingController(), name = TextEditingController();
  final password = TextEditingController(), again = TextEditingController();
  bool? ready; // null until the server is found; false when it has no sign-in yet
  bool over = false, working = false; // over: starting again with the recovery key
  String problem = '';
  ({String secret, int number})? waiting;
  Timer? _ask;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (url.text.isEmpty && app.server.isNotEmpty) {
      url.text = app.server;
      unawaited(_next()); // been here before, so see whether it has a sign-in
    }
  }

  @override
  void dispose() {
    _ask?.cancel();
    for (final c in [url, key_, name, password, again]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _next() async {
    if (working) return;
    final app = AppScope.of(context);
    working = true;
    problem = '';
    if (mounted) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? setState(() {}) : null);
    try {
      if (ready == null) {
        ready = await app.findServer(url.text);
      } else if (!ready! || over) {
        if (password.text != again.text) throw ApiError('The two passwords are different.');
        await app.setUp(key_.text, name.text, password.text);
        TextInput.finishAutofillContext();
      } else {
        waiting = await app.signIn(name.text, password.text);
        TextInput.finishAutofillContext();
        if (waiting != null) _listen(app);
      }
    } on ApiError catch (e) {
      problem = e.message;
    }
    working = false;
    if (mounted) setState(() {});
  }

  void _listen(AppState app) {
    var busy = false;
    _ask?.cancel();
    _ask = Timer.periodic(const Duration(seconds: 2), (t) async {
      if (busy || waiting == null) return;
      busy = true;
      try {
        if (await app.checkAnswer(waiting!.secret)) t.cancel();
      } on ApiError catch (e) {
        t.cancel();
        waiting = null;
        problem = e.message;
        if (mounted) setState(() {});
      }
      busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context);
    final make = ready == false || over;
    final said = problem.isEmpty ? app.signedOut : problem;
    Widget text(String t) => Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 16),
      child: Text(t, style: const TextStyle(fontSize: 16)),
    );
    Widget field(TextEditingController c, String label, {bool secret = false, bool last = false, String? fill, TextInputType? type, String? hint}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: TextField(
            controller: c,
            obscureText: secret,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: fill == null ? null : [fill],
            keyboardType: type,
            textInputAction: last ? TextInputAction.done : TextInputAction.next,
            onSubmitted: last ? (_) => _next() : null,
            decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder()),
          ),
        );
    final (title, button) = switch (ready) {
      _ when waiting != null => ('Check your other device', ''),
      null => ('Connect to your server', 'Continue'),
      _ when over => ('Choose a new password', 'Create sign-in'),
      false => ('Create your sign-in', 'Create sign-in'),
      true => ('Sign in', 'Sign in'),
    };

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text(title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                if (waiting case final w?) ...[
                  text('Open Full Row on a device where you’re signed in, and tap this number.'),
                  Text('${w.number}', style: const TextStyle(fontSize: 64, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 16),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => setState(() {
                        waiting = null;
                        _ask?.cancel();
                      }),
                      child: const Text('Cancel'),
                    ),
                  ),
                ] else ...[
                  text(switch (ready) {
                    null => 'Enter the address you open your library with in a browser. If you use Tailscale, it needs to be on.',
                    _ when over => 'The recovery key is API_TOKEN in the .env file on your server. Every other device will be signed out.',
                    false when !app.needsKey => 'Choose a username and password for your library.',
                    false => 'The recovery key is API_TOKEN in the .env file on your server. You only need it this once.',
                    true => app.server,
                  }),
                  if (ready == null)
                    field(url, 'Server address', type: TextInputType.url, hint: 'https://your-pc.your-tailnet.ts.net', last: true)
                  else
                    AutofillGroup(
                      child: Column(
                        children: [
                          if (over || make && app.needsKey) field(key_, 'Recovery key', secret: true),
                          field(name, 'Username', fill: AutofillHints.username),
                          field(
                            password,
                            make ? 'New password, 10 characters or more' : 'Password',
                            secret: true,
                            last: !make,
                            fill: make ? AutofillHints.newPassword : AutofillHints.password,
                          ),
                          if (make) field(again, 'The same password again', secret: true, last: true, fill: AutofillHints.newPassword),
                        ],
                      ),
                    ),
                  if (said.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Text(said, style: TextStyle(fontSize: 15, color: problem.isEmpty ? look.dim : _red)),
                    ),
                  FilledButton(
                    onPressed: working ? null : _next,
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(working ? 'One moment' : button, style: const TextStyle(fontSize: 17)),
                    ),
                  ),
                  if (ready == null) ...[
                    const SizedBox(height: 28),
                    Text(
                      'No server yet?',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: look.dim),
                    ),
                    const SizedBox(height: 4),
                    for (final (label, go) in [
                      if (app.queue.isEmpty && app.tray.isEmpty)
                        ('Look around in a sample collection', app.openSample), // never mix it with work still to send
                      ('How to set one up', () => launchUrl(Uri.parse('$source/blob/main/docs/server.md'), mode: LaunchMode.externalApplication)),
                    ])
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          style: TextButton.styleFrom(padding: EdgeInsets.zero),
                          onPressed: go,
                          child: Text(label, style: const TextStyle(fontSize: 16)),
                        ),
                      ),
                  ] else
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: () => setState(() {
                            ready = null;
                            over = false;
                            problem = '';
                          }),
                          child: const Text('Change server'),
                        ),
                        if (ready!)
                          TextButton(
                            onPressed: () => setState(() {
                              over = !over;
                              problem = '';
                            }),
                            child: Text(over ? 'Back to sign in' : 'Forgot password'),
                          ),
                      ],
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Sits over the whole app: the phone's own lock if it is turned on, and the question from a new device.
class Guard extends StatelessWidget {
  const Guard(this.child, {super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), locked = app.locked && app.signedIn;
    return Stack(
      children: [
        Offstage(offstage: locked, child: child), // keeps its place, but can't be seen, read aloud or tapped
        if (locked)
          const Positioned.fill(child: LockScreen())
        else if (app.asking != null && app.signedIn)
          Positioned.fill(child: AskCard(key: ValueKey(app.asking!['id']))),
        if (app.veiled) Positioned.fill(child: ColoredBox(color: Look.of(context).page)), // what the app switcher shows
      ],
    );
  }
}

final phoneLock = LocalAuthentication();
Future<bool> unlock(String why) => phoneLock.authenticate(localizedReason: why, persistAcrossBackgrounding: true, sensitiveTransaction: false);

class LockScreen extends StatefulWidget {
  const LockScreen({super.key});
  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  String problem = '';
  bool asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _try());
  }

  Future<void> _try() async {
    if (asking || !mounted) return;
    asking = true;
    final app = AppScope.of(context);
    try {
      if (await unlock('Open your library')) {
        app.go(() => app.locked = false);
        unawaited(app.checkAsking());
      }
    } on LocalAuthException catch (e) {
      problem = e.code == LocalAuthExceptionCode.noCredentialsSet ? 'Set a passcode on this phone to unlock the app.' : '';
    }
    asking = false;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Material(
    color: Look.of(context).page,
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Full Row', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 20),
          if (problem.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(problem, textAlign: TextAlign.center),
            ),
          FilledButton(onPressed: _try, child: const Text('Unlock')),
        ],
      ),
    ),
  );
}

/// "Is this you?" The new device shows one of these numbers.
class AskCard extends StatefulWidget {
  const AskCard({super.key});
  @override
  State<AskCard> createState() => _AskCardState();
}

class _AskCardState extends State<AskCard> {
  String said = '';
  bool working = false;

  Future<void> _answer(int? number) async {
    final app = AppScope.of(context);
    setState(() => working = true);
    try {
      said = await app.answer(number)
          ? 'Done. That device is signed in.'
          : number == null
          ? 'Turned away. Someone has your password, so change it in Settings, under Devices and password.'
          : 'That number doesn’t match, so the device was turned away. If it was you, sign in there again.';
    } on ApiError catch (e) {
      said = e.message;
    }
    if (mounted) setState(() => working = false);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), ask = app.asking!;
    final device = '${ask['device']}'.isEmpty ? 'A new device' : ask['device'];
    return Material(
      color: Colors.black54,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: look.sheet, borderRadius: BorderRadius.circular(12)),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Is this you?',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: look.text),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    said.isNotEmpty ? said : '$device is trying to sign in with your password. If it’s you, choose the number it shows.',
                    style: TextStyle(fontSize: 16, color: look.text),
                  ),
                  const SizedBox(height: 16),
                  if (said.isEmpty) ...[
                    Row(
                      children: [
                        for (final n in ask['options'] as List)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              child: OutlinedButton(
                                onPressed: working ? null : () => _answer(n as int),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(vertical: 16),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                child: FittedBox(
                                  child: Text('$n', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: working ? null : () => _answer(null),
                      child: const Text('It isn’t me', style: TextStyle(color: _red)),
                    ),
                  ] else
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(onPressed: () => app.go(() => app.asking = null), child: const Text('Close')),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Turns the phone's own lock on for this app. It has to work once before it counts.
class LockSwitch extends StatefulWidget {
  const LockSwitch({super.key});
  @override
  State<LockSwitch> createState() => _LockSwitchState();
}

class _LockSwitchState extends State<LockSwitch> {
  String name = 'passcode';

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  Future<void> _look() async {
    try {
      final b = await phoneLock.getAvailableBiometrics();
      if (b.isEmpty || !mounted) return;
      setState(
        () => name = b.contains(BiometricType.face)
            ? 'Face ID'
            : b.contains(BiometricType.fingerprint)
            ? 'Touch ID'
            : 'fingerprint or face',
      );
    } catch (_) {
      // Not known here, so it stays "passcode".
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context);
    return Material(
      color: look.row,
      shape: Border(bottom: BorderSide(color: look.line)),
      child: SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        title: Text('Ask for $name to open', style: TextStyle(fontSize: 16, color: look.text)),
        value: app.lock,
        onChanged: (on) async {
          final messenger = ScaffoldMessenger.of(context);
          try {
            if (await unlock(on ? 'Turn the lock on' : 'Turn the lock off')) await app.setLock(on);
          } on LocalAuthException catch (e) {
            if (e.code == LocalAuthExceptionCode.userCanceled || e.code == LocalAuthExceptionCode.systemCanceled) return;
            messenger.showSnackBar(const SnackBar(content: Text('Set up a passcode, Face ID or Touch ID on this phone first')));
          }
        },
      ),
    );
  }
}

/// Every device that is signed in, and the password they share.
class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key});
  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  Map<String, dynamic>? all;
  String problem = '';
  bool asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (asked) return;
    asked = true;
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final r = await AppScope.of(context).call('GET', '/api/devices');
      if (mounted) setState(() => all = Map<String, dynamic>.from(r));
    } on ApiError catch (e) {
      if (mounted) setState(() => problem = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context);
    String day(num t) => prettyDate(isoDate(DateTime.fromMillisecondsSinceEpoch((t * 1000).round())));
    return Column(
      children: [
        TitleBar('Devices', leading: settingsBack(context)),
        Expanded(
          child: ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  problem.isNotEmpty
                      ? problem
                      : all == null
                      ? 'Loading'
                      : 'Signed in as ${all!['username']}. A new device needs your password and a yes from one of these.',
                  style: TextStyle(fontSize: 14, color: look.dim),
                ),
              ),
              for (final d in (all?['devices'] ?? const []) as List)
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
                  decoration: BoxDecoration(
                    color: look.row,
                    border: Border(bottom: BorderSide(color: look.line)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${'${d['device']}'.isEmpty ? 'Unknown device' : d['device']}${d['this'] ? ' (this one)' : ''}',
                              style: const TextStyle(fontSize: 16),
                            ),
                            Text('Signed in ${day(d['created'])}. Last used ${day(d['seen'])}', style: TextStyle(fontSize: 13, color: look.dim)),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () => attempt(context, () async {
                          if (d['this']) return app.signOut();
                          await app.call('DELETE', '/api/devices/${d['id']}');
                          await _load();
                        }),
                        child: const Text('Sign out', style: TextStyle(color: _red)),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () async {
                      await showDialog<void>(context: context, builder: (_) => _PasswordDialog(app));
                      if (mounted) await _load();
                    },
                    child: const Text('Change password', style: TextStyle(fontSize: 16)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog(this.app);
  final AppState app;
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final current = TextEditingController(), next = TextEditingController(), again = TextEditingController();
  String problem = '';

  @override
  void dispose() {
    for (final c in [current, next, again]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    if (next.text != again.text) return setState(() => problem = 'The two new passwords are different.');
    try {
      await widget.app.call('POST', '/api/password', body: {'current': current.text, 'new': next.text});
      if (mounted) Navigator.pop(context);
      messenger.showSnackBar(const SnackBar(content: Text('Password changed. Other devices are signed out')));
    } on ApiError catch (e) {
      if (mounted) setState(() => problem = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Change password', style: TextStyle(fontSize: 18)),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('This signs out every other device.', style: TextStyle(fontSize: 14)),
          for (final (c, label) in [(current, 'Current password'), (next, 'New password, 10 characters or more'), (again, 'New password again')])
            TextField(
              controller: c,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(labelText: label),
            ),
          if (problem.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(problem, style: const TextStyle(color: _red)),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      TextButton(onPressed: _save, child: const Text('Change')),
    ],
  );
}

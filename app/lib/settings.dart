import 'package:material_ui/material_ui.dart';

import 'libraries.dart';
import 'main.dart';
import 'model.dart';
import 'state.dart';
import 'ui.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});
  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final url = TextEditingController(), key_ = TextEditingController();
  bool working = false;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Text('Connect to your server', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            const Text('Both of these are in the setup guide. Tailscale needs to be on.', style: TextStyle(fontSize: 16)),
            const SizedBox(height: 20),
            TextField(
              controller: url,
              autocorrect: false,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Server address',
                hintText: 'https://your-pc.your-tailnet.ts.net',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: key_,
              autocorrect: false,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Access key', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: working
                  ? null
                  : () async {
                      setState(() => working = true);
                      await attempt(context, () => app.connect(url.text, key_.text));
                      if (mounted) setState(() => working = false);
                    },
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Text(working ? 'Connecting' : 'Connect', style: const TextStyle(fontSize: 17)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    if (app.page == 'libraries') return const LibrariesPage();
    final keys = app.summary['keys'] ?? {};
    final b = Map<String, dynamic>.from(app.summary['backup'] ?? {});
    final failed = b['ok'] == false;
    Widget head(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 7),
      child: Text(
        t,
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: look.dim),
      ),
    );
    Widget row(String l, String v, {VoidCallback? onTap, Color? color, bool arrow = false}) => InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 2,
              child: Text(l, style: TextStyle(fontSize: 16, color: onTap != null && v.isEmpty ? look.accent : look.text)),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 3,
              child: Text(
                v,
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 16, color: color ?? look.dim),
              ),
            ),
            if (arrow) Icon(Icons.chevron_right, color: look.dim, size: 22),
          ],
        ),
      ),
    );
    String when(String? iso) {
      final d = DateTime.tryParse(iso ?? '')?.toLocal();
      return d == null
          ? 'Never'
          : '${prettyDate(isoDate(d))}, ${d.hour % 12 == 0 ? 12 : d.hour % 12}:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
    }

    return Column(
      children: [
        const TitleBar('Settings'),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 34),
            children: [
              head('Appearance'),
              Container(
                color: look.row,
                padding: const EdgeInsets.all(12),
                child: Segments(
                  const ['Match phone', 'Light', 'Dark'],
                  const ['auto', 'light', 'dark'].indexOf(app.look),
                  (i) => app.setLook(const ['auto', 'light', 'dark'][i]),
                ),
              ),
              head('Libraries'),
              row('Libraries', '${app.libraries.length}', onTap: () => app.go(() => app.page = 'libraries'), arrow: true),
              head('API keys'),
              for (final k in keyServices)
                row(
                  k.name,
                  keys[k.id]?['on'] == true ? 'On, ends in ${keys[k.id]['hint']}' : 'Add',
                  onTap: () => showDialog<void>(context: context, builder: (_) => KeyDialog(app, k)),
                  arrow: true,
                ),
              head('Server'),
              row('Address', Uri.parse(app.server).host),
              row('Status', app.online ? 'Connected' : 'Offline'),
              row('Items', '${app.items.length}'),
              if (app.queue.isNotEmpty) row('Waiting to send', '${app.queue.length}', onTap: app.sync),
              head('Backups'),
              row('Last backup', when(b['at'])),
              if (!failed && DateTime.now().difference(DateTime.tryParse(b['at'] ?? '') ?? DateTime.now()).inHours > 48)
                row('Problem', 'The last backup is more than two days old', color: const Color(0xFFD23B2F)),
              if (failed) row('Problem', '${b['error']}', color: const Color(0xFFD23B2F)),
              row(
                'Back up now',
                '',
                onTap: () => attempt(context, () async {
                  await app.call('POST', '/api/backup');
                  await app.sync();
                }),
              ),
              head('About'),
              row('Source code', 'github.com/testyfishy/personal-library'),
              row(
                'Licenses',
                '',
                onTap: () => showLicensePage(context: context, applicationName: 'Personal Library'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A lookup service that takes the person's own key. The key goes to their server and stays there.
typedef KeyService = ({String id, String name, String use, String where, Map<String, String> fields});
const keyServices = <KeyService>[
  (
    id: 'google_books',
    name: 'Google Books',
    use: 'Better matches for manga, light novels, art books and books.',
    where: 'Get one at console.cloud.google.com. Turn on the Books API, then create an API key under Credentials.',
    fields: {'GOOGLE_BOOKS_KEY': 'API key'},
  ),
  (
    id: 'igdb',
    name: 'IGDB',
    use: 'Covers and details for games, and searching games by title.',
    where: 'IGDB uses a Twitch account. Register an application at dev.twitch.tv/console, then copy its client ID and secret.',
    fields: {'IGDB_CLIENT_ID': 'Client ID', 'IGDB_CLIENT_SECRET': 'Client secret'},
  ),
];

class KeyDialog extends StatefulWidget {
  const KeyDialog(this.app, this.service, {super.key});
  final AppState app;
  final KeyService service;
  @override
  State<KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<KeyDialog> {
  late final boxes = {for (final k in widget.service.fields.keys) k: TextEditingController()};
  bool busy = false;
  String error = '';

  Future<void> _save(Map<String, String> values, String Function(bool checked) done) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final checked = await widget.app.saveKeys(widget.service.id, values);
      if (mounted) Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text(done(checked))));
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final s = widget.service;
    final on = widget.app.summary['keys']?[s.id]?['on'] == true;
    return AlertDialog(
      title: Text(s.name, style: const TextStyle(fontSize: 18)),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.use, style: const TextStyle(fontSize: 15)),
              const SizedBox(height: 8),
              SelectableText(s.where, style: TextStyle(fontSize: 14, color: look.dim)),
              for (final e in s.fields.entries)
                TextField(
                  controller: boxes[e.key],
                  autocorrect: false,
                  enableSuggestions: false,
                  obscureText: e.key.endsWith('SECRET'),
                  decoration: InputDecoration(labelText: on ? 'New ${e.value[0].toLowerCase()}${e.value.substring(1)}' : e.value),
                ),
              const SizedBox(height: 12),
              if (busy) LinearProgressIndicator(color: look.accent),
              if (error.isNotEmpty) Text(error, style: const TextStyle(fontSize: 15, color: Color(0xFFD23B2F))),
            ],
          ),
        ),
      ),
      actions: [
        if (on)
          TextButton(
            onPressed: busy ? null : () => _save({for (final k in boxes.keys) k: ''}, (_) => '${s.name} key removed'),
            child: const Text('Remove', style: TextStyle(color: Color(0xFFD23B2F))),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: busy
              ? null
              : () => _save({
                  for (final e in boxes.entries) e.key: e.value.text.trim(),
                }, (ok) => ok ? '${s.name} is on' : 'Saved, but ${s.name} didn’t answer, so the key isn’t checked yet'),
          child: const Text('Check and save'),
        ),
      ],
    );
  }
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'box.dart';
import 'cover.dart';
import 'detail.dart';
import 'hold.dart';
import 'main.dart';
import 'match.dart';
import 'model.dart';
import 'state.dart';
import 'ui.dart';
import 'volumes.dart';

/// Every library, and how many things in it still need a look.
class MatchesPage extends StatelessWidget {
  const MatchesPage({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context);
    return Column(
      children: [
        TitleBar('Matches', leading: settingsBack(context)),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 34),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: Text(
                  'Your server compares each item with what the book and game sources know, fills in what is missing, replaces bad covers, and checks which volumes each series has. '
                  'What it isn’t sure about is listed for you.',
                  style: TextStyle(fontSize: 14, height: 1.35, color: look.dim),
                ),
              ),
              for (final l in app.libraries)
                InkWell(
                  onTap: () => app.go(() => app.page = 'match:${l.id}'),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 56),
                    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                    decoration: BoxDecoration(
                      color: look.row,
                      border: Border(bottom: BorderSide(color: look.line)),
                    ),
                    child: Row(
                      children: [
                        Icon(libraryIcon(l.icon), color: look.accent, size: 26),
                        const SizedBox(width: 14),
                        Expanded(child: Text(l.name, style: const TextStyle(fontSize: 17))),
                        const SizedBox(width: 8),
                        Text(app.toLookAt(l) == 0 ? '' : '${app.toLookAt(l)} to look at', style: TextStyle(fontSize: 15, color: look.warn)),
                        Icon(Icons.chevron_right, color: look.dim, size: 22),
                      ],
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

/// The check of one library: start it, watch it, and settle what it found.
class CheckPage extends StatefulWidget {
  const CheckPage(this.library, {super.key});
  final Library library;
  @override
  State<CheckPage> createState() => _CheckPageState();
}

class _CheckPageState extends State<CheckPage> {
  Map<String, dynamic>? now;
  String error = '';
  Timer? _again;
  bool _asked = false;

  AppState get app => AppScope.of(context);
  String get path => '/api/libraries/${widget.library.id}/check';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_asked) ask();
    _asked = true;
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> ask([String method = 'GET']) async {
    _again?.cancel();
    final state = app, busy = now?['running'] != null;
    try {
      now = Map<String, dynamic>.from(await state.call(method, path));
      error = '';
    } on ApiError catch (e) {
      error = e.status == 404 ? 'Your server needs an update first.' : e.message;
    }
    if (!mounted) return;
    setState(() {});
    final running = now?['running'] != null;
    if (running) _again = Timer(Duration(seconds: error.isEmpty ? 2 : 10), ask);
    if (busy && !running) unawaited(state.sync()); // so new covers and details show
  }

  /// Settle one of them, then see what is left.
  Future<void> settle(Future<void> Function() work) async {
    if (await attempt(context, work) && mounted) await ask();
    if (mounted) unawaited(app.sync());
  }

  Future<void> open(Item item, {String saw = '', bool fixed = false}) async {
    final state = app, l = widget.library;
    final what = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      backgroundColor: Look.of(context).sheet,
      constraints: const BoxConstraints(maxWidth: 520),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    Cover(item, width: 56),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(item.heading, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
              for (final (key, icon, text) in [
                if (!l.isCard) ('cover', Icons.image_outlined, 'Change the cover'),
                if (l.isPrint && !item.inBox) ('box', Icons.inventory_2_outlined, 'It is a box set'),
                if (!l.isCard) ('match', Icons.search, 'Find the right match'),
                ('edit', Icons.edit_outlined, 'Edit details'),
                ('gone', Icons.remove_circle_outline, 'I don’t have this'),
                if (!fixed) ('fine', Icons.check, 'It is right as it is'),
              ])
                ListTile(
                  leading: Icon(icon, color: Look.of(context).accent),
                  title: Text(text, style: const TextStyle(fontSize: 16)),
                  onTap: () => Navigator.pop(c, key),
                ),
            ],
          ),
        ),
      ),
    );
    if (what == null || !mounted) return;
    switch (what) {
      case 'fine':
        await settle(() => state.call('POST', '/api/items/${item.id}/fine'));
      case 'gone':
        if (await sureToDelete(context, [item]) && mounted) await settle(() => state.remove(item.id));
      case 'cover':
        await changeCover(context, state, item);
        if (mounted) await ask();
      case 'box':
        await askInside(context, state, item);
        if (mounted) await ask();
      case 'edit':
        await showDialog<void>(context: context, builder: (_) => EditDialog(state, item));
        if (mounted) await ask();
      case 'match':
        final m = await showDialog<Match>(
          context: context,
          builder: (_) =>
              MatchDialog(state, item: item, library: l.isPrint ? '' : l.id, query: saw.isNotEmpty ? saw : (item.needsReview ? '' : item.title)),
        );
        if (m?.found != null && mounted) await settle(() => state.rematch(item.id, m!.found!));
    }
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context), l = widget.library, run = now?['running'] as Map?;
    final mine = {for (final i in app.items) i.id: i};
    final left = [
      for (final j in now?['left'] ?? const [])
        if (mine[j['id']] case final i?) (i, j as Map),
    ];
    final fixed = [
      for (final j in now?['fixed'] ?? const [])
        if (mine[j['id']] case final i?) (i, j as Map),
    ];
    final checks = l.isPrint || l.format == 'game', at = DateTime.tryParse(now?['at'] ?? '')?.toLocal();
    Widget head(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 7),
      child: Text(
        t,
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: look.dim),
      ),
    );
    final unsure = [
      for (final s in app.seriesOf(l))
        if (app.unsure(l, s.name).isNotEmpty) s,
    ];
    Widget row(Item i, String why, {String saw = '', bool warn = false, String? name, VoidCallback? onTap}) => InkWell(
      onTap: onTap ?? () => open(i, saw: saw, fixed: !warn),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
        decoration: BoxDecoration(
          color: look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          children: [
            Cover(i, width: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name ?? i.heading,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.2),
                  ),
                  const SizedBox(height: 2),
                  Text(why, style: TextStyle(fontSize: 14, height: 1.3, color: warn ? look.warn : look.dim)),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: look.dim, size: 22),
          ],
        ),
      ),
    );
    final done = run?['done'] ?? 0, of = run?['of'] ?? 0;
    final top = <Widget>[
      if (checks)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: run != null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(of == 0 ? 'Starting' : 'Checking $done of $of', style: const TextStyle(fontSize: 16)),
                    const SizedBox(height: 10),
                    LinearProgressIndicator(value: of == 0 ? null : done / of, color: look.accent, backgroundColor: look.line, minHeight: 4),
                  ],
                )
              : FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: look.accent,
                    foregroundColor: look.dark ? Colors.black : Colors.white,
                    minimumSize: const Size(double.infinity, 46),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => ask('POST'),
                  child: const Text('Check now', style: TextStyle(fontSize: 16)),
                ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
        child: Text(
          error.isNotEmpty
              ? error
              : !checks
              ? (l.isCard
                    ? 'Cards are matched by set and number when they are added.'
                    : 'No free source lists consoles, so nothing is looked up here.')
              : run != null
              ? 'You can leave this page. Your server carries on.'
              : at == null
              ? 'Not checked yet. Your server also checks new items by itself.'
              : 'Last checked ${prettyDate(isoDate(at))}.${now?['whole'] == false ? ' A source stopped answering, so some are left. Check again later.' : ''}',
          style: TextStyle(fontSize: 14, height: 1.35, color: look.dim),
        ),
      ),
      if (unsure.isNotEmpty) head('Lists of volumes, ${unsure.length}'),
      for (final s in unsure) row(s.face, app.unsure(l, s.name).join('\n'), warn: true, name: s.name, onTap: () => fixVolumes(context, l, s.name)),
      if (left.isNotEmpty) head('Needs a look, ${left.length}'),
    ];
    return Column(
      children: [
        TitleBar(l.name, leading: settingsBack(context)),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 34),
            itemCount: top.length + left.length + (fixed.isEmpty ? 0 : fixed.length + 1),
            itemBuilder: (context, n) {
              if (n < top.length) return top[n];
              if ((n -= top.length) < left.length) {
                final (i, j) = left[n];
                return row(i, (j['why'] as List).join('\n'), saw: j['saw'] ?? '', warn: true);
              }
              if ((n -= left.length) == 0) return head('Put right, ${fixed.length}');
              final (i, j) = fixed[n - 1];
              return row(i, [for (final d in j['did']) d == 'cover' ? 'New cover' : 'Details filled in'].join(', '));
            },
          ),
        ),
      ],
    );
  }
}

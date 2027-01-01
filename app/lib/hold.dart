import 'package:material_ui/material_ui.dart';

import 'cover.dart';
import 'main.dart';
import 'many.dart';
import 'model.dart';
import 'shelf.dart';
import 'shelves.dart';
import 'state.dart';
import 'ui.dart';
import 'volumes.dart';

/// Holding anything opens this: what it is and what there is of it, one tap each, then everything else that can be done.
/// While several are being ticked, holding ticks one more. [name] and [open] are for a whole series, set or deck.
Future<void> hold(BuildContext context, List<Item> some, {String name = '', VoidCallback? open}) async {
  final app = AppScope.of(context);
  if (app.picking || some.isEmpty) return app.pick(some);
  final v = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Look.of(context).sheet,
    constraints: const BoxConstraints(maxWidth: 520),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
    builder: (_) => ListenableBuilder(listenable: app, builder: (context, _) => _Menu(some, name, open != null)),
  );
  if (v == null || !context.mounted) return;
  final l = app.libraryOf(some.first), ids = [for (final i in some) i.id];
  Future<void> change(Map<String, dynamic> to) => attempt(context, () => app.many(to, ids: ids));
  switch (v) {
    case 'select':
      app.pick(some);
    case 'open':
      open!();
    case 'tags':
      final to = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => LabelDialog(app, some));
      if (to != null && context.mounted) await change(to);
    case 'shelf':
      final to = await pickPlace(context, some.length == 1 ? some.first.places.firstOrNull ?? '' : '');
      if (to != null && context.mounted) await change({'location': to});
    case 'move':
      final to = await pick(context, 'Move to', {for (final l in app.libraries) l.id: l.name}, l.id);
      if (to != null && to != l.id && context.mounted) await change({'library_id': to});
    case 'cover':
      await changeCover(context, app, some.first);
    case 'volumes':
      await fixVolumes(context, l, name);
    case 'left':
      await askLeft(context, some, name);
    case 'delete':
      if (await sureToDelete(context, some, name) && context.mounted) await change({'delete': true});
  }
}

Future<bool> sureToDelete(BuildContext context, List<Item> some, [String name = '']) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete ${some.length == 1 ? some.first.heading : (name.isEmpty ? plural(some.length, 'item') : 'all of $name')}?'),
        content: Text(
          '${some.length == 1 ? 'Its' : 'Their'} dates, notes and copies go too. This can’t be undone. For something you sold or gave away, “No longer here” keeps a record.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Keep')),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete', style: TextStyle(color: Color(0xFFD23B2F))),
          ),
        ],
      ),
    ) ??
    false;

class _Menu extends StatelessWidget {
  const _Menu(this.some, this.name, this.opens);
  final List<Item> some;
  final String name;
  final bool opens;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), one = some.length == 1;
    final ids = {for (final i in some) i.id}, now = app.items.where((i) => ids.contains(i.id)).toList();
    if (now.isEmpty) return const SizedBox();
    final l = app.libraryOf(now.first), game = l.format == 'game';

    void mark(Map<String, dynamic> change) => attempt(context, () => app.mark(now, change));
    String? same(String Function(Item) of) => {for (final i in now) of(i)}.singleOrNull; // null when they differ
    Widget head(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 7),
      child: Text(
        t,
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: look.dim),
      ),
    );
    Widget act(String id, IconData icon, String text, {Color? color}) => InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => Navigator.pop(context, id),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 9),
        child: Column(
          children: [
            Icon(icon, color: color ?? look.accent, size: 25),
            const SizedBox(height: 5),
            Text(
              text,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.35),
              style: TextStyle(fontSize: 13, height: 1.2, color: color),
            ),
          ],
        ),
      ),
    );
    final acts = [
      act('select', Icons.check_circle_outline, one ? 'Select' : 'Select all'),
      if (opens) act('open', Icons.open_in_full, 'Open'),
      act('tags', Icons.sell_outlined, 'Tags'),
      act('shelf', Icons.shelves, 'Shelf'),
      if (one && !l.isCard) act('cover', Icons.image_outlined, 'Cover'),
      if (!one && l.isPrint && now.any((i) => i.volume != null)) act('volumes', Icons.fact_check_outlined, 'Volumes'),
      act('move', Icons.drive_file_move_outline, 'Move'),
      act('left', Icons.logout, 'Sold or gone'),
      act('delete', Icons.delete_outline, 'Delete', color: const Color(0xFFE5564A)),
    ];
    final media = same((i) => i.media.first), state = same((i) => i.status), has = same((i) => i.completeness);
    final key = media == 'key_card' || now.any((i) => i.platform.contains('Switch 2')); // nothing else has them
    final boxed = now.every((i) => !i.media.contains('digital')) || now.any((i) => i.completeness.isNotEmpty || i.collector);
    final parts = {for (final k in l.conditions.keys.where((k) => k.isNotEmpty)) k: l.conditions[k]!};

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  Cover(now.first, width: l.isHardware ? 64 : 42),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          one ? now.first.heading : name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 18, height: 1.2, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          one
                              ? [
                                  now.first.platform,
                                  if (now.first.isCard) now.first.number,
                                  if (now.first.copyCount > 1) '${now.first.copyCount} copies',
                                ].where((t) => t.isNotEmpty).join(', ')
                              : plural(now.length, l.noun),
                          style: TextStyle(fontSize: 14, color: look.dim),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            for (var r = 0; r < acts.length; r += 4)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [for (var k = r; k < r + 4; k++) Expanded(child: k < acts.length ? acts[k] : const SizedBox())],
                ),
              ),
            if (game) ...[
              head('It is'),
              Chips(
                {
                  for (final MapEntry(key: k, value: v) in mediaNames.entries)
                    if (k != 'key_card' || key) k: v,
                  'collector': 'Collector’s edition',
                },
                (k) => k == 'collector' ? now.every((i) => i.collector) : media == k,
                (k) => mark(k == 'collector' ? {'collector': !now.every((i) => i.collector)} : {'media': k}),
              ),
            ],
            if (!l.isPrint && boxed) ...[
              head(l.isCard ? 'Condition' : 'What you have of it'),
              Chips(parts, (k) => has == k, (k) => mark({'completeness': has == k ? '' : k})),
            ],
            if (!l.isHardware && !l.isCard) ...[
              head(one ? 'Where you are with it' : 'Mark all of them'),
              Chips(
                {
                  for (final s in const ['unread', 'in_progress', 'done']) s: l.status(s),
                },
                (k) => state == k,
                (k) {
                  if (state == k) return;
                  attempt(context, () => one ? app.edit(now.first.id, {'status': k}) : app.many({'status': k}, ids: ids));
                },
              ),
            ],
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }
}

/// Choices side by side, as many as fit on a line.
class Chips extends StatelessWidget {
  const Chips(this.all, this.on, this.tap, {super.key});
  final Map<String, String> all;
  final bool Function(String) on;
  final void Function(String) tap;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final MapEntry(:key, :value) in all.entries)
            Semantics(
              button: true,
              selected: on(key),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => tap(key),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: on(key) ? look.accent : look.row,
                    border: Border.all(color: on(key) ? look.accent : look.line),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    value,
                    style: TextStyle(
                      fontSize: 15,
                      color: on(key) ? (look.dark ? Colors.black : Colors.white) : look.text,
                      fontWeight: on(key) ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// No longer here -------------------------------------------------------------

/// How it left, when, and a line about it. For one copy of several, with its [copyId].
Future<bool> askLeft(BuildContext context, List<Item> some, [String name = '', String copyId = '']) async {
  final app = AppScope.of(context);
  final v = await showDialog<Map<String, String>>(context: context, builder: (_) => _LeftDialog(some, name, copyId.isNotEmpty));
  if (v == null || !context.mounted) return false;
  final ok = await attempt(
    context,
    () => copyId.isEmpty
        ? app.many({'gone': v['how'], 'left_on': v['on'], 'note': v['note']}, ids: [for (final i in some) i.id])
        : app.copyGone(copyId, v['how']!, v['on']!, v['note']!),
  );
  if (ok && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('It is under “No longer here” now, in the Library tab. It can come back from there.')));
  }
  return ok;
}

class _LeftDialog extends StatefulWidget {
  const _LeftDialog(this.some, this.name, this.copy);
  final List<Item> some;
  final String name;
  final bool copy;
  @override
  State<_LeftDialog> createState() => _LeftDialogState();
}

class _LeftDialogState extends State<_LeftDialog> {
  String how = 'sold';
  DateTime on = DateTime.now();
  final note = TextEditingController();

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context), n = widget.some.length;
    final what = n > 1 ? (widget.name.isEmpty ? plural(n, 'item') : 'All of ${widget.name}, $n in all') : widget.some.first.heading;
    return AlertDialog(
      title: const Text('No longer here', style: TextStyle(fontSize: 18)),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                child: Text(widget.copy ? 'This copy of $what' : what, style: TextStyle(fontSize: 15, color: look.dim)),
              ),
              Chips(leftNames, (k) => how == k, (k) => setState(() => how = k)),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                child: TextButton(
                  onPressed: () async {
                    final d = await showDatePicker(context: context, initialDate: on, firstDate: DateTime(1970), lastDate: DateTime.now());
                    if (d != null) setState(() => on = d);
                  },
                  child: Text('On ${prettyDate(isoDate(on))}', style: const TextStyle(fontSize: 16)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: note,
                  maxLength: 200,
                  decoration: const InputDecoration(labelText: 'Note, if you like', counterText: ''),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(context, {'how': how, 'on': isoDate(on), 'note': note.text.trim()}),
          child: const Text('Done', style: TextStyle(fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }
}

/// What was sold, traded, given away or lost, the latest first.
class GoneScreen extends StatefulWidget {
  const GoneScreen({super.key});
  @override
  State<GoneScreen> createState() => _GoneScreenState();
}

class _GoneScreenState extends State<GoneScreen> {
  List<Map<String, dynamic>>? all;
  String error = '';
  int _count = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (app.goneCount == _count) return;
    _count = app.goneCount;
    _load(app);
  }

  Future<void> _load(AppState app) async {
    try {
      final got = await app.gone();
      if (mounted) setState(() => all = got);
    } on ApiError catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), list = all;
    Widget say(String t) => Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        t,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 16, height: 1.4, color: look.dim),
      ),
    );
    return Column(
      children: [
        TitleBar('No longer here', leading: BackTo('Library', app.leaveExtra)),
        Expanded(
          child: list == null
              ? Center(child: error.isEmpty ? const CircularProgressIndicator() : say(error))
              : list.isEmpty
              ? say('Nothing has left. Hold anything in a library to mark it as sold, traded, given away or lost.')
              : ListView(
                  padding: const EdgeInsets.only(bottom: 34),
                  children: [for (final g in list) _row(app, g, Item(Map<String, dynamic>.from(g['item'])))],
                ),
        ),
      ],
    );
  }

  Widget _row(AppState app, Map<String, dynamic> g, Item i) => CardRow(
    picture: Cover(i, width: app.libraryOf(i).isHardware ? 64 : 48),
    title: i.heading,
    lines: [
      fact(context, '${leftNames[g['how']]}, ${prettyDate(g['left_on'])}', size: 14),
      if (i.platform.isNotEmpty) fact(context, i.platform),
      if (g['note'] != '') fact(context, g['note']),
    ],
    end: Icon(Icons.chevron_right, color: Look.of(context).dim, size: 22),
    onTap: () async {
      final v = await pick(context, i.heading, const {'back': 'It is here again', 'forget': 'Take it off this list for good'}, '');
      if (v == null || !mounted) return;
      await attempt(context, () => v == 'back' ? app.backAgain(g['id']) : app.forgetGone(g['id']));
      if (mounted) await _load(app);
    },
  );
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'main.dart';
import 'model.dart';
import 'state.dart';
import 'ui.dart';

typedef Json = Map<String, dynamic>;

/// Which volumes of a series there are, as the server has it: what the sources say, and what the person said, who has the last word.
class VolumeList {
  VolumeList(this.app, this.library, this.series);
  final AppState app;
  final Library library;
  final String series;
  Json now = {};

  Json get _who => {'library_id': library.id, 'series': series};
  List<int> numbers(Object? v) => [for (final n in v as List? ?? const []) (n as num).toInt()];

  Json get ruling => now['ruling'] ?? {};
  List<int> get have => numbers(now['have']);
  List<int> get missing => numbers(now['missing']);
  List<int> get never => numbers(ruling['never']);
  Json get own => ruling['own'] ?? {};
  List<Json> get later => List<Json>.from(now['later'] ?? const []);
  bool get ended => ruling['ended'] == true;
  bool get looking => now['looking'] == true;

  /// The last one that is out, as far as anybody knows.
  int get last =>
      (ruling['last'] as num?)?.toInt() ??
      [
        ...have,
        for (final j in later)
          if (Later(j).out) Later(j).volume,
      ].fold(0, (a, b) => a > b ? a : b);

  Future<void> load() => _take(app.call('GET', Uri(path: '/api/volumes', queryParameters: _who.cast<String, String>()).toString()));
  Future<void> look() => _take(app.call('POST', '/api/volumes/look', body: _who));

  /// The person's word, all of it, with these parts changed.
  Future<void> say(Json change) async {
    await _take(
      app.call(
        'PUT',
        '/api/volumes',
        body: {
          ..._who,
          for (final k in const ['last', 'ended', 'never', 'own', 'right'])
            if (ruling[k] != null) k: ruling[k],
          ...change,
        },
      ),
    );
    unawaited(app.sync());
  }

  Future<void> forget() => say({'last': null, 'ended': false, 'never': <int>[], 'own': <String, dynamic>{}, 'right': <String>[]});

  Future<void> leaveOut(Iterable<int> ns) => say({
    'never': {...never, ...ns}.toList(),
    'own': {...own}..removeWhere((n, _) => ns.contains(int.parse(n))),
  });

  /// Real after all, with what is known about each.
  Future<void> keep(Map<int, Json> ns) => say({
    'never': [...never.where((n) => !ns.containsKey(n))],
    'own': {...own, for (final MapEntry(:key, :value) in ns.entries) '$key': value},
  });

  Future<void> _take(Future<dynamic> answer) async {
    try {
      now = Json.from(await answer);
    } on ApiError catch (e) {
      throw e.status == 404 || e.status == 405
          ? ApiError('Your server needs an update first, or doesn’t know this series yet.', status: e.status)
          : e;
    }
  }
}

/// How many volumes a series has, and anything wrong with that list, set straight by hand.
Future<void> fixVolumes(BuildContext context, Library l, String series) {
  final list = VolumeList(AppScope.of(context), l, series);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Look.of(context).sheet,
    constraints: const BoxConstraints(maxWidth: 560),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
    builder: (_) => _VolumesSheet(list),
  );
}

/// The same for one volume, straight from where it shows.
Future<void> fixVolume(BuildContext context, Library l, String series, int volume) async {
  final list = VolumeList(AppScope.of(context), l, series);
  if (!await attempt(context, list.load) || !context.mounted) return;
  await showDialog<void>(context: context, builder: (_) => _VolumeDialog(list, volume));
}

class _VolumesSheet extends StatefulWidget {
  const _VolumesSheet(this.list);
  final VolumeList list;
  @override
  State<_VolumesSheet> createState() => _VolumesSheetState();
}

class _VolumesSheetState extends State<_VolumesSheet> {
  VolumeList get list => widget.list;
  String error = '';
  bool busy = false;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    act(list.load);
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> act(Future<void> Function() work) async {
    _again?.cancel();
    setState(() => busy = true);
    final was = list.looking;
    try {
      await work();
      error = '';
    } on ApiError catch (e) {
      error = e.message;
    }
    if (!mounted) return;
    setState(() => busy = false);
    if (list.looking) _again = Timer(const Duration(seconds: 2), () => act(list.load));
    if (was && !list.looking) unawaited(list.app.sync());
  }

  Future<void> edit([int? volume]) async {
    await showDialog<void>(context: context, builder: (_) => _VolumeDialog(list, volume));
    if (mounted) setState(() {});
  }

  Future<void> setLast() async {
    final c = TextEditingController(text: '${list.last}');
    final n = await showDialog<int>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Which is the last volume that is out?', style: TextStyle(fontSize: 18)),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Volume', helperText: 'Any that come out later still show', helperMaxLines: 2),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, int.tryParse(c.text.trim())), child: const Text('Save')),
        ],
      ),
    );
    if (n != null && n > 0) await act(() => list.say({'last': n}));
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context), now = list.now, doubts = List<Json>.from(now['doubts'] ?? const []);
    final later = {for (final j in list.later) Later(j).volume: Later(j)}, gone = [...list.missing, ...later.keys];
    final source = '${now['source'] ?? ''}', by = '${now['by'] ?? ''}', at = DateTime.tryParse('${now['at'] ?? ''}')?.toLocal();
    Widget head(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Text(
        t,
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: look.dim),
      ),
    );
    Widget row(String label, String value, VoidCallback? onTap, {IconData? icon, bool button = false}) => InkWell(
      onTap: busy ? null : onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.fromLTRB(16, 11, 12, 11),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: look.line)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(label, style: TextStyle(fontSize: 16, color: button ? look.accent : look.text)),
            ),
            Text(value, style: TextStyle(fontSize: 16, color: look.dim)),
            if (onTap != null && !button) Icon(icon ?? Icons.chevron_right, color: look.dim, size: 22),
          ],
        ),
      ),
    );
    Widget doubt(Json d) {
      final add = List<Json>.from(d['add'] ?? const []), ns = [for (final v in add) Later(v).volume];
      final nobody = add.isEmpty && later.isEmpty && source.isEmpty;
      Widget answer(String text, VoidCallback onTap, {bool main = false}) => main
          ? FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: look.accent,
                foregroundColor: look.dark ? Colors.black : Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: busy ? null : onTap,
              child: Text(text),
            )
          : TextButton(onPressed: busy ? null : onTap, child: Text(text));
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline, color: look.warn, size: 21),
                const SizedBox(width: 10),
                Expanded(child: Text('${d['say']}', style: const TextStyle(fontSize: 16, height: 1.3))),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (add.isNotEmpty) ...[
                  answer('Add ${ranges(ns)}', () {
                    final known = {
                      for (final v in add) Later(v).volume: {'released': v['released'] ?? '', if (by.isNotEmpty) 'source': by},
                    };
                    act(() => list.keep(known));
                  }, main: true),
                  answer('Leave ${ns.length == 1 ? 'it' : 'them'} out', () => act(() => list.leaveOut(ns))),
                ] else ...[
                  if (nobody) answer('There are more', setLast, main: true),
                  answer(nobody ? 'That is all of them' : 'It is right as it is', () {
                    act(
                      () => list.say({
                        'right': [...?list.ruling['right'] as List?, d['say']],
                      }),
                    );
                  }),
                ],
              ],
            ),
          ],
        ),
      );
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .88),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 14),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 2),
              child: Text(list.series, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                error.isNotEmpty
                    ? error
                    : now.isEmpty
                    ? 'Asking your server'
                    : list.looking
                    ? 'Asking every source again. This can take a minute.'
                    : [
                        if (at == null)
                          'Not looked up yet.'
                        else ...[
                          source.isEmpty ? 'No source lists any after yours.' : 'From $source.',
                          if (by.isNotEmpty && doubts.isEmpty && (now['alone'] as List).isEmpty) '$by says the same.',
                          if (by.isNotEmpty && (now['alone'] as List).isNotEmpty) '$by doesn’t list ${ranges(list.numbers(now['alone']))}.',
                          'Checked ${prettyDate(isoDate(at))}.',
                        ],
                      ].join(' '),
                style: TextStyle(fontSize: 14, height: 1.35, color: error.isEmpty ? look.dim : look.warn),
              ),
            ),
            if (busy || list.looking)
              const Padding(padding: EdgeInsets.fromLTRB(16, 10, 16, 0), child: LinearProgressIndicator(minHeight: 2))
            else
              const SizedBox(height: 12),
            if (now.isNotEmpty) ...[
              for (final d in doubts) doubt(d),
              head('How many there are'),
              row('Last volume that is out', '${list.last}', setLast),
              Material(
                type: MaterialType.transparency,
                shape: Border(top: BorderSide(color: look.line)),
                child: SwitchListTile(
                  contentPadding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
                  title: const Text('The series has ended', style: TextStyle(fontSize: 16)),
                  value: list.ended,
                  onChanged: busy ? null : (on) => act(() => list.say({'ended': on, 'last': list.last})),
                ),
              ),
              head(gone.isEmpty ? 'You have them all' : 'Volumes you don’t have, ${gone.length}'),
              for (final n in gone)
                row('Vol. $n', switch (later[n]) {
                  null => '',
                  final v when !v.out => 'Due ${v.when}',
                  final v => v.when,
                }, () => edit(n)),
              row('Add one that isn’t listed', '', edit, button: true),
              if (list.never.isNotEmpty) ...[
                head('Left out'),
                for (final n in list.never)
                  row(
                    'Vol. $n',
                    'Put back',
                    () => act(
                      () => list.say({
                        'never': [...list.never.where((v) => v != n)],
                      }),
                    ),
                    icon: Icons.undo,
                  ),
              ],
              head('Sources'),
              if ('${now['url']}'.isNotEmpty)
                row('See it at $by', '', () => launchUrl(Uri.parse(now['url']), mode: LaunchMode.externalApplication), icon: Icons.open_in_new),
              row('Ask every source again', '', () => act(list.look), icon: Icons.refresh),
              if (list.ruling['last'] != null || list.never.isNotEmpty || list.own.isNotEmpty || (list.ruling['right'] as List).isNotEmpty)
                row('Undo everything I set here', '', () => act(list.forget), icon: Icons.undo),
            ],
          ],
        ),
      ),
    );
  }
}

/// One volume: when it came out, its barcode, or that there is no such book.
class _VolumeDialog extends StatefulWidget {
  const _VolumeDialog(this.list, this.volume);
  final VolumeList list;
  final int? volume; // none for one that isn't listed
  @override
  State<_VolumeDialog> createState() => _VolumeDialogState();
}

class _VolumeDialogState extends State<_VolumeDialog> {
  VolumeList get list => widget.list;
  late final Json known = list.later.where((j) => Later(j).volume == widget.volume).firstOrNull ?? {};
  late final number = TextEditingController(text: '${widget.volume ?? ''}');
  late final isbn = TextEditingController(text: '${known['isbn'] ?? ''}');
  late String released = known['released'] ?? '';
  bool busy = false;

  int? get volume => widget.volume ?? int.tryParse(number.text.trim());

  Future<void> save(Future<void> Function() work) async {
    setState(() => busy = true);
    final ok = await attempt(context, work);
    if (!mounted) return;
    ok ? Navigator.pop(context) : setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context), n = volume, mine = known['source'] as String?;
    final changed = isbn.text.trim() != '${known['isbn'] ?? ''}' || released != '${known['released'] ?? ''}';
    return AlertDialog(
      title: Text(widget.volume == null ? 'Add a volume' : '${list.series}, Vol. ${widget.volume}', style: const TextStyle(fontSize: 18)),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.volume == null)
                TextField(
                  controller: number,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Volume'),
                ),
              InkWell(
                onTap: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: DateTime.tryParse(released) ?? DateTime.now(),
                    firstDate: DateTime(1950),
                    lastDate: DateTime(DateTime.now().year + 3, 12, 31),
                  );
                  if (d != null) setState(() => released = isoDate(d));
                },
                child: InputDecorator(
                  decoration: const InputDecoration(labelText: 'Release date', suffixIcon: Icon(Icons.calendar_today_outlined, size: 20)),
                  isEmpty: released.isEmpty,
                  child: released.isEmpty ? null : Text(Later({'volume': 1, 'released': released}).when, style: const TextStyle(fontSize: 16)),
                ),
              ),
              TextField(
                controller: isbn,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Barcode',
                  helperText: 'If you know it, your server finds the date and the cover',
                  helperMaxLines: 2,
                ),
              ),
              if (mine != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text('From $mine', style: TextStyle(fontSize: 14, color: look.dim)),
                ),
              if (widget.volume != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: TextButton(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: busy ? null : () => save(() => list.leaveOut([widget.volume!])),
                    child: const Text('There is no such book'),
                  ),
                ),
              if (busy) const Padding(padding: EdgeInsets.only(top: 14), child: LinearProgressIndicator()),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: busy || n == null || n < 1 || (widget.volume != null && !changed)
              ? null
              : () => save(
                  () => list.keep({
                    n: {
                      'released': released == '${known['released'] ?? ''}' && isbn.text.trim() != '${known['isbn'] ?? ''}' ? '' : released,
                      'isbn': isbn.text.trim(),
                    },
                  }),
                ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

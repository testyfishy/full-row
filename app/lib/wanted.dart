import 'package:material_ui/material_ui.dart';

import 'buy.dart';
import 'hold.dart';
import 'main.dart';
import 'model.dart';
import 'platforms.dart';
import 'state.dart';
import 'ui.dart';

/// Put something on the list that isn't from a series here: ordered months ahead, or only seen somewhere. No barcode needed.
Future<void> addWanted(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Look.of(context).sheet,
  constraints: const BoxConstraints(maxWidth: 520),
  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
  builder: (context) => const AddWanted(),
);

/// The day something should arrive. '' for no day, and null when nothing was picked.
Future<String?> pickArrival(BuildContext context, String now) async {
  final today = DateTime.now(), first = DateTime(today.year - 1), had = DateTime.tryParse(now);
  final day = await showDatePicker(
    context: context,
    helpText: 'When should it arrive?',
    initialDate: had == null || had.isBefore(first) ? today : had,
    firstDate: first,
    lastDate: DateTime(today.year + 6, 12, 31),
  );
  return day == null ? null : isoDate(day);
}

class AddWanted extends StatefulWidget {
  const AddWanted({super.key});
  @override
  State<AddWanted> createState() => _AddWantedState();
}

class _AddWantedState extends State<AddWanted> {
  final title = TextEditingController(), volume = TextEditingController(), from = TextEditingController();
  late final app = AppScope.of(context);
  late final libraries = [
    for (final l in app.libraries)
      if (!l.isCard) l,
  ];
  late Library library = app.gameLibrary ?? libraries.first;
  List<Map<String, dynamic>>? results;
  Map<String, dynamic>? found; // the one tapped, for its cover and its date
  String platform = '', state = 'ordered', due = '', error = '';
  bool busy = false;

  @override
  void dispose() {
    for (final c in [title, volume, from]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get game => library.format == 'game';

  /// The consoles there are games for here, the newest first, after those the game is known to be on.
  List<String> get consoles {
    final on = List<String>.from(found?['consoles'] ?? const []);
    final mine = {
      for (final i in app.items)
        if (i.libraryId == library.id && i.platform.isNotEmpty) i.platform,
      ...app.trackGames.keys,
    };
    final all = on.isEmpty ? mine : on.toSet();
    return all.toList()..sort((a, b) => platformOf(a).place.compareTo(platformOf(b).place));
  }

  Future<void> _search() async {
    if (title.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = '';
      found = results = null;
    });
    try {
      final q = Uri(queryParameters: {'q': title.text.trim(), 'library_id': library.id}).query;
      results = List<Map<String, dynamic>>.from((await app.call('GET', '/api/search?$q'))['results']);
    } on ApiError catch (e) {
      error = e.offline ? 'No connection. You can still add it as typed, and its cover comes later.' : e.message;
    }
    if (mounted) setState(() => busy = false);
  }

  void _take(Map<String, dynamic> r) => setState(() {
    found = r;
    results = null;
    final n = r['volume'] as num?;
    title.text = n != null && '${r['series'] ?? ''}'.isNotEmpty ? r['series'] : r['title'];
    volume.text = n == null ? '' : '${n.floor()}';
    if (!consoles.contains(platform)) platform = consoles.length == 1 ? consoles.first : '';
  });

  Future<void> _add() async {
    final name = title.text.trim();
    final missing = name.isEmpty ? 'Type a title first.' : (game && platform.isEmpty ? 'Pick the console it is for.' : '');
    if (missing.isNotEmpty) return setState(() => error = missing);
    await attempt(context, () async {
      await app.want(
        library,
        name,
        [int.tryParse(volume.text.trim()) ?? 0],
        state,
        platform: game ? platform : '',
        coverUrl: '${found?['cover_url'] ?? ''}',
        released: '${found?['released'] ?? ''}',
        due: due,
        note: from.text.trim(),
      );
      if (mounted) Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context), out = found == null || '${found!['released'] ?? ''}'.isEmpty ? null : Later({...found!, 'volume': 0});
    Widget box(Widget child) => Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 0), child: child);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 18, 16, 0),
                child: Text('Add to the list', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
              ),
              listHead(context, 'Library'),
              Chips(
                {for (final l in libraries) l.id: l.name},
                (id) => id == library.id,
                (id) => setState(() {
                  library = libraries.firstWhere((l) => l.id == id);
                  found = results = null;
                  platform = error = '';
                }),
              ),
              box(
                TextField(
                  controller: title,
                  textInputAction: TextInputAction.search,
                  textCapitalization: TextCapitalization.words,
                  onSubmitted: (_) => _search(),
                  decoration: InputDecoration(
                    labelText: library.isPrint ? 'Title or series' : 'Title',
                    suffixIcon: IconButton(
                      tooltip: 'Search',
                      icon: Icon(Icons.search, color: look.accent),
                      onPressed: busy ? null : _search,
                    ),
                  ),
                ),
              ),
              if (busy) LinearProgressIndicator(minHeight: 2, color: look.accent),
              if (results != null && results!.isEmpty)
                box(Text('No match found. You can still add it as typed.', style: TextStyle(fontSize: 15, color: look.dim))),
              for (final r in results ?? const <Map<String, dynamic>>[])
                ListTile(
                  title: Text('${r['title']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  subtitle: Text(
                    [
                      (r['consoles'] as List?)?.join(', ') ?? r['creators'],
                      prettyDate('${r['released'] ?? ''}'),
                    ].where((s) => '${s ?? ''}'.isNotEmpty).join('\n'),
                    style: TextStyle(fontSize: 14, color: look.dim),
                  ),
                  onTap: () => _take(r),
                ),
              if (results == null || results!.isEmpty) ...[
                if (game) ...[
                  listHead(context, 'Console'),
                  Chips({for (final p in consoles) p: p}, (p) => p == platform, (p) => setState(() => platform = p)),
                  if (consoles.isEmpty || found == null)
                    box(
                      TextButton(
                        onPressed: () async {
                          final p = await pick<String>(context, 'Console', {for (final p in allPlatforms) p: p}, platform);
                          if (p != null) setState(() => platform = p);
                        },
                        child: Text(
                          platform.isEmpty || consoles.contains(platform) ? 'Another console' : platform,
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                    ),
                ] else if (library.isPrint)
                  box(
                    TextField(
                      controller: volume,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Volume, if it has one'),
                    ),
                  ),
                listHead(context, 'I have'),
                Chips(const {'ordered': 'Ordered it', 'want': 'Still to buy it'}, (k) => k == state, (k) => setState(() => state = k)),
                const SizedBox(height: 8),
                ListTile(
                  leading: Icon(Icons.event_outlined, color: look.accent),
                  title: Text(due.isEmpty ? 'Arrival date, if you know it' : 'Arrives ${prettyDate(due)}', style: const TextStyle(fontSize: 16)),
                  subtitle: due.isEmpty && out != null
                      ? Text(out.out ? 'First came out ${out.when}' : 'Comes out ${out.when}', style: TextStyle(fontSize: 14, color: look.dim))
                      : null,
                  trailing: due.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'No date',
                          icon: Icon(Icons.close, color: look.dim),
                          onPressed: () => setState(() => due = ''),
                        ),
                  onTap: () async {
                    final day = await pickArrival(context, due);
                    if (day != null) setState(() => due = day);
                  },
                ),
                box(
                  TextField(
                    controller: from,
                    maxLength: 120,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Store', hintText: 'Limited Run Games', counterText: ''),
                  ),
                ),
                if (error.isNotEmpty) box(Text(error, style: const TextStyle(fontSize: 15, color: Color(0xFFD23B2F)))),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: busy ? null : _add,
                      style: FilledButton.styleFrom(
                        backgroundColor: look.accent,
                        foregroundColor: look.dark ? Colors.black : Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      child: const Text('Add', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

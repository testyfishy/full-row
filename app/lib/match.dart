import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'state.dart';
import 'ui.dart';

/// What the person said it is: something they have, or the details of something found.
typedef Match = ({Item? mine, Map<String, dynamic>? found});

/// Find out what something is by its name. For a barcode nobody knows, or an item that was taken for another one.
/// Nothing changes until one is picked and confirmed.
class MatchDialog extends StatefulWidget {
  const MatchDialog(this.app, {super.key, this.code = '', this.item, this.library = '', this.query = ''});
  final AppState app;
  final String code, library, query;
  final Item? item; // the one to correct, if there is one
  @override
  State<MatchDialog> createState() => _MatchDialogState();
}

class _MatchDialogState extends State<MatchDialog> {
  late final words = TextEditingController(text: widget.query);
  late String library = widget.library; // empty: books, each to the library it belongs in
  List<Map<String, dynamic>>? found;
  bool busy = false;
  String error = '';

  AppState get app => widget.app;

  Future<void> search() async {
    final q = words.text.trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus(); // the keyboard would cover what it finds
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final where = Uri(queryParameters: {'q': q, if (library.isNotEmpty) 'library_id': library}).query;
      found = List<Map<String, dynamic>>.from((await app.call('GET', '/api/search?$where', seconds: 25))['results']);
    } on ApiError catch (e) {
      error = e.message;
    }
    if (mounted) setState(() => busy = false);
  }

  /// The last word before anything is added or changed.
  Future<void> confirm(Map<String, dynamic> f) async {
    final printed = app.libraries.where((l) => l.isPrint);
    var home = (f['library_id'] ?? library) as String; // typed names have none
    if (home.isEmpty) home = (printed.where((l) => l.json['sorts'].contains('book')).firstOrNull ?? printed.firstOrNull ?? app.library).id;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(widget.item == null ? 'Add this?' : 'Use these details?', style: const TextStyle(fontSize: 18)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name(f), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                if (about(f).isNotEmpty) Text(about(f), style: TextStyle(fontSize: 15, color: Look.of(c).dim)),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: home,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Library'),
                  onChanged: (v) => set(() => home = v!),
                  items: [
                    for (final l in app.libraries)
                      if (!l.isCard) DropdownMenuItem(value: l.id, child: Text(l.name)),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Back')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: Text(widget.item == null ? 'Add it' : 'Use these')),
          ],
        ),
      ),
    );
    if (yes == true && mounted) Navigator.pop<Match>(context, (mine: null, found: {...f, 'library_id': home}));
  }

  static String name(Map<String, dynamic> f) => [f['title'], if ((f['subtitle'] ?? '') != '') f['subtitle']].join(': ');
  static String about(Map<String, dynamic> f) => [
    f['creators'],
    (f['platforms'] as List?)?.join(', '),
    f['publisher'],
    '${f['released'] ?? ''}'.split('-').first,
  ].where((s) => (s ?? '') != '').join(', ');

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context), q = words.text.trim();
    final said = q.toLowerCase().split(' ').where((w) => w.isNotEmpty);
    final mine = widget.code.isEmpty || q.length < 2
        ? const <Item>[]
        : app.items.where((i) => !i.needsReview && !app.libraryOf(i).isCard && said.every(i.searchText.contains)).take(6).toList();
    Widget head(String t) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Text(
        t,
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: look.dim),
      ),
    );
    Widget line(String title, String under, VoidCallback onTap, {Widget? cover}) => InkWell(
      onTap: busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            if (cover != null) ...[cover, const SizedBox(width: 10)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  if (under.isNotEmpty)
                    Text(
                      under,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, color: look.dim),
                    ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: look.dim),
          ],
        ),
      ),
    );
    return AlertDialog(
      title: Text(widget.item == null ? 'What is it?' : 'Find the right match', style: const TextStyle(fontSize: 18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.code.isNotEmpty) Text('Barcode ${widget.code}', style: TextStyle(fontSize: 14, color: look.dim)),
              TextField(
                controller: words,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => search(),
                decoration: const InputDecoration(labelText: 'Title and author'),
              ),
              DropdownButtonFormField<String>(
                initialValue: library,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Look for'),
                onChanged: (v) => setState(() {
                  library = v!;
                  found = null;
                }),
                items: [
                  const DropdownMenuItem(value: '', child: Text('Any book')),
                  for (final l in app.libraries)
                    if (!l.isCard) DropdownMenuItem(value: l.id, child: Text(l.name)),
                ],
              ),
              if (busy)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(color: look.accent),
                ),
              if (error.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(error, style: const TextStyle(fontSize: 15, color: Color(0xFFD23B2F))),
                ),
              if (mine.isNotEmpty) head('Already yours'),
              for (final i in mine)
                line(i.heading, app.libraryOf(i).name, () => Navigator.pop<Match>(context, (mine: i, found: null)), cover: Cover(i, width: 30)),
              if (found != null) head(found!.isEmpty ? 'Nothing found. Try fewer words, or use the name as typed' : 'Found'),
              for (final f in found ?? const <Map<String, dynamic>>[]) line(name(f), about(f), () => confirm(f)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(onPressed: busy || q.isEmpty ? null : () => confirm({'title': q}), child: const Text('Use as typed')),
        TextButton(onPressed: busy || q.isEmpty ? null : search, child: const Text('Search')),
      ],
    );
  }
}

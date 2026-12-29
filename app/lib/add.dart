import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'state.dart';
import 'ui.dart';

/// For things with no barcode: search by name and tap the match, or add the name as typed.
class AddByTitle extends StatefulWidget {
  const AddByTitle(this.app, this.libraryId, this.on, {super.key});
  final AppState app;
  final String libraryId; // empty: start with the first games library, where barcodes are rarest
  final DateTime on;
  @override
  State<AddByTitle> createState() => _AddByTitleState();
}

class _AddByTitleState extends State<AddByTitle> {
  final title = TextEditingController(), platform = TextEditingController();
  late Library library =
      widget.app.libraries.where((l) => widget.libraryId.isEmpty ? l.format == 'game' : l.id == widget.libraryId).firstOrNull ?? widget.app.library;
  List<Map<String, dynamic>>? results;
  String finish = '';
  bool busy = false;
  String error = '';

  Future<void> _run(Future<void> Function() work) async {
    if (title.text.trim().isEmpty) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await work();
    } on ApiError catch (e) {
      error = e.message;
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _search() => _run(() async {
    final q = Uri(queryParameters: {'q': title.text.trim(), 'library_id': library.id}).query;
    results = List<Map<String, dynamic>>.from((await widget.app.call('GET', '/api/search?$q'))['results']);
  });

  Future<void> _add(Map<String, dynamic> found) => _run(() async {
    final typed = platform.text.trim();
    final code = _isbn(found);
    final item = await widget.app.create({
      ...found
        ..remove('platforms')
        ..remove('source')
        ..remove('kind')
        ..remove('isbn')
        ..remove('code'),
      if (library.isCard) 'finish': finish,
      'library_id': library.id,
      'code': ?code,
      if (!library.isPrint && !library.isCard && typed.isNotEmpty) 'platform': typed,
      'acquired_on': isoDate(widget.on),
    });
    if (!mounted) return;
    Navigator.pop(context);
    widget.app.go(() => widget.app.tab = 0);
    await widget.app.select(item.id);
  });

  String? _isbn(Map<String, dynamic> f) => switch ((f['code'] ?? f['isbn'] ?? '') as String) {
    '' => null,
    final code when library.isCard && finish.isNotEmpty => '$code:$finish',
    final code => code,
  };

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return AlertDialog(
      title: const Text('Add by title', style: TextStyle(fontSize: 18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<String>(
                initialValue: library.id,
                decoration: const InputDecoration(labelText: 'Library'),
                onChanged: (v) => setState(() {
                  library = widget.app.libraries.firstWhere((l) => l.id == v);
                  results = null;
                  finish = '';
                }),
                items: [for (final l in widget.app.libraries) DropdownMenuItem(value: l.id, child: Text(l.name))],
              ),
              TextField(
                controller: title,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(labelText: library.isCard ? 'Card name' : 'Title'),
              ),
              if (library.isCard)
                DropdownButtonFormField<String>(
                  key: ValueKey(library.id),
                  initialValue: finish,
                  decoration: const InputDecoration(labelText: 'Finish'),
                  onChanged: (v) => setState(() => finish = v!),
                  items: [for (final f in finishNames[library.game]!.entries) DropdownMenuItem(value: f.key, child: Text(f.value))],
                )
              else if (!library.isPrint)
                TextField(
                  controller: platform,
                  decoration: const InputDecoration(labelText: 'Platform'),
                ),
              const SizedBox(height: 12),
              if (busy) LinearProgressIndicator(color: look.accent),
              if (error.isNotEmpty) Text(error, style: const TextStyle(fontSize: 15, color: Color(0xFFD23B2F))),
              if (results != null && results!.isEmpty)
                Text('No match found. You can still add it as typed.', style: TextStyle(fontSize: 15, color: look.dim)),
              for (final r in results ?? const <Map<String, dynamic>>[])
                InkWell(
                  onTap: busy ? null : () => _add({...r}),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                [r['title'], if ((r['subtitle'] ?? '') != '') r['subtitle']].join(': '),
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                              ),
                              Text(
                                [
                                  if (library.isCard) ...[r['series'], r['number']] else r['creators'],
                                  (r['platforms'] as List?)?.join(', '),
                                  r['publisher'],
                                  '${r['released'] ?? ''}'.split('-').first,
                                ].where((s) => (s ?? '') != '').join(', '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 14, color: look.dim),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.add, color: look.accent),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(onPressed: busy ? null : () => _add({'title': title.text.trim()}), child: const Text('Add as typed')),
        TextButton(onPressed: busy ? null : _search, child: const Text('Search')),
      ],
    );
  }
}

import 'package:material_ui/material_ui.dart';

import 'main.dart';
import 'model.dart';
import 'state.dart';
import 'ui.dart';

/// Pick a deck that was bought ready to play. The cards it came with are sorted into it, or added.
Future<void> chooseDeck(BuildContext context, Library l) async {
  final app = AppScope.of(context);
  final d = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => _DeckDialog(app, l));
  if (d == null || !context.mounted) return;
  final add = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(d['name']),
      content: const Text(
        'Sort the cards you already have into it, or also add every card in it that isn’t here yet? With the second, there is nothing to scan.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Only sort')),
        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Add its cards')),
      ],
    ),
  );
  if (add == null || !context.mounted) return;
  var added = 0;
  final ok = await attempt(context, () async => added = await app.addDeck(l, d['file'], add: add));
  if (ok && add && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(added == 0 ? 'Every card was here already' : 'Added ${plural(added, 'card')}')));
  }
}

class _DeckDialog extends StatefulWidget {
  const _DeckDialog(this.app, this.library);
  final AppState app;
  final Library library;
  @override
  State<_DeckDialog> createState() => _DeckDialogState();
}

class _DeckDialogState extends State<_DeckDialog> {
  late final all = widget.app.allDecks(widget.library);
  String query = '';

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return AlertDialog(
      title: const Text('Which deck?', style: TextStyle(fontSize: 18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      contentPadding: const EdgeInsets.fromLTRB(0, 12, 0, 0),
      content: SizedBox(
        width: 460,
        height: 520,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: TextField(
                decoration: const InputDecoration(hintText: 'Name or set', prefixIcon: Icon(Icons.search, size: 20)),
                onChanged: (v) => setState(() => query = v),
              ),
            ),
            Expanded(
              child: FutureBuilder(
                future: all,
                builder: (context, got) {
                  if (got.hasError) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          '${got.error}',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: look.dim),
                        ),
                      ),
                    );
                  }
                  if (!got.hasData) return const Center(child: CircularProgressIndicator());
                  final words = query.toLowerCase().split(' ').where((w) => w.isNotEmpty);
                  final list = got.data!.where((d) => words.every('${d['name']} ${d['about']} ${d['set']}'.toLowerCase().contains)).toList();
                  if (list.isEmpty) {
                    return Center(
                      child: Text('No deck by that name', style: TextStyle(color: look.dim)),
                    );
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.only(top: 6),
                    itemCount: list.length,
                    itemBuilder: (context, n) => ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                      title: Text(list[n]['name'], style: const TextStyle(fontSize: 16)),
                      subtitle: Text(list[n]['about'], style: TextStyle(fontSize: 13, color: look.dim)),
                      onTap: () => Navigator.pop(context, list[n]),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
    );
  }
}

/// Take a deck away, after asking. Its cards stay.
Future<void> dropDeck(BuildContext context, Deck d) async {
  final app = AppScope.of(context);
  final yes = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Not one of your decks?'),
      content: Text('Its cards stay in your library, sorted by set. ${d.name} won’t be found on its own again, but you can add it back.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Keep')),
        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Take it away')),
      ],
    ),
  );
  if (yes == true && context.mounted && await attempt(context, () => app.removeDeck(d))) app.leaveSeries();
}

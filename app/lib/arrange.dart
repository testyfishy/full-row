import 'package:material_ui/material_ui.dart';

import 'decks.dart';
import 'hold.dart';
import 'layout.dart';
import 'main.dart';
import 'model.dart';
import 'state.dart';
import 'ui.dart';

/// Sort on top, then how things look, then filters. Every tap shows right away behind the sheet.
Future<void> arrange(BuildContext context, {bool inside = false}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Look.of(context).sheet,
  barrierColor: Colors.black26,
  constraints: const BoxConstraints(maxWidth: 520),
  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
  builder: (_) => Pane(fits: Pane.of(context), child: _Arrange(inside)),
);

const shapes = {'covers': 'Covers only', 'cards': 'Cards', 'details': 'Detailed', 'compact': 'Compact'};
const gamePictures = {'box': 'The box', 'poster': 'The poster'};
const panes = {'series': 'With a series', 'always': 'Always', 'never': 'Never'};

/// How large covers and cards are drawn. It moves the shelf behind it while it is dragged.
class SizeSlider extends StatelessWidget {
  const SizeSlider(this.shape, {super.key, this.inside = false, this.outer, this.shop = false});
  final String shape;
  final bool inside, shop;
  final bool? outer; // which screen it is for. By default, the one in use
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), covers = shape == 'covers', small = outer ?? !app.large;
    final key = AppState.sizeKey(shape, inside: inside, outer: small, shop: shop);
    return Row(
      children: [
        const SizedBox(width: 16),
        Icon(Icons.photo_size_select_small, size: 18, color: look.dim),
        Expanded(
          child: Slider(
            value: app.sizeOf(shape, inside: inside, outer: small, shop: shop).clamp(covers ? .5 : .8, covers ? 2.6 : 2.4),
            min: covers ? .5 : .8,
            max: covers ? 2.6 : 2.4,
            activeColor: look.accent,
            semanticFormatterCallback: (v) => '${(v * 100).round()} percent',
            onChanged: (v) => app.go(() => app.defaults[key] = v),
            onChangeEnd: (v) => app.setDefault(key, v),
          ),
        ),
        Icon(Icons.photo_size_select_actual_outlined, size: 24, color: look.dim),
        const SizedBox(width: 16),
      ],
    );
  }
}

class _Arrange extends StatelessWidget {
  const _Arrange(this.inside);
  final bool inside; // a series, rather than the library
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), l = app.library;
    final platforms = app.platforms(l), played = !l.isCard && !l.isHardware;
    final shape = inside ? app.inShape : app.shape, fits = Pane.of(context);
    Widget head(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Text(
        t,
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: look.dim),
      ),
    );
    Widget choices(Map<String, String> all, bool Function(String k) on, void Function(String k) tap) => Chips(all, on, tap);
    void flip(Set<String> set, String k) => app.go(() => set.contains(k) ? set.remove(k) : set.add(k));
    return SingleChildScrollView(
      padding: EdgeInsets.only(bottom: 16 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (inside) ...[
            head('Order'),
            choices(
              l.isCard
                  ? const {'up': 'First number first', 'down': 'Last number first'}
                  : const {'up': 'First volume first', 'down': 'Last volume first'},
              (k) => app.defaults['inOrder'] == k,
              (k) => app.setDefault('inOrder', k),
            ),
          ] else ...[
            head('Sort by'),
            choices(
              {
                'title': l.isPrint ? 'Series' : 'Name',
                'creator': l.isPrint
                    ? 'Author'
                    : l.isCard
                    ? 'Artist'
                    : 'Developer',
                if (platforms.length > 1 && app.by != 'platform') 'platform': 'Platform',
                'added': 'Newest first',
              },
              (k) => app.sort == k,
              (k) => app.go(() => app.sort = k),
            ),
          ],
          if (!inside && (l.isPrint || l.format == 'game') && app.defaults['letters'] == true && app.sort == 'added')
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                'The letters along the edge show when it is sorted by ${l.isPrint ? 'series or author' : 'name or developer'}.',
                style: TextStyle(fontSize: 13, color: look.dim),
              ),
            ),
          head('Show as'),
          choices(shapes, (k) => shape == k, (k) => inside ? app.showInside(k) : app.show(shape: k)),
          if (shape != 'compact') ...[
            if (app.defaults['folds'] == true) head(app.large ? 'Size, on the inner screen' : 'Size, on the outer screen'),
            SizeSlider(shape, inside: inside),
          ],
          if (!inside && !l.isHardware) ...[
            const SizedBox(height: 8),
            choices(
              switch (l.format) {
                'game' => const {'platform': 'By platform', '': 'All together'},
                'card' => {if (app.decksIn(l).isNotEmpty) 'deck': 'By deck', 'series': 'By set', '': 'Every card'},
                _ => const {'series': 'By series', '': 'Every volume'},
              },
              (k) => app.by == k,
              (k) => app.show(by: k),
            ),
            if (l.isCard && l.game == 'mtg')
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 4),
                child: TextButton(
                  onPressed: () => chooseDeck(context, l),
                  child: const Text('Add a deck you bought', style: TextStyle(fontSize: 16)),
                ),
              ),
          ],
          if (!inside && l.format == 'game') ...[
            head('Picture'),
            choices(gamePictures, (k) => app.defaults['gameShelf'] == k, (k) => app.setDefault('gameShelf', k)),
            head('Picture in the preview'),
            choices(gamePictures, (k) => app.defaults['gamePreview'] == k, (k) => app.setDefault('gamePreview', k)),
          ],
          if (!inside && shape == 'covers' && l.format == 'game') ...[
            head('On each cover'),
            choices(
              const {'platforms': 'Platform', 'media': 'PHY, KEY or DIGI', 'conditions': 'What you have of it'},
              (k) => app.defaults[k] == true,
              (k) => app.setDefault(k, app.defaults[k] != true),
            ),
          ],
          if (!inside && shape == 'covers' && app.grouped && l.isPrint) ...[
            head('On each cover'),
            choices(
              const {'counts': 'How many volumes', 'lacks': 'How many are missing'},
              (k) => app.defaults[k] == true,
              (k) => app.setDefault(k, app.defaults[k] != true),
            ),
          ],
          if (fits) ...[
            head('Preview at the side'),
            choices(panes, (k) => app.defaults['pane'] == k, (k) => app.setDefault('pane', k)),
            if (app.defaults['pane'] != 'never') ...[
              const SizedBox(height: 8),
              choices(const {'lock': 'Lock its width', 'half': 'Even halves'}, (k) => k == 'lock' && app.defaults['paneLock'] == true, (k) {
                k == 'lock' ? app.setDefault('paneLock', app.defaults['paneLock'] != true) : app.setLayout({paneKey(MediaQuery.sizeOf(context)): .5});
              }),
            ],
          ],
          if (inside && l.isPrint) ...[
            head('Point out'),
            choices(
              const {'missing': 'Missing volumes', 'newer': 'New and upcoming ones'},
              (k) => app.defaults[k] == true,
              (k) => app.setDefault(k, app.defaults[k] != true),
            ),
          ],
          if (!inside) ...[
            if (played || platforms.length > 1) head('Filter'),
            if (played)
              choices(
                {
                  for (final s in const ['unread', 'in_progress', 'done']) s: l.status(s),
                  if (l.isPrint) 'gaps': 'Missing volumes',
                },
                (k) => k == 'gaps' ? app.onlyGaps : app.statuses.contains(k),
                (k) => k == 'gaps' ? app.go(() => app.onlyGaps = !app.onlyGaps) : flip(app.statuses, k),
              ),
            if (platforms.length > 1) ...[
              const SizedBox(height: 8),
              choices({for (final p in platforms) p: p}, app.onPlatforms.contains, (k) => flip(app.onPlatforms, k)),
            ],
            if (l.format == 'game')
              if ({
                    for (final i in app.inLibrary(l)) ...i.media,
                    for (final i in app.inLibrary(l))
                      if (i.collector) 'collector',
                  }
                  case final has when has.length > 1) ...[
                const SizedBox(height: 8),
                choices(
                  {
                    for (final k in [...mediaNames.keys, 'collector'])
                      if (has.contains(k)) k: mediaNames[k] ?? 'Collector’s edition',
                  },
                  app.onMedia.contains,
                  (k) => flip(app.onMedia, k),
                ),
              ],
            if (!l.isPrint)
              if ({for (final i in app.inLibrary(l)) i.completeness} case final has when has.length > 1) ...[
                head(l.isCard ? 'Condition' : 'What you have of it'),
                choices(
                  {
                    for (final MapEntry(:key, :value) in l.conditions.entries)
                      if (has.contains(key)) key: value,
                  },
                  app.onConditions.contains,
                  (k) => flip(app.onConditions, k),
                ),
              ],
            if ({for (final i in app.inLibrary(l)) ...i.labels}.toList()..sort() case final tags when tags.isNotEmpty) ...[
              head('Tags'),
              choices({for (final t in tags) t: t}, app.onLabels.contains, (k) => flip(app.onLabels, k)),
            ],
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
            child: Row(
              mainAxisAlignment: inside ? MainAxisAlignment.end : MainAxisAlignment.spaceBetween,
              children: [
                if (!inside)
                  TextButton(
                    onPressed: app.filtered.isEmpty ? null : () => app.go(app.resetFilters),
                    child: const Text('Reset filters', style: TextStyle(fontSize: 16)),
                  ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Done', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

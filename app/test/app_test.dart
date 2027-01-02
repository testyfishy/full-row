import 'dart:convert';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show Response;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:local_auth_platform_interface/local_auth_platform_interface.dart';
import 'package:personal_library/bar.dart';
import 'package:personal_library/box.dart';
import 'package:personal_library/cover.dart';
import 'package:personal_library/detail.dart';
import 'package:personal_library/library.dart';
import 'package:personal_library/layout.dart';
import 'package:personal_library/main.dart';
import 'package:personal_library/many.dart';
import 'package:personal_library/match.dart';
import 'package:personal_library/model.dart';
import 'package:personal_library/platforms.dart';
import 'package:personal_library/reader.dart';
import 'package:personal_library/remind.dart';
import 'package:personal_library/series.dart';
import 'package:personal_library/shelf.dart';
import 'package:personal_library/state.dart';
import 'package:personal_library/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Item vol(String series, int n, {String library = 'm', String status = 'unread', String code = ''}) => Item({
  'id': '$series$n',
  'library_id': library,
  'title': '$series $n',
  'series': series,
  'volume': n,
  'status': status,
  'barcodes': code,
  'creators': 'A Very Long Author Name, And Another One',
  'platform': library == 'm' ? '' : 'Super Nintendo',
  'acquired_on': '2026-01-0$n',
});

Item card(String id, String number, int copies, {String code = ''}) => Item({
  'id': id,
  'library_id': 'c',
  'title': id,
  'series': 'Final Fantasy',
  'number': number,
  'finish': 'foil',
  'creators': 'An Artist',
  'barcodes': code,
  'copies': copies,
});

/// A few cards the way the server sends them: a line for each set, then a line for each card.
const magic = '''
=fin\tFinal Fantasy\tFIN\t2025\t309
12\tAerith Gainsborough\t\tnf
100\tCloud, Midgar Mercenary\t\tnf
100★\tCloud, Midgar Mercenary\t\tf
=stx\tStrixhaven\tSTX\t2021\t275
=inv\tInvasion\tINV\t2000\t350
64\tOpt\t\tnf
=dom\tDominaria\tDOM\t2018\t269
60\tOpt\t\tnf
61\tPrecognition Field\t\tnf
''';

Library lib(String id, String name, String format, String view) =>
    Library({'id': id, 'name': name, 'format': format, 'view': view, 'icon': '', 'sorts': []});

/// A box set of two volumes, some things on a shelf, and a shopping list.
AppState withBox(AppState app) {
  app.items.addAll([
    Item({
      'id': 'box',
      'library_id': 'm',
      'title': 'Boxed, Vol. 1-2 Collector Box Set',
      'series': 'Boxed',
      'holds': '1-2',
      'barcodes': '9781975349899',
    }),
    for (final n in [1, 2])
      Item({
        'id': 'Boxed$n',
        'library_id': 'm',
        'title': 'Boxed, Vol. $n',
        'series': 'Boxed',
        'volume': n,
        'box': 'box',
        'status': 'unread',
        'labels': 'signed, for sale',
        'places': 'Shelf 2',
      }),
  ]);
  app.summary['places'] = ['Shelf 2', 'A Rather Long Name For A Box In The Closet'];
  app.summary['wants'] = [
    {'library_id': 'm', 'series': 'Frieren', 'family': 'frieren', 'volume': 3, 'state': 'want'},
    {'library_id': 'm', 'series': 'Frieren', 'family': 'frieren', 'volume': 7, 'state': 'ordered'},
  ];
  return app;
}

AppState games() => state()
  ..libraries = [lib('g', 'Games', 'game', 'covers')]
  ..libraryId = 'g'
  ..items = [
    for (final (title, platform) in [('Zelda', 'Nintendo Switch'), ('Astro', 'PlayStation 5'), ('Kart', 'Nintendo Switch 2')])
      Item({'id': title, 'library_id': 'g', 'title': title, 'platform': platform, 'status': 'unread', 'copies': 1}),
  ];

AppState state() => AppState()
  ..ready = true
  ..server = 'https://pc.example.ts.net'
  ..token = 't'
  ..libraries = [
    lib('m', 'Manga', 'print', 'series'),
    lib('g', 'Games I Have Collected For A Decade', 'game', 'covers'),
    lib('a', 'Art Books', 'print', 'covers'),
    lib('c', 'Magic Cards', 'card', 'covers'),
  ]
  ..items = [
    vol('Frieren', 1, status: 'done', code: '9781974725762'),
    vol('Frieren', 2),
    vol('Frieren', 5),
    vol('A Game With Quite A Long Title', 1, library: 'g'),
    card('Cloud, Midgar Mercenary', 'FIN 100', 4),
  ]
  ..summary = {
    'newer': {
      'm': {
        'frieren': [
          {'volume': 6, 'released': '2024-04-22', 'title': 'Frieren, Vol. 6', 'isbn': ''},
          {'volume': 7, 'released': '2999-03', 'title': 'Frieren, Vol. 7', 'isbn': ''},
        ],
      },
    },
  };

void main() {
  test('series shows the gaps', () {
    final app = state();
    final s = app.seriesOf(app.libraries.first).single;
    expect(s.missing, [3, 4]);
    expect(ranges([1, 3, 4, 5, 9]), '1, 3–5, 9');
  });

  test('cards sort by number, and several of one is not a duplicate', () {
    final app = state();
    app.items.add(card('Aerith', 'FIN 9', 1));
    expect(app.seriesOf(app.libraries.last).single.items.map((i) => i.title), ['Aerith', 'Cloud, Midgar Mercenary']);
    expect(app.duplicates, isEmpty);
    expect(app.items.last.finishName, 'Foil');
    expect(cardCode('pkm', 'sv03.5', '006/165', 'holo'), 'pkm:sv03.5:6:holo');
    expect(cardCode('pkm', 'swsh12.5gg', 'GG01', ''), 'pkm:swsh12.5gg:gg01');
  });

  test('a set shows how much of it is here, and another art of a card fills its place', () {
    final app = state()..cards['mtg'] = CardIndex('mtg', magic);
    app.items.add(card('Cloud, Midgar Mercenary', 'FIN 100★', 1, code: 'mtg:fin:100★:foil'));
    final p = app.progress(app.seriesOf(app.libraries.last).single)!;
    expect((p.have, p.of, p.missing.single.name), (1, 2, 'Aerith Gainsborough'));
  });

  test('cards are sorted into the decks they came in', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final app = state();
    Item c(String name, int n, {int copies = 1}) => card(name, 'FIN $n', copies, code: 'mtg:fin:$n:foil');
    app.items = [c('Cloud', 100, copies: 2), c('Aerith', 12), c('Island', 300, copies: 3), c('Tifa', 9), c('Barret (Showcase)', 400)];
    Map<String, dynamic> deck(String name, List<List<Object>> cards) => {
      'library_id': 'c',
      'file': name,
      'name': name,
      'about': '',
      'credit': '',
      'cover': '',
      'cards': cards,
    };
    expect(app.by, isNot('deck'));
    app.libraryId = 'c';
    expect((app.by, app.shape), ('series', 'covers'));
    app.summary['decks'] = [
      deck('Limit Break', [
        ['mtg:fin:100', 'Cloud', 1],
        ['mtg:fin:12', 'Aerith', 1],
        ['mtg:fin:294', 'Island', 2], // the same card in another art fills its place
      ]),
      deck('Counter Blitz', [
        ['mtg:fin:100', 'Cloud', 1],
        ['mtg:fin:294', 'Island', 2],
      ]),
    ];
    expect(app.by, 'deck');
    final all = app.seriesOf(app.library);
    expect(all.map((s) => s.name), ['Counter Blitz', 'Limit Break', 'Final Fantasy']);
    expect(all.map((s) => s.items.length), [2, 3, 2]);
    expect([for (final s in all) app.progress(s)?.have], [2, 4, null]);
    expect(all.first.lacks, ['mtg:fin:294']);
    app.show(by: 'series');
    expect(app.seriesOf(app.library).single.items.length, 5);
  });

  test('games are grouped by platform, each in the order that was chosen', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final app = state()..libraryId = 'g';
    Item game(String title, String platform, String added) =>
        Item({'id': title, 'library_id': 'g', 'title': title, 'platform': platform, 'acquired_on': added});
    app.items = [
      game('Zelda', 'Nintendo Switch', '2026-01-01'),
      game('Astro', 'PlayStation 5', '2026-01-02'),
      game('Mario', 'Nintendo Switch', '2026-01-03'),
      game('Pong', 'Some Old Box', ''),
      game('Kart', 'Nintendo Switch 2', ''),
    ];
    expect((app.by, app.shape), ('platform', 'covers'));
    expect(app.visible.map((i) => i.title), ['Kart', 'Mario', 'Zelda', 'Astro', 'Pong']);
    app.sort = 'added';
    app.sort = 'title';
    app.items.last.json['acquired_on'] = '';
    expect(app.sectionsOf(app.visible).map((s) => (s.name, s.from, s.count)), [
      ('Nintendo Switch 2', 0, 1),
      ('Nintendo Switch', 1, 2),
      ('PlayStation 5', 3, 1),
      ('Some Old Box', 4, 1),
    ]);
    app.items.first.json['acquired_on'] = '2026-01-04';
    app.sort = 'added';
    expect(app.visible.map((i) => i.title), ['Kart', 'Zelda', 'Mario', 'Astro', 'Pong']);
    app.show(by: '');
    expect(app.visible.map((i) => i.title), ['Zelda', 'Mario', 'Astro', 'Kart', 'Pong']);
    app.libraryId = 'm'; // another library keeps its own order
    expect(app.sort, 'title');
    expect(
      [
        for (final p in ['PlayStation 4', 'PS Vita', 'Nintendo 3DS', 'PSP', 'PC', 'Atari 2600']) platformOf(p).short,
      ],
      ['PS4', 'Vita', '3DS', 'PSP', 'PC', 'Atari 2600'],
    );
  });

  testWidgets('the shopping list shows the cover of the volume itself, or none', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final app = withBox(state())..extra = 'shopping';
    (app.summary['wants'] as List).first['cover'] = 'three.webp';
    await tester.pumpWidget(LibraryApp(app));
    final covers = tester.widgetList<VolumeCover>(find.byType(VolumeCover));
    expect(covers.map((c) => c.file), ['three.webp']);
    expect(find.byType(Cover), findsNothing); // no other volume's in its place
    expect(find.text('Frieren'), findsNWidgets(2)); // what it is, until the cover is there
    await tester.tap(find.byTooltip('Sort and filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cards'));
    await tester.pumpAndSettle();
    expect(app.defaults['shopShape'], 'cards');
    expect(tester.widgetList<VolumeCover>(find.byType(VolumeCover)).map((c) => c.file), unorderedEquals(['three.webp', '']));
  });

  test('a bar goes beside the clock only where there is room for it', () {
    const duo = Size(669, 951);
    expect(besideClock(duo, 82, null)?.right, 144);
    expect(besideClock(duo, 82, (top: 24, left: 16, right: 230))?.right, 230); // a timer runs beside the clock
    expect(besideClock(duo, 82, (top: 82, left: 0, right: 0)), null); // iOS says it belongs below
    expect(besideClock(const Size(393, 852), 59, null), null);
    expect(besideClock(const Size(820, 1180), 32, null), null); // an iPad
    expect(besideClock(const Size(951, 669), 0, null), null);
  });

  testWidgets('open and upright, every bar shares the row of the clock and stays clear of it', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(669, 951);
    tester.view.padding = const FakeViewPadding(top: 82, bottom: 34);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final app = withBox(state())..look = 'dark';
    app.defaults['pane'] = 'never';
    await tester.pumpWidget(LibraryApp(app));
    for (final (go, right) in <(void Function(), Finder)>[
      (() {}, find.byTooltip('Search')),
      (() => app.openLibrary(app.libraries.first), find.byTooltip('Search')),
      (() => app.searching = true, find.text('Cancel')),
      (() => app.searching = false, find.byTooltip('Search')),
      (() => app.picked.add('Frieren1'), find.byTooltip('Stop selecting')),
      (() => app.picked.clear(), find.byTooltip('Search')),
      (() => app.enterSeries('Frieren'), find.byTooltip('View')),
    ]) {
      app.go(go);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(TopBar)).height, inInclusiveRange(82, 83));
      expect(tester.getCenter(right).dy, inInclusiveRange(40, 56));
      expect(tester.getRect(right).right, lessThanOrEqualTo(669 - 144));
    }
    barSpot.value = (top: 24, left: 16, right: 250);
    await tester.pump();
    expect(tester.getRect(find.byTooltip('View')).right, lessThanOrEqualTo(669 - 250));
    barSpot.value = null;
  });

  testWidgets('letters go to a game within the platform on screen', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(466, 678);
    tester.view.padding = const FakeViewPadding(right: 84, bottom: 34);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final app = state()
      ..libraryId = 'g'
      ..inside = true
      ..items = [
        for (final p in ['Nintendo Switch', 'PlayStation 4'])
          for (var n = 0; n < 60; n++) Item({'id': '$p$n', 'library_id': 'g', 'title': '${String.fromCharCode(65 + n ~/ 3)}ame $n', 'platform': p}),
      ];
    await tester.pumpWidget(LibraryApp(app));
    await tester.pump();
    Item top() => tester
        .widgetList<Cover>(find.byType(Cover))
        .where((c) => tester.getTopLeft(find.byWidget(c)).dy >= 48 + 38 - 2)
        .reduce((a, b) => tester.getTopLeft(find.byWidget(a)).dy <= tester.getTopLeft(find.byWidget(b)).dy ? a : b)
        .item;
    final strip = tester.widget<LetterStrip>(find.byType(LetterStrip));
    strip.onGo(strip.first['M']!);
    await tester.pump();
    expect((top().title[0], top().platform), ('M', 'Nintendo Switch'));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(top().platform, 'PlayStation 4');
    strip.onGo(strip.first['H']!);
    await tester.pump();
    expect((top().title[0], top().platform), ('H', 'PlayStation 4'));
    app.sort = 'added';
    app.go(() {});
    await tester.pump();
    expect(find.byType(LetterStrip), findsNothing);
  });

  test('back closes one thing at a time', () {
    final app = state()
      ..inside = true
      ..openSeries = 'Frieren'
      ..selectedId = 'Frieren1';
    app.back!();
    expect((app.selectedId, app.openSeries), (null, 'Frieren'));
    app.back!();
    expect((app.openSeries, app.inside), (null, true));
    app.back!();
    expect((app.inside, app.back), (false, null));
  });

  test('duplicates are second copies and things listed twice', () {
    final app = state();
    app.items.first.json['copies'] = 2;
    app.items.addAll([
      for (final (id, title, why) in [
        ('a', 'Torna - The Golden Country', ''),
        ('b', 'Torna the Golden Country', ''),
        ('c', 'Shenmue III', ''),
        ('d', 'Shenmue I & II', ''),
      ])
        Item({'id': id, 'library_id': 'g', 'title': title, 'duplicate': why}),
    ]);
    expect(app.duplicates.map((i) => i.id).toSet(), {'Frieren1', 'a', 'b'});
    app.items.first.json['duplicate'] = 'no';
    expect(app.duplicates.length, 2);
  });

  test('ownership is known without a connection', () async {
    final r = await state().scan('9781974725762', on: DateTime(2026));
    expect(r.result, 'owned');
  });

  const screens = {
    'closed': Size(466, 678),
    'closed sideways': Size(678, 466),
    'open': Size(951, 669),
    'open rotated': Size(669, 951),
    'ordinary iPhone': Size(393, 852),
  };
  for (final MapEntry(key: name, value: size) in screens.entries) {
    for (final scale in [1.0, 1.4, 2.0]) {
      testWidgets('fits $name at text size $scale', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        final tall = name == 'open rotated' || name == 'ordinary iPhone';
        tester.view.padding = name == 'open rotated'
            ? const FakeViewPadding(top: 82, bottom: 34)
            : tall
            ? const FakeViewPadding(top: 59, bottom: 34)
            : const FakeViewPadding(right: 84, bottom: 34);
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final app = withBox(state());
        await tester.pumpWidget(LibraryApp(app));
        for (final go in <void Function()>[
          () => app.openLibrary(app.libraries[0]),
          () => app.views[app.library.id] = 'series covers',
          () => app.views[app.library.id] = 'series compact',
          () => app.views[app.library.id] = 'compact',
          () => app.views[app.library.id] = 'covers',
          () => app.views.clear(),
          () => app.statuses = {'unread', 'done'},
          () => app.onlyGaps = true,
          () => app.resetFilters(),
          () => app.views[app.library.id] = 'series details',
          () => app.previewed = 'Frieren',
          () => app.defaults['pane'] = 'always',
          () => app.defaults['pane'] = 'series',
          () => app.enterSeries('Frieren'),
          for (final shape in ['covers', 'details', 'compact', 'cards']) () => app.views['m/in'] = shape,
          () => app.defaults['inSize'] = app.defaults['inRowSize'] = app.defaults['size'] = app.defaults['rowSize'] = 2.4,
          () => app.views['m/in'] = 'covers',
          () => app.defaults['inSize'] = app.defaults['inRowSize'] = app.defaults['size'] = app.defaults['rowSize'] = 1.0,
          () => app.select('Frieren1'),
          () => app.select(null),
          () => app.openLibrary(app.libraries[1]),
          () => app.openLibrary(app.libraries[3]),
          () => app.views[app.library.id] = 'series',
          () => app.openSeries = 'Final Fantasy',
          () => app.tab = 3,
          () {
            app.tab = 0;
            app.openSeries = null;
            app.selectedId = 'Cloud, Midgar Mercenary';
            app.detail = app.items.last;
          },
          () => app.selectedId = app.detail = null,
          () => app.showDuplicates = true,
          () => app.showDuplicates = false,
          () => app.inside = false,
          for (final e in ['releases', 'shopping', 'shelves', 'shelf:Shelf 2', '']) () => app.extra = e,
          () => app.defaults['releases'] = 'month',
          () => app.extra = 'releases',
          () => app.extra = '',
          () => app.openLibrary(app.libraries[0]),
          () => app.picked.addAll(['Frieren1', 'Frieren2']),
          () => app.views['m'] = 'series covers',
          () => app.openSeries = 'Frieren',
          for (final shape in ['covers', 'details', 'compact', 'cards']) () => app.views['m/in'] = shape,
          () => app.picked.clear(),
          () => app.enterSeries('Boxed'),
          for (final shape in ['covers', 'details', 'compact', 'cards']) () => app.views['m/in'] = shape,
          () => app.select('box'),
          () => app.select('Boxed1'),
          () => app.leaveSeries(),
          () => app.tab = 1,
          () => app.tab = 2,
          for (final p in [
            'appearance',
            'browsing',
            'inside',
            'moving',
            'scanning',
            'sources',
            'security',
            'server',
            'backups',
            'about',
            'libraries',
            'matches',
            'buying',
            'match:m',
            'match:c',
          ])
            () => app.page = p,
          () => app.page = 'devices',
          () => app.asking = {
            'id': 'x',
            'device': 'Android phone',
            'options': [12, 47, 90],
          },
          () => app.asking = null,
          () => app.token = '',
          () => app.token = 't',
          () => app.page = '',
          () => app.look = 'dark',
          () {
            app.tab = 0;
            app.selectedId = 'Frieren1';
            app.detail = app.items.first;
          },
        ]) {
          app.go(go);
          await tester.pump();
          expect(tester.takeException(), isNull);
        }
      });
    }
  }

  testWidgets('a new library can be named and saved', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(466, 678);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final sent = <String>[];
    final app = state();
    final live =
        AppState(
            client: MockClient((r) async {
              sent.add('${r.method} ${r.url.path} ${r.body}');
              return Response('{"libraries":[],"items":[],"deleted":[],"epoch":"e","rev":1}', 200);
            }),
          )
          ..ready = true
          ..server = app.server
          ..token = 't'
          ..libraries = app.libraries
          ..tab = 2
          ..page = 'libraries';
    await tester.pumpWidget(LibraryApp(live));
    await tester.tap(find.byTooltip('Add a library'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Game Art');
    await tester.tap(find.text('Art, lore and guide books'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(sent.first, 'POST /api/libraries {"name":"Game Art","format":"print","view":"covers","icon":"book","sorts":["art_book"]}');
  });

  testWidgets('cards are listed, fixed and added together', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(466, 678);
    addTearDown(tester.view.reset);
    final sent = <String>[];
    final app =
        AppState(
            client: MockClient((r) async {
              if (r.url.path == '/api/cards/add') sent.add(r.body);
              return Response('{"added":3,"unknown":[]}', r.url.path == '/api/cards/add' ? 200 : 404);
            }),
          )
          ..ready = true
          ..server = 'https://pc.example.ts.net'
          ..token = 't'
          ..libraries = state().libraries
          ..libraryId = 'c'
          ..tab = 3
          ..cards['mtg'] = CardIndex('mtg', magic);
    await tester.pumpWidget(LibraryApp(app));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Type card numbers'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose a set'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Final Fantasy'));
    await tester.pumpAndSettle();
    for (final n in ['012', '012', '999']) {
      await tester.enterText(find.widgetWithText(TextField, 'Card number'), n);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }
    expect(find.text('No card 999 in this set'), findsOneWidget);
    expect(app.tray.single.count, 2); // the same card twice is one line
    app.toTray(TrayCard(app.cards['mtg']!.byName['opt']!.first, unsure: true, choices: app.cards['mtg']!.byName['opt']!));
    await tester.pumpAndSettle();
    expect(find.text('1 card left to pick'), findsOneWidget);
    await tester.tap(find.byTooltip('One more').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 3 cards'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 21));
    expect(sent.single, contains('"cards":[{"code":"mtg:fin:12","count":3,"condition":""}]'));
    expect(app.tray.single.unsure, true); // the unclear one waits
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a new device is let in by picking its number', (tester) async {
    final sent = <String>[];
    final app =
        AppState(
            client: MockClient((r) async {
              sent.add('${r.method} ${r.url.path} ${r.body}');
              return Response('{"let_in":true}', 200);
            }),
          )
          ..ready = true
          ..server = 'https://pc.example.ts.net'
          ..token = 't'
          ..libraries = state().libraries;
    await tester.pumpWidget(LibraryApp(app));
    app.go(
      () => app.asking = {
        'id': 'x',
        'device': 'iPhone',
        'options': [12, 47, 90],
      },
    );
    await tester.pump();
    expect(find.textContaining('iPhone is trying to sign in'), findsOneWidget);
    await tester.tap(find.text('47'));
    await tester.pumpAndSettle();
    expect(sent.single, 'POST /api/devices/asking {"id":"x","number":47}');
    expect(find.textContaining('Done.'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pump();
    expect(find.text('Is this you?'), findsNothing);
  });

  testWidgets('the lock hides everything until the phone says yes', (tester) async {
    var yes = false;
    LocalAuthPlatform.instance = _FakeLock(() => yes);
    final app = state()
      ..inside = true
      ..lock = true
      ..locked = true;
    await tester.pumpWidget(LibraryApp(app));
    await tester.pumpAndSettle();
    expect(find.text('Unlock'), findsOneWidget);
    expect(find.text('Frieren'), findsNothing);
    app.go(
      () => app.asking = {
        'id': 'x',
        'device': 'iPhone',
        'options': [12, 47, 90],
      },
    );
    await tester.pump();
    expect(find.text('Is this you?'), findsNothing); // a locked phone can't let anyone in
    yes = true;
    await tester.tap(find.text('Unlock'));
    await tester.pump();
    await tester.pump();
    expect((app.locked, find.text('Unlock').evaluate().length), (false, 0));
    await tester.pumpWidget(const SizedBox());
  });

  test('spelling does not split a series', () {
    for (final (a, b) in sameSeries) {
      expect(family(a), family(b), reason: '$a / $b');
    }
    for (final (a, b) in otherSeries) {
      expect(family(a), isNot(family(b)), reason: '$a / $b');
    }
    final app = state()
      ..items = [
        for (final (n, s) in ['.hack// Legend of the Twilight', '.hack//Legend of the Twilight', '.hack//Legend of the Twilight'].indexed)
          Item({'id': '$n', 'library_id': 'm', 'title': 't', 'series': s, 'volume': n + 1, 'creators': 'Author $n'}),
      ];
    final s = app.seriesOf(app.libraries.first).single;
    expect((s.name, s.items.length), ('.hack//Legend of the Twilight', 3));
  });

  testWidgets('sorting, showing and filtering sit behind one button', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(466, 678);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final app = state();
    app.items.first.json['status'] = 'done';
    await tester.pumpWidget(LibraryApp(app));
    app.openLibrary(app.libraries.first);
    await tester.pumpAndSettle();
    final all = app.visibleSeries.length;
    await tester.tap(find.byTooltip('Sort and filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Compact'));
    await tester.tap(find.text('Every volume'));
    await tester.tap(find.text('Read'));
    await tester.pumpAndSettle();
    expect((app.shape, app.grouped, app.visible.every((i) => i.status == 'done')), ('compact', false, true));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Filtered: Read'), findsOneWidget);
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Filtered'), findsNothing);
    app.show(by: 'series');
    expect(app.visibleSeries.length, all);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Library').last); // the tab leads back to all libraries
    await tester.pumpAndSettle();
    expect(app.inside, isFalse);
  });

  testWidgets('Progress is a choice, and libraries are changed in Settings only', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(466, 678);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final app = state();
    await tester.pumpWidget(LibraryApp(app));
    expect(find.text('Progress'), findsNothing);
    expect(find.text('Add or change libraries'), findsNothing);
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview and navigation'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Show the Progress tab'), 100, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show the Progress tab'));
    await tester.pumpAndSettle();
    expect(find.text('Progress'), findsOneWidget);
    app.back!();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Libraries'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Add a library'), findsOneWidget);
  });

  test('defaults apply to every library, and Reset still shows everything', () async {
    SharedPreferences.setMockInitialValues({});
    final app = state();
    app.openLibrary(app.libraries.first);
    await app.show(shape: 'covers');
    await app.setDefault('shape', 'compact');
    await app.setDefault('statuses', ['done']);
    expect((app.shape, app.grouped, app.filtered), ('compact', true, 'Read'));
    app.openLibrary(app.libraries.last); // cards are never read, so this must not hide them
    expect((app.shape, app.filtered, app.visible.length), ('compact', '', 1));
    app.openLibrary(app.libraries.first);
    app.resetFilters();
    expect(app.visible.length, 3);
    final saved = jsonDecode((await SharedPreferences.getInstance()).getString('defaults')!);
    expect('${saved['shape']} ${saved['statuses']}', 'compact [done]');
  });

  test('barcodes have one form on the phone too', () {
    expect(AppState.ean('04252614'), '0042100005264');
    expect(AppState.ean('045496590420'), '0045496590420');
    expect(AppState.isBarcode('978-1-9747-2576-2'), isTrue);
    expect(AppState.isBarcode('9781974725763'), isFalse); // a slip of the finger
    expect(AppState.isBarcode('1974700526'), isTrue);
  });

  for (final width in [393.0, 951.0]) {
    testWidgets('a doubtful barcode is asked about, not added, at $width', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 852);
      addTearDown(tester.view.reset);
      final sent = <String>[];
      Map<String, dynamic> item(String id, String title, {String code = '', int review = 0}) => {
        ...vol(title, 2).json,
        'id': id,
        'title': title,
        'series': '',
        'needs_review': review,
        'copies': [],
        'barcodes': [code],
      };
      final app = AppState(
        client: MockClient((r) async {
          final body = jsonDecode(r.body.isEmpty ? '{}' : r.body);
          sent.add('${r.url.path} ${body['code']} ${body['ask']}');
          Object reply = {};
          if (r.url.path == '/api/items/Frieren2/barcodes') {
            reply = {...item('Frieren2', 'Frieren 2', code: body['code'])};
          } else if (r.url.path == '/api/search') {
            reply = {
              'results': [
                {
                  'title': 'The Martian',
                  'subtitle': 'Deluxe Edition',
                  'creators': 'Andy Weir',
                  'isbn': '9798217300556',
                  'library_id': 'a',
                  'platforms': null,
                },
              ],
            };
          } else if (r.url.path == '/api/items') {
            reply = {...item('mars', body['title'], code: body['code']), 'library_id': body['library_id']};
          } else if (r.url.path == '/api/items/Frieren1/copies') {
            reply = {
              ...item('Frieren1', 'Frieren 1', code: '9781974725762'),
              'copies': [
                {'id': 'x', 'acquired_on': ''},
                {'id': 'y', 'acquired_on': ''},
              ],
            };
          } else if (r.url.path == '/api/items/Frieren1') {
            reply = {
              ...item('Frieren1', 'Frieren 1', code: '9781974725762'),
              'copies': [
                {'id': 'x', 'acquired_on': ''},
                {'id': 'y', 'acquired_on': ''},
              ],
            };
          } else if (r.url.path == '/api/scan') {
            reply = switch (body['code']) {
              '9781591169031' => {
                'result': 'twin',
                'similar': 'Frieren 2',
                'item': item('Frieren2', 'Frieren 2'),
                'details': {'title': 'Frieren, Vol. 2'},
              },
              '9789875623606' when body['ask'] == true => {
                'result': 'check',
                'edition': 'Spanish',
                'details': {'title': 'MAR 2'},
              },
              '9789875623606' => {'result': 'added', 'item': item('new', 'MAR 2', code: '9789875623606')},
              '9780316399159' => {'result': 'not_found'},
              _ => {'result': 'review', 'item': item('odd', 'Unknown item', code: '0045496590420', review: 1)},
            };
          }
          return Response(jsonEncode(reply), 200, headers: {'content-type': 'application/json; charset=utf-8'});
        }),
      )..ready = true;
      final like = state();
      app
        ..server = like.server
        ..token = 't'
        ..libraries = like.libraries
        ..items = like.items
        ..tab = 3;
      await tester.pumpWidget(LibraryApp(app));
      Future<void> settle() async {
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      Future<void> type(String code) async {
        await tester.tap(find.byTooltip('Type a barcode'));
        await settle();
        await tester.enterText(find.byType(TextField), code);
        await tester.tap(find.text('Look up'));
        await settle();
      }

      final had = app.items.length;
      await type('9781591169031');
      expect(find.textContaining('with another barcode'), findsOneWidget);
      expect(app.items.length, had);
      await tester.tap(find.text('Same one'));
      await settle();
      expect(find.text('Matched. Barcode saved'), findsOneWidget);
      expect(app.owned('9781591169031')?.id, 'Frieren2');

      await type('9789875623606');
      expect(find.text('Spanish edition. Add it?'), findsOneWidget);
      await tester.tap(find.text('Add'));
      await settle();
      expect(find.text('Added to Manga'), findsOneWidget);
      await type('9789875623606'); // the same one again is still one line, and not "already owned"
      expect(find.text('Added to Manga'), findsOneWidget);
      expect(find.textContaining('You already own this'), findsNothing);
      expect(sent.last, '/api/scan 9789875623606 false');

      await type('9781974725762');
      expect(find.text('You already own this. Nothing was added'), findsOneWidget);
      await tester.tap(find.text('Add copy'));
      await settle();
      expect(find.textContaining('You have 1 copy. Add another one?'), findsOneWidget);
      await tester.tap(find.text('Don’t add'));
      await settle();
      expect(sent.any((s) => s.contains('/copies')), isFalse);
      await tester.tap(find.text('Add copy'));
      await settle();
      await tester.tap(find.text('Add, on purpose'));
      await settle();
      expect(sent.any((s) => s.contains('/copies')), isTrue);
      expect(find.text('Copy added. You have 2'), findsOneWidget);

      await type('045496590420');
      expect(app.items.any((i) => i.id == 'odd'), isTrue);
      await tester.tap(find.text('Match'));
      await settle();
      await tester.enterText(find.byType(TextField), 'frieren 2');
      await settle();
      await tester.tap(find.descendant(of: find.byType(MatchDialog), matching: find.text('Frieren 2')).last);
      await settle();
      expect(app.items.any((i) => i.id == 'odd'), isFalse);

      // One that nobody knows is not added until the person finds it by name and agrees.
      final before = app.items.length;
      await type('9780316399159');
      expect(find.text('No match found. Nothing was added'), findsOneWidget);
      expect(app.items.length, before);
      await tester.tap(find.text('Match'));
      await settle();
      await tester.enterText(find.byType(TextField), 'the martian weir');
      await settle();
      await tester.tap(find.text('Search'));
      await settle();
      await tester.tap(find.text('The Martian: Deluxe Edition'));
      await settle();
      expect(find.text('Add this?'), findsOneWidget);
      expect(app.items.length, before);
      await tester.tap(find.text('Add it').last);
      await settle();
      expect(app.owned('9780316399159')?.title, 'The Martian');
      expect(find.text('Added to Art Books'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the side tabs stay clear of the clock and camera, however tall those get', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(right: 84, bottom: 34);
    addTearDown(tester.view.reset);
    final app = state()..defaults['progress'] = true;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final (size, scale) in const [
      (Size(466, 678), 1.0),
      (Size(678, 466), 1.0),
      (Size(951, 669), 1.0),
      (Size(466, 678), 1.6),
      (Size(678, 466), 1.6),
    ]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      tester.view.physicalSize = size;
      await tester.pumpWidget(LibraryApp(app));
      await tester.pump();
      final tabs = find.descendant(of: find.byType(SideTabs), matching: find.byType(InkWell));
      expect(tabs, findsNWidgets(5)); // and the way back
      expect(tester.getTopLeft(tabs.first).dy, greaterThan(190), reason: '$size'); // the tallest seen ends at 183
      expect(tester.getBottomLeft(tabs.last).dy, lessThanOrEqualTo(size.height - 14));
    }
  });

  /// iPhone Duo, opened.
  Future<AppState> open(WidgetTester tester, {Size size = const Size(951, 669), AppState? with_}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.view.padding = const FakeViewPadding(right: 84, bottom: 34);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final app = with_ ?? state();
    await tester.pumpWidget(LibraryApp(app));
    app.openLibrary(app.libraries.first);
    await tester.pumpAndSettle();
    return app;
  }

  testWidgets('the library fills the screen, and the preview comes and goes with a series', (tester) async {
    final app = await open(tester);
    double wide() => tester.getSize(find.byType(LibraryScreen)).width;
    expect(wide(), greaterThan(800));
    expect(find.byType(SeriesPane), findsNothing);
    await tester.tap(find.text('Frieren').last);
    await tester.pumpAndSettle();
    expect(wide(), lessThan(500));
    expect(find.byType(SeriesPane), findsOneWidget); // its summary, until a book is touched
    expect(find.text('Out since your last'), findsOneWidget);
    await tester.tap(find.text('Frieren, Vol. 2'));
    await tester.pumpAndSettle();
    expect(find.byType(DetailScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Close')); // back to the summary
    await tester.pumpAndSettle();
    expect((find.byType(SeriesPane).evaluate().length, app.selectedId), (1, null));
    await tester.tap(find.byTooltip('Close preview'));
    await tester.pumpAndSettle();
    expect(wide(), greaterThan(800));
    await tester.tap(find.text('Frieren, Vol. 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackTab)); // out of the series: everything closes
    await tester.pumpAndSettle();
    expect((wide() > 800, app.selectedId, app.openSeries), (true, null, null));
  });

  testWidgets('with the preview always there, one tap looks and the next opens', (tester) async {
    final app = await open(tester);
    await app.setDefault('pane', 'always');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Frieren').first);
    await tester.pumpAndSettle();
    expect((app.openSeries, find.byType(SeriesPane).evaluate().length), (null, 1));
    await tester.tap(find.text('Open series'));
    await tester.pumpAndSettle();
    expect(app.openSeries, 'Frieren');
    await tester.tap(find.text('Frieren, Vol. 1'));
    await tester.pumpAndSettle();
    app.leaveSeries();
    await tester.pumpAndSettle();
    expect((app.selectedId, find.byType(SeriesPane).evaluate().length), (null, 1)); // the series again, not the last book
    await tester.tap(find.text('Frieren').first); // already chosen, so this opens it
    await tester.pumpAndSettle();
    expect(app.openSeries, 'Frieren');
    app.leaveSeries();
    await app.setDefault('pane', 'never');
    app.enterSeries('Frieren');
    await tester.pumpAndSettle();
    expect(find.byType(SeriesPane), findsNothing);
  });

  testWidgets('a list is where it was left', (tester) async {
    for (final keep in [true, false]) {
      await tester.pumpWidget(const SizedBox());
      final app = state()..items = [for (var i = 0; i < 90; i++) vol('Series ${'$i'.padLeft(2, '0')}', 1)];
      await open(tester, with_: app, size: const Size(466, 678));
      app.defaults['place'] = keep;
      for (final shape in ['cards', 'covers']) {
        await app.show(shape: shape);
        await tester.pumpAndSettle();
        await tester.drag(find.byType(Shelf), const Offset(0, -900));
        await tester.pumpAndSettle();
        double at() =>
            tester.state<ScrollableState>(find.descendant(of: find.byType(Shelf), matching: find.byType(Scrollable)).first).position.pixels;
        final before = at();
        expect(before, greaterThan(300));
        app.enterSeries('Series 40');
        await tester.pumpAndSettle();
        app.leaveSeries();
        await tester.pumpAndSettle();
        expect(at(), keep ? closeTo(before, 1) : 0);
      }
    }
  });

  testWidgets('what came out since, and what is coming, is shown and can be turned off', (tester) async {
    final app = await open(tester);
    final frieren = app.visibleSeries.firstWhere((s) => s.name == 'Frieren');
    expect(app.lacking(frieren), [3, 4, 6]);
    expect((app.newer(frieren).last.out, app.newer(frieren).last.when), (false, 'Mar 2999'));
    app.enterSeries('Frieren');
    await tester.pumpAndSettle();
    expect(find.text('3 volumes owned, 1 read. Missing 3–4, 6. Vol. 7 due Mar 2999'), findsOneWidget);
    expect(find.text('Frieren, Vol. 6'), findsOneWidget);
    await app.setDefault('inOrder', 'down');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Frieren, Vol. 7')).dy, lessThan(tester.getTopLeft(find.text('Frieren, Vol. 5')).dy));
    await app.setDefault('newer', false);
    await app.setDefault('missing', false);
    await tester.pumpAndSettle();
    expect(find.text('Frieren, Vol. 6'), findsNothing);
    expect(find.text('Frieren, Vol. 3'), findsNothing);
    app.items.add(vol('Frieren', 6)); // bought it
    await app.setDefault('newer', true);
    expect(app.newer(app.seriesOf(app.library).firstWhere((s) => s.name == 'Frieren')).map((l) => l.volume), [7]);
  });

  testWidgets('covers say how many are there and how many are missing, unless that is turned off', (tester) async {
    final app = await open(tester);
    await app.show(by: 'series', shape: 'covers');
    await tester.pumpAndSettle();
    final cover = find.ancestor(of: find.byWidgetPredicate((w) => w is Cover && w.item.group == 'Frieren'), matching: find.byType(Stack)).first;
    Finder on(Type badge) => find.descendant(of: cover, matching: find.byType(badge));
    expect(tester.widget<CountBadge>(on(CountBadge)).text, '3');
    expect(tester.widget<MissingBadge>(on(MissingBadge)).count, 3); // 3, 4 and 6
    expect(tester.getCenter(on(MissingBadge)).dy, lessThan(tester.getCenter(on(CountBadge)).dy));
    await app.setDefault('newer', false);
    await tester.pumpAndSettle();
    expect(tester.widget<MissingBadge>(on(MissingBadge)).count, 2);
    await app.setDefault('counts', false);
    await app.setDefault('lacks', false);
    await tester.pumpAndSettle();
    expect((on(CountBadge).evaluate().length, on(MissingBadge).evaluate().length), (0, 0));
  });

  testWidgets('a series with one volume opens like any other', (tester) async {
    final app = await open(tester);
    app.items.add(Item({'id': 'mac', 'library_id': 'm', 'title': 'Macbeth', 'series': '', 'volume': null, 'cover': ''}));
    await app.show(by: 'series', shape: 'cards');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Macbeth').first);
    await tester.pumpAndSettle();
    expect((app.openSeries, app.selectedId), ('Macbeth', null));
    expect(find.text('1 volume owned, 0 read'), findsOneWidget);
  });

  test('a series shows the first cover it has', () {
    final s = Series('Negima!', [
      Item({'id': '1', 'cover': ''}),
      Item({'id': '2', 'cover': 'b.webp'}),
    ]);
    expect(s.face.id, '2');
  });

  testWidgets('each screen of a phone that folds has its own sizes', (tester) async {
    final app = await open(tester);
    const outer = Size(466, 678), inner = Size(951, 669);
    Future<void> fold(Size s) async {
      tester.view.physicalSize = s;
      await tester.pumpAndSettle();
    }

    await fold(outer);
    await app.show(shape: 'covers');
    await app.setDefault(AppState.sizeKey('covers', outer: true), .6);
    expect(app.sizeOf('covers'), .6);
    await fold(inner);
    expect((app.sizeOf('covers'), app.defaults['folds']), (1.0, true));
    await app.setDefault(AppState.sizeKey('covers', outer: false), 1.8);
    expect(app.sizeOf('covers'), 1.8);
    await fold(outer);
    expect(app.sizeOf('covers'), .6);
    expect(app.sizeOf('cards', inside: true), 1.0); // follows the inner one until it is set
    app.go(() {
      app.tab = 2;
      app.page = 'browsing';
    });
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Size of covers, inner screen'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Size of covers, outer screen'), findsOneWidget);
  });

  testWidgets('a library can be checked, and what it finds settled', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(466, 900);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    var asked = 0, settled = false;
    final app =
        AppState(
            client: MockClient((r) async {
              if (r.url.path == '/api/items/Frieren2/fine') settled = true;
              if (!r.url.path.endsWith('/check')) return Response('{"ok":true}', r.url.path.endsWith('/fine') ? 200 : 404);
              if (r.method == 'POST') asked = 1;
              final running = asked > 0 && asked++ < 3;
              return Response(
                jsonEncode({
                  'running': running ? {'done': 1, 'of': 3} : null,
                  'at': asked == 0 ? '' : '2026-12-30T18:00:00+00:00',
                  'whole': true,
                  'left': [
                    if (asked >= 3 && !settled)
                      {
                        'id': 'Frieren2',
                        'why': ['It has no cover'],
                        'saw': '',
                      },
                  ],
                  'fixed': [
                    if (asked >= 3)
                      {
                        'id': 'Frieren1',
                        'did': ['cover'],
                      },
                  ],
                }),
                200,
              );
            }),
          )
          ..ready = true
          ..server = 'https://pc.example.ts.net'
          ..token = 't'
          ..libraries = state().libraries
          ..items = state().items
          ..tab = 2
          ..page = 'matches';
    await tester.pumpWidget(LibraryApp(app));
    await tester.tap(find.text('Manga'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not checked yet'), findsOneWidget);
    await tester.tap(find.text('Check now'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Checking 1 of 3'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Needs a look, 1'), findsOneWidget);
    expect(find.text('New cover'), findsOneWidget);
    await tester.tap(find.text('It has no cover'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('It is right as it is'));
    await tester.pumpAndSettle();
    expect((settled, find.text('It has no cover').evaluate().length), (true, 0));
    app.back!();
    await tester.pumpAndSettle();
    expect(app.page, 'matches');
  });

  AppState served(AppState app, List<String> sent, {bool online = true, List<Map<String, dynamic>>? search}) {
    final live =
        AppState(
            client: MockClient((r) async {
              if (!online) throw Exception('no signal');
              if (r.method != 'GET') sent.add('${r.method} ${r.url.path} ${r.body}');
              return Response(
                r.url.path == '/api/summary'
                    ? jsonEncode(app.summary)
                    : r.url.path == '/api/search' && search != null
                    ? jsonEncode({'results': search})
                    : '{"ok":true}',
                r.method == 'GET' && r.url.path != '/api/summary' && (r.url.path != '/api/search' || search == null) ? 404 : 200,
              );
            }),
          )
          ..ready = true
          ..server = app.server
          ..token = 't'
          ..libraries = app.libraries
          ..items = app.items
          ..summary = app.summary;
    return live;
  }

  testWidgets('a missing volume can go on the shopping list, be ordered, and leaves the list when it is here', (tester) async {
    final sent = <String>[];
    final app = await open(tester, with_: served(state(), sent));
    app.enterSeries('Frieren');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Frieren, Vol. 3'));
    await tester.pumpAndSettle();
    expect(find.text('Find it at Amazon'), findsOneWidget);
    expect(find.text('Find it at Barnes & Noble'), findsOneWidget);
    await tester.tap(find.text('On my shopping list'));
    await tester.pumpAndSettle();
    expect(app.wantState(app.library, 'Frieren', 3), 'want');
    expect(jsonDecode(sent.single.split('/api/wants ').last), {'library_id': 'm', 'series': 'Frieren', 'volume': 3, 'state': 'want'});
    await tester.tap(find.text('Ordered'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20)); // away from the sheet
    await tester.pumpAndSettle();
    final frieren = app.visibleSeries.firstWhere((s) => s.name == 'Frieren');
    expect(app.toBuy(frieren), [4, 6]); // what is ordered isn't missing any more
    expect(find.textContaining('Ordered 3'), findsOneWidget);
    await tester.tap(find.byTooltip('Put all missing volumes on my shopping list'));
    await tester.pumpAndSettle();
    expect([for (final w in app.wants) '${w['volume']} ${w['state']}'], ['3 ordered', '4 want', '6 want']);
    app.items.add(vol('Frieren', 4));
    expect(app.wants.map((w) => w['volume']), [3, 6]);
    app.go(() {
      app.leaveSeries();
      app.extra = 'shopping';
    });
    await tester.pumpAndSettle();
    expect(find.text('To buy'), findsOneWidget);
    expect(find.text('Ordered'), findsOneWidget);
    expect(find.text('Vol. 6'), findsNothing); // covers only means just that
    app.setDefault('shopText', true);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Vol. 6'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select several'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('Ordered'));
    await tester.pumpAndSettle();
    expect(app.wants.map((w) => w['state']), everyElement('ordered'));
    expect(find.text('Shopping list'), findsOneWidget);
  });

  testWidgets('something ordered without a barcode goes on the list by name, and the list can be grouped, sorted and filtered', (tester) async {
    final sent = <String>[];
    final app = served(
      games(),
      sent,
      search: [
        {
          'title': 'Star Trip',
          'consoles': ['PSP', 'Nintendo Switch 2'],
          'released': '2099-05-01',
          'cover_url': 'https://x/p.jpg',
        },
      ],
    );
    app.libraries = [...app.libraries, lib('m', 'Manga', 'print', 'series')];
    await open(tester, with_: app);
    app.go(() => app.extra = 'shopping');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add something'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'star trip');
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Star Trip'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add'));
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Pick the console it is for.'), findsOneWidget); // it is on two
    await tester.ensureVisible(find.text('Nintendo Switch 2'));
    await tester.tap(find.text('Nintendo Switch 2'));
    await tester.enterText(find.widgetWithText(TextField, 'Store'), 'Limited Run Games');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add'));
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    final put = jsonDecode(sent.last.split('/api/wants ').last) as Map;
    expect(
      (put['series'], put['platform'], put['state'], put['note'], put['released'], put['volume']),
      ('Star Trip', 'Nintendo Switch 2', 'ordered', 'Limited Run Games', '2099-05-01', 0),
    );
    Map<String, dynamic> w(String l, String name, int v, String state, {String p = '', String due = '', String from = ''}) => {
      'library_id': l,
      'series': name,
      'family': family(p.isEmpty ? name : '$name $p'),
      'volume': v,
      'state': state,
      'platform': p,
      'due': due,
      'note': from, //
      'at': '2027-01-0$v',
    };
    app.summary['wants'] = [
      w('m', 'Alpha', 2, 'want'),
      w('g', 'Late', 0, 'ordered', p: 'PSP', due: '2099-09-01', from: 'B'),
      w('m', 'Beta', 1, 'ordered', due: '2099-02-01'),
      w('g', 'Early', 0, 'want', p: 'PSP', due: '2099-01-01', from: 'A'),
    ];
    app.defaults['shopShape'] = 'compact';
    List<String> lines() => [for (final r in tester.widgetList<LineRow>(find.byType(LineRow))) r.name];
    Future<List<String>> by(String group, String sort) async {
      app.setDefault('shopGroup', group);
      app.setDefault('shopSort', sort);
      await tester.pumpAndSettle();
      return lines();
    }

    expect(await by('state', 'soon'), ['Early', 'Alpha, Vol. 2', 'Beta, Vol. 1', 'Late']);
    expect(await by('library', 'soon'), ['Early', 'Late', 'Beta, Vol. 1', 'Alpha, Vol. 2']); // what has no date comes last
    expect(await by('library', 'late'), ['Late', 'Early', 'Beta, Vol. 1', 'Alpha, Vol. 2']);
    expect(await by('none', 'title'), ['Alpha, Vol. 2', 'Beta, Vol. 1', 'Early', 'Late']);
    expect((await by('from', 'title')).take(2), ['Early', 'Late']);
    expect(find.text('No store given'), findsOneWidget);
    await tester.tap(find.byTooltip('Sort and filter'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Ordered').last);
    await tester.tap(find.text('Ordered').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Manga').last);
    await tester.tap(find.text('Manga').last);
    await tester.pumpAndSettle();
    expect(lines(), ['Late']);
    expect(find.text('Shopping list, filtered'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('what the server is not sure about shows beside the libraries', (tester) async {
    final app = state();
    app.summary = {
      'look': {app.libraries.first.id: 2},
    };
    await open(tester, with_: app);
    app.go(() => app.inside = false);
    await tester.pumpAndSettle();
    expect(find.text('Needs a look'), findsOneWidget);
    await tester.tap(find.text('Needs a look'));
    await tester.pumpAndSettle();
    expect(find.text('2 to look at'), findsWidgets);
  });

  testWidgets('a list of volumes that is wrong can be set straight', (tester) async {
    final said = <Map<String, dynamic>>[];
    var ruling = <String, dynamic>{'last': null, 'ended': false, 'never': [], 'own': {}, 'right': []};
    Map<String, dynamic> now() {
      final own = ruling['own'] as Map,
          never = ruling['never'] as List,
          more = [
            for (final n in [7, 8])
              if (own['$n'] == null && !never.contains(n)) n,
          ];
      return {
        'series': 'Frieren', 'have': [1, 2, 4], 'missing': [3]..removeWhere(never.contains), 'source': 'Google Books', 'by': 'Anime News Network', //
        'url': 'https://example.com', 'at': '2026-12-31T20:00:00+00:00', 'alone': [], 'ruling': ruling, 'looking': false,
        'later': [
          for (final n in [5, 6, 7, 8])
            if (n < 7 || own['$n'] != null) {'volume': n, 'released': '2020-01-0$n', 'isbn': ''},
        ],
        'doubts': [
          if (more.isNotEmpty)
            {
              'say': 'Anime News Network also lists 7 and 8.',
              'add': [
                for (final n in more) {'volume': n, 'released': '2020-01-0$n'},
              ],
            },
        ],
      };
    }

    final app =
        AppState(
            client: MockClient((r) async {
              if (r.url.path == '/api/summary') {
                return Response(
                  jsonEncode({
                    'unsure': {
                      'm': {
                        if ((now()['doubts'] as List).isNotEmpty) 'frieren': ['Anime News Network also lists 7 and 8.'],
                      },
                    },
                    'never': {
                      'm': {'frieren': ruling['never']},
                    },
                  }),
                  200,
                );
              }
              if (r.url.path != '/api/volumes') return Response('{}', 404);
              if (r.method == 'PUT') {
                said.add(jsonDecode(r.body));
                ruling = {...ruling, ...said.last};
              }
              return Response(jsonEncode(now()), 200);
            }),
          )
          ..ready = true
          ..server = 'https://pc.example.ts.net'
          ..token = 't'
          ..libraries = state().libraries
          ..items = state().items;
    app.summary = {
      'unsure': {
        app.libraries.first.id: {
          'frieren': ['Anime News Network also lists 7 and 8.'],
        },
      },
    };
    await open(tester, with_: app);
    expect(app.toLookAt(app.libraries.first), 1);
    app.enterSeries('Frieren');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('The list of volumes needs a look'));
    await tester.pumpAndSettle();
    expect(find.text('Anime News Network also lists 7 and 8.'), findsOneWidget);
    await tester.tap(find.text('Add 7–8'));
    await tester.pumpAndSettle();
    expect(said.single['own'], {
      '7': {'released': '2020-01-07', 'source': 'Anime News Network'},
      '8': {'released': '2020-01-08', 'source': 'Anime News Network'},
    });
    expect(find.text('Anime News Network also lists 7 and 8.'), findsNothing);
    await tester.tap(find.text('Last volume that is out'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '12');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect((said.last['last'], (said.last['own'] as Map).length), (12, 2)); // the rest of what was said stays
    await tester.tap(find.text('Vol. 3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('There is no such book'));
    await tester.pumpAndSettle();
    expect(said.last['never'], [3]);
    expect(find.text('Left out', skipOffstage: false), findsOneWidget);
  });

  testWidgets('the shopping list works with no signal', (tester) async {
    final app = await open(tester, with_: served(state(), [], online: false));
    await app.want(app.library, 'Frieren', [3], 'want');
    expect((app.wants.single['volume'], app.queue.single['path']), (3, '/api/wants'));
  });

  test('stores are asked for the right book', () {
    Library l(List<String> sorts) => Library({'id': 'x', 'name': 'x', 'format': 'print', 'view': 'series', 'icon': '', 'sorts': sorts});
    expect(shopFor(l(['manga']), 'Dandadan', 23), 'Dandadan Vol 23 manga');
    expect(shopFor(l(['light_novel']), 'The Apothecary Diaries (Light Novel)', 12), 'The Apothecary Diaries Vol 12 light novel');
    final app = state();
    expect(app.shops, ['amazon', 'bn']);
    app.defaults['stores'] = ['bn'];
    expect(app.shops, ['bn']);
  });

  testWidgets('releases show as a list or a month', (tester) async {
    final app = await open(tester, with_: state());
    final now = DateTime.now(), next = DateTime(now.year, now.month + 1, 12);
    (app.summary['newer'] as Map)['m'] = {
      'frieren': [
        {'volume': 6, 'released': isoDate(now.subtract(const Duration(days: 20))), 'title': '', 'isbn': ''},
        {'volume': 7, 'released': isoDate(next), 'title': '', 'isbn': ''},
        {'volume': 9, 'released': '2999', 'title': '', 'isbn': ''},
        {'volume': 8, 'released': '2999-03', 'title': '', 'isbn': ''},
      ],
    };
    final (:coming, :lately, unsure: _) = app.releases;
    expect([...coming, ...lately].map((r) => r.later.volume), [7, 8, 9, 6]);
    app.go(() => app.extra = 'releases');
    await tester.pumpAndSettle();
    expect(find.text('March 2999'), findsOneWidget);
    expect(find.text('Frieren, Vol. 6'), findsOneWidget);
    await tester.tap(find.byTooltip('Show as a month'));
    await tester.pumpAndSettle();
    expect(find.text('Frieren, Vol. 7'), findsOneWidget); // it opens on the first month with something in it
    expect(find.text('Frieren, Vol. 8'), findsNothing);
    await tester.tap(find.text('12'));
    await tester.pumpAndSettle();
    expect(find.text('Frieren, Vol. 7'), findsOneWidget);
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing this month'), findsOneWidget);
  });

  testWidgets('everything new and games can be followed, and a key card never gets in among full game cards', (tester) async {
    final sent = <String>[], app = await open(tester, with_: served(state(), sent));
    final day = isoDate(DateTime.now().add(const Duration(days: 40)));
    Map<String, dynamic> it(String kind, String title, int volume, [String platform = '', String media = '', String source = '']) => {
      'id': title, 'kind': kind, 'title': title, 'volume': volume, 'platform': platform, 'media': media, 'released': day, 'human': '', //
      'cover': 'up-${'a' * 14}.jpg', 'url': 'https://example.com', 'source': source, 'publisher': '', 'isbn': '',
    };
    app.libraries = [
      Library({
        ...app.libraries.first.json,
        'sorts': ['manga'],
      }),
      ...app.libraries.skip(1),
      lib('g', 'Games', 'game', 'covers'),
    ];
    app.soon = [
      it('manga', 'Brand New', 1),
      it('manga', 'Frieren', 1), // here already
      for (final p in ['Nintendo Switch 2', 'PlayStation 5']) ...[
        it('game', 'On Card', 0, p, 'physical'),
        it('game', 'Only A Key', 0, p, 'key_card', 'IGDB, Nintendo Life'),
        it('game', 'Some Box', 0, p, 'box'),
        it('game', 'Who Knows', 0, p),
      ],
    ];
    List<String> names(List<Release> some) => [
      for (final r in some.where((r) => !r.mine)) '${r.name}${r.platform.isEmpty ? '' : ' ${platformOf(r.platform).short}'}',
    ];
    expect(names(app.releases.coming), isEmpty); // only the series here, until asked for more
    app.setTrack(app.libraries.first, 'all');
    app.setTrackGames('Nintendo Switch 2', 'full');
    expect(names(app.releases.coming), ['Brand New', 'On Card Switch 2']);
    expect(names(app.releases.unsure), ['Some Box Switch 2', 'Who Knows Switch 2']); // the key card is nowhere
    app.setTrackGames('Nintendo Switch 2', 'boxed');
    expect(names(app.releases.coming), ['Brand New', 'On Card Switch 2', 'Only A Key Switch 2', 'Some Box Switch 2']);
    app.setTrackGames('Nintendo Switch 2', 'full');
    app.setTrackGames('PlayStation 5', 'boxed');

    app.go(() => app.extra = 'releases');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Switch 2')); // only those
    await tester.pumpAndSettle();
    expect(find.text('Brand New, Vol. 1'), findsNothing);
    expect(find.text('Who Knows'), findsNothing); // folded away, under what is wrong with it
    await tester.scrollUntilVisible(find.text('No box announced, 1'), 80, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('No box announced, 1'));
    await tester.pumpAndSettle();
    expect(find.text('Who Knows'), findsOneWidget);
    await tester.tap(find.text('No box announced, 1'));
    app.go(
      () => app.soonAway = [
        {'source': 'Somewhere', 'since': '2026-01-01', 'ever': true},
      ],
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Somewhere hasn’t answered since'), findsOneWidget);
    expect(find.text('Boxed, card type not confirmed, 1'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('On Card'), -80, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('On Card'));
    await tester.pumpAndSettle();
    expect(find.text('Find it at Amazon'), findsOneWidget);
    expect(find.text('Find it at Barnes & Noble'), findsNothing); // it has no games
    await tester.tap(find.text('Pre-ordered'));
    await tester.pumpAndSettle();
    expect(sent.last, contains('"platform":"Nintendo Switch 2"'));
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Pre-ordered'), findsOneWidget);
    await tester.tap(find.text('On Card'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('Find it at Amazon'), findsNothing); // nothing left to do with it
    await tester.longPress(find.text('On Card')); // except taking it back
    await tester.pumpAndSettle();
    expect(find.text('Find it at Amazon'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(app.releases.coming.where((r) => r.state == 'ordered').single.platform, 'Nintendo Switch 2'); // not the one for PlayStation
    app
      ..defaults['shopText'] = true
      ..go(() => app.extra = 'shopping');
    await tester.pumpAndSettle();
    expect(find.textContaining('Switch 2, '), findsOneWidget);
    app.items = [
      ...app.items,
      Item({'id': 'n', 'library_id': 'g', 'title': 'On Card', 'platform': 'Nintendo Switch 2', 'created_at': '2999'}),
    ];
    expect(app.wants.where((w) => w['platform'] != null), isEmpty); // it came in

    app.go(() => app.extra = 'releases');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('What to follow'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Xbox X|S'));
    await tester.pumpAndSettle();
    expect(app.trackGames['Xbox Series X|S'], 'boxed');
    expect(tester.takeException(), isNull);
  });

  test('a store link is a plain search', () {
    for (final s in stores.values) {
      expect('${s.search}${s.games}', isNot(matches(RegExp('tag=|ref=|aff|cjevent|partner', caseSensitive: false))));
    }
  });

  test('reminders are off until asked for, and only for days that are known', () async {
    SharedPreferences.setMockInitialValues({});
    final phone = _FakeReminders(), app = state()..reminders = phone;
    (app.summary['newer'] as Map)['m'] = {
      'frieren': [
        {'volume': 7, 'released': '2999-03-09', 'title': '', 'isbn': ''},
        {'volume': 8, 'released': '2999-05', 'title': '', 'isbn': ''},
      ],
    };
    await app.planReminders();
    expect(phone.days, isNull);
    phone.yes = false;
    expect((await app.remind(true), app.defaults['remind']), (false, false));
    phone.yes = true;
    expect((await app.remind(true), app.defaults['remind']), (true, true));
    expect(phone.days, {
      DateTime(2999, 3, 9): ['Frieren, Vol. 7'],
    });
    await app.setDefault('remindListed', true);
    await app.planReminders();
    expect(phone.days, isEmpty);
    await app.remind(false);
    expect((phone.stopped, app.defaults['remind']), (true, false));
  });

  testWidgets('a box set shows as its volumes, and says so', (tester) async {
    final app = await open(tester, with_: withBox(state()));
    expect(app.visibleSeries.firstWhere((s) => s.name == 'Boxed').items.map((i) => i.id), ['Boxed1', 'Boxed2']);
    expect(app.inLibrary(app.library).any((i) => i.isBox), isFalse);
    app.enterSeries('Boxed');
    await tester.pumpAndSettle();
    expect(find.text('Vol. 1–2 came as one box set'), findsOneWidget);
    expect(find.text('From a box set'), findsNWidgets(2));
    await app.showInside('covers');
    await tester.pumpAndSettle();
    expect(find.byType(BoxBand), findsNWidgets(2));
    await tester.tap(find.text('Vol. 1–2 came as one box set'));
    await tester.pumpAndSettle();
    expect(app.selectedId, 'box');
    expect(find.text('Volumes inside'), findsOneWidget);
    expect(find.text('9781975349899'), findsOneWidget);
    expect((await app.scan('9781975349899', on: DateTime(2026))).result, 'owned'); // the barcode is the box's
  });

  testWidgets('several can be ticked and changed together', (tester) async {
    final sent = <String>[];
    final app = await open(tester, with_: served(withBox(state()), sent));
    await tester.longPress(find.text('Frieren').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect((app.picked.length, app.openSeries), (3, null));
    expect(find.text('3 selected'), findsOneWidget);
    await tester.tap(find.text('Boxed').last); // a tap ticks now
    await tester.pumpAndSettle();
    expect(app.picked.length, 5);
    await tester.tap(find.byTooltip('Put on a shelf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shelf 2').last);
    await tester.pumpAndSettle();
    final body = jsonDecode(sent.single.split('/api/items/many ').last);
    expect((body['location'], (body['ids'] as List).length), ('Shelf 2', 5));
    expect(app.picking, isFalse);
    await tester.longPress(find.text('Boxed').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    app.back!(); // stops ticking, and leaves the library open
    await tester.pumpAndSettle();
    expect((app.picking, app.inside), (false, true));
  });

  testWidgets('holding a game says what there is of it, and it can leave', (tester) async {
    final sent = <String>[];
    final app = await open(tester, size: const Size(951, 900), with_: served(games(), sent));
    Map<String, dynamic> last() => jsonDecode(sent.last.split('/api/items/many ').last);
    expect(find.text('PHY'), findsNWidgets(3));
    await tester.longPress(find.text('Kart').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Game-key card')); // on a Switch 2
    await tester.pumpAndSettle();
    expect(last(), {
      'ids': ['Kart'],
      'media': 'key_card',
    });
    await tester.tap(find.text('Collector’s edition'));
    await tester.tap(find.text('Sealed'));
    await tester.pumpAndSettle();
    final kart = app.items.firstWhere((i) => i.title == 'Kart');
    expect((kart.media.single, kart.collector, kart.completeness), ('key_card', true, 'sealed'));
    expect(find.text('KEY+C'), findsOneWidget); // behind the menu, right away
    await tester.tap(find.text('Sold or gone'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Traded'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect((last()['gone'], last()['left_on']), ('traded', isoDate(DateTime.now())));
    await tester.longPress(find.text('Zelda').first);
    await tester.pumpAndSettle();
    expect(find.text('Digital'), findsOneWidget);
    expect(find.text('Game-key card'), findsNothing); // the first Switch has none
  });

  testWidgets('a game shows its box on the shelf and its poster in the preview, or the other way around', (tester) async {
    final app = await open(tester, with_: served(games(), []));
    Item it(String cover, String front) => Item({...app.items.first.json, 'cover': cover, 'front': front});
    final both = it('poster.webp', 'box.webp');
    expect((app.pictureOf(both), app.pictureOf(both, preview: true)), ('box.webp', 'poster.webp'));
    expect((app.ratioOf(both), app.ratioOf(both, preview: true)), (1.62, 1.3)); // the box of a Switch game, and a poster
    expect(app.pictureOf(it('poster.webp', '')), 'poster.webp'); // nobody has the box
    expect(app.pictureOf(it('', 'box.webp'), preview: true), 'box.webp');
    await tester.tap(find.byTooltip('Sort and filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('The poster').first);
    await tester.tap(find.text('The box').last);
    await tester.pumpAndSettle();
    expect((app.pictureOf(both), app.pictureOf(both, preview: true)), ('poster.webp', 'box.webp'));
  });

  testWidgets('the preview closes with another tap on the same one, or on the space between', (tester) async {
    final app = await open(tester, with_: served(games(), []));
    await tester.tap(find.text('Kart').first);
    await tester.pumpAndSettle();
    expect((app.selectedId, app.paneOpen), ('Kart', true));
    await tester.tap(find.text('Kart').first);
    await tester.pumpAndSettle();
    expect((app.selectedId, app.paneOpen), (null, false));
    await tester.tap(find.text('Kart').first);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(300, 120)); // beside the only one in its row
    await tester.pumpAndSettle();
    expect((app.selectedId, app.paneOpen), (null, false));
  });

  testWidgets('on a wide phone the way back is at the right with the tabs, and can be put back at the top left', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    for (final (size, pad) in const [
      (Size(466, 678), FakeViewPadding(right: 84, bottom: 34)), // folded
      (Size(951, 669), FakeViewPadding(right: 84, bottom: 34)), // open
      (Size(669, 951), FakeViewPadding(top: 82, bottom: 34)), // open and upright
    ]) {
      tester.view
        ..physicalSize = size
        ..padding = pad;
      final app = served(games(), [])..defaults['folds'] = true;
      await tester.pumpWidget(LibraryApp(app, key: ValueKey(size)));
      await tester.pumpAndSettle();
      final back = find.byType(BackTab);
      expect(tester.getCenter(back).dx, greaterThan(size.width * .8));
      expect(tester.getCenter(back).dy, greaterThan(220)); // clear of the clock and the camera
      final arrow = tester.getCenter(find.byIcon(CupertinoIcons.chevron_back)),
          scan = tester.getCenter(find.byIcon(CupertinoIcons.barcode_viewfinder));
      if (pad.right > 0) {
        expect(arrow.dx, closeTo(size.width - 47.7, 1)); // in line with Apple's clock and camera
        expect(scan.dx, arrow.dx);
      } else {
        expect(arrow.dy, closeTo(scan.dy, 1));
      }
      await tester.tap(back); // nowhere to go yet
      await tester.pumpAndSettle();
      app.openLibrary(app.libraries.first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kart').first);
      await tester.pumpAndSettle();
      expect(find.byType(BackTo).evaluate().where((e) => e.size!.width > 0), isEmpty);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect((app.selectedId, app.inside), (null, true));
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(app.inside, false);
      app.go(() {
        app.tab = 2;
        app.page = 'moving';
      });
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Back button at the right, with the tabs'), 60, scrollable: find.byType(Scrollable).last);
      if (!(size.width >= 840)) {
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect((app.tab, app.page), (2, ''));
      }
      await app.setDefault('backAside', false);
      app.go(() => app.page = 'moving');
      await tester.pumpAndSettle();
      expect(back, findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('held upright, the preview sits beside the list, and the notch between them can be dragged and locked', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(669, 951);
    tester.view.padding = const FakeViewPadding(top: 82, bottom: 34);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final app = served(games(), []);
    await tester.pumpWidget(LibraryApp(app));
    app.openLibrary(app.libraries.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kart').first);
    await tester.pumpAndSettle();
    final pane = find.byType(DetailScreen);
    expect(tester.getRect(pane).left, closeTo(334.5, 2));
    for (final bar in tester.widgetList<TopBar>(find.byType(TopBar))) {
      expect(tester.getSize(find.byWidget(bar)).height, lessThan(84)); // both beside the clock
    }
    expect(tester.getRect(find.byTooltip('Close')).top, lessThan(40));
    expect(tester.getRect(find.byType(PopupMenuButton<String>)).right, lessThanOrEqualTo(669 - 144));
    await tester.drag(find.byType(PaneNotch), const Offset(-70, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(pane).left, lessThan(300));
    expect(app.layout('pane'), .5); // sideways has its own
    await tester.tap(find.byTooltip('Sort and filter'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Lock its width'));
    await tester.tap(find.text('Even halves'));
    await tester.tap(find.text('Lock its width'));
    await tester.pumpAndSettle();
    expect(find.byType(PaneNotch), findsNothing);
    expect(app.layout('paneTall'), .5);
    expect(tester.takeException(), isNull);
  });

  testWidgets('parts of the screen can be made larger on a drawing of it, and go back to default', (tester) async {
    final app = await open(tester, with_: served(games(), []));
    app.go(() {
      app.tab = 2;
      app.page = 'layout';
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Space between'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Slider), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(app.layout('gap'), 6); // only on the drawing so far
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(app.layout('gap'), greaterThan(6));
    app.large = false;
    expect(app.layout('gap'), 6); // the outer screen keeps its own
    app.large = true;
    app.setLayout({'covers': 2, 'gap': 20, 'tag': 1.8, 'art': 240, 'bar': 60, 'tabs': 1.3, 'letters': 34, 'text': 1.4, 'pane': .7});
    app.go(() => app.tab = 0);
    await app.select('Kart');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull); // everything at its largest still fits
    app.go(() {
      app.selectedId = null;
      app.tab = 2;
    });
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5)); // the note that it was saved is gone
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back to default'));
    await tester.pumpAndSettle();
    expect([for (final k in parts.keys) app.layout(k)], [for (final p in parts.values) p.usual]);
  });

  testWidgets('tags can be put on, taken off and filtered by', (tester) async {
    final app = await open(tester, with_: withBox(state()));
    final some = app.items.where((i) => i.series == 'Boxed' && !i.isBox).toList();
    Map<String, dynamic>? change;
    await tester.pumpWidget(
      AppScope(
        state: app,
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => change = await showDialog(context: context, builder: (_) => LabelDialog(app, some)),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('signed'));
    await tester.enterText(find.byType(TextField), 'favorite');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(change, {
      'tag': ['favorite'],
      'untag': ['signed'],
    });
    app.go(() => app.onLabels = {'for sale'});
    expect((app.visibleSeries.single.name, app.filtered), ('Boxed', 'for sale'));
  });

  test('a count can be read on any cover', () {
    double contrast(Color a, Color b) {
      final x = a.computeLuminance() + .05, y = b.computeLuminance() + .05;
      return x > y ? x / y : y / x;
    }

    for (var r = 0; r < 256; r += 51) {
      for (var g = 0; g < 256; g += 51) {
        for (var b = 0; b < 256; b += 51) {
          final art = Color.fromARGB(255, r, g, b);
          final (back, text) = CountBadge.colors(art);
          expect(contrast(back, text), greaterThan(9), reason: '$art');
          expect(contrast(back, art), greaterThan(2.4), reason: '$art'); // and the badge stands out from the art
        }
      }
    }
  });

  testWidgets('a cover can be picked, set straight, or photographed', (tester) async {
    final red = await tester.runAsync(() async {
      final canvas = ui.PictureRecorder();
      Canvas(canvas).drawRect(const Rect.fromLTWH(0, 0, 60, 90), Paint()..color = const Color(0xFFCC2020));
      final image = await canvas.endRecording().toImage(60, 90);
      return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    });
    final picture = base64Encode(red!), sent = <Map<String, dynamic>>[];
    final app = AppState(
      client: MockClient((r) async {
        final body = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body) as Map<String, dynamic>;
        if (r.method == 'POST') sent.add(body);
        final reply = r.url.path.endsWith('/covers')
            ? {
                'covers': [
                  {'url': '', 'from': 'Now', 'corners': null, 'picture': picture},
                  {
                    'url': 'https://books.google.com/x',
                    'from': 'This edition',
                    'corners': [
                      [.1, .1],
                      [.8, 0],
                      [.8, 1],
                      [.1, .9],
                    ],
                    'picture': picture,
                  },
                ],
              }
            : body['save'] == true
            ? {...vol('Frieren', 1).json, 'copies': [], 'barcodes': []}
            : {'picture': picture};
        return Response(jsonEncode(reply), 200);
      }),
    )..ready = true;
    final like = state();
    app
      ..server = like.server
      ..token = 't'
      ..libraries = like.libraries
      ..items = like.items;
    for (final size in const [Size(466, 678), Size(678, 466), Size(951, 669), Size(393, 852)]) {
      sent.clear();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
          await tester.pump(const Duration(milliseconds: 60));
        }
      }

      await tester.pumpWidget(
        AppScope(
          state: app,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => Dialog.fullscreen(child: CoverEditor(app, app.items.first, take: (_) async => red)),
                  ),
                  child: const Text('Go'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Go'));
      await settle();
      expect(find.text('How it will look'), findsOneWidget);
      await tester.tap(find.text('This edition'));
      await settle();
      expect(sent.last, containsPair('save', false));
      final drawing = find.byWidgetPredicate((w) => w is CustomPaint && w.painter.runtimeType.toString() == '_Outline');
      await tester.dragFrom(tester.getTopLeft(drawing) + const Offset(24, 30), const Offset(12, 12));
      await settle();
      expect(sent.last['corners'][0][0], greaterThan(.1));
      expect(sent.last['corners'][2], [.8, 1]);
      await tester.tap(find.text('Take a photo'));
      await settle();
      expect((sent.last['photo'] as String).isNotEmpty, isTrue);
      await tester.tap(find.text('Save'));
      await settle();
      expect(sent.last['save'], isTrue);
      expect(find.byType(CoverEditor), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  test('numbers come first, then letters whatever their accents, then the rest', () {
    final names = ['.hack', 'Élan', 'Zelda', '86', 'apple', '5 Centimeters', 'Emma', '★ Star']..sort((a, b) => ordered(a).compareTo(ordered(b)));
    expect(names, ['5 Centimeters', '86', 'apple', 'Élan', 'Emma', 'Zelda', '.hack', '★ Star']);
    expect([for (final n in names) initial(n)].join(), '##AEEZ&&');
  });

  testWidgets('sliding along the letters goes to each one, in every view', (tester) async {
    const starts = '5ABCDEFGHIJKLMNOPRSTUVWY.';
    final app = state()
      ..items = [
        for (final c in starts.split(''))
          for (var i = 0; i < 4; i++)
            // Every third has a long name, so the lines differ in height.
            vol('$c$i ${i % 3 == 0 ? 'A Very Long Name That Needs More Than One Line To Be Shown In Full Here' : 'Name'}', 1 + i % 2),
      ];
    await open(tester, with_: app, size: const Size(466, 678));
    for (final shape in ['covers', 'cards', 'details', 'compact']) {
      await app.show(shape: shape, by: 'series');
      await tester.pumpAndSettle();
      final strip = tester.getRect(find.byType(LetterStrip));
      Offset at(String l) => tester.getCenter(find.descendant(of: find.byType(LetterStrip), matching: find.text(l)).first);
      final finger = await tester.startGesture(at('B'));
      await tester.pumpAndSettle();
      for (final l in ['M', 'S', 'C', 'Y', '&', '#', 'K']) {
        await finger.moveTo(at(l));
        await tester.pumpAndSettle();
        final big = l == '#' ? '0–9' : l;
        expect(
          find.descendant(of: find.byType(LetterStrip), matching: find.text(big)),
          l == '#' ? findsOneWidget : findsNWidgets(2),
          reason: '$shape $l',
        );
        final first = app.visibleSeries.firstWhere((s) => initial(s.name) == l).name;
        final where = shape == 'covers'
            ? find.byWidgetPredicate((w) => w is Cover && w.item.group == first)
            : find.byWidgetPredicate((w) => w is CardRow && w.title == first || w is LineRow && w.name == first);
        final y = tester.getTopLeft(where.first).dy - strip.top;
        // At the top, unless the list ends before it can get there.
        final pos = tester.state<ScrollableState>(find.descendant(of: find.byType(Shelf), matching: find.byType(Scrollable)).first).position;
        expect(
          pos.pixels >= pos.maxScrollExtent - 1 ? y : y.abs(),
          pos.pixels >= pos.maxScrollExtent - 1 ? greaterThan(-1) : lessThan(12),
          reason: '$shape $l',
        );
      }
      await finger.up();
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(LetterStrip), matching: find.text('K')), findsOneWidget); // the large one is gone
    }
    app.go(() => app.sort = 'added'); // not by name, so letters mean nothing
    await tester.pumpAndSettle();
    expect(find.byType(LetterStrip), findsNothing);
    app.go(() => app.sort = 'title');
    await app.setDefault('letters', false);
    await tester.pumpAndSettle();
    expect(find.byType(LetterStrip), findsNothing);
  });
}

// The server's tests hold the same pairs, since both sides have to agree.
const sameSeries = [
  ('.hack// Legend of the Twilight', '.hack//Legend of the Twilight'),
  ('Seven Deadly Sins, The', 'The Seven Deadly Sins'),
  ('Dan Da Dan', 'Dandadan'),
  ('ダンダダン [Dan Da Dan]', 'Dandadan'),
  ("乙嫁語り / A Bride's Story", 'A Bride’s Story'),
  ('SPY×FAMILY', 'Spy x Family'),
  ('Overgeared (manhwa)', 'Overgeared'),
  ('86--EIGHTY-SIX Manga', '86--EIGHTY-SIX'),
  ('The Saga of Tanya the Evil Light Novel', 'The Saga of Tanya the Evil (Light Novel)'),
  ('One Piece. Omnibus', 'One Piece: Omnibus'),
];
const otherSeries = [
  ('Love Hina', 'Love Hina Omnibus'),
  ('Cells at Work!', 'Cells at Work! Code Black'),
  ('Kaiju No. 8', 'Kaiju No. 8: Relax'),
  ('Rosario+Vampire', 'Rosario+Vampire: Season II'),
  ('進撃の巨人', '鋼の錬金術師'),
];

class _FakeReminders extends Reminders {
  bool yes = true, stopped = false;
  Map<DateTime, List<String>>? days;
  @override
  Future<bool> ask() async => yes;
  @override
  Future<void> off() async => stopped = true;
  @override
  Future<void> plan(Map<DateTime, List<String>> days) async => this.days = days;
}

class _FakeLock extends LocalAuthPlatform {
  _FakeLock(this.yes);
  final bool Function() yes;
  @override
  Future<bool> authenticate({required String localizedReason, required Iterable<AuthMessages> authMessages, AuthenticationOptions? options}) async =>
      yes();
}

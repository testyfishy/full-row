import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show Response;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:local_auth_platform_interface/local_auth_platform_interface.dart';
import 'package:personal_library/main.dart';
import 'package:personal_library/model.dart';
import 'package:personal_library/reader.dart';
import 'package:personal_library/state.dart';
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
  ];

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

  test('back closes one thing at a time', () {
    final app = state()
      ..segment = 2
      ..openSeries = 'Frieren'
      ..selectedId = 'Frieren1';
    app.back!();
    expect((app.selectedId, app.openSeries), (null, 'Frieren'));
    app.back!();
    expect((app.openSeries, app.segment), (null, 2));
    app.back!();
    expect((app.segment, app.back), (0, null));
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
        tester.view.padding = tall ? const FakeViewPadding(top: 59, bottom: 34) : const FakeViewPadding(right: 84, bottom: 34);
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final app = state();
        await tester.pumpWidget(LibraryApp(app));
        for (final go in <void Function()>[
          () => app.segment = 1,
          () => app.segment = 2,
          () => app.openSeries = 'Frieren',
          () => app.openLibrary(app.libraries[1]),
          () => app.openLibrary(app.libraries[3]),
          () => app.segment = 2,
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
          () => app.tab = 1,
          () => app.tab = 2,
          () => app.page = 'libraries',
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
    await tester.tap(find.text('Art books'));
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
      ..segment = 2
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
}

class _FakeLock extends LocalAuthPlatform {
  _FakeLock(this.yes);
  final bool Function() yes;
  @override
  Future<bool> authenticate({required String localizedReason, required Iterable<AuthMessages> authMessages, AuthenticationOptions? options}) async =>
      yes();
}

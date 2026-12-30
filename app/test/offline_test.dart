import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:personal_library/journal.dart';
import 'package:personal_library/model.dart';
import 'package:personal_library/reader.dart';
import 'package:personal_library/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A stand-in server that can be unplugged.
class Server {
  bool up = true;
  Future<http.Response?> Function(http.Request r)? hook; // answers in place of the usual reply
  final batches = <String, List>{}; // like the real one, each stack is taken once
  void store(http.Request r) => batches.putIfAbsent(jsonDecode(r.body)['id'], () => jsonDecode(r.body)['cards']);
  int get cards => batches.values.expand((b) => b).fold(0, (n, c) => n + (c['count'] as int));
  final sent = <String>[];
  final book = <String, dynamic>{
    'id': 'a',
    'library_id': 'm',
    'title': 'X 1',
    'series': 'X',
    'volume': 1,
    'status': 'unread',
    'barcodes': '9781974700523',
    'copies': 1,
  };

  late final client = MockClient((r) async {
    if (!up) throw const SocketException('no route');
    if (await hook?.call(r) case final other?) return other;
    if (r.url.path == '/api/cards/add') {
      store(r);
      return http.Response('{"added":1,"unknown":[]}', 200);
    }
    if (r.method != 'GET') sent.add('${r.method} ${r.url.path} ${r.body}');
    if (r.method == 'PATCH' && r.url.path.endsWith('gone')) return http.Response('{"detail":"No such item"}', 404);
    if (r.method == 'PATCH') book.addAll(jsonDecode(r.body));
    if (r.url.path == '/api/sync') {
      return http.Response(
        jsonEncode({
          'epoch': 'e',
          'rev': 9,
          'full': r.url.queryParameters['since'] == '0',
          'libraries': [
            {'id': 'm', 'name': 'Manga', 'format': 'print', 'view': 'series', 'icon': '', 'sorts': []},
          ],
          'items': [book],
          'deleted': [],
        }),
        200,
      );
    }
    return http.Response(jsonEncode(r.method == 'PATCH' ? {...book, 'copies': [], 'barcodes': []} : {}), 200);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Server server;
  late AppState app;

  Future<AppState> launch() async {
    final a = AppState(client: server.client);
    await a.load();
    await a.sync();
    while (a.syncing) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return a;
  }

  setUp(() async {
    final dir = Directory.systemTemp.createTempSync();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    SharedPreferences.setMockInitialValues({'server': 'https://pc.example.ts.net'});
    FlutterSecureStorage.setMockInitialValues({'token': 'k'});
    server = Server();
    app = await launch();
  });

  test('marking a book read offline is kept, survives a restart, and sends later', () async {
    server.up = false;
    await app.edit('a', {'status': 'done'});
    expect(app.items.single.status, 'done');
    expect(app.queue, hasLength(1));

    app = await launch(); // app was closed and reopened, still offline
    expect(app.items.single.status, 'done');
    expect(app.libraries.single.name, 'Manga');
    expect(app.queue, hasLength(1));

    server.up = true;
    await app.sync();
    expect(app.queue, isEmpty);
    expect(server.sent.single, contains('"finished_on"'));
    expect(app.items.single.status, 'done');
  });

  test('a new barcode scanned offline waits once, however often it is scanned', () async {
    server.up = false;
    for (var i = 0; i < 3; i++) {
      expect((await app.scan('9780316399159', on: DateTime(2026, 12, 28))).result, 'queued');
    }
    expect(app.queue, hasLength(1));
    server.up = true;
    await app.sync();
    expect(server.sent.single, allOf(contains('/api/scan'), contains('2026-12-28')));
  });

  test('a book scanned offline that nobody knows waits for an answer, and survives a restart', () async {
    server.up = false;
    app.scanned(await app.scan('9780316399159', on: DateTime(2026, 12, 28)));
    expect(app.scans.single.result, 'queued');
    server
      ..up = true
      ..hook = (r) async => r.url.path == '/api/scan' ? http.Response('{"result":"not_found","code":"9780316399159"}', 200) : null;
    await app.sync();
    expect(app.queue, isEmpty);
    expect(app.scans.single.open, isTrue);
    app = await launch();
    expect((app.scans.single.code, app.scans.single.result), ('9780316399159', 'not_found'));
    app.clearScans();
    expect(app.scans, isEmpty);
  });

  test('an edit to something deleted elsewhere does not block the rest', () async {
    app.queue.add({
      'method': 'PATCH',
      'path': '/api/items/gone',
      'body': {'rating': 5},
    });
    app.queue.add({
      'method': 'PATCH',
      'path': '/api/items/a',
      'body': {'rating': 4},
    });
    await app.sync();
    expect(app.queue, isEmpty);
    expect(app.items.single.rating, 4);
  });

  final index = CardIndex('mtg', '=fic\tFinal Fantasy Commander\tFIC\t2025\t100\n358\tSol Ring\t\tnf\n');
  final sol = index.byCode['mtg:fic:358']!;
  int waiting() => app.tray.fold(0, (n, t) => n + t.count);
  http.Response? cards(http.Request r, http.Response Function() answer) => r.url.path == '/api/cards/add' ? answer() : null;
  Future<void> moment() => Future<void>.delayed(const Duration(milliseconds: 30));

  test('a stack is never doubled or lost, whatever happens while it is being added', () async {
    final gate = Completer<void>();
    server.hook = (r) async {
      if (r.url.path == '/api/cards/add') await gate.future;
      return null;
    };
    app.toTray(TrayCard(sol));
    final first = app.addTray('m', DateTime.now()), second = app.addTray('m', DateTime.now()); // tapped twice
    await moment();
    app.toTray(TrayCard(sol)); // and the next card scanned meanwhile
    gate.complete();
    expect(await first, 'Added 1 card');
    expect(await second, 'Nothing to add');
    expect((server.cards, waiting()), (1, 1));
  });

  test('an answer that never arrives does not add the stack twice', () async {
    for (final lost in ['closed', 'proxy']) {
      server.batches.clear();
      app.toTray(TrayCard(sol, count: 4));
      server.hook = (r) async {
        if (r.url.path != '/api/cards/add') return null;
        server.store(r); // it did arrive
        return lost == 'proxy' ? http.Response('<html>502</html>', 502) : Completer<http.Response>().future;
      };
      final adding = app.addTray('m', DateTime.now());
      if (lost == 'proxy') {
        expect(await adding, 'Saved. 4 cards will be added when online');
      } else {
        await moment();
      }
      server.hook = null;
      app = await launch(); // closed and opened again
      await app.sync();
      expect((server.cards, waiting(), app.queue.length), (4, 0, 0));
    }
  });

  test('cards the server does not have, or refuses, come back to the list', () async {
    app.toTray(TrayCard(sol, count: 4));
    server.hook = (r) async => cards(r, () => http.Response('{"added":0,"unknown":["mtg:fic:358"]}', 200));
    expect(await app.addTray('m', DateTime.now()), startsWith('4 cards are back'));
    expect(waiting(), 4);
    server.up = false;
    await app.addTray('m', DateTime.now());
    expect((waiting(), app.queue.length), (0, 1));
    server.up = true;
    server.hook = (r) async => cards(r, () => http.Response('{"detail":"That library is gone"}', 422));
    await app.sync();
    expect((waiting(), app.queue.length), (4, 0));
    expect(app.trayNote, contains('That library is gone'));
  });

  test('a stack waits while the server is still getting its card list', () async {
    app.toTray(TrayCard(sol));
    server.hook = (r) async => cards(r, () => http.Response('{"detail":"Getting the list."}', 503));
    expect(await app.addTray('m', DateTime.now()), contains('Getting the list.'));
    server.hook = null;
    await app.sync();
    expect((server.cards, app.queue.length), (1, 0));
  });

  test('very large stacks go in parts the server accepts', () async {
    for (var i = 0; i < 1500; i++) {
      app.tray.add(TrayCard(sol, count: i == 0 ? 1200 : 1));
    }
    await app.addTray('m', DateTime.now());
    expect(server.cards, 1200 + 1499);
    expect(server.batches.values.every((b) => b.length <= 1000 && b.every((c) => c['count'] <= 500)), isTrue);
  });

  test('a stopped server behind a proxy counts as offline', () async {
    for (final page in ['', '<html>Bad gateway</html>']) {
      app.queue.clear();
      server.hook = (r) async => http.Response(page, 502);
      expect((await app.scan('9780316399159', on: DateTime(2026))).result, 'queued');
      await app.edit('a', {'rating': 3});
      await app.sync();
      expect((app.queue.length, app.online), (2, false));
    }
    server.hook = (r) async => http.Response('<html>Sign in to the hotel network</html>', 200);
    await app.sync();
    expect((app.queue.length, app.online), (2, false));
  });

  test('an older change never overwrites a newer one', () async {
    server.up = false;
    await app.edit('a', {'notes': 'old'});
    server.up = true;
    await app.edit('a', {'notes': 'new'});
    await app.sync();
    while (app.syncing || app.queue.isNotEmpty) {
      await moment();
    }
    expect(server.book['notes'], 'new');
    expect(app.items.single.notes, 'new');
  });

  test('one change the server chokes on does not hold up the others, and keeps its place', () async {
    server.up = false;
    await app.scan('9780316399159', on: DateTime(2026));
    await app.edit('a', {'notes': 'first'});
    await app.edit('a', {'notes': 'second'});
    await moment();
    server.up = true;
    var fail = true;
    server.hook = (r) async => r.url.path == '/api/scan' || fail && r.method == 'PATCH' ? http.Response('Internal Server Error', 500) : null;
    await app.sync();
    expect(app.queue.length, 3);
    expect(app.items.single.notes, 'second'); // still shown, though the server doesn't have it yet
    expect(app.error, contains('3 changes'));
    fail = false;
    await app.sync();
    expect((app.queue.length, server.book['notes']), (1, 'second'));
  });

  test('a damaged card list is never kept, and says what is wrong', () async {
    server.hook = (r) async => r.url.path == '/api/cards/index' ? http.Response('<html>login</html>', 200) : null;
    await expectLater(app.cardIndex('mtg'), throwsA(isA<ApiError>()));
    server.hook = (r) async => r.url.path == '/api/cards/index' ? http.Response('<html>', 503) : null;
    await expectLater(app.cardIndex('mtg'), throwsA(isA<ApiError>()));
  });

  test('a pasted card this phone has never heard of is reported', () async {
    server.hook = (r) async => switch (r.url.path) {
      '/api/cards/read' => http.Response(
        '{"rows":[{"code":"mtg:new:1","title":"New Card","number":"NEW 1","count":3,"condition":"","finish":"","pick":""},'
        '{"code":"mtg:fic:358","count":2,"condition":"light","finish":"foil","pick":"solring||foil"}],"missed":[]}',
        200,
      ),
      '/api/cards/index' => http.Response('=fic\tX\tFIC\t2025\t1\n358\tSol Ring\t\tnf\n', 200, headers: {'x-version': '1'}),
      _ => null,
    };
    expect((await app.pasteCards('mtg', 'list')).single, contains('3 New Card NEW 1'));
    expect((app.tray.single.unsure, app.tray.single.finish, app.tray.single.condition), (true, 'foil', 'light'));
  });

  test('the password never goes over plain http, except at home', () async {
    await expectLater(app.findServer('http://nas.example.com:8080'), throwsA(isA<ApiError>()));
    await expectLater(app.findServer('http://8.8.8.8'), throwsA(isA<ApiError>()));
    for (final host in ['192.168.1.5', '10.0.0.2', '100.101.7.9', '172.20.1.1', 'pc.example.ts.net', 'nas.local', 'server']) {
      expect(AppState.atHome(host), isTrue, reason: host);
    }
    for (final host in ['100.128.0.1', '172.32.0.1', '11.0.0.1', '10.0.0.1.evil.com', 'ts.net.evil.com', 'example.com']) {
      expect(AppState.atHome(host), isFalse, reason: host);
    }
  });

  test('counting what you own stays quick in a large collection', () {
    app.items = [
      for (var i = 0; i < 20000; i++)
        Item({'id': '$i', 'title': 'Card', 'number': 'FIC $i', 'barcodes': 'mtg:fic:${i ~/ 2}', 'finish': i.isEven ? '' : 'foil', 'copies': 2}),
    ];
    expect((app.have('mtg:fic:7'), app.have('mtg:fic:7', 'foil'), app.have('mtg:no:1')), (4, 2, 0));
    final w = Stopwatch()..start();
    for (var i = 0; i < 10000; i++) {
      app.have('mtg:fic:$i');
    }
    expect(w.elapsedMilliseconds, lessThan(500));
  });

  group('the problem log', () {
    final logged = <Map<String, dynamic>>[];
    setUp(() async {
      logged.clear();
      server.hook = (r) async {
        if (r.url.path == '/api/summary') return http.Response('{"log":true}', 200);
        if (r.url.path != '/api/log') return null;
        logged.addAll(List<Map<String, dynamic>>.from(jsonDecode(r.body)['events']));
        return http.Response('{"on":true}', 200);
      };
      await app.sync();
      await moment();
    });

    test('waits on the phone, survives a restart, and is sent once', () async {
      server.up = false;
      final scan = app.journal.note('card', 'Sol Ring (mtg:fic:358)', {
        'lines': Journal.lines([(text: 'Sol Ring', top: .0512, height: .04)]),
      });
      app.corrected(TrayCard(sol, scan: scan), 'Finish', 'Regular', 'Foil');
      app.journal.error(StateError('odd'), StackTrace.current);
      app.journal.error(StateError('odd'), StackTrace.current); // counted, not repeated
      await app.journal.save();
      app = await launch();
      expect(logged, isEmpty);
      server.up = true;
      await app.sync();
      await moment();
      await app.sync();
      await moment();
      expect([for (final e in logged) e['kind']], ['card', 'fixed', 'error', 'offline']);
      expect(logged[1]['detail']['scan'], logged[0]['id']);
      expect(logged[2]['detail']['times'], 2);
      expect(jsonEncode(logged), isNot(contains('Bearer')));
      expect(app.journal.entries, isEmpty);
    });

    test('never grows without end, and keeps problems over scans that went well', () {
      app.journal.note('error', 'first');
      for (var i = 0; i < 2000; i++) {
        app.journal.note('card', 'Card $i');
      }
      expect(app.journal.entries.length, Journal.most);
      expect(app.journal.entries.first['about'], 'first');
    });
  });

  test('nothing is logged unless the server asks for it', () async {
    await app.sync();
    expect(app.journal.note('error', 'x'), '');
    expect(app.journal.entries, isEmpty);
    expect(Journal.version, RegExp(r'version: ([\d.]+)').firstMatch(File('pubspec.yaml').readAsStringSync())![1]);
  });

  test('a phone that was signed out forgets the catalog, but not work that was never sent', () async {
    server.up = false;
    await app.edit('a', {'notes': 'written offline'});
    server.up = true;
    server.hook = (r) async => http.Response('{"detail":"Sign in first"}', 401);
    await app.sync();
    await moment();
    expect((app.signedIn, app.items.length, app.queue.length), (false, 0, 1));
    expect(app.signedOut, contains('signed out'));
    app = await launch(); // still signed out, with nothing readable left behind
    expect((app.signedIn, app.server.isNotEmpty, app.items.length, app.queue.length), (false, true, 0, 1));

    server.hook = (r) async => switch (r.url.path) {
      '/api/signin' when r.method == 'GET' => http.Response('{"ready":true}', 200),
      '/api/signin' => r.headers.containsKey('Authorization') ? http.Response('', 500) : http.Response('{"token":"new","covers":"c"}', 200),
      _ => null,
    };
    expect(await app.findServer(app.server), isTrue);
    expect(await app.signIn('aki', 'secret'), isNull);
    await app.sync();
    while (app.syncing || app.queue.isNotEmpty) {
      await moment();
    }
    expect((app.signedIn, server.book['notes']), (true, 'written offline'));
  });

  test('a new device waits for a yes, through a dropped connection', () async {
    var said = '{}';
    server.hook = (r) async => switch (r.url.path) {
      '/api/signin' => http.Response('{"ask":"s","number":42}', 200),
      '/api/signin/wait' => said.isEmpty ? throw const SocketException('gone') : http.Response(said, said.contains('detail') ? 403 : 200),
      _ => null,
    };
    app.token = '';
    expect((await app.signIn('aki', 'secret'))!.number, 42);
    expect(await app.checkAnswer('s'), isFalse);
    said = '';
    expect(await app.checkAnswer('s'), isFalse);
    said = '{"detail":"The other device said no."}';
    await expectLater(app.checkAnswer('s'), throwsA(isA<ApiError>()));
    said = '{"token":"t2","covers":"c"}';
    expect(await app.checkAnswer('s'), isTrue);
    expect(app.token, 't2');
  });

  test('the first sign-in asks for the recovery key only when the server wants it', () async {
    app.token = '';
    for (final need in [true, false]) {
      server.hook = (r) async => r.url.path == '/api/signin' ? http.Response('{"ready":false,"key":$need}', 200) : null;
      expect(await app.findServer(app.server), isFalse);
      expect(app.needsKey, need);
    }
  });
}

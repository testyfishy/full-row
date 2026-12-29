import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:personal_library/state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A stand-in server that can be unplugged.
class Server {
  bool up = true;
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
}

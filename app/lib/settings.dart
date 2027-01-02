import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'arrange.dart';
import 'check.dart';
import 'journal.dart';
import 'layout.dart';
import 'libraries.dart';
import 'main.dart';
import 'model.dart';
import 'signin.dart';
import 'state.dart';
import 'releases.dart';
import 'ui.dart';

/// A short first page, and a page for each topic. Unfolded, the two sit side by side.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), split = settingsSplit(context);
    Widget page(String p) => switch (p) {
      'libraries' => const LibrariesPage(),
      'matches' => const MatchesPage(),
      final p when p.startsWith('match:') && app.libraries.any((l) => 'match:${l.id}' == p) => CheckPage(
        app.libraries.firstWhere((l) => 'match:${l.id}' == p),
        key: ValueKey(p),
      ),
      'devices' => const DevicesPage(),
      'browsing' => const _Browsing(),
      'moving' => const _Moving(),
      'layout' => const LayoutPage(),
      'inside' => const _Inside(),
      'sources' => const _Sources(),
      'scanning' => const _Scanning(),
      'buying' => const _Buying(),
      'security' => const _Security(),
      'server' => const _Server(),
      'backups' => const _Backups(),
      'about' => const _About(),
      _ => const _Appearance(),
    };
    if (!split) return app.page.isEmpty ? const _Topics() : page(app.page);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(width: 340, child: _Topics()),
        VerticalDivider(width: 1, color: Look.of(context).line),
        Expanded(child: page(app.page)),
      ],
    );
  }
}

const _looks = {'auto': 'Match phone', 'light': 'Light', 'dark': 'Dark'};

class _Topics extends StatelessWidget {
  const _Topics();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context);
    final keys = app.summary['keys'] ?? {}, on = keyServices.where((k) => keys[k.id]?['on'] == true).length;
    final trouble = _backupTrouble(app).isNotEmpty;
    final open = app.pageAbove.isNotEmpty ? app.pageAbove : (app.page.isEmpty ? 'appearance' : app.page);
    final unsure = app.libraries.fold(0, (n, l) => n + app.toLookAt(l));
    Widget topic(String page, IconData icon, String name, [String value = '', bool warn = false]) => InkWell(
      onTap: () => app.go(() => app.page = page),
      child: Container(
        constraints: const BoxConstraints(minHeight: 50),
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        decoration: BoxDecoration(
          color: settingsSplit(context) && open == page ? Color.alphaBlend(look.accent.withValues(alpha: .14), look.row) : look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 24, color: look.accent),
            const SizedBox(width: 14),
            Expanded(flex: 3, child: Text(name, style: const TextStyle(fontSize: 16))),
            if (value.isNotEmpty)
              Expanded(
                flex: 2,
                child: Text(
                  value,
                  maxLines: 1,
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, color: warn ? _red : look.dim),
                ),
              ),
            Icon(Icons.chevron_right, color: look.dim, size: 22),
          ],
        ),
      ),
    );
    return _Page('Settings', [
      _head(context, 'How it looks'),
      topic('appearance', Icons.contrast, 'Appearance', _looks[app.look]!),
      topic('browsing', Icons.grid_view, 'Library view', shapes[app.defaults['shape']] ?? ''),
      topic('inside', Icons.collections_bookmark_outlined, 'Inside a series', shapes[app.defaults['inShape']] ?? ''),
      topic('moving', Icons.space_dashboard_outlined, 'Preview and navigation'),
      topic('layout', Icons.design_services_outlined, 'Layout'),
      _head(context, 'Your collection'),
      topic('libraries', Icons.menu_book, 'Libraries', '${app.libraries.length}'),
      topic('matches', Icons.fact_check_outlined, 'Matches', unsure == 0 ? '' : '$unsure to look at'),
      topic('scanning', Icons.qr_code_scanner, 'Scanning'),
      topic('buying', Icons.shopping_cart_outlined, 'Releases and shopping', app.defaults['remind'] == true ? 'Reminders on' : ''),
      topic('sources', Icons.travel_explore, 'Covers and details', on == 0 ? 'Add keys' : '$on of ${keyServices.length} keys'),
      if (app.sample) ...[
        _head(context, 'Sample collection'),
        _Row('Use your own server', '', onTap: app.leaveSample, arrow: true),
        _note(context, 'Everything here is made up, so try anything. Changes are gone when the app closes.'),
      ] else ...[
        _head(context, 'Your server'),
        topic('security', Icons.lock_outline, 'Sign-in and security'),
        topic('server', Icons.dns_outlined, 'Server', app.online ? 'Connected' : 'Offline', !app.online),
        topic('backups', Icons.cloud_done_outlined, 'Backups', trouble ? 'Problem' : '', trouble),
      ],
      const SizedBox(height: 22),
      topic('about', Icons.info_outline, 'About', Journal.version),
    ], top: true);
  }
}

class _Page extends StatelessWidget {
  const _Page(this.title, this.children, {this.top = false});
  final String title;
  final List<Widget> children;
  final bool top;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      TitleBar(title, leading: top ? null : settingsBack(context)),
      Expanded(
        child: ListView(padding: const EdgeInsets.only(bottom: 34), children: children),
      ),
    ],
  );
}

const _red = Color(0xFFD23B2F);

Widget _head(BuildContext context, String t) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 18, 16, 7),
  child: Text(
    t,
    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Look.of(context).dim),
  ),
);

Widget _note(BuildContext context, String t) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
  child: Text(t, style: TextStyle(fontSize: 13, height: 1.35, color: Look.of(context).dim)),
);

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.onTap, this.color, this.arrow = false});
  final String label, value;
  final VoidCallback? onTap;
  final Color? color;
  final bool arrow;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: look.row,
          border: Border(bottom: BorderSide(color: look.line)),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 2,
              child: Text(label, style: TextStyle(fontSize: 16, color: onTap != null && value.isEmpty && !arrow ? look.accent : look.text)),
            ),
            if (value.isNotEmpty) ...[
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: Text(
                  value,
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 16, color: color ?? look.dim),
                ),
              ),
            ],
            if (arrow) Icon(Icons.chevron_right, color: look.dim, size: 22),
          ],
        ),
      ),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch(this.label, this.on, this.onChanged);
  final String label;
  final bool on;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Material(
      color: look.row,
      shape: Border(bottom: BorderSide(color: look.line)),
      child: SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        title: Text(label, style: TextStyle(fontSize: 16, color: look.text)),
        value: on,
        onChanged: onChanged,
      ),
    );
  }
}

/// A list where one line has the check mark.
Widget _oneOf(BuildContext context, Map<String, String> all, String now, ValueChanged<String> onTap) {
  final look = Look.of(context);
  return Column(
    children: [
      for (final MapEntry(:key, :value) in all.entries)
        InkWell(
          onTap: () => onTap(key),
          child: Semantics(
            selected: key == now,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: look.row,
                border: Border(bottom: BorderSide(color: look.line)),
              ),
              child: Row(
                children: [
                  Expanded(child: Text(value, style: const TextStyle(fontSize: 16))),
                  if (key == now) Icon(Icons.check, size: 22, color: look.accent),
                ],
              ),
            ),
          ),
        ),
    ],
  );
}

class _Appearance extends StatelessWidget {
  const _Appearance();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return _Page('Appearance', [const SizedBox(height: 14), _oneOf(context, _looks, app.look, app.setLook), _note(context, 'Dark uses true black.')]);
  }
}

class _Browsing extends StatelessWidget {
  const _Browsing();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), d = app.defaults;
    final statuses = List<String>.from(d['statuses']);
    void flip(String s, bool on) => app.setDefault('statuses', [...statuses.where((x) => x != s), if (on) s]);
    return _Page('Library view', [
      _note(context, 'How every library starts out. You can still change it in a library, with the button at the top left.'),
      _head(context, 'Show as'),
      _oneOf(context, const {'': 'As set for each library', ...shapes}, d['shape'], (v) => app.setDefault('shape', v)),
      _head(context, 'On each cover, with a library shown by series'),
      _Switch('How many volumes you have', d['counts'], (on) => app.setDefault('counts', on)),
      _Switch('How many are missing', d['lacks'], (on) => app.setDefault('lacks', on)),
      _note(context, 'Yellow, at the top right. It counts gaps, and volumes that came out after your last one.'),
      _head(context, 'Pictures of games'),
      _oneOf(context, gamePictures, d['gameShelf'], (v) => app.setDefault('gameShelf', v)),
      _note(context, 'The front of the real box for that console, or the art on its poster. Without one of them, you see the other.'),
      _head(context, 'Pictures of games, in the preview'),
      _oneOf(context, gamePictures, d['gamePreview'], (v) => app.setDefault('gamePreview', v)),
      _head(context, 'On each cover, in a library of games'),
      _Switch('Which platform it is for', d['platforms'], (on) => app.setDefault('platforms', on)),
      _Switch('PHY, KEY or DIGI', d['media'], (on) => app.setDefault('media', on)),
      _Switch('What you have of it', d['conditions'], (on) => app.setDefault('conditions', on)),
      _note(
        context,
        'PHY is a disc or cartridge, KEY a game-key card that only unlocks a download, and DIGI a download or a code in a box. +C is a collector’s edition.',
      ),
      _sizes(context, false),
      _head(context, 'Sort by'),
      _oneOf(
        context,
        const {'title': 'Series or name', 'creator': 'Author or developer', 'added': 'Newest first'},
        d['sort'],
        (v) => app.setDefault('sort', v),
      ),
      _head(context, 'Start with only'),
      _Switch('Not read or played', statuses.contains('unread'), (on) => flip('unread', on)),
      _Switch('Reading or playing', statuses.contains('in_progress'), (on) => flip('in_progress', on)),
      _Switch('Read or beaten', statuses.contains('done'), (on) => flip('done', on)),
      _Switch('Series with missing volumes', d['gaps'], (on) => app.setDefault('gaps', on)),
      _note(context, 'With all of these off, a library opens showing everything.'),
      _head(context, 'Also list'),
      _Switch('Releases', d['releasesLine'], (on) => app.setDefault('releasesLine', on)),
      _Switch('Shopping list', d['shoppingLine'], (on) => app.setDefault('shoppingLine', on)),
      _Switch('Shelves', d['shelvesLine'], (on) => app.setDefault('shelvesLine', on)),
      _Switch('Duplicates', d['duplicates'], (on) => app.setDefault('duplicates', on)),
      _Switch('Needs a look', d['lookLine'], (on) => app.setDefault('lookLine', on)),
      _Switch('No longer here', d['goneLine'], (on) => app.setDefault('goneLine', on)),
      _note(context, 'Beside the libraries, in the Library tab.'),
    ]);
  }
}

/// The size sliders, for covers and for cards. A phone that folds has one of each for both screens.
Widget _sizes(BuildContext context, bool inside) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    for (final (shape, name) in const [('covers', 'Size of covers'), ('cards', 'Size of cards')])
      for (final (outer, where)
          in AppScope.of(context).defaults['folds'] == true ? const [(true, ', outer screen'), (false, ', inner screen')] : const [(null, '')]) ...[
        _head(context, '$name$where'),
        Material(
          color: Look.of(context).row,
          child: SizeSlider(shape, inside: inside, outer: outer),
        ),
      ],
  ],
);

class _Inside extends StatelessWidget {
  const _Inside();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), d = app.defaults;
    return _Page('Inside a series', [
      _head(context, 'Show as'),
      _oneOf(context, shapes, d['inShape'], (v) => app.setDefault('inShape', v)),
      _sizes(context, true),
      _head(context, 'Order'),
      _oneOf(context, const {'up': 'First volume first', 'down': 'Last volume first'}, d['inOrder'], (v) => app.setDefault('inOrder', v)),
      _head(context, 'Point out'),
      _Switch('Missing volumes', d['missing'], (on) => app.setDefault('missing', on)),
      _note(context, 'Gaps between the volumes you have.'),
      _Switch('New and upcoming volumes', d['newer'], (on) => app.setDefault('newer', on)),
      _note(context, 'What came out after your last volume, and what is announced. Your server checks each series once a week.'),
    ]);
  }
}

class _Moving extends StatelessWidget {
  const _Moving();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), d = app.defaults;
    final homes = {'': 'All libraries', 'scan': 'Scan', for (final l in app.libraries) l.id: l.name};
    return _Page('Preview and navigation', [
      _head(context, 'Preview at the side, on a large screen'),
      _oneOf(
        context,
        const {'series': 'When a series or item is open', 'always': 'Always', 'never': 'Never'},
        d['pane'],
        (v) => app.setDefault('pane', v),
      ),
      _note(context, switch (d['pane']) {
        'always' => 'One tap shows a series in the preview. Tap it again to open it.',
        'never' => 'An item opens on its own page.',
        _ => 'The library fills the screen. Open a series and its summary shows beside it, then the book you touch. Leave the series and it closes.',
      }),
      _Switch('Lock the width of the preview', d['paneLock'], (on) => app.setDefault('paneLock', on)),
      _note(context, 'Until it is locked, drag the notch between the list and the preview. Touch the notch twice for even halves.'),
      _Switch('Back button at the right, with the tabs', Pane.asideOf(context), (on) => app.setDefault('backAside', on)),
      _note(context, 'Easier to reach on a wide phone. Off, it is at the top left.'),
      _Switch('Letters along the edge of a long list', d['letters'], (on) => app.setDefault('letters', on)),
      _note(context, 'Slide a finger along them to get to a letter. They show when a list is sorted by name.'),
      _Switch('Come back to the same spot in a list', d['place'], (on) => app.setDefault('place', on)),
      _Switch('Show the Progress tab', d['progress'], (on) => app.setDefault('progress', on)),
      _note(context, 'What you are reading or playing now, and what you have finished.'),
      _head(context, 'Open the app to'),
      _oneOf(context, homes, homes.containsKey(d['home']) ? d['home'] : '', (v) => app.setDefault('home', v)),
    ]);
  }
}

class _Scanning extends StatelessWidget {
  const _Scanning();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return _Page('Scanning', [
      const SizedBox(height: 14),
      _Switch('My books are in English', app.defaults['english'], (on) => app.setDefault('english', on)),
      _note(context, 'A book’s barcode says where it was published. With this on, the app asks before it adds one from abroad.'),
    ]);
  }
}

class _Buying extends StatelessWidget {
  const _Buying();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), d = app.defaults, on = List<String>.from(d['stores']);
    return _Page('Releases and shopping', [
      const Following(),
      _head(context, 'Find what you want at'),
      for (final MapEntry(:key, :value) in stores.entries)
        _Switch(value.name, on.contains(key), (yes) => app.setDefault('stores', [...on.where((s) => s != key), if (yes) key])),
      _note(
        context,
        'Touch something you don’t have to see it there. These are plain searches: nobody earns anything from them. Games are searched at Amazon.',
      ),
      _head(context, 'Show releases as'),
      _oneOf(context, const {'list': 'A list', 'month': 'A month'}, d['releases'], (v) => app.setDefault('releases', v)),
      if (app.reminders != null) ...[
        _head(context, 'Reminders'),
        _Switch('Notify me the day a volume comes out', d['remind'], (yes) async {
          final messenger = ScaffoldMessenger.of(context);
          if (!await app.remind(yes)) {
            messenger.showSnackBar(
              const SnackBar(content: Text('Your phone doesn’t allow it. Turn on notifications for Library in the phone’s settings.')),
            );
          }
        }),
        if (d['remind'] == true)
          _Switch('Only for volumes on my list or ordered', d['remindListed'], (yes) async {
            await app.setDefault('remindListed', yes);
            await app.planReminders();
          }),
        _note(context, 'At 9 in the morning, for series you have and for anything on your list or ordered.'),
      ],
    ]);
  }
}

class _Sources extends StatelessWidget {
  const _Sources();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), keys = app.summary['keys'] ?? {};
    return _Page('Covers and details', [
      _head(context, 'Your keys'),
      for (final k in keyServices) ...[
        _Row(
          k.name,
          keys[k.id]?['on'] == true ? 'On, ends in ${keys[k.id]['hint']}' : 'Add',
          onTap: () => showDialog<void>(context: context, builder: (_) => KeyDialog(app, k)),
          arrow: true,
        ),
        _note(context, k.use),
      ],
      _head(context, 'No key needed'),
      const _Row('Books', 'Google, Open Library, Library of Congress, openBD, Penguin Random House'),
      const _Row('Magic cards', 'Scryfall'),
      const _Row('Pokémon cards', 'TCGdex'),
      const _Row('Games, and rare books', 'UPCitemdb, 100 a day'),
      const _Row('The boxes of games', 'GameTDB, Libretro'),
      _note(context, 'Is the box of a game missing? Anyone can add it at gametdb.com, and it shows up here.'),
      const _Row('Photos of consoles', 'Wikimedia Commons, Flickr'),
      const _Row('What is coming', 'Seven Seas, Yen Press, RanobeDB, Anime News Network, IGDB, Is Game Key Card?, Deku Deals'),
    ]);
  }
}

class _Security extends StatelessWidget {
  const _Security();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return _Page('Security', [
      const SizedBox(height: 14),
      _Row('Devices and password', '', onTap: () => app.go(() => app.page = 'devices'), arrow: true),
      const LockSwitch(),
    ]);
  }
}

class _Server extends StatelessWidget {
  const _Server();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return _Page('Server', [
      const SizedBox(height: 14),
      _Row('Address', Uri.parse(app.server).host),
      _Row('Status', app.online ? 'Connected' : 'Offline', color: app.online ? null : _red),
      _Row('Items', '${app.items.length}'),
      if (app.queue.isNotEmpty) _Row('Waiting to send', '${app.queue.length}'),
      _Row(app.syncing ? 'Refreshing' : 'Refresh now', '', onTap: app.sync),
      if (app.error.isNotEmpty) _note(context, app.error),
      if (app.summary['log'] == true)
        _note(context, 'Your server keeps a log of errors and misread cards. It stays there and is deleted after 30 days.'),
    ]);
  }
}

String _backupTrouble(AppState app) {
  final b = app.summary['backup'] ?? {};
  if (b['ok'] == false) return '${b['error']}';
  final at = DateTime.tryParse(b['at'] ?? '');
  return at != null && DateTime.now().difference(at).inHours > 48 ? 'The last backup is more than two days old' : '';
}

class _Backups extends StatelessWidget {
  const _Backups();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), trouble = _backupTrouble(app);
    final at = DateTime.tryParse((app.summary['backup'] ?? {})['at'] ?? '')?.toLocal();
    final when = at == null
        ? 'Never'
        : '${prettyDate(isoDate(at))}, ${at.hour % 12 == 0 ? 12 : at.hour % 12}:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'AM' : 'PM'}';
    return _Page('Backups', [
      const SizedBox(height: 14),
      _Row('Last backup', when),
      if (trouble.isNotEmpty) _Row('Problem', trouble, color: _red),
      _Row(
        'Back up now',
        '',
        onTap: () => attempt(context, () async {
          await app.call('POST', '/api/backup');
          await app.sync();
        }),
      ),
      _note(context, 'Your server makes one every night. It keeps daily ones for two weeks, then weekly and monthly ones for a year.'),
      _head(context, 'Spreadsheet'),
      _Row('Export as a spreadsheet', '', onTap: () => _export(context)),
      _note(
        context,
        'A CSV file with everything you own, which opens in Excel, Numbers and Google Sheets. Your server also keeps a fresh one with each backup.',
      ),
    ]);
  }
}

/// Make the file, then let the phone ask where it should go.
Future<void> _export(BuildContext context) async {
  final app = AppScope.of(context), box = context.findRenderObject() as RenderBox?;
  final from = box == null ? null : box.localToGlobal(Offset.zero) & Size(box.size.width, 100);
  final id = await pick<String>(context, 'Export', {'': 'Everything', for (final l in app.libraries) l.id: l.name}, '');
  if (id == null || !context.mounted) return;
  await attempt(context, () async {
    final path = await app.sheet(app.libraries.where((l) => l.id == id).firstOrNull);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(path, mimeType: 'text/csv')],
        sharePositionOrigin: from,
      ),
    );
  });
}

class _About extends StatelessWidget {
  const _About();
  @override
  Widget build(BuildContext context) => _Page('About', [
    const SizedBox(height: 14),
    const _Row('Version', Journal.version),
    const _Row('Source code', 'github.com/testyfishy/full-row'),
    _Row(
      'Licenses',
      '',
      onTap: () => showLicensePage(context: context, applicationName: 'Full Row'),
      arrow: true,
    ),
    _note(context, 'Free and open source under AGPL-3.0. The projects it learned from are credited with the source code.'),
  ]);
}

/// A lookup service that takes the person's own key. The key goes to their server and stays there.
typedef KeyService = ({String id, String name, String use, List<String> steps, Map<String, String> copy, Map<String, String> fields});
const keyServices = <KeyService>[
  (
    id: 'google_books',
    name: 'Google Books',
    use: 'Optional. Books are found without it, and a key adds longer descriptions.',
    steps: ['Sign in at the address below and make a project.', 'Turn on the Books API.', 'Under Credentials, create an API key.'],
    copy: {'Address': 'https://console.cloud.google.com/apis/library/books.googleapis.com'},
    fields: {'GOOGLE_BOOKS_KEY': 'API key'},
  ),
  (
    id: 'igdb',
    name: 'IGDB',
    use: 'Covers and details for games, and searching games by title.',
    steps: [
      'IGDB is part of Twitch. Sign in at the address below with a Twitch account that has two-factor sign-in on.',
      'Pick any name that nobody has used.',
      'For OAuth Redirect URLs, paste the one below. It is never used, but the form wants one.',
      'Category: Application Integration. Client type: Confidential.',
      'Create it, open Manage, and press New Secret. Copy the client ID and the secret into the boxes here.',
    ],
    copy: {'Address': 'https://dev.twitch.tv/console/apps/create', 'OAuth Redirect URL': 'http://localhost'},
    fields: {'IGDB_CLIENT_ID': 'Client ID', 'IGDB_CLIENT_SECRET': 'Client secret'},
  ),
  (
    id: 'thegamesdb',
    name: 'TheGamesDB',
    use: 'The front of the box for games on PlayStation 4 and 5, Xbox and Switch 2. The older consoles and Switch need no key.',
    steps: [
      'Sign in at the address below with a free account of TheGamesDB. New there? Make one on their forum first.',
      'The page then shows your key. If it doesn’t, ask for one on the forum and say it is for your own catalog.',
      'Copy the public key into the box here.',
    ],
    copy: {'Address': 'https://api.thegamesdb.net/key.php'},
    fields: {'THEGAMESDB_KEY': 'Public key'},
  ),
  (
    id: 'steam',
    name: 'Steam',
    use: 'Adds the games in your Steam library under PC, marked as digital, and looks for new ones once a day.',
    steps: [
      'Sign in at the address below. Steam gives keys to accounts that have spent at least 5 dollars.',
      'For the domain name, type localhost. It is never used, but the form wants one.',
      'Copy the key into the box here, and the address of your Steam profile into the other.',
      'To stop, remove the key. The games stay until you delete them.',
    ],
    copy: {'Address': 'https://steamcommunity.com/dev/apikey'},
    fields: {'STEAM_KEY': 'Web API key', 'STEAM_PROFILE': 'Address of your profile'},
  ),
];

class KeyDialog extends StatefulWidget {
  const KeyDialog(this.app, this.service, {super.key});
  final AppState app;
  final KeyService service;
  @override
  State<KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<KeyDialog> {
  late final boxes = {for (final k in widget.service.fields.keys) k: TextEditingController()};
  bool busy = false;
  String error = '';

  Future<void> _save(Map<String, String> values, String Function(bool checked) done) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final checked = await widget.app.saveKeys(widget.service.id, values);
      if (mounted) Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text(done(checked))));
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    final s = widget.service;
    final on = widget.app.summary['keys']?[s.id]?['on'] == true;
    return AlertDialog(
      title: Text(s.name, style: const TextStyle(fontSize: 18)),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.use, style: const TextStyle(fontSize: 15)),
              const SizedBox(height: 8),
              for (final (i, step) in s.steps.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('${i + 1}. $step', style: TextStyle(fontSize: 14, color: look.dim)),
                ),
              for (final MapEntry(:key, :value) in s.copy.entries)
                InkWell(
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: value));
                    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$key copied')));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(key, style: TextStyle(fontSize: 12, color: look.dim)),
                              Text(value, style: const TextStyle(fontSize: 15)),
                            ],
                          ),
                        ),
                        Icon(Icons.copy, size: 20, color: look.accent),
                      ],
                    ),
                  ),
                ),
              for (final e in s.fields.entries)
                TextField(
                  controller: boxes[e.key],
                  autocorrect: false,
                  enableSuggestions: false,
                  obscureText: e.key.endsWith('SECRET'),
                  decoration: InputDecoration(labelText: on ? 'New ${e.value[0].toLowerCase()}${e.value.substring(1)}' : e.value),
                ),
              const SizedBox(height: 12),
              if (busy) LinearProgressIndicator(color: look.accent),
              if (error.isNotEmpty) Text(error, style: const TextStyle(fontSize: 15, color: Color(0xFFD23B2F))),
            ],
          ),
        ),
      ),
      actions: [
        if (on)
          TextButton(
            onPressed: busy ? null : () => _save({for (final k in boxes.keys) k: ''}, (_) => '${s.name} key removed'),
            child: const Text('Remove', style: TextStyle(color: Color(0xFFD23B2F))),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: busy
              ? null
              : () => _save({
                  for (final e in boxes.entries) e.key: e.value.text.trim(),
                }, (ok) => ok ? '${s.name} is on' : 'Saved, but ${s.name} didn’t answer, so the key isn’t checked yet'),
          child: const Text('Check and save'),
        ),
      ],
    );
  }
}

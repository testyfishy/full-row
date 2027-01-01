import 'dart:math' as math;

import 'dart:ui' show PlatformDispatcher;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import 'bar.dart';
import 'detail.dart';
import 'layout.dart';
import 'library.dart';
import 'remind.dart';
import 'scan.dart';
import 'series.dart';
import 'settings.dart';
import 'signin.dart';
import 'state.dart';
import 'ui.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final app = AppState();
  if (Reminders.possible && !preview) app.reminders = Reminders();
  FlutterError.onError = (d) {
    FlutterError.presentError(d);
    app.journal.error(d.exception, d.stack, '${d.context ?? ''}');
  };
  PlatformDispatcher.instance.onError = (e, stack) {
    if (e is! ApiError) app.journal.error(e, stack); // those are already noted where they happen
    return true;
  };
  watchBarSpot();
  runApp(LibraryApp(app..load()));
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);
  static AppState of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

class LibraryApp extends StatelessWidget {
  const LibraryApp(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) => AppScope(
    state: state,
    child: Builder(
      builder: (context) {
        final look = Look.of(context);
        final base = ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: look.accent,
            primary: look.accent,
            surface: look.sheet,
            brightness: look.dark ? Brightness.dark : Brightness.light,
          ),
          fontFamily: preview ? 'Inter' : null,
          splashFactory: NoSplash.splashFactory,
        );
        return MaterialApp(
          title: 'Full Row',
          debugShowCheckedModeBanner: false,
          theme: base.copyWith(
            scaffoldBackgroundColor: look.page,
            textTheme: base.textTheme.apply(bodyColor: look.text, displayColor: look.text),
            dialogTheme: DialogThemeData(
              backgroundColor: look.sheet,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          builder: (context, child) {
            final m = MediaQuery.of(context), by = state.layout('text');
            final shown = Guard(preview ? _insets(context, child!) : child!);
            return by == 1
                ? shown
                : MediaQuery(
                    data: m.copyWith(textScaler: TextScaler.linear(m.textScaler.scale(16) / 16 * by)),
                    child: shown,
                  );
          },
          home: const Shell(),
        );
      },
    ),
  );
}

/// Preview builds run in a desktop browser, so copy the insets of the phone with this size.
Widget _insets(BuildContext context, Widget child) {
  final m = MediaQuery.of(context), upright = m.size.height > m.size.width;
  return MediaQuery(
    data: m.copyWith(
      padding: switch (m.size.width) {
        >= 800 => const EdgeInsets.only(top: 24, bottom: 20), // iPad
        < 450 when upright => const EdgeInsets.only(top: 59, bottom: 34), // most phones
        >= 600 when upright => const EdgeInsets.only(top: 82, bottom: 34), // iPhone Duo, open
        _ => const EdgeInsets.only(right: 84, bottom: 34), // closed, or open and sideways
      },
    ),
    child: child,
  );
}

class Shell extends StatelessWidget {
  const Shell({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final wide = size.shortestSide >= 600 && size.longestSide >= 640;
    if (!app.ready) {
      return Scaffold(
        backgroundColor: look.page,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (!app.signedIn) return const SignInScreen();

    app.onScreen(wide);
    final side = pad.right >= 60; // iPhone Duo puts the clock, camera and tabs down one side
    final sideWidth = side ? pad.right : 0.0;
    // On a phone this wide the top left is out of reach, so the way back is at the right, with the tabs.
    final aside = app.defaults['backAside'] as bool? ?? (side || app.defaults['folds'] == true);
    final onDetail = app.selectedId != null && app.tab < 2;
    final Widget page = switch (app.tab) {
      1 => const ReadingScreen(),
      2 => const SettingsScreen(),
      3 => const ScanScreen(),
      _ => const LibraryScreen(),
    };

    Widget body;
    final fits = wide; // room for a preview beside the list, whichever way it is held
    if (fits && app.tab < 2 && app.paneOpen) {
      final fold = foldOf(app, size, sideWidth), series = app.tab == 0 ? app.previewSeries : null;
      body = Stack(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: fold,
                child: Slice(right: size.width - fold, child: page),
              ),
              VerticalDivider(width: 1, color: look.line),
              Expanded(
                child: Slice(
                  left: fold,
                  side: sideWidth,
                  child: app.selectedId != null
                      ? DetailScreen(key: ValueKey(app.selectedId), embedded: true)
                      : series != null && series.items.isNotEmpty
                      ? SeriesPane(series, key: ValueKey('${app.libraryId} ${series.name}'))
                      : const EmptyDetail(),
                ),
              ),
            ],
          ),
          if (app.defaults['paneLock'] != true) Positioned(left: fold, top: (size.height - PaneNotch.height) * .55, child: const PaneNotch()),
        ],
      );
    } else {
      body = onDetail ? DetailScreen(key: ValueKey(app.selectedId)) : page;
    }
    body = Strip(
      wide: wide,
      child: MediaQuery.removePadding(
        context: context,
        removeRight: side,
        child: Pane(fits: fits, backAside: aside, child: body),
      ),
    );

    return PopScope(
      canPop: app.back == null,
      onPopInvokedWithResult: (did, _) => did ? null : app.back?.call(),
      child: AnnotatedRegion(
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light, // the title bar is always dark enough for white
          statusBarBrightness: Brightness.dark,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: look.dark ? Brightness.light : Brightness.dark,
        ),
        child: Scaffold(
          body: side
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: body),
                    SideTabs(
                      width: sideWidth,
                      back: aside ? (named) => BackTab(fits: fits, named: named, aside: true) : null,
                    ),
                  ],
                )
              : body,
          bottomNavigationBar: side ? null : BottomTabs(back: aside ? BackTab(fits: fits) : null),
        ),
      ),
    );
  }
}

const _tabs = [
  (3, CupertinoIcons.barcode_viewfinder, 'Scan'),
  (0, Icons.menu_book, 'Library'),
  (1, Icons.bookmark_border, 'Progress'),
  (2, Icons.settings_outlined, 'Settings'),
];

Iterable<(int, IconData, String)> _shownTabs(BuildContext context) =>
    _tabs.where((t) => t.$1 != 1 || AppScope.of(context).defaults['progress'] == true);

class _Tab extends StatelessWidget {
  const _Tab(this.index, this.icon, this.label, {this.named = true, this.aside = false});
  final bool named, aside;
  final int index;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final look = Look.of(context);
    final on = app.tab == index;
    final color = on ? look.accent : look.dim, by = app.layout('tabs');
    return Semantics(
      button: true,
      label: named ? null : label,
      selected: on,
      child: InkWell(
        onTap: () => app.go(() {
          if (on) {
            app.selectedId = app.detail = app.openSeries = null;
            app.showDuplicates = app.searching = app.inside = false;
            app.extra = '';
            app.picked.clear();
            app.query = '';
          }
          app.page = '';
          app.tab = index;
        }),
        child: Container(
          width: 84,
          padding: EdgeInsets.only(right: aside ? SideTabs.inward : 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (index == 3)
                Badge(
                  isLabelVisible: app.scans.any((r) => r.open) && !on,
                  child: Container(
                    width: 46 * by,
                    height: 40 * by,
                    decoration: BoxDecoration(color: look.accent, borderRadius: BorderRadius.circular(10)),
                    child: Icon(icon, color: look.dark ? Colors.black : Colors.white, size: 24 * by),
                  ),
                )
              else
                Icon(icon, color: color, size: 26 * by),
              if (named) ...[
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: TextStyle(fontSize: 12 * by, color: index == 3 ? look.accent : color, fontWeight: on ? FontWeight.w600 : FontWeight.w400),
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

/// The way back, with the tabs at the right, where the thumb is. It keeps its place, and is only faint while there is nowhere to go back to.
class BackTab extends StatelessWidget {
  const BackTab({super.key, required this.fits, this.named = true, this.aside = false});
  final bool fits, named, aside;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context), look = Look.of(context), by = app.layout('tabs');
    final go = app.backOn(fits: fits, split: settingsSplit(context)), color = go == null ? look.line : look.text;
    return Semantics(
      button: true,
      enabled: go != null,
      label: 'Back',
      excludeSemantics: true,
      onTap: go,
      child: InkWell(
        onTap: go,
        child: Container(
          width: 84,
          padding: EdgeInsets.only(right: aside ? SideTabs.inward : 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 46 * by,
                height: 40 * by,
                decoration: BoxDecoration(
                  color: look.text.withValues(alpha: go == null ? .05 : .15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(CupertinoIcons.chevron_back, size: 24 * by, color: color),
              ),
              if (named) ...[
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Back',
                    style: TextStyle(fontSize: 12 * by, color: go == null ? look.line : look.dim),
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

/// The clock, camera and Dynamic Island grow and shrink at the top of the strip, so the tabs sit at the bottom, as Apple's own do.
/// They keep out of the top 200 points, and drop their labels where that leaves too little room.
class SideTabs extends StatelessWidget {
  const SideTabs({super.key, required this.width, this.back});
  final double width;
  final Widget Function(bool named)? back;
  static const inward = 12.0; // Apple's clock and camera sit 6 points nearer the screen than the middle of the strip, and the tabs line up with them
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context), tabs = _shownTabs(context);
    final bottom = math.max(MediaQuery.paddingOf(context).bottom, 14.0);
    final each = (MediaQuery.sizeOf(context).height - 200 - bottom) / (tabs.length + (back == null ? 0 : 1));
    final by = AppScope.of(context).layout('tabs'), label = 6 + 40 * by + MediaQuery.textScalerOf(context).scale(17 * by);
    final named = each >= label;
    return Container(
      width: width,
      decoration: BoxDecoration(
        color: look.row,
        border: Border(left: BorderSide(color: look.line)),
      ),
      alignment: Alignment.bottomCenter,
      padding: EdgeInsets.only(bottom: bottom),
      child: SingleChildScrollView(
        reverse: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (back != null)
              Padding(
                padding: EdgeInsets.only(bottom: named ? (each - label).clamp(0, 14) : 0),
                child: back!(named),
              ),
            for (final (i, icon, name) in tabs)
              Padding(
                padding: EdgeInsets.only(top: named ? (each - label).clamp(0, 20) : 16),
                child: _Tab(i, icon, name, named: named, aside: true),
              ),
          ],
        ),
      ),
    );
  }
}

class BottomTabs extends StatelessWidget {
  const BottomTabs({super.key, this.back});
  final Widget? back;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Container(
      decoration: BoxDecoration(
        color: look.row,
        border: Border(top: BorderSide(color: look.line)),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 6),
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [for (final (i, icon, label) in _shownTabs(context)) _Tab(i, icon, label), ?back],
          ),
        ),
      ),
    );
  }
}

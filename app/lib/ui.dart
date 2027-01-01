import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';

import 'bar.dart';
import 'main.dart';
import 'model.dart';
import 'state.dart';

/// Two looks: 'light' follows Libib, 'dark' is true black.
class Look {
  const Look({
    required this.dark,
    required this.bar,
    required this.accent,
    required this.page,
    required this.row,
    required this.line,
    required this.text,
    required this.dim,
  });
  final bool dark;
  final Color bar, accent, page, row, line, text, dim;

  static const light = Look(
    dark: false,
    bar: Color(0xFF2E93A6),
    accent: Color(0xFF14788C),
    page: Color(0xFFF1F2F4),
    row: Colors.white,
    line: Color(0xFFE0E2E5),
    text: Color(0xFF1B1D1F),
    dim: Color(0xFF666B70),
  );

  /// True black, so an OLED screen switches those pixels off.
  static const night = Look(
    dark: true,
    bar: Colors.black,
    accent: Color(0xFF4DA3F5),
    page: Colors.black,
    row: Colors.black,
    line: Color(0xFF2A2C2E),
    text: Color(0xFFF2F3F4),
    dim: Color(0xFFA3A8AD),
  );

  /// One color for whatever is missing, on any cover and in any list: warning yellow, with black on it. As words on white it has to be darker.
  static const missing = Color(0xFFFFD60A);
  Color get warn => dark ? missing : const Color(0xFF8F5200);
  Color get sheet => dark ? const Color(0xFF1A1B1D) : Colors.white;
  static Look of(BuildContext c) => switch (AppScope.of(c).look) {
    'dark' => night,
    'light' => light,
    _ => MediaQuery.platformBrightnessOf(c) == Brightness.dark ? night : light,
  };
}

/// Space the phone reserves at the side for the clock and camera.
class Strip extends InheritedWidget {
  const Strip({super.key, required this.wide, required super.child});
  final bool wide;
  static bool twoPane(BuildContext c) => c.dependOnInheritedWidgetOfExactType<Strip>()!.wide;
  @override
  bool updateShouldNotify(Strip old) => old.wide != wide;
}

class TitleBar extends StatelessWidget {
  const TitleBar(this.title, {super.key, this.leading, this.actions = const []});
  final String title;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => TopBar(
    child: NavigationToolbar(
      leading: leading,
      middle: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 84
            ? const SizedBox() // a letter or two would say nothing
            : Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
              ),
      ),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: actions),
      centerMiddle: true,
      middleSpacing: 8,
    ),
  );
}

class BarButton extends StatelessWidget {
  const BarButton(this.icon, this.label, this.onTap, {super.key});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => IconButton(onPressed: onTap, tooltip: label, icon: Icon(icon));
}

class BackTo extends StatelessWidget {
  const BackTo(this.label, this.onTap, {super.key});
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Pane.asideOf(context)
      ? const SizedBox()
      : TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 8)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.arrow_back_ios_new, size: 18),
              const SizedBox(width: 4),
              Flexible(
                child: Text(label, style: const TextStyle(fontSize: 16), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        );
}

/// Back to where a settings page came from. With the list still beside it there is nowhere to go back to.
Widget? settingsBack(BuildContext context) {
  final app = AppScope.of(context), up = app.pageAbove;
  if (up.isEmpty && settingsSplit(context)) return null;
  return BackTo(const {'security': 'Security', 'matches': 'Matches'}[up] ?? 'Settings', () => app.go(() => app.page = up));
}

bool settingsSplit(BuildContext context) => MediaQuery.sizeOf(context).width >= 840;

class Segments extends StatelessWidget {
  const Segments(this.labels, this.index, this.onTap, {super.key});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Container(
      height: 36,
      decoration: BoxDecoration(
        color: look.row,
        border: Border.all(color: look.line),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          for (final (i, l) in labels.indexed)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == index,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onTap(i),
                  child: Container(
                    margin: const EdgeInsets.all(2),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: i == index ? look.accent : null, borderRadius: BorderRadius.circular(6)),
                    child: Text(
                      l,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: i == index ? FontWeight.w600 : FontWeight.w400,
                        color: i == index ? (look.dark ? Colors.black : Colors.white) : look.text,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

const libraryIcons = {
  'manga': Icons.auto_stories_outlined,
  'novel': Icons.menu_book_outlined,
  'art': Icons.palette_outlined,
  'book': Icons.book_outlined,
  'game': Icons.sports_esports_outlined,
  'card': Icons.style_outlined,
  'console': Icons.videogame_asset_outlined,
  'cable': Icons.cable_outlined,
  'film': Icons.movie_outlined,
  'music': Icons.album_outlined,
  'figure': Icons.toys_outlined,
  'magazine': Icons.newspaper_outlined,
  'star': Icons.star_outline,
};
IconData libraryIcon(String name) => libraryIcons[name] ?? Icons.folder_outlined;

const _covers = [
  Color(0xFF8A3B32),
  Color(0xFF2F5673),
  Color(0xFF4B6043),
  Color(0xFF6B4A6E),
  Color(0xFF8C6A2F),
  Color(0xFF3E4A59),
  Color(0xFF7A4B2E),
  Color(0xFF2F6B66),
  Color(0xFF9A5A5A),
  Color(0xFF55517A),
];

/// The saved cover, or a plain typeset one until a cover is found.
class Cover extends StatelessWidget {
  const Cover(this.item, {super.key, required this.width, this.file, this.ratio, this.preview = false});
  final Item item;
  final double width;
  final String? file; // another picture in place of its own
  final double? ratio;
  final bool preview; // beside its details, rather than on the shelf

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final ratio = this.ratio ?? app.ratioOf(item, preview: preview), height = width * ratio, picture = file ?? app.pictureOf(item, preview: preview);
    final color = _covers[item.group.codeUnits.fold(0, (a, b) => (a * 31 + b) & 0xFFFF) % _covers.length];
    final plain = Container(
      color: color,
      padding: EdgeInsets.all(width * .09).copyWith(top: width * (item.platform.isEmpty ? .09 : .21)), // under the tag of its platform,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              item.isCard ? item.title : item.group,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.white, fontSize: width * .135, height: 1.15, fontWeight: FontWeight.w600),
            ),
          ),
          if (item.volume != null)
            Text(
              volumeText(item.volume!),
              style: TextStyle(color: Colors.white, fontSize: width * .3, height: 1, fontWeight: FontWeight.w700),
            )
          else if (item.platform.isNotEmpty && width > 60 && app.defaults['platforms'] != true)
            Text(
              item.platform,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.white70, fontSize: width * .1),
            ),
        ],
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: SizedBox(
        width: width,
        height: height,
        child: MediaQuery.withNoTextScaling(
          child: picture.isEmpty
              ? (ratio == wideRatio && !item.isCard ? _NoPhoto(width) : plain)
              : FutureBuilder(
                  future: app.cover(picture),
                  builder: (context, got) {
                    if (!got.hasData) return plain;
                    Widget shown(BoxFit fit) => Image.memory(
                      got.data!,
                      fit: fit,
                      alignment: fit == BoxFit.cover ? Alignment.topCenter : Alignment.center, // a card shows its name and art
                      gaplessPlayback: true,
                      cacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).round(),
                      errorBuilder: (_, _, _) => plain,
                    );
                    if (item.platform.isEmpty || ratio == wideRatio) return shown(BoxFit.cover);
                    return FutureBuilder(
                      future: app.pictureRatio(picture),
                      builder: (context, its) => its.hasData && (its.data! / ratio - 1).abs() > .12
                          ? Stack(
                              fit: StackFit.expand,
                              children: [
                                // Not the shape of the box, so it is shown whole, on a few pixels of itself drawn large and soft.
                                Image.memory(got.data!, fit: BoxFit.fill, cacheWidth: 8, filterQuality: FilterQuality.medium, gaplessPlayback: true),
                                const ColoredBox(color: Colors.black45),
                                shown(BoxFit.contain),
                              ],
                            )
                          : shown(BoxFit.cover),
                    );
                  },
                ),
        ),
      ),
    );
  }
}

/// The cover of a volume that isn't here. Until it has one of its own there is nothing, since another volume's would mislead.
class VolumeCover extends StatelessWidget {
  const VolumeCover(this.file, {super.key, required this.width});
  final String file;
  final double width;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: width * 1.48,
    child: file.isEmpty
        ? null
        : FutureBuilder(
            future: AppScope.of(context).cover(file),
            builder: (context, got) => got.hasData
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: Image.memory(
                      got.data!,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      cacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).round(),
                      errorBuilder: (_, _, _) => const SizedBox(),
                    ),
                  )
                : const SizedBox(),
          ),
  );
}

/// A console nobody has a photo of yet. Its name is beside it, so this only keeps its place.
class _NoPhoto extends StatelessWidget {
  const _NoPhoto(this.width);
  final double width;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFE4E8EE), Color(0xFFA8B0BC)]),
    ),
    child: Center(
      child: Icon(Icons.sports_esports_outlined, size: width * .34, color: const Color(0xFF6B7480)),
    ),
  );
}

class Stars extends StatelessWidget {
  const Stars(this.rating, {super.key, this.size = 14, this.onTap});
  final int? rating;
  final double size;
  final ValueChanged<int>? onTap;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var n = 1; n <= 5; n++)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap == null ? null : () => onTap!(n),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: onTap == null ? 0 : 4, vertical: onTap == null ? 0 : 6),
              child: Icon(
                n <= (rating ?? 0) ? Icons.star : Icons.star_border,
                size: size,
                color: n <= (rating ?? 0) ? const Color(0xFFE0533D) : look.dim,
              ),
            ),
          ),
      ],
    );
  }
}

/// Reading or playing state as a small label, only when there is something to say.
class StatusMark extends StatelessWidget {
  const StatusMark(this.item, {super.key});
  final Item item;
  @override
  Widget build(BuildContext context) {
    final look = Look.of(context);
    if (item.needsReview) {
      return Text(
        'Needs details',
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: look.warn),
      );
    }
    if (item.status == 'unread') return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(item.status == 'done' ? Icons.check : Icons.bookmark, size: 15, color: look.accent),
        const SizedBox(width: 3),
        Flexible(
          child: Text(AppScope.of(context).libraryOf(item).status(item.status), style: TextStyle(fontSize: 13, color: look.accent)),
        ),
      ],
    );
  }
}

/// Runs something that may fail and says so. True if it worked.
Future<bool> attempt(BuildContext context, Future<void> Function() work) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await work();
    return true;
  } catch (e, stack) {
    PlatformDispatcher.instance.onError?.call(e, stack); // into the problem log, if there is one
    messenger.showSnackBar(SnackBar(content: Text('$e')));
    return false;
  }
}

Future<T?> pick<T>(BuildContext context, String title, Map<T, String> options, T current) => showDialog<T>(
  context: context,
  builder: (c) => SimpleDialog(
    title: Text(title, style: const TextStyle(fontSize: 18)),
    children: [
      for (final e in options.entries)
        SimpleDialogOption(
          onPressed: () => Navigator.pop(c, e.key),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 13),
          child: Row(
            children: [
              Expanded(child: Text(e.value, style: const TextStyle(fontSize: 16))),
              if (e.key == current) Icon(Icons.check, size: 20, color: Look.of(context).accent),
            ],
          ),
        ),
    ],
  ),
);

/// Why is there more than one? Returns false if the person backed out.
Future<bool> askWhy(BuildContext context, AppState app, Item item) async {
  final v = await pick(context, 'Why more than one?', duplicateNames, item.duplicate);
  if (v == null || !context.mounted) return false;
  return attempt(context, () => app.edit(item.id, {'duplicate': v}));
}

/// Ask before adding a second copy, and note whether it was meant. Returns false if nothing was added.
Future<bool> addAnother(BuildContext context, AppState app, Item item) async {
  if (app.libraryOf(item).isCard) return attempt(context, () => app.addCopy(item.id, DateTime.now()));
  final n = item.copyCount;
  final v = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('You already own this', style: TextStyle(fontSize: 18)),
      content: Text('${item.heading}\n\nYou have ${n == 1 ? '1 copy' : '$n copies'}. Add another one?', style: const TextStyle(fontSize: 16)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Don’t add')),
        TextButton(onPressed: () => Navigator.pop(c, 'accident'), child: const Text('Add, by accident')),
        TextButton(onPressed: () => Navigator.pop(c, 'wanted'), child: const Text('Add, on purpose')),
      ],
    ),
  );
  if (v == null || !context.mounted) return false;
  return attempt(context, () async {
    await app.addCopy(item.id, DateTime.now());
    await app.edit(item.id, {'duplicate': v});
  });
}

String plural(int n, String one, [String? many]) => '$n ${n == 1 ? one : many ?? '${one}s'}';

/// Whether the screen has room for a preview beside the list.
class Pane extends InheritedWidget {
  const Pane({super.key, required this.fits, this.backAside = false, required super.child});
  final bool fits;
  final bool backAside; // the way back is beside the tabs, so the bars have none
  static bool asideOf(BuildContext c) => c.dependOnInheritedWidgetOfExactType<Pane>()?.backAside ?? false;
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<Pane>()?.fits ?? false;
  @override
  bool updateShouldNotify(Pane old) => old.fits != fits || old.backAside != backAside;
}

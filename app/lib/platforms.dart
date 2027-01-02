import 'package:material_ui/material_ui.dart';

import 'main.dart';
import 'model.dart';

const _nintendo = Color(0xFFFF4B55), _sony = Color(0xFF3D9BFF), _microsoft = Color(0xFF4CC35A), _sega = Color(0xFF38B6FF), _other = Color(0xFFB4BAC4);

/// Every platform in the order its games are listed, newest first for each maker, and what fits on a cover.
final _all = [
  for (final (words, short, color) in const [
    (r'switch 2', 'Switch 2', _nintendo),
    (r'switch', 'Switch', _nintendo),
    (r'wii ?u', 'Wii U', _nintendo),
    (r'wii', 'Wii', _nintendo),
    (r'game ?cube', 'GameCube', _nintendo),
    (r'nintendo 64|n64', 'N64', _nintendo),
    (r'super nintendo|super famicom|snes', 'SNES', _nintendo),
    (r'nes|nintendo entertainment.*|famicom', 'NES', _nintendo),
    (r'(?:new )?(?:nintendo )?3ds', '3DS', _nintendo),
    (r'nintendo dsi?|ds', 'DS', _nintendo),
    (r'game ?boy advance|gba', 'GBA', _nintendo),
    (r'game ?boy colou?r|gbc', 'GBC', _nintendo),
    (r'game ?boy', 'Game Boy', _nintendo),
    (r'(?:playstation|ps) ?5', 'PS5', _sony),
    (r'(?:playstation|ps) ?4', 'PS4', _sony),
    (r'(?:playstation|ps) ?3', 'PS3', _sony),
    (r'(?:playstation|ps) ?2', 'PS2', _sony),
    (r'playstation(?: 1)?|ps ?1|psx', 'PS1', _sony),
    (r'(?:playstation|ps) ?vita', 'Vita', _sony),
    (r'playstation portable|psp', 'PSP', _sony),
    (r'xbox series.*', 'Xbox X|S', _microsoft),
    (r'xbox one', 'Xbox One', _microsoft),
    (r'xbox 360', 'Xbox 360', _microsoft),
    (r'xbox', 'Xbox', _microsoft),
    (r'dreamcast', 'Dreamcast', _sega),
    (r'(?:sega )?saturn', 'Saturn', _sega),
    (r'(?:sega )?(?:genesis|mega ?drive).*', 'Genesis', _sega),
    (r'pc.*|windows.*|steam.*|mac.*|linux', 'PC', _other),
  ])
    (RegExp('^(?:nintendo |sega |sony |microsoft )?(?:$words)\$', caseSensitive: false), short, color),
];

/// By the names the server and the other libraries use.
const allPlatforms = [
  'Nintendo Switch 2', 'Nintendo Switch', 'Wii U', 'Wii', 'Nintendo GameCube', 'Nintendo 64', 'Super Nintendo', 'NES', //
  'Nintendo 3DS', 'Nintendo DS', 'Game Boy Advance', 'Game Boy Color', 'Game Boy', //
  'PlayStation 5', 'PlayStation 4', 'PlayStation 3', 'PlayStation 2', 'PlayStation', 'PS Vita', 'PSP', //
  'Xbox Series X', 'Xbox One', 'Xbox 360', 'Xbox', 'Dreamcast', 'Sega Saturn', 'Sega Genesis', 'PC',
];

/// How tall the front of a game's box is, for each part of its width.
const _boxes = {
  ('Switch 2', 'Switch'): 1.62,
  ('PSP', ''): 1.72,
  ('3DS', 'DS'): .89,
  ('PS3', ''): 1.16,
  ('PS5', 'PS4'): 1.27,
  ('Vita', 'Xbox One'): 1.27,
  ('Xbox X|S', ''): 1.27,
  ('PS2', 'Wii'): 1.42,
  ('Wii U', 'GameCube'): 1.42,
  ('Xbox', 'Xbox 360'): 1.42,
  ('PS1', 'Dreamcast'): 1.0,
  ('GBA', 'GBC'): 1.0,
  ('Game Boy', ''): 1.0,
  ('N64', 'SNES'): .72,
};
double boxRatio(String platform) {
  final short = platformOf(platform).short;
  return _boxes.entries.where((b) => b.key.$1 == short || b.key.$2 == short && short.isNotEmpty).firstOrNull?.value ?? 1.33;
}

typedef PlatformLook = ({int place, String short, Color color});
final _known = <String, PlatformLook>{};

PlatformLook platformOf(String name) => _known[name] ??= () {
  final at = _all.indexWhere((p) => p.$1.hasMatch(name.trim()));
  return at < 0 ? (place: _all.length, short: name, color: _other) : (place: at, short: _all[at].$2, color: _all[at].$3);
}();

/// Which platform a game is for, small and always in the same corner. Its dark glass is see-through, so it reads on any art without hiding it.
class PlatformTag extends StatelessWidget {
  const PlatformTag(this.name, this.width, {super.key});
  final String name;
  final double width; // of the cover
  @override
  Widget build(BuildContext context) {
    final p = platformOf(name), size = (width * .092).clamp(9.0, 15.0) * AppScope.of(context).layout('tag');
    return Semantics(
      label: name,
      child: ExcludeSemantics(
        child: Container(
          constraints: BoxConstraints(maxWidth: width * .8),
          padding: EdgeInsets.fromLTRB(size * .45, size * .22, size * .55, size * .22),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: .66), borderRadius: BorderRadius.circular(size * .45)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: size * .24,
                height: size * .95,
                decoration: BoxDecoration(color: p.color, borderRadius: BorderRadius.circular(size)),
              ),
              SizedBox(width: size * .38),
              Flexible(
                child: Text(
                  p.short,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(color: Colors.white, fontSize: size, height: 1.15, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What the game comes on, at the other corner: a disc or cartridge, a card that only unlocks a download, or nothing but a download.
/// Each has glass of its own color, and +C stands for a collector's edition.
class MediaTag extends StatelessWidget {
  const MediaTag(this.item, this.width, {super.key});
  final Item item;
  final double width; // of the cover
  static const glass = {'physical': Color(0xC7145A3A), 'key_card': Color(0xCC8A4B00), 'digital': Color(0xC73A3FB0)};
  @override
  Widget build(BuildContext context) {
    final size = (width * .082).clamp(8.0, 13.5) * AppScope.of(context).layout('tag'), c = item.collector;
    return Semantics(
      label: [for (final m in item.media) mediaNames[m], if (c) 'collector’s edition'].join(', '),
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final m in item.media)
              Container(
                margin: EdgeInsets.only(right: size * .3),
                padding: EdgeInsets.symmetric(horizontal: size * .5, vertical: size * .2),
                decoration: BoxDecoration(color: glass[m], borderRadius: BorderRadius.circular(size * .45)),
                child: Text(
                  '${mediaShort[m]}${c ? '+C' : ''}',
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(color: Colors.white, fontSize: size, height: 1.15, fontWeight: FontWeight.w800, letterSpacing: .3),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// How much of it there is, in a word.
class ConditionTag extends StatelessWidget {
  const ConditionTag(this.item, this.width, {super.key});
  final Item item;
  final double width;
  @override
  Widget build(BuildContext context) {
    final size = (width * .082).clamp(8.0, 13.5) * AppScope.of(context).layout('tag');
    return Semantics(
      label: completenessNames[item.completeness],
      child: ExcludeSemantics(
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: size * .5, vertical: size * .2),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: .66), borderRadius: BorderRadius.circular(size * .45)),
          child: Text(
            completenessShort[item.completeness] ?? '',
            textScaler: TextScaler.noScaling,
            style: TextStyle(color: Colors.white, fontSize: size, height: 1.15, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}

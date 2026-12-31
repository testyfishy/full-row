import 'package:material_ui/material_ui.dart';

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
    final p = platformOf(name), size = (width * .092).clamp(9.0, 15.0);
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

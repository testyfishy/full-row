import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'ui.dart';

/// Where a bar at the top may be: how far down it starts, and what is taken at its left and right.
typedef BarSpot = ({double top, double left, double right});

/// What iOS says about it. On iPhone Duo, open and upright, the clock and battery take only the right end of the top row, and a bar belongs
/// beside them. It changes when something is added to them, such as a timer. Null where nobody says.
final barSpot = ValueNotifier<BarSpot?>(null);

void watchBarSpot() {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
  const channel = MethodChannel('library/bar');
  void take(dynamic v) {
    if (v case [final num top, final num left, final num right]) {
      barSpot.value = (top: top.toDouble(), left: left.toDouble(), right: right.toDouble());
    }
  }

  channel.setMethodCallHandler((call) async => take(call.arguments));
  channel.invokeMethod<List<Object?>>('watch').then(take, onError: (_) {});
}

/// Where the bar goes with [pad] kept free at the top, or null for below it as on any other phone.
BarSpot? besideClock(Size size, double pad, BarSpot? said) {
  if (pad < 70 || size.width < 600) return null; // a row that is tall and wide, which only iPhone Duo has
  final spot = said ?? (top: 24.0, left: 16.0, right: 144.0); // as measured on one
  return spot.top + TopBar.height <= pad + 4 && size.width - spot.left - spot.right > 280 ? spot : null;
}

/// The bar at the top of every page.
class TopBar extends StatelessWidget {
  const TopBar({super.key, required this.child, this.color, this.line = true});
  final Widget child;
  final Color? color;
  final bool line;
  static const height = 48.0;

  @override
  Widget build(BuildContext context) {
    final look = Look.of(context), pad = MediaQuery.paddingOf(context).top, size = MediaQuery.sizeOf(context);
    return ValueListenableBuilder(
      valueListenable: barSpot,
      builder: (context, said, child) {
        final spot = besideClock(size, pad, said);
        return Container(
          height: (spot == null ? pad + height : max(pad, spot.top + height)) + (look.dark && line ? 1 : 0),
          alignment: Alignment.topCenter,
          padding: spot == null ? EdgeInsets.only(top: pad) : EdgeInsets.only(top: spot.top, left: max(0, spot.left - 12), right: spot.right),
          decoration: BoxDecoration(
            color: color ?? look.bar,
            border: look.dark && line ? Border(bottom: BorderSide(color: look.line)) : null,
          ),
          child: SizedBox(height: height, child: child),
        );
      },
      child: IconTheme(
        data: const IconThemeData(color: Colors.white, size: 24),
        child: child,
      ),
    );
  }
}

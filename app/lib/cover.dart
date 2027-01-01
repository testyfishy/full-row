import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'platforms.dart';
import 'state.dart';
import 'ui.dart';

Future<void> changeCover(BuildContext context, AppState app, Item item) => showDialog<void>(
  context: context,
  builder: (_) => Dialog.fullscreen(child: CoverEditor(app, item)),
);

/// A picture to choose from. [url] is empty for the cover it has now, and for a photo.
class _Choice {
  _Choice(this.name, this.picture, {this.url = '', this.photo = '', this.corners});
  final String name, url, photo;
  final Uint8List picture;
  List<Offset>? corners; // of the front, as shares of the width and height. None uses the whole picture
  Size size = Size.zero;
}

/// Another picture for the same item: from the web, from the phone, or this one set straight.
class CoverEditor extends StatefulWidget {
  const CoverEditor(this.app, this.item, {super.key, this.take});
  final AppState app;
  final Item item;
  final Future<Uint8List?> Function(ImageSource from)? take; // stands in for the camera in tests
  @override
  State<CoverEditor> createState() => _CoverEditorState();
}

class _CoverEditorState extends State<CoverEditor> {
  static const _whole = [Offset.zero, Offset(1, 0), Offset(1, 1), Offset(0, 1)];
  final choices = <_Choice>[];
  _Choice? at;
  Uint8List? result;
  bool looking = true, busy = false;
  String error = '';
  int _shown = 0, _held = -1, _asked = 0;

  /// Which of a game's two pictures this is about: 'box' or 'poster'. Nothing for anything else, which has one.
  late String place = widget.app.libraryOf(widget.item).format != 'game' ? '' : (widget.app.boxed() ? 'box' : 'poster');
  double get ratio => switch (place) {
    'box' when widget.item.platform.isNotEmpty => boxRatio(widget.item.platform),
    _ => widget.app.libraryOf(widget.item).coverRatio,
  };

  @override
  void initState() {
    super.initState();
    _look();
  }

  Future<void> _look() async {
    final n = ++_asked;
    try {
      final r = await widget.app.call('GET', '/api/items/${widget.item.id}/covers${place.isEmpty ? '' : '?place=$place'}', seconds: 60);
      if (n != _asked) return; // they went to the other one
      for (final j in r['covers']) {
        final c = j['corners'] as List?;
        await _put(
          _Choice(
            j['from'],
            base64Decode(j['picture']),
            url: j['url'],
            corners: c == null ? null : [for (final p in c) Offset((p[0] as num).toDouble(), (p[1] as num).toDouble())],
          ),
        );
      }
    } on ApiError catch (e) {
      if (n == _asked) error = e.message;
    }
    if (mounted && n == _asked) setState(() => looking = false);
  }

  Future<void> _put(_Choice c, {bool first = false}) async {
    final n = _asked;
    final codec = await ui.instantiateImageCodec(c.picture);
    final image = (await codec.getNextFrame()).image;
    c.size = Size(image.width.toDouble(), image.height.toDouble());
    image.dispose();
    if (!mounted || n != _asked) return; // they went to the other picture
    setState(() => first ? choices.insert(0, c) : choices.add(c));
    if (first || at == null) _use(c);
  }

  Future<void> _photo(ImageSource from) async {
    try {
      final data = widget.take != null
          ? await widget.take!(from)
          : await (await ImagePicker().pickImage(source: from, maxWidth: 1600, maxHeight: 2200, imageQuality: 85))?.readAsBytes();
      if (data == null) return;
      // A photo is never quite square on, so the corners are there to drag from the start.
      const inset = [Offset(.08, .08), Offset(.92, .08), Offset(.92, .92), Offset(.08, .92)];
      await _put(
        _Choice(from == ImageSource.camera ? 'Your photo' : 'From Photos', data, photo: base64Encode(data), corners: [...inset]),
        first: true,
      );
    } catch (e) {
      if (mounted) setState(() => error = 'That picture couldn’t be opened. Check camera access in your phone’s Settings.');
    }
  }

  void _use(_Choice c) {
    setState(() => at = c);
    _show();
  }

  Map<String, dynamic> _ask(_Choice c, {required bool save}) => {
    if (c.photo.isNotEmpty) 'photo': c.photo else 'url': c.url,
    if (c.corners != null)
      'corners': [
        for (final p in c.corners!) [p.dx, p.dy],
      ],
    'save': save,
    if (place.isNotEmpty) ...{'place': place, 'ratio': ratio},
  };

  /// What it will look like, made by the server the same way it will be saved.
  Future<void> _show() async {
    final c = at!, n = ++_shown;
    if (c.corners == null) return setState(() => result = c.picture);
    try {
      final r = await widget.app.call('POST', '/api/items/${widget.item.id}/cover', body: _ask(c, save: false), seconds: 40);
      if (mounted && n == _shown) setState(() => result = base64Decode(r['picture']));
    } on ApiError catch (e) {
      if (mounted && n == _shown) setState(() => error = e.message);
    }
  }

  Future<void> _save() async {
    setState(() => busy = true);
    try {
      await widget.app.setCover(widget.item.id, _ask(at!, save: true));
      if (mounted) Navigator.pop(context);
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
    final look = Look.of(context), c = at;
    Widget label(String t) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(t, style: TextStyle(fontSize: 13, color: look.dim)),
    );
    return Material(
      color: look.page,
      child: Padding(
        padding: EdgeInsets.only(right: MediaQuery.paddingOf(context).right, bottom: MediaQuery.paddingOf(context).bottom),
        child: MediaQuery.removePadding(
          context: context,
          removeRight: true,
          removeBottom: true,
          child: Column(
            children: [
              TitleBar(
                'Cover',
                leading: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel', style: TextStyle(color: Colors.white, fontSize: 16)),
                ),
                actions: [
                  TextButton(
                    onPressed: c == null || busy ? null : _save,
                    child: Text(
                      'Save',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: c == null || busy ? .5 : 1),
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              if (place.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Segments(const ['The box', 'The poster'], place == 'box' ? 0 : 1, (i) {
                    final to = i == 0 ? 'box' : 'poster';
                    if (busy || to == place) return;
                    setState(() {
                      place = to;
                      choices.clear();
                      at = result = null;
                      error = '';
                      looking = true;
                      _shown++;
                    });
                    _look();
                  }),
                ),
              if (looking || busy) LinearProgressIndicator(minHeight: 2, color: look.accent),
              if (error.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Text(error, style: TextStyle(fontSize: 15, color: look.warn)),
                ),
              Expanded(
                child: c == null
                    ? Center(
                        child: Text(
                          looking ? 'Looking for covers' : 'No covers found. You can use a photo.',
                          style: TextStyle(fontSize: 16, color: look.dim),
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                children: [
                                  label(c.corners == null ? 'Picture' : 'Drag the corners to the front of the cover'),
                                  Expanded(child: _handles(c, look)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                children: [
                                  label('How it will look'),
                                  Expanded(
                                    child: LayoutBuilder(
                                      builder: (context, box) {
                                        final w = math.min(box.maxWidth, box.maxHeight / ratio);
                                        return Align(
                                          alignment: Alignment.topCenter,
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(4),
                                            child: SizedBox(
                                              width: w,
                                              height: w * ratio,
                                              child: result == null
                                                  ? ColoredBox(color: look.line)
                                                  : Image.memory(result!, fit: BoxFit.cover, gaplessPlayback: true),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
              if (c != null)
                SwitchListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  title: const Text('Straighten', style: TextStyle(fontSize: 16)),
                  value: c.corners != null,
                  onChanged: (on) {
                    setState(() => c.corners = on ? [for (final p in _whole) Offset(p.dx * .9 + .05, p.dy * .9 + .05)] : null);
                    _show();
                  },
                ),
              SizedBox(
                height: 124,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  children: [
                    for (final (icon, name, from) in const [
                      (Icons.photo_camera_outlined, 'Take a photo', ImageSource.camera),
                      (Icons.photo_library_outlined, 'From Photos', ImageSource.gallery),
                    ])
                      _tile(
                        name,
                        Container(
                          color: look.row,
                          alignment: Alignment.center,
                          child: Icon(icon, color: look.accent),
                        ),
                        false,
                        () => _photo(from),
                        look,
                      ),
                    for (final x in choices) _tile(x.name, Image.memory(x.picture, fit: BoxFit.cover), x == at, () => _use(x), look),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile(String name, Widget face, bool on, VoidCallback tap, Look look) => Padding(
    padding: const EdgeInsets.only(right: 10),
    child: InkWell(
      onTap: busy ? null : tap,
      child: SizedBox(
        width: 72,
        child: Column(
          children: [
            Container(
              width: 58,
              height: 84,
              clipBehavior: Clip.antiAlias,
              foregroundDecoration: BoxDecoration(
                border: Border.all(color: on ? look.accent : look.line, width: on ? 3 : 1),
                borderRadius: BorderRadius.circular(4),
              ),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(4)),
              child: face,
            ),
            const SizedBox(height: 3),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textScaler: TextScaler.noScaling,
              style: TextStyle(fontSize: 11, color: on ? look.accent : look.dim),
            ),
          ],
        ),
      ),
    ),
  );

  /// The picture, with a handle on each corner. A finger takes the nearest one, so it never has to hit a small dot.
  Widget _handles(_Choice c, Look look) => LayoutBuilder(
    builder: (context, box) {
      const room = 14.0; // so a handle at the very edge can still be seen and held
      final most = Size(box.maxWidth - room * 2, box.maxHeight - room * 2);
      final fit = applyBoxFit(BoxFit.contain, c.size, most).destination;
      Offset place(Offset p) => Offset(p.dx * fit.width + room, p.dy * fit.height + room);
      return Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: fit.width + room * 2,
          height: fit.height + room * 2,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: c.corners == null
                ? null
                : (d) {
                    final away = [for (final p in c.corners!) (place(p) - d.localPosition).distance];
                    _held = away.indexOf(away.reduce(math.min));
                  },
            onPanUpdate: c.corners == null
                ? null
                : (d) => setState(() {
                    final p = c.corners![_held] + Offset(d.delta.dx / fit.width, d.delta.dy / fit.height);
                    c.corners![_held] = Offset(p.dx.clamp(0, 1), p.dy.clamp(0, 1));
                  }),
            onPanEnd: c.corners == null ? null : (_) => _show(),
            child: Stack(
              children: [
                Positioned(
                  left: room,
                  top: room,
                  width: fit.width,
                  height: fit.height,
                  child: Image.memory(c.picture, fit: BoxFit.fill, gaplessPlayback: true),
                ),
                if (c.corners != null) Positioned.fill(child: CustomPaint(painter: _Outline([for (final p in c.corners!) place(p)], look.accent))),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _Outline extends CustomPainter {
  _Outline(this.points, this.color);
  final List<Offset> points;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawPath(Path()..addPolygon(points, true), line);
    for (final p in points) {
      canvas
        ..drawCircle(p, 10, Paint()..color = Colors.white)
        ..drawCircle(p, 10, line);
    }
  }

  @override
  bool shouldRepaint(_Outline old) => !listEquals(old.points, points) || old.color != color;
}

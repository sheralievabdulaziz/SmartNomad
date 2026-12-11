import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/geo.dart';
import '../../core/theme.dart';
import '../../services/location_service.dart';
import 'map_people.dart';

/// Reliable 2D fallback map (no WebGL, no tiles, no network): a schematic vector map of the route
/// with danger sections, waypoints, no-signal zones, walked part and the GPS dot. Pinch to zoom.
class Map2D extends StatefulWidget {
  const Map2D({
    super.key,
    required this.data,
    this.fix,
    this.walked,
    this.cursor,
    this.people = const [],
    this.meLabel = '',
  });

  /// The same payload as the 3D map (see map_data.dart).
  final Map<String, dynamic>? data;
  final LocationFix? fix;
  final List<List<double>>? walked;
  final GeoPoint? cursor;

  /// Other hikers (big person icons with names; SOS pulses red).
  final List<MapPerson> people;

  /// Label above the user's own marker ("Вы").
  final String meLabel;

  @override
  State<Map2D> createState() => _Map2DState();
}

class _Map2DState extends State<Map2D> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  bool get _anySos => widget.people.any((p) => p.status == 'sos');

  @override
  void initState() {
    super.initState();
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant Map2D old) {
    super.didUpdateWidget(old);
    _syncPulse();
  }

  void _syncPulse() {
    if (_anySos && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!_anySos && _pulse.isAnimating) {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      color: dark ? const Color(0xFF16221C) : const Color(0xFFE8EFE9),
      child: InteractiveViewer(
        minScale: 1,
        maxScale: 12,
        child: LayoutBuilder(
          builder: (context, c) => CustomPaint(
            size: Size(c.maxWidth, c.maxHeight),
            painter: _Map2DPainter(
              data: widget.data,
              fix: widget.fix,
              walked: widget.walked,
              cursor: widget.cursor,
              dark: dark,
              people: widget.people,
              meLabel: widget.meLabel,
              pulse: _pulse,
            ),
          ),
        ),
      ),
    );
  }
}

class _Map2DPainter extends CustomPainter {
  _Map2DPainter({
    required this.data,
    required this.fix,
    required this.walked,
    required this.cursor,
    required this.dark,
    required this.people,
    required this.meLabel,
    required this.pulse,
  }) : super(repaint: pulse);

  final Map<String, dynamic>? data;
  final LocationFix? fix;
  final List<List<double>>? walked;
  final GeoPoint? cursor;
  final bool dark;
  final List<MapPerson> people;
  final String meLabel;
  final Animation<double> pulse;

  /// A person: big round icon with a hiker glyph and the name in a pill above it; SOS gets a pulsing red halo.
  void _person(Canvas canvas, Offset o, String name, String status) {
    final color = PeopleColors.of(status);
    if (status == 'sos') {
      final t = pulse.value;
      canvas.drawCircle(o, 16 + 18 * t, Paint()..color = PeopleColors.sos.withValues(alpha: 0.55 * (1 - t)));
      canvas.drawCircle(
          o,
          16 + 9 * ((t + 0.5) % 1),
          Paint()
            ..color = PeopleColors.sos.withValues(alpha: 0.8 * (1 - (t + 0.5) % 1))
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3);
    }
    canvas.drawCircle(o + const Offset(0, 1.5), 16, Paint()..color = Colors.black.withValues(alpha: 0.35));
    canvas.drawCircle(o, 16, Paint()..color = Colors.white);
    canvas.drawCircle(o, 13, Paint()..color = color);
    final icon = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(Icons.hiking.codePoint),
        style: TextStyle(fontSize: 18, fontFamily: Icons.hiking.fontFamily, package: Icons.hiking.fontPackage, color: Colors.white),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    icon.paint(canvas, o - Offset(icon.width / 2, icon.height / 2));
    if (name.isEmpty) return;
    final label = TextPainter(
      text: TextSpan(text: name, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 120);
    final r = Rect.fromCenter(center: o - Offset(0, 16 + 6 + label.height / 2), width: label.width + 12, height: label.height + 4);
    canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(6)),
        Paint()..color = status == 'sos' || status == 'me' ? color : const Color(0xE00F172A));
    label.paint(canvas, Offset(r.left + 6, r.top + 2));
  }

  /// Checkpoint: small white circle with the stage number.
  void _checkpoint(Canvas canvas, Offset o, int n, bool signal) {
    canvas.drawCircle(o, 9, Paint()..color = StkColors.primary);
    canvas.drawCircle(o, signal ? 7.5 : 7, Paint()..color = Colors.white);
    final tp = TextPainter(
      text: TextSpan(text: '$n', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: StkColors.primary)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, o - Offset(tp.width / 2, tp.height / 2));
  }

  static const _markerColors = {
    'start': StkColors.success,
    'finish': StkColors.primary,
    'water': Color(0xFF0EA5E9),
    'camp': Color(0xFF7C3AED),
    'danger': StkColors.emergency,
    'viewpoint': StkColors.warning,
  };
  static const _markerGlyph = {'start': '▶', 'finish': '⚑', 'water': '💧', 'camp': '⛺', 'danger': '⚠', 'viewpoint': '★'};

  @override
  void paint(Canvas canvas, Size size) {
    final d = data;
    if (d == null) return;
    final b = (d['bbox'] as List).map((e) => (e as num).toDouble()).toList();
    final midLat = (b[1] + b[3]) / 2;
    final kx = math.cos(midLat * math.pi / 180);
    final w = (b[2] - b[0]) * kx, h = b[3] - b[1];
    const pad = 28.0;
    final scale = math.min((size.width - 2 * pad) / w, (size.height - 2 * pad) / h);
    final ox = (size.width - w * scale) / 2, oy = (size.height - h * scale) / 2;
    Offset pt(double lon, double lat) => Offset(ox + (lon - b[0]) * kx * scale, oy + (b[3] - lat) * scale);
    Path path(List coords) {
      final p = Path();
      for (var i = 0; i < coords.length; i++) {
        final c = coords[i] as List;
        final o = pt((c[0] as num).toDouble(), (c[1] as num).toDouble());
        i == 0 ? p.moveTo(o.dx, o.dy) : p.lineTo(o.dx, o.dy);
      }
      return p;
    }

    // grid
    final grid = Paint()
      ..color = (dark ? Colors.white : Colors.black).withValues(alpha: 0.06)
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 40) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var y = 0.0; y < size.height; y += 40) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    // no-signal zones
    for (final f in ((d['noSignal'] as Map)['features'] as List)) {
      final ring = (((f as Map)['geometry'] as Map)['coordinates'] as List).first as List;
      final p = path(ring)..close();
      canvas.drawPath(p, Paint()..color = Colors.blueGrey.withValues(alpha: 0.25));
    }

    final route = d['route'] as List;
    Paint stroke(Color c, double width) => Paint()
      ..color = c
      ..strokeWidth = width
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (route.length > 1) {
      canvas.drawPath(path(route), stroke(Colors.white, 9));
      canvas.drawPath(path(route), stroke(StkColors.accent, 5));
    }
    final wk = walked;
    if (wk != null && wk.length > 1) canvas.drawPath(path(wk), stroke(StkColors.success, 6));
    for (final f in ((d['danger'] as Map)['features'] as List)) {
      canvas.drawPath(path(((f as Map)['geometry'] as Map)['coordinates'] as List), stroke(StkColors.emergency, 6));
    }

    // markers
    for (final m in (d['markers'] as List).cast<Map>()) {
      final o = pt((m['lon'] as num).toDouble(), (m['lat'] as num).toDouble());
      final type = m['type'] as String;
      canvas.drawCircle(o, 13, Paint()..color = Colors.white);
      canvas.drawCircle(o, 10.5, Paint()..color = _markerColors[type] ?? Colors.blueGrey);
      final tp = TextPainter(
        text: TextSpan(text: _markerGlyph[type] ?? '•', style: const TextStyle(fontSize: 11, color: Colors.white)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, o - Offset(tp.width / 2, tp.height / 2));
    }

    // checkpoints: small numbered circles
    for (final c in ((d['checkpoints'] as List?) ?? const []).cast<Map>()) {
      _checkpoint(canvas, pt((c['lon'] as num).toDouble(), (c['lat'] as num).toDouble()), (c['n'] as num).toInt(), c['signal'] != false);
    }

    // cursor from the elevation chart
    final cur = cursor;
    if (cur != null) {
      canvas.drawCircle(pt(cur.lon, cur.lat), 7, Paint()..color = StkColors.warning);
    }

    // GPS dot + accuracy circle
    final f = fix;
    if (f != null) {
      final o = pt(f.lon, f.lat);
      final metresPerDegLat = 111320.0;
      final accPx = (f.accuracy ?? 0) / metresPerDegLat * scale;
      if (accPx > 2) {
        canvas.drawCircle(o, accPx, Paint()..color = const Color(0xFF2563EB).withValues(alpha: 0.18));
      }
    }

    // other hikers, then "you" on top
    for (final p in people) {
      _person(canvas, pt(p.lon, p.lat), p.name, p.status);
    }
    if (f != null) _person(canvas, pt(f.lon, f.lat), meLabel, 'me');

    // north arrow
    final n = Offset(size.width - 26, 30);
    final arrow = Path()
      ..moveTo(n.dx, n.dy - 14)
      ..lineTo(n.dx + 8, n.dy + 8)
      ..lineTo(n.dx, n.dy + 3)
      ..lineTo(n.dx - 8, n.dy + 8)
      ..close();
    canvas.drawPath(arrow, Paint()..color = dark ? Colors.white : StkColors.dark);
    final tp = TextPainter(
      text: TextSpan(text: 'N', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: dark ? Colors.white : StkColors.dark)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(n.dx - tp.width / 2, n.dy + 10));

    // scale bar (1 km or 500 m)
    final pxPerM = scale / 111320.0;
    final barM = 1000 * pxPerM > size.width / 3 ? 500.0 : 1000.0;
    final barPx = barM * pxPerM;
    final y = size.height - 16;
    final bar = stroke(dark ? Colors.white : StkColors.dark, 3);
    canvas.drawLine(Offset(16, y), Offset(16 + barPx, y), bar);
    final lp = TextPainter(
      text: TextSpan(text: barM >= 1000 ? '1 km' : '500 m', style: TextStyle(fontSize: 11, color: dark ? Colors.white : StkColors.dark)),
      textDirection: TextDirection.ltr,
    )..layout();
    lp.paint(canvas, Offset(16, y - 16));
  }

  @override
  bool shouldRepaint(covariant _Map2DPainter old) =>
      old.data != data ||
      old.fix != fix ||
      old.walked != walked ||
      old.cursor != cursor ||
      old.dark != dark ||
      old.people != people ||
      old.meLabel != meLabel;
}

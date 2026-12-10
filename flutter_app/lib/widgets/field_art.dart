import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme.dart';

/// Flat illustrations drawn from the farm's own world: the sky over the field, the
/// tomato plant at each stage, and a tomato leaf. One style, the app's palette.

const _sun = Color(0xFFF2B632);
const _cloud = Color(0xFFFFFFFF);
const _cloudShade = Color(0xFFC9D8E3);
const _rain = Color(0xFF4F8BC9);
const _leafGreen = Color(0xFF4E9A45);
const _leafDark = Color(0xFF2E6B2F);
const _stem = Color(0xFF5E8A3A);
const _soil = Color(0xFF8A6A4A);
const _petal = Color(0xFFF4C430);
const _petalCentre = Color(0xFFDB8E14);
const _tomatoGreen = Color(0xFF7DB356);
const _tomatoRed = Color(0xFFD9452B);

/// Sky colour behind the weather illustration.
const kSkyTint = Color(0xFFDCEAF4);

enum Sky { clear, partly, cloudy, fog, rain, storm }

Sky skyFor(int? wmoCode) {
  final c = wmoCode;
  if (c == null) return Sky.partly;
  if (c == 0) return Sky.clear;
  if (c <= 2) return Sky.partly;
  if (c == 3) return Sky.cloudy;
  if (c == 45 || c == 48) return Sky.fog;
  if (c >= 95) return Sky.storm;
  return Sky.rain;
}

String skyLabel(Sky sky) => switch (sky) {
      Sky.clear => 'Sunny',
      Sky.partly => 'Partly cloudy',
      Sky.cloudy => 'Cloudy',
      Sky.fog => 'Foggy',
      Sky.rain => 'Rain',
      Sky.storm => 'Thunderstorms',
    };

class WeatherGlyph extends StatelessWidget {
  const WeatherGlyph(this.sky, {super.key, this.size = 56});
  final Sky sky;
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox.square(dimension: size, child: CustomPaint(painter: _WeatherPainter(sky)));
}

class _WeatherPainter extends CustomPainter {
  _WeatherPainter(this.sky);
  final Sky sky;

  void _sunAt(Canvas c, Offset centre, double r) {
    final ray = Paint()
      ..color = _sun
      ..strokeWidth = r * 0.28
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      c.drawLine(centre + Offset(math.cos(a), math.sin(a)) * r * 1.35, centre + Offset(math.cos(a), math.sin(a)) * r * 1.75, ray);
    }
    c.drawCircle(centre, r, Paint()..color = _sun);
  }

  void _cloudAt(Canvas c, Offset base, double w, {Color color = _cloud}) {
    final shade = Paint()..color = _cloudShade;
    final fill = Paint()..color = color;
    for (final (p, paint) in [(Offset(0, w * 0.04), shade), (Offset.zero, fill)]) {
      final o = base + p;
      c.drawCircle(o + Offset(-w * 0.22, 0), w * 0.2, paint);
      c.drawCircle(o + Offset(w * 0.02, -w * 0.12), w * 0.28, paint);
      c.drawCircle(o + Offset(w * 0.27, 0), w * 0.19, paint);
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(o.dx - w * 0.42, o.dy - w * 0.02, o.dx + w * 0.46, o.dy + w * 0.2), Radius.circular(w * 0.1)), paint);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    switch (sky) {
      case Sky.clear:
        _sunAt(canvas, Offset(s / 2, s / 2), s * 0.2);
      case Sky.partly:
        _sunAt(canvas, Offset(s * 0.38, s * 0.36), s * 0.16);
        _cloudAt(canvas, Offset(s * 0.56, s * 0.66), s * 0.62);
      case Sky.cloudy:
      case Sky.fog:
        _cloudAt(canvas, Offset(s * 0.5, s * 0.56), s * 0.82);
        if (sky == Sky.fog) {
          final p = Paint()
            ..color = _cloudShade
            ..strokeWidth = s * 0.05
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(Offset(s * 0.18, s * 0.86), Offset(s * 0.82, s * 0.86), p);
        }
      case Sky.rain:
      case Sky.storm:
        _cloudAt(canvas, Offset(s * 0.5, s * 0.42), s * 0.8);
        if (sky == Sky.storm) {
          final bolt = Path()
            ..moveTo(s * 0.52, s * 0.6)
            ..lineTo(s * 0.4, s * 0.8)
            ..lineTo(s * 0.5, s * 0.8)
            ..lineTo(s * 0.44, s * 0.97)
            ..lineTo(s * 0.62, s * 0.74)
            ..lineTo(s * 0.52, s * 0.74)
            ..close();
          canvas.drawPath(bolt, Paint()..color = _sun);
        } else {
          final drop = Paint()
            ..color = _rain
            ..strokeWidth = s * 0.06
            ..strokeCap = StrokeCap.round;
          for (final x in [0.32, 0.5, 0.68]) {
            canvas.drawLine(Offset(s * x, s * 0.7), Offset(s * (x - 0.05), s * 0.86), drop);
          }
        }
    }
  }

  @override
  bool shouldRepaint(_WeatherPainter old) => old.sky != sky;
}

/// The tomato plant at a growth stage (index into kTomatoStages).
class StageGlyph extends StatelessWidget {
  const StageGlyph(this.stage, {super.key, this.size = 40, this.dim = false});
  final int stage;
  final double size;
  final bool dim;
  @override
  Widget build(BuildContext context) => Opacity(
        opacity: dim ? 0.38 : 1,
        child: SizedBox.square(dimension: size, child: CustomPaint(painter: _StagePainter(stage))),
      );
}

class _StagePainter extends CustomPainter {
  _StagePainter(this.stage);
  final int stage;

  void _leaf(Canvas c, Offset at, double len, double angle, {Color color = _leafGreen}) {
    c.save();
    c.translate(at.dx, at.dy);
    c.rotate(angle);
    c.drawOval(Rect.fromLTWH(0, -len * 0.22, len, len * 0.44), Paint()..color = color);
    c.restore();
  }

  void _tomato(Canvas c, Offset centre, double r, Color body) {
    c.drawCircle(centre, r, Paint()..color = body);
    c.drawCircle(centre + Offset(-r * 0.35, -r * 0.3), r * 0.18, Paint()..color = Colors.white.withValues(alpha: 0.35));
    final calyx = Path();
    for (var i = 0; i < 5; i++) {
      final a = -math.pi / 2 + i * 2 * math.pi / 5;
      calyx
        ..moveTo(centre.dx, centre.dy - r * 0.78)
        ..lineTo(centre.dx + math.cos(a) * r * 0.55, centre.dy - r * 0.78 + math.sin(a) * r * 0.32 + r * 0.12);
    }
    c.drawPath(calyx, Paint()
      ..color = _leafDark
      ..strokeWidth = r * 0.16
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final stem = Paint()
      ..color = _stem
      ..strokeWidth = s * 0.07
      ..strokeCap = StrokeCap.round;
    switch (stage) {
      case 0: // seedling: a sprout in the soil
        canvas.drawArc(Rect.fromLTWH(s * 0.18, s * 0.78, s * 0.64, s * 0.3), math.pi, math.pi, true, Paint()..color = _soil);
        canvas.drawLine(Offset(s * 0.5, s * 0.82), Offset(s * 0.5, s * 0.45), stem);
        _leaf(canvas, Offset(s * 0.5, s * 0.48), s * 0.3, -2.6);
        _leaf(canvas, Offset(s * 0.5, s * 0.48), s * 0.3, -0.55);
      case 1: // growing: a leafy plant
        canvas.drawLine(Offset(s * 0.5, s * 0.95), Offset(s * 0.5, s * 0.12), stem);
        for (final (y, l) in [(0.7, 0.36), (0.48, 0.32), (0.26, 0.26)]) {
          _leaf(canvas, Offset(s * 0.5, s * y), s * l, -2.7);
          _leaf(canvas, Offset(s * 0.5, s * y), s * l, -0.45);
        }
      case 2: // flowering: a yellow tomato flower
        for (var i = 0; i < 5; i++) {
          final a = -math.pi / 2 + i * 2 * math.pi / 5;
          canvas.save();
          canvas.translate(s * 0.5, s * 0.5);
          canvas.rotate(a);
          canvas.drawOval(Rect.fromLTWH(s * 0.06, -s * 0.11, s * 0.36, s * 0.22), Paint()..color = _petal);
          canvas.restore();
        }
        canvas.drawCircle(Offset(s * 0.5, s * 0.5), s * 0.11, Paint()..color = _petalCentre);
      case 3: // fruiting: a green tomato
        _tomato(canvas, Offset(s * 0.5, s * 0.56), s * 0.34, _tomatoGreen);
      default: // harvest: a ripe tomato
        _tomato(canvas, Offset(s * 0.5, s * 0.56), s * 0.36, _tomatoRed);
    }
  }

  @override
  bool shouldRepaint(_StagePainter old) => old.stage != stage;
}

/// A single leaf with its midrib and veins, swaying very slowly from its stalk.
class LeafMotif extends StatefulWidget {
  const LeafMotif({super.key, required this.color, this.size = 200});
  final Color color;
  final double size;
  @override
  State<LeafMotif> createState() => _LeafMotifState();
}

class _LeafMotifState extends State<LeafMotif> with SingleTickerProviderStateMixin {
  late final AnimationController _sway = AnimationController(vsync: this, duration: const Duration(seconds: 6));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _sway.stop();
    } else if (!_sway.isAnimating) {
      _sway.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _sway.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _sway,
        builder: (context, child) => Transform.rotate(
          angle: 0.06 * (Curves.easeInOut.transform(_sway.value) - 0.5),
          alignment: Alignment.bottomRight, // the stalk end
          child: child,
        ),
        child: SizedBox.square(dimension: widget.size, child: CustomPaint(painter: _LeafPainter(widget.color))),
      );
}

class _LeafPainter extends CustomPainter {
  _LeafPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    // The blade runs from the stalk near the bottom right corner to a tip at the top left.
    final base = Offset(s * 0.86, s * 0.86);
    final tip = Offset(s * 0.06, s * 0.1);
    final length = (tip - base).distance;
    final width = length * 0.3;
    canvas.saveLayer(Offset.zero & size * 1.2, Paint());
    canvas.translate(base.dx, base.dy);
    canvas.rotate((tip - base).direction);
    final blade = Path()
      ..moveTo(0, 0)
      ..cubicTo(length * 0.22, -width, length * 0.72, -width * 0.86, length, 0)
      ..cubicTo(length * 0.72, width * 0.86, length * 0.22, width, 0, 0);
    canvas.drawPath(blade, Paint()..color = color);
    // Midrib and veins are cut out of the blade, so they show the panel colour behind.
    final cut = Paint()
      ..blendMode = BlendMode.dstOut
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset.zero, Offset(length * 0.94, 0), cut..strokeWidth = s * 0.018);
    cut.strokeWidth = s * 0.011;
    for (final t in [0.18, 0.34, 0.5, 0.66, 0.8]) {
      final reach = width * 0.78 * (1 - (t - 0.45).abs());
      for (final side in [-1.0, 1.0]) {
        canvas.drawLine(Offset(length * t, 0), Offset(length * t + reach * 0.7, side * reach), cut);
      }
    }
    // A short stalk beyond the base.
    canvas.drawLine(Offset.zero, Offset(-length * 0.12, 0), Paint()
      ..color = color
      ..strokeWidth = s * 0.03
      ..strokeCap = StrokeCap.round);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LeafPainter old) => old.color != color;
}

/// The part of the day the backdrop's sky shows.
enum DayPart { morning, day, evening, night }

DayPart dayPartFor(DateTime t) => switch (t.hour) {
      >= 5 && < 10 => DayPart.morning,
      >= 10 && < 17 => DayPart.day,
      >= 17 && < 20 => DayPart.evening,
      _ => DayPart.night,
    };

/// The sky over the field at this hour and in today's weather, rolling hills, and a row of
/// tomato plants on the near ridge. It is drawn upwards from its bottom edge, so give it more
/// height than it needs and let the screen's top edge crop the sky. The clouds drift.
class FieldBackdrop extends StatefulWidget {
  const FieldBackdrop({super.key, required this.part, this.sky = Sky.partly});
  final DayPart part;
  final Sky sky;
  @override
  State<FieldBackdrop> createState() => _FieldBackdropState();
}

class _FieldBackdropState extends State<FieldBackdrop> with SingleTickerProviderStateMixin {
  late final AnimationController _drift = AnimationController(vsync: this, duration: const Duration(seconds: 120), value: 0.3);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _drift.stop();
    } else if (!_drift.isAnimating) {
      _drift.repeat();
    }
  }

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(painter: _BackdropPainter(widget.part, widget.sky, _drift), size: Size.infinite),
      );
}

class _BackdropPainter extends CustomPainter {
  _BackdropPainter(this.part, this.sky, this.drift) : super(repaint: drift);
  final DayPart part;
  final Sky sky;
  final Animation<double> drift;

  bool get _overcast => sky == Sky.cloudy || sky == Sky.fog || sky == Sky.rain || sky == Sky.storm;
  bool get _night => part == DayPart.night;

  // (sky at the top, sky at the horizon) for each part of the day, or grey when overcast.
  (Color, Color) get _skyColours {
    if (_overcast) return _night ? (const Color(0xFFC3CAD6), const Color(0xFFDDE1E6)) : (const Color(0xFFD3DCE3), const Color(0xFFE9EDEC));
    return switch (part) {
      DayPart.morning => (const Color(0xFFD5E6F2), const Color(0xFFFBE7CF)),
      DayPart.day => (const Color(0xFFC9E1F2), const Color(0xFFEAF3F1)),
      DayPart.evening => (const Color(0xFFDCD6EA), const Color(0xFFF8D3B4)),
      DayPart.night => (const Color(0xFFB9C3DD), const Color(0xFFDCE1EC)),
    };
  }

  // A gentle wave along the width: the crest of a hill [y] above the bottom edge.
  double _crest(double x, double w, double b, double y, double amp, double waves, double phase) =>
      b - y + amp * math.sin(x / w * math.pi * 2 * waves + phase);

  Path _hill(double w, double b, double y, double amp, double waves, double phase) {
    final path = Path()..moveTo(0, b);
    for (var x = 0.0; x <= w + 4; x += 4) {
      path.lineTo(x, _crest(x, w, b, y, amp, waves, phase));
    }
    return path
      ..lineTo(w, b)
      ..close();
  }

  void _cloud(Canvas c, Offset at, double width, Color color) {
    final p = Paint()..color = color;
    final h = width * 0.28;
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(at.dx, at.dy - h, width, h), Radius.circular(h / 2)), p);
    c.drawCircle(Offset(at.dx + width * 0.34, at.dy - h * 0.95), h * 0.62, p);
    c.drawCircle(Offset(at.dx + width * 0.6, at.dy - h * 1.05), h * 0.8, p);
  }

  void _plant(Canvas c, Offset base, double h, int seed) {
    final stem = Paint()
      ..color = _stem
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    c.drawLine(base, base.translate(0, -h), stem);
    final leaf = Paint()..color = seed.isEven ? _leafGreen : _leafDark;
    for (var i = 0; i < 3; i++) {
      final y = base.dy - h * (0.3 + i * 0.25);
      final side = (i + seed).isEven ? 1.0 : -1.0;
      c.save();
      c.translate(base.dx + side * h * 0.17, y);
      c.rotate(side * -0.5);
      c.drawOval(Rect.fromCenter(center: Offset.zero, width: h * 0.42, height: h * 0.2), leaf);
      c.restore();
    }
    c.drawOval(Rect.fromCenter(center: base.translate(0, -h), width: h * 0.34, height: h * 0.22), leaf);
    if (seed % 3 != 1) c.drawCircle(base.translate(-h * 0.14, -h * 0.42), h * 0.11, Paint()..color = _tomatoRed);
    if (seed % 3 == 0) c.drawCircle(base.translate(h * 0.16, -h * 0.62), h * 0.09, Paint()..color = _tomatoGreen);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final b = size.height;
    final t = drift.value;
    final (top, horizon) = _skyColours;
    canvas.clipRect(Offset.zero & size);

    // Sky: the top colour high up, blending to the horizon colour just above the hills.
    final skyRect = Offset.zero & size;
    double stop(double fromBottom) => ((b - fromBottom) / b).clamp(0.0, 1.0);
    canvas.drawRect(
      skyRect,
      Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [top, top, horizon], stops: [0, stop(300), stop(110)]).createShader(skyRect),
    );

    // Stars and the moon, or the sun with a soft glow, low over the far hills so they stay
    // clear of the header. Hidden when overcast.
    if (_night && !_overcast) {
      final rnd = math.Random(7);
      final star = Paint()..color = Colors.white.withValues(alpha: 0.9);
      for (var i = 0; i < 26; i++) {
        canvas.drawCircle(Offset(rnd.nextDouble() * w, b - 120 - rnd.nextDouble() * 260), 0.8 + rnd.nextDouble() * 1.1, star);
      }
      final moon = Offset(w * 0.64, b - 122);
      canvas.drawCircle(moon, 30, Paint()..color = Colors.white.withValues(alpha: 0.3));
      canvas.saveLayer(Rect.fromCircle(center: moon, radius: 20), Paint());
      canvas.drawCircle(moon, 17, Paint()..color = const Color(0xFFFFF4D6));
      canvas.drawCircle(moon.translate(8, -6), 15, Paint()..blendMode = BlendMode.dstOut);
      canvas.restore();
    } else if (!_overcast) {
      final (centre, colour) = switch (part) {
        DayPart.morning => (Offset(w * 0.2, b - 112), const Color(0xFFF7C35A)),
        DayPart.evening => (Offset(w * 0.8, b - 104), const Color(0xFFEE8E3C)),
        _ => (Offset(w * 0.64, b - 120), _sun),
      };
      canvas.drawCircle(centre, 46, Paint()..color = colour.withValues(alpha: 0.12));
      canvas.drawCircle(centre, 32, Paint()..color = colour.withValues(alpha: 0.2));
      canvas.drawCircle(centre, 21, Paint()..color = colour);
    }

    // Clouds drift right and wrap around; more and greyer when overcast, with rain below.
    final clouds = _overcast ? 5 : (sky == Sky.clear ? 2 : 3);
    final cloudColour = _overcast ? const Color(0xFFF4F6F7) : Colors.white.withValues(alpha: _night ? 0.45 : 0.9);
    for (var i = 0; i < clouds; i++) {
      final width = 54.0 + (i * 23) % 40;
      final span = w + width * 2;
      final x = ((i / clouds + t * (0.6 + i * 0.15)) % 1.0) * span - width;
      final y = b - 150 - (i * 37) % 90;
      _cloud(canvas, Offset(x, y), width, cloudColour);
      if (sky == Sky.rain || sky == Sky.storm) {
        final drop = Paint()
          ..color = _rain.withValues(alpha: 0.35)
          ..strokeWidth = 1.4
          ..strokeCap = StrokeCap.round;
        final fall = (t * 2400) % 14;
        for (var k = 0; k < 4; k++) {
          final dx = x + width * (0.2 + k * 0.2);
          for (var r = 0; r < 3; r++) {
            final dy = y + 6 + fall + r * 14;
            if (dy < b - 104) canvas.drawLine(Offset(dx - r * 2, dy), Offset(dx - r * 2 - 2, dy + 6), drop);
          }
        }
      }
    }

    // Far hills, then the near field with rows of crops, then the ground the panel stands on.
    final dim = _night || _overcast;
    canvas.drawPath(_hill(w, b, 104, 10, 1.3, 0.6), Paint()..color = dim ? const Color(0xFFB9C9C4) : const Color(0xFFC3DCC6));
    canvas.drawPath(_hill(w, b, 82, 7, 0.8, 2.2), Paint()..color = dim ? const Color(0xFFA9C2A6) : const Color(0xFFB4D6A9));
    final row = Paint()..color = dim ? const Color(0xFF93AF8F) : const Color(0xFF97C48B);
    for (var r = 0; r < 3; r++) {
      for (var x = 4.0 + r * 5; x < w; x += 11) {
        canvas.drawCircle(Offset(x, _crest(x, w, b, 82, 7, 0.8, 2.2) + 7 + r * 7), 1.7, row);
      }
    }
    canvas.drawPath(_hill(w, b, 52, 4, 1.1, 4.0), Paint()..color = AgriColors.background); // the ground is the page itself
    for (var i = 0, x = 20.0; x < w - 10; i++, x += 36) {
      _plant(canvas, Offset(x, _crest(x, w, b, 52, 4, 1.1, 4.0) + 2), 20 + (i * 5) % 6.0, i);
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter old) => old.part != part || old.sky != sky;
}

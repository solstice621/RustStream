import 'dart:math' as math;
import 'package:flutter/material.dart';

const streamCanvas = Color(0xff101117);
const streamPanel = Color(0xff1b1d27);
const streamBorder = Color(0xff30323e);
const streamMuted = Color(0xffb4b6c8);
const streamAccent = Color(0xffff764e);

class StreamMark extends StatelessWidget {
  const StreamMark({super.key, this.size = 30});
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: const _MarkPainter());
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 32);
    final paint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xffffb157), Color(0xffff593c), Color(0xfffb386e)],
      ).createShader(const Rect.fromLTWH(0, 0, 32, 32));
    final path = Path()
      ..moveTo(8, 2)
      ..quadraticBezierTo(10, 0.6, 13, 2.3)
      ..lineTo(29, 12.6)
      ..quadraticBezierTo(33, 16, 29, 19.4)
      ..lineTo(13, 29.7)
      ..quadraticBezierTo(9, 32, 7, 28.8)
      ..lineTo(5, 25.6)
      ..lineTo(19, 16)
      ..lineTo(5, 6.4)
      ..close()
      ..moveTo(1, 11)
      ..quadraticBezierTo(1, 9, 3, 10.3)
      ..lineTo(11, 15)
      ..quadraticBezierTo(12.8, 16, 11, 17)
      ..lineTo(3, 21.7)
      ..quadraticBezierTo(1, 23, 1, 21)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => false;
}

/// A fixed landscape behind the room details. Keep the sun circular on resize.
class StreamHorizon extends CustomPainter {
  const StreamHorizon();
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final bounds = Offset.zero & size;
    final random = math.Random(43);
    final p = Paint();
    void fill(Rect rect, Gradient gradient) {
      p.shader = gradient.createShader(rect);
      canvas.drawRect(rect, p);
      p.shader = null;
    }

    fill(
        bounds,
        const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xff242451),
              Color(0xff705187),
              Color(0xffff7b68),
              Color(0xffffbe76),
              Color(0xff38265a)
            ],
            stops: [
              0,
              .31,
              .53,
              .69,
              1
            ]));
    final sun = Offset(.748 * w, .442 * h);
    final radius = math.min(h * .198, w * .084);
    fill(
        Rect.fromCircle(center: sun, radius: radius * 3.8),
        const RadialGradient(
            colors: [Color(0xffffc760), Color(0x77ff7745), Color(0x00ff7755)]));
    for (var i = 0; i < 86; i++) {
      canvas.drawCircle(
          Offset(w * random.nextDouble(), h * .39 * random.nextDouble()),
          .25 + random.nextDouble() * .65,
          p..color = const Color(0x99ffe6d8));
    }
    final disc = Rect.fromCircle(center: sun, radius: radius);
    canvas.drawCircle(
        sun,
        radius,
        p
          ..shader = const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xfffffade), Color(0xffffd289)])
              .createShader(disc));
    p.shader = null;
    for (var i = 0; i < 28; i++) {
      final x = w * random.nextDouble(),
          y = h * (.23 + random.nextDouble() * .32);
      final len = w * (.024 + random.nextDouble() * .14);
      canvas.drawPath(
          Path()
            ..moveTo(x, y)
            ..lineTo(x + len * .63, y - 1.6)
            ..lineTo(x + len, y - .5)
            ..lineTo(x + len * .36, y + 1)
            ..close(),
          p..color = const Color(0x45ffb5a7));
    }
    // Overlapping ridges on the far side of the lake.
    void ridge(List<double> levels, int color, double bottom,
        {bool trees = false}) {
      final path = Path()..moveTo(0, bottom * h);
      for (var i = 0; i <= 320; i++) {
        final t = i / 320 * (levels.length - 1);
        final j = math.min(t.floor(), levels.length - 2);
        final x = w * i / 320;
        final y = h * (levels[j] + (levels[j + 1] - levels[j]) * (t - j)) +
            math.sin(i * .27) * 1.4 +
            random.nextDouble() * 2;
        path.lineTo(x, y);
        if (trees && random.nextBool()) {
          final height = (h * .045 + random.nextDouble() * h * .19) *
              math
                  .pow((x / w - .77).abs() * 4.1, 2)
                  .clamp(.04, x < w * .6 ? .55 : 1.15);
          for (var k = 1; k <= 5; k++) {
            final half = height * (.026 + k * .019);
            final base = y - height * (1 - k * .20);
            canvas.drawPath(
                Path()
                  ..moveTo(x - half, base)
                  ..lineTo(x, base - height * .33)
                  ..lineTo(x + half, base)
                  ..close(),
                p..color = Color(color));
          }
        }
      }
      path
        ..lineTo(w, h * bottom)
        ..close();
      canvas.drawPath(path, p..color = Color(color));
    }

    ridge([.4, .5, .37, .46, .44, .5, .39, .51, .47, .572, .51, .415, .33],
        0xffa85571, .72);
    ridge([.38, .48, .49, .33, .5, .54, .445, .575, .54, .623, .56, .51, .415],
        0xff70436a, .72);
    ridge([.4, .4, .36, .32, .38, .43, .54, .60, .63, .668, .64, .54, .48],
        0xff402e56, .72);
    final lake = Rect.fromLTRB(0, h * .69, w, h);
    fill(
        lake,
        const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xffed7966), Color(0xff975172), Color(0xff272349)]));
    for (var i = 0; i < 175; i++) {
      final d = random.nextDouble();
      final x = sun.dx +
          (random.nextDouble() - .5) *
              (i % 3 == 0 ? w * .63 : radius * (.45 + d * 1.7));
      final y = h * (.69 + .3 * d);
      canvas.drawRect(
          Rect.fromCenter(
              center: Offset(x, y),
              width: random.nextDouble() * 24 + 1,
              height: random.nextDouble() * 1.6),
          p..color = Color(i % 3 == 0 ? 0x60493169 : 0x87ffcc88));
    }
    ridge([
      .52,
      .5,
      .56,
      .6,
      .53,
      .61,
      .67,
      .735,
      .78,
      .96,
      .89,
      .72,
      .67
    ], 0xff2b2346, 1, trees: true);
    ridge([
      .5,
      .45,
      .48,
      .59,
      .63,
      .59,
      .74,
      .81,
      .87,
      1.02,
      .95,
      .87,
      .72
    ], 0xff16172e, 1, trees: true);
    // Signal mast, lit beacon and the two radiating arcs.
    final anchor = Offset(w * .562, h * .72);
    canvas.save();
    canvas.translate(anchor.dx, anchor.dy);
    canvas.scale(h / 250);
    p
      ..color = const Color(0xff211d38)
      ..strokeWidth = 2;
    for (final side in [-1, 1]) {
      canvas.drawLine(Offset(10.0 * side, 10), const Offset(0, -71), p);
      for (var j = 0; j < 5; j++) {
        canvas.drawLine(
            Offset((10.0 - j * 1.6) * side, 4.0 - j * 13),
            Offset(-(8.4 - j * 1.6) * side, -9.0 - j * 13),
            p..strokeWidth = 1.2);
      }
      for (final r in [11.0, 18.0]) {
        canvas.drawArc(
            Rect.fromCircle(center: const Offset(0, -72), radius: r),
            (side < 0 ? math.pi : 0) - .79,
            1.58,
            false,
            p
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6
              ..color = const Color(0xffffc381));
      }
      p
        ..style = PaintingStyle.fill
        ..color = const Color(0xff211d38)
        ..strokeWidth = 2;
    }
    canvas.drawCircle(
        const Offset(0, -72), 7, p..color = const Color(0x99ff825b));
    canvas.drawCircle(
        const Offset(0, -72), 3.4, p..color = const Color(0xffffdf9c));
    canvas.restore();
    final narrow = w < 570;
    fill(
        bounds,
        LinearGradient(colors: const [
          Color(0xff201e36),
          Color(0xf21e1c34),
          Color(0x001e1c34)
        ], stops: [
          0,
          narrow ? .46 : .30,
          narrow ? 1.0 : .61
        ]));
  }

  @override
  bool shouldRepaint(StreamHorizon oldDelegate) => false;
}

import 'package:flutter/material.dart';
import 'theme.dart';

/// Logo Lanfa: lentera yang menyala. Sama dengan assets/logo/lanfa-logo.svg.
class LanfaLogo extends StatelessWidget {
  final double size;
  final bool incognito;
  const LanfaLogo({super.key, this.size = 56, this.incognito = false});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _LogoPainter(incognito));
}

class _LogoPainter extends CustomPainter {
  final bool incognito;
  _LogoPainter(this.incognito);

  Paint _stroke(double w, Color c) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..color = c;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 512);
    const cream = LanfaColors.cream;

    final rr = RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 512, 512), const Radius.circular(120));
    canvas.drawRRect(rr, Paint()..color = incognito ? LanfaColors.inkDeep : LanfaColors.ink);

    // Cahaya lembut di sekitar lentera
    canvas.save();
    canvas.clipRRect(rr);
    final haloRect = Rect.fromCircle(center: const Offset(256, 284), radius: 250);
    canvas.drawCircle(
      const Offset(256, 284),
      250,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x6BFF9A3D), Color(0x1FFF7A2F), Color(0x00FF7A2F)],
          stops: [0, .55, 1],
        ).createShader(haloRect),
    );
    canvas.restore();

    // Gantungan
    canvas.drawCircle(const Offset(256, 92), 22, _stroke(12, cream));
    canvas.drawLine(const Offset(256, 114), const Offset(256, 146), _stroke(12, cream));
    // Tutup atas
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(182, 144, 148, 38), const Radius.circular(17)),
      Paint()..color = cream,
    );

    // Badan kaca yang menyala
    final body = Path()
      ..moveTo(200, 190)
      ..lineTo(312, 190)
      ..cubicTo(346, 242, 346, 316, 312, 372)
      ..lineTo(200, 372)
      ..cubicTo(166, 316, 166, 242, 200, 190)
      ..close();
    canvas.drawPath(
      body,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFFFFD27A), Color(0xFFFF9A3D), Color(0xFF8E2F3F)],
          stops: [0, .45, 1],
        ).createShader(Rect.fromCircle(center: const Offset(256, 290), radius: 120)),
    );
    canvas.drawPath(body, _stroke(14, cream));

    // Rusuk kaca
    final ribs = Path()
      ..moveTo(226, 194)
      ..cubicTo(208, 250, 208, 312, 226, 368)
      ..moveTo(286, 194)
      ..cubicTo(304, 250, 304, 312, 286, 368);
    canvas.drawPath(ribs, _stroke(7, cream.withValues(alpha: .38)));

    // Nyala api
    final flame = Path()
      ..moveTo(256, 238)
      ..cubicTo(284, 270, 288, 308, 256, 338)
      ..cubicTo(224, 308, 228, 270, 256, 238)
      ..close();
    canvas.drawPath(
      flame,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFF8E6), Color(0xFFFFD27A)],
        ).createShader(const Rect.fromLTWH(224, 238, 64, 100)),
    );

    // Alas + rumbai
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(188, 378, 136, 32), const Radius.circular(15)),
      Paint()..color = cream,
    );
    canvas.drawLine(const Offset(256, 414), const Offset(256, 440), _stroke(10, cream));
    final tassel = Path()
      ..moveTo(256, 436)
      ..cubicTo(270, 446, 270, 462, 256, 474)
      ..cubicTo(242, 462, 242, 446, 256, 436)
      ..close();
    canvas.drawPath(tassel, Paint()..color = LanfaColors.coral);
  }

  @override
  bool shouldRepaint(_LogoPainter o) => o.incognito != incognito;
}

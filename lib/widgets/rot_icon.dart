import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class RotIcon extends StatelessWidget {
  const RotIcon({
    super.key,
    required this.orientation,
    required this.icon,
    this.onPressed,
    this.size = 30,
    this.animate = true,
    this.duration = const Duration(milliseconds: 160),
    this.curve = Curves.easeOut,
    this.color = Colors.white,
  });

  final DeviceOrientation orientation;
  final IconData icon;
  final VoidCallback? onPressed;
  final double size;

  final bool animate;
  final Duration duration;
  final Curve curve;

  final Color color;

  int _quarterTurns(DeviceOrientation o) {
    switch (o) {
      case DeviceOrientation.landscapeLeft:
        return 1;
      case DeviceOrientation.portraitDown:
        return 2;
      case DeviceOrientation.landscapeRight:
        return 3;
      case DeviceOrientation.portraitUp:
        return 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _quarterTurns(orientation);

    final btn = IconButton(
      onPressed: onPressed,
      icon: Icon(icon, size: size, color: color),
    );

    if (!animate) {
      return RotatedBox(quarterTurns: q, child: btn);
    }

    return AnimatedRotation(
      turns: q / 4,
      duration: duration,
      curve: curve,
      child: btn,
    );
  }
}

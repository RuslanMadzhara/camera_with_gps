import 'package:flutter/material.dart';

class ZoomPresets extends StatelessWidget {
  const ZoomPresets({
    super.key,
    required this.current,
    required this.min,
    required this.max,
    required this.onSelect,
  });

  final double current;
  final double min;
  final double max;
  final ValueChanged<double> onSelect;

  static const List<double> _presets = [0.5, 1.0, 2.0];

  @override
  Widget build(BuildContext context) {
    final visible = _presets.where((p) => p >= min && p <= max).toList();
    if (visible.length < 2) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: visible.map((p) {
          final isActive = (current - p).abs() < 0.05;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: GestureDetector(
              onTap: () => onSelect(p),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: isActive ? 44 : 36,
                height: isActive ? 44 : 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isActive ? Colors.white : Colors.white24,
                ),
                alignment: Alignment.center,
                child: Text(
                  _label(p, isActive),
                  style: TextStyle(
                    color: isActive ? Colors.black : Colors.white,
                    fontSize: isActive ? 13 : 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  String _label(double preset, bool isActive) {
    if (isActive) {
      final v = current;
      if (v == v.roundToDouble()) return '${v.toStringAsFixed(0)}x';
      return '${v.toStringAsFixed(1)}x';
    }
    if (preset == preset.roundToDouble()) return '${preset.toStringAsFixed(0)}';
    return preset.toStringAsFixed(1);
  }
}

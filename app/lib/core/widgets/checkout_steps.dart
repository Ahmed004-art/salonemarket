import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_theme.dart';

/// Compact Cart → Checkout → Payment progress indicator so customers always
/// know where they are in the purchase flow.
class CheckoutSteps extends StatelessWidget {
  const CheckoutSteps(
      {super.key, required this.current, this.completed = false});

  /// 0 = Cart, 1 = Checkout, 2 = Payment.
  final int current;

  /// When true every step is shown as done (payment confirmed).
  final bool completed;

  static const _labels = ['Cart', 'Checkout', 'Payment'];

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var i = 0; i < _labels.length; i++) {
      final done = completed || i < current;
      final active = !completed && i == current;
      children.add(
          _StepDot(index: i, label: _labels[i], done: done, active: active));
      if (i < _labels.length - 1) {
        children.add(
          Expanded(
            child: Container(
              height: 2,
              margin: const EdgeInsets.only(bottom: 18, left: 6, right: 6),
              decoration: BoxDecoration(
                color: (completed || i < current)
                    ? SaloneColors.primary
                    : SaloneColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        );
      }
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 2, 28, 8),
      child: Row(children: children),
    );
  }
}

class _StepDot extends StatelessWidget {
  const _StepDot({
    required this.index,
    required this.label,
    required this.done,
    required this.active,
  });

  final int index;
  final String label;
  final bool done;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final highlighted = done || active;
    return Semantics(
      label: '$label step${done ? ', completed' : (active ? ', current' : '')}',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: highlighted ? SaloneColors.primary : SaloneColors.surface,
              shape: BoxShape.circle,
              border: Border.all(
                color: highlighted ? SaloneColors.primary : SaloneColors.border,
                width: 1.5,
              ),
            ),
            alignment: Alignment.center,
            child: done
                ? const Icon(Icons.check_rounded, size: 15, color: Colors.white)
                : Text(
                    '${index + 1}',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: active ? Colors.white : SaloneColors.textSecondary,
                    ),
                  ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            textScaler: TextScaler.linear(
              MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.15),
            ),
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
              color: highlighted
                  ? SaloneColors.primary
                  : SaloneColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

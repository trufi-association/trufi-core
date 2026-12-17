import 'package:flutter/material.dart';

import '../../l10n/transport_list_localizations.dart';

/// Same green as the live dot of `LiveBusBadge` in `trufi_core_routing_ui`.
const Color liveBusGreen = Color(0xFF22C55E);

const double _minTapTargetHeight = 48;

/// Dark green on the solid chip: white on `liveBusGreen` is only ~2.3:1.
const Color _onSelectedGreen = Color(0xFF052E16);

/// Green "Live" chip beside the route count: it follows the live buses
/// switch, not whether any route has buses right now.
///
/// Without [onTap] it is a plain label. With [onTap] it is a button whose
/// [selected] state fills the chip solid green.
class LiveChip extends StatelessWidget {
  const LiveChip({super.key, this.selected = false, this.onTap});

  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textColor = selected
        ? _onSelectedGreen
        : Color.lerp(liveBusGreen, theme.colorScheme.onSurface, 0.35);

    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: selected
            ? liveBusGreen
            : Color.alphaBlend(
                liveBusGreen.withValues(alpha: 0.16),
                theme.colorScheme.surface,
              ),
        border: Border.all(color: liveBusGreen),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LiveDot(color: selected ? _onSelectedGreen : liveBusGreen),
          const SizedBox(width: 6),
          Text(
            TransportListLocalizations.of(context).liveChip,
            style: theme.textTheme.labelMedium?.copyWith(
              color: textColor,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return pill;

    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _minTapTargetHeight),
          child: Center(widthFactor: 1, heightFactor: 1, child: pill),
        ),
      ),
    );
  }
}

/// Solid dot shared by the chip, the card badge and the menu entry; green
/// unless a [color] is given.
class LiveDot extends StatelessWidget {
  const LiveDot({super.key, this.color = liveBusGreen});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

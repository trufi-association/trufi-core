import 'package:flutter/material.dart';

import '../../l10n/transport_list_localizations.dart';

/// Same green as the live dot of `LiveBusBadge` in `trufi_core_routing_ui`.
const Color liveBusGreen = Color(0xFF22C55E);

/// Green "Live" chip beside the route count: it follows the live buses
/// switch, not whether any route has buses right now.
class LiveChip extends StatelessWidget {
  const LiveChip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textColor = Color.lerp(
      liveBusGreen,
      theme.colorScheme.onSurface,
      0.35,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          liveBusGreen.withValues(alpha: 0.16),
          theme.colorScheme.surface,
        ),
        border: Border.all(color: liveBusGreen),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const LiveDot(),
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
  }
}

/// Solid green dot shared by the chip, the card badge and the menu entry.
class LiveDot extends StatelessWidget {
  const LiveDot({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: const BoxDecoration(
        color: liveBusGreen,
        shape: BoxShape.circle,
      ),
    );
  }
}

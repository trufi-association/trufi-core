import 'package:flutter/material.dart';

import '../../l10n/transport_list_localizations.dart';
import 'live_chip.dart';

/// Small green "live" pill on a route card whose route has buses reporting.
class LiveRouteBadge extends StatelessWidget {
  const LiveRouteBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          liveBusGreen.withValues(alpha: 0.16),
          colorScheme.surface,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const LiveDot(),
          const SizedBox(width: 4),
          Text(
            TransportListLocalizations.of(context).liveBadge,
            style: theme.textTheme.labelSmall?.copyWith(
              color: Color.lerp(liveBusGreen, colorScheme.onSurface, 0.35),
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;
import 'package:trufi_core_utils/trufi_core_utils.dart';

import 'l10n/settings_localizations.dart';
import 'overlay/privacy_consent/privacy_consent_manager.dart';

/// Settings screen module
class SettingsTrufiScreen extends TrufiScreen {
  @override
  String get id => 'settings';

  @override
  String get path => '/settings';

  @override
  Widget Function(BuildContext context) get builder =>
      (_) => const _SettingsScreenWidget();

  @override
  List<LocalizationsDelegate> get localizationsDelegates => [
    SettingsLocalizations.delegate,
    MapsLocalizations.delegate,
  ];

  @override
  ScreenMenuItem? get menuItem =>
      const ScreenMenuItem(icon: Icons.settings, order: 300);

  @override
  bool get hasOwnAppBar => true;

  @override
  String getLocalizedTitle(BuildContext context) {
    return SettingsLocalizations.of(context).settingsTitle;
  }
}

/// Settings screen widget with header and content
class _SettingsScreenWidget extends StatelessWidget {
  const _SettingsScreenWidget();

  /// Try to open the drawer from the nearest ancestor Scaffold
  void _tryOpenDrawer(BuildContext context) {
    HapticFeedback.lightImpact();
    final scaffold = Scaffold.maybeOf(context);
    if (scaffold?.hasDrawer ?? false) {
      scaffold!.openDrawer();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settingsL10n = SettingsLocalizations.of(context);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      color: colorScheme.surface,
      child: SafeArea(
        child: Column(
          children: [
            // Modern header
            _SettingsHeader(
              title: settingsL10n.settingsTitle,
              onMenuPressed: () => _tryOpenDrawer(context),
            ),
            // Content
            const Expanded(child: _SettingsContent()),
          ],
        ),
      ),
    );
  }
}

/// Modern header for settings screen
class _SettingsHeader extends StatelessWidget {
  final String title;
  final VoidCallback onMenuPressed;

  const _SettingsHeader({required this.title, required this.onMenuPressed});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: [
          // Menu button
          Material(
            color: colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              onTap: onMenuPressed,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                child: Icon(
                  Icons.menu_rounded,
                  color: colorScheme.onSurfaceVariant,
                  size: 24,
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          // Title
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const double _sectionSpacing = 24;

/// Settings content with staggered animations
class _SettingsContent extends StatefulWidget {
  const _SettingsContent();

  @override
  State<_SettingsContent> createState() => _SettingsContentState();
}

class _SettingsContentState extends State<_SettingsContent>
    with SingleTickerProviderStateMixin {
  late AnimationController _staggerController;

  @override
  void initState() {
    super.initState();
    _staggerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _staggerController.forward();
    });
  }

  @override
  void dispose() {
    _staggerController.dispose();
    super.dispose();
  }

  Widget _buildAnimatedItem({
    required int index,
    required Widget child,
    int totalItems = 6,
  }) {
    final startTime = (index / totalItems).clamp(0.0, 0.6);
    final endTime = ((index / totalItems) + 0.4).clamp(0.0, 1.0);

    final animation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _staggerController,
        curve: Interval(startTime, endTime, curve: Curves.easeOutCubic),
      ),
    );

    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, 20 * (1 - animation.value)),
          child: Opacity(opacity: animation.value, child: child),
        );
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    // The routing and map cards only offer a choice between engines: with a
    // single engine registered (trufi-sanaa: one offline planner, one
    // offline map) they would show one pre-selected tile and nothing to do,
    // so they are left out together with their spacer (trufi-sanaa#23).
    final hasRoutingChoice = routing.RoutingEngineManager.watch(
      context,
    ).hasMultipleEngines;
    final hasMapChoice = MapEngineManager.watch(context).hasMultipleEngines;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Language settings section
          _buildAnimatedItem(index: 0, child: const _LanguageSettingsSection()),

          const SizedBox(height: _sectionSpacing),

          // Theme settings section
          _buildAnimatedItem(index: 1, child: const _ThemeSettingsSection()),

          const SizedBox(height: _sectionSpacing),

          // Routing settings section (before maps)
          if (hasRoutingChoice) ...[
            _buildAnimatedItem(
              index: 2,
              child: const _RoutingSettingsSection(),
            ),

            const SizedBox(height: _sectionSpacing),
          ],

          // Map settings section
          if (hasMapChoice) ...[
            _buildAnimatedItem(index: 3, child: const _MapSettingsSection()),

            const SizedBox(height: _sectionSpacing),
          ],

          // Privacy settings section
          _buildAnimatedItem(index: 4, child: const _PrivacySettingsSection()),
        ],
      ),
    );
  }
}

/// Language options as a vertical list of option cards
class _LanguageSettingsSection extends StatelessWidget {
  const _LanguageSettingsSection();

  @override
  Widget build(BuildContext context) {
    final settingsL10n = SettingsLocalizations.of(context);
    final localeManager = LocaleManager.watch(context);

    return _SettingsSection(
      title: settingsL10n.settingsLanguage,
      subtitle: settingsL10n.settingsSelectLanguage,
      options: [
        for (final locale in localeManager.supportedLocales)
          _OptionCard(
            title: localeManager.displayName(locale.languageCode),
            description: locale.languageCode.toUpperCase(),
            isSelected:
                localeManager.currentLocale.languageCode == locale.languageCode,
            onTap: () {
              HapticFeedback.selectionClick();
              localeManager.setLocaleByCode(locale.languageCode);
            },
          ),
      ],
    );
  }
}

/// Theme options as a vertical list of option cards
class _ThemeSettingsSection extends StatelessWidget {
  const _ThemeSettingsSection();

  @override
  Widget build(BuildContext context) {
    final settingsL10n = SettingsLocalizations.of(context);
    final themeManager = ThemeManager.watch(context);

    _OptionCard themeOption(
      IconData icon,
      String label,
      bool isSelected,
      ThemeMode mode,
    ) {
      return _OptionCard(
        icon: icon,
        title: label,
        isSelected: isSelected,
        onTap: () {
          HapticFeedback.selectionClick();
          themeManager.setThemeMode(mode);
        },
      );
    }

    return _SettingsSection(
      title: settingsL10n.settingsTheme,
      subtitle: settingsL10n.settingsSelectTheme,
      options: [
        themeOption(
          Icons.light_mode_rounded,
          settingsL10n.settingsThemeLight,
          themeManager.isLight,
          ThemeMode.light,
        ),
        themeOption(
          Icons.dark_mode_rounded,
          settingsL10n.settingsThemeDark,
          themeManager.isDark,
          ThemeMode.dark,
        ),
        themeOption(
          Icons.auto_mode_rounded,
          settingsL10n.settingsThemeSystem,
          themeManager.isSystem,
          ThemeMode.system,
        ),
      ],
    );
  }
}

/// Map engine options, filtered by the online/offline toggle
class _MapSettingsSection extends StatefulWidget {
  const _MapSettingsSection();

  @override
  State<_MapSettingsSection> createState() => _MapSettingsSectionState();
}

class _MapSettingsSectionState extends State<_MapSettingsSection> {
  bool _showOnline = true;

  @override
  void initState() {
    super.initState();
    // Set initial filter based on current engine
    final mapEngineManager = MapEngineManager.maybeRead(context);
    if (mapEngineManager != null && mapEngineManager.engines.isNotEmpty) {
      final currentEngine = mapEngineManager.currentEngine;
      _showOnline = !currentEngine.runtimeType.toString().contains('Offline');
    }
  }

  @override
  Widget build(BuildContext context) {
    final settingsL10n = SettingsLocalizations.of(context);
    final mapEngineManager = MapEngineManager.watch(context);

    // Filter engines based on online/offline selection
    final offlineEngines = mapEngineManager.engines
        .asMap()
        .entries
        .where((e) => e.value.runtimeType.toString().contains('Offline'))
        .toList();
    final onlineEngines = mapEngineManager.engines
        .asMap()
        .entries
        .where((e) => !e.value.runtimeType.toString().contains('Offline'))
        .toList();

    final showToggle = offlineEngines.isNotEmpty && onlineEngines.isNotEmpty;
    final filteredEngines = _showOnline ? onlineEngines : offlineEngines;

    return _SettingsSection(
      title: settingsL10n.settingsMap,
      subtitle: settingsL10n.settingsSelectMapType,
      // Online/Offline toggle (only if both types exist)
      toggle: showToggle
          ? MapOnlineOfflineToggle(
              showOnline: _showOnline,
              onToggle: (value) {
                setState(() {
                  _showOnline = value;
                });
              },
            )
          : null,
      options: [
        for (final entry in filteredEngines)
          _OptionCard(
            title: entry.value.localizedName(context),
            description: entry.value.localizedDescription(context),
            isSelected: entry.key == mapEngineManager.currentIndex,
            onTap: () {
              HapticFeedback.selectionClick();
              mapEngineManager.setEngineByIndex(entry.key);
            },
          ),
      ],
    );
  }
}

/// Routing engine options
class _RoutingSettingsSection extends StatelessWidget {
  const _RoutingSettingsSection();

  @override
  Widget build(BuildContext context) {
    final settingsL10n = SettingsLocalizations.of(context);
    final routingEngineManager = routing.RoutingEngineManager.watch(context);

    return _SettingsSection(
      title: settingsL10n.settingsRouting,
      subtitle: settingsL10n.settingsSelectRoutingEngine,
      options: [
        for (final entry in routingEngineManager.engines.asMap().entries)
          _routingOption(
            context,
            engine: entry.value,
            isSelected: entry.key == routingEngineManager.currentIndex,
            onTap: () {
              HapticFeedback.selectionClick();
              routingEngineManager.setEngineByIndex(entry.key);
            },
          ),
      ],
    );
  }

  _OptionCard _routingOption(
    BuildContext context, {
    required routing.IRoutingProvider engine,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final settingsL10n = SettingsLocalizations.of(context);
    final isOffline = !engine.requiresInternet;

    return _OptionCard(
      icon: isOffline ? Icons.offline_bolt_rounded : Icons.cloud_rounded,
      title: engine.localizedName(context),
      description: engine.localizedDescription(context),
      // The connectivity requirement is what users actually
      // choose on, so it gets its own line instead of being
      // buried in the description (#921).
      badge: isOffline
          ? settingsL10n.settingsWorksOffline
          : settingsL10n.settingsNeedsInternet,
      badgeIcon: isOffline ? Icons.wifi_off_rounded : Icons.public_rounded,
      isSelected: isSelected,
      onTap: onTap,
    );
  }
}

/// Privacy option with a switch
class _PrivacySettingsSection extends StatelessWidget {
  const _PrivacySettingsSection();

  @override
  Widget build(BuildContext context) {
    final settingsL10n = SettingsLocalizations.of(context);
    final privacyConsentManager = PrivacyConsentManager.maybeWatch(context);

    // If no PrivacyConsentManager is registered, don't show this section
    if (privacyConsentManager == null) {
      return const SizedBox.shrink();
    }

    void onToggle(bool value) {
      HapticFeedback.selectionClick();
      if (value) {
        privacyConsentManager.showConsentOverlay();
      } else {
        privacyConsentManager.declineConsent();
      }
    }

    final isEnabled = privacyConsentManager.isAccepted;

    return _SettingsSection(
      title: settingsL10n.settingsPrivacy,
      subtitle: settingsL10n.settingsPrivacySubtitle,
      options: [
        _OptionCard(
          icon: Icons.analytics_rounded,
          title: settingsL10n.settingsPrivacyShareData,
          description: settingsL10n.settingsPrivacyShareDataDescription,
          descriptionMaxLines: null,
          isSelected: isEnabled,
          onTap: () => onToggle(!isEnabled),
          trailing: Switch.adaptive(value: isEnabled, onChanged: onToggle),
        ),
      ],
    );
  }
}

/// Plain section: title and subtitle in the primary color, then its options
class _SettingsSection extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget? toggle;
  final List<Widget> options;

  const _SettingsSection({
    required this.title,
    required this.subtitle,
    required this.options,
    this.toggle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
            color: colorScheme.primary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.primary,
          ),
        ),
        const SizedBox(height: 12),
        if (toggle != null) ...[toggle!, const SizedBox(height: 12)],
        for (int i = 0; i < options.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          options[i],
        ],
      ],
    );
  }
}

/// The one card every option uses: optional icon, texts, and a selection
/// indicator (or a custom [trailing] widget such as a switch). The icon is
/// left out where it would repeat identically for every option of a section.
///
/// For screen readers the card is a single button. With a [trailing] switch it
/// reports the switch state and the switch itself is hidden from them, so a
/// toggle is announced once; otherwise it is one choice of a radio-like group.
class _OptionCard extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String? description;
  final bool isSelected;
  final VoidCallback onTap;
  final Widget? trailing;

  /// Lines shown for [description] before it fades out; null for no limit.
  final int? descriptionMaxLines;

  /// Optional one-line qualifier under the description (e.g. whether the
  /// option needs a connection).
  final String? badge;
  final IconData? badgeIcon;

  const _OptionCard({
    required this.title,
    required this.isSelected,
    required this.onTap,
    this.icon,
    this.description,
    this.trailing,
    this.descriptionMaxLines = 3,
    this.badge,
    this.badgeIcon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final hasSwitch = trailing != null;

    return Semantics(
      button: true,
      selected: isSelected,
      inMutuallyExclusiveGroup: !hasSwitch,
      toggled: hasSwitch ? isSelected : null,
      child: Material(
        color: isSelected
            ? colorScheme.primary.withValues(alpha: 0.12)
            : colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isSelected
                    ? colorScheme.primary
                    : colorScheme.outlineVariant,
                width: 1.5,
              ),
            ),
            child: Row(
              children: [
                if (icon != null) ...[
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: isSelected
                          ? colorScheme.primary.withValues(alpha: 0.15)
                          : colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      icon,
                      color: isSelected
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      if (description != null)
                        Text(
                          description!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                          maxLines: descriptionMaxLines,
                          overflow: TextOverflow.fade,
                        ),
                      if (badge != null) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(
                              badgeIcon ?? Icons.info_outline_rounded,
                              size: 14,
                              color: isSelected
                                  ? colorScheme.primary
                                  : colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                badge!,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: isSelected
                                      ? colorScheme.primary
                                      : colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ExcludeSemantics(
                  child:
                      trailing ?? _SelectionIndicator(isSelected: isSelected),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Circular check shown at the right of a selected option
class _SelectionIndicator extends StatelessWidget {
  final bool isSelected;

  const _SelectionIndicator({required this.isSelected});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: isSelected ? colorScheme.primary : Colors.transparent,
        shape: BoxShape.circle,
        border: Border.all(
          color: isSelected ? colorScheme.primary : colorScheme.outlineVariant,
          width: 2,
        ),
      ),
      child: isSelected
          ? Icon(Icons.check_rounded, size: 16, color: colorScheme.onPrimary)
          : null,
    );
  }
}

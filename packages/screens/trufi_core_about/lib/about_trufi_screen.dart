import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';
import 'package:url_launcher/url_launcher.dart';

import 'l10n/about_localizations.dart';

/// Opt-in support section of the About screen: a "Send feedback" button, the
/// contact email and the social links. Enabling it also retitles the screen
/// to "Support".
class AboutSupportConfig {
  /// Feedback form URL; the app passes the same one as its
  /// `FeedbackConfig.feedbackUrl`.
  final String feedbackUrl;
  final List<SocialMediaLink> socialMediaLinks;

  const AboutSupportConfig({
    required this.feedbackUrl,
    this.socialMediaLinks = const [],
  });
}

/// About screen configuration
class AboutScreenConfig {
  final String appName;
  final String cityName;
  final String countryName;
  final String emailContact;
  final String? logoAssetPath;
  final Widget? logoWidget;
  final String? websiteUrl;
  final String? twitterUrl;
  final String? facebookUrl;

  /// Custom sections to display between the Hero card and the Licenses button.
  /// When null, the default sections are shown (mission, volunteer, open source, contact).
  /// Pass an explicit list to control exactly which sections appear.
  final List<Widget>? sections;

  /// When set, adds the support section above the Licenses button, replaces
  /// the default Contact section and retitles the screen to "Support".
  /// When null, the screen is unchanged. When set, every [AboutSectionCard]
  /// and [AboutLinkTile] on the screen, custom [sections] included, renders in
  /// the flat Settings style instead of its coloured one.
  final AboutSupportConfig? support;

  const AboutScreenConfig({
    required this.appName,
    required this.cityName,
    required this.countryName,
    required this.emailContact,
    this.logoAssetPath,
    this.logoWidget,
    this.websiteUrl,
    this.twitterUrl,
    this.facebookUrl,
    this.sections,
    this.support,
  });
}

/// About screen module that implements TrufiScreen
class AboutTrufiScreen extends TrufiScreen {
  final AboutScreenConfig config;

  AboutTrufiScreen({required this.config});

  @override
  String get id => 'about';

  @override
  String get path => '/about';

  @override
  Widget Function(BuildContext context) get builder =>
      (context) => _AboutContent(config: config);

  @override
  List<LocalizationsDelegate> get localizationsDelegates => [
    AboutLocalizations.delegate,
  ];

  @override
  ScreenMenuItem? get menuItem => ScreenMenuItem(
    // The screen reads as "Support" with the opt-in, so it gets a help icon.
    icon: config.support == null ? Icons.info_outline : Icons.help_outline,
    order: 900,
    showDividerBefore: true,
  );

  @override
  bool get hasOwnAppBar => true;

  @override
  String getLocalizedTitle(BuildContext context) {
    return _screenTitle(context, config);
  }
}

String _screenTitle(BuildContext context, AboutScreenConfig config) {
  final localization = AboutLocalizations.of(context);
  return config.support == null
      ? localization.menuAbout
      : localization.menuSupport;
}

/// About screen widget with modern design
class _AboutContent extends StatelessWidget {
  final AboutScreenConfig config;

  const _AboutContent({required this.config});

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
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      color: colorScheme.surface,
      child: SafeArea(
        child: Column(
          children: [
            // Modern header
            _AboutHeader(
              title: _screenTitle(context, config),
              onMenuPressed: () => _tryOpenDrawer(context),
            ),
            // Content
            Expanded(child: _AboutScrollContent(config: config)),
          ],
        ),
      ),
    );
  }
}

/// Modern header for about screen
class _AboutHeader extends StatelessWidget {
  final String title;
  final VoidCallback onMenuPressed;

  const _AboutHeader({required this.title, required this.onMenuPressed});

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

/// Scrollable content with staggered animations
class _AboutScrollContent extends StatefulWidget {
  final AboutScreenConfig config;

  const _AboutScrollContent({required this.config});

  @override
  State<_AboutScrollContent> createState() => _AboutScrollContentState();
}

class _AboutScrollContentState extends State<_AboutScrollContent>
    with SingleTickerProviderStateMixin {
  late AnimationController _staggerController;

  @override
  void initState() {
    super.initState();
    _staggerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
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
    required int totalItems,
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

  /// Build the default sections when no custom sections are provided
  List<Widget> _buildDefaultSections(BuildContext context) {
    final localization = AboutLocalizations.of(context);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final config = widget.config;

    return [
      // Mission section
      AboutSectionCard(
        icon: Icons.favorite_rounded,
        iconColor: Colors.red,
        title: localization.aboutCollapseTitle,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              localization.aboutCollapseContent,
              style: theme.textTheme.bodyMedium?.copyWith(
                height: 1.6,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: config.support == null
                    ? colorScheme.primaryContainer.withValues(alpha: 0.3)
                    : colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.handshake_rounded,
                    color: colorScheme.primary,
                    size: 22,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      localization.aboutCollapseContentFoot,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),

      // Get involved section
      AboutSectionCard(
        icon: Icons.people_rounded,
        iconColor: Colors.blue,
        title: localization.volunteerTrufi,
        child: Column(
          children: [
            AboutLinkTile(
              icon: Icons.language_rounded,
              iconColor: Colors.teal,
              title: localization.trufiWebsite,
              onTap: () => _openUrl(
                'https://www.trufi-association.org/?utm_source=${config.cityName}-${config.countryName}&utm_medium=${localization.localeName}&utm_campaign=in-app-referral&utm_content=trufi-association-website',
              ),
            ),
            const SizedBox(height: 10),
            AboutLinkTile(
              icon: Icons.volunteer_activism_rounded,
              iconColor: Colors.pink,
              title: localization.volunteerTrufi,
              onTap: () => _openUrl(
                'https://www.trufi-association.org/volunteering/?utm_source=${config.cityName}-${config.countryName}&utm_medium=${localization.localeName}&utm_campaign=in-app-referral&utm_content=volunteer-for-trufi',
              ),
            ),
          ],
        ),
      ),

      // Open source section
      AboutSectionCard(
        icon: Icons.code_rounded,
        iconColor: Colors.green,
        title: localization.aboutOpenSourceTitle,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              localization.aboutOpenSource,
              style: theme.textTheme.bodyMedium?.copyWith(
                height: 1.6,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 14),
            AboutLinkTile(
              icon: Icons.open_in_new_rounded,
              iconColor: Colors.deepPurple,
              title: 'GitHub',
              subtitle: 'trufi-association/trufi-core',
              onTap: () => _openUrl(
                'https://github.com/trufi-association/trufi-core',
              ),
            ),
          ],
        ),
      ),

      // Contact section (the support card carries the email instead)
      if (config.support == null)
      AboutSectionCard(
        icon: Icons.mail_rounded,
        iconColor: Colors.orange,
        title: localization.aboutContact,
        child: AboutLinkTile(
          icon: Icons.email_rounded,
          iconColor: Colors.indigo,
          title: config.emailContact,
          subtitle: localization.aboutSendFeedback,
          onTap: () => _openUrl(
            'mailto:${config.emailContact}?subject=${config.appName} Feedback',
          ),
        ),
      ),
    ];
  }

  Widget _buildSupportSection(
    BuildContext context,
    AboutSupportConfig support,
  ) {
    final localization = AboutLocalizations.of(context);
    final config = widget.config;

    return AboutSectionCard(
      icon: Icons.support_agent_rounded,
      iconColor: Colors.orange,
      title: localization.aboutSupportTitle,
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => _openFeedback(support.feedbackUrl),
              icon: const Icon(Icons.open_in_new_rounded, size: 20),
              label: Text(localization.aboutSupportSendFeedback),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          AboutLinkTile(
            icon: Icons.email_rounded,
            iconColor: Colors.indigo,
            title: config.emailContact,
            onTap: () => _openUrl(
              'mailto:${config.emailContact}?subject=${config.appName} Feedback',
            ),
          ),
          if (support.socialMediaLinks.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                for (final link in support.socialMediaLinks)
                  IconButton(
                    icon: link.icon,
                    tooltip: link.label ?? link.url,
                    onPressed: () => launchUrl(Uri.parse(link.url)),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final localization = AboutLocalizations.of(context);
    final support = widget.config.support;
    final sectionWidgets = [
      ...(widget.config.sections ?? _buildDefaultSections(context)),
      if (support != null) _buildSupportSection(context, support),
    ];
    final totalItems = sectionWidgets.length + 2; // hero + sections + licenses

    final scroll = SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        children: [
          // Hero card (always first)
          _buildAnimatedItem(
            index: 0,
            totalItems: totalItems,
            child: _AboutHeroCard(config: widget.config),
          ),
          const SizedBox(height: 20),

          // Configurable sections
          for (int i = 0; i < sectionWidgets.length; i++) ...[
            _buildAnimatedItem(
              index: i + 1,
              totalItems: totalItems,
              child: sectionWidgets[i],
            ),
            SizedBox(
              height: i < sectionWidgets.length - 1
                  ? (support == null ? 16 : 24)
                  : 24,
            ),
          ],

          // Licenses button (always last)
          _buildAnimatedItem(
            index: sectionWidgets.length + 1,
            totalItems: totalItems,
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () {
                  HapticFeedback.lightImpact();
                  showLicensePage(
                    context: context,
                    applicationName: widget.config.appName,
                    applicationLegalese:
                        '${widget.config.cityName}, ${widget.config.countryName}',
                  );
                },
                icon: const Icon(Icons.description_outlined, size: 20),
                label: Text(localization.aboutLicenses),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    // With the support opt-in the sections are flat, like the Settings screen;
    // without it the screen keeps its coloured sections.
    return support == null ? scroll : _FlatAboutStyle(child: scroll);
  }
}

/// Marks a subtree whose [AboutSectionCard]s and [AboutLinkTile]s render flat:
/// section title in the primary colour, uniform neutral cards, no per-section
/// colours. Only the opt-in support layout sets it.
class _FlatAboutStyle extends InheritedWidget {
  const _FlatAboutStyle({required super.child});

  static bool isFlat(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FlatAboutStyle>() != null;

  @override
  bool updateShouldNotify(_FlatAboutStyle oldWidget) => false;
}

/// Hero card with app logo and info
class _AboutHeroCard extends StatelessWidget {
  final AboutScreenConfig config;

  const _AboutHeroCard({required this.config});

  @override
  Widget build(BuildContext context) {
    final localization = AboutLocalizations.of(context);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colorScheme.primaryContainer,
            colorScheme.primaryContainer.withValues(alpha: 0.7),
          ],
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: colorScheme.primary.withValues(alpha: 0.15),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        children: [
          // App icon with decorative background
          Container(
            constraints: const BoxConstraints(maxHeight: 88),
            decoration: BoxDecoration(
              color: colorScheme.onPrimaryContainer.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(22),
            ),
            child: config.logoWidget != null
                ? config.logoWidget!
                : config.logoAssetPath != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: Image.asset(
                          config.logoAssetPath!,
                          fit: BoxFit.cover,
                        ),
                      )
                    : Icon(
                        Icons.directions_bus_rounded,
                        size: 44,
                        color: colorScheme.onPrimaryContainer,
                      ),
          ),
          const SizedBox(height: 20),
          // App name
          Text(
            config.appName,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onPrimaryContainer,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          // Tagline
          Text(
            localization.tagline('${config.cityName}, ${config.countryName}'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onPrimaryContainer.withValues(alpha: 0.8),
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          // Version badge
          FutureBuilder(
            future: PackageInfoPlatform.version(),
            builder: (context, snapshot) {
              if (!snapshot.hasData) return const SizedBox.shrink();
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.onPrimaryContainer.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  localization.version(snapshot.data ?? ''),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Open the feedback form like the Feedback screen's own button does.
Future<void> _openFeedback(String feedbackUrl) {
  HapticFeedback.lightImpact();
  return launchUrl(
    Uri.parse(feedbackUrl),
    mode: LaunchMode.externalApplication,
  );
}

/// Launch a URL externally with haptic feedback
Future<void> _openUrl(String url) async {
  HapticFeedback.lightImpact();
  final uri = Uri.parse(url);
  if (await canLaunchUrl(uri)) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// Section card with colored header — reusable building block for About sections.
///
/// With the support opt-in the card renders flat (a title in the primary
/// colour, no box) and [icon] and [iconColor] are not used.
class AboutSectionCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final Widget child;

  const AboutSectionCard({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (_FlatAboutStyle.isFlat(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.primary,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: child),
        ],
      );
    }

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header with colored background
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.1),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(17),
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: iconColor.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, size: 22, color: iconColor),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Content
          Padding(padding: const EdgeInsets.all(16), child: child),
        ],
      ),
    );
  }
}

/// Reusable link tile widget with modern styling — building block for About sections
class AboutLinkTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  const AboutLinkTile({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final flat = _FlatAboutStyle.isFlat(context);

    return Material(
      color: flat
          ? colorScheme.surfaceContainerLow
          : iconColor.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(flat ? 14 : 12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(flat ? 14 : 12),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: flat
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colorScheme.outlineVariant),
                )
              : null,
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: flat
                      ? colorScheme.surfaceContainerHighest
                      : iconColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  icon,
                  size: 20,
                  color: flat ? colorScheme.onSurfaceVariant : iconColor,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

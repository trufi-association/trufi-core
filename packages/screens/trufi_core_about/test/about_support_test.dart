import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_about/trufi_core_about.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';

const _email = 'contact@example.org';
const _feedbackUrl = 'https://example.org/feedback';
const _socialUrl = 'https://social.example.org/trufi';
const _socialLabel = 'Social';

const _support = AboutSupportConfig(
  feedbackUrl: _feedbackUrl,
  socialMediaLinks: [
    SocialMediaLink(
      url: _socialUrl,
      icon: Icon(Icons.public),
      label: _socialLabel,
    ),
  ],
);

AboutScreenConfig _config({AboutSupportConfig? support}) => AboutScreenConfig(
  appName: 'Test App',
  cityName: 'City',
  countryName: 'Country',
  emailContact: _email,
  support: support,
);

/// Urls received by the mocked url_launcher 'launch' call.
final _launched = <String>[];

Future<void> _pump(
  WidgetTester tester, {
  required Locale locale,
  AboutSupportConfig? support,
}) async {
  tester.view.physicalSize = const Size(800, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final screen = AboutTrufiScreen(config: _config(support: support));
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: AboutLocalizations.supportedLocales,
      localizationsDelegates: AboutLocalizations.localizationsDelegates,
      home: Scaffold(body: Builder(builder: screen.builder)),
    ),
  );
  await tester.pumpAndSettle();
}

final _sectionColors = [
  Colors.red,
  Colors.blue,
  Colors.teal,
  Colors.pink,
  Colors.green,
  Colors.deepPurple,
  Colors.orange,
  Colors.indigo,
];

/// Icons painted in one of the per-section accent colours.
Finder get _accentIcons => find.byWidgetPredicate(
  (w) => w is Icon && _sectionColors.contains(w.color),
);

/// Boxes tinted with a per-section accent colour.
Finder get _accentBoxes => find.byWidgetPredicate((w) {
  if (w is! Container) return false;
  final decoration = w.decoration;
  if (decoration is! BoxDecoration) return false;
  final color = decoration.color;
  return color != null &&
      _sectionColors.any(
        (c) => color.toARGB32() == c.withValues(alpha: color.a).toARGB32(),
      );
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    _launched.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/url_launcher'),
          (call) async {
            if (call.method == 'launch') {
              _launched.add((call.arguments as Map)['url'] as String);
            }
            return true;
          },
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/url_launcher'),
          null,
        );
  });

  group('without support', () {
    test('uses the info icon in the drawer', () {
      expect(
        AboutTrufiScreen(config: _config()).menuItem!.icon,
        Icons.info_outline,
      );
    });

    testWidgets('keeps the coloured sections', (tester) async {
      await _pump(tester, locale: const Locale('en'));

      expect(_accentIcons, findsWidgets);
      expect(_accentBoxes, findsWidgets);
    });

    testWidgets('titles the screen "About us"', (tester) async {
      await _pump(tester, locale: const Locale('en'));

      expect(find.text('About us'), findsOneWidget);
      expect(find.text('Support'), findsNothing);
    });

    testWidgets('has no send feedback button', (tester) async {
      await _pump(tester, locale: const Locale('en'));

      expect(find.text('Send feedback'), findsNothing);
    });

    testWidgets('keeps the default Contact section', (tester) async {
      await _pump(tester, locale: const Locale('en'));

      expect(find.text('Contact'), findsOneWidget);
      expect(find.text(_email), findsOneWidget);
    });

    testWidgets('shows no social icons', (tester) async {
      await _pump(tester, locale: const Locale('en'));

      expect(find.byTooltip(_socialLabel), findsNothing);
    });

    testWidgets('exposes "About us" as the menu title', (tester) async {
      late String title;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AboutLocalizations.localizationsDelegates,
          supportedLocales: AboutLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              title = AboutTrufiScreen(
                config: _config(),
              ).getLocalizedTitle(context);
              return const SizedBox();
            },
          ),
        ),
      );

      expect(title, 'About us');
    });
  });

  group('with support', () {
    test('uses the help icon in the drawer', () {
      expect(
        AboutTrufiScreen(config: _config(support: _support)).menuItem!.icon,
        Icons.help_outline,
      );
    });

    testWidgets('sections are flat: no per-section colours', (tester) async {
      await _pump(tester, locale: const Locale('en'), support: _support);

      expect(_accentIcons, findsNothing);
      expect(_accentBoxes, findsNothing);
    });

    testWidgets('section titles use the primary colour', (tester) async {
      await _pump(tester, locale: const Locale('en'), support: _support);

      final primary = Theme.of(
        tester.element(find.byType(Scaffold)),
      ).colorScheme.primary;
      final title = tester.widget<Text>(find.text('Open Source'));
      expect(title.style?.color, primary);
    });

    testWidgets('titles the screen "Soporte"', (tester) async {
      await _pump(tester, locale: const Locale('es'), support: _support);

      expect(find.text('Soporte'), findsOneWidget);
      expect(find.text('Sobre nosotros'), findsNothing);
    });

    testWidgets('exposes "Soporte" as the menu title', (tester) async {
      late String title;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: AboutLocalizations.localizationsDelegates,
          supportedLocales: AboutLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              title = AboutTrufiScreen(
                config: _config(support: _support),
              ).getLocalizedTitle(context);
              return const SizedBox();
            },
          ),
        ),
      );

      expect(title, 'Soporte');
    });

    testWidgets('shows the send feedback button', (tester) async {
      await _pump(tester, locale: const Locale('es'), support: _support);

      expect(find.text('Enviar comentarios'), findsOneWidget);
    });

    testWidgets('shows the email once, not also in a Contact section', (
      tester,
    ) async {
      await _pump(tester, locale: const Locale('es'), support: _support);

      expect(find.text(_email), findsOneWidget);
      expect(find.text('Contacto'), findsNothing);
    });

    testWidgets('shows a social icon per link', (tester) async {
      await _pump(tester, locale: const Locale('es'), support: _support);

      expect(find.byTooltip(_socialLabel), findsOneWidget);
    });

    testWidgets('tapping send feedback launches the feedback url', (
      tester,
    ) async {
      await _pump(tester, locale: const Locale('es'), support: _support);

      await tester.tap(find.text('Enviar comentarios'));
      await tester.pumpAndSettle();

      expect(_launched, [_feedbackUrl]);
    });

    testWidgets('tapping a social icon launches its url', (tester) async {
      await _pump(tester, locale: const Locale('es'), support: _support);

      await tester.tap(find.byTooltip(_socialLabel));
      await tester.pumpAndSettle();

      expect(_launched, [_socialUrl]);
    });

    testWidgets('tapping the email launches a mailto', (tester) async {
      await _pump(tester, locale: const Locale('es'), support: _support);

      await tester.tap(find.text(_email));
      await tester.pumpAndSettle();

      expect(_launched.single, startsWith('mailto:$_email'));
    });
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_settings/trufi_core_settings.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';

/// trufi-sanaa#23: the "Route search" and "Map" sections only offer a choice
/// between engines. An app with a single engine of either kind gets no card
/// (and no stray spacer) instead of one pre-selected tile.

class _FakeProvider extends IRoutingProvider {
  _FakeProvider(this.id);

  @override
  final String id;
  @override
  String get name => 'Engine $id';
  @override
  String get description => 'Fake engine $id';
  @override
  bool get supportsTransitRoutes => false;
  @override
  bool get requiresInternet => true;

  @override
  Future<Plan> fetchPlan({
    required RoutingLocation from,
    required RoutingLocation to,
    int numItineraries = 5,
    String? locale,
    required DateTime dateTime,
    bool arriveBy = false,
  }) async => Plan(itineraries: []);

  @override
  Future<List<TransitRoute>> fetchTransitRoutes() async => [];

  @override
  Future<TransitRoute?> fetchTransitRouteById(String id) async => null;
}

class _FakeMapEngine extends ITrufiMapEngine {
  _FakeMapEngine(this.id);

  @override
  final String id;
  @override
  String get name => 'Map $id';
  @override
  String get description => 'Fake map $id';

  @override
  Widget buildMap({
    TrufiMapController? controller,
    required TrufiCameraPosition initialCamera,
    TrufiCameraPosition? camera,
    ValueChanged<TrufiCameraPosition>? onCameraChanged,
    void Function(LatLng)? onMapClick,
    void Function(LatLng)? onMapLongClick,
    List<TrufiLayer> layers = const [],
    List<WidgetMarker> widgetMarkers = const [],
  }) => const SizedBox.expand();
}

Future<void> _pumpSettings(
  WidgetTester tester, {
  required int routingEngines,
  required int mapEngines,
  Locale locale = const Locale('en'),
  ThemeManager? themeManager,
  LocaleManager? localeManager,
  RoutingEngineManager? routingManager,
  MapEngineManager? mapManager,
  PrivacyConsentManager? privacyManager,
}) async {
  // Tall enough for every option to be on screen and tappable.
  tester.view.physicalSize = const Size(800, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final screen = SettingsTrufiScreen();
  await tester.pumpWidget(
    MultiProvider(
      // A fresh key per pump: a second pump in the same test would otherwise
      // reuse the provider elements, and `create` would not run again.
      key: UniqueKey(),
      providers: [
        ChangeNotifierProvider<LocaleManager>.value(
          value:
              localeManager ?? LocaleManager(defaultLocale: const Locale('en')),
        ),
        ChangeNotifierProvider<ThemeManager>.value(
          value: themeManager ?? ThemeManager(),
        ),
        ChangeNotifierProvider<MapEngineManager>.value(
          value:
              mapManager ??
              MapEngineManager(
                engines: [
                  for (var i = 0; i < mapEngines; i++) _FakeMapEngine('$i'),
                ],
                defaultCenter: const LatLng(15.3470, 44.2050),
              ),
        ),
        ChangeNotifierProvider<RoutingEngineManager>.value(
          value:
              routingManager ??
              RoutingEngineManager(
                engines: [
                  for (var i = 0; i < routingEngines; i++) _FakeProvider('$i'),
                ],
              ),
        ),
        // Keeps the privacy section on screen: it is what follows the
        // optional sections, so the gap to it is where a stray spacer shows.
        ChangeNotifierProvider<PrivacyConsentManager>.value(
          value: privacyManager ?? PrivacyConsentManager(),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: [
          ...SettingsLocalizations.localizationsDelegates,
          MapsLocalizations.delegate,
        ],
        supportedLocales: SettingsLocalizations.supportedLocales,
        locale: locale,
        home: Scaffold(body: Builder(builder: screen.builder)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The settings sections share a private widget type; find them by name.
Finder get _cards => find.byWidgetPredicate(
  (w) => w.runtimeType.toString() == '_SettingsSection',
);

Finder _card(String title) =>
    find.ancestor(of: find.text(title), matching: _cards);

/// Every option, whatever the section, is one private card type.
Finder get _optionCards =>
    find.byWidgetPredicate((w) => w.runtimeType.toString() == '_OptionCard');

Finder _option(String label) =>
    find.ancestor(of: find.text(label), matching: _optionCards);

Finder _check(Finder option) =>
    find.descendant(of: option, matching: find.byIcon(Icons.check_rounded));

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('engine cards (trufi-sanaa#23)', () {
    testWidgets('one routing engine and one map engine: no "Route search" '
        'and no "Map" card', (tester) async {
      await _pumpSettings(tester, routingEngines: 1, mapEngines: 1);

      expect(_card('Language'), findsOneWidget);
      expect(_card('Theme'), findsOneWidget);
      expect(_card('Route search'), findsNothing);
      expect(_card('Map'), findsNothing);
      expect(find.text('Engine 0'), findsNothing);
      expect(find.text('Map 0'), findsNothing);
      expect(_card('Privacy'), findsOneWidget);
      expect(_cards, findsNWidgets(3));
    });

    testWidgets('the hidden cards leave no gap: Theme → Privacy is the '
        'regular 24 px', (tester) async {
      await _pumpSettings(tester, routingEngines: 1, mapEngines: 1);

      final themeBottom = tester.getBottomLeft(_card('Theme')).dy;
      final privacyTop = tester.getTopLeft(_card('Privacy')).dy;
      expect(privacyTop - themeBottom, 24);
    });

    testWidgets('several engines of each kind: both cards, every engine '
        'listed', (tester) async {
      await _pumpSettings(tester, routingEngines: 2, mapEngines: 2);

      expect(_card('Route search'), findsOneWidget);
      expect(find.text('Engine 0'), findsOneWidget);
      expect(find.text('Engine 1'), findsOneWidget);
      expect(_card('Map'), findsOneWidget);
      expect(find.text('Map 0'), findsOneWidget);
      expect(find.text('Map 1'), findsOneWidget);
      expect(_cards, findsNWidgets(5));
    });

    testWidgets('the two cards decide independently', (tester) async {
      await _pumpSettings(tester, routingEngines: 2, mapEngines: 1);
      expect(_card('Route search'), findsOneWidget);
      expect(_card('Map'), findsNothing);

      await _pumpSettings(tester, routingEngines: 1, mapEngines: 2);
      expect(_card('Route search'), findsNothing);
      expect(_card('Map'), findsOneWidget);
    });
  });
  group('settings screen (trufi-app#87)', () {
    testWidgets('title_is_Ajustes_in_spanish', (tester) async {
      await _pumpSettings(
        tester,
        routingEngines: 1,
        mapEngines: 1,
        locale: const Locale('es'),
      );

      expect(find.text('Ajustes'), findsOneWidget);
      expect(find.text('Configuración'), findsNothing);
    });

    testWidgets('title_is_Settings_in_english', (tester) async {
      await _pumpSettings(tester, routingEngines: 1, mapEngines: 1);

      expect(find.text('Settings'), findsOneWidget);
    });

    testWidgets('theme_options_are_equal_cards_stacked_vertically', (
      tester,
    ) async {
      await _pumpSettings(tester, routingEngines: 1, mapEngines: 1);

      final light = _option('Light Mode');
      final dark = _option('Dark Mode');
      final system = _option('System Default');
      expect(light, findsOneWidget);
      expect(dark, findsOneWidget);
      expect(system, findsOneWidget);
      final width = tester.getSize(light).width;
      expect(tester.getSize(dark).width, width);
      expect(tester.getSize(system).width, width);
      expect(
        tester.getTopLeft(dark).dy,
        greaterThan(tester.getBottomLeft(light).dy),
      );
      expect(
        tester.getTopLeft(system).dy,
        greaterThan(tester.getBottomLeft(dark).dy),
      );
    });

    testWidgets('language_and_map_cards_have_no_repeated_leading_icon', (
      tester,
    ) async {
      final localeManager = LocaleManager(defaultLocale: const Locale('en'));
      await _pumpSettings(
        tester,
        routingEngines: 2,
        mapEngines: 2,
        localeManager: localeManager,
      );

      Finder icons(Finder section, IconData icon) =>
          find.descendant(of: section, matching: find.byIcon(icon));

      expect(icons(_card('Language'), Icons.language_rounded), findsNothing);
      expect(icons(_card('Map'), Icons.layers_rounded), findsNothing);
      // An unselected option carries no icon of any kind.
      for (final label in ['Map 1', localeManager.displayName('es')]) {
        expect(
          find.descendant(of: _option(label), matching: find.byType(Icon)),
          findsNothing,
          reason: label,
        );
      }
      // The options of both sections still render, just without the icon.
      expect(find.text('Map 0'), findsOneWidget);
      expect(find.text('Map 1'), findsOneWidget);
      // Icons that differ per option stay.
      expect(icons(_card('Theme'), Icons.light_mode_rounded), findsOneWidget);
      expect(icons(_card('Theme'), Icons.dark_mode_rounded), findsOneWidget);
      expect(icons(_card('Theme'), Icons.auto_mode_rounded), findsOneWidget);
      expect(icons(_card('Route search'), Icons.cloud_rounded), findsWidgets);
    });

    final themeOptions = {
      'Light Mode': (tapped: ThemeMode.light, initial: ThemeMode.dark),
      'Dark Mode': (tapped: ThemeMode.dark, initial: ThemeMode.light),
      'System Default': (tapped: ThemeMode.system, initial: ThemeMode.light),
    };
    for (final entry in themeOptions.entries) {
      testWidgets('tapping_${entry.key}_sets_theme_mode', (tester) async {
        final themeManager = ThemeManager(
          defaultThemeMode: entry.value.initial,
        );
        await _pumpSettings(
          tester,
          routingEngines: 1,
          mapEngines: 1,
          themeManager: themeManager,
        );

        await tester.tap(find.text(entry.key));
        await tester.pumpAndSettle();

        expect(themeManager.themeMode, entry.value.tapped);
      });
    }

    testWidgets('tapping_a_language_sets_the_current_locale', (tester) async {
      final localeManager = LocaleManager(defaultLocale: const Locale('en'));
      await _pumpSettings(
        tester,
        routingEngines: 1,
        mapEngines: 1,
        localeManager: localeManager,
      );

      await tester.tap(find.text(localeManager.displayName('es')));
      await tester.pumpAndSettle();

      expect(localeManager.currentLocale.languageCode, 'es');
    });

    testWidgets('only_the_selected_theme_card_shows_the_check', (tester) async {
      await _pumpSettings(
        tester,
        routingEngines: 1,
        mapEngines: 1,
        themeManager: ThemeManager(defaultThemeMode: ThemeMode.dark),
      );

      expect(_check(_option('Dark Mode')), findsOneWidget);
      expect(_check(_option('Light Mode')), findsNothing);
      expect(_check(_option('System Default')), findsNothing);
    });

    testWidgets('only_the_current_language_card_shows_the_check', (
      tester,
    ) async {
      final localeManager = LocaleManager(defaultLocale: const Locale('en'));
      await _pumpSettings(
        tester,
        routingEngines: 1,
        mapEngines: 1,
        localeManager: localeManager,
      );

      expect(_check(_option(localeManager.displayName('en'))), findsOneWidget);
      expect(_check(_option(localeManager.displayName('es'))), findsNothing);
    });

    testWidgets(
      'the_selected_theme_card_is_a_selected_button_for_screen_readers',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _pumpSettings(
          tester,
          routingEngines: 1,
          mapEngines: 1,
          themeManager: ThemeManager(defaultThemeMode: ThemeMode.dark),
        );

        expect(
          tester.getSemantics(find.text('Dark Mode')),
          isSemantics(isButton: true, hasSelectedState: true, isSelected: true),
        );
        expect(
          tester.getSemantics(find.text('Light Mode')),
          isSemantics(
            isButton: true,
            hasSelectedState: true,
            isSelected: false,
          ),
        );
        semantics.dispose();
      },
    );

    testWidgets('the_privacy_card_reports_the_switch_state_once', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final privacyManager = PrivacyConsentManager();
      await tester.runAsync(privacyManager.acceptConsent);
      await _pumpSettings(
        tester,
        routingEngines: 1,
        mapEngines: 1,
        privacyManager: privacyManager,
      );

      expect(
        tester.getSemantics(find.text('Share anonymous usage data')),
        isSemantics(isButton: true, hasToggledState: true, isToggled: true),
      );
      expect(
        find.descendant(
          of: _option('Share anonymous usage data'),
          matching: find.byType(Switch),
        ),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('tapping_a_routing_engine_sets_its_index', (tester) async {
      final routingManager = RoutingEngineManager(
        engines: [_FakeProvider('0'), _FakeProvider('1')],
      );
      await _pumpSettings(
        tester,
        routingEngines: 2,
        mapEngines: 1,
        routingManager: routingManager,
      );

      await tester.tap(find.text('Engine 1'));
      await tester.pumpAndSettle();

      expect(routingManager.currentIndex, 1);
    });

    testWidgets('tapping_a_map_engine_sets_its_index', (tester) async {
      final mapManager = MapEngineManager(
        engines: [_FakeMapEngine('0'), _FakeMapEngine('1')],
        defaultCenter: const LatLng(15.3470, 44.2050),
      );
      await _pumpSettings(
        tester,
        routingEngines: 1,
        mapEngines: 2,
        mapManager: mapManager,
      );

      await tester.tap(find.text('Map 1'));
      await tester.pumpAndSettle();

      expect(mapManager.currentIndex, 1);
    });

    testWidgets('tapping_the_privacy_option_when_accepted_declines_consent', (
      tester,
    ) async {
      final privacyManager = PrivacyConsentManager();
      await tester.runAsync(privacyManager.acceptConsent);
      await _pumpSettings(
        tester,
        routingEngines: 1,
        mapEngines: 1,
        privacyManager: privacyManager,
      );

      await tester.tap(find.text('Share anonymous usage data'));
      await tester.pumpAndSettle();

      expect(privacyManager.isAccepted, isFalse);
    });

    // Accepting goes through the consent overlay, which needs the overlay
    // service of the full app: here tapping must be a harmless no-op.
    testWidgets('tapping_the_privacy_option_when_declined_without_overlay_'
        'leaves_consent_declined', (tester) async {
      final privacyManager = PrivacyConsentManager();
      await _pumpSettings(
        tester,
        routingEngines: 1,
        mapEngines: 1,
        privacyManager: privacyManager,
      );

      await tester.tap(find.text('Share anonymous usage data'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(privacyManager.isAccepted, isFalse);
    });
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart'
    show AppConfiguration;
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;
import 'package:trufi_core_routing_ui/trufi_core_routing_ui.dart';
import 'package:trufi_core_saved_places/trufi_core_saved_places.dart';

// #1078: every line badge of a trip wears the feed's route_text_color when
// the fill is the feed's route_color, and routeBadgeForeground when the feed
// sends no text colour or the palette replaced the fill.

const _black = Color(0xFF000000);
const _red = Color(0xFFFF0000);
const _paletteFirst = Color(0xFF7E57C2);

routing.Leg _bus(String name, String? color, {String? textColor}) =>
    routing.Leg(
      mode: 'BUS',
      startTime: DateTime(2026, 12, 17, 8),
      endTime: DateTime(2026, 12, 17, 8, 30),
      duration: const Duration(minutes: 30),
      distance: 5000,
      transitLeg: true,
      route: routing.Route(
        gtfsId: '1:$name',
        shortName: name,
        color: color,
        textColor: textColor,
      ),
      shortName: name,
    );

routing.Itinerary _trip(routing.Leg leg) => routing.Itinerary(
  legs: [leg],
  startTime: DateTime(2026, 12, 17, 8),
  endTime: DateTime(2026, 12, 17, 8, 30),
  walkTime: Duration.zero,
  duration: const Duration(minutes: 30),
  walkDistance: 0,
);

routing.Itinerary _trip2(routing.Leg a, routing.Leg b) => routing.Itinerary(
  legs: [a, b],
  startTime: DateTime(2026, 12, 17, 8),
  endTime: DateTime(2026, 12, 17, 9),
  walkTime: Duration.zero,
  duration: const Duration(hours: 1),
  walkDistance: 0,
);

final _feedBlack = _trip(_bus('1180', 'F42302', textColor: '000000'));
final _feedNoText = _trip(_bus('7', '7E57C2'));
final _emptyFill = _trip(_bus('9', '', textColor: 'FF0000'));
final _whiteFill = _trip(_bus('10', 'FFFFFF', textColor: 'FF0000'));

Widget _host(Widget child) => Provider<AppConfiguration?>.value(
  value: AppConfiguration(appName: 'Test', screens: const []),
  child: MaterialApp(
    localizationsDelegates: HomeScreenLocalizations.localizationsDelegates,
    supportedLocales: HomeScreenLocalizations.supportedLocales,
    home: Scaffold(body: child),
  ),
);

Color? _labelColor(WidgetTester tester, String label, {Finder? within}) {
  final finder = within == null
      ? find.text(label)
      : find.descendant(of: within, matching: find.text(label));
  return tester.widget<Text>(finder.first).style?.color;
}

Color _fillBehind(WidgetTester tester, String label) {
  final box = tester.widget<Container>(
    find.ancestor(of: find.text(label), matching: find.byType(Container)).first,
  );
  return (box.decoration! as BoxDecoration).color!;
}

void main() {
  group('trip chip (ItineraryCard)', () {
    Future<void> pumpCard(WidgetTester tester, routing.Itinerary trip) =>
        tester.pumpWidget(
          _host(
            ItineraryCard(itinerary: trip, isSelected: false, onTap: () {}),
          ),
        );

    testWidgets('feed fill with a text colour wears that text colour', (
      tester,
    ) async {
      await pumpCard(tester, _feedBlack);

      expect(_fillBehind(tester, '1180'), const Color(0xFFF42302));
      expect(_labelColor(tester, '1180'), _black);
    });

    testWidgets('feed fill without a text colour wears routeBadgeForeground', (
      tester,
    ) async {
      await pumpCard(tester, _feedNoText);

      expect(
        _labelColor(tester, '7'),
        routeBadgeForeground(const Color(0xFF7E57C2)),
      );
      expect(_labelColor(tester, '7'), Colors.white);
    });

    for (final (name, trip, label) in [
      ('empty', _emptyFill, '9'),
      ('white', _whiteFill, '10'),
    ]) {
      testWidgets(
        '$name fill is the palette and ignores the feed text colour',
        (tester) async {
          await pumpCard(tester, trip);

          expect(_fillBehind(tester, label), _paletteFirst);
          expect(
            _labelColor(tester, label),
            routeBadgeForeground(_paletteFirst),
          );
          expect(_labelColor(tester, label), isNot(_red));
        },
      );
    }

    testWidgets('grouped options wear the feed text colour of a feed fill '
        'and the contrast rule otherwise', (tester) async {
      await tester.pumpWidget(
        _host(
          ItineraryCard(
            itinerary: _feedBlack,
            isSelected: false,
            onTap: () {},
            slotRoutes: [
              [
                for (final trip in [_feedBlack, _feedNoText, _whiteFill])
                  trip.legs.first.route!,
              ],
            ],
          ),
        ),
      );

      expect(_labelColor(tester, '1180'), _black);
      expect(_labelColor(tester, '7'), Colors.white);
      expect(
        _labelColor(tester, '10'),
        isNot(_red),
        reason:
            'the palette replaced the fill: the feed text colour is dropped',
      );
    });
  });

  group('detail timeline badge (ItineraryDetailContent)', () {
    Future<void> pumpDetail(WidgetTester tester, routing.Itinerary trip) async {
      await tester.pumpWidget(_host(ItineraryDetailContent(itinerary: trip)));
      await tester.pumpAndSettle();
    }

    testWidgets('feed fill with a text colour wears that text colour', (
      tester,
    ) async {
      await pumpDetail(tester, _feedBlack);

      expect(_labelColor(tester, '1180'), _black);
    });

    testWidgets('feed fill without a text colour wears routeBadgeForeground', (
      tester,
    ) async {
      await pumpDetail(tester, _feedNoText);

      expect(_labelColor(tester, '7'), Colors.white);
    });

    testWidgets('palette fill ignores the feed text colour', (tester) async {
      await pumpDetail(tester, _whiteFill);

      expect(_labelColor(tester, '10'), routeBadgeForeground(_paletteFirst));
    });
  });

  group('detail alternatives switcher (ItineraryDetailContent)', () {
    final common = _bus('5', 'F42302', textColor: '000000');
    final first = _trip2(common, _bus('1180', '2E7D32', textColor: '000000'));
    final second = _trip2(common, _bus('1181', 'FFEB3B', textColor: '000000'));

    Finder switcher() => find.byWidgetPredicate(
      (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
    );

    testWidgets('pill and common chip wear the feed text colour', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          ItineraryDetailContent(
            itinerary: first,
            alternatives: [first, second],
            onSelectAlternative: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(_labelColor(tester, '1180', within: switcher()), _black);
      expect(_labelColor(tester, '5', within: switcher()), _black);
    });
  });

  group('saved route card from the itinerary snapshot', () {
    Future<void> pumpSaved(WidgetTester tester, routing.Itinerary trip) {
      final route = SavedRoute(
        id: 'r1',
        name: 'Test',
        origin: const SavedRoutePoint(name: 'A', latitude: 0, longitude: 0),
        destination: const SavedRoutePoint(
          name: 'B',
          latitude: 0,
          longitude: 0,
        ),
        createdAt: DateTime(2026, 12, 17),
        snapshot: savedRouteSnapshotFromItinerary(trip),
      );
      return tester.pumpWidget(
        MaterialApp(
          localizationsDelegates:
              SavedPlacesLocalizations.localizationsDelegates,
          supportedLocales: SavedPlacesLocalizations.supportedLocales,
          home: Scaffold(body: SavedRouteCard(route: route)),
        ),
      );
    }

    for (final (name, trip, label, badgeInk, ink) in [
      ('feed text colour', _feedBlack, '1180', _black, _black),
      ('no feed text colour', _feedNoText, '7', null, Colors.white),
      (
        'palette fill',
        _whiteFill,
        '10',
        null,
        routeBadgeForeground(_paletteFirst),
      ),
    ]) {
      testWidgets('$name: badge and label ink', (tester) async {
        await pumpSaved(tester, trip);

        final badge = tester.widget<RouteBadge>(find.byType(RouteBadge));
        expect(badge.textColor, badgeInk);
        expect(
          _labelColor(tester, label, within: find.byType(RouteBadge)),
          ink,
        );
      });
    }
  });
}

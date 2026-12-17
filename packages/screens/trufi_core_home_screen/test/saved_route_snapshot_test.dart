import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;

// #1005: the saved route keeps a snapshot of the itinerary it was saved
// from, so the Your Routes card can show the same badges and summary the
// results did.

void main() {
  routing.Leg walk() => routing.Leg(
    mode: 'WALK',
    startTime: DateTime(2026, 10, 13, 8),
    endTime: DateTime(2026, 10, 13, 8, 5),
    duration: const Duration(minutes: 5),
    distance: 400,
    transitLeg: false,
  );

  routing.Leg bus(String name, String? color, {String? textColor}) =>
      routing.Leg(
        mode: 'BUS',
        startTime: DateTime(2026, 10, 13, 8, 5),
        endTime: DateTime(2026, 10, 13, 8, 15),
        duration: const Duration(minutes: 10),
        distance: 2300,
        transitLeg: true,
        route: routing.Route(
          gtfsId: '1:$name',
          shortName: name,
          color: color,
          textColor: textColor,
        ),
        shortName: name,
      );

  routing.Itinerary itinerary(List<routing.Leg> legs) => routing.Itinerary(
    legs: legs,
    startTime: DateTime(2026, 10, 13, 8),
    endTime: DateTime(2026, 10, 13, 8, 30),
    walkTime: const Duration(minutes: 10),
    duration: const Duration(minutes: 30),
    walkDistance: 800,
  );

  test('keeps one entry per transit leg, in order, with the colours and '
      'mode each badge showed', () {
    final trip = itinerary([
      walk(),
      bus('123', '7E57C2', textColor: 'FFFFFF'),
      walk(),
      bus('106', ''),
    ]);

    final snapshot = savedRouteSnapshotFromItinerary(trip);

    expect(snapshot.transitLegs.map((l) => l.shortName), ['123', '106']);
    expect(snapshot.transitLegs.first.colorHex, '7E57C2');
    // An empty GTFS colour is replaced by the itinerary's default palette
    // when the Itinerary is built, so the saved badge matches the results.
    expect(snapshot.transitLegs.last.colorHex, 'E91E63');
    expect(
      snapshot.transitLegs.map((l) => l.textColorHex),
      ['FFFFFF', isNull],
      reason:
          'the feed text colour is kept with the feed fill and dropped '
          'with the palette fill (#1078)',
    );
    expect(snapshot.transitLegs.map((l) => l.mode), ['BUS', 'BUS']);
    expect(snapshot.distanceMeters, trip.distance);
    expect(snapshot.distanceMeters, 5400);
    expect(snapshot.durationSeconds, 1800);
  });

  test('keeps the feed text colour of a feed fill (#1078)', () {
    final snapshot = savedRouteSnapshotFromItinerary(
      itinerary([bus('1180', 'F42302', textColor: '000000')]),
    );

    expect(snapshot.transitLegs.single.colorHex, 'F42302');
    expect(snapshot.transitLegs.single.textColorHex, '000000');
  });

  test('a feed fill without text colour saves no text colour', () {
    final snapshot = savedRouteSnapshotFromItinerary(
      itinerary([bus('7', '7E57C2')]),
    );

    expect(snapshot.transitLegs.single.textColorHex, isNull);
  });

  test('a white feed fill is replaced by the palette and its text colour '
      'is not saved (#1078)', () {
    final snapshot = savedRouteSnapshotFromItinerary(
      itinerary([bus('9', 'FFFFFF', textColor: '000000')]),
    );

    expect(snapshot.transitLegs.single.colorHex, '7E57C2');
    expect(snapshot.transitLegs.single.textColorHex, isNull);
  });

  test('a walk-only itinerary has no transit legs', () {
    final snapshot = savedRouteSnapshotFromItinerary(itinerary([walk()]));

    expect(snapshot.transitLegs, isEmpty);
    expect(snapshot.distanceMeters, 400);
  });
}

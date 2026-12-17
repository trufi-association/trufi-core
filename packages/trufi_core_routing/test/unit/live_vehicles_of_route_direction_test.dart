import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';

/// A route's detail screen is per direction: it draws the vehicles of its
/// route that run in its direction (trufi-lima#37).
void main() {
  VehiclePosition bus(String id, String route, {int? direction}) =>
      VehiclePosition(
        vehicleId: id,
        position: const TrufiLatLng(-12.10, -77.00),
        routeId: route,
        directionId: direction,
      );

  List<String> ids(List<VehiclePosition> vs) => [
    for (final v in vs) v.vehicleId,
  ];

  final fleet = [
    bus('ida1', '1:1180', direction: 0),
    bus('ida2', '1:1180', direction: 0),
    bus('regreso1', '1:1180', direction: 1),
    bus('other', '1:1181', direction: 0),
  ];

  List<VehiclePosition> of(int? direction, [List<VehiclePosition>? from]) =>
      liveVehiclesOfRouteDirection(
        from ?? fleet,
        routeGtfsId: '1:1180',
        directionId: direction,
      );

  test('keeps only the vehicles of the screen\'s direction', () {
    expect(ids(of(0)), ['ida1', 'ida2']);
    expect(ids(of(1)), ['regreso1']);
  });

  test('every vehicle of the route is in exactly one direction screen', () {
    final ida = ids(of(0));
    final regreso = ids(of(1));

    expect(ida.toSet().intersection(regreso.toSet()), isEmpty);
    expect([...ida, ...regreso]..sort(), ['ida1', 'ida2', 'regreso1']);
  });

  test('drops a vehicle of the other direction, fresh and of the route', () {
    expect(ids(of(1)), isNot(contains('ida1')));
  });

  test('drops other routes in every direction', () {
    expect(ids(of(0)), isNot(contains('other')));
    expect(ids(of(null)), isNot(contains('other')));
  });

  test('matches the route with or without the feed prefix', () {
    final kept = liveVehiclesOfRouteDirection(
      [bus('a', '1180', direction: 0), bus('b', '1:1180', direction: 0)],
      routeGtfsId: '1:1180',
      directionId: 0,
    );

    expect(ids(kept), ['a', 'b']);
  });

  test('drops a vehicle without route id', () {
    expect(ids(of(0, [bus('x', '', direction: 0)])), isEmpty);
    expect(
      liveVehiclesOfRouteDirection(
        [const VehiclePosition(vehicleId: 'n', position: TrufiLatLng(0, 0))],
        routeGtfsId: '1:1180',
        directionId: 0,
      ),
      isEmpty,
    );
  });

  group('direction known on one side, both or neither', () {
    test('both known and different: dropped', () {
      expect(of(0, [bus('v', '1:1180', direction: 1)]), isEmpty);
    });

    test('only the vehicle has it: kept', () {
      expect(ids(of(null, [bus('v', '1:1180', direction: 1)])), ['v']);
    });

    test('only the screen has it: kept', () {
      expect(ids(of(0, [bus('v', '1:1180')])), ['v']);
    });

    test('neither has it: kept', () {
      expect(ids(of(null, [bus('v', '1:1180')])), ['v']);
    });
  });
}

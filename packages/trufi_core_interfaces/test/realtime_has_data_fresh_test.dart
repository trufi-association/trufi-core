import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';

class _Fleet implements RealtimeVehiclesProvider {
  _Fleet(this.latest);
  @override
  final List<VehiclePosition> latest;
  @override
  Stream<List<VehiclePosition>> get positionsStream => const Stream.empty();
  @override
  Future<void> start() async {}
  @override
  void stop() {}
}

void main() {
  final now = DateTime(2026, 11, 26, 12);
  VehiclePosition bus({DateTime? at}) => VehiclePosition(
    vehicleId: 'b',
    position: const TrufiLatLng(-12.05, -77.04),
    routeId: '1:1132',
    timestamp: at,
  );

  test('a vehicle that reported within 5 min counts', () {
    final fleet = _Fleet([bus(at: now.subtract(const Duration(minutes: 5)))]);
    expect(fleet.hasDataForRoute('1132', now: now), isTrue);
  });

  test('a route whose only vehicle is older than 5 min has no data', () {
    final fleet = _Fleet([
      bus(at: now.subtract(const Duration(minutes: 5, seconds: 1))),
    ]);
    expect(fleet.hasDataForRoute('1132', now: now), isFalse);
  });

  test('a vehicle with no timestamp counts as fresh', () {
    expect(_Fleet([bus()]).hasDataForRoute('1:1132', now: now), isTrue);
  });

  group('isFreshVehicle', () {
    test('is fresh when it reported just now', () {
      expect(isFreshVehicle(bus(at: now), now), isTrue);
    });

    test('is fresh exactly at the max age', () {
      final at = now.subtract(realtimeMaxVehicleAge);
      expect(isFreshVehicle(bus(at: at), now), isTrue);
    });

    test('is stale one second past the max age', () {
      final at = now.subtract(
        realtimeMaxVehicleAge + const Duration(seconds: 1),
      );
      expect(isFreshVehicle(bus(at: at), now), isFalse);
    });

    test('is fresh when it has no timestamp', () {
      expect(isFreshVehicle(bus(), now), isTrue);
    });

    test('honours a custom max age', () {
      final at = now.subtract(const Duration(minutes: 2));
      expect(
        isFreshVehicle(bus(at: at), now, maxAge: const Duration(minutes: 1)),
        isFalse,
      );
    });
  });
}

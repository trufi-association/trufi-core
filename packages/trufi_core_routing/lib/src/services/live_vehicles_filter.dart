import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';

import '../models/itinerary.dart';
import '../models/leg.dart';
import 'realtime_vehicles_eta_provider.dart';

/// Vehicles to draw for the selected [itinerary]: those that can still
/// board the trip, or all [vehicles] when there is no itinerary or it has no
/// transit leg with a route id.
///
/// A vehicle is kept when a transit leg has its route and
/// [RealtimeVehiclesEtaProvider.headsTowards] its boarding stop, so
/// buses of the opposite direction or already past the stop are dropped.
/// The ETA rule also keeps a bus that is (nearly) stopped (below
/// `minPlausibleSpeedMps`), one within `headingIgnoredWithinMeters` of the
/// stop, and one without heading: a bus stopped just past the stop stays on
/// the map until it moves on. With 48 buses on two routes the rider could
/// not tell which one was theirs (trufi-lima#7).
///
/// The rule compares the heading with the straight-line bearing to the stop,
/// so a bus still before the stop whose road points away at that moment (a
/// corner, a one-way loop) can disappear until it turns. Measuring progress
/// along the route's shape is the follow-up (trufi-lima#7).
///
/// The "next bus" badge (#1016) uses the same heading/direction test; it
/// additionally looks at the first ride only and drops stale
/// (`defaultMaxVehicleAge`, 5 min) and far (`defaultMaxDistanceMeters`,
/// 10 km) vehicles. A transit leg without `fromPlace` matches by route only.
List<VehiclePosition> liveVehiclesForTrip(
  List<VehiclePosition> vehicles,
  Itinerary? itinerary,
) => _vehiclesOfTripRoutes(vehicles, itinerary, _canBoard);

/// Like [liveVehiclesForTrip], but returns no vehicle when there is no
/// [itinerary] or it has no transit leg with a route id: a walk-only trip
/// shows no bus instead of the whole fleet (trufi-lima#29).
List<VehiclePosition> liveVehiclesForTripOnly(
  List<VehiclePosition> vehicles,
  Itinerary? itinerary,
) {
  if (_legsByRoute(itinerary).isEmpty) return const [];
  return liveVehiclesForTrip(vehicles, itinerary);
}

/// Vehicles to draw while the rider rides [itinerary] (navigation): those on
/// a route the trip uses, wherever they are.
///
/// Unlike [liveVehiclesForTrip] it never looks at the boarding stop, so the
/// rider's own bus and the buses ahead of it stay visible after boarding.
/// When a vehicle and the leg both carry a GTFS `direction_id`, a vehicle on
/// the other direction is dropped. All [vehicles] are returned when there is
/// no itinerary or it has no transit leg with a route id.
List<VehiclePosition> liveVehiclesOnTrip(
  List<VehiclePosition> vehicles,
  Itinerary? itinerary,
) => _vehiclesOfTripRoutes(vehicles, itinerary, _sameDirection);

List<VehiclePosition> _vehiclesOfTripRoutes(
  List<VehiclePosition> vehicles,
  Itinerary? itinerary,
  bool Function(VehiclePosition vehicle, Leg leg) keep,
) {
  final legsByRoute = _legsByRoute(itinerary);
  if (legsByRoute.isEmpty) return vehicles;

  // Feed-agnostic matching: itinerary legs may come from a bundled-GTFS
  // planner (`1132`) while vehicles come from OTP (`1:1132`) — strict
  // equality here made every bus vanish the moment a search was active
  // in hybrid deploys (Lima pilot regression, caught by Sam).
  return vehicles
      .where((v) {
        final legs = legsByRoute[stripGtfsFeedPrefix(v.routeId ?? '')];
        return legs != null && legs.any((leg) => keep(v, leg));
      })
      .toList(growable: false);
}

Map<String, List<Leg>> _legsByRoute(Itinerary? itinerary) {
  final legsByRoute = <String, List<Leg>>{};
  for (final leg in itinerary?.legs ?? const <Leg>[]) {
    if (!leg.transitLeg) continue;
    final id = leg.route?.gtfsId;
    if (id != null && id.isNotEmpty) {
      legsByRoute.putIfAbsent(stripGtfsFeedPrefix(id), () => []).add(leg);
    }
  }
  return legsByRoute;
}

/// The [vehicles] of the route [routeGtfsId] that run in [directionId]
/// (trufi-lima#37): what a route's detail screen draws, one screen per
/// direction.
///
/// The route is compared without its feed prefix (`1:1180` matches `1180`).
/// The direction follows the trip filter of [liveVehiclesOnTrip]: it only
/// excludes a vehicle when both it and [directionId] carry a GTFS
/// `direction_id` and they differ; a missing one on either side keeps the
/// vehicle. Freshness is not checked here.
List<VehiclePosition> liveVehiclesOfRouteDirection(
  List<VehiclePosition> vehicles, {
  required String routeGtfsId,
  int? directionId,
}) {
  final wanted = stripGtfsFeedPrefix(routeGtfsId);
  return [
    for (final vehicle in vehicles)
      if (vehicle.routeId != null &&
          stripGtfsFeedPrefix(vehicle.routeId!) == wanted &&
          _isDirection(vehicle, directionId))
        vehicle,
  ];
}

bool _sameDirection(VehiclePosition vehicle, Leg leg) =>
    _isDirection(vehicle, leg.directionId);

bool _isDirection(VehiclePosition vehicle, int? want) {
  final have = vehicle.directionId;
  return want == null || have == null || want == have;
}

bool _canBoard(VehiclePosition vehicle, Leg leg) {
  final from = leg.fromPlace;
  if (from == null) return true;
  return RealtimeVehiclesEtaProvider.headsTowards(
    vehicle,
    TrufiLatLng(from.lat, from.lon),
    leg.directionId,
  );
}

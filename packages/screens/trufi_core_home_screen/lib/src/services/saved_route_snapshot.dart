import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;
import 'package:trufi_core_saved_places/trufi_core_saved_places.dart';

/// Reduces [itinerary] to what a saved route card shows (#1005): one badge
/// per transit leg (short name, mode and the GTFS colours), total distance
/// and duration. The only place that knows both the routing model and the
/// saved routes model.
SavedRouteSnapshot savedRouteSnapshotFromItinerary(
  routing.Itinerary itinerary,
) {
  return SavedRouteSnapshot(
    transitLegs: [
      for (final leg in itinerary.transitLegs)
        SavedRouteTransitLeg(
          shortName: leg.displayName,
          colorHex: _nonEmpty(leg.routeColor),
          // Stored only because Itinerary drops the text colour when the
          // palette replaces the fill, so what is left belongs to the fill
          // (#1078).
          textColorHex: _nonEmpty(leg.routeTextColor),
          // The OTP name round-trips through TransportModeExtension, so the
          // card draws the same glyph the itinerary legs did.
          mode: leg.transportMode.otpName,
        ),
    ],
    distanceMeters: itinerary.distance,
    durationSeconds: itinerary.duration.inSeconds,
  );
}

String? _nonEmpty(String? value) =>
    value == null || value.isEmpty ? null : value;

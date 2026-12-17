import 'package:equatable/equatable.dart';

import '../utils/json_utils.dart';
import 'leg.dart';
import 'route.dart';
import 'transport_mode.dart';

/// A complete itinerary for a trip plan.
class Itinerary extends Equatable {
  Itinerary({
    required List<Leg> legs,
    required this.startTime,
    required this.endTime,
    required this.walkTime,
    required this.duration,
    required this.walkDistance,
    this.transfers,
    this.arrivedAtDestinationWithRentedBicycle = false,
    this.emissionsPerPerson,
    this.generalizedCost,
  }) : legs = _assignDefaultColors(legs),
       distance = _calculateDistance(legs);

  final List<Leg> legs;
  final DateTime startTime;
  final DateTime endTime;
  final Duration walkTime;
  final Duration duration;
  final double walkDistance;
  final int? transfers;
  final bool arrivedAtDestinationWithRentedBicycle;
  final double? emissionsPerPerson;

  /// OTP's generalized cost for this itinerary (seconds-equivalent):
  /// duration plus every configured penalty — transfers, boarding, walk
  /// reluctance. Lower is better *by the router's own judgment*, which
  /// is exactly what its arrival-time-ordered list does not convey.
  final int? generalizedCost;

  final int distance;

  static int _calculateDistance(List<Leg> legs) {
    return legs.fold<int>(0, (sum, leg) => sum + leg.distance.ceil());
  }

  // Default colors for transit legs without route color. Deliberately no
  // blue: the first slot lands on the first bus of nearly every itinerary
  // in cities whose GTFS carries no route_color, and a blue line reads
  // exactly like the my-location dot (#930).
  static const _defaultTransitColors = ['7E57C2', 'E91E63', '4CAF50', 'FF9800'];

  /// Creates an [Itinerary] from JSON.
  factory Itinerary.fromJson(
    Map<String, dynamic> json, {
    List<dynamic> Function(String)? polylineDecoder,
  }) {
    final parsedLegs = (json['legs'] as List<dynamic>)
        .map((e) => Leg.fromJson(e as Map<String, dynamic>))
        .toList();

    final emissionsData = json['emissionsPerPerson'] as Map<String, dynamic>?;

    return Itinerary(
      legs: parsedLegs,
      startTime: json.getDateTimeOr('startTime', DateTime.now()),
      endTime: json.getDateTimeOr('endTime', DateTime.now()),
      walkTime: json.getDurationOr('walkTime'),
      duration: json.getDurationOr('duration'),
      walkDistance: json.getDoubleOr('walkDistance', 0),
      transfers: json.getInt('transfers'),
      arrivedAtDestinationWithRentedBicycle:
          json['arrivedAtDestinationWithRentedBicycle'] as bool? ?? false,
      emissionsPerPerson: emissionsData?.getDouble('emissionsPerPersonCo2'),
      generalizedCost: json.getInt('generalizedCost'),
    );
  }

  static List<Leg> _assignDefaultColors(List<Leg> legs) {
    int transitIndex = 0;
    return legs.map((leg) {
      // GTFS defines FFFFFF as the route_color default, i.e. "no color" —
      // normalizing it here keeps every screen (map line, itinerary chip,
      // detail timeline) consistent instead of each one special-casing it.
      final color = leg.route?.color;
      final hasColor =
          color != null && color.isNotEmpty && color.toUpperCase() != 'FFFFFF';
      // The feed's text colour belongs to the feed's fill, not to the palette
      // colour that replaces it, so it is dropped together with the fill.
      if (leg.transitLeg && !hasColor) {
        final defaultColor =
            _defaultTransitColors[transitIndex % _defaultTransitColors.length];
        transitIndex++;
        return leg.copyWith(
          route:
              leg.route?.copyWith(color: defaultColor, clearTextColor: true) ??
              Route(color: defaultColor, shortName: leg.shortName),
        );
      }
      if (leg.transitLeg) transitIndex++;
      return leg;
    }).toList();
  }

  /// Converts this itinerary to JSON.
  Map<String, dynamic> toJson() {
    return {
      'legs': legs.map((e) => e.toJson()).toList(),
      'startTime': startTime.millisecondsSinceEpoch,
      'endTime': endTime.millisecondsSinceEpoch,
      'walkTime': walkTime.inSeconds,
      'duration': duration.inSeconds,
      'walkDistance': walkDistance,
      'transfers': transfers,
      'arrivedAtDestinationWithRentedBicycle':
          arrivedAtDestinationWithRentedBicycle,
      'emissionsPerPerson': {'emissionsPerPersonCo2': emissionsPerPerson},
      'generalizedCost': generalizedCost,
    };
  }

  /// Creates a copy of this itinerary with the given fields replaced.
  Itinerary copyWith({
    List<Leg>? legs,
    DateTime? startTime,
    DateTime? endTime,
    Duration? walkTime,
    Duration? duration,
    double? walkDistance,
    int? transfers,
    bool? arrivedAtDestinationWithRentedBicycle,
    double? emissionsPerPerson,
    int? generalizedCost,
  }) {
    return Itinerary(
      legs: legs ?? this.legs,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      walkTime: walkTime ?? this.walkTime,
      duration: duration ?? this.duration,
      walkDistance: walkDistance ?? this.walkDistance,
      transfers: transfers ?? this.transfers,
      arrivedAtDestinationWithRentedBicycle:
          arrivedAtDestinationWithRentedBicycle ??
          this.arrivedAtDestinationWithRentedBicycle,
      emissionsPerPerson: emissionsPerPerson ?? this.emissionsPerPerson,
      generalizedCost: generalizedCost ?? this.generalizedCost,
    );
  }

  /// Returns the first transit leg (bus, train, etc.) or null.
  Leg? get firstTransitLeg {
    return legs.cast<Leg?>().firstWhere(
      (leg) => leg?.transitLeg ?? false,
      orElse: () => null,
    );
  }

  /// Returns true if this itinerary is walk-only.
  bool get isWalkOnly {
    return legs.every((leg) => leg.transportMode == TransportMode.walk);
  }

  /// Returns all transit legs.
  List<Leg> get transitLegs {
    return legs.where((leg) => leg.transitLeg).toList();
  }

  /// Returns the number of transfers (from JSON or calculated).
  int get numberOfTransfers {
    if (transfers != null) return transfers!;
    final transit = transitLegs;
    return transit.isEmpty ? 0 : transit.length - 1;
  }

  @override
  List<Object?> get props => [
    startTime,
    endTime,
    duration,
    walkTime,
    walkDistance,
    transfers,
    arrivedAtDestinationWithRentedBicycle,
    emissionsPerPerson,
    generalizedCost,
    distance,
    legs,
  ];
}

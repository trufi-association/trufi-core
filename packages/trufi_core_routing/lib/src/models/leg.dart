import 'package:equatable/equatable.dart';
import 'package:latlong2/latlong.dart';

import '../utils/polyline_decoder.dart';
import '../utils/json_utils.dart';
import 'agency.dart';
import 'place.dart';
import 'realtime_state.dart';
import 'route.dart';
import 'service_hours.dart';
import 'step.dart';
import 'transport_mode.dart';

/// A leg of an itinerary (walking, transit, etc.).
class Leg extends Equatable {
  const Leg({
    required this.mode,
    required this.startTime,
    required this.endTime,
    required this.duration,
    required this.distance,
    required this.transitLeg,
    this.encodedPoints,
    this.decodedPoints = const [],
    this.route,
    this.shortName,
    this.routeLongName,
    this.agency,
    this.realtimeState,
    this.fromPlace,
    this.toPlace,
    this.steps,
    this.intermediatePlaces,
    this.rentedBike,
    this.interlineWithPreviousLeg,
    this.headsign,
    this.tripPatternId,
    this.directionId,
    this.serviceHours,
  });

  final String mode;
  final DateTime startTime;
  final DateTime endTime;
  final Duration duration;
  final double distance;
  final bool transitLeg;
  final String? encodedPoints;
  final List<LatLng> decodedPoints;
  final Route? route;
  final String? shortName;
  final String? routeLongName;
  final Agency? agency;
  final RealtimeState? realtimeState;
  final Place? fromPlace;
  final Place? toPlace;
  final List<Step>? steps;
  final List<Place>? intermediatePlaces;
  final bool? rentedBike;
  final bool? interlineWithPreviousLeg;
  final String? headsign;
  final String? tripPatternId;

  /// GTFS `direction_id` of the trip (0/1), when the planner reports it.
  /// Lets a telemetry source keep only vehicles going the rider's way.
  final int? directionId;

  /// Operating hours for the route this leg belongs to. Set by the
  /// local planner (which can read `calendar.txt` + `frequencies.txt`
  /// directly from the bundled GTFS); remote OTP providers leave it
  /// null. UI consumers (e.g. the itinerary plan leg) render a small
  /// status badge when this is non-null.
  final ServiceHours? serviceHours;

  /// Returns the transport mode enum.
  TransportMode get transportMode =>
      TransportModeExtension.fromString(mode, specificTransport: routeLongName);

  /// Creates a [Leg] from JSON.
  factory Leg.fromJson(
    Map<String, dynamic> json, {
    List<LatLng> Function(String)? polylineDecoder,
  }) {
    final encodedPoints = json['legGeometry']?['points'] as String?;
    final decoder = polylineDecoder ?? PolylineDecoder.decode;
    final decodedPoints = encodedPoints != null
        ? decoder(encodedPoints)
        : <LatLng>[];

    return Leg(
      mode: json['mode'] as String,
      startTime: json.getDateTimeOr('startTime', DateTime.now()),
      endTime: json.getDateTimeOr('endTime', DateTime.now()),
      duration: json.getDurationOr('duration'),
      distance: json.getDoubleOr('distance', 0),
      transitLeg: json['transitLeg'] as bool,
      encodedPoints: encodedPoints,
      decodedPoints: decodedPoints,
      route: _parseRoute(json['route']),
      shortName: _parseShortName(json['route']),
      routeLongName: json['routeLongName'] as String? ?? '',
      agency: json['agency'] != null
          ? Agency.fromJson(json['agency'] as Map<String, dynamic>)
          : null,
      realtimeState: RealtimeStateExtension.fromString(
        json['realtimeState'] as String?,
      ),
      fromPlace: json['fromPlace'] != null
          ? Place.fromJson(json['fromPlace'] as Map<String, dynamic>)
          : null,
      toPlace: json['toPlace'] != null
          ? Place.fromJson(json['toPlace'] as Map<String, dynamic>)
          : null,
      steps: json['steps'] != null
          ? (json['steps'] as List<dynamic>)
                .map((e) => Step.fromJson(e as Map<String, dynamic>))
                .toList()
          : null,
      intermediatePlaces: json['intermediatePlaces'] != null
          ? (json['intermediatePlaces'] as List<dynamic>)
                .map((e) => Place.fromJson(e as Map<String, dynamic>))
                .toList()
          : null,
      rentedBike: json['rentedBike'] as bool?,
      interlineWithPreviousLeg: json['interlineWithPreviousLeg'] as bool?,
      headsign: json['headsign'] as String?,
      tripPatternId: json['tripPatternId'] as String?,
      directionId: (json['directionId'] as num?)?.toInt(),
      serviceHours: json['serviceHours'] != null
          ? ServiceHours.fromJson(
              json['serviceHours'] as Map<String, dynamic>,
            )
          : null,
    );
  }

  static Route? _parseRoute(dynamic routeData) {
    if (routeData == null) return null;
    if (routeData is Map<String, dynamic>) {
      return Route.fromJson(routeData);
    }
    return null;
  }

  static String? _parseShortName(dynamic routeData) {
    if (routeData == null) return null;
    if (routeData is String && routeData.isNotEmpty) {
      return routeData;
    }
    if (routeData is Map<String, dynamic>) {
      return routeData['shortName'] as String?;
    }
    return null;
  }

  /// Converts this leg to JSON.
  Map<String, dynamic> toJson() {
    return {
      'mode': mode,
      'startTime': startTime.millisecondsSinceEpoch,
      'endTime': endTime.millisecondsSinceEpoch,
      'duration': duration.inSeconds,
      'distance': distance,
      'transitLeg': transitLeg,
      'legGeometry': {'points': encodedPoints},
      'route': route?.toJson() ?? shortName,
      'routeLongName': routeLongName,
      'agency': agency?.toJson(),
      'realtimeState': realtimeState?.name,
      'fromPlace': fromPlace?.toJson(),
      'toPlace': toPlace?.toJson(),
      'steps': steps?.map((e) => e.toJson()).toList(),
      'intermediatePlaces': intermediatePlaces?.map((e) => e.toJson()).toList(),
      'rentedBike': rentedBike,
      'interlineWithPreviousLeg': interlineWithPreviousLeg,
      'headsign': headsign,
      'tripPatternId': tripPatternId,
      'directionId': directionId,
      'serviceHours': serviceHours?.toJson(),
    };
  }

  /// Creates a copy of this leg with the given fields replaced.
  Leg copyWith({
    String? mode,
    DateTime? startTime,
    DateTime? endTime,
    Duration? duration,
    double? distance,
    bool? transitLeg,
    String? encodedPoints,
    List<LatLng>? decodedPoints,
    Route? route,
    String? shortName,
    String? routeLongName,
    Agency? agency,
    RealtimeState? realtimeState,
    Place? fromPlace,
    Place? toPlace,
    List<Step>? steps,
    List<Place>? intermediatePlaces,
    bool? rentedBike,
    bool? interlineWithPreviousLeg,
    String? headsign,
    String? tripPatternId,
    int? directionId,
    ServiceHours? serviceHours,
  }) {
    return Leg(
      mode: mode ?? this.mode,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      duration: duration ?? this.duration,
      distance: distance ?? this.distance,
      transitLeg: transitLeg ?? this.transitLeg,
      encodedPoints: encodedPoints ?? this.encodedPoints,
      decodedPoints: decodedPoints ?? this.decodedPoints,
      route: route ?? this.route,
      shortName: shortName ?? this.shortName,
      routeLongName: routeLongName ?? this.routeLongName,
      agency: agency ?? this.agency,
      realtimeState: realtimeState ?? this.realtimeState,
      fromPlace: fromPlace ?? this.fromPlace,
      toPlace: toPlace ?? this.toPlace,
      steps: steps ?? this.steps,
      intermediatePlaces: intermediatePlaces ?? this.intermediatePlaces,
      rentedBike: rentedBike ?? this.rentedBike,
      interlineWithPreviousLeg:
          interlineWithPreviousLeg ?? this.interlineWithPreviousLeg,
      headsign: headsign ?? this.headsign,
      tripPatternId: tripPatternId ?? this.tripPatternId,
      directionId: directionId ?? this.directionId,
      serviceHours: serviceHours ?? this.serviceHours,
    );
  }

  /// Returns true if this is a walking leg.
  bool get isLegOnFoot => transportMode == TransportMode.walk;

  /// Returns the route color (should be set by Itinerary._assignDefaultColors).
  String get routeColor => route?.color ?? '';

  /// The feed's route_text_color; empty when absent or when the fill is a
  /// palette colour.
  String get routeTextColor => route?.textColor ?? '';

  /// Returns the display name for the route.
  String get displayName => route?.shortName ?? shortName ?? '';

  @override
  List<Object?> get props => [
    mode,
    startTime,
    endTime,
    duration,
    distance,
    transitLeg,
    encodedPoints,
    route,
    shortName,
    routeLongName,
    headsign,
    tripPatternId,
    directionId,
  ];
}

/// Backwards compatibility alias.
@Deprecated('Use Leg instead')
typedef ItineraryLeg = Leg;

import 'package:latlong2/latlong.dart';

import 'stop_long_name.dart';

/// Represents a transit stop from OTP.
class Stop {
  final String name;
  final double lat;
  final double lon;
  final String? code;
  final String? desc;

  const Stop({
    required this.name,
    required this.lat,
    required this.lon,
    this.code,
    this.desc,
  });

  factory Stop.fromJson(Map<String, dynamic> json) => Stop(
    name: json['name'] as String,
    lat: double.tryParse(json['lat'].toString()) ?? 0,
    lon: double.tryParse(json['lon'].toString()) ?? 0,
    code: json['code'] as String?,
    desc: json['desc'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'lat': lat,
    'lon': lon,
    if (code != null) 'code': code,
    if (desc != null) 'desc': desc,
  };

  /// Descriptive stop name, or null when the feed has none worth showing.
  String? get longName => stopLongName(name: name, code: code, desc: desc);

  LatLng toLatLng() => LatLng(lat, lon);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Stop &&
          runtimeType == other.runtimeType &&
          name == other.name &&
          lat == other.lat &&
          lon == other.lon;

  @override
  int get hashCode => name.hashCode ^ lat.hashCode ^ lon.hashCode;
}

import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';

void main() {
  group('Stop', () {
    test('json_round_trip_keeps_code_and_desc', () {
      const stop = Stop(
        name: 'OBE_NDU',
        lat: -12.1,
        lon: -77.0,
        code: '1.OBE_NDU',
        desc: 'AV. O. BENAVIDES',
      );

      final copy = Stop.fromJson(stop.toJson());

      expect(copy.code, '1.OBE_NDU');
      expect(copy.desc, 'AV. O. BENAVIDES');
    });

    test('toJson_omits_code_and_desc_when_null', () {
      const stop = Stop(name: 'A', lat: 1, lon: 2);

      expect(stop.toJson(), {'name': 'A', 'lat': 1.0, 'lon': 2.0});
    });

    test('fromJson_old_json_without_keys_gives_null', () {
      final stop = Stop.fromJson({'name': 'A', 'lat': 1, 'lon': 2});

      expect(stop.code, isNull);
      expect(stop.desc, isNull);
    });

    test('fromJson_tolerates_null_values', () {
      final stop = Stop.fromJson({
        'name': 'A',
        'lat': 1,
        'lon': 2,
        'code': null,
        'desc': null,
      });

      expect(stop.code, isNull);
      expect(stop.desc, isNull);
    });

    test('longName_returns_desc_when_code_and_desc_differ_from_name', () {
      const stop = Stop(
        name: 'OBE_NDU',
        lat: 0,
        lon: 0,
        code: '1.OBE_NDU',
        desc: 'AV. O. BENAVIDES',
      );

      expect(stop.longName, 'AV. O. BENAVIDES');
    });

    test('longName_is_null_without_code', () {
      const stop = Stop(name: 'A', lat: 0, lon: 0, desc: 'BELLAVISTA');

      expect(stop.longName, isNull);
    });

    test('equality_ignores_code_and_desc', () {
      const a = Stop(name: 'A', lat: 0, lon: 0, code: '1', desc: 'x');
      const b = Stop(name: 'A', lat: 0, lon: 0);

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });
  });

  group('Place', () {
    test('json_round_trip_keeps_stopDesc', () {
      const place = Place(
        name: 'A',
        lat: 1,
        lon: 2,
        stopCode: 'c',
        stopDesc: 'Long desc',
      );

      final copy = Place.fromJson(place.toJson());

      expect(copy.stopDesc, 'Long desc');
      expect(copy.stopLongName, 'Long desc');
    });

    test('fromJson_old_json_without_stopDesc_gives_null', () {
      final place = Place.fromJson({'name': 'A', 'lat': 1, 'lon': 2});

      expect(place.stopDesc, isNull);
      expect(place.stopLongName, isNull);
    });

    test('stopLongName_is_null_without_stopCode', () {
      const place = Place(name: 'A', lat: 1, lon: 2, stopDesc: 'BELLAVISTA');

      expect(place.stopLongName, isNull);
    });
  });
}

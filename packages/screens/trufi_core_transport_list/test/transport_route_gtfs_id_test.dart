import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_transport_list/src/models/transport_route.dart';

TransportRoute _routeWithCode(String code) =>
    TransportRoute(id: 'id', code: code, name: 'name');

void main() {
  group('TransportRoute.routeGtfsId', () {
    test('drops direction and sequence from a numeric route id', () {
      expect(_routeWithCode('1:1180:0:01').routeGtfsId, '1:1180');
    });

    test('keeps the letters of an alphanumeric route id', () {
      expect(_routeWithCode('1:1132SX:1:01').routeGtfsId, '1:1132SX');
    });

    test('keeps a feed prefix with its own colon', () {
      expect(
        _routeWithCode('atu:ATU-R-1344:1:01').routeGtfsId,
        'atu:ATU-R-1344',
      );
    });

    test('reads a route id without colon in a 3-segment code', () {
      expect(_routeWithCode('1180:0:01').routeGtfsId, '1180');
    });

    test('is null for a 2-segment code', () {
      expect(_routeWithCode('1180:0').routeGtfsId, isNull);
    });

    test('is null for a single segment', () {
      expect(_routeWithCode('1180').routeGtfsId, isNull);
    });

    test('is null for an empty code', () {
      expect(_routeWithCode('').routeGtfsId, isNull);
    });
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:gql/language.dart';
// ignore: depend_on_referenced_packages
import 'package:graphql/client.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_transport_list/trufi_core_transport_list.dart';

/// trufi-lima#29: the route detail draws the live buses of that route (both
/// directions) over its shape when the app opts in with `liveBuses`. Drives
/// the real [TransportDetailScreen] over a fake map engine that records the
/// layers it is handed and a real [OtpVehiclePositionsProvider] whose
/// GraphQL link is a fake that captures the documents it receives.
class _FakeMapEngine extends ITrufiMapEngine {
  List<TrufiLayer> lastLayers = const [];

  @override
  String get id => 'fake';
  @override
  String get name => 'Fake';
  @override
  String get description => 'Fake map';

  @override
  Widget buildMap({
    TrufiMapController? controller,
    required TrufiCameraPosition initialCamera,
    TrufiCameraPosition? camera,
    ValueChanged<TrufiCameraPosition>? onCameraChanged,
    void Function(LatLng)? onMapClick,
    void Function(LatLng)? onMapLongClick,
    List<TrufiLayer> layers = const [],
    List<WidgetMarker> widgetMarkers = const [],
  }) {
    lastLayers = layers;
    return const SizedBox.expand();
  }
}

class _FakeRoutingEngine extends IRoutingProvider {
  _FakeRoutingEngine(this._vehicles);

  final OtpVehiclePositionsProvider _vehicles;

  @override
  OtpVehiclePositionsProvider get realtimeVehiclesProvider => _vehicles;

  @override
  String get id => 'fake-routing';
  @override
  String get name => 'Fake routing';
  @override
  String get description => 'Fake routing';
  @override
  bool get supportsTransitRoutes => true;
  @override
  bool get requiresInternet => false;

  @override
  Future<Plan> fetchPlan({
    required RoutingLocation from,
    required RoutingLocation to,
    int numItineraries = 5,
    String? locale,
    required DateTime dateTime,
    bool arriveBy = false,
  }) => throw UnimplementedError();

  @override
  Future<List<TransitRoute>> fetchTransitRoutes() async => const [];

  @override
  Future<TransitRoute?> fetchTransitRouteById(String id) async => null;
}

/// Answers each request with what [answer] returns (a data map, or throws)
/// and keeps the printed document of every request.
class _FakeLink extends Link {
  _FakeLink(this.answer);

  final Map<String, dynamic> Function() answer;
  final List<String> documents = [];

  int get requests => documents.length;

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    documents.add(printNode(request.operation.document));
    yield Response(response: const <String, dynamic>{}, data: answer());
  }
}

/// Holds every answer until [release] is called.
class _GatedLink extends _FakeLink {
  _GatedLink(super.answer);

  final _gate = Completer<void>();

  void release() => _gate.complete();

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    documents.add(printNode(request.operation.document));
    await _gate.future;
    yield Response(response: const <String, dynamic>{}, data: answer());
  }
}

const _interval = Duration(seconds: 10);
const _routeCode = '1:1180:0:01';

Map<String, dynamic> _vehicle(String id, {Duration? age, int direction = 0}) =>
    {
      'vehicleId': id,
      'lat': -12.0464,
      'lon': -77.0428,
      if (age != null)
        'lastUpdate': DateTime.now().subtract(age).toUtc().toIso8601String(),
      'trip': {'gtfsId': '1:trip-$id', 'directionId': direction},
    };

Map<String, dynamic> _fleet(Map<String, List<Map<String, dynamic>>> byRoute) =>
    {
      'routes': [
        for (final entry in byRoute.entries)
          {
            'gtfsId': entry.key,
            'patterns': [
              {'code': '${entry.key}:0:01', 'vehiclePositions': entry.value},
            ],
          },
      ],
    };

/// The fake link ignores the `routes(ids:)` filter and answers the whole
/// fleet: another route and a stale report must be dropped by the screen.
Map<String, dynamic> _busyFleet() => _fleet({
  '1:1180': [
    _vehicle('a', age: const Duration(minutes: 2)),
    _vehicle('b', age: const Duration(minutes: 1), direction: 1),
    _vehicle('stale', age: const Duration(minutes: 10)),
  ],
  '1:1181': [_vehicle('other', age: const Duration(minutes: 1))],
});

TransportRouteDetails _details() => const TransportRouteDetails(
  id: 'r1',
  code: _routeCode,
  name: 'Linea 1180',
  shortName: '1180',
  geometry: [
    (latitude: -12.05, longitude: -77.04),
    (latitude: -12.07, longitude: -77.06),
  ],
);

MapEngineManager _mapManager(_FakeMapEngine engine) => MapEngineManager(
  engines: [engine],
  defaultCenter: const LatLng(-12.05, -77.04),
);

RoutingEngineManager _routingManager(Link link) => RoutingEngineManager(
  engines: [
    _FakeRoutingEngine(
      OtpVehiclePositionsProvider(
        endpoint: 'http://otp',
        link: link,
        pollInterval: _interval,
      ),
    ),
  ],
);

/// The detail under the managers; [liveBuses] null leaves the constructor
/// default.
Widget _detailApp(
  MapEngineManager mapManager,
  RoutingEngineManager routingManager, {
  bool? liveBuses,
}) {
  Future<TransportRouteDetails?> getRouteDetails(String _) async => _details();
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<MapEngineManager>.value(value: mapManager),
      ChangeNotifierProvider<RoutingEngineManager>.value(value: routingManager),
    ],
    child: MaterialApp(
      localizationsDelegates: TransportListLocalizations.localizationsDelegates,
      supportedLocales: TransportListLocalizations.supportedLocales,
      home: liveBuses == null
          ? TransportDetailScreen(
              routeCode: _routeCode,
              getRouteDetails: getRouteDetails,
            )
          : TransportDetailScreen(
              routeCode: _routeCode,
              getRouteDetails: getRouteDetails,
              liveBuses: liveBuses,
            ),
    ),
  );
}

/// Pumps the detail; [liveBuses] null leaves the constructor default.
Future<_FakeMapEngine> _pumpDetail(
  WidgetTester tester,
  _FakeLink link, {
  bool? liveBuses,
}) async {
  final engine = _FakeMapEngine();
  await tester.pumpWidget(
    _detailApp(
      _mapManager(engine),
      _routingManager(link),
      liveBuses: liveBuses,
    ),
  );
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 10));
  return engine;
}

/// Leaves the detail, as a pop does: its state is disposed.
Future<void> _leaveDetail(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
}

Iterable<String> _layerIds(_FakeMapEngine engine) =>
    engine.lastLayers.map((layer) => layer.id);

Iterable<String> _busIds(_FakeMapEngine engine) => engine.lastLayers
    .where((layer) => layer.id == 'route-live-buses')
    .expand((layer) => layer.markers)
    .map((marker) => marker.id);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('liveBuses: true', () {
    testWidgets('asks for that route only and draws its fresh buses of both '
        'directions over the line', (tester) async {
      final link = _FakeLink(_busyFleet);

      final engine = await _pumpDetail(tester, link, liveBuses: true);

      expect(link.requests, 1);
      expect(link.documents.single, contains('routes(ids: ["1:1180"])'));
      expect(_layerIds(engine), ['route-layer', 'route-live-buses']);
      expect(_busIds(engine), unorderedEquals(['vehicle-a', 'vehicle-b']));
      expect(engine.lastLayers.first.lines.single.id, 'route-line');
      await _leaveDetail(tester);
    });

    testWidgets('keeps polling every interval and stops once the detail is '
        'left', (tester) async {
      final link = _FakeLink(_busyFleet);
      await _pumpDetail(tester, link, liveBuses: true);
      expect(link.requests, 1);

      await tester.pump(_interval);
      expect(link.requests, 2);
      await tester.pump(_interval);
      expect(link.requests, 3);

      await _leaveDetail(tester);
      await tester.pump(_interval * 3);

      expect(link.requests, 3);
    });

    testWidgets('a route without buses draws none and shows no error', (
      tester,
    ) async {
      final link = _FakeLink(() => _fleet({}));

      final engine = await _pumpDetail(tester, link, liveBuses: true);

      expect(link.requests, 1);
      expect(_layerIds(engine), ['route-layer']);
      expect(engine.lastLayers.single.lines.single.id, 'route-line');
      expect(tester.takeException(), isNull);
      await _leaveDetail(tester);
    });

    testWidgets('a failing server clears the buses and keeps the line', (
      tester,
    ) async {
      var failing = false;
      final link = _FakeLink(
        () => failing ? throw StateError('offline') : _busyFleet(),
      );
      final engine = await _pumpDetail(tester, link, liveBuses: true);
      expect(_busIds(engine), isNotEmpty);

      failing = true;
      await tester.pump(_interval);
      await tester.pump(const Duration(milliseconds: 10));

      expect(link.requests, 2);
      expect(_layerIds(engine), ['route-layer']);
      expect(engine.lastLayers.single.lines.single.id, 'route-line');
      expect(tester.takeException(), isNull);
      await _leaveDetail(tester);
    });
  });

  group('liveBuses: true, provider replaced during a request', () {
    testWidgets('does not overlap requests and polls at once when the old one '
        'answers', (tester) async {
      final oldLink = _GatedLink(_busyFleet);
      final newLink = _FakeLink(_busyFleet);
      final engine = _FakeMapEngine();
      final mapManager = _mapManager(engine);
      await tester.pumpWidget(
        _detailApp(mapManager, _routingManager(oldLink), liveBuses: true),
      );
      await tester.pumpAndSettle();
      expect(oldLink.requests, 1);

      await tester.pumpWidget(
        _detailApp(mapManager, _routingManager(newLink), liveBuses: true),
      );
      await tester.pump();
      expect(newLink.requests, 0);

      oldLink.release();
      await tester.pump(const Duration(milliseconds: 10));

      expect(newLink.requests, 1);
      expect(_busIds(engine), unorderedEquals(['vehicle-a', 'vehicle-b']));
      await _leaveDetail(tester);
    });
  });

  group('liveBuses: false (default)', () {
    testWidgets('requests nothing and the layers are the route\'s only', (
      tester,
    ) async {
      final link = _FakeLink(_busyFleet);

      final engine = await _pumpDetail(tester, link);
      await tester.pump(_interval * 3);

      expect(link.requests, 0);
      expect(_layerIds(engine), ['route-layer']);
      await _leaveDetail(tester);
    });
  });
}

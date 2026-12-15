import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_transport_list/trufi_core_transport_list.dart';

/// trufi-lima#27: the first and last stop of the route detail show the
/// stop's descriptive name (AEMUS `desc`) under the name; intermediate rows
/// and feeds without one stay as they were. Drives the real
/// [TransportDetailScreen] over a fake map engine.
class _FakeEngine extends ITrufiMapEngine {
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
  }) => const SizedBox.expand();
}

class _FakeRoutingEngine extends IRoutingProvider {
  final TransitRoute route;

  _FakeRoutingEngine(this.route);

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
  Future<List<TransitRoute>> fetchTransitRoutes() async => [route];

  @override
  Future<TransitRoute?> fetchTransitRouteById(String id) async => route;
}

RoutingEngineManager _routingManager(List<Stop> stops) => RoutingEngineManager(
  engines: [
    _FakeRoutingEngine(
      TransitRoute(
        id: 'r1',
        name: 'Ruta',
        code: 'atu:ATU-R-1344:1:01',
        stops: stops,
      ),
    ),
  ],
);

const _first = TransportStop(
  id: 'LAM_OMI',
  name: 'LAM_OMI',
  latitude: -12.05,
  longitude: -77.04,
  longName: 'CALLE LAMBDA - CALLE OMICRON',
);
const _middle = TransportStop(
  id: 'OBE_UNI',
  name: 'OBE_UNI',
  latitude: -12.06,
  longitude: -77.05,
  longName: 'AV. O. BENAVIDES - AV. UNIVERSITARIA',
);
const _last = TransportStop(
  id: 'PHU_BAU',
  name: 'PHU_BAU',
  latitude: -12.07,
  longitude: -77.06,
  longName: 'PROLONGACION HUANUCO-AV. BAUZA',
);

TransportRouteDetails _details(List<TransportStop> stops) =>
    TransportRouteDetails(
      id: 'r1',
      code: '1132',
      name: 'Linea 1132',
      shortName: '1132',
      stops: stops,
      geometry: const [
        (latitude: -12.05, longitude: -77.04),
        (latitude: -12.07, longitude: -77.06),
      ],
    );

Future<void> _pumpDetail(
  WidgetTester tester,
  List<TransportStop> stops, {
  Size? size,
}) async {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  final manager = MapEngineManager(
    engines: [_FakeEngine()],
    defaultCenter: const LatLng(-12.05, -77.04),
  );
  await tester.pumpWidget(
    ChangeNotifierProvider<MapEngineManager>.value(
      value: manager,
      child: MaterialApp(
        localizationsDelegates:
            TransportListLocalizations.localizationsDelegates,
        supportedLocales: TransportListLocalizations.supportedLocales,
        home: TransportDetailScreen(
          key: UniqueKey(),
          routeCode: '1132',
          getRouteDetails: (_) async => _details(stops),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Every [Text] on screen, in a stable order, to compare two renderings.
List<String> _allTexts(WidgetTester tester) => [
  for (final text in tester.widgetList<Text>(find.byType(Text)))
    text.data ?? text.textSpan?.toPlainText() ?? '',
];

/// Height of the tappable row that holds the stop [name].
double _rowHeight(WidgetTester tester, String name) => tester
    .getSize(
      find.ancestor(of: find.text(name), matching: find.byType(InkWell)).first,
    )
    .height;

/// Asserts that the stop row for [name] shows [longName] right under it: the
/// name sits above the long name at the same left edge. The name also appears
/// in the sheet header on the phone, so the row's name is the one aligned
/// with the long name.
void _expectNameThenLongName(
  WidgetTester tester, {
  required String name,
  required String longName,
}) {
  final longNameFinder = find.text(longName);
  expect(longNameFinder, findsOneWidget);
  final longTopLeft = tester.getTopLeft(longNameFinder);
  final names = find.text(name).evaluate().map((e) {
    return tester.getTopLeft(find.byElementPredicate((x) => x == e));
  });
  final nameAbove = names.where(
    (p) => p.dx == longTopLeft.dx && p.dy < longTopLeft.dy,
  );
  expect(nameAbove, isNotEmpty, reason: '$name sits above its long name');
  expect(
    longTopLeft.dy - nameAbove.map((p) => p.dy).reduce((a, b) => a > b ? a : b),
    lessThan(24),
    reason: 'the long name is right under $name',
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void expectTerminalsOnly(WidgetTester tester) {
    _expectNameThenLongName(
      tester,
      name: 'LAM_OMI',
      longName: 'CALLE LAMBDA - CALLE OMICRON',
    );
    _expectNameThenLongName(
      tester,
      name: 'PHU_BAU',
      longName: 'PROLONGACION HUANUCO-AV. BAUZA',
    );
    expect(find.text('OBE_UNI'), findsOneWidget);
    expect(find.text('AV. O. BENAVIDES - AV. UNIVERSITARIA'), findsNothing);
  }

  testWidgets('phone: first and last rows show the long name under the name, '
      'intermediates only the name', (tester) async {
    await _pumpDetail(tester, [
      _first,
      _middle,
      _last,
    ], size: const Size(400, 800));
    // Open the sheet fully so every row is built.
    await tester.drag(find.text('Stops').last, const Offset(0, -500));
    await tester.pumpAndSettle();

    expectTerminalsOnly(tester);
  });

  testWidgets('wide side panel: first and last rows show the long name under '
      'the name, intermediates only the name', (tester) async {
    await _pumpDetail(tester, [_first, _middle, _last]);

    expectTerminalsOnly(tester);
  });

  testWidgets('a long name on an intermediate stop changes neither the texts '
      'nor the row heights', (tester) async {
    const bare = [
      TransportStop(
        id: 'a',
        name: 'Parada A',
        latitude: -12.05,
        longitude: -77,
      ),
      TransportStop(
        id: 'b',
        name: 'Parada B',
        latitude: -12.06,
        longitude: -77,
      ),
      TransportStop(
        id: 'c',
        name: 'Parada C',
        latitude: -12.07,
        longitude: -77,
      ),
    ];
    const names = ['Parada A', 'Parada B', 'Parada C'];
    await _pumpDetail(tester, bare);
    final textsToday = _allTexts(tester);
    final heightsToday = [for (final n in names) _rowHeight(tester, n)];

    await _pumpDetail(tester, [
      bare[0],
      const TransportStop(
        id: 'b',
        name: 'Parada B',
        latitude: -12.06,
        longitude: -77,
        longName: 'DESCRIPCION DE LA PARADA B',
      ),
      bare[2],
    ]);

    expect(_allTexts(tester), textsToday);
    expect([for (final n in names) _rowHeight(tester, n)], heightsToday);
  });

  group('routing Stop to TransportStop through OtpTransportDataProvider', () {
    Future<List<TransportStop>> load(List<Stop> stops) async {
      final provider = OtpTransportDataProvider(
        manager: _routingManager(stops),
      );
      final details = await provider.getRouteDetails('atu:ATU-R-1344:1:01');
      return details!.stops!;
    }

    test('AEMUS stops with code and desc carry their long name', () async {
      final stops = await load(const [
        Stop(
          name: 'LAM_OMI',
          lat: -12.05,
          lon: -77.04,
          code: '1.LAM_OMI',
          desc: 'CALLE LAMBDA - CALLE OMICRON',
        ),
        Stop(
          name: 'PHU_BAU',
          lat: -12.07,
          lon: -77.06,
          code: '1.PHU_BAU',
          desc: 'PROLONGACION HUANUCO-AV. BAUZA',
        ),
      ]);

      expect(stops.map((s) => s.longName), [
        'CALLE LAMBDA - CALLE OMICRON',
        'PROLONGACION HUANUCO-AV. BAUZA',
      ]);
    });

    test(
      'ATU stops (desc is the district, no code) have no long name',
      () async {
        final stops = await load(const [
          Stop(
            name: 'AV. VÍCTOR MALASQUEZ / CA. LAS TORRES',
            lat: -12.143381,
            lon: -76.871311,
            desc: 'PACHACÁMAC',
          ),
          Stop(
            name: 'AV. VÍCTOR MALASQUEZ / CALLE S/N (ALT. HOSTAL LA CALETA)',
            lat: -12.138369,
            lon: -76.871431,
            desc: 'PACHACÁMAC',
          ),
        ]);

        expect(stops.map((s) => s.longName), [null, null]);
      },
    );

    test(
      'desc equal to the name or whitespace only gives no long name',
      () async {
        final stops = await load(const [
          Stop(
            name: 'LAM_OMI',
            lat: -12.05,
            lon: -77.04,
            code: '1.LAM_OMI',
            desc: ' lam_omi ',
          ),
          Stop(
            name: 'PHU_BAU',
            lat: -12.07,
            lon: -77.06,
            code: '1.PHU_BAU',
            desc: '   ',
          ),
        ]);

        expect(stops.map((s) => s.longName), [null, null]);
      },
    );
  });

  testWidgets('desc equal to the name or blank: the terminal rows show the '
      'same texts as stops without desc', (tester) async {
    TransportStop toTransportStop(Stop stop) => TransportStop(
      id: stop.name,
      name: stop.name,
      latitude: stop.lat,
      longitude: stop.lon,
      longName: stop.longName,
    );
    const noDesc = [
      Stop(name: 'LAM_OMI', lat: -12.05, lon: -77.04, code: '1.LAM_OMI'),
      Stop(name: 'MID', lat: -12.06, lon: -77.05, code: '1.MID'),
      Stop(name: 'PHU_BAU', lat: -12.07, lon: -77.06, code: '1.PHU_BAU'),
    ];
    const sameOrBlankDesc = [
      Stop(
        name: 'LAM_OMI',
        lat: -12.05,
        lon: -77.04,
        code: '1.LAM_OMI',
        desc: 'LAM_OMI',
      ),
      Stop(name: 'MID', lat: -12.06, lon: -77.05, code: '1.MID'),
      Stop(
        name: 'PHU_BAU',
        lat: -12.07,
        lon: -77.06,
        code: '1.PHU_BAU',
        desc: '  ',
      ),
    ];
    await _pumpDetail(tester, noDesc.map(toTransportStop).toList());
    final textsWithoutDesc = _allTexts(tester);
    final nameCount = find.text('LAM_OMI').evaluate().length;

    await _pumpDetail(tester, sameOrBlankDesc.map(toTransportStop).toList());

    expect(_allTexts(tester), textsWithoutDesc);
    expect(find.text('LAM_OMI'), findsNWidgets(nameCount));
    // A one-line terminal row is as tall as the one-line intermediate row:
    // nothing was added under the name (the texts above come from the same
    // code, so only this check catches a rule that repeats the name).
    final oneLine = _rowHeight(tester, 'MID');
    expect(_rowHeight(tester, 'LAM_OMI'), oneLine);
    expect(_rowHeight(tester, 'PHU_BAU'), oneLine);
  });

  testWidgets('createGetRouteDetails (the Lima conversion) carries the long '
      'name of AEMUS stops and none for ATU stops', (tester) async {
    late Future<TransportRouteDetails?> Function(String) getRouteDetails;
    await tester.pumpWidget(
      ChangeNotifierProvider<RoutingEngineManager>.value(
        value: _routingManager(const [
          Stop(
            name: 'LAM_OMI',
            lat: -12.05,
            lon: -77.04,
            code: '1.LAM_OMI',
            desc: 'CALLE LAMBDA - CALLE OMICRON',
          ),
          Stop(
            name: 'AV. VÍCTOR MALASQUEZ / CA. LAS TORRES',
            lat: -12.14,
            lon: -76.87,
            desc: 'PACHACÁMAC',
          ),
        ]),
        child: Builder(
          builder: (context) {
            getRouteDetails = TransportDetailScreen.createGetRouteDetails(
              context,
            );
            return const SizedBox();
          },
        ),
      ),
    );

    final details = await getRouteDetails('atu:ATU-R-1344:1:01');

    expect(details!.stops!.map((s) => s.longName), [
      'CALLE LAMBDA - CALLE OMICRON',
      null,
    ]);
  });

  group('CachedStop', () {
    const json = {'id': 's', 'name': 'N', 'lat': 1.5, 'lng': 2.5};

    test('round trip keeps the long name', () {
      final stop = CachedStop.fromJson({...json, 'longName': 'Long'});

      expect(stop.longName, 'Long');
      expect(stop.toJson(), {...json, 'longName': 'Long'});
    });

    test('a json without the key (old cache) gives null and writes no key', () {
      final stop = CachedStop.fromJson(json);

      expect(stop.longName, isNull);
      expect(stop.toJson(), json);
    });

    test('an explicit null gives null and writes no key', () {
      final stop = CachedStop.fromJson({...json, 'longName': null});

      expect(stop.longName, isNull);
      expect(stop.toJson().containsKey('longName'), isFalse);
    });
  });

  test('Stop.longName: ATU values (desc district, no code) give null', () {
    const stop = Stop(
      name: 'AV. VÍCTOR MALASQUEZ / CA. LAS TORRES',
      lat: -12.143381,
      lon: -76.871311,
      desc: 'PACHACÁMAC',
    );

    expect(stop.longName, isNull);
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trufi_core_home_screen/trufi_core_home_screen.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart'
    show RealtimeVehiclesProvider, TrufiLatLng, TrufiLocation, VehiclePosition;
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;
import 'package:trufi_core_search_locations/trufi_core_search_locations.dart'
    show SearchLocationsLocalizations;

import 'support/vehicle_eta_fakes.dart';

/// trufi-lima#29: with `liveVehiclesOnlyForTrip` the home map draws no bus
/// and does not poll the fleet until a trip is selected; without the flag it
/// behaves as before. Drives the real [HomeScreen] over fakes.

/// Counts polling calls; [start] emits the fleet like the real first tick.
class _FakeRealtime implements RealtimeVehiclesProvider {
  _FakeRealtime(this.fleet);
  final List<VehiclePosition> fleet;
  final _controller = StreamController<List<VehiclePosition>>.broadcast();
  List<VehiclePosition> _latest = const [];
  int startCalls = 0;
  int stopCalls = 0;

  /// An on-demand snapshot (ETA badges) taken while the poller is off.
  void feedSnapshot() {
    _latest = fleet;
    _controller.add(fleet);
  }

  @override
  List<VehiclePosition> get latest => _latest;
  @override
  Stream<List<VehiclePosition>> get positionsStream => _controller.stream;
  @override
  Future<void> start() async {
    startCalls++;
    feedSnapshot();
  }

  @override
  void stop() => stopCalls++;
  Future<void> dispose() => _controller.close();
}

class _FakeRoutingEngine extends routing.IRoutingProvider {
  _FakeRoutingEngine(this.plan, this.realtime);
  final routing.Plan plan;
  final _FakeRealtime realtime;

  @override
  String get id => 'fake';
  @override
  String get name => 'Fake';
  @override
  String get description => 'Fake routing';
  @override
  bool get supportsTransitRoutes => true;
  @override
  bool get requiresInternet => false;
  @override
  RealtimeVehiclesProvider? get realtimeVehiclesProvider => realtime;

  @override
  Future<routing.Plan> fetchPlan({
    required routing.RoutingLocation from,
    required routing.RoutingLocation to,
    int numItineraries = 5,
    String? locale,
    required DateTime dateTime,
    bool arriveBy = false,
  }) async => plan;
  @override
  Future<List<routing.TransitRoute>> fetchTransitRoutes() async => const [];
  @override
  Future<routing.TransitRoute?> fetchTransitRouteById(String id) async => null;
}

/// In-memory store; [gate] holds the plan restore until the test releases it.
class _MemoryRepository implements HomeScreenRepository {
  routing.Plan? plan;
  routing.Itinerary? selected;
  TrufiLocation? from;
  TrufiLocation? to;
  Completer<void>? gate;

  @override
  Future<void> initialize() async {}
  @override
  Future<void> dispose() async {}
  @override
  Future<void> saveFromPlace(TrufiLocation? data) async => from = data;
  @override
  Future<TrufiLocation?> getFromPlace() async => from;
  @override
  Future<void> saveToPlace(TrufiLocation? data) async => to = data;
  @override
  Future<TrufiLocation?> getToPlace() async => to;
  @override
  Future<void> savePlan(routing.Plan? data) async => plan = data;
  @override
  Future<routing.Plan?> getPlan() async {
    await gate?.future;
    return plan;
  }

  @override
  Future<void> saveSelectedItinerary(routing.Itinerary? data) async =>
      selected = data;
  @override
  Future<routing.Itinerary?> getSelectedItinerary() async => selected;
  @override
  Future<void> clear() async {
    plan = null;
    selected = null;
    from = null;
    to = null;
  }
}

class _FakePlanService implements RequestPlanService {
  _FakePlanService(this.plan);
  final routing.Plan plan;

  @override
  Future<routing.Plan> fetchPlan({
    required TrufiLocation from,
    required TrufiLocation to,
    String? locale,
    required DateTime dateTime,
    bool arriveBy = false,
  }) async => plan;
}

/// Records the layers the home screen hands to the map on each build.
class _FakeMapEngine extends ITrufiMapEngine {
  List<TrufiLayer> layers = const [];

  Set<String>? get drawnVehicleIds {
    final hits = layers.where((l) => l.id == 'realtime-vehicles').toList();
    if (hits.isEmpty) return null;
    return hits.single.markers
        .map((m) => m.id.substring('vehicle-'.length))
        .toSet();
  }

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
    this.layers = layers;
    return const SizedBox.expand();
  }
}

/// walk → bus 7: only the bus of route 7 belongs to the trip.
routing.Plan _plan() => routing.Plan(
  itineraries: [
    itinerary([walkLeg(), busLeg('7')]),
  ],
);

final _fleet = [
  VehiclePosition(
    vehicleId: 'bus-7',
    position: const TrufiLatLng(-17.3900, -66.1500),
    routeId: '1:7',
  ),
  VehiclePosition(
    vehicleId: 'bus-9',
    position: const TrufiLatLng(-17.3800, -66.1450),
    routeId: '1:9',
  ),
];

const _from = TrufiLocation(
  description: 'Origen',
  latitude: -17.3936,
  longitude: -66.1570,
);
const _to = TrufiLocation(
  description: 'Destino',
  latitude: -17.3700,
  longitude: -66.1400,
);

class _Harness {
  _Harness(this.cubit, this.repository);
  final RoutePlannerCubit cubit;
  final _MemoryRepository repository;
  final realtime = _FakeRealtime(_fleet);
  final map = _FakeMapEngine();
}

/// Builds the home screen with the live layer switched on. [restored] seeds
/// a plan from the previous session; [gateRestore] holds it until the test
/// completes `repository.gate`, i.e. after the provider is wired.
Future<_Harness> _pumpHome(
  WidgetTester tester, {
  required HomeScreenConfig config,
  bool restored = false,
  bool gateRestore = false,
}) async {
  tester.view.physicalSize = const Size(1080, 2424);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final plan = _plan();
  final repository = _MemoryRepository();
  if (restored) {
    repository
      ..plan = plan
      ..selected = plan.itineraries!.single
      ..from = _from
      ..to = _to;
  }
  if (gateRestore) repository.gate = Completer<void>();
  final cubit = RoutePlannerCubit(
    repository: repository,
    requestService: _FakePlanService(plan),
  );
  addTearDown(cubit.close);
  final h = _Harness(cubit, repository);
  addTearDown(h.realtime.dispose);
  // A snapshot taken before the screen exists: the provider already has data.
  h.realtime.feedSnapshot();
  if (gateRestore) {
    unawaited(cubit.initialize());
  } else {
    await cubit.initialize();
  }

  final maps = MapEngineManager(
    engines: [h.map],
    defaultCenter: const LatLng(-17.3936, -66.1570),
    defaultZoom: 14,
  );
  final engines = routing.RoutingEngineManager(
    engines: [_FakeRoutingEngine(plan, h.realtime)],
  );
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<MapEngineManager>.value(value: maps),
        ChangeNotifierProvider<routing.RoutingEngineManager>.value(
          value: engines,
        ),
        BlocProvider<RoutePlannerCubit>.value(value: cubit),
      ],
      child: MaterialApp(
        localizationsDelegates: [
          ...HomeScreenLocalizations.localizationsDelegates,
          MapsLocalizations.delegate,
          SearchLocationsLocalizations.delegate,
          routing.RoutingLocalizations.delegate,
        ],
        supportedLocales: HomeScreenLocalizations.supportedLocales,
        home: HomeScreen(onMenuPressed: () {}, config: config),
      ),
    ),
  );
  await _pumpFrames(tester);
  return h;
}

/// No pumpAndSettle: a visible LiveBusBadge pulses forever.
Future<void> _pumpFrames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _searchTrip(WidgetTester tester, RoutePlannerCubit cubit) async {
  await cubit.setFromPlace(_from);
  await cubit.setToPlace(_to);
  await cubit.fetchPlan();
  await _pumpFrames(tester);
}

const _tripOnly = HomeScreenConfig(
  liveVehiclesInitiallyEnabled: true,
  liveVehiclesOnlyForTrip: true,
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter.baseflow.com/geolocator'),
          (call) async => false,
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter.baseflow.com/geolocator'),
          null,
        );
  });

  group('liveVehiclesOnlyForTrip on', () {
    testWidgets('switch on, no trip: no polling and no bus drawn', (
      tester,
    ) async {
      final h = await _pumpHome(tester, config: _tripOnly);

      expect(h.realtime.startCalls, 0);
      expect(h.map.drawnVehicleIds, isNull);
    });

    testWidgets('a trip is selected: polling starts once and only the '
        "trip's bus is drawn", (tester) async {
      final h = await _pumpHome(tester, config: _tripOnly);

      await _searchTrip(tester, h.cubit);

      expect(h.realtime.startCalls, 1);
      expect(h.map.drawnVehicleIds, {'bus-7'});
    });

    testWidgets('the trip is cleared: polling stops and the buses go', (
      tester,
    ) async {
      final h = await _pumpHome(tester, config: _tripOnly, restored: true);
      expect(h.map.drawnVehicleIds, {'bus-7'});

      await h.cubit.clearPlan();
      await _pumpFrames(tester);

      expect(h.realtime.stopCalls, 1);
      expect(h.map.drawnVehicleIds, isNull);
    });

    testWidgets('a plan restored after the provider is wired starts polling '
        'when it lands', (tester) async {
      final h = await _pumpHome(
        tester,
        config: _tripOnly,
        restored: true,
        gateRestore: true,
      );
      expect(h.realtime.startCalls, 0, reason: 'no trip yet at wiring time');

      h.repository.gate!.complete();
      await _pumpFrames(tester);

      expect(h.realtime.startCalls, 1);
      expect(h.map.drawnVehicleIds, {'bus-7'});
    });
  });

  group('liveVehiclesOnlyForTrip not passed (default)', () {
    test('defaults to false', () {
      expect(const HomeScreenConfig().liveVehiclesOnlyForTrip, isFalse);
    });

    testWidgets('switch on, no trip: polls and draws the whole fleet', (
      tester,
    ) async {
      final h = await _pumpHome(
        tester,
        config: const HomeScreenConfig(liveVehiclesInitiallyEnabled: true),
      );

      expect(h.realtime.startCalls, 1);
      expect(h.map.drawnVehicleIds, {'bus-7', 'bus-9'});
    });

    testWidgets('selecting and clearing a trip keeps the single poller '
        'running', (tester) async {
      final h = await _pumpHome(
        tester,
        config: const HomeScreenConfig(liveVehiclesInitiallyEnabled: true),
      );

      await _searchTrip(tester, h.cubit);
      await h.cubit.clearPlan();
      await _pumpFrames(tester);

      expect(h.realtime.startCalls, 1);
      expect(h.realtime.stopCalls, 0);
      expect(h.map.drawnVehicleIds, {'bus-7', 'bus-9'});
    });
  });
}

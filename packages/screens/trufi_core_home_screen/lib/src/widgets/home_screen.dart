import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:trufi_core_base_widgets/trufi_core_base_widgets.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart'
    hide ITrufiMapEngine;
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_poi_layers/trufi_core_poi_layers.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart' as routing;
import 'package:trufi_core_routing_ui/trufi_core_routing_ui.dart'
    show parseGtfsColor;
import 'package:trufi_core_saved_places/trufi_core_saved_places.dart';
import 'package:trufi_core_search_locations/trufi_core_search_locations.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';

import '../../l10n/home_screen_localizations.dart';
import '../config/home_screen_config.dart';
import 'live_vehicle_info_panel.dart';
import 'poi_compact_card.dart';
import 'live_vehicles_settings_section.dart';
import '../cubit/route_planner_cubit.dart';
import '../cubit/vehicle_eta_cubit.dart';
import '../models/route_planner_state.dart';
import '../services/coordinate_address.dart';
import '../services/share_route_service.dart';
import 'eta_refresh_button.dart';
import 'itinerary_list.dart';
import 'routing_settings_sheet.dart';
import 'save_route_button.dart';

/// Main home screen widget with route planning functionality.
class HomeScreen extends StatefulWidget {
  /// Callback when menu button is pressed.
  final VoidCallback onMenuPressed;

  /// Configuration for the home screen.
  final HomeScreenConfig config;

  /// Callback when itinerary details are requested.
  final void Function(routing.Itinerary itinerary)? onItineraryDetails;

  /// Callback when navigation is started for an itinerary.
  /// Receives the BuildContext, itinerary, and LocationService so the caller
  /// can show the navigation screen using the same location service.
  final void Function(
    BuildContext context,
    routing.Itinerary itinerary,
    LocationService locationService,
  )?
  onStartNavigation;

  /// Callback when a transit route badge is tapped in itinerary details.
  /// Provides the route code to allow navigation to route details screen.
  final void Function(BuildContext context, String routeCode)? onRouteTap;

  /// Handler of the "Lines along `<street>`" row in the search screen's
  /// corners list (trufi-sanaa#20); null hides the row.
  final LinesAlongStreetCallback? onLinesAlongStreet;

  const HomeScreen({
    super.key,
    required this.onMenuPressed,
    required this.config,
    this.onItineraryDetails,
    this.onStartNavigation,
    this.onRouteTap,
    this.onLinesAlongStreet,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  /// Per-field monotonic tokens so only the LATEST map-picked point for
  /// EACH field applies its reverse-geocode result — two quick long-presses
  /// on the same field no longer race (last-to-resolve used to win), while
  /// an origin pick followed by a quick destination pick keeps both.
  int _originResolveSeq = 0;
  int _destinationResolveSeq = 0;

  TrufiMapController? _mapController;
  FitCameraUtil? _fitCameraUtil;

  bool _customLayersInitialized = false;
  bool _viewportReady = false;
  List<LatLng>? _pendingFitPoints;
  bool _needsRouteRefresh = false;

  // Declarative layer state
  TrufiCameraPosition? _initialCamera;
  TrufiCameraPosition? _cameraTarget; // Driven camera position (for fit/move)
  TrufiCameraPosition? _currentCamera; // Last reported camera position
  List<TrufiMarker> _routeMarkers = const [];
  List<TrufiLine> _routeLines = const [];
  List<TrufiMarker> _locationMarkers = const [];
  List<TrufiMarker> _myLocationMarkers = const [];
  bool _outOfFocus = false;

  // GPS location service
  final LocationService _locationService = LocationService();
  bool _isLocating = false;

  final DraggableScrollableController _sheetController =
      DraggableScrollableController();

  // Sheet snap positions
  static const double _sheetMinHeightPx = 240;
  static const double _sheetMidSize = 0.35;
  static const double _sheetMaxSize = 0.85;
  double _cachedSheetMinSize = 0.15;

  // Deep link handling
  SharedRouteNotifier? _sharedRouteNotifier;

  // Live vehicles (GTFS-RT). These are fully owned by HomeScreen so any deploy
  // that provides a `realtimeVehiclesProvider` in its config gets the toggle UI
  // and map rendering "for free" — no controller/notifier plumbing required in
  // the consuming app.
  static const _liveVehiclesStorageKey = 'trufi_live_vehicles_enabled';
  final ValueNotifier<bool> _liveVehiclesEnabled = ValueNotifier<bool>(false);
  final StorageService _liveVehiclesStorage = SharedPreferencesStorage();
  List<VehiclePosition> _liveVehicles = const [];
  routing.Itinerary? _liveFilterItinerary;
  StreamSubscription<List<VehiclePosition>>? _liveVehiclesSub;
  bool _livePollingActive = false;

  routing.RoutingEngineManager? _routingEngineManager;
  RealtimeVehiclesProvider? _realtimeVehiclesProvider;

  /// Read in [didChangeDependencies]: [_rewireVehicleEta] also runs from the
  /// engine manager's notifications, where `context` may be deactivated.
  VehicleEtaCubit? _vehicleEtaCubit;

  /// Last plan handed to the [VehicleEtaCubit]. `Plan` has no `==` and
  /// `RoutePlannerCubit` only creates a new object per fetch/restore, so
  /// identity tells "new plan" from "same plan, other itinerary selected".
  routing.Plan? _lastEtaPlan;

  @override
  void initState() {
    super.initState();
    // Listen to location updates
    _locationService.addListener(_onLocationUpdate);
    // Listen to POI selection changes
    widget.config.poiLayersManager?.addListener(_onPOISelectionChanged);
    // Deploy-chosen initial state, set BEFORE the listener is attached so it
    // is not persisted as a user choice; a saved user preference (restored
    // below) still wins over it.
    _liveVehiclesEnabled.value = widget.config.liveVehiclesInitiallyEnabled;
    _liveVehiclesEnabled.addListener(_onLiveVehiclesEnabledChanged);
    _restoreLiveVehiclesToggle();
    // A plan restored by RoutePlannerCubit.initialize() can land in the
    // state before the BlocConsumer listener attaches; sync the ETAs once
    // after the first frame so a restored plan gets its badges too.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncVehicleEtas(context.read<RoutePlannerCubit>().state);
    });
  }

  /// Keeps the optional [VehicleEtaCubit] in step with the plan (#1004): a
  /// new plan loads ETAs for its first boarding vehicles, clearing the plan
  /// clears them, selecting another itinerary of the same plan does nothing.
  void _syncVehicleEtas(RoutePlannerState state) {
    if (identical(state.plan, _lastEtaPlan)) return;
    _lastEtaPlan = state.plan;
    final etaCubit = context.read<VehicleEtaCubit?>();
    if (etaCubit == null) return;
    final plan = state.plan;
    final origin = state.fromPlace?.latLng;
    if (plan == null || !plan.hasItineraries || origin == null) {
      etaCubit.clear();
      return;
    }
    etaCubit.loadForPlan(plan, origin);
  }

  Future<void> _restoreLiveVehiclesToggle() async {
    try {
      await _liveVehiclesStorage.initialize();
      final saved = await _liveVehiclesStorage.readBool(
        _liveVehiclesStorageKey,
      );
      if (!mounted || saved == null) return;
      if (_liveVehiclesEnabled.value != saved) {
        _liveVehiclesEnabled.value = saved;
      }
    } catch (_) {
      // Best-effort: if storage fails, keep the deploy-configured default.
    }
  }

  void _onPOISelectionChanged() {
    if (mounted) setState(() {});
  }

  /// Rebuilds the live-vehicles wiring when the currently-selected routing
  /// engine changes. Cancels any previous subscription and, if the new engine
  /// exposes a [RealtimeVehiclesProvider], subscribes to its stream.
  void _rewireRealtimeVehicles(RealtimeVehiclesProvider? provider) {
    if (identical(provider, _realtimeVehiclesProvider)) return;

    _liveVehiclesSub?.cancel();
    _liveVehiclesSub = null;
    _realtimeVehiclesProvider?.stop();
    _livePollingActive = false;
    _liveVehicles = const [];

    _realtimeVehiclesProvider = provider;
    if (provider == null) {
      if (mounted) setState(() {});
      return;
    }

    _liveVehicles = provider.latest;
    _liveVehiclesSub = provider.positionsStream.listen((positions) {
      if (!mounted) return;
      setState(() => _liveVehicles = positions);
    });
    _syncLivePolling();
    if (mounted) setState(() {});
  }

  /// Polls the fleet while the layer switch is on and, with
  /// [HomeScreenConfig.liveVehiclesOnlyForTrip], a trip is selected.
  /// Idempotent: starts or stops the provider only when that rule flips.
  void _syncLivePolling() {
    final realtime = _realtimeVehiclesProvider;
    if (realtime == null) return;
    final shouldPoll =
        _liveVehiclesEnabled.value &&
        (!widget.config.liveVehiclesOnlyForTrip ||
            _liveFilterItinerary != null);
    if (shouldPoll == _livePollingActive) return;
    _livePollingActive = shouldPoll;
    if (shouldPoll) {
      realtime.start();
    } else {
      realtime.stop();
      _liveVehicles = const [];
    }
  }

  void _onRoutingEngineChanged() {
    _rewireRealtimeVehicles(
      _routingEngineManager?.currentEngine.realtimeVehiclesProvider,
    );
    _rewireVehicleEta();
  }

  /// The ETA badges follow the selected engine's telemetry (#1018); the
  /// config's provider, if any, is the legacy override for apps that wire
  /// one source for every engine.
  ///
  /// Runs on every engine change, not only for a restored plan. The routing
  /// settings sheet applies an engine as soon as its card is tapped, so
  /// with a live plan this asks the NEW engine about the plan the OLD one
  /// computed; "Apply" then re-plans and [_syncVehicleEtas] asks again.
  /// Known double request: the ids keep the newest answer, the first
  /// snapshot is just wasted. Closing the sheet without "Apply" leaves one
  /// engine's plan with another engine's badges — consistent with the
  /// engine the rider selected. Skipping the first request needs the plan
  /// to carry the engine that produced it (follow-up).
  void _rewireVehicleEta() {
    _vehicleEtaCubit?.useProvider(
      widget.config.vehicleEtaProvider ??
          _routingEngineManager?.currentEngine.vehicleEtaProvider,
    );
  }

  void _onLiveVehiclesEnabledChanged() {
    _liveVehiclesStorage.writeBool(
      _liveVehiclesStorageKey,
      _liveVehiclesEnabled.value,
    );
    if (_realtimeVehiclesProvider == null) return;
    _syncLivePolling();
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Keep the plan cubit's language current so server-produced texts
    // (alerts, instruction street names) come back in the rider's
    // language (#945). Locale is an inherited dependency, so this fires
    // again whenever the user switches languages.
    // OTP's GraphQL `locale` argument is a two-letter ISO 639-1 code —
    // send `languageCode`, not the full tag ('es', never 'es-BO').
    context.read<RoutePlannerCubit>().updateLocale(
      Localizations.localeOf(context).languageCode,
    );
    // Listen to shared route notifier for deep links
    _setupSharedRouteListener();
    // Parse URL parameters on first load (web only)
    _parseUrlAndSetPlaces();
    // Wire the realtime-vehicles provider from the currently-active routing
    // engine. Re-wires automatically when the user switches engines.
    _vehicleEtaCubit = context.read<VehicleEtaCubit?>();
    final manager = context.read<routing.RoutingEngineManager?>();
    if (_routingEngineManager != manager) {
      _routingEngineManager?.removeListener(_onRoutingEngineChanged);
      _routingEngineManager = manager;
      _routingEngineManager?.addListener(_onRoutingEngineChanged);
      _rewireRealtimeVehicles(manager?.currentEngine.realtimeVehiclesProvider);
      _rewireVehicleEta();
    }
  }

  @override
  void deactivate() {
    // Mark that we need to refresh the route when returning
    _needsRouteRefresh = true;
    super.deactivate();
  }

  void _setupSharedRouteListener() {
    // Try to get SharedRouteNotifier from context (it may not be available)
    try {
      final notifier = context.read<SharedRouteNotifier>();
      if (_sharedRouteNotifier != notifier) {
        _sharedRouteNotifier?.removeListener(_onSharedRouteChanged);
        _sharedRouteNotifier = notifier;
        _sharedRouteNotifier!.addListener(_onSharedRouteChanged);
        // Check if there's already a pending route
        _onSharedRouteChanged();
      }
    } catch (_) {
      // SharedRouteNotifier not available (deep links not configured)
    }
  }

  Future<void> _onSharedRouteChanged() async {
    final route = _sharedRouteNotifier?.pendingRoute;
    if (route == null) return;

    // Clear the pending route immediately to prevent duplicate handling
    _sharedRouteNotifier!.clearPendingRoute();

    // Set origin and destination from the shared route
    final cubit = context.read<RoutePlannerCubit>();

    final fromPlace = TrufiLocation(
      description: route.fromName,
      latitude: route.fromLat,
      longitude: route.fromLng,
    );

    final toPlace = TrufiLocation(
      description: route.toName,
      latitude: route.toLat,
      longitude: route.toLng,
    );

    // Await the place updates before fetching: setFromPlace/setToPlace emit
    // their state asynchronously, and fetchPlan bails out early when
    // fromPlace/toPlace are still null. Without awaiting, the shared link
    // populated the fields but never planned the trip.
    await cubit.setFromPlace(fromPlace);
    await cubit.setToPlace(toPlace);
    await cubit.fetchPlan(selectedItineraryIndex: route.selectedItineraryIndex);
  }

  // ============================================================
  // URL State Sync (Web)
  // ============================================================

  TrufiLocation? _lastUrlFrom;
  TrufiLocation? _lastUrlTo;
  TimeMode? _lastUrlTimeMode;
  DateTime? _lastUrlDateTime;
  int? _lastUrlRouteIndex;
  bool _urlParsed = false;
  bool _showDetailOnLoad = false;

  /// Updates the URL with current state (web only).
  void _updateUrlWithState(RoutePlannerState state) {
    if (!kIsWeb) return;

    // Only sync the URL while the user is actually on the home route.
    // Without this guard, a plan that resolves after the user has
    // navigated away (e.g. to /routes) would replace the current
    // location back to '/?from_lat=...&to_lat=...', yanking them
    // out of the screen they switched to.
    //
    // Use the router's actual current URL (not GoRouterState.of(context),
    // which can return the route this widget was originally built under
    // even after the user has navigated elsewhere within a ShellRoute).
    final router = GoRouter.of(context);
    final currentPath = router.routeInformationProvider.value.uri.path;
    if (currentPath != '/') return;

    final from = state.fromPlace;
    final to = state.toPlace;

    // Get current time settings from state
    final currentTimeMode = state.timeMode;
    final currentDateTime = state.dateTime;

    // Calculate selected itinerary index
    int? routeIndex;
    if (state.selectedItinerary != null && state.plan?.itineraries != null) {
      routeIndex = state.plan!.itineraries!.indexOf(state.selectedItinerary!);
      if (routeIndex < 0) routeIndex = null;
    }

    // Skip if nothing has changed
    final placesChanged = _lastUrlFrom != from || _lastUrlTo != to;
    final timeChanged =
        _lastUrlTimeMode != currentTimeMode ||
        _lastUrlDateTime != currentDateTime;
    final routeChanged = _lastUrlRouteIndex != routeIndex;
    if (!placesChanged && !timeChanged && !routeChanged) return;

    // Update tracking variables
    _lastUrlFrom = from;
    _lastUrlTo = to;
    _lastUrlTimeMode = currentTimeMode;
    _lastUrlDateTime = currentDateTime;
    _lastUrlRouteIndex = routeIndex;

    // Build query parameters
    final params = <String, String>{};
    if (from != null) {
      params['from_lat'] = from.latitude.toStringAsFixed(6);
      params['from_lng'] = from.longitude.toStringAsFixed(6);
      if (from.description.isNotEmpty) {
        params['from_name'] = from.description;
      }
    }
    if (to != null) {
      params['to_lat'] = to.latitude.toStringAsFixed(6);
      params['to_lng'] = to.longitude.toStringAsFixed(6);
      if (to.description.isNotEmpty) {
        params['to_name'] = to.description;
      }
    }

    // Add time settings
    params['time_mode'] = currentTimeMode.name;
    if (currentTimeMode != TimeMode.leaveNow && currentDateTime != null) {
      params['time'] = currentDateTime.millisecondsSinceEpoch.toString();
    }

    // Add selected route index
    if (routeIndex != null && routeIndex >= 0) {
      params['route'] = routeIndex.toString();
    }

    // Update URL without navigation
    try {
      final uri = Uri(
        path: '/',
        queryParameters: params.isEmpty ? null : params,
      );
      GoRouter.of(context).replace(uri.toString());
    } catch (e) {
      debugPrint('HomeScreen: Error updating URL: $e');
    }
  }

  /// Parses URL parameters and sets places (web only, called once on init).
  Future<void> _parseUrlAndSetPlaces() async {
    if (!kIsWeb || _urlParsed) return;
    _urlParsed = true;

    try {
      final routerState = GoRouterState.of(context);
      final params = routerState.uri.queryParameters;

      if (params.isEmpty) return;

      final cubit = context.read<RoutePlannerCubit>();

      // Parse and apply time settings first
      final timeModeStr = params['time_mode'];
      if (timeModeStr != null) {
        final timeMode = TimeMode.values.firstWhere(
          (m) => m.name == timeModeStr,
          orElse: () => TimeMode.leaveNow,
        );
        cubit.setTimeMode(timeMode);

        // Parse datetime if not leaveNow
        if (timeMode != TimeMode.leaveNow) {
          final timeMs = int.tryParse(params['time'] ?? '');
          if (timeMs != null) {
            cubit.setDateTime(DateTime.fromMillisecondsSinceEpoch(timeMs));
          }
        }
      }

      // Resolved before the awaits below so no BuildContext use crosses
      // an async gap.
      final l10n = HomeScreenLocalizations.of(context);

      // Parse origin
      final fromLat = double.tryParse(params['from_lat'] ?? '');
      final fromLng = double.tryParse(params['from_lng'] ?? '');
      if (fromLat != null && fromLng != null) {
        final fromPlace = TrufiLocation(
          description: params['from_name'] ?? l10n.placeOrigin,
          latitude: fromLat,
          longitude: fromLng,
        );
        await cubit.setFromPlace(fromPlace);
        _lastUrlFrom = fromPlace;
      }

      // Parse destination
      final toLat = double.tryParse(params['to_lat'] ?? '');
      final toLng = double.tryParse(params['to_lng'] ?? '');
      if (toLat != null && toLng != null) {
        final toPlace = TrufiLocation(
          description: params['to_name'] ?? l10n.placeDestination,
          latitude: toLat,
          longitude: toLng,
        );
        await cubit.setToPlace(toPlace);
        _lastUrlTo = toPlace;
      }

      // Parse route index (selected itinerary)
      final routeIndex = int.tryParse(params['route'] ?? '');

      // Fetch plan if both are set
      if (fromLat != null &&
          fromLng != null &&
          toLat != null &&
          toLng != null) {
        // If a route index is specified, show details on load
        if (routeIndex != null && routeIndex >= 0) {
          _showDetailOnLoad = true;
        }
        await cubit.fetchPlan(selectedItineraryIndex: routeIndex);
      }
    } catch (e) {
      debugPrint('HomeScreen: Error parsing URL: $e');
    }
  }

  /// Attempts to start GPS tracking automatically on app start.
  /// Silently fails if permissions are not granted - user can enable via button.
  Future<void> _tryAutoStartTracking() async {
    final status = await _locationService.checkPermission();
    if (status == LocationPermissionStatus.granted) {
      final started = await _locationService.startTracking();
      if (started && mounted) {
        // Get initial location to show marker immediately
        final location = _locationService.currentLocation;
        if (location != null) {
          final position = LatLng(location.latitude, location.longitude);
          _updateMyLocationMarkers(position, location.accuracy);
          if (!_isInServiceArea(location.latitude, location.longitude)) {
            _showOutsideServiceAreaMessage();
          }
        }
      }
    }
  }

  void _initializeIfNeeded(
    BuildContext context,
    MapEngineManager mapEngineManager,
  ) {
    if (_mapController == null) {
      _initialCamera = TrufiCameraPosition(
        target: mapEngineManager.defaultCenter,
        zoom: mapEngineManager.defaultZoom,
      );
      _mapController = TrufiMapController();
      _fitCameraUtil = FitCameraUtil(padding: const EdgeInsets.all(40));

      // Create custom layers if provided in config
      if (widget.config.customMapLayers != null) {
        final layers = widget.config.customMapLayers!(_mapController!);
        debugPrint('Custom layers initialized: ${layers.length} layers');
        _customLayersInitialized = true;
      }

      // Initialize custom map layers if provided in config
      _tryInitializeCustomMapLayers();

      // Try to start GPS tracking now that map controller is ready
      _tryAutoStartTracking();
    }
  }

  /// Initialize custom map layers from config if provided.
  void _tryInitializeCustomMapLayers() {
    // Skip if already initialized via customMapLayers callback
    if (_customLayersInitialized) return;

    final poiManager = widget.config.poiLayersManager;
    if (poiManager != null) {
      poiManager.initializeLayers(_mapController);
      _customLayersInitialized = true;
      debugPrint('POI layers initialized');
    }
  }

  @override
  void dispose() {
    _sharedRouteNotifier?.removeListener(_onSharedRouteChanged);
    _locationService.removeListener(_onLocationUpdate);
    widget.config.poiLayersManager?.removeListener(_onPOISelectionChanged);
    _routingEngineManager?.removeListener(_onRoutingEngineChanged);
    _liveVehiclesEnabled.removeListener(_onLiveVehiclesEnabledChanged);
    _liveVehiclesSub?.cancel();
    _realtimeVehiclesProvider?.stop();
    _liveVehiclesEnabled.dispose();
    _locationService.dispose();
    _sheetController.dispose();
    super.dispose();
  }

  /// Called when location updates from the GPS tracking
  void _onLocationUpdate() {
    if (!mounted) return;

    final location = _locationService.currentLocation;
    if (location != null) {
      final position = LatLng(location.latitude, location.longitude);

      // Update my location marker on map
      _updateMyLocationMarkers(position, location.accuracy);

      // Force rebuild to update UI (e.g., location button icon)
      setState(() {});
    }
  }

  /// Updates my-location markers declaratively.
  void _updateMyLocationMarkers(LatLng position, double? accuracy) {
    final markers = <TrufiMarker>[];

    // Add accuracy circle if available (scales with zoom using metersRadius)
    if (accuracy != null && accuracy > 0) {
      markers.add(
        TrufiMarker(
          id: 'my-location-accuracy',
          position: position,
          widget: const _MyLocationAccuracyCircle(),
          metersRadius: accuracy,
        ),
      );
    }

    // Add the blue dot marker (fixed size in pixels)
    markers.add(
      TrufiMarker(
        id: 'my-location-dot',
        position: position,
        widget: const _MyLocationMarker(),
        size: const Size(24, 24),
        layerLevel: 1,
        allowOverlap: true,
      ),
    );

    setState(() {
      _myLocationMarkers = markers;
    });
  }

  /// Expand sheet when results are available
  void _expandSheetIfNeeded(RoutePlannerState state) {
    if (!_sheetController.isAttached) return;

    if (state.plan != null && state.plan!.hasItineraries) {
      // Animate to mid position when results arrive
      if (_sheetController.size < _sheetMidSize) {
        _sheetController.animateTo(
          _sheetMidSize,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  Future<SearchLocation?> _showSearchScreen({required bool isOrigin}) async {
    final l10n = HomeScreenLocalizations.of(context);

    // Try to get SavedPlacesCubit from context if available
    MyPlacesProvider? myPlacesProvider;
    try {
      final cubit = context.read<SavedPlacesCubit>();
      myPlacesProvider = SavedPlacesCubitProvider(cubit);
    } catch (_) {
      // SavedPlacesCubit not available, will use myPlaces list instead
    }

    final mapEngineManager = MapEngineManager.read(context);
    final defaultCenter = mapEngineManager.defaultCenter;

    // Get search service from SearchLocationsCubit
    final searchLocationsCubit = context.read<SearchLocationsCubit>();

    return Navigator.push<SearchLocation>(
      context,
      MaterialPageRoute(
        builder: (context) => LocationSearchScreen(
          isOrigin: isOrigin,
          searchService: searchLocationsCubit.searchLocationService,
          myPlaces: widget.config.myPlaces,
          myPlacesProvider: myPlacesProvider,
          onLinesAlongStreet: widget.onLinesAlongStreet,
          configuration: LocationSearchScreenConfiguration(
            originHintText: l10n.searchOrigin,
            destinationHintText: l10n.searchDestination,
            yourLocationText: l10n.yourLocation,
            chooseOnMapText: l10n.chooseOnMap,
          ),
          onYourLocation: () async {
            // Fast path: reuse a fresh location when the map is already tracking.
            if (_locationService.isTracking &&
                _locationService.currentLocation != null) {
              final loc = _locationService.currentLocation!;
              return SearchLocation(
                id: 'current_location',
                displayName: l10n.yourLocation,
                latitude: loc.latitude,
                longitude: loc.longitude,
              );
            }

            var status = await _locationService.checkPermission();

            if (status == LocationPermissionStatus.denied) {
              status = await _locationService.requestPermission();
            }

            if (status == LocationPermissionStatus.deniedForever) {
              if (mounted) _showPermissionDeniedDialog();
              return null;
            }

            if (status == LocationPermissionStatus.serviceDisabled) {
              if (mounted) _showLocationDisabledDialog();
              return null;
            }

            if (status != LocationPermissionStatus.granted) {
              return null;
            }

            try {
              final location = await _locationService.getCurrentLocation(
                timeout: const Duration(seconds: 10),
              );
              if (location != null) {
                return SearchLocation(
                  id: 'current_location',
                  displayName: l10n.yourLocation,
                  latitude: location.latitude,
                  longitude: location.longitude,
                );
              }
            } catch (_) {
              // Timeout or geolocator failure — fall through to null so the
              // user stays on the search screen instead of being silently
              // teleported to the city's default center.
            }

            return null;
          },
          onChooseOnMap: () async {
            final result = await Navigator.push<MapLocationResult>(
              context,
              MaterialPageRoute(
                builder: (context) => ChooseOnMapScreen(
                  configuration: ChooseOnMapConfiguration(
                    title: l10n.chooseOnMap,
                    initialLatitude: defaultCenter.latitude,
                    initialLongitude: defaultCenter.longitude,
                    initialZoom: widget.config.chooseLocationZoom,
                    confirmButtonText: l10n.confirmLocation,
                  ),
                ),
              ),
            );

            if (result != null) {
              return await _resolvePickedLocation(
                result.latitude,
                result.longitude,
              );
            }
            return null;
          },
        ),
      ),
    );
  }

  Future<void> _onOriginSelected(SearchLocation location) async {
    final cubit = context.read<RoutePlannerCubit>();
    await cubit.setFromPlace(_searchLocationToTrufiLocation(location));
    _fetchPlanIfReady();
    unawaited(_completeCoordinateAddress(location));
  }

  Future<void> _onDestinationSelected(SearchLocation location) async {
    final cubit = context.read<RoutePlannerCubit>();
    await cubit.setToPlace(_searchLocationToTrufiLocation(location));
    _fetchPlanIfReady();
    unawaited(_completeCoordinateAddress(location));
  }

  /// A "Go to lat, lon" row chosen before its reverse geocode answered pops
  /// without an address (#1023). Resolve it here, after the plan request is
  /// on its way, and store it on whichever field still holds that same bare
  /// pair (origin, destination, or both after a swap); the plan is untouched
  /// (setFromPlace/setToPlace only emit the place).
  Future<void> _completeCoordinateAddress(SearchLocation location) async {
    if (!isBareCoordinateLocation(location)) return;
    // _showSearchScreen already read the cubit: no SearchLocation pops in an
    // app without one.
    final geocoder = context.read<SearchLocationsCubit>();
    final address = await resolveCoordinateAddress(
      geocoder,
      location.latitude,
      location.longitude,
    );
    if (address == null || !mounted) return;
    final cubit = context.read<RoutePlannerCubit>();
    bool stillBare(TrufiLocation? place) =>
        place != null &&
        place.description == location.displayName &&
        place.latitude == location.latitude &&
        place.longitude == location.longitude &&
        (place.address == null || place.address!.isEmpty);
    TrufiLocation resolved(TrufiLocation place) => TrufiLocation(
      description: place.description,
      latitude: place.latitude,
      longitude: place.longitude,
      address: address,
    );
    // The user moved on, or something else filled the address: nothing to do.
    final from = cubit.state.fromPlace;
    if (stillBare(from)) await cubit.setFromPlace(resolved(from!));
    final to = cubit.state.toPlace;
    if (stillBare(to)) await cubit.setToPlace(resolved(to!));
  }

  Future<void> _onSwapLocations() async {
    final cubit = context.read<RoutePlannerCubit>();
    await cubit.swapLocations();
    _fetchPlanIfReady();
  }

  void _onReset() {
    final cubit = context.read<RoutePlannerCubit>();
    cubit.reset();
    _clearRouteFromMap();
  }

  void _onClearLocation({required bool isOrigin}) {
    final cubit = context.read<RoutePlannerCubit>();
    if (isOrigin) {
      cubit.resetFromPlace();
    } else {
      cubit.resetToPlace();
    }
    cubit.clearPlan();
    _clearRouteFromMap();
  }

  /// Whether the search bar carries the route-settings (tune) button.
  ///
  /// The sheet it opens holds two things: a selector between engines and the
  /// current engine's preferences. With a single engine that has nothing to
  /// configure (an offline-only app on the local Trufi planner) both are
  /// empty and the button only leads to an "Apply" with no effect
  /// (trufi-sanaa#23), so the bar is built without it. No rebuild is needed
  /// when the engine changes: that can only happen with several engines,
  /// where the selector alone keeps the button.
  bool get _showRoutingSettings {
    final manager = _routingEngineManager;
    if (manager == null) return false;
    return manager.hasMultipleEngines ||
        manager.currentEngine.hasConfigurablePreferences;
  }

  Future<void> _onRoutingSettings() async {
    final shouldRefetch = await showRoutingSettingsSheet(context);
    if (shouldRefetch == true) {
      _fetchPlanIfReady();
    }
  }

  /// True when [a] and [b] differ in nothing but the places' addresses
  /// (TrufiLocation equality already ignores the address).
  static bool _onlyAddressesChanged(RoutePlannerState a, RoutePlannerState b) =>
      a.fromPlace == b.fromPlace &&
      a.toPlace == b.toPlace &&
      a.plan == b.plan &&
      a.selectedItinerary == b.selectedItinerary &&
      a.isLoading == b.isLoading &&
      a.error == b.error &&
      a.timeMode == b.timeMode &&
      a.dateTime == b.dateTime;

  void _fetchPlanIfReady() {
    final cubit = context.read<RoutePlannerCubit>();
    if (cubit.state.isPlacesDefined) {
      cubit.fetchPlan();
    }
  }

  void _clearRouteFromMap() {
    setState(() {
      _routeMarkers = const [];
      _routeLines = const [];
      _liveFilterItinerary = null;
    });
    _syncLivePolling();
  }

  void _updateLocationMarkers(RoutePlannerState state) {
    // Don't show location markers when we have a route (route has its own markers)
    if (state.selectedItinerary != null) {
      if (_locationMarkers.isNotEmpty) {
        setState(() {
          _locationMarkers = const [];
        });
      }
      return;
    }

    final markers = <TrufiMarker>[];

    if (state.fromPlace != null) {
      markers.add(
        TrufiMarker(
          id: 'origin-preview',
          position: LatLng(
            state.fromPlace!.latitude,
            state.fromPlace!.longitude,
          ),
          widget: const _OriginMarker(),
          size: const Size(24, 24),
        ),
      );
    }

    if (state.toPlace != null) {
      markers.add(
        TrufiMarker(
          id: 'destination-preview',
          position: LatLng(state.toPlace!.latitude, state.toPlace!.longitude),
          widget: const _DestinationMarker(),
          size: const Size(32, 32),
          alignment: Alignment.topCenter,
        ),
      );
    }

    setState(() {
      _locationMarkers = markers;
    });
  }

  void _updateRouteOnMap(routing.Itinerary? itinerary) {
    if (itinerary == null) {
      _clearRouteFromMap();
      return;
    }

    final markers = <TrufiMarker>[];
    final lines = <TrufiLine>[];
    final allPoints = <LatLng>[];

    // Add legs with improved styling
    for (int i = 0; i < itinerary.legs.length; i++) {
      final leg = itinerary.legs[i];
      if (leg.decodedPoints.isEmpty) continue;

      allPoints.addAll(leg.decodedPoints);

      // Determine color based on leg type
      final Color color;
      final double lineWidth;
      final bool useDots;

      if (leg.transitLeg) {
        // Transit legs use the GTFS route color; without one, fall back to
        // the app's brand color instead of a blue that reads exactly like
        // the my-location dot (#930).
        color = _parseColor(
          leg.routeColor,
          fallback: Theme.of(context).colorScheme.primary,
        );
        lineWidth = 6;
        useDots = false;
      } else if (leg.transportMode == routing.TransportMode.bicycle) {
        // Bicycle legs are green
        color = const Color(0xFF4CAF50);
        lineWidth = 5;
        useDots = false;
      } else {
        // Walking legs are grey with dots
        color = Colors.grey;
        lineWidth = 4;
        useDots = true;
      }

      // Add route line
      lines.add(
        TrufiLine(
          id: 'leg-$i-${leg.startTime.millisecondsSinceEpoch}',
          position: leg.decodedPoints,
          color: color,
          lineWidth: lineWidth,
          activeDots: useDots,
        ),
      );

      // Add route label at midpoint for transit legs
      if (leg.transitLeg && leg.decodedPoints.length > 1) {
        final routeName = leg.shortName ?? leg.route?.shortName ?? '';
        final midIndex = leg.decodedPoints.length ~/ 2;
        final midPoint = leg.decodedPoints[midIndex];
        final modeIcon = _getModeIcon(leg.transportMode);

        markers.add(
          TrufiMarker(
            id: 'transit-label-$i',
            position: midPoint,
            widget: _TransitRouteLabel(
              color: color,
              routeName: routeName,
              icon: modeIcon,
              textColor: parseGtfsColor(leg.routeTextColor),
            ),
            size: const Size(90, 28),
            layerLevel: 2,
            allowOverlap: true,
          ),
        );

        // Boarding stop marker (where you get on)
        if (leg.fromPlace != null) {
          markers.add(
            TrufiMarker(
              id: 'boarding-$i',
              position: leg.fromPlace!.latLng,
              widget: _TransitStopMarker(color: color, isBoarding: true),
              size: const Size(20, 20),
              layerLevel: 2,
              allowOverlap: true,
            ),
          );
        }

        // Alighting stop marker (where you get off)
        if (leg.toPlace != null) {
          markers.add(
            TrufiMarker(
              id: 'alighting-$i',
              position: leg.toPlace!.latLng,
              widget: _TransitStopMarker(color: color, isBoarding: false),
              size: const Size(20, 20),
              layerLevel: 2,
              allowOverlap: true,
            ),
          );
        }
      }

      // Add bicycle label at midpoint for bicycle legs
      if (leg.transportMode == routing.TransportMode.bicycle &&
          leg.decodedPoints.length > 1) {
        final midIndex = leg.decodedPoints.length ~/ 2;
        final midPoint = leg.decodedPoints[midIndex];
        final durationMin = leg.duration.inMinutes;

        markers.add(
          TrufiMarker(
            id: 'bike-label-$i',
            position: midPoint,
            widget: _TransitRouteLabel(
              color: color,
              routeName: '$durationMin\'',
              icon: Icons.directions_bike_rounded,
            ),
            size: const Size(90, 28),
            layerLevel: 2,
            allowOverlap: true,
          ),
        );
      }
    }

    if (allPoints.isNotEmpty) {
      // Add start marker (origin)
      markers.add(
        TrufiMarker(
          id: 'start-marker',
          position: allPoints.first,
          widget: const _OriginMarker(),
          size: const Size(24, 24),
          layerLevel: 3,
          allowOverlap: true,
        ),
      );

      // Add end marker (destination)
      markers.add(
        TrufiMarker(
          id: 'end-marker',
          position: allPoints.last,
          widget: const _DestinationMarker(),
          size: const Size(32, 32),
          alignment: Alignment.topCenter,
          layerLevel: 3,
          allowOverlap: true,
        ),
      );
    }

    setState(() {
      _routeMarkers = markers;
      _routeLines = lines;
      _liveFilterItinerary = itinerary;
    });
    _syncLivePolling();
  }

  /// Updates the fit camera with route points.
  /// Only fits camera when there's a route (itinerary), not for individual markers.
  void _updateFitCameraPoints(RoutePlannerState state) {
    // Only fit camera when there's a selected itinerary (route)
    // Don't auto-fit when just selecting origin/destination markers
    if (state.selectedItinerary == null) {
      _pendingFitPoints = null;
      _fitCameraUtil?.clearFitPoints();
      setState(() {
        _outOfFocus = false;
        _cameraTarget = null;
      });
      return;
    }

    final allPoints = <LatLng>[];
    for (final leg in state.selectedItinerary!.legs) {
      allPoints.addAll(leg.decodedPoints);
    }

    if (allPoints.isNotEmpty) {
      // Save points for when viewport is ready
      _pendingFitPoints = allPoints;
      if (_viewportReady) {
        _fitCameraToPoints(allPoints);
      }
    } else {
      _pendingFitPoints = null;
      _fitCameraUtil?.clearFitPoints();
      setState(() {
        _outOfFocus = false;
        _cameraTarget = null;
      });
    }
  }

  /// Compute and apply camera position to fit the given points.
  ///
  /// The fit only takes the bearing from the base camera — target and zoom
  /// come from the points and the viewport — so before the map has reported a
  /// camera the initial one is used instead of dropping the fit: a plan
  /// restored on a cold start lands before the map's first camera report and
  /// nothing replayed the fit afterwards (#995). The controlled camera set
  /// here is held by [TrufiMap] until its style has loaded (#946).
  void _fitCameraToPoints(List<LatLng> points) {
    final baseCamera = _currentCamera ?? _initialCamera;
    if (_fitCameraUtil == null || baseCamera == null) return;
    final newCam = _fitCameraUtil!.cameraForPoints(points, baseCamera);
    if (newCam != null) {
      setState(() {
        _cameraTarget = newCam;
        _outOfFocus = false;
      });
    }
  }

  /// Re-fit camera to the last set of points.
  void _reFitCamera() {
    if (_fitCameraUtil == null || _currentCamera == null) return;
    final newCam = _fitCameraUtil!.reFitCamera(_currentCamera!);
    if (newCam != null) {
      setState(() {
        _cameraTarget = newCam;
        _outOfFocus = false;
      });
    }
  }

  /// Called when the map reports a camera change.
  void _onCameraChanged(TrufiCameraPosition position) {
    _currentCamera = position;
    // Update out-of-focus state
    if (_fitCameraUtil != null && _pendingFitPoints != null) {
      final outOfFocus = _fitCameraUtil!.isOutOfFocus(position);
      if (outOfFocus != _outOfFocus) {
        setState(() {
          _outOfFocus = outOfFocus;
        });
      }
    }
    // Clear camera target after it's been applied so we don't keep re-driving
    if (_cameraTarget != null) {
      _cameraTarget = null;
    }
  }

  /// Moves the camera and records the destination in [_currentCamera].
  /// Programmatic moves suppress the map's onCameraChanged callback, so
  /// without this the recorded viewport goes stale and an engine switch
  /// right after (e.g. my-location → change map style) snaps back to the
  /// previous view (#902). For the same reason the controlled camera is
  /// dropped here: [_onCameraChanged] never runs for this move, so it would
  /// stay set to the route fit and the next rebuild (a GPS tick, the
  /// keyboard, a rotation) would hand it back to [TrufiMap], snapping the
  /// view away from the location the user asked for (#995).
  void _moveCameraTracked(TrufiCameraPosition position) {
    _currentCamera = position;
    _cameraTarget = null;
    _mapController?.moveCamera(position);
  }

  bool _isInServiceArea(double latitude, double longitude) {
    final area = widget.config.serviceArea;
    if (area == null) return true;
    return latitude >= area.southWest.latitude &&
        latitude <= area.northEast.latitude &&
        longitude >= area.southWest.longitude &&
        longitude <= area.northEast.longitude;
  }

  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _outsideAreaNotice;

  /// Centres the camera on a fix; false, without moving, when the fix lies
  /// outside the configured service area.
  bool _centerOnFix(double latitude, double longitude) {
    if (!_isInServiceArea(latitude, longitude)) return false;
    _outsideAreaNotice?.close();
    _moveCameraTracked(
      TrufiCameraPosition(target: LatLng(latitude, longitude), zoom: 16),
    );
    return true;
  }

  /// Returns the camera to the startup view through [_moveCameraTracked], so
  /// [_currentCamera] follows the move. Fitting the whole area zoomed out past
  /// the offline tiles and left the map empty (trufi-lima#12). [_initialCamera]
  /// holds the startup view, so a home disposed while its SnackBar was up
  /// reads nothing from its context.
  void _showServiceArea() => _moveCameraTracked(_initialCamera!);

  void _showOutsideServiceAreaMessage() {
    if (widget.config.serviceArea == null) return;
    final l10n = HomeScreenLocalizations.of(context);
    final name = widget.config.serviceAreaName;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    final notice = messenger.showSnackBar(
      SnackBar(
        // A SnackBar with an action persists by default.
        persist: false,
        content: Text(
          name == null
              ? l10n.outsideServiceAreaUnnamed
              : l10n.outsideServiceArea(name),
        ),
        action: SnackBarAction(
          label: name == null
              ? l10n.showServiceAreaUnnamed
              : l10n.showServiceArea(name),
          onPressed: _showServiceArea,
        ),
      ),
    );
    _outsideAreaNotice = notice;
    notice.closed.then((_) {
      if (_outsideAreaNotice == notice) _outsideAreaNotice = null;
    });
  }

  Future<void> _onMyLocationPressed() async {
    // If already tracking, just center the map on current location
    if (_locationService.isTracking) {
      final location = _locationService.currentLocation;
      if (location != null &&
          !_centerOnFix(location.latitude, location.longitude)) {
        _showOutsideServiceAreaMessage();
      }
      return;
    }

    if (_isLocating) return;

    setState(() => _isLocating = true);
    var outsideServiceArea = false;

    try {
      // Check permission first
      var status = await _locationService.checkPermission();

      if (status == LocationPermissionStatus.denied) {
        // Request permission
        status = await _locationService.requestPermission();
      }

      if (status == LocationPermissionStatus.granted) {
        // Fast path: center on last-known position instantly so the user gets
        // immediate feedback while the accurate fix is still being acquired.
        final lastKnown = await _locationService.getLastKnownLocation();
        if (lastKnown != null && mounted) {
          outsideServiceArea = !_centerOnFix(
            lastKnown.latitude,
            lastKnown.longitude,
          );
        }

        // Start tracking; this also captures an initial accurate position
        // into _locationService.currentLocation — no need to fetch it again.
        final started = await _locationService.startTracking();

        if (started && mounted) {
          final location = _locationService.currentLocation;
          if (location != null) {
            outsideServiceArea = !_centerOnFix(
              location.latitude,
              location.longitude,
            );
          }
        }
      } else if (status == LocationPermissionStatus.deniedForever) {
        // Show dialog to open app settings
        if (mounted) {
          _showPermissionDeniedDialog();
        }
      } else if (status == LocationPermissionStatus.serviceDisabled) {
        // Show dialog to open location settings
        if (mounted) {
          _showLocationDisabledDialog();
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isLocating = false);
        if (outsideServiceArea) _showOutsideServiceAreaMessage();
      }
    }
  }

  void _showPermissionDeniedDialog() {
    final theme = Theme.of(context);
    final l10n = HomeScreenLocalizations.of(context);

    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.location_off_rounded, color: theme.colorScheme.error),
            const SizedBox(width: 12),
            Expanded(child: Text(l10n.locationPermissionTitle)),
          ],
        ),
        content: Text(l10n.locationPermissionDeniedMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.buttonCancel),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(context).pop();
              _locationService.openAppSettings();
            },
            child: Text(l10n.buttonOpenSettings),
          ),
        ],
      ),
    );
  }

  void _showLocationDisabledDialog() {
    final theme = Theme.of(context);
    final l10n = HomeScreenLocalizations.of(context);

    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(
              Icons.location_disabled_rounded,
              color: theme.colorScheme.error,
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(l10n.locationDisabledTitle)),
          ],
        ),
        content: Text(l10n.locationDisabledMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.buttonCancel),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(context).pop();
              _locationService.openLocationSettings();
            },
            child: Text(l10n.buttonOpenSettings),
          ),
        ],
      ),
    );
  }

  void _onMapClick(LatLng position) {
    // Vehicles are checked first on purpose: a tap near a bus most likely
    // means "what is this bus?", and marker picking sorts by distance (not
    // z-order), so ordering here is what sets the priority.
    if (_trySelectVehicleAt(position)) {
      widget.config.poiLayersManager?.clearSelection();
      return;
    }
    // Try to select a POI at the tap position
    final poiManager = widget.config.poiLayersManager;
    if (poiManager != null && _mapController != null) {
      final selected = poiManager.trySelectPOIAtPosition(
        _mapController!,
        position,
      );
      if (selected) {
        // POI was selected, panel will show automatically
        return;
      }
    }
    // Clear POI selection if tapping elsewhere
    widget.config.poiLayersManager?.clearSelection();
  }

  /// Opens the info panel when the tap lands on a live vehicle marker.
  /// Returns true when a vehicle was hit.
  bool _trySelectVehicleAt(LatLng position) {
    if (_mapController == null ||
        !_liveVehiclesEnabled.value ||
        _liveVehicles.isEmpty) {
      return false;
    }
    // No result limit here: with one, nearby non-vehicle markers (POI
    // clusters, route/stop labels stacked exactly where buses stop) could
    // crowd the vehicle out of the picked list even though the user is
    // clearly tapping the bus.
    final markers = _mapController!.pickMarkersAt(position, hitboxPx: 40.0);
    for (final marker in markers) {
      if (!marker.id.startsWith('vehicle-')) continue;
      final vehicleId = marker.id.substring('vehicle-'.length);
      final vehicle = _liveVehicles
          .where((v) => v.vehicleId == vehicleId)
          .firstOrNull;
      if (vehicle == null) continue;
      _showVehicleInfoPanel(vehicle);
      return true;
    }
    return false;
  }

  void _showVehicleInfoPanel(VehiclePosition vehicle) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => LiveVehicleInfoPanel(vehicle: vehicle),
    );
  }

  void _onMapLongPress(LatLng position) async {
    // Clear POI selection when long pressing
    widget.config.poiLayersManager?.clearSelection();

    final l10n = HomeScreenLocalizations.of(context);
    final theme = Theme.of(context);

    // Add haptic feedback
    HapticFeedback.mediumImpact();

    final result = await showTrufiModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext context) {
        return Container(
          decoration: BoxDecoration(
            color: theme.scaffoldBackgroundColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Handle bar
                Container(
                  margin: const EdgeInsets.only(top: 12, bottom: 8),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey[300],
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                // Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                  child: Column(
                    children: [
                      Icon(
                        Icons.location_on_rounded,
                        size: 40,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        l10n.selectedLocation,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${position.latitude.toStringAsFixed(5)}, ${position.longitude.toStringAsFixed(5)}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: Colors.grey[600],
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                // Action buttons
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF4CAF50).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: const Color(0xFF4CAF50),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.3),
                            blurRadius: 4,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                    ),
                  ),
                  title: Text(
                    l10n.setAsOrigin,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  onTap: () => Navigator.of(context).pop('origin'),
                ),
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE53935).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.place_rounded,
                      color: Color(0xFFE53935),
                      size: 24,
                    ),
                  ),
                  title: Text(
                    l10n.setAsDestination,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  onTap: () => Navigator.of(context).pop('destination'),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );

    if (!mounted) return;

    final cubit = context.read<RoutePlannerCubit>();

    if (result != 'origin' && result != 'destination') return;

    final isOrigin = result == 'origin';
    final seq = isOrigin ? ++_originResolveSeq : ++_destinationResolveSeq;
    final messenger = ScaffoldMessenger.of(context);
    // Reverse geocoding can take up to 5 s on a slow network — show what
    // is happening instead of appearing frozen.
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 6),
        content: Row(
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Text(l10n.resolvingLocation),
          ],
        ),
      ),
    );

    final resolved = await _resolvePickedLocation(
      position.latitude,
      position.longitude,
    );
    messenger.hideCurrentSnackBar();
    // A newer pick for the SAME field superseded this one — drop it.
    final latest = isOrigin ? _originResolveSeq : _destinationResolveSeq;
    if (!mounted || seq != latest) return;

    if (isOrigin) {
      await cubit.setFromPlace(_searchLocationToTrufiLocation(resolved));
      // Check if both places are now set and fetch
      if (cubit.state.toPlace != null) {
        cubit.fetchPlan();
      }
    } else {
      await cubit.setToPlace(_searchLocationToTrufiLocation(resolved));
      // Check if both places are now set and fetch
      if (cubit.state.fromPlace != null) {
        cubit.fetchPlan();
      }
    }
  }

  Widget? _buildMapLayerExtras() {
    final sections = <Widget>[];
    // Only once the manager has categories: before that the section draws
    // nothing (trufi-core#1042) and would leave a stray separator here, or a
    // blank sheet when it is the only section. The manager notifies when the
    // manifest lands and _onPOISelectionChanged rebuilds the screen.
    final poi = widget.config.poiLayersManager;
    if (poi != null && poi.categories.isNotEmpty) {
      sections.add(const POILayersSettingsSection());
    }
    if (_realtimeVehiclesProvider != null) {
      sections.add(
        LiveVehiclesSettingsSection(
          enabled: _liveVehiclesEnabled,
          onChanged: (v) => _liveVehiclesEnabled.value = v,
        ),
      );
    }
    if (widget.config.extraMapLayerSettings != null) {
      sections.add(widget.config.extraMapLayerSettings!);
    }
    if (sections.isEmpty) return null;
    if (sections.length == 1) return sections.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < sections.length; i++) ...[
          if (i > 0) const SizedBox(height: 16),
          sections[i],
        ],
      ],
    );
  }

  /// Build the list of TrufiLayer data objects from current state.
  List<TrufiLayer> _buildLayers() {
    final layers = <TrufiLayer>[];

    // My location layer (lowest level)
    if (_myLocationMarkers.isNotEmpty) {
      layers.add(
        TrufiLayer(
          id: 'my-location-layer',
          markers: _myLocationMarkers,
          layerLevel: 0,
        ),
      );
    }

    // Location markers layer (origin/destination preview before route)
    if (_locationMarkers.isNotEmpty) {
      layers.add(
        TrufiLayer(
          id: 'location-markers-layer',
          markers: _locationMarkers,
          layerLevel: 2,
        ),
      );
    }

    // Route lines (polylines) sit below live/realtime layers so vehicles
    // render on top of them.
    if (_routeLines.isNotEmpty) {
      layers.add(
        TrufiLayer(
          id: 'route-lines-layer',
          lines: _routeLines,
          layerLevel: 1000,
        ),
      );
    }

    // POI layers
    final poiManager = widget.config.poiLayersManager;
    if (poiManager != null) {
      layers.addAll(poiManager.buildLayers());
    }

    // Live vehicles layer (GTFS-RT) — between route lines and route markers
    // (origin/destination/transit labels). Rendered only when a provider is
    // wired and the runtime toggle is on.
    if (_realtimeVehiclesProvider != null &&
        _liveVehiclesEnabled.value &&
        _liveVehicles.isNotEmpty) {
      final toShow = widget.config.liveVehiclesOnlyForTrip
          ? routing.liveVehiclesForTripOnly(_liveVehicles, _liveFilterItinerary)
          : routing.liveVehiclesForTrip(_liveVehicles, _liveFilterItinerary);
      if (toShow.isNotEmpty) {
        layers.add(buildVehiclePositionsLayer(vehicles: toShow));
      }
    }

    // Route markers (origin/destination/boarding/transit labels) stay on top
    // so they aren't hidden by live vehicle markers.
    if (_routeMarkers.isNotEmpty) {
      layers.add(
        TrufiLayer(
          id: 'route-markers-layer',
          markers: _routeMarkers,
          layerLevel: 2000,
        ),
      );
    }

    return layers;
  }

  Widget _buildMap(ITrufiMapEngine engine) {
    return engine.buildMap(
      controller: _mapController,
      // A new engine builds a fresh map widget, so start it at the last
      // reported viewport — otherwise switching map style resets the
      // camera to the default city view (#902).
      initialCamera: _currentCamera ?? _initialCamera!,
      camera: _cameraTarget,
      onCameraChanged: _onCameraChanged,
      onMapClick: _onMapClick,
      onMapLongClick: _onMapLongPress,
      layers: _buildLayers(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mapEngineManager = MapEngineManager.watch(context);
    _initializeIfNeeded(context, mapEngineManager);
    final l10n = HomeScreenLocalizations.of(context);
    final theme = Theme.of(context);

    // The "live" dot on route chips (LiveBusBadge) follows the Live buses
    // toggle: with the layer off the provider still takes on-demand
    // snapshots for the ETA badges (#1004), which would otherwise light a
    // dot that never updates again until the next plan.
    return Provider<RealtimeVehiclesProvider?>.value(
      value: _liveVehiclesEnabled.value ? _realtimeVehiclesProvider : null,
      child: Scaffold(
        body: BlocConsumer<RoutePlannerCubit, RoutePlannerState>(
          // A place that only gained its address (#1023) changes what the
          // fields show, not what the map or the sheet show: the side effects
          // below re-fit the camera and re-expand the sheet on every emit
          // that carries a plan, so skip them for that one.
          listenWhen: (previous, current) =>
              !_onlyAddressesChanged(previous, current),
          listener: (context, state) {
            _updateLocationMarkers(state);
            _updateRouteOnMap(state.selectedItinerary);
            _updateFitCameraPoints(state);
            _expandSheetIfNeeded(state);
            // Update URL with current state (web only)
            _updateUrlWithState(state);
            _syncVehicleEtas(state);
          },
          builder: (context, state) {
            final locationState = SearchLocationState(
              origin: state.fromPlace != null
                  ? _trufiLocationToSearchLocation(state.fromPlace!)
                  : null,
              destination: state.toPlace != null
                  ? _trufiLocationToSearchLocation(state.toPlace!)
                  : null,
            );

            final hasResults =
                state.plan != null || state.isLoading || state.hasError;

            return LayoutBuilder(
              builder: (context, constraints) {
                // Responsive layout: use side panel for wide screens (>=600px)
                final isWideScreen = constraints.maxWidth >= 600;
                final sidePanelWidth = _getSidePanelWidth(constraints.maxWidth);

                // Update viewport with actual map area size (excluding side panel on wide screens)
                final mapWidth = isWideScreen
                    ? constraints.maxWidth - sidePanelWidth
                    : constraints.maxWidth;
                _fitCameraUtil?.updateViewport(
                  Size(mapWidth, constraints.maxHeight),
                  MediaQuery.of(context).viewPadding,
                );

                // Apply pending fit points once viewport is ready
                if (!_viewportReady) {
                  _viewportReady = true;
                  if (_pendingFitPoints != null &&
                      _pendingFitPoints!.isNotEmpty) {
                    // Set initial padding based on screen type
                    if (isWideScreen) {
                      _fitCameraUtil?.updatePadding(const EdgeInsets.all(30));
                    } else {
                      // Narrow screen: account for search bar and bottom sheet
                      final sheetHeight = constraints.maxHeight * _sheetMidSize;
                      _fitCameraUtil?.updatePadding(
                        EdgeInsets.only(
                          top: 120, // SearchLocationBar height
                          bottom: sheetHeight,
                          left: 30,
                          right: 30,
                        ),
                      );
                    }
                    // Use post-frame callback to fit after currentCamera is set
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted && _pendingFitPoints != null) {
                        _fitCameraToPoints(_pendingFitPoints!);
                      }
                    });
                  }
                }

                // Ensure route is rendered when returning from another screen
                // The BlocConsumer listener only fires on state changes, so if we
                // navigate away and come back with the same state, we need to
                // re-render the route manually.
                final needsRouteRender =
                    _needsRouteRefresh ||
                    (state.selectedItinerary != null &&
                        _routeMarkers.isEmpty &&
                        _routeLines.isEmpty);

                if (_needsRouteRefresh) {
                  _needsRouteRefresh = false;
                  // Reset URL tracking to force URL restoration
                  _lastUrlFrom = null;
                  _lastUrlTo = null;
                  _lastUrlTimeMode = null;
                  _lastUrlDateTime = null;
                }

                if (needsRouteRender) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted) return;
                    if (state.selectedItinerary != null) {
                      // Clear location markers first (they duplicate with route markers)
                      _updateLocationMarkers(state);
                      _updateRouteOnMap(state.selectedItinerary);
                      _updateFitCameraPoints(state);
                    } else if (state.fromPlace != null ||
                        state.toPlace != null) {
                      _updateLocationMarkers(state);
                    }
                    // Restore URL with current state
                    _updateUrlWithState(state);
                  });
                }

                // Update camera padding for side panel layout (panel on LEFT)
                // Note: The map is already positioned to the right of the side panel,
                // so we don't need to include sidePanelWidth in the padding.
                if (isWideScreen) {
                  _fitCameraUtil?.updatePadding(const EdgeInsets.all(30));
                }

                return Stack(
                  children: [
                    // Map - adjusts for side panel on LEFT on wide screens
                    Positioned(
                      top: 0,
                      left: isWideScreen ? sidePanelWidth : 0,
                      bottom: 0,
                      right: 0,
                      child: _buildMap(mapEngineManager.currentEngine),
                    ),

                    // Wide screens: always show left panel with SearchBar
                    if (isWideScreen)
                      _buildSidePanel(
                        state,
                        theme,
                        sidePanelWidth,
                        locationState: locationState,
                        l10n: l10n,
                      ),

                    // Narrow screens: SearchBar floats on top of map
                    if (!isWideScreen)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: SafeArea(
                          bottom: false,
                          child: Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SearchLocationBar(
                                  state: locationState,
                                  configuration: SearchLocationBarConfiguration(
                                    originHintText: l10n.searchOrigin,
                                    destinationHintText: l10n.searchDestination,
                                  ),
                                  onSearch: _showSearchScreen,
                                  onOriginSelected: _onOriginSelected,
                                  onDestinationSelected: _onDestinationSelected,
                                  onSwap: _onSwapLocations,
                                  onReset: _onReset,
                                  onClearLocation: _onClearLocation,
                                  onRoutingSettings: _showRoutingSettings
                                      ? _onRoutingSettings
                                      : null,
                                  onMenuPressed: widget.onMenuPressed,
                                ),
                                // Departure time chip (visible when
                                // locations are set, and only when no
                                // app-level `routingTimeOverride` is
                                // configured — when set, every request
                                // resolves against a fixed time of day
                                // and the picker would mislead).
                                if (context
                                            .read<AppConfiguration?>()
                                            ?.routingTimeOverride ==
                                        null &&
                                    (state.fromPlace != null ||
                                        state.toPlace != null))
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: _DepartureTimeChip(
                                      onTimeChanged: _fetchPlanIfReady,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),

                    // Floating action buttons (map controls) - always on right side of map
                    _buildMapControls(
                      context,
                      mapEngineManager,
                      hasResults,
                      sidePanelOffset: 0, // No offset needed, panel is on left
                      isWideScreen: isWideScreen,
                    ),

                    // Narrow screens: bottom sheet for results, fixed panel for errors
                    // Hide when POI is selected (POI panel takes priority)
                    if (!isWideScreen &&
                        hasResults &&
                        widget.config.poiLayersManager?.selectedPOI == null)
                      (state.hasError ||
                              (!state.isLoading &&
                                  state.plan != null &&
                                  !state.plan!.hasItineraries))
                          ? _buildErrorPanel(state, theme)
                          : _buildBottomSheet(state, theme, constraints),

                    // POI detail panel (narrow screens only) - shows at bottom
                    if (!isWideScreen &&
                        widget.config.poiLayersManager?.selectedPOI != null)
                      _buildPOIDetailPanel(
                        widget.config.poiLayersManager!.selectedPOI!,
                        isWideScreen: false,
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildMapControls(
    BuildContext context,
    MapEngineManager mapEngineManager,
    bool hasResults, {
    double sidePanelOffset = 0,
    bool isWideScreen = false,
  }) {
    final mapLayerExtras = _buildMapLayerExtras();
    return Positioned(
      right: 16 + sidePanelOffset,
      top: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          // On wide screens, no floating SearchBar so less top padding needed
          padding: EdgeInsets.only(top: isWideScreen ? 16 : 120),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Map type button: shown when there is a map style to choose
              // OR a layer to toggle (POIs, live buses, app extras). An app
              // with a single map engine but POI layers used to lose the
              // toggles with the button (#1021); the sheet skips the style
              // list when there is only one.
              if (mapEngineManager.engines.length > 1 ||
                  mapLayerExtras != null) ...[
                MapTypeButton.fromEngines(
                  engines: mapEngineManager.engines,
                  currentEngineIndex: mapEngineManager.currentIndex,
                  onEngineChanged: (engine) {
                    mapEngineManager.setEngine(engine);
                  },
                  additionalSettings: mapLayerExtras,
                  // Nothing to change with one engine: the sheet is settings.
                  tooltip: mapEngineManager.engines.length > 1
                      ? null
                      : MapsLocalizations.of(context).mapSettings,
                ),
                const SizedBox(height: 8),
              ],
              // My location button
              _MapControlButton(
                icon: _locationService.isTracking
                    ? Icons
                          .my_location_rounded // Filled when tracking
                    : Icons.my_location_outlined, // Outlined when not tracking
                onPressed: _onMyLocationPressed,
                isLoading: _isLocating,
              ),
              const SizedBox(height: 8),
              // Recenter button (only visible when route is out of focus)
              AnimatedOpacity(
                opacity: _outOfFocus ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 200),
                child: AnimatedScale(
                  scale: _outOfFocus ? 1.0 : 0.8,
                  duration: const Duration(milliseconds: 200),
                  child: _MapControlButton(
                    icon: Icons.crop_free_rounded,
                    onPressed: _outOfFocus ? _reFitCamera : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The sheet's pinned header (#1055): the summary row stays put while the
  /// list or the detail scroll under it, and dragging it resizes the sheet.
  Widget _buildBottomSheetHeader(RoutePlannerState state, ThemeData theme) {
    return GestureDetector(
      onTap: _toggleSheet,
      behavior: HitTestBehavior.opaque,
      child: _buildSummaryRow(state, theme),
    );
  }

  Widget _buildBottomSheetContent(RoutePlannerState state, ThemeData theme) {
    // Itinerary list - shrinkWrap: true because it's inside a scrollable bottom sheet
    return ItineraryList(
      shrinkWrap: true,
      showStops: widget.config.showStops,
      showDetailOnLoad: _showDetailOnLoad,
      onDetailStateChanged: (isShowing) {
        if (!isShowing) {
          _showDetailOnLoad = false;
        }
      },
      onItineraryDetails: widget.onItineraryDetails,
      onRouteTap: widget.onRouteTap != null
          ? (routeCode) => widget.onRouteTap!(context, routeCode)
          : null,
      onStartNavigation: widget.onStartNavigation != null
          ? (context, itinerary, locationService) {
              // Clear the home screen's location marker before starting navigation
              // to avoid duplicate markers on the navigation screen
              setState(() {
                _myLocationMarkers = const [];
              });
              widget.onStartNavigation!(context, itinerary, locationService);
            }
          : null,
      locationService: _locationService,
    );
  }

  Widget _buildSummaryRow(RoutePlannerState state, ThemeData theme) {
    final l10n = HomeScreenLocalizations.of(context);

    if (state.isLoading) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                l10n.findingRoutes,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            _buildCloseButton(),
          ],
        ),
      );
    }

    if (state.hasError) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 18,
              color: theme.colorScheme.error,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _resolveError(state.error, l10n),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            _buildCloseButton(),
          ],
        ),
      );
    }

    final itineraries = state.plan?.itineraries;
    if (itineraries == null || itineraries.isEmpty) {
      return const SizedBox.shrink();
    }

    // Find selected itinerary index
    final selectedIndex = state.selectedItinerary != null
        ? itineraries.indexOf(state.selectedItinerary!)
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          // Share button on the left
          if (state.selectedItinerary != null &&
              state.fromPlace != null &&
              state.toPlace != null)
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                final l10n = HomeScreenLocalizations.of(context);
                final appName = widget.config.appName ?? 'Trufi App';
                ShareRouteService.shareRoute(
                  from: state.fromPlace!,
                  to: state.toPlace!,
                  itinerary: state.selectedItinerary!,
                  selectedItineraryIndex: selectedIndex != -1
                      ? selectedIndex
                      : null,
                  appName: appName,
                  deepLinkScheme: widget.config.deepLinkScheme,
                  webBaseUrl: widget.config.shareBaseUrl,
                  strings: ShareRouteStrings(
                    title: l10n.shareRouteTitle,
                    origin: l10n.shareRouteOrigin,
                    destination: l10n.shareRouteDestination,
                    date: l10n.shareRouteDate,
                    times: l10n.shareRouteTimes,
                    duration: l10n.shareRouteDuration,
                    itinerary: l10n.shareRouteItinerary,
                    openInApp: l10n.shareRouteOpenInApp,
                    durationMinutes: l10n.durationMinutes,
                    durationHoursMinutes: l10n.durationHoursMinutes,
                    localeTag: Localizations.localeOf(context).toLanguageTag(),
                  ),
                );
              },
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.share_rounded,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          if (state.selectedItinerary != null &&
              state.fromPlace != null &&
              state.toPlace != null)
            const SizedBox(width: 8),
          // Bookmark the trip (#1005); hidden without a saved routes screen.
          if (state.fromPlace != null && state.toPlace != null)
            SaveRouteButton(
              from: state.fromPlace!,
              to: state.toPlace!,
              itinerary: state.selectedItinerary ?? itineraries.first,
              dense: true,
              endSpacing: 8,
            ),
          Icon(Icons.route_rounded, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              // Grouped rows are what the user sees — counting raw
              // itineraries would announce more rows than the list shows.
              HomeScreenLocalizations.of(context).routesFound(
                state.plan?.groupedItineraries?.length ?? itineraries.length,
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const EtaRefreshButton(
            compact: true,
            padding: EdgeInsets.only(right: 8),
          ),
          _buildCloseButton(),
        ],
      ),
    );
  }

  /// Resolve error key to localized short string (for banners).
  String _resolveError(String? error, HomeScreenLocalizations l10n) {
    if (error == noRoutesErrorKey) return l10n.noRoutesFoundShort;
    if (error == tooCloseErrorKey) return l10n.originDestinationTooClose;
    if (error == networkErrorKey) return l10n.errorNoConnection;
    if (error == genericErrorKey) return l10n.errorPlanFailed;
    return error ?? l10n.errorNoRoutes;
  }

  /// Resolve error key to localized long-form string (for error panel).
  String _resolveErrorLong(String? error, HomeScreenLocalizations l10n) {
    if (error == noRoutesErrorKey) return l10n.noRoutesFound;
    if (error == tooCloseErrorKey) return l10n.originDestinationTooClose;
    if (error == networkErrorKey) return l10n.errorNoConnection;
    if (error == genericErrorKey) return l10n.errorPlanFailed;
    return error ?? l10n.errorNoRoutes;
  }

  Widget _buildCloseButton() {
    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        _onReset();
      },
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: const Color(0xFFE53935).withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.close_rounded,
          size: 18,
          color: Color(0xFFE53935),
        ),
      ),
    );
  }

  void _toggleSheet() {
    if (!_sheetController.isAttached) return;

    HapticFeedback.selectionClick();
    final currentSize = _sheetController.size;
    final targetSize = currentSize > _sheetMidSize
        ? _cachedSheetMinSize
        : _sheetMidSize;

    _sheetController.animateTo(
      targetSize,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  // ============================================================
  // Responsive Layout Methods
  // ============================================================

  /// Calculates the side panel width based on screen width.
  /// Returns different widths for different screen sizes.
  double _getSidePanelWidth(double screenWidth) {
    if (screenWidth >= 1200) return 420;
    if (screenWidth >= 900) return 380;
    return 340;
  }

  /// Builds the side panel for wide screens (>=600px).
  /// Panel is positioned on the LEFT side and includes the SearchBar.
  Widget _buildSidePanel(
    RoutePlannerState state,
    ThemeData theme,
    double width, {
    required SearchLocationState locationState,
    required HomeScreenLocalizations l10n,
  }) {
    final hasResults = state.plan != null || state.isLoading || state.hasError;

    return Positioned(
      top: 0,
      left: 0, // Panel on LEFT
      bottom: 0,
      width: width,
      child: Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 12,
              offset: const Offset(2, 0),
            ),
          ],
        ),
        child: SafeArea(
          right: false,
          child: Column(
            children: [
              // SearchBar section - no shadow since it's inside the panel
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SearchLocationBar(
                      state: locationState,
                      configuration: SearchLocationBarConfiguration(
                        originHintText: l10n.searchOrigin,
                        destinationHintText: l10n.searchDestination,
                      ),
                      showShadow: false,
                      onSearch: _showSearchScreen,
                      onOriginSelected: _onOriginSelected,
                      onDestinationSelected: _onDestinationSelected,
                      onSwap: _onSwapLocations,
                      onReset: _onReset,
                      onClearLocation: _onClearLocation,
                      onRoutingSettings: _showRoutingSettings
                          ? _onRoutingSettings
                          : null,
                      onMenuPressed: widget.onMenuPressed,
                    ),
                    // Departure time chip — same guard as the mobile
                    // layout above: hidden when an app-level
                    // `routingTimeOverride` is set, since every plan
                    // request resolves to a fixed time of day.
                    if (context
                                .read<AppConfiguration?>()
                                ?.routingTimeOverride ==
                            null &&
                        (state.fromPlace != null || state.toPlace != null))
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: _DepartureTimeChip(
                          onTimeChanged: _fetchPlanIfReady,
                        ),
                      ),
                  ],
                ),
              ),
              // Results section (only if there are results, loading, or error)
              if (hasResults) ...[
                // Results header with colored background
                _buildSidePanelHeader(state, theme),
                // Itinerary list - use Flexible when POI panel is shown
                if (widget.config.poiLayersManager?.selectedPOI != null)
                  Flexible(
                    flex: 1,
                    child: ItineraryList(
                      showStops: widget.config.showStops,
                      showDetailOnLoad: _showDetailOnLoad,
                      onDetailStateChanged: (isShowing) {
                        if (!isShowing) {
                          _showDetailOnLoad = false;
                        }
                      },
                      onItineraryDetails: widget.onItineraryDetails,
                      onRouteTap: widget.onRouteTap != null
                          ? (routeCode) =>
                                widget.onRouteTap!(context, routeCode)
                          : null,
                      onStartNavigation: widget.onStartNavigation != null
                          ? (context, itinerary, locationService) {
                              setState(() {
                                _myLocationMarkers = const [];
                              });
                              widget.onStartNavigation!(
                                context,
                                itinerary,
                                locationService,
                              );
                            }
                          : null,
                      locationService: _locationService,
                    ),
                  )
                else
                  Expanded(
                    child: ItineraryList(
                      showStops: widget.config.showStops,
                      showDetailOnLoad: _showDetailOnLoad,
                      onDetailStateChanged: (isShowing) {
                        if (!isShowing) {
                          _showDetailOnLoad = false;
                        }
                      },
                      onItineraryDetails: widget.onItineraryDetails,
                      onRouteTap: widget.onRouteTap != null
                          ? (routeCode) =>
                                widget.onRouteTap!(context, routeCode)
                          : null,
                      onStartNavigation: widget.onStartNavigation != null
                          ? (context, itinerary, locationService) {
                              setState(() {
                                _myLocationMarkers = const [];
                              });
                              widget.onStartNavigation!(
                                context,
                                itinerary,
                                locationService,
                              );
                            }
                          : null,
                      locationService: _locationService,
                    ),
                  ),
              ],
              // Empty state when no results
              if (!hasResults)
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24.0),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.search_rounded,
                            size: 64,
                            color: theme.colorScheme.outline,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            l10n.searchForRoute,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            l10n.searchForRouteHint,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              // POI detail panel (wide screen) - always at bottom of side panel
              if (widget.config.poiLayersManager?.selectedPOI != null)
                _buildPOIDetailPanel(
                  widget.config.poiLayersManager!.selectedPOI!,
                  isWideScreen: true,
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Builds the header for the side panel with route count, share, and close buttons.
  Widget _buildSidePanelHeader(RoutePlannerState state, ThemeData theme) {
    final l10n = HomeScreenLocalizations.of(context);
    final itineraries = state.plan?.itineraries;
    // Grouped rows are what the side panel lists — see routesFound above.
    final routeCount =
        state.plan?.groupedItineraries?.length ?? itineraries?.length ?? 0;

    // Find selected itinerary index for sharing
    final selectedIndex = state.selectedItinerary != null && itineraries != null
        ? itineraries.indexOf(state.selectedItinerary!)
        : null;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.3),
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              Icons.route_rounded,
              color: theme.colorScheme.primary,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.routesFound(routeCount),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (state.isLoading)
                  Text(
                    l10n.findingRoutes,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                if (state.hasError)
                  Text(
                    _resolveError(state.error, l10n),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          // Share button
          if (state.selectedItinerary != null &&
              state.fromPlace != null &&
              state.toPlace != null)
            IconButton.filled(
              icon: const Icon(Icons.share_rounded, size: 18),
              style: IconButton.styleFrom(
                backgroundColor: theme.colorScheme.primary.withValues(
                  alpha: 0.1,
                ),
                foregroundColor: theme.colorScheme.primary,
              ),
              onPressed: () {
                HapticFeedback.lightImpact();
                final appName = widget.config.appName ?? 'Trufi App';
                ShareRouteService.shareRoute(
                  from: state.fromPlace!,
                  to: state.toPlace!,
                  itinerary: state.selectedItinerary!,
                  selectedItineraryIndex:
                      selectedIndex != null && selectedIndex != -1
                      ? selectedIndex
                      : null,
                  appName: appName,
                  deepLinkScheme: widget.config.deepLinkScheme,
                  webBaseUrl: widget.config.shareBaseUrl,
                  strings: ShareRouteStrings(
                    title: l10n.shareRouteTitle,
                    origin: l10n.shareRouteOrigin,
                    destination: l10n.shareRouteDestination,
                    date: l10n.shareRouteDate,
                    times: l10n.shareRouteTimes,
                    duration: l10n.shareRouteDuration,
                    itinerary: l10n.shareRouteItinerary,
                    openInApp: l10n.shareRouteOpenInApp,
                    durationMinutes: l10n.durationMinutes,
                    durationHoursMinutes: l10n.durationHoursMinutes,
                    localeTag: Localizations.localeOf(context).toLanguageTag(),
                  ),
                );
              },
              tooltip: l10n.tooltipShare,
            ),
          // Bookmark the trip (#1005); hidden without a saved routes screen.
          if (state.fromPlace != null && state.toPlace != null)
            SaveRouteButton(
              from: state.fromPlace!,
              to: state.toPlace!,
              itinerary: state.selectedItinerary ?? itineraries?.firstOrNull,
              endSpacing: 4,
            ),
          const EtaRefreshButton(padding: EdgeInsets.only(left: 4)),
          const SizedBox(width: 4),
          // Close button
          IconButton.filled(
            icon: const Icon(Icons.close_rounded, size: 18),
            style: IconButton.styleFrom(
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
              foregroundColor: theme.colorScheme.onSurfaceVariant,
            ),
            onPressed: _onReset,
            tooltip: l10n.tooltipClose,
          ),
        ],
      ),
    );
  }

  /// Fixed panel for error/empty states — avoids bottom sheet safe area issues.
  Widget _buildErrorPanel(RoutePlannerState state, ThemeData theme) {
    final l10n = HomeScreenLocalizations.of(context);
    final isError = state.hasError;
    final message = isError
        ? _resolveErrorLong(state.error, l10n)
        : l10n.noRoutesFound;

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: SafeArea(
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(40),
                blurRadius: 16,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.topRight,
                child: GestureDetector(
                  onTap: () {
                    context.read<RoutePlannerCubit>().clearPlan();
                  },
                  child: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: isError
                      ? theme.colorScheme.errorContainer
                      : theme.colorScheme.surfaceContainerHighest,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isError
                      ? Icons.error_outline_rounded
                      : Icons.search_off_rounded,
                  size: 28,
                  color: isError
                      ? theme.colorScheme.error
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (isError) ...[
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: () {
                    context.read<RoutePlannerCubit>().fetchPlan();
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.refresh_rounded, size: 18),
                      const SizedBox(width: 8),
                      Text(l10n.buttonTryAgain),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Builds the bottom sheet for narrow screens (<600px).
  Widget _buildBottomSheet(
    RoutePlannerState state,
    ThemeData theme,
    BoxConstraints constraints,
  ) {
    _cachedSheetMinSize = (_sheetMinHeightPx / constraints.maxHeight).clamp(
      0.05,
      0.25,
    );
    return TrufiBottomSheet(
      controller: _sheetController,
      initialChildSize: _sheetMidSize,
      minChildSize: _cachedSheetMinSize,
      maxChildSize: _sheetMaxSize,
      snap: true,
      snapSizes: [_cachedSheetMinSize, _sheetMidSize],
      onHeightChanged: (height) {
        final maxHeight = constraints.maxHeight;
        _fitCameraUtil?.updatePadding(
          EdgeInsets.only(
            bottom: math.min(maxHeight * 0.5, height),
            left: 30,
            right: 30,
            top: 120,
          ),
        );
      },
      header: _buildBottomSheetHeader(state, theme),
      child: _buildBottomSheetContent(state, theme),
    );
  }

  /// Builds the POI detail panel.
  ///
  /// - On narrow screens: Shows as a bottom panel that replaces/overlays the results sheet
  /// - On wide screens: Shows a [POICompactCard] at the bottom of the side panel
  Widget _buildPOIDetailPanel(POI poi, {required bool isWideScreen}) {
    if (isWideScreen) {
      // Wide screen: compact card style at bottom of side panel
      return POICompactCard(
        poi: poi,
        onClose: () => widget.config.poiLayersManager?.clearSelection(),
        onSetAsOrigin: () => _setPoiAsOrigin(poi),
        onSetAsDestination: () => _setPoiAsDestination(poi),
      );
    }

    // Narrow screen: bottom panel
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: SafeArea(
        top: false,
        child: POIDetailPanel(
          poi: poi,
          onClose: () => widget.config.poiLayersManager?.clearSelection(),
          onSetAsOrigin: () => _setPoiAsOrigin(poi),
          onSetAsDestination: () => _setPoiAsDestination(poi),
        ),
      ),
    );
  }

  /// Resolves an arbitrary point picked on the map into a [SearchLocation]
  /// with a human-readable place name.
  ///
  /// Attempts reverse geocoding through [SearchLocationsCubit]; on timeout,
  /// failure, an empty result, or when the cubit is not provided, it falls back
  /// to a generic label keeping the raw coordinates only in [address]. This is
  /// what lets map-picked origins/destinations show real place names instead of
  /// bare coordinates. See #904.
  Future<SearchLocation> _resolvePickedLocation(
    double latitude,
    double longitude,
  ) async {
    final l10n = HomeScreenLocalizations.of(context);
    final coordinates =
        '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';

    SearchLocation? reverse;
    try {
      reverse = await context
          .read<SearchLocationsCubit>()
          .reverseGeocode(latitude, longitude)
          .timeout(const Duration(seconds: 5), onTimeout: () => null);
    } catch (_) {
      // SearchLocationsCubit not provided, or the lookup failed — fall back to
      // the generic label below so route planning is never blocked.
    }

    if (reverse != null && reverse.displayName.isNotEmpty) {
      return SearchLocation(
        id: 'map_${latitude}_$longitude',
        displayName: reverse.displayName,
        address: reverse.address ?? coordinates,
        latitude: latitude,
        longitude: longitude,
      );
    }

    return SearchLocation(
      id: 'map_${latitude}_$longitude',
      displayName: l10n.selectedLocation,
      address: coordinates,
      latitude: latitude,
      longitude: longitude,
    );
  }

  Future<void> _setPoiAsOrigin(POI poi) async {
    final location = TrufiLocation(
      description: poi.displayName,
      latitude: poi.position.latitude,
      longitude: poi.position.longitude,
      address: poi.address,
    );
    final cubit = context.read<RoutePlannerCubit>();
    // Must await: setFromPlace persists asynchronously and only emits the new
    // state after that completes. Without await, _fetchPlanIfReady runs against
    // the stale state and skips the fetch when the other place was just cleared.
    // See #839.
    await cubit.setFromPlace(location);
    widget.config.poiLayersManager?.clearSelection();
    _fetchPlanIfReady();
  }

  Future<void> _setPoiAsDestination(POI poi) async {
    final location = TrufiLocation(
      description: poi.displayName,
      latitude: poi.position.latitude,
      longitude: poi.position.longitude,
      address: poi.address,
    );
    final cubit = context.read<RoutePlannerCubit>();
    await cubit.setToPlace(location);
    widget.config.poiLayersManager?.clearSelection();
    _fetchPlanIfReady();
  }
}

// ============================================================
// Helper functions
// ============================================================

// Helper functions to convert between location types
SearchLocation _trufiLocationToSearchLocation(TrufiLocation location) {
  return SearchLocation(
    id: '${location.latitude}_${location.longitude}',
    displayName: location.description,
    address: location.address,
    latitude: location.latitude,
    longitude: location.longitude,
  );
}

TrufiLocation _searchLocationToTrufiLocation(SearchLocation location) {
  return TrufiLocation(
    description: location.displayName,
    latitude: location.latitude,
    longitude: location.longitude,
    address: location.address,
  );
}

Color _parseColor(String hexColor, {required Color fallback}) {
  try {
    final hex = hexColor.replaceFirst('#', '');
    return Color(int.parse('FF$hex', radix: 16));
  } catch (_) {
    return fallback;
  }
}

IconData _getModeIcon(routing.TransportMode mode) {
  switch (mode) {
    case routing.TransportMode.bus:
    case routing.TransportMode.trufi:
    case routing.TransportMode.micro:
    case routing.TransportMode.miniBus:
      return Icons.directions_bus_rounded;
    case routing.TransportMode.rail:
    case routing.TransportMode.lightRail:
      return Icons.train_rounded;
    case routing.TransportMode.subway:
      return Icons.subway_rounded;
    case routing.TransportMode.tram:
      return Icons.tram_rounded;
    case routing.TransportMode.ferry:
      return Icons.directions_ferry_rounded;
    case routing.TransportMode.cableCar:
    case routing.TransportMode.gondola:
    case routing.TransportMode.funicular:
      return Icons.airline_seat_legroom_reduced_rounded;
    default:
      return Icons.directions_transit_rounded;
  }
}

// ============================================================
// Marker Widgets
// ============================================================

/// Origin marker - green circle (same color as search bar)
class _OriginMarker extends StatelessWidget {
  const _OriginMarker();

  static const _color = Color(0xFF4CAF50);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: _color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 3),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
    );
  }
}

/// Destination marker - red pin icon (same as long press panel)
class _DestinationMarker extends StatelessWidget {
  const _DestinationMarker();

  static const _color = Color(0xFFE53935);

  @override
  Widget build(BuildContext context) {
    return const Icon(
      Icons.place_rounded,
      color: _color,
      size: 32,
      shadows: [
        Shadow(color: Colors.black38, blurRadius: 4, offset: Offset(0, 2)),
      ],
    );
  }
}

/// Label for transit route displayed at midpoint of the leg
class _TransitRouteLabel extends StatelessWidget {
  final Color color;
  final String routeName;
  final IconData icon;
  final Color? textColor;

  const _TransitRouteLabel({
    required this.color,
    required this.routeName,
    required this.icon,
    this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    final onColor =
        textColor ??
        (color.computeLuminance() > 0.5 ? Colors.black : Colors.white);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white, width: 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: onColor, size: 16),
          if (routeName.isNotEmpty) ...[
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                routeName,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: TextStyle(
                  color: onColor,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Marker for transit boarding/alighting stops on itinerary map
class _TransitStopMarker extends StatelessWidget {
  final Color color;
  final bool isBoarding;

  const _TransitStopMarker({required this.color, required this.isBoarding});

  @override
  Widget build(BuildContext context) {
    final onColor = color.computeLuminance() > 0.5
        ? Colors.black
        : Colors.white;
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 3,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Icon(Icons.directions_bus_rounded, color: onColor, size: 11),
    );
  }
}

/// Floating action button for map controls
class _MapControlButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onPressed;
  final bool isLoading;

  const _MapControlButton({
    required this.icon,
    this.onPressed,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Material(
      color: theme.cardColor,
      borderRadius: BorderRadius.circular(12),
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: 0.2),
      child: InkWell(
        onTap: onPressed != null && !isLoading
            ? () {
                HapticFeedback.lightImpact();
                onPressed!();
              }
            : null,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          child: isLoading
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: theme.colorScheme.primary,
                  ),
                )
              : Icon(
                  icon,
                  size: 22,
                  color: onPressed != null
                      ? theme.colorScheme.primary
                      : theme.disabledColor,
                ),
        ),
      ),
    );
  }
}

/// Blue dot marker for current location (Google Maps style)
class _MyLocationMarker extends StatelessWidget {
  const _MyLocationMarker();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: const Color(0xFF4285F4), // Google blue
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 3),
      ),
    );
  }
}

/// Accuracy circle around the location marker.
/// Size is controlled by the parent marker's metersRadius property.
class _MyLocationAccuracyCircle extends StatelessWidget {
  const _MyLocationAccuracyCircle();

  @override
  Widget build(BuildContext context) {
    // Fill the entire marker size (which scales with zoom via metersRadius)
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF4285F4).withValues(alpha: 0.15),
        border: Border.all(
          color: const Color(0xFF4285F4).withValues(alpha: 0.3),
          width: 1,
        ),
      ),
    );
  }
}

/// Compact departure time chip displayed below search bar
class _DepartureTimeChip extends StatelessWidget {
  final VoidCallback onTimeChanged;

  const _DepartureTimeChip({required this.onTimeChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = HomeScreenLocalizations.of(context);

    return BlocBuilder<RoutePlannerCubit, RoutePlannerState>(
      builder: (context, state) {
        final timeMode = state.timeMode;
        final dateTime = state.dateTime;

        return Align(
          alignment: Alignment.centerLeft,
          child: Material(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(20),
            elevation: 2,
            shadowColor: Colors.black.withValues(alpha: 0.15),
            child: InkWell(
              onTap: () => _showTimePicker(context, timeMode, dateTime),
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _getTimeModeIcon(timeMode),
                      size: 18,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _getTimeModeLabel(timeMode, dateTime, l10n),
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: colorScheme.onSurface,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.arrow_drop_down_rounded,
                      size: 20,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  IconData _getTimeModeIcon(TimeMode mode) {
    switch (mode) {
      case TimeMode.leaveNow:
        return Icons.access_time_rounded;
      case TimeMode.departAt:
        return Icons.departure_board_rounded;
      case TimeMode.arriveBy:
        return Icons.schedule_rounded;
    }
  }

  String _getTimeModeLabel(
    TimeMode mode,
    DateTime? dateTime,
    HomeScreenLocalizations l10n,
  ) {
    switch (mode) {
      case TimeMode.leaveNow:
        return l10n.leaveNow;
      case TimeMode.departAt:
        if (dateTime != null) {
          return l10n.departAtTime(_formatDateTime(dateTime, l10n));
        }
        return l10n.departAt;
      case TimeMode.arriveBy:
        if (dateTime != null) {
          return l10n.arriveByTime(_formatDateTime(dateTime, l10n));
        }
        return l10n.arriveBy;
    }
  }

  String _formatDateTime(DateTime dt, HomeScreenLocalizations l10n) {
    final now = DateTime.now();
    final isToday =
        dt.year == now.year && dt.month == now.month && dt.day == now.day;
    final isTomorrow =
        dt.year == now.year && dt.month == now.month && dt.day == now.day + 1;

    final time =
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

    if (isToday) {
      return time;
    } else if (isTomorrow) {
      return l10n.tomorrowWithTime(time);
    } else {
      return '${dt.day}/${dt.month} $time';
    }
  }

  void _showTimePicker(
    BuildContext context,
    TimeMode currentMode,
    DateTime? currentDateTime,
  ) {
    HapticFeedback.selectionClick();
    showTrufiModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _DepartureTimeSheet(
        initialMode: currentMode,
        initialDateTime: currentDateTime,
        onTimeChanged: onTimeChanged,
        cubit: context.read<RoutePlannerCubit>(),
      ),
    );
  }
}

/// Bottom sheet for selecting departure time mode and date/time
class _DepartureTimeSheet extends StatefulWidget {
  final TimeMode initialMode;
  final DateTime? initialDateTime;
  final VoidCallback onTimeChanged;
  final RoutePlannerCubit cubit;

  const _DepartureTimeSheet({
    required this.initialMode,
    required this.initialDateTime,
    required this.onTimeChanged,
    required this.cubit,
  });

  @override
  State<_DepartureTimeSheet> createState() => _DepartureTimeSheetState();
}

class _DepartureTimeSheetState extends State<_DepartureTimeSheet> {
  late TimeMode _selectedMode;
  late DateTime _selectedDateTime;

  @override
  void initState() {
    super.initState();
    _selectedMode = widget.initialMode;
    _selectedDateTime = widget.initialDateTime ?? DateTime.now();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = HomeScreenLocalizations.of(context);

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Handle bar
            Container(
              margin: const EdgeInsets.only(top: 12),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Row(
                children: [
                  Icon(
                    Icons.schedule_rounded,
                    color: colorScheme.primary,
                    size: 24,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      l10n.whenDoYouWantToTravel,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            // Time mode options
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  _TimeModeOption(
                    icon: Icons.access_time_rounded,
                    label: l10n.leaveNow,
                    isSelected: _selectedMode == TimeMode.leaveNow,
                    onTap: () {
                      setState(() => _selectedMode = TimeMode.leaveNow);
                    },
                  ),
                  const SizedBox(height: 8),
                  _TimeModeOption(
                    icon: Icons.departure_board_rounded,
                    label: l10n.departAt.replaceAll('...', ''),
                    isSelected: _selectedMode == TimeMode.departAt,
                    onTap: () {
                      setState(() => _selectedMode = TimeMode.departAt);
                    },
                  ),
                  const SizedBox(height: 8),
                  _TimeModeOption(
                    icon: Icons.schedule_rounded,
                    label: l10n.arriveBy.replaceAll('...', ''),
                    isSelected: _selectedMode == TimeMode.arriveBy,
                    onTap: () {
                      setState(() => _selectedMode = TimeMode.arriveBy);
                    },
                  ),
                ],
              ),
            ),
            // Date/time picker (only shown when not "Leave now")
            if (_selectedMode != TimeMode.leaveNow) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: _DateTimeButton(
                        icon: Icons.calendar_today_rounded,
                        label: _formatDate(_selectedDateTime, l10n),
                        onTap: () => _selectDate(context),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _DateTimeButton(
                        icon: Icons.access_time_rounded,
                        label: _formatTime(_selectedDateTime),
                        onTap: () => _selectTime(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            // Apply button
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _applyChanges,
                  icon: const Icon(Icons.check_rounded),
                  label: Text(l10n.buttonApply),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime dt, HomeScreenLocalizations l10n) {
    final now = DateTime.now();
    final isToday =
        dt.year == now.year && dt.month == now.month && dt.day == now.day;
    final isTomorrow =
        dt.year == now.year && dt.month == now.month && dt.day == now.day + 1;

    if (isToday) return l10n.today;
    if (isTomorrow) return l10n.tomorrow;

    final months = [
      l10n.monthJan,
      l10n.monthFeb,
      l10n.monthMar,
      l10n.monthApr,
      l10n.monthMay,
      l10n.monthJun,
      l10n.monthJul,
      l10n.monthAug,
      l10n.monthSep,
      l10n.monthOct,
      l10n.monthNov,
      l10n.monthDec,
    ];
    return '${months[dt.month - 1]} ${dt.day}';
  }

  String _formatTime(DateTime dt) {
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _selectDate(BuildContext context) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDateTime,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(() {
        _selectedDateTime = DateTime(
          picked.year,
          picked.month,
          picked.day,
          _selectedDateTime.hour,
          _selectedDateTime.minute,
        );
      });
    }
  }

  Future<void> _selectTime(BuildContext context) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_selectedDateTime),
    );
    if (picked != null) {
      setState(() {
        _selectedDateTime = DateTime(
          _selectedDateTime.year,
          _selectedDateTime.month,
          _selectedDateTime.day,
          picked.hour,
          picked.minute,
        );
      });
    }
  }

  void _applyChanges() {
    HapticFeedback.mediumImpact();
    widget.cubit.setTimeMode(_selectedMode);
    if (_selectedMode != TimeMode.leaveNow) {
      widget.cubit.setDateTime(_selectedDateTime);
    }
    Navigator.of(context).pop();
    widget.onTimeChanged();
  }
}

/// Time mode selection option
class _TimeModeOption extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _TimeModeOption({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      color: isSelected
          ? colorScheme.primaryContainer
          : colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected
                  ? colorScheme.primary.withValues(alpha: 0.5)
                  : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 22,
                color: isSelected
                    ? colorScheme.onPrimaryContainer
                    : colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Text(
                label,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: isSelected
                      ? colorScheme.onPrimaryContainer
                      : colorScheme.onSurface,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              const Spacer(),
              if (isSelected)
                Icon(
                  Icons.check_circle_rounded,
                  size: 22,
                  color: colorScheme.primary,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Date/time selection button
class _DateTimeButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _DateTimeButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      color: colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: colorScheme.primary),
              const SizedBox(width: 8),
              Text(
                label,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: colorScheme.onSurface,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

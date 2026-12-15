import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';

/// State and polling behind the "Live buses" switch of the routes list.
///
/// While the switch is on it asks [provider] for the whole fleet every
/// [pollInterval] and publishes which routes have a vehicle that reported
/// recently. It never calls `provider.start()`/`stop()`: that polling belongs
/// to the home screen and stopping it would cut the buses of a trip.
class LiveRoutesController {
  LiveRoutesController({
    required OtpVehiclePositionsProvider? provider,
    required bool initiallyEnabled,
    StorageService? storage,
    DateTime Function()? now,
    Duration? pollInterval,
  }) : _provider = provider,
       _storage = storage ?? SharedPreferencesStorage(),
       _now = now ?? DateTime.now,
       _pollInterval = pollInterval,
       _enabled = ValueNotifier(initiallyEnabled);

  /// Independent from the map's own live-vehicles switch.
  static const String storageKey = 'trufi_transport_list_live_buses_enabled';

  final OtpVehiclePositionsProvider? _provider;
  final StorageService _storage;
  final DateTime Function() _now;
  final Duration? _pollInterval;

  final ValueNotifier<bool> _enabled;
  final ValueNotifier<Set<String>> _liveRouteIds = ValueNotifier(const {});

  Timer? _timer;
  bool _isRequestInFlight = false;

  /// Bumped on every stop, so a request answered after it is ignored.
  int _pollingRun = 0;

  bool get isAvailable => _provider != null;

  ValueListenable<bool> get enabled => _enabled;

  /// Feed-prefix-free ids of the routes with a fresh vehicle.
  ValueListenable<Set<String>> get liveRouteIds => _liveRouteIds;

  bool hasLiveRoute(String routeGtfsId) =>
      _liveRouteIds.value.contains(stripGtfsFeedPrefix(routeGtfsId));

  /// Reads the stored switch (absent means the first-run default) and starts
  /// polling when the feature is available and on.
  Future<void> initialize() async {
    await _storage.initialize();
    _enabled.value = await _storage.readBool(storageKey) ?? _enabled.value;
    _syncPolling();
  }

  Future<void> setEnabled(bool value) async {
    _enabled.value = value;
    _syncPolling();
    await _storage.writeBool(storageKey, value);
  }

  void dispose() {
    _stopPolling();
    _enabled.dispose();
    _liveRouteIds.dispose();
  }

  void _syncPolling() {
    if (isAvailable && _enabled.value) {
      _startPolling();
    } else {
      _stopPolling();
    }
  }

  void _startPolling() {
    if (_timer != null) return;
    unawaited(_poll());
    _timer = Timer.periodic(
      _pollInterval ?? _provider!.pollInterval,
      (_) => _poll(),
    );
  }

  void _stopPolling() {
    _pollingRun++;
    _timer?.cancel();
    _timer = null;
    if (_liveRouteIds.value.isNotEmpty) _liveRouteIds.value = const {};
  }

  Future<void> _poll() async {
    if (_isRequestInFlight) return;
    _isRequestInFlight = true;
    final run = _pollingRun;
    Set<String> liveIds;
    try {
      final fleet = await _provider!.fetchOnce();
      liveIds = _routesWithFreshVehicle(fleet);
    } catch (e) {
      // Stale badges would mislead: show none until the network is back.
      debugPrint('[LiveRoutes] fleet request failed: $e');
      liveIds = const {};
    } finally {
      _isRequestInFlight = false;
    }
    if (run == _pollingRun) _liveRouteIds.value = liveIds;
  }

  Set<String> _routesWithFreshVehicle(List<VehiclePosition> fleet) {
    final now = _now();
    return {
      for (final vehicle in fleet)
        if (vehicle.routeId != null && _isFresh(vehicle, now))
          stripGtfsFeedPrefix(vehicle.routeId!),
    };
  }

  bool _isFresh(VehiclePosition vehicle, DateTime now) {
    final timestamp = vehicle.timestamp;
    return timestamp == null ||
        now.difference(timestamp) <= realtimeMaxVehicleAge;
  }
}

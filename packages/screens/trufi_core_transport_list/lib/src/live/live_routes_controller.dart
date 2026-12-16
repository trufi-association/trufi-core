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
///
/// [isVisible] tells whether the list is the page the user is looking at;
/// while it returns false no request is made. A poll skipped that way runs
/// when [resumePendingPoll] is called, which the owner does when the list is
/// visible again. Turning the switch on fetches at once, visible or not.
class LiveRoutesController {
  LiveRoutesController({
    required OtpVehiclePositionsProvider provider,
    required bool initiallyEnabled,
    StorageService? storage,
    DateTime Function()? now,
    Duration? pollInterval,
    bool Function()? isVisible,
  }) : _provider = provider,
       _storage = storage ?? SharedPreferencesStorage(),
       _now = now ?? DateTime.now,
       _pollInterval = pollInterval,
       _isVisible = isVisible ?? _alwaysVisible,
       _enabled = ValueNotifier(initiallyEnabled);

  /// Independent from the map's own live-vehicles switch.
  static const String storageKey = 'trufi_transport_list_live_buses_enabled';

  final OtpVehiclePositionsProvider _provider;
  final StorageService _storage;
  final DateTime Function() _now;
  final Duration? _pollInterval;
  final bool Function() _isVisible;

  static bool _alwaysVisible() => true;

  final ValueNotifier<bool> _enabled;
  final ValueNotifier<Set<String>> _liveRouteIds = ValueNotifier(const {});

  Timer? _timer;
  bool _isRequestInFlight = false;
  bool _isPollPending = false;
  bool _isDisposed = false;

  /// Bumped on every stop, so a request answered after it is ignored.
  int _pollingRun = 0;

  ValueListenable<bool> get enabled => _enabled;

  /// Feed-prefix-free ids of the routes with a fresh vehicle.
  ValueListenable<Set<String>> get liveRouteIds => _liveRouteIds;

  bool hasLiveRoute(String routeGtfsId) =>
      _liveRouteIds.value.contains(stripGtfsFeedPrefix(routeGtfsId));

  /// Reads the stored switch (absent means the first-run default) and starts
  /// polling when it is on. A storage failure keeps the default; disposing
  /// meanwhile makes it a no-op.
  Future<void> initialize() async {
    bool? stored;
    try {
      await _storage.initialize();
      stored = await _storage.readBool(storageKey);
    } catch (e) {
      debugPrint('[LiveRoutes] could not read the stored switch: $e');
    }
    if (_isDisposed) return;
    if (stored != null) _enabled.value = stored;
    _syncPolling();
  }

  /// Applies [value] now; a failure to store it only loses persistence.
  Future<void> setEnabled(bool value) async {
    if (_isDisposed) return;
    _enabled.value = value;
    _syncPolling(pollEvenIfHidden: value);
    try {
      await _storage.writeBool(storageKey, value);
    } catch (e) {
      debugPrint('[LiveRoutes] could not store the switch: $e');
    }
  }

  /// Runs the poll that was skipped while the list was hidden, if any.
  void resumePendingPoll() {
    if (_isDisposed || !_isPollPending) return;
    unawaited(_poll());
  }

  void dispose() {
    _isDisposed = true;
    _stopPolling();
    _enabled.dispose();
    _liveRouteIds.dispose();
  }

  void _syncPolling({bool pollEvenIfHidden = false}) {
    if (_enabled.value) {
      _startPolling(pollEvenIfHidden: pollEvenIfHidden);
    } else {
      _stopPolling();
    }
  }

  void _startPolling({required bool pollEvenIfHidden}) {
    if (_timer != null) return;
    unawaited(_poll(ignoreVisibility: pollEvenIfHidden));
    _timer = Timer.periodic(
      _pollInterval ?? _provider.pollInterval,
      (_) => _poll(),
    );
  }

  void _stopPolling() {
    _pollingRun++;
    _isPollPending = false;
    _timer?.cancel();
    _timer = null;
    if (_liveRouteIds.value.isNotEmpty) _liveRouteIds.value = const {};
  }

  Future<void> _poll({bool ignoreVisibility = false}) async {
    if (_isRequestInFlight) return;
    if (!ignoreVisibility && !_isVisible()) {
      _isPollPending = true;
      return;
    }
    _isPollPending = false;
    _isRequestInFlight = true;
    final run = _pollingRun;
    Set<String> liveIds;
    try {
      final fleet = await _provider.fetchOnce();
      liveIds = _routesWithFreshVehicle(fleet);
    } catch (e) {
      // Stale badges would mislead: show none until the network is back.
      debugPrint('[LiveRoutes] fleet request failed: $e');
      liveIds = const {};
    } finally {
      _isRequestInFlight = false;
    }
    if (_isDisposed) return;
    if (run == _pollingRun) {
      _liveRouteIds.value = liveIds;
    } else if (_timer != null) {
      // Switched off and on during the request: do not wait a whole interval.
      unawaited(_poll());
    }
  }

  Set<String> _routesWithFreshVehicle(List<VehiclePosition> fleet) {
    final now = _now();
    return {
      for (final vehicle in fleet)
        if (vehicle.routeId != null && isFreshVehicle(vehicle, now))
          stripGtfsFeedPrefix(vehicle.routeId!),
    };
  }
}

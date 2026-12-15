import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/single_child_widget.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart' show MapsLocalizations;
import 'package:trufi_core_routing/trufi_core_routing.dart';

import '../l10n/transport_list_localizations.dart';
import 'live/live_routes_controller.dart';
import 'otp_transport_data_provider.dart';
import 'repository/transport_list_cache.dart';
import 'transport_detail_screen.dart';
import 'transport_list_content.dart';
import 'models/transport_route.dart';
import 'transport_list_data_provider.dart';
import 'widgets/operator_qr_dialog.dart';

/// Transport List screen module for TrufiApp integration with OTP and Map support.
///
/// Uses the current routing provider from [RoutingEngineManager] to fetch
/// transit routes. If the current provider doesn't support transit routes,
/// it will try to find an online provider that does.
///
/// Routes:
/// - `/routes` - shows the list of transit routes
/// - `/routes/:id` - shows route detail for the given pattern ID (path parameter)
/// Builds the link an operator QR encodes for [agencyName], or null when
/// [shareBaseUrl] cannot produce a scannable one.
///
/// A QR is read by a camera app, which resolves http(s) and nothing else:
/// a custom scheme like `trufiapp://` (or a base with no scheme at all)
/// yields a code that opens nothing, which is worse than no code —
/// operators print these and glue them inside vehicles (#953).
@visibleForTesting
String? operatorQrLink(String? shareBaseUrl, String agencyName) {
  if (shareBaseUrl == null) return null;
  final base = Uri.tryParse(shareBaseUrl);
  if (base == null ||
      (base.scheme != 'http' && base.scheme != 'https') ||
      base.host.isEmpty) {
    return null;
  }
  return Uri(
    scheme: base.scheme,
    host: base.host,
    port: base.hasPort ? base.port : null,
    path: '/routes',
    queryParameters: {'operator': agencyName},
  ).toString();
}

class TransportListTrufiScreen extends TrufiScreen {
  final TransportListDataProvider Function(BuildContext context)?
  dataProviderBuilder;

  /// Base https URL used to build the shareable/printable operator QR
  /// links (e.g. `https://app.trufi.app` → `https://app.trufi.app/routes?
  /// Base https URL the operator QR encodes (`<base>/routes?operator=X`).
  /// Mirrors `HomeScreenConfig.shareBaseUrl`. A QR is read by a camera,
  /// which cannot resolve a custom scheme, so this is the only source of
  /// a scannable link: when it is null (or not http/https) the QR
  /// affordances are hidden instead of emitting a code that opens
  /// nothing.
  final String? shareBaseUrl;

  /// [TransportDetailScreen.showStops] for the `/routes/:id` detail:
  /// `false` keeps the stops out of it (timeline, count, map dots) for
  /// feeds whose stops are synthetic (trufi-sanaa#18).
  final bool showStops;

  /// Adds the live buses switch, the "Live" chip and the per-route badge to
  /// the routes list. Off by default; it only shows when the current routing
  /// engine serves OTP vehicle positions.
  final bool liveBuses;

  /// Value of the live buses switch until the user changes it. Off by
  /// default, like `HomeScreenConfig.liveVehiclesInitiallyEnabled`.
  final bool liveBusesInitiallyEnabled;

  TransportListTrufiScreen({
    this.dataProviderBuilder,
    this.shareBaseUrl,
    this.showStops = true,
    this.liveBuses = false,
    this.liveBusesInitiallyEnabled = false,
  });

  @override
  String get id => 'transport_list';

  @override
  String get path => '/routes';

  @override
  Widget Function(BuildContext context) get builder =>
      (_) => _TransportListScreenWidget(
        dataProviderBuilder: dataProviderBuilder,
        shareBaseUrl: shareBaseUrl,
        liveBuses: liveBuses,
        liveBusesInitiallyEnabled: liveBusesInitiallyEnabled,
      );

  @override
  List<TrufiSubRoute> get subRoutes => [
    TrufiSubRoute(
      path: ':id', // Path parameter - matches /routes/xxx
      builder: (context, params) {
        final routeId = params['id'];
        if (routeId == null || routeId.isEmpty) {
          return _TransportListScreenWidget(
            dataProviderBuilder: dataProviderBuilder,
          );
        }

        final Future<TransportRouteDetails?> Function(String) getDetails;
        if (dataProviderBuilder != null) {
          final provider = dataProviderBuilder!(context);
          getDetails = (code) async {
            await provider.load();
            return provider.getRouteDetails(code);
          };
        } else {
          getDetails = TransportDetailScreen.createGetRouteDetails(context);
        }

        return TransportDetailScreen(
          routeCode: routeId,
          getRouteDetails: getDetails,
          showStops: showStops,
          liveBuses: liveBuses,
        );
      },
    ),
  ];

  @override
  List<LocalizationsDelegate> get localizationsDelegates => [
    ...TransportListLocalizations.localizationsDelegates,
    MapsLocalizations.delegate,
  ];

  @override
  List<SingleChildWidget> get providers => [];

  @override
  bool get hasOwnAppBar => true;

  @override
  ScreenMenuItem? get menuItem =>
      const ScreenMenuItem(icon: Icons.directions_bus, order: 1);

  @override
  String getLocalizedTitle(BuildContext context) {
    return TransportListLocalizations.of(context).menuTransportList;
  }
}

class _TransportListScreenWidget extends StatefulWidget {
  final TransportListDataProvider Function(BuildContext context)?
  dataProviderBuilder;
  final String? shareBaseUrl;
  final bool liveBuses;
  final bool liveBusesInitiallyEnabled;

  const _TransportListScreenWidget({
    this.dataProviderBuilder,
    this.shareBaseUrl,
    this.liveBuses = false,
    this.liveBusesInitiallyEnabled = false,
  });

  @override
  State<_TransportListScreenWidget> createState() =>
      _TransportListScreenWidgetState();
}

class _TransportListScreenWidgetState
    extends State<_TransportListScreenWidget> {
  TransportListDataProvider? _dataProvider;
  TransportListCache? _cache;
  LiveRoutesController? _liveRoutes;
  AppLifecycleListener? _lifecycleListener;
  bool _initialized = false;

  /// False while another page covers the list (a refresh menu does not).
  bool _isListOnstage = true;
  bool _isAppResumed = true;

  /// Last `operator` query parameter applied from the URL. Tracked so the
  /// URL only drives the filter when it actually changes — a user clearing
  /// the filter in the UI isn't fought by an unchanged URL.
  String? _appliedOperator;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isListOnstage = TickerMode.valuesOf(context).enabled;
    _liveRoutes?.resumePendingPoll();

    // Initialize data provider with routing engine from context
    if (!_initialized) {
      _initialized = true;
      _initializeDataProvider();
      if (widget.liveBuses) _initializeLiveRoutes();
    }

    _syncOperatorFromUrl();
  }

  /// Applies the `operator` query parameter of `/routes?operator=...`
  /// deep links (QR codes at stops/vehicles) as the agency filter.
  void _syncOperatorFromUrl() {
    Uri uri;
    try {
      uri = GoRouterState.of(context).uri;
    } catch (_) {
      // Not hosted under GoRouter (e.g. embedded usage) — nothing to sync.
      return;
    }

    // Only sync while the list route itself is active; when a detail
    // sub-route is on top the URL has no `operator` and syncing would
    // wrongly clear the filter underneath it.
    if (uri.path != '/routes') return;

    final operator = uri.queryParameters['operator'];
    if (operator == _appliedOperator) return;
    _appliedOperator = operator;
    _dataProvider?.setAgencyFilter(operator);
  }

  /// Clears the agency filter and drops the `operator` parameter from the
  /// URL so the address bar/share state stays consistent.
  void _clearAgencyFilter() {
    _dataProvider?.setAgencyFilter(null);
    try {
      final router = GoRouter.of(context);
      final uri = router.routeInformationProvider.value.uri;
      if (uri.path == '/routes' &&
          uri.queryParameters.containsKey('operator')) {
        router.replace('/routes');
      }
    } catch (_) {
      // Not hosted under GoRouter — the in-memory filter is already cleared.
    }
  }

  String? _operatorLink(String agencyName) =>
      operatorQrLink(widget.shareBaseUrl, agencyName);

  void _showOperatorQr(String agencyName) {
    final link = _operatorLink(agencyName);
    if (link == null) return;
    showOperatorQrDialog(context, operatorName: agencyName, link: link);
  }

  /// Whether scannable QR links can be built at all — gates the buttons.
  bool get _canShareOperatorQr => _operatorLink('') != null;

  void _initializeDataProvider() {
    if (widget.dataProviderBuilder != null) {
      _dataProvider = widget.dataProviderBuilder!(context);
    } else {
      _cache = TransportListCache();
      _cache!.initialize();

      final routingManager = RoutingEngineManager.read(context);

      _dataProvider = OtpTransportDataProvider(
        manager: routingManager,
        cache: _cache,
      );
    }
  }

  /// The list's live buses need the OTP vehicle positions; with any other
  /// provider the feature stays hidden.
  void _initializeLiveRoutes() {
    final provider = RoutingEngineManager.read(
      context,
    ).currentEngine.realtimeVehiclesProvider;
    if (provider is! OtpVehiclePositionsProvider) return;
    _liveRoutes = LiveRoutesController(
      provider: provider,
      initiallyEnabled: widget.liveBusesInitiallyEnabled,
      isVisible: () => mounted && _isListOnstage && _isAppResumed,
    );
    _lifecycleListener = AppLifecycleListener(
      onStateChange: (state) {
        _isAppResumed = state == AppLifecycleState.resumed;
        if (_isAppResumed) _liveRoutes?.resumePendingPoll();
      },
    );
    unawaited(_liveRoutes!.initialize());
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    _liveRoutes?.dispose();
    _dataProvider?.dispose();
    _cache?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dataProvider = _dataProvider;
    if (dataProvider == null) {
      return const Center(child: CircularProgressIndicator());
    }

    // This widget only shows the list - detail is handled by sub-route
    return TransportListContent(
      dataProvider: dataProvider,
      liveRoutes: _liveRoutes,
      onClearAgencyFilter: _clearAgencyFilter,
      onShowOperatorQr: _canShareOperatorQr ? _showOperatorQr : null,
      onRouteTap: (route) {
        // Push to /routes/{id} so pop() returns here
        // URL updates automatically via GoRouter.optionURLReflectsImperativeAPIs
        final encodedId = Uri.encodeComponent(route.code);
        context.push('/routes/$encodedId');
      },
    );
  }
}

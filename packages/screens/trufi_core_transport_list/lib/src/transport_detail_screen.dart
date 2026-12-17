import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:trufi_core_base_widgets/trufi_core_base_widgets.dart';
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart'
    show VehiclePosition, isFreshVehicle;
import 'package:trufi_core_maps/trufi_core_maps.dart';
import 'package:trufi_core_routing/trufi_core_routing.dart';
import 'package:trufi_core_routing_ui/trufi_core_routing_ui.dart'
    show RouteBadge, RouteBadgeVariant;
import 'package:trufi_core_utils/trufi_core_utils.dart';

import '../l10n/transport_list_localizations.dart';
import 'models/transport_route.dart';
import 'widgets/transport_list_states.dart';

/// Returns a darkened version of [color] if it's too light for use as
/// foreground (icons, dots) on white/light backgrounds.
Color _foregroundColor(Color color) {
  if (color.computeLuminance() > 0.4) {
    final hsl = HSLColor.fromColor(color);
    return hsl.withLightness((hsl.lightness * 0.5).clamp(0.0, 0.5)).toColor();
  }
  return color;
}

/// Callback type for moving the map to a specific location
typedef MapMoveCallback = void Function(double latitude, double longitude);

/// Callback type for selecting a stop on the map
typedef StopSelectionCallback = void Function(int? stopIndex);

/// Screen showing transport route details with map and stops.
///
/// The map is automatically provided by [MapEngineManager] from the context.
class TransportDetailScreen extends StatefulWidget {
  final String routeCode;
  final Future<TransportRouteDetails?> Function(String code) getRouteDetails;
  final Uri? shareBaseUri;

  /// Callback when close/back button is pressed.
  /// If not provided, uses Navigator.pop().
  final VoidCallback? onClose;

  /// Whether the route's stops are part of the detail: the timeline sheet
  /// (the side panel list on wide screens), the stop count in the stats
  /// card and the intermediate dots on the map.
  ///
  /// Feeds built for a city with no stops mapped carry synthetic ones — the
  /// GTFS builder invents a stop every 100 m along the shape — and showing
  /// them as if they were real misleads riders (trufi-sanaa#18). With
  /// `false` the detail keeps what is true: the line on the map with its
  /// terminals, the route identity, operating hours, distance and mode.
  /// The phone layout then shows a fixed summary card instead of the
  /// draggable sheet, so the map keeps the whole screen.
  final bool showStops;

  /// Whether the map draws the live buses of this route's direction (the
  /// one this screen shows; those of the other direction belong to its own
  /// screen) over its shape, polled every `pollInterval` of the OTP vehicle
  /// provider of the current routing engine. Needs a [RoutingEngineManager]
  /// in the context; with `false` nothing is requested.
  final bool liveBuses;

  const TransportDetailScreen({
    super.key,
    required this.routeCode,
    required this.getRouteDetails,
    this.shareBaseUri,
    this.onClose,
    this.showStops = true,
    this.liveBuses = false,
  });

  /// Creates a getRouteDetails function using RoutingEngineManager from context.
  /// Use this when embedding TransportDetailScreen directly (not via show()).
  static Future<TransportRouteDetails?> Function(String) createGetRouteDetails(
    BuildContext context,
  ) {
    return _createGetRouteDetails(context);
  }

  /// Shows the transport detail screen.
  ///
  /// Navigates to `/routes/:id` using path parameter.
  /// Uses push() so pop() can return to the previous screen.
  /// URL updates automatically via GoRouter.optionURLReflectsImperativeAPIs.
  static void show(BuildContext context, {required String routeCode}) {
    final encodedId = Uri.encodeComponent(routeCode);
    context.push('/routes/$encodedId');
  }

  /// Creates a getRouteDetails function using RoutingEngineManager from context.
  static Future<TransportRouteDetails?> Function(String) _createGetRouteDetails(
    BuildContext context,
  ) {
    final routingManager = RoutingEngineManager.read(context);

    return (String code) async {
      final route = await routingManager.fetchRouteById(code);
      if (route == null) return null;
      return TransportRouteDetails(
        id: route.id,
        code: route.code,
        name: route.name,
        shortName: route.route?.shortName,
        longName: route.route?.longName,
        backgroundColor: route.route?.color != null
            ? Color(int.parse('FF${route.route!.color}', radix: 16))
            : null,
        textColor: route.route?.textColor != null
            ? Color(int.parse('FF${route.route!.textColor}', radix: 16))
            : null,
        agencyName: route.route?.agencyName,
        headsign: route.headsign,
        directionId: route.directionId,
        geometry: route.geometry
            ?.map((p) => (latitude: p.latitude, longitude: p.longitude))
            .toList(),
        stops: route.stops
            ?.map(
              (s) => TransportStop(
                id: s.name,
                name: s.name,
                latitude: s.lat,
                longitude: s.lon,
                longName: s.longName,
              ),
            )
            .toList(),
      );
    };
  }

  @override
  State<TransportDetailScreen> createState() => _TransportDetailScreenState();
}

class _TransportDetailScreenState extends State<TransportDetailScreen>
    with SingleTickerProviderStateMixin {
  TransportRouteDetails? _route;
  bool _isLoading = false; // Only show loading if data takes > 200ms
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  late AnimationController _fadeController;
  MapMoveCallback? _mapMoveCallback;
  StopSelectionCallback? _stopSelectionCallback;
  int? _selectedStopIndex;
  double? _headerMinSize; // Computed from measured header height
  // What the fixed summary card covers of the map, from its bottom edge
  // (card, margins and safe-area inset), measured after layout; the camera
  // fit reserves exactly that instead of the sheet's 30 %.
  double? _summaryCardInset;

  @override
  void initState() {
    super.initState();
    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    _loadRoute();
  }

  @override
  void dispose() {
    _fadeController.dispose();
    super.dispose();
  }

  /// Handles close/back action - goes back to previous screen.
  void _handleClose() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else if (context.canPop()) {
      // Pop to go back to where user came from (home, routes list, etc.)
      context.pop();
    } else {
      // Fallback if there's nothing to pop (e.g., direct URL access)
      context.go('/routes');
    }
  }

  /// Builds the map widget using MapEngineManager from context.
  /// [bottomInset] is what covers the bottom of the map (see
  /// [_RouteMapView.bottomInset]); null stands for the stops sheet.
  Widget _buildMap(BuildContext context, {double? bottomInset}) {
    return _RouteMapView(
      route: _route,
      showStops: widget.showStops,
      liveProvider: _liveVehiclesProvider(context),
      routeGtfsId: _route?.routeGtfsId,
      directionId: _route?.directionId,
      bottomInset: bottomInset,
      registerMapMoveCallback: (callback) => _mapMoveCallback = callback,
      registerStopSelectionCallback: (callback) =>
          _stopSelectionCallback = callback,
    );
  }

  /// The OTP vehicle provider of the current routing engine, only resolved
  /// (so a [RoutingEngineManager] is only required) when [liveBuses] is on.
  OtpVehiclePositionsProvider? _liveVehiclesProvider(BuildContext context) {
    if (!widget.liveBuses) return null;
    final provider = RoutingEngineManager.read(
      context,
    ).currentEngine.realtimeVehiclesProvider;
    return provider is OtpVehiclePositionsProvider ? provider : null;
  }

  Future<void> _loadRoute() async {
    setState(() => _isLoading = true);
    try {
      final route = await widget.getRouteDetails(widget.routeCode);
      if (mounted) {
        setState(() {
          _route = route;
          _isLoading = false;
        });
        _fadeController.forward();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              TransportListLocalizations.of(context).routeLoadError,
            ),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final localization = TransportListLocalizations.of(context);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      extendBodyBehindAppBar: true,
      appBar: _buildAppBar(context, localization, theme, colorScheme),
      body: _buildBody(context),
    );
  }

  PreferredSizeWidget? _buildAppBar(
    BuildContext context,
    TransportListLocalizations localization,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    // No AppBar - we'll use a custom header in the body
    return null;
  }

  Widget _buildTopBar(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final routeColor = _route?.backgroundColor ?? colorScheme.primary;

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              // Back button
              Material(
                color: colorScheme.surface.withValues(alpha: 0.95),
                borderRadius: BorderRadius.circular(12),
                elevation: 2,
                shadowColor: Colors.black26,
                child: InkWell(
                  onTap: () {
                    HapticFeedback.lightImpact();
                    _handleClose();
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.arrow_back_rounded,
                      color: colorScheme.onSurface,
                      size: 22,
                    ),
                  ),
                ),
              ),

              const SizedBox(width: 12),

              // Route title card (only show when route is loaded)
              if (_route != null)
                Expanded(
                  child: Material(
                    color: colorScheme.surface.withValues(alpha: 0.95),
                    borderRadius: BorderRadius.circular(14),
                    elevation: 2,
                    shadowColor: Colors.black26,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          // Route badge
                          RouteBadge(
                            label: _route!.displayName,
                            color: routeColor,
                            textColor: _route!.textColor,
                            icon: _route!.modeIcon,
                            variant: RouteBadgeVariant.pill,
                          ),
                          const SizedBox(width: 10),
                          // Route corridor + variant. Mirrors TransportTile's
                          // title/subtitle: longName for the corridor
                          // ("Trufi 134"), headsign for the variant ("Verde",
                          // "Rojo") or destination when no variant exists.
                          Expanded(
                            child: _RouteIdentity(
                              route: _route!,
                              theme: theme,
                              colorScheme: colorScheme,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                const Spacer(),

              const SizedBox(width: 12),

              // Share button
              if (_route != null && widget.shareBaseUri != null)
                Material(
                  color: colorScheme.surface.withValues(alpha: 0.95),
                  borderRadius: BorderRadius.circular(12),
                  elevation: 2,
                  shadowColor: Colors.black26,
                  child: InkWell(
                    onTap: () {
                      HapticFeedback.lightImpact();
                      _shareRoute();
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.share_rounded,
                        color: colorScheme.onSurface,
                        size: 22,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Returns the side panel width based on screen width.
  double _getSidePanelWidth(double screenWidth) {
    if (screenWidth >= 1200) return 420;
    if (screenWidth >= 900) return 380;
    return 340;
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (_isLoading) {
      return Stack(
        children: [
          Positioned.fill(
            child: TransportLoadingState(
              message: TransportListLocalizations.of(context).loadingRoute,
            ),
          ),
          _buildBackButton(context, colorScheme),
        ],
      );
    }

    if (_route == null) {
      return Stack(
        children: [
          Positioned.fill(child: _ErrorState(onRetry: () => _handleClose())),
          _buildBackButton(context, colorScheme),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // Responsive layout: use side panel for wide screens (≥600px)
        final isWideScreen = constraints.maxWidth >= 600;
        final sidePanelWidth = _getSidePanelWidth(constraints.maxWidth);

        if (isWideScreen) {
          return _buildWideLayout(context, theme, colorScheme, sidePanelWidth);
        } else {
          return _buildNarrowLayout(context, theme, colorScheme);
        }
      },
    );
  }

  /// Builds the layout for wide screens with side panel on the left.
  Widget _buildWideLayout(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    double sidePanelWidth,
  ) {
    return Stack(
      children: [
        // Map - positioned to the right of side panel
        Positioned(
          top: 0,
          left: sidePanelWidth,
          bottom: 0,
          right: 0,
          child: FadeTransition(
            opacity: _fadeController,
            child: _buildMap(context),
          ),
        ),

        // Side panel on the left
        _buildSidePanel(context, theme, colorScheme, sidePanelWidth),

        // Top bar with route info - only over the map area
        Positioned(
          top: 0,
          left: sidePanelWidth,
          right: 0,
          child: _buildTopBarContent(context, theme, colorScheme),
        ),
      ],
    );
  }

  /// Builds the side panel for wide screens.
  Widget _buildSidePanel(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    double width,
  ) {
    final routeColor = _route?.backgroundColor ?? colorScheme.primary;

    return Positioned(
      top: 0,
      left: 0,
      bottom: 0,
      width: width,
      child: Container(
        decoration: BoxDecoration(
          color: colorScheme.surface,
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
              // Header with back button and route info
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    // Back button
                    Material(
                      color: colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        onTap: () {
                          HapticFeedback.lightImpact();
                          _handleClose();
                        },
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.arrow_back_rounded,
                            color: colorScheme.onSurface,
                            size: 22,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    // Route badge
                    if (_route != null)
                      RouteBadge(
                        label: _route!.displayName,
                        color: routeColor,
                        textColor: _route!.textColor,
                        icon: _route!.modeIcon,
                        variant: RouteBadgeVariant.pill,
                      ),
                    const SizedBox(width: 12),
                    // Route corridor + variant (same shape as the list tile).
                    if (_route != null)
                      Expanded(
                        child: _RouteIdentity(
                          route: _route!,
                          theme: theme,
                          colorScheme: colorScheme,
                        ),
                      )
                    else
                      const Spacer(),
                    // Share button
                    if (_route != null && widget.shareBaseUri != null)
                      Material(
                        color: colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          onTap: () {
                            HapticFeedback.lightImpact();
                            _shareRoute();
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            width: 44,
                            height: 44,
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.share_rounded,
                              color: colorScheme.onSurface,
                              size: 22,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // Stops content - scrollable
              Expanded(
                child: _SidePanelStopsContent(
                  route: _route!,
                  showStops: widget.showStops,
                  selectedStopIndex: _selectedStopIndex,
                  onStopTap: (index, lat, lng) {
                    HapticFeedback.selectionClick();
                    setState(() => _selectedStopIndex = index);
                    _mapMoveCallback?.call(lat, lng);
                    _stopSelectionCallback?.call(index);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Builds the layout for narrow screens with bottom sheet.
  Widget _buildNarrowLayout(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Stack(
      children: [
        // Map
        Positioned.fill(
          child: FadeTransition(
            opacity: _fadeController,
            child: _buildMap(
              context,
              bottomInset: widget.showStops ? null : _summaryCardInset,
            ),
          ),
        ),

        // Top bar with route info
        _buildTopBar(context, theme, colorScheme),

        // Bottom sheet with the stops — or, when they are hidden, a fixed
        // summary card that leaves the map free to pan and zoom.
        if (widget.showStops)
          LayoutBuilder(
            builder: (context, constraints) {
              final screenHeight = constraints.maxHeight;
              // Grabber height in TrufiBottomSheet: 12 top + 4 bar + 8 bottom = 24
              const grabberHeight = 24.0;
              final minSize = _headerMinSize != null
                  ? ((_headerMinSize! + grabberHeight) / screenHeight).clamp(
                      0.1,
                      0.4,
                    )
                  : 0.12;
              final snapSizes = [minSize, 0.35, 0.85];

              return TrufiBottomSheet(
                controller: _sheetController,
                initialChildSize: 0.35,
                minChildSize: minSize,
                maxChildSize: 0.85,
                snap: true,
                snapSizes: snapSizes,
                builder: (context, scrollController) => _StopsSheetContent(
                  route: _route!,
                  scrollController: scrollController,
                  selectedStopIndex: _selectedStopIndex,
                  onHeaderMeasured: (height) {
                    if (_headerMinSize != height) {
                      setState(() => _headerMinSize = height);
                    }
                  },
                  onStopTap: (index, lat, lng) {
                    HapticFeedback.selectionClick();
                    setState(() => _selectedStopIndex = index);
                    _mapMoveCallback?.call(lat, lng);
                    _stopSelectionCallback?.call(index);
                  },
                ),
              );
            },
          )
        else
          _buildSummaryCard(),
      ],
    );
  }

  /// What replaces the stops sheet when [TransportDetailScreen.showStops]
  /// is false: the same summary (terminals, hours, distance, mode) on a
  /// card with nothing to drag — no grabber, no snap points — so the map
  /// keeps the whole screen for panning and zooming. The card reports its
  /// height so the camera fit reserves that much and no more.
  Widget _buildSummaryCard() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: _SummaryCard(
        route: _route!,
        onMeasured: (height) {
          if (_summaryCardInset != height) {
            setState(() => _summaryCardInset = height);
          }
        },
      ),
    );
  }

  /// Builds just the content of the top bar (for wide screen layout).
  Widget _buildTopBarContent(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return SafeArea(
      bottom: false,
      left: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            // Only show share button on the map area for wide screens
            // (back button and route info are in the side panel)
          ],
        ),
      ),
    );
  }

  /// Simple back button for loading/error states
  Widget _buildBackButton(BuildContext context, ColorScheme colorScheme) {
    return Positioned(
      top: 0,
      left: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Material(
            color: colorScheme.surface.withValues(alpha: 0.95),
            borderRadius: BorderRadius.circular(12),
            elevation: 2,
            shadowColor: Colors.black26,
            child: InkWell(
              onTap: () {
                HapticFeedback.lightImpact();
                _handleClose();
              },
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                child: Icon(
                  Icons.arrow_back_rounded,
                  color: colorScheme.onSurface,
                  size: 22,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _shareRoute() {
    if (_route == null || widget.shareBaseUri == null) return;
    final uri = widget.shareBaseUri!.replace(
      queryParameters: {'id': _route!.code},
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          TransportListLocalizations.of(context).shareRouteMessage('$uri'),
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}

/// Content for the stops bottom sheet
/// Helper class for calculating route distance.
class _RouteDistanceCalculator {
  /// Calculates the total distance of the route in kilometers using Haversine formula.
  static double calculate(
    List<({double latitude, double longitude})>? geometry,
  ) {
    if (geometry == null || geometry.length < 2) return 0;

    double totalDistance = 0;
    for (int i = 0; i < geometry.length - 1; i++) {
      totalDistance += _haversineDistance(
        geometry[i].latitude,
        geometry[i].longitude,
        geometry[i + 1].latitude,
        geometry[i + 1].longitude,
      );
    }
    return totalDistance;
  }

  /// Haversine formula to calculate distance between two coordinates in km.
  static double _haversineDistance(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const earthRadius = 6371.0; // km
    final dLat = _toRadians(lat2 - lat1);
    final dLon = _toRadians(lon2 - lon1);
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_toRadians(lat1)) *
            math.cos(_toRadians(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return earthRadius * c;
  }

  static double _toRadians(double degrees) => degrees * math.pi / 180;

  /// Formats distance for display, honoring the locale's decimal
  /// separator and unit strings (#945): "15,8 km" for Spanish, "15.8 km"
  /// for English — and whatever a city's extra languages define.
  static String format(BuildContext context, double km) {
    final l10n = TransportListLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    if (km < 1) {
      return l10n.distanceMeters(
        safeNumberFormat('#,##0', locale).format((km * 1000).round()),
      );
    }
    return l10n.distanceKilometers(
      safeNumberFormat('#,##0.0', locale).format(km),
    );
  }
}

/// Content for the stops bottom sheet
class _StopsSheetContent extends StatefulWidget {
  final TransportRouteDetails route;
  final ScrollController scrollController;
  final int? selectedStopIndex;
  final void Function(int index, double lat, double lng)? onStopTap;
  final void Function(double headerHeight)? onHeaderMeasured;

  const _StopsSheetContent({
    required this.route,
    required this.scrollController,
    this.selectedStopIndex,
    this.onStopTap,
    this.onHeaderMeasured,
  });

  @override
  State<_StopsSheetContent> createState() => _StopsSheetContentState();
}

class _StopsSheetContentState extends State<_StopsSheetContent> {
  final _headerKey = GlobalKey();
  double _headerHeight = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureHeader());
  }

  @override
  void didUpdateWidget(covariant _StopsSheetContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureHeader());
  }

  void _measureHeader() {
    final box = _headerKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.size.height != _headerHeight) {
      setState(() => _headerHeight = box.size.height);
      widget.onHeaderMeasured?.call(box.size.height);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    // Backend returns stops in cronological order of the pattern's trip
    // (first = origin, last = destination) for both directionId 0 and 1, so
    // we use them as-is. See #870.
    final stops = widget.route.stops ?? [];

    final header = KeyedSubtree(
      key: _headerKey,
      child: _RouteSummary(route: widget.route),
    );

    // Before measurement, use Column so the header can size itself.
    // After measurement, switch to CustomScrollView with pinned header.
    if (_headerHeight == 0) {
      return Column(
        children: [
          header,
          Expanded(child: ListView(controller: widget.scrollController)),
        ],
      );
    }

    return CustomScrollView(
      controller: widget.scrollController,
      slivers: [
        // Pinned header — stays fixed at top, drag on it still expands the sheet
        SliverPersistentHeader(
          pinned: true,
          delegate: _SliverHeaderDelegate(child: header, height: _headerHeight),
        ),

        // Stops list
        if (stops.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: _EmptyStopsInline(),
          )
        else
          SliverList(
            delegate: SliverChildBuilderDelegate((context, index) {
              final stop = stops[index];
              final isFirst = index == 0;
              final isLast = index == stops.length - 1;
              final isSelected = widget.selectedStopIndex == index;
              final routeColor =
                  widget.route.backgroundColor ?? colorScheme.primary;

              return _StopTimelineItem(
                stop: stop,
                isFirst: isFirst,
                isLast: isLast,
                isSelected: isSelected,
                routeColor: _foregroundColor(routeColor),
                onTap: widget.onStopTap != null
                    ? () {
                        HapticFeedback.selectionClick();
                        widget.onStopTap!(index, stop.latitude, stop.longitude);
                      }
                    : null,
              );
            }, childCount: stops.length),
          ),

        // Room for the system navigation bar so the last stop scrolls clear
        // of it (trufi-lima#3). Not after the empty state, which already
        // fills the view.
        if (stops.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewPaddingOf(context).bottom,
            ),
          ),
      ],
    );
  }
}

/// The fixed summary card of the phone layout without stops: the
/// [_RouteSummary] on a floating card (surface 0.95, radius 16, elevation
/// 2 — the style of the top bar) above the bottom safe area.
///
/// After every layout that changes it, [onMeasured] gets the height of the
/// whole block — card, margins and safe-area inset, i.e. what it covers of
/// the map from the bottom edge — the way the stops sheet reports its
/// header, so the camera fit can reserve exactly that.
class _SummaryCard extends StatefulWidget {
  final TransportRouteDetails route;
  final ValueChanged<double>? onMeasured;

  const _SummaryCard({required this.route, this.onMeasured});

  @override
  State<_SummaryCard> createState() => _SummaryCardState();
}

class _SummaryCardState extends State<_SummaryCard> {
  final _key = GlobalKey();
  double? _height;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void didUpdateWidget(covariant _SummaryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  void _measure() {
    if (!mounted) return;
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || box.size.height == _height) return;
    _height = box.size.height;
    widget.onMeasured?.call(_height!);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SafeArea(
      key: _key,
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Material(
          color: colorScheme.surface.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(16),
          elevation: 2,
          shadowColor: Colors.black26,
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: _RouteSummary(route: widget.route, showStops: false),
          ),
        ),
      ),
    );
  }
}

/// What the stops sheet pins above its timeline: origin → destination,
/// the operating-hours badge and the distance / stops / mode card. With
/// [showStops] false it is the whole detail: no stop count, no "Stops"
/// label, and the terminals come from the route name only — never from
/// the first/last stop, which is what must not leak when stops are
/// synthetic.
class _RouteSummary extends StatelessWidget {
  final TransportRouteDetails route;
  final bool showStops;

  const _RouteSummary({required this.route, this.showStops = true});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    // Stops arrive in trip order (first = origin, last = destination) for
    // both directions (#870).
    final stops = route.stops ?? [];
    final routeColor = route.backgroundColor ?? colorScheme.primary;
    final distance = _RouteDistanceCalculator.calculate(route.geometry);

    // Origin/destination labels for the timeline header.
    // Prefer the trip's actual first/last stop (always available when
    // we have stops), and fall back to longName parsing for legacy
    // feeds that pack "<from> → <to>" into route_long_name.
    String? originLabel;
    String? destinationLabel;
    if (showStops && stops.length >= 2) {
      originLabel = stops.first.name;
      destinationLabel = stops.last.name;
    } else if (route.hasOriginDestination) {
      originLabel = route.directionId == 1
          ? route.longNameLast
          : route.longNameStart;
      destinationLabel = route.directionId == 1
          ? route.longNameStart
          : route.longNameLast;
    }
    final hasOriginDestination =
        originLabel != null &&
        destinationLabel != null &&
        originLabel.isNotEmpty &&
        destinationLabel.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Origin/Destination header (Google Maps style)
        if (hasOriginDestination)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Timeline indicators (green dot, dotted line, red dot)
                Column(
                  children: [
                    // Green origin dot
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Colors.green,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.green.shade700,
                          width: 2,
                        ),
                      ),
                    ),
                    // Dotted line
                    CustomPaint(
                      size: const Size(2, 28),
                      painter: _DottedLinePainter(
                        color: colorScheme.outlineVariant,
                      ),
                    ),
                    // Red destination dot
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Colors.red,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.red.shade700,
                          width: 2,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 12),
                // Origin and destination text
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Origin
                      _CopyOnLongPress(
                        text: originLabel,
                        child: Text(
                          originLabel,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurface,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(height: 16),
                      // Destination
                      _CopyOnLongPress(
                        text: destinationLabel,
                        child: Text(
                          destinationLabel,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurface,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

        // Operating hours indicator (when the feed exposes service
        // calendar + frequencies). One-line dot+label so the user
        // sees "is the bus running right now?" before committing.
        if (route.serviceHours != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: ServiceHoursIndicator(serviceHours: route.serviceHours!),
          ),

        // Route statistics
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: routeColor.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: routeColor.withValues(alpha: 0.2)),
            ),
            child: Row(
              children: [
                // Distance
                Expanded(
                  child: _StatItem(
                    icon: Icons.straighten_rounded,
                    label: TransportListLocalizations.of(context).labelDistance,
                    value: _RouteDistanceCalculator.format(context, distance),
                    color: _foregroundColor(routeColor),
                  ),
                ),
                if (showStops) ...[
                  Container(
                    width: 1,
                    height: 32,
                    color: colorScheme.outlineVariant.withValues(alpha: 0.3),
                  ),
                  // Stops
                  Expanded(
                    child: _StatItem(
                      icon: Icons.pin_drop_rounded,
                      label: TransportListLocalizations.of(context).labelStops,
                      value: '${stops.length}',
                      color: _foregroundColor(routeColor),
                    ),
                  ),
                ],
                Container(
                  width: 1,
                  height: 32,
                  color: colorScheme.outlineVariant.withValues(alpha: 0.3),
                ),
                // Mode
                Expanded(
                  child: _StatItem(
                    icon: route.modeIcon != null
                        ? null
                        : Icons.directions_bus_rounded,
                    customIcon: route.modeIcon,
                    label: TransportListLocalizations.of(context).labelMode,
                    value: _localizedModeName(
                      route.modeName,
                      TransportListLocalizations.of(context),
                    ),
                    color: _foregroundColor(routeColor),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Stops header with divider
        if (showStops)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                Text(
                  TransportListLocalizations.of(context).labelStops,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Divider(
                    color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Delegate for pinned header with a known height.
class _SliverHeaderDelegate extends SliverPersistentHeaderDelegate {
  final Widget child;
  final double height;

  _SliverHeaderDelegate({required this.child, required this.height});

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Material(color: Theme.of(context).colorScheme.surface, child: child);
  }

  @override
  bool shouldRebuild(covariant _SliverHeaderDelegate oldDelegate) =>
      height != oldDelegate.height || child != oldDelegate.child;
}

/// Inline empty stops state for sliver
class _EmptyStopsInline extends StatelessWidget {
  const _EmptyStopsInline();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.location_off_rounded,
            size: 48,
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 12),
          Text(
            TransportListLocalizations.of(context).noStopsAvailable,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Timeline stop item
class _StopTimelineItem extends StatelessWidget {
  final TransportStop stop;
  final bool isFirst;
  final bool isLast;
  final bool isSelected;
  final Color routeColor;
  final VoidCallback? onTap;

  const _StopTimelineItem({
    required this.stop,
    required this.isFirst,
    required this.isLast,
    this.isSelected = false,
    required this.routeColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isTerminal = isFirst || isLast;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      decoration: BoxDecoration(
        color: isSelected
            ? routeColor.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          // Long-press copies the stop name (trufi-sanaa#9); tap still
          // centres the map on the stop.
          onLongPress: () => copyToClipboard(
            context,
            stop.name,
            confirmation: TransportListLocalizations.of(
              context,
            ).copiedToClipboard,
          ),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                // Timeline indicator
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: isSelected ? 16 : 12,
                  height: isSelected ? 16 : 12,
                  decoration: BoxDecoration(
                    color: isSelected
                        ? routeColor
                        : (isTerminal ? routeColor : colorScheme.surface),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected ? Colors.white : routeColor,
                      width: isSelected ? 3 : 2,
                    ),
                    boxShadow: isSelected
                        ? [
                            BoxShadow(
                              color: routeColor.withValues(alpha: 0.4),
                              blurRadius: 6,
                              spreadRadius: 1,
                            ),
                          ]
                        : null,
                  ),
                ),
                const SizedBox(width: 12),
                // Stop name
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        stop.name,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: (isTerminal || isSelected)
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: isSelected ? routeColor : null,
                        ),
                      ),
                      if (isTerminal && stop.longName != null)
                        Text(
                          stop.longName!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                // Selected indicator icon
                if (isSelected)
                  Icon(Icons.location_on_rounded, size: 18, color: routeColor),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Long-press on [child] copies [text] — the terminal names in the route
/// header (trufi-sanaa#9). A bare gesture detector: no ripple, no layout
/// change, and the sheet's drag keeps working.
class _CopyOnLongPress extends StatelessWidget {
  final String text;
  final Widget child;

  const _CopyOnLongPress({required this.text, required this.child});

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onLongPress: () => copyToClipboard(
      context,
      text,
      confirmation: TransportListLocalizations.of(context).copiedToClipboard,
    ),
    child: child,
  );
}

/// Error state with retry option
class _ErrorState extends StatelessWidget {
  final VoidCallback onRetry;

  const _ErrorState({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = TransportListLocalizations.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: colorScheme.errorContainer.withValues(alpha: 0.3),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.error_outline_rounded,
                size: 40,
                color: colorScheme.error,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              l10n.routeNotFound,
              style: theme.textTheme.titleMedium?.copyWith(
                color: colorScheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              l10n.routeLoadError,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: Text(l10n.buttonGoBack),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Custom painter for dotted line between origin and destination
class _DottedLinePainter extends CustomPainter {
  final Color color;

  _DottedLinePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    const dashHeight = 4.0;
    const dashSpace = 4.0;
    double startY = 0;

    while (startY < size.height) {
      canvas.drawLine(
        Offset(size.width / 2, startY),
        Offset(size.width / 2, startY + dashHeight),
        paint,
      );
      startY += dashHeight + dashSpace;
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Content for the side panel stops list (wide screens).
class _SidePanelStopsContent extends StatelessWidget {
  final TransportRouteDetails route;
  final bool showStops;
  final int? selectedStopIndex;
  final void Function(int index, double lat, double lng)? onStopTap;

  const _SidePanelStopsContent({
    required this.route,
    this.showStops = true,
    this.selectedStopIndex,
    this.onStopTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    // Stops come from the backend already in trip order (first = origin) for
    // both directionId 0 and 1; no client-side reversal needed. See #870.
    final stops = route.stops ?? [];
    final routeColor = route.backgroundColor ?? colorScheme.primary;
    final distance = _RouteDistanceCalculator.calculate(route.geometry);
    final originLabel = route.directionId == 1
        ? route.longNameLast
        : route.longNameStart;
    final destinationLabel = route.directionId == 1
        ? route.longNameStart
        : route.longNameLast;

    return Column(
      children: [
        // Origin/Destination header (Google Maps style)
        if (route.hasOriginDestination)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Timeline indicators (green dot, dotted line, red dot)
                Column(
                  children: [
                    // Green origin dot
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Colors.green,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.green.shade700,
                          width: 2,
                        ),
                      ),
                    ),
                    // Dotted line
                    CustomPaint(
                      size: const Size(2, 28),
                      painter: _DottedLinePainter(
                        color: colorScheme.outlineVariant,
                      ),
                    ),
                    // Red destination dot
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Colors.red,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.red.shade700,
                          width: 2,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 12),
                // Origin and destination text
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Origin
                      _CopyOnLongPress(
                        text: originLabel,
                        child: Text(
                          originLabel,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurface,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(height: 16),
                      // Destination
                      _CopyOnLongPress(
                        text: destinationLabel,
                        child: Text(
                          destinationLabel,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurface,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

        // Route statistics cards
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: routeColor.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: routeColor.withValues(alpha: 0.2)),
            ),
            child: Row(
              children: [
                // Distance
                Expanded(
                  child: _StatItem(
                    icon: Icons.straighten_rounded,
                    label: TransportListLocalizations.of(context).labelDistance,
                    value: _RouteDistanceCalculator.format(context, distance),
                    color: routeColor,
                  ),
                ),
                if (showStops) ...[
                  Container(
                    width: 1,
                    height: 32,
                    color: colorScheme.outlineVariant.withValues(alpha: 0.3),
                  ),
                  // Stops
                  Expanded(
                    child: _StatItem(
                      icon: Icons.pin_drop_rounded,
                      label: TransportListLocalizations.of(context).labelStops,
                      value: '${stops.length}',
                      color: routeColor,
                    ),
                  ),
                ],
                Container(
                  width: 1,
                  height: 32,
                  color: colorScheme.outlineVariant.withValues(alpha: 0.3),
                ),
                // Mode
                Expanded(
                  child: _StatItem(
                    icon: route.modeIcon != null
                        ? null
                        : Icons.directions_bus_rounded,
                    customIcon: route.modeIcon,
                    label: TransportListLocalizations.of(context).labelMode,
                    value: _localizedModeName(
                      route.modeName,
                      TransportListLocalizations.of(context),
                    ),
                    color: routeColor,
                  ),
                ),
              ],
            ),
          ),
        ),

        if (showStops) ...[
          // Stops header with divider
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                Text(
                  TransportListLocalizations.of(context).labelStops,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Divider(
                    color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
              ],
            ),
          ),

          // Scrollable stops list
          Expanded(
            child: stops.isEmpty
                ? const _EmptyStopsInline()
                : ListView.builder(
                    padding: EdgeInsets.zero,
                    itemCount: stops.length,
                    itemBuilder: (context, index) {
                      final stop = stops[index];
                      final isFirst = index == 0;
                      final isLast = index == stops.length - 1;
                      final isSelected = selectedStopIndex == index;
                      final routeColor =
                          route.backgroundColor ?? colorScheme.primary;

                      return _StopTimelineItem(
                        stop: stop,
                        isFirst: isFirst,
                        isLast: isLast,
                        isSelected: isSelected,
                        routeColor: _foregroundColor(routeColor),
                        onTap: onStopTap != null
                            ? () {
                                HapticFeedback.selectionClick();
                                onStopTap!(
                                  index,
                                  stop.latitude,
                                  stop.longitude,
                                );
                              }
                            : null,
                      );
                    },
                  ),
          ),
        ],
      ],
    );
  }
}

/// Statistic item widget for route info display.
class _StatItem extends StatelessWidget {
  final IconData? icon;
  final Widget? customIcon;
  final String label;
  final String value;
  final Color color;

  const _StatItem({
    this.icon,
    this.customIcon,
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (customIcon != null)
          IconTheme(
            data: IconThemeData(color: color, size: 20),
            child: customIcon!,
          )
        else if (icon != null)
          Icon(icon, size: 20, color: color),
        const SizedBox(height: 4),
        Text(
          value,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
            color: colorScheme.onSurface,
          ),
        ),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

// ============ Route Map View ============

/// Map view for displaying a route (used by showWithRoutingEngine)
class _RouteMapView extends StatefulWidget {
  final TransportRouteDetails? route;

  /// [TransportDetailScreen.showStops]: false draws the shape with its two
  /// end pins and no stop dots.
  final bool showStops;

  /// Where the live buses of [routeGtfsId] come from; both must be non-null
  /// for the map to poll and draw them.
  final OtpVehiclePositionsProvider? liveProvider;
  final String? routeGtfsId;

  /// GTFS `direction_id` of the route shown; only the buses running in it are
  /// drawn. Null (the route source does not say) draws every direction.
  final int? directionId;

  /// How much of the map, from its bottom edge, an overlay covers: the
  /// camera fit and the out-of-focus check leave that strip free. Null
  /// stands for the stops sheet, which takes 30 % of the map's height (it
  /// opens at 35 %); the summary card passes its measured height.
  final double? bottomInset;
  final void Function(MapMoveCallback) registerMapMoveCallback;
  final void Function(StopSelectionCallback) registerStopSelectionCallback;

  const _RouteMapView({
    required this.route,
    required this.showStops,
    this.liveProvider,
    this.routeGtfsId,
    this.directionId,
    this.bottomInset,
    required this.registerMapMoveCallback,
    required this.registerStopSelectionCallback,
  });

  @override
  State<_RouteMapView> createState() => _RouteMapViewState();
}

class _RouteMapViewState extends State<_RouteMapView> {
  TrufiMapController? _mapController;
  final FitCameraUtil _fitCamera = FitCameraUtil();

  // Declarative layer state
  List<TrufiMarker> _routeMarkers = const [];
  List<TrufiLine> _routeLines = const [];
  TrufiCameraPosition? _camera;
  TrufiCameraPosition? _initialCamera;

  TransportRouteDetails? _currentRoute;
  int? _selectedStopIndex;
  bool _outOfFocus = false;

  List<VehiclePosition> _liveVehicles = const [];
  Timer? _liveTimer;
  bool _isLiveRequestInFlight = false;

  /// Bumped whenever polling stops or restarts, so an answer that arrives
  /// afterwards (or after dispose) is ignored.
  int _liveRun = 0;

  @override
  void initState() {
    super.initState();
    widget.registerMapMoveCallback(_moveToLocation);
    widget.registerStopSelectionCallback(_onStopSelected);
    _startLivePolling();
  }

  @override
  void dispose() {
    _stopLivePolling();
    super.dispose();
  }

  /// One request now and then one per poll interval. Only [fetchOnce] is
  /// used, never `start()`/`stop()`: that polling belongs to the home
  /// screen's trip.
  void _startLivePolling() {
    final provider = widget.liveProvider;
    final routeId = widget.routeGtfsId;
    if (provider == null || routeId == null) return;
    final directionId = widget.directionId;
    unawaited(_pollLiveBuses(provider, routeId, directionId));
    _liveTimer = Timer.periodic(
      provider.pollInterval,
      (_) => _pollLiveBuses(provider, routeId, directionId),
    );
  }

  void _stopLivePolling() {
    _liveRun++;
    _liveTimer?.cancel();
    _liveTimer = null;
    _liveVehicles = const [];
  }

  Future<void> _pollLiveBuses(
    OtpVehiclePositionsProvider provider,
    String routeId,
    int? directionId,
  ) async {
    if (_isLiveRequestInFlight) return;
    _isLiveRequestInFlight = true;
    final run = _liveRun;
    List<VehiclePosition> vehicles;
    try {
      final fleet = await provider.fetchOnce(routeIds: {routeId});
      vehicles = _freshVehiclesOfRoute(fleet, routeId, directionId);
    } catch (e) {
      // Stale buses would mislead: draw none until the network is back.
      debugPrint('[RouteLiveBuses] request failed: $e');
      vehicles = const [];
    } finally {
      _isLiveRequestInFlight = false;
    }
    if (!mounted) return;
    if (run == _liveRun) {
      setState(() => _liveVehicles = vehicles);
    } else if (_liveTimer != null) {
      // Restarted during the request: do not wait a whole interval.
      unawaited(
        _pollLiveBuses(
          widget.liveProvider!,
          widget.routeGtfsId!,
          widget.directionId,
        ),
      );
    }
  }

  /// The fetch may answer the whole fleet (a server that rejects
  /// `routes(ids:)`), so the route, the direction and the freshness are
  /// checked here too. The route answers both its directions; each has its own
  /// screen (trufi-lima#37).
  List<VehiclePosition> _freshVehiclesOfRoute(
    List<VehiclePosition> fleet,
    String routeId,
    int? directionId,
  ) {
    final now = DateTime.now();
    return [
      for (final vehicle in liveVehiclesOfRouteDirection(
        fleet,
        routeGtfsId: routeId,
        directionId: directionId,
      ))
        if (isFreshVehicle(vehicle, now)) vehicle,
    ];
  }

  void _onStopSelected(int? stopIndex) {
    _selectedStopIndex = stopIndex;
    if (_currentRoute != null) {
      setState(() {
        _rebuildRouteLayer(_currentRoute!);
      });
    }
  }

  void _moveToLocation(double latitude, double longitude) {
    setState(() {
      _camera = TrufiCameraPosition(
        target: LatLng(latitude, longitude),
        zoom: 16,
      );
    });
  }

  void _initializeIfNeeded(MapEngineManager mapEngineManager) {
    if (_mapController == null) {
      _mapController = TrufiMapController();
      _initialCamera = TrufiCameraPosition(
        target: mapEngineManager.defaultCenter,
        zoom: mapEngineManager.defaultZoom,
      );
      _camera = _initialCamera;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        _updateRoute();
      });
    }
  }

  @override
  void didUpdateWidget(covariant _RouteMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.route != oldWidget.route) {
      _updateRoute();
    }
    if (widget.liveProvider != oldWidget.liveProvider ||
        widget.routeGtfsId != oldWidget.routeGtfsId ||
        widget.directionId != oldWidget.directionId) {
      _stopLivePolling();
      _startLivePolling();
    }
    if (widget.bottomInset != oldWidget.bottomInset) {
      // The overlay changed size (the summary card was just measured, or
      // re-measured after a relayout). The viewport padding is refreshed
      // during this frame's layout, so re-fit once it is in.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reFitCamera();
      });
    }
  }

  void _updateRoute() {
    final route = widget.route;
    if (route == null || route.geometry == null || _mapController == null) {
      return;
    }

    _currentRoute = route;
    _selectedStopIndex = null;

    final points = route.geometry!
        .map((p) => LatLng(p.latitude, p.longitude))
        .toList();

    if (points.length > 1) {
      final fitCam = _fitCamera.cameraForPoints(
        points,
        _camera ?? _initialCamera!,
      );
      if (fitCam != null) {
        _camera = fitCam;
      }
    }

    setState(() {
      _rebuildRouteLayer(route);
    });
  }

  void _rebuildRouteLayer(TransportRouteDetails route) {
    final markers = <TrufiMarker>[];
    final lines = <TrufiLine>[];

    if (route.geometry != null && route.geometry!.isNotEmpty) {
      final routeColor = route.backgroundColor ?? Colors.blue;
      final points = route.geometry!
          .map((p) => LatLng(p.latitude, p.longitude))
          .toList();

      lines.add(
        TrufiLine(
          id: 'route-line',
          position: points,
          color: routeColor,
          lineWidth: 5,
        ),
      );

      if (widget.showStops) {
        _buildStopMarkers(route, markers);
      } else {
        // Synthetic stops stay off the map: only the two ends of the shape.
        markers.addAll(_terminalMarkers(points.first, points.last));
      }
    }

    _routeMarkers = markers;
    _routeLines = lines;
  }

  void _buildStopMarkers(
    TransportRouteDetails route,
    List<TrufiMarker> markers,
  ) {
    // Stops come from the backend in trip order (first = origin, last =
    // destination) for both directionId 0 and 1. Do not reverse here. See #870.
    final stops = route.stops ?? [];
    if (stops.isEmpty) return;

    final routeColor = route.backgroundColor ?? Colors.blue;
    final colorHex = routeColor.toARGB32().toRadixString(16);
    final intermediateImageKey = 'stop_intermediate_$colorHex';
    final selectedImageKey = 'stop_selected_$colorHex';

    for (int i = 0; i < stops.length; i++) {
      final stop = stops[i];
      final isFirst = i == 0;
      final isLast = i == stops.length - 1;
      final isSelected = i == _selectedStopIndex;

      if (isFirst || isLast || isSelected) continue;

      markers.add(
        TrufiMarker(
          id: 'stop-$i',
          position: LatLng(stop.latitude, stop.longitude),
          widget: _StopMarker(color: routeColor),
          size: const Size(12, 12),
          layerLevel: 1,
          imageCacheKey: intermediateImageKey,
        ),
      );
    }

    final firstStop = stops.first;
    final lastStop = stops.last;
    markers.addAll(
      _terminalMarkers(
        LatLng(firstStop.latitude, firstStop.longitude),
        LatLng(lastStop.latitude, lastStop.longitude),
      ),
    );

    if (_selectedStopIndex != null && _selectedStopIndex! < stops.length) {
      final selectedStop = stops[_selectedStopIndex!];
      markers.add(
        TrufiMarker(
          id: 'selected-stop',
          position: LatLng(selectedStop.latitude, selectedStop.longitude),
          widget: _SelectedStopMarker(color: routeColor),
          size: const Size(24, 24),
          layerLevel: 10,
          imageCacheKey: selectedImageKey,
        ),
      );
    }
  }

  /// The origin pin and the destination pin of the line.
  List<TrufiMarker> _terminalMarkers(LatLng origin, LatLng destination) => [
    TrufiMarker(
      id: 'origin-marker',
      position: origin,
      widget: const _OriginMarker(),
      size: const Size(28, 28),
      layerLevel: 5,
      imageCacheKey: 'origin_marker_v2',
      allowOverlap: true,
    ),
    TrufiMarker(
      id: 'destination-marker',
      position: destination,
      widget: const _DestinationMarker(),
      size: const Size(36, 36),
      alignment: Alignment.topCenter,
      layerLevel: 5,
      imageCacheKey: 'destination_marker_v2',
      allowOverlap: true,
    ),
  ];

  void _onCameraChanged(TrufiCameraPosition cam) {
    // Track the user's camera: this widget passes a controlled `camera` down,
    // and leaving it stale makes every rebuild (e.g. the out-of-focus flip
    // below) snap the map back to the old fit — pans and double-tap zooms
    // appear to "not work" because they are instantly undone.
    _camera = cam;
    final nowOutOfFocus = _fitCamera.isOutOfFocus(cam);
    if (nowOutOfFocus != _outOfFocus) {
      setState(() {
        _outOfFocus = nowOutOfFocus;
      });
    }
  }

  void _reFitCamera() {
    final refitted = _fitCamera.reFitCamera(_camera ?? _initialCamera!);
    if (refitted != null) {
      setState(() {
        _camera = refitted;
        _outOfFocus = false;
      });
    }
  }

  Widget _buildMap(ITrufiMapEngine engine) {
    return engine.buildMap(
      controller: _mapController!,
      initialCamera: _initialCamera!,
      camera: _camera,
      onCameraChanged: _onCameraChanged,
      layers: [
        TrufiLayer(
          id: 'route-layer',
          markers: _routeMarkers,
          lines: _routeLines,
          layerLevel: 1,
        ),
        if (_liveVehicles.isNotEmpty)
          buildVehiclePositionsLayer(
            vehicles: _liveVehicles,
            layerId: 'route-live-buses',
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final mapEngineManager = MapEngineManager.watch(context);
    _initializeIfNeeded(mapEngineManager);

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewPadding = MediaQuery.of(context).viewPadding;
        final bottomInset =
            widget.bottomInset ??
            viewPadding.bottom + constraints.maxHeight * 0.30;
        final adjustedPadding = EdgeInsets.only(
          top: viewPadding.top + 70,
          bottom: bottomInset,
          left: viewPadding.left,
          right: viewPadding.right,
        );
        _fitCamera.updateViewport(
          Size(constraints.maxWidth, constraints.maxHeight),
          adjustedPadding,
        );
        final topOffset = viewPadding.top + 70;

        return Stack(
          children: [
            _buildMap(mapEngineManager.currentEngine),
            Positioned(
              top: topOffset,
              right: 16,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (mapEngineManager.engines.length > 1) ...[
                    MapTypeButton.fromEngines(
                      engines: mapEngineManager.engines,
                      currentEngineIndex: mapEngineManager.currentIndex,
                      onEngineChanged: (engine) {
                        mapEngineManager.setEngine(engine);
                      },
                      settingsAppBarTitle: TransportListLocalizations.of(
                        context,
                      ).mapSettingsTitle,
                      settingsSectionTitle: TransportListLocalizations.of(
                        context,
                      ).mapTypeLabel,
                      settingsApplyButtonText: TransportListLocalizations.of(
                        context,
                      ).applyChanges,
                    ),
                    const SizedBox(height: 8),
                  ],
                  AnimatedOpacity(
                    opacity: _outOfFocus ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    child: AnimatedScale(
                      scale: _outOfFocus ? 1.0 : 0.8,
                      duration: const Duration(milliseconds: 200),
                      child: Material(
                        color: Theme.of(
                          context,
                        ).colorScheme.surface.withValues(alpha: 0.95),
                        borderRadius: BorderRadius.circular(12),
                        elevation: 2,
                        shadowColor: Colors.black26,
                        child: InkWell(
                          onTap: _outOfFocus ? _reFitCamera : null,
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            width: 44,
                            height: 44,
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.crop_free_rounded,
                              size: 22,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StopMarker extends StatelessWidget {
  final Color color;

  const _StopMarker({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 3,
            offset: const Offset(0, 1),
          ),
        ],
      ),
    );
  }
}

class _OriginMarker extends StatelessWidget {
  const _OriginMarker();

  static const _color = Color(0xFF4CAF50);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: _color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 4),
      ),
    );
  }
}

class _DestinationMarker extends StatelessWidget {
  const _DestinationMarker();

  static const _color = Color(0xFFE53935);

  @override
  Widget build(BuildContext context) {
    return const Icon(Icons.place_rounded, color: _color, size: 36);
  }
}

class _SelectedStopMarker extends StatelessWidget {
  final Color color;

  const _SelectedStopMarker({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: color,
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

/// Title (corridor) + subtitle (variant) shown alongside the route
/// badge in the detail screen header. Mirrors the layout used by
/// [TransportTile] in the list so the user sees the same identity in
/// both places.
class _RouteIdentity extends StatelessWidget {
  final TransportRoute route;
  final ThemeData theme;
  final ColorScheme colorScheme;

  const _RouteIdentity({
    required this.route,
    required this.theme,
    required this.colorScheme,
  });

  String? get _title {
    if (route.longName != null && route.longName!.isNotEmpty) {
      return route.longName;
    }
    if (route.headsign != null && route.headsign!.isNotEmpty) {
      return route.headsign;
    }
    return route.name.isNotEmpty ? route.name : null;
  }

  String? get _subtitle {
    final hasLongName = route.longName != null && route.longName!.isNotEmpty;
    if (!hasLongName) return null;
    if (route.headsign != null && route.headsign!.isNotEmpty) {
      return route.headsign;
    }
    if (route.description != null && route.description!.isNotEmpty) {
      return route.description;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final title = _title;
    final subtitle = _subtitle;
    if (title == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurface,
            fontWeight: FontWeight.w600,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
  }
}

// `ServiceHoursIndicator` lives in widgets/service_hours_indicator.dart so
// both the list tile and this detail screen can render the same
// dot+label badge without duplicating the status logic.

/// Maps a GTFS mode name (the English constants `GtfsRouteType.displayName`
/// produces) to its localized label, passing unknown values through so
/// backend-provided names still show.
String _localizedModeName(String? modeName, TransportListLocalizations l10n) {
  return switch (modeName) {
    null => l10n.defaultModeBus,
    'Tram' => l10n.modeTram,
    'Subway' => l10n.modeSubway,
    'Rail' => l10n.modeRail,
    'Bus' => l10n.modeBus,
    'Ferry' => l10n.modeFerry,
    'Cable Tram' => l10n.modeCableTram,
    'Aerial Lift' => l10n.modeAerialLift,
    'Funicular' => l10n.modeFunicular,
    'Trolleybus' => l10n.modeTrolleybus,
    'Monorail' => l10n.modeMonorail,
    _ => modeName,
  };
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/transport_list_localizations.dart';
import 'live/live_routes_controller.dart';
import 'models/transport_route.dart';
import 'transport_list_data_provider.dart';
import 'widgets/live_chip.dart';
import 'widgets/route_count_indicator.dart';
import 'widgets/transport_list_states.dart';
import 'widgets/transport_tile.dart';

/// Main content widget for transport list
class TransportListContent extends StatefulWidget {
  final TransportListDataProvider dataProvider;
  final void Function(TransportRoute route) onRouteTap;

  /// Whether to show the menu button. If true, will try to open the parent
  /// Scaffold's drawer when pressed.
  final bool showMenuButton;

  /// Called when the user dismisses the active operator/agency chip.
  /// Defaults to clearing the filter on [dataProvider]; hosts that mirror
  /// the filter elsewhere (e.g. the `operator` URL parameter) pass their
  /// own handler.
  final VoidCallback? onClearAgencyFilter;

  /// Called with an agency name when the user asks for its shareable QR
  /// code (button on each agency header and next to the active operator
  /// chip). When null the QR affordances are hidden.
  final void Function(String agencyName)? onShowOperatorQr;

  /// Live buses of the routes list. When null the feature is off: the refresh
  /// button is a plain button and no chip or badge is shown.
  final LiveRoutesController? liveRoutes;

  const TransportListContent({
    super.key,
    required this.dataProvider,
    required this.onRouteTap,
    this.showMenuButton = true,
    this.onClearAgencyFilter,
    this.onShowOperatorQr,
    this.liveRoutes,
  });

  @override
  State<TransportListContent> createState() => _TransportListContentState();
}

class _TransportListContentState extends State<TransportListContent>
    with TickerProviderStateMixin {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();

  /// Shared by the routes [ListView] and its [Scrollbar]: the thumb can
  /// only be dragged when both sides look at the same scroll position.
  final _scrollController = ScrollController();
  late AnimationController _listAnimationController;
  bool _isSearchFocused = false;
  bool _loadFailed = false;

  /// The Live chip is selected. It only filters while the live buses switch
  /// is on, and switching off clears it.
  bool _onlyLive = false;

  @override
  void initState() {
    super.initState();
    _listAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    widget.dataProvider.addListener(_onDataChanged);
    _searchFocusNode.addListener(_onSearchFocusChanged);
    widget.liveRoutes?.enabled.addListener(_onLiveSwitchChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initialLoad());
  }

  /// Initial fetch. `load` resets `filteredRoutes` to the full list, so
  /// re-scope it to any filter that was applied before/while loading
  /// (e.g. an `operator` deep-link filter set by the host screen).
  ///
  /// `load` implementations talk to the network/asset layer and can throw;
  /// without the catch the exception would be unhandled (the provider may
  /// be left in `isLoading`, showing an eternal shimmer with no feedback).
  Future<void> _initialLoad() async {
    try {
      await widget.dataProvider.load();
      widget.dataProvider.reapplyFilters();
      if (mounted && _loadFailed) setState(() => _loadFailed = false);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadFailed = true);
      _showLoadError(e);
    }
  }

  void _showLoadError(Object error) {
    // Keep the raw exception out of the UI; it still lands in the log for
    // debugging while users get the localized message only.
    debugPrint('TransportList: failed to load routes: $error');
    final localization = TransportListLocalizations.of(context);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(localization.errorLoadingRoutes)));
  }

  @override
  void dispose() {
    widget.dataProvider.removeListener(_onDataChanged);
    widget.liveRoutes?.enabled.removeListener(_onLiveSwitchChanged);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _scrollController.dispose();
    _listAnimationController.dispose();
    super.dispose();
  }

  void _onDataChanged() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {});
        _listAnimationController.forward(from: 0);
      }
    });
  }

  @override
  void didUpdateWidget(TransportListContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.liveRoutes == widget.liveRoutes) return;
    oldWidget.liveRoutes?.enabled.removeListener(_onLiveSwitchChanged);
    widget.liveRoutes?.enabled.addListener(_onLiveSwitchChanged);
    _onlyLive = false;
  }

  void _onLiveSwitchChanged() {
    final isEnabled = widget.liveRoutes?.enabled.value ?? false;
    if (!isEnabled && _onlyLive && mounted) {
      setState(() => _onlyLive = false);
    }
  }

  void _toggleOnlyLive() {
    HapticFeedback.selectionClick();
    setState(() => _onlyLive = !_onlyLive);
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  void _onSearchFocusChanged() {
    setState(() => _isSearchFocused = _searchFocusNode.hasFocus);
  }

  /// Refresh the route list while preserving the active filters.
  /// Used by both the header refresh button and pull-to-refresh.
  ///
  /// `dataProvider.refresh()` re-fetches and resets `filteredRoutes` to all
  /// routes, which would visually contradict the still-populated search bar
  /// or an active operator chip. Re-applying keeps the user's intent and
  /// the filtered count consistent with the visible controls. Use the
  /// explicit clear (X) affordances to remove a filter.
  Future<void> _refreshKeepingFilter() async {
    try {
      await widget.dataProvider.refresh();
      widget.dataProvider.reapplyFilters();
      if (mounted && _loadFailed) setState(() => _loadFailed = false);
    } catch (e) {
      if (!mounted) return;
      // Keep showing the current list if we have one; only fall back to the
      // full-screen error state when there is nothing to show.
      if (widget.dataProvider.state.filteredRoutes.isEmpty) {
        setState(() => _loadFailed = true);
      }
      _showLoadError(e);
    }
  }

  /// Try to open the drawer from the nearest ancestor Scaffold
  void _tryOpenDrawer(BuildContext context) {
    final scaffold = Scaffold.maybeOf(context);
    if (scaffold?.hasDrawer ?? false) {
      scaffold!.openDrawer();
    }
  }

  @override
  Widget build(BuildContext context) {
    final localization = TransportListLocalizations.of(context);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final state = widget.dataProvider.state;
    final liveRoutes = widget.liveRoutes;

    return Container(
      color: colorScheme.surface,
      child: SafeArea(
        child: Column(
          children: [
            // Modern search header
            _SearchHeader(
              controller: _searchController,
              focusNode: _searchFocusNode,
              isFocused: _isSearchFocused,
              hintText: localization.searchRoutes,
              isLoading: state.isLoading,
              onChanged: (query) {
                widget.dataProvider.filter(query.trim().toLowerCase());
              },
              onClear: () {
                _searchController.clear();
                widget.dataProvider.filter('');
                _searchFocusNode.unfocus();
              },
              onRefresh: _refreshKeepingFilter,
              liveRoutes: widget.liveRoutes,
              onMenuPressed: widget.showMenuButton
                  ? () {
                      HapticFeedback.lightImpact();
                      _tryOpenDrawer(context);
                    }
                  : null,
            ),

            // Active operator/agency filter (e.g. from a QR deep link)
            if (state.agencyFilter != null)
              _AgencyFilterChip(
                agencyName: state.agencyFilter!,
                onClear:
                    widget.onClearAgencyFilter ??
                    () => widget.dataProvider.setAgencyFilter(null),
                onShowQr: widget.onShowOperatorQr,
              ),

            // The list follows each live poll only while the Live chip filters it.
            Expanded(
              child: liveRoutes == null
                  ? _buildResults(context)
                  : ListenableBuilder(
                      listenable: _onlyLive
                          ? Listenable.merge([
                              liveRoutes.enabled,
                              liveRoutes.liveRouteIds,
                            ])
                          : liveRoutes.enabled,
                      builder: (context, _) => _buildResults(context),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// Route count and list, after the live filter.
  Widget _buildResults(BuildContext context) {
    final localization = TransportListLocalizations.of(context);
    final state = widget.dataProvider.state;
    final liveRoutes = widget.liveRoutes;
    final isLiveEnabled = liveRoutes != null && liveRoutes.enabled.value;
    final isLiveFilterActive = isLiveEnabled && _onlyLive;
    final routes = isLiveFilterActive
        ? [
            for (final route in state.filteredRoutes)
              if (route.routeGtfsId != null &&
                  liveRoutes.hasLiveRoute(route.routeGtfsId!))
                route,
          ]
        : state.filteredRoutes;
    final isFiltered =
        _searchController.text.isNotEmpty ||
        state.agencyFilter != null ||
        isLiveFilterActive;

    return Column(
      children: [
        // The chip stays while the live filter yields nothing, to remove it.
        if (!state.isLoading && state.filteredRoutes.isNotEmpty)
          RouteCountIndicator(
            label: localization.routeCount(routes.length),
            icon: isFiltered ? Icons.filter_list_rounded : Icons.route_rounded,
            isFiltered: isFiltered,
            trailing: isLiveEnabled
                ? LiveChip(selected: _onlyLive, onTap: _toggleOnlyLive)
                : null,
          ),
        Expanded(child: _buildBody(context, state, routes, isLiveFilterActive)),
      ],
    );
  }

  Widget _buildTile(TransportRoute route, Map<String, String> labels) {
    Widget tile({required bool isLive}) => TransportTile(
      route: route,
      directionLabel: labels[route.id],
      isLive: isLive,
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onRouteTap(route);
      },
    );

    final liveRoutes = widget.liveRoutes;
    if (liveRoutes == null) return tile(isLive: false);
    return ValueListenableBuilder<Set<String>>(
      valueListenable: liveRoutes.liveRouteIds,
      builder: (context, _, _) {
        final routeGtfsId = route.routeGtfsId;
        return tile(
          isLive: routeGtfsId != null && liveRoutes.hasLiveRoute(routeGtfsId),
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    TransportListState state,
    List<TransportRoute> routes,
    bool isLiveFilterActive,
  ) {
    final localization = TransportListLocalizations.of(context);
    final colorScheme = Theme.of(context).colorScheme;

    // Load failed and there is nothing cached to show: error + retry,
    // instead of the eternal shimmer a stuck `isLoading` would produce.
    if (_loadFailed && state.filteredRoutes.isEmpty) {
      return TransportLoadErrorState(
        message: localization.errorLoadingRoutes,
        retryLabel: localization.retry,
        onRetry: _initialLoad,
      );
    }

    // Loading state with shimmer
    if (state.isLoading && state.filteredRoutes.isEmpty) {
      return _ShimmerList();
    }

    // Only the live filter emptied the list: do not suggest another search.
    if (routes.isEmpty &&
        isLiveFilterActive &&
        state.filteredRoutes.isNotEmpty) {
      return TransportEmptyState(
        icon: Icons.directions_bus_outlined,
        title: localization.noLiveRoutes,
      );
    }

    // Empty state
    if (routes.isEmpty) {
      final isSearch =
          _searchController.text.isNotEmpty || state.agencyFilter != null;
      return TransportEmptyState(
        icon: isSearch
            ? Icons.search_off_rounded
            : Icons.directions_bus_outlined,
        title: localization.noRoutesFound,
        hint: isSearch
            ? localization.tryDifferentSearch
            : localization.pullDownToRefresh,
      );
    }

    // Build grouped list: agency headers + route tiles
    final listItems = _buildGroupedItems(
      routes,
      _searchController.text.isNotEmpty,
      localization.otherAgencies,
    );
    // From the whole feed: a filter may hide the sibling direction.
    final labels = directionLabels(state.routes);

    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _refreshKeepingFilter,
          color: colorScheme.primary,
          backgroundColor: colorScheme.surface,
          // Always-visible, draggable thumb (trufi-sanaa#19): a city like
          // Sana'a ships ~200 routes, and without it the rider has no idea
          // where in the list they are nor a way to jump through it. The
          // thumb only paints when the list overflows, so short lists look
          // as before; it sits on the end side of the text direction
          // (right in LTR, left in RTL) on its own. `interactive` is
          // explicit because the Material default is off on Android.
          child: ScrollConfiguration(
            // Material adds its own Scrollbar around every vertical
            // scrollable on desktop platforms (web with a mouse included),
            // which painted a second thumb on top of this one (#1020).
            // Opting out keeps the rest of the platform behaviour
            // (overscroll, physics) because the behaviour is copied.
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: Scrollbar(
              controller: _scrollController,
              thumbVisibility: true,
              interactive: true,
              child: ListView.builder(
                controller: _scrollController,
                // Giving the list its own controller drops the implicit
                // `AlwaysScrollableScrollPhysics` a primary list gets, and a
                // list shorter than the screen (one route, a narrow filter)
                // would no longer pull-to-refresh. Keep it explicit.
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                itemCount: listItems.length,
                itemBuilder: (context, index) {
                  final item = listItems[index];

                  // Staggered animation
                  final animation = Tween<double>(begin: 0, end: 1).animate(
                    CurvedAnimation(
                      parent: _listAnimationController,
                      curve: Interval(
                        (index / listItems.length) * 0.5,
                        ((index + 1) / listItems.length) * 0.5 + 0.5,
                        curve: Curves.easeOutCubic,
                      ),
                    ),
                  );

                  return AnimatedBuilder(
                    animation: animation,
                    builder: (context, child) {
                      return Transform.translate(
                        offset: Offset(0, 20 * (1 - animation.value)),
                        child: Opacity(opacity: animation.value, child: child),
                      );
                    },
                    child: item.isHeader
                        ? _AgencyHeader(
                            name: item.headerName!,
                            routeCount: item.headerRouteCount!,
                            onQrTap:
                                item.headerAgency != null &&
                                    widget.onShowOperatorQr != null
                                ? () => widget.onShowOperatorQr!(
                                    item.headerAgency!,
                                  )
                                : null,
                          )
                        : Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _buildTile(item.route!, labels),
                          ),
                  );
                },
              ),
            ),
          ),
        ),

        // Loading indicator overlay
        if (state.isLoading && state.filteredRoutes.isNotEmpty)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              height: 3,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    colorScheme.primary.withValues(alpha: 0),
                    colorScheme.primary,
                    colorScheme.primary.withValues(alpha: 0),
                  ],
                ),
              ),
              child: LinearProgressIndicator(
                backgroundColor: Colors.transparent,
                valueColor: AlwaysStoppedAnimation(colorScheme.primary),
              ),
            ),
          ),
      ],
    );
  }

  /// Build a flat list of grouped items (agency headers + routes).
  /// When searching, skip headers for a flat filtered list.
  static List<_GroupedListItem> _buildGroupedItems(
    List<TransportRoute> routes,
    bool isSearching,
    String otherAgenciesLabel,
  ) {
    // During search, show flat list without headers
    if (isSearching) {
      return routes.map((r) => _GroupedListItem.route(r)).toList();
    }

    // Group routes by agency
    final grouped = <String, List<TransportRoute>>{};
    for (final route in routes) {
      final agency = route.agencyName ?? '';
      (grouped[agency] ??= []).add(route);
    }

    // Sort agencies alphabetically
    final sortedAgencies = grouped.keys.toList()..sort();

    final items = <_GroupedListItem>[];
    for (final agency in sortedAgencies) {
      final agencyRoutes = grouped[agency]!;
      items.add(
        _GroupedListItem.header(
          agency.isEmpty ? otherAgenciesLabel : agency,
          agencyRoutes.length,
          // Routes without an agency get a synthetic header — no real
          // operator to encode in a QR.
          agency: agency.isEmpty ? null : agency,
        ),
      );
      for (final route in agencyRoutes) {
        items.add(_GroupedListItem.route(route));
      }
    }
    return items;
  }
}

/// Item in the grouped list — either an agency header or a route tile.
class _GroupedListItem {
  final bool isHeader;
  final String? headerName;
  final int? headerRouteCount;
  final String? headerAgency;
  final TransportRoute? route;

  const _GroupedListItem._({
    required this.isHeader,
    this.headerName,
    this.headerRouteCount,
    this.headerAgency,
    this.route,
  });

  factory _GroupedListItem.header(String name, int count, {String? agency}) =>
      _GroupedListItem._(
        isHeader: true,
        headerName: name,
        headerRouteCount: count,
        headerAgency: agency,
      );

  factory _GroupedListItem.route(TransportRoute route) =>
      _GroupedListItem._(isHeader: false, route: route);
}

/// Agency section header widget.
class _AgencyHeader extends StatelessWidget {
  final String name;
  final int routeCount;

  /// Opens the shareable QR for this agency; hidden when null.
  final VoidCallback? onQrTap;

  const _AgencyHeader({
    required this.name,
    required this.routeCount,
    this.onQrTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Row(
        children: [
          Icon(
            Icons.business_rounded,
            size: 16,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              name,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (onQrTap != null)
            IconButton(
              icon: const Icon(Icons.qr_code_2_rounded, size: 20),
              color: colorScheme.onSurfaceVariant,
              visualDensity: VisualDensity.compact,
              tooltip: 'QR',
              onPressed: () {
                HapticFeedback.lightImpact();
                onQrTap!();
              },
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$routeCount',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Modern search header with Material 3 design
class _SearchHeader extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool isFocused;
  final String hintText;
  final bool isLoading;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final VoidCallback onRefresh;
  final LiveRoutesController? liveRoutes;
  final VoidCallback? onMenuPressed;

  const _SearchHeader({
    required this.controller,
    required this.focusNode,
    required this.isFocused,
    required this.hintText,
    required this.isLoading,
    required this.onChanged,
    required this.onClear,
    required this.onRefresh,
    this.liveRoutes,
    this.onMenuPressed,
  });

  void _refresh() {
    HapticFeedback.lightImpact();
    onRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        children: [
          // Menu button
          if (onMenuPressed != null) ...[
            _MenuButton(onPressed: onMenuPressed!),
            const SizedBox(width: 12),
          ],

          // Search field
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: isFocused
                      ? colorScheme.primary.withValues(alpha: 0.5)
                      : Colors.transparent,
                  width: 2,
                ),
                boxShadow: isFocused
                    ? [
                        BoxShadow(
                          color: colorScheme.primary.withValues(alpha: 0.1),
                          blurRadius: 8,
                          spreadRadius: 2,
                        ),
                      ]
                    : null,
              ),
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                autofocus: false,
                autocorrect: false,
                textInputAction: TextInputAction.search,
                onChanged: onChanged,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: colorScheme.onSurface,
                ),
                decoration: InputDecoration(
                  hintText: hintText,
                  hintStyle: theme.textTheme.bodyLarge?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 14,
                  ),
                  prefixIcon: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.only(left: 16, right: 8),
                    child: Icon(
                      Icons.search_rounded,
                      color: isFocused
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                      size: 24,
                    ),
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  suffixIcon: controller.text.isNotEmpty
                      ? IconButton(
                          icon: Icon(
                            Icons.close_rounded,
                            color: colorScheme.onSurfaceVariant,
                            size: 20,
                          ),
                          onPressed: () {
                            HapticFeedback.lightImpact();
                            onClear();
                          },
                        )
                      : null,
                ),
              ),
            ),
          ),

          // Refresh button
          const SizedBox(width: 12),
          if (liveRoutes == null)
            _RefreshButton(isLoading: isLoading, onPressed: _refresh)
          else
            _RefreshMenuButton(
              isLoading: isLoading,
              onRefresh: _refresh,
              liveRoutes: liveRoutes!,
            ),
        ],
      ),
    );
  }
}

/// Animated refresh button
class _RefreshButton extends StatelessWidget {
  final bool isLoading;
  final VoidCallback onPressed;

  const _RefreshButton({required this.isLoading, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.primaryContainer,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: isLoading ? null : onPressed,
        borderRadius: BorderRadius.circular(16),
        child: _RefreshButtonFace(isLoading: isLoading),
      ),
    );
  }
}

/// Refresh button that opens a menu with the refresh action and the live
/// buses switch. It opens while loading too, with the refresh entry disabled.
class _RefreshMenuButton extends StatelessWidget {
  final bool isLoading;
  final VoidCallback onRefresh;
  final LiveRoutesController liveRoutes;

  const _RefreshMenuButton({
    required this.isLoading,
    required this.onRefresh,
    required this.liveRoutes,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final localization = TransportListLocalizations.of(context);

    return Material(
      color: colorScheme.primaryContainer,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: PopupMenuButton<_RefreshMenuAction>(
        tooltip: localization.refreshRoutes,
        position: PopupMenuPosition.under,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onSelected: (action) {
          switch (action) {
            case _RefreshMenuAction.refresh:
              onRefresh();
            case _RefreshMenuAction.toggleLiveBuses:
              liveRoutes.setEnabled(!liveRoutes.enabled.value);
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            value: _RefreshMenuAction.refresh,
            enabled: !isLoading,
            child: Row(
              children: [
                const Icon(Icons.refresh_rounded),
                const SizedBox(width: 12),
                Text(localization.refreshRoutes),
              ],
            ),
          ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: _RefreshMenuAction.toggleLiveBuses,
            child: Row(
              children: [
                const LiveDot(),
                const SizedBox(width: 16),
                Expanded(child: Text(localization.liveBusesTitle)),
                ValueListenableBuilder<bool>(
                  valueListenable: liveRoutes.enabled,
                  builder: (context, isLiveEnabled, _) => Switch(
                    value: isLiveEnabled,
                    onChanged: liveRoutes.setEnabled,
                  ),
                ),
              ],
            ),
          ),
        ],
        child: _RefreshButtonFace(isLoading: isLoading),
      ),
    );
  }
}

enum _RefreshMenuAction { refresh, toggleLiveBuses }

class _RefreshButtonFace extends StatelessWidget {
  final bool isLoading;

  const _RefreshButtonFace({required this.isLoading});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      width: 48,
      height: 48,
      alignment: Alignment.center,
      child: isLoading
          ? SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: colorScheme.onPrimaryContainer,
              ),
            )
          : Icon(
              Icons.refresh_rounded,
              color: colorScheme.onPrimaryContainer,
              size: 24,
            ),
    );
  }
}

/// Chip showing the active operator/agency restriction with a clear
/// affordance. Shown when the list was opened via a QR/deep link like
/// `/routes?operator=...` or the filter was set programmatically.
class _AgencyFilterChip extends StatelessWidget {
  final String agencyName;
  final VoidCallback onClear;

  /// Opens the shareable QR for the active operator; hidden when null.
  final void Function(String agencyName)? onShowQr;

  const _AgencyFilterChip({
    required this.agencyName,
    required this.onClear,
    this.onShowQr,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Row(
        children: [
          Flexible(
            child: InputChip(
              avatar: Icon(
                Icons.business_rounded,
                size: 16,
                color: colorScheme.onSecondaryContainer,
              ),
              label: Text(agencyName),
              labelStyle: theme.textTheme.labelLarge?.copyWith(
                color: colorScheme.onSecondaryContainer,
                fontWeight: FontWeight.w600,
              ),
              backgroundColor: colorScheme.secondaryContainer,
              side: BorderSide.none,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              deleteIcon: Icon(
                Icons.close_rounded,
                size: 18,
                color: colorScheme.onSecondaryContainer,
              ),
              onDeleted: () {
                HapticFeedback.lightImpact();
                onClear();
              },
            ),
          ),
          if (onShowQr != null)
            IconButton(
              icon: const Icon(Icons.qr_code_2_rounded),
              color: colorScheme.onSurfaceVariant,
              tooltip: 'QR',
              onPressed: () {
                HapticFeedback.lightImpact();
                onShowQr!(agencyName);
              },
            ),
        ],
      ),
    );
  }
}

/// Shimmer loading list
class _ShimmerList extends StatefulWidget {
  @override
  State<_ShimmerList> createState() => _ShimmerListState();
}

class _ShimmerListState extends State<_ShimmerList>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      itemCount: 8,
      itemBuilder: (context, index) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _ShimmerCard(animation: _controller),
        );
      },
    );
  }
}

/// Single shimmer card
class _ShimmerCard extends StatelessWidget {
  final Animation<double> animation;

  const _ShimmerCard({required this.animation});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              // Route badge shimmer
              Container(
                width: 56,
                height: 40,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  gradient: LinearGradient(
                    begin: Alignment(-1.0 + 2.0 * animation.value, 0),
                    end: Alignment(1.0 + 2.0 * animation.value, 0),
                    colors: [
                      colorScheme.surfaceContainerHighest,
                      colorScheme.surfaceContainerHighest.withValues(
                        alpha: 0.5,
                      ),
                      colorScheme.surfaceContainerHighest,
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Title shimmer
                    Container(
                      height: 16,
                      width: double.infinity,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        gradient: LinearGradient(
                          begin: Alignment(-1.0 + 2.0 * animation.value, 0),
                          end: Alignment(1.0 + 2.0 * animation.value, 0),
                          colors: [
                            colorScheme.surfaceContainerHighest,
                            colorScheme.surfaceContainerHighest.withValues(
                              alpha: 0.5,
                            ),
                            colorScheme.surfaceContainerHighest,
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    // Subtitle shimmer
                    Container(
                      height: 12,
                      width: 180,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        gradient: LinearGradient(
                          begin: Alignment(-1.0 + 2.0 * animation.value, 0),
                          end: Alignment(1.0 + 2.0 * animation.value, 0),
                          colors: [
                            colorScheme.surfaceContainerHighest,
                            colorScheme.surfaceContainerHighest.withValues(
                              alpha: 0.5,
                            ),
                            colorScheme.surfaceContainerHighest,
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Menu button for opening the drawer
class _MenuButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _MenuButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      color: colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          child: Icon(
            Icons.menu_rounded,
            color: colorScheme.onSurfaceVariant,
            size: 24,
          ),
        ),
      ),
    );
  }
}

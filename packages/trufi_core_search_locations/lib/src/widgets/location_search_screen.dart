import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show Bidi;
import 'package:trufi_core_interfaces/trufi_core_interfaces.dart';
import 'package:trufi_core_utils/trufi_core_utils.dart';

import '../../l10n/search_locations_localizations.dart';
import '../models/search_location.dart';
import '../services/search_location_service.dart';
import '../utils/coordinate_parser.dart';

/// Configuration for [LocationSearchScreen].
///
/// Text fields fall back to localized defaults when null.
class LocationSearchScreenConfiguration {
  /// Hint text for origin search.
  final String? originHintText;

  /// Hint text for destination search.
  final String? destinationHintText;

  /// Text for "Your Location" option.
  final String? yourLocationText;

  /// Text for "Choose on Map" option.
  final String? chooseOnMapText;

  /// Title for "Your Places" section.
  final String? yourPlacesTitle;

  /// Title for "Search Results" section.
  final String? searchResultsTitle;

  /// Text shown when no results are found.
  final String? noResultsText;

  /// Icon for "Your Location" option.
  final IconData yourLocationIcon;

  /// Icon for "Choose on Map" option.
  final IconData chooseOnMapIcon;

  /// Icon builder for places. Returns icon based on location id.
  final IconData Function(String id)? placeIconBuilder;

  /// Whether a decimal latitude/longitude pair typed or pasted into the
  /// field is offered as a "Go to `<lat>`, `<lon>`" row above the results
  /// (trufi-sanaa#22). On by default; off, such a query is searched as
  /// plain text, exactly as before.
  final bool coordinateSearch;

  const LocationSearchScreenConfiguration({
    this.originHintText,
    this.destinationHintText,
    this.yourLocationText,
    this.chooseOnMapText,
    this.yourPlacesTitle,
    this.searchResultsTitle,
    this.noResultsText,
    this.yourLocationIcon = Icons.gps_fixed,
    this.chooseOnMapIcon = Icons.map,
    this.placeIconBuilder,
    this.coordinateSearch = true,
  });
}

/// Handler of the "Lines along `<street>`" row of a street's corners list
/// (trufi-sanaa#20). [street] is the drilled-down result and [corners] every
/// corner the service knows for it — the whole list, whatever the corner
/// filter shows. The host app decides what it opens (trufi-core's
/// `NearbyLinesTrufiScreen.showAlongStreet`); the row only exists when a
/// handler is given.
typedef LinesAlongStreetCallback =
    void Function(
      BuildContext context,
      SearchLocation street,
      List<SearchLocation> corners,
    );

/// A search screen with Your Location, Choose on Map, Your Places, and search results.
///
/// Returns a [SearchLocation] when a location is selected.
///
/// Text defaults resolve through [SearchLocationsLocalizations]: the
/// enclosing app must register [SearchLocationsLocalizations.delegate]
/// (`TrufiApp` does this automatically) or the lookup throws at build time.
class LocationSearchScreen extends StatefulWidget {
  /// Whether searching for origin (true) or destination (false).
  final bool isOrigin;

  /// List of saved/favorite places to show (static list).
  /// If [myPlacesProvider] is provided, this will be ignored.
  final List<SearchLocation> myPlaces;

  /// Provider for saved/favorite places (dynamic).
  /// If provided, places will be loaded from this provider instead of [myPlaces].
  final MyPlacesProvider? myPlacesProvider;

  /// Callback to get current location.
  /// This is async to support GPS location retrieval.
  final Future<SearchLocation?> Function()? onYourLocation;

  /// Callback to open map picker.
  final Future<SearchLocation?> Function()? onChooseOnMap;

  /// Search service to use (Photon, Nominatim, or custom).
  final SearchLocationService searchService;

  /// Configuration for text and icons.
  final LocationSearchScreenConfiguration configuration;

  /// Adds a "Lines along `<street>`" row on top of a street's corners list
  /// (trufi-sanaa#20). Null leaves the corners list as it was.
  final LinesAlongStreetCallback? onLinesAlongStreet;

  const LocationSearchScreen({
    super.key,
    required this.isOrigin,
    this.myPlaces = const [],
    this.myPlacesProvider,
    this.onYourLocation,
    this.onChooseOnMap,
    required this.searchService,
    this.configuration = const LocationSearchScreenConfiguration(),
    this.onLinesAlongStreet,
  });

  @override
  State<LocationSearchScreen> createState() => _LocationSearchScreenState();
}

class _LocationSearchScreenState extends State<LocationSearchScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  late AnimationController _staggerController;

  String _query = '';
  List<SearchLocation> _searchResults = [];
  bool _isSearching = false;
  List<SearchLocation> _loadedPlaces = [];
  bool _isLoadingYourLocation = false;
  bool _isLoadingChooseOnMap = false;

  // Coordinates typed or pasted into the field (trufi-sanaa#22): parsed
  // locally on every keystroke — no network, no index — and offered as a
  // "Go to <lat>, <lon>" row above the text results. When the service has
  // a reverse geocoder it fills the row's address after the debounce;
  // nothing waits on it, so the row works with no network at all.
  SearchLocation? _coordinateResult;

  // Street → corners drill-down (#745): while non-null, the whole body
  // becomes a dedicated sub-screen — "← <street>" as the title, a filter
  // field that searches only within the corners, and nothing else (no
  // quick actions, no saved places).
  SearchLocation? _drillDownParent;
  List<SearchLocation> _drillDownResults = [];
  bool _isDrillingDown = false;
  final TextEditingController _cornerFilterController =
      TextEditingController();
  String _cornerFilter = '';

  @override
  void initState() {
    super.initState();
    _loadPlaces();
    _staggerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _staggerController.forward();
      _searchFocusNode.requestFocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Keep the geocoder answering in the rider's language (#945). Locale
    // is an inherited dependency, so a language switch re-fires this.
    final service = widget.searchService;
    if (service is LanguageAwareSearch) {
      (service as LanguageAwareSearch).searchLanguage =
          Localizations.localeOf(context).languageCode;
    }
  }

  Future<void> _loadPlaces() async {
    if (widget.myPlacesProvider != null) {
      final places = await widget.myPlacesProvider!.getMyPlaces();
      if (mounted) {
        setState(() {
          _loadedPlaces = places.map(_myPlaceToSearchLocation).toList();
        });
      }
    } else {
      setState(() {
        _loadedPlaces = widget.myPlaces;
      });
    }
  }

  List<SearchLocation> get _myPlaces => _loadedPlaces;

  SearchLocation _myPlaceToSearchLocation(MyPlace place) {
    return SearchLocation(
      id: place.placeType == MyPlaceType.home
          ? 'home'
          : place.placeType == MyPlaceType.work
          ? 'work'
          : place.id,
      displayName: place.name,
      address: place.address,
      latitude: place.latitude,
      longitude: place.longitude,
    );
  }

  Timer? _debounce;

  /// Searches shortly after typing stops instead of on every keystroke.
  /// A query like "ayacucho y heroinas" is 19 characters: without this
  /// each one ran a full search — 19 network requests and, with offline
  /// data loaded, 19 scans of the city's streets.
  void _onQueryChanged(String query) {
    _debounce?.cancel();
    // Editing the query means the user moved on from the corners list.
    _exitDrillDown();
    final coordinates = widget.configuration.coordinateSearch
        ? CoordinateParser.parse(query)
        : null;
    final next = coordinates == null ? null : _coordinateLocation(coordinates);
    // The field's own setState already rebuilt the screen; only a row that
    // changed needs another. [SearchLocation] compares by id, which carries
    // the pair, so the same pair retyped (a trailing space, say) keeps its
    // row — reverse-geocoded address included — instead of blinking.
    if (next != _coordinateResult) {
      setState(() => _coordinateResult = next);
    }
    if (query.trim().isEmpty) {
      _performSearch(query);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () {
      _performSearch(query);
      if (coordinates != null) _resolveCoordinateAddress(query, coordinates);
    });
  }

  /// The "Go to" row's location: the pair as the name — so the origin or
  /// destination field reads "15.29483, 44.22437" — the parsed values
  /// untouched, and the reverse-geocoded address once it is known.
  SearchLocation _coordinateLocation(
    ParsedCoordinates coordinates, {
    String? address,
  }) {
    return SearchLocation(
      id: 'coordinates:${coordinates.latitude},${coordinates.longitude}',
      displayName: coordinates.label,
      address: address,
      latitude: coordinates.latitude,
      longitude: coordinates.longitude,
    );
  }

  /// Best effort, after the debounce: asks the service what is at the
  /// point and puts the answer under the row. An offline service answers
  /// null (or throws) and the row simply keeps no address. An answer for a
  /// query the user has since edited is dropped.
  Future<void> _resolveCoordinateAddress(
    String query,
    ParsedCoordinates coordinates,
  ) async {
    SearchLocation? place;
    try {
      place = await widget.searchService
          .reverse(coordinates.latitude, coordinates.longitude)
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      place = null;
    }
    if (place == null || !mounted || _query != query) return;
    final address = place.formattedDisplay;
    setState(() {
      _coordinateResult = _coordinateLocation(coordinates, address: address);
    });
  }

  /// The drill-down service behind [widget.searchService], if any.
  SearchLocationDrillDown? get _drillDownService {
    final service = widget.searchService;
    return service is SearchLocationDrillDown
        ? service as SearchLocationDrillDown
        : null;
  }

  Future<void> _enterDrillDown(SearchLocation street) async {
    final service = _drillDownService;
    if (service == null) return;
    _cornerFilterController.clear();
    setState(() {
      _drillDownParent = street;
      _drillDownResults = [];
      _isDrillingDown = true;
      _cornerFilter = '';
    });
    try {
      final corners = await service.drillDown(street);
      // The user may have kept typing while the corners loaded.
      if (mounted && identical(_drillDownParent, street)) {
        setState(() {
          _drillDownResults = corners;
          _isDrillingDown = false;
        });
      }
    } catch (_) {
      if (mounted && identical(_drillDownParent, street)) {
        setState(() {
          _drillDownResults = [];
          _isDrillingDown = false;
        });
      }
    }
  }

  void _exitDrillDown() {
    if (_drillDownParent == null) return;
    _cornerFilterController.clear();
    setState(() {
      _drillDownParent = null;
      _drillDownResults = [];
      _isDrillingDown = false;
      _cornerFilter = '';
    });
  }

  /// Corners matching the corner filter, accent- and case-insensitively.
  /// The filter matches the cross street (the trimmed label), not the full
  /// corner name: inside "Avenida Ayacucho" every corner contains
  /// "ayacucho", so matching the full name would make the filter useless.
  List<SearchLocation> get _filteredCorners {
    final needle = _fold(_cornerFilter);
    if (needle.isEmpty) return _drillDownResults;
    return _drillDownResults
        .where((c) => _fold(_cornerLabel(c)).contains(needle))
        .toList();
  }

  /// Lowercases and strips accents, so "heroinas" finds "Heroínas".
  static String _fold(String value) {
    const from = 'áàäâãéèëêíìïîóòöôõúùüûñç';
    const to = 'aaaaaeeeeiiiiooooouuuunc';
    final lower = value.toLowerCase().trim();
    final buffer = StringBuffer();
    for (final rune in lower.runes) {
      final char = String.fromCharCode(rune);
      final index = from.indexOf(char);
      buffer.write(index >= 0 ? to[index] : char);
    }
    return buffer.toString();
  }

  /// Label for a corner inside the corners list. The header already names
  /// the street, so repeating it on every row ("Avenida Ayacucho & Avenida
  /// Aroma", "Avenida Ayacucho & Avenida Her…") is redundant and truncates
  /// the one name that matters — the cross street. Rows start at "&"
  /// instead. The popped [SearchLocation] keeps the full name, so the
  /// origin/destination field still reads "Avenida Ayacucho & Avenida
  /// Aroma".
  String _cornerLabel(SearchLocation corner) {
    final parent = _drillDownParent;
    if (parent == null) return corner.displayName;
    final prefix = '${parent.displayName} & ';
    return corner.displayName.startsWith(prefix)
        ? '& ${corner.displayName.substring(prefix.length)}'
        : corner.displayName;
  }

  Future<void> _performSearch(String query) async {
    if (query.trim().isEmpty) {
      setState(() {
        _searchResults = [];
        _isSearching = false;
      });
      return;
    }

    setState(() {
      _isSearching = true;
    });

    try {
      final results = await widget.searchService.search(query);
      if (mounted && _query == query) {
        setState(() {
          _searchResults = results;
          _isSearching = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _searchResults = [];
          _isSearching = false;
        });
      }
    }
  }

  Widget _buildAnimatedItem({
    required int index,
    required Widget child,
    int totalItems = 8,
  }) {
    final startTime = (index / totalItems).clamp(0.0, 0.6);
    final endTime = ((index / totalItems) + 0.4).clamp(0.0, 1.0);

    final animation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _staggerController,
        curve: Interval(startTime, endTime, curve: Curves.easeOutCubic),
      ),
    );

    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, 16 * (1 - animation.value)),
          child: Opacity(opacity: animation.value, child: child),
        );
      },
      child: child,
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _cornerFilterController.dispose();
    _searchFocusNode.dispose();
    _staggerController.dispose();
    super.dispose();
  }

  // A late result must not pop whichever page is on top by then (trufi-app#88).
  void _popIfCurrent(SearchLocation? location) {
    if (location == null || !mounted) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    Navigator.pop(context, location);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final config = widget.configuration;
    final l10n = SearchLocationsLocalizations.of(context);

    // The corners view is a sub-screen, not a section: "← <street>" as
    // the title, a filter that searches only within the corners, and
    // nothing else. The system back button leaves the corners first.
    if (_drillDownParent != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _exitDrillDown();
        },
        child: Scaffold(
          backgroundColor: colorScheme.surface,
          body: SafeArea(
            child: Column(
              children: [
                _DrillDownHeader(
                  title: _drillDownParent!.displayName,
                  subtitle: _drillDownParent!.address,
                  onBack: () {
                    HapticFeedback.selectionClick();
                    _exitDrillDown();
                  },
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: TextField(
                    controller: _cornerFilterController,
                    onChanged: (value) =>
                        setState(() => _cornerFilter = value),
                    decoration: InputDecoration(
                      hintText: l10n.searchCornersHint,
                      prefixIcon: const Icon(Icons.search_rounded),
                      filled: true,
                      fillColor: colorScheme.surfaceContainerLow,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                      isDense: true,
                    ),
                  ),
                ),
                // Lines along the street (trufi-sanaa#20): the host app
                // decides what the row opens; without a handler there is
                // no row. Always the whole street, whatever the filter
                // shows, so the action does not depend on the field.
                if (widget.onLinesAlongStreet != null &&
                    !_isDrillingDown &&
                    _drillDownResults.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: _ModernLocationTile(
                      location: _drillDownParent!,
                      displayNameOverride: l10n.linesAlongStreet(
                        _drillDownParent!.displayName,
                      ),
                      showAddress: false,
                      icon: Icons.directions_bus_rounded,
                      iconColor: colorScheme.primary,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        widget.onLinesAlongStreet!(
                          context,
                          _drillDownParent!,
                          List.unmodifiable(_drillDownResults),
                        );
                      },
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                Expanded(
                  child: _isDrillingDown
                      ? const Center(child: CircularProgressIndicator())
                      : _filteredCorners.isEmpty
                          ? _EmptySearchResults(
                              text: config.noResultsText ??
                                  l10n.noResultsFound,
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              itemCount: _filteredCorners.length,
                              itemBuilder: (context, index) {
                                final corner = _filteredCorners[index];
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: _ModernLocationTile(
                                    location: corner,
                                    displayNameOverride: _cornerLabel(corner),
                                    // The header already names the street's
                                    // municipality; a corner only adds its
                                    // own when it differs (a boundary
                                    // corner, "Cercado / Sacaba").
                                    showAddress: corner.address !=
                                        _drillDownParent!.address,
                                    icon: Icons.fork_right_rounded,
                                    iconColor: colorScheme.primary,
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      Navigator.pop(context, corner);
                                    },
                                  ),
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: colorScheme.surface,
      body: SafeArea(
        child: Column(
          children: [
            // Modern header with search field
            _buildAnimatedItem(
              index: 0,
              child: _SearchHeader(
                controller: _searchController,
                focusNode: _searchFocusNode,
                hintText: widget.isOrigin
                    ? (config.originHintText ?? l10n.searchOrigin)
                    : (config.destinationHintText ?? l10n.searchDestination),
                query: _query,
                onChanged: (value) {
                  setState(() {
                    _query = value;
                  });
                  _onQueryChanged(value);
                },
                onClear: () {
                  _searchController.clear();
                  // Clearing is a full reset: also drop any corners view
                  // (and orphan its in-flight load) so no stale drill-down
                  // state survives into the next search.
                  _exitDrillDown();
                  setState(() {
                    _query = '';
                    _searchResults = [];
                    _coordinateResult = null;
                  });
                },
                onBack: () => Navigator.pop(context),
              ),
            ),

            // Content
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  const SizedBox(height: 8),

                  // Quick actions (Your Location, Choose on Map)
                  if (widget.onYourLocation != null ||
                      widget.onChooseOnMap != null) ...[
                    _buildAnimatedItem(
                      index: 1,
                      child: _QuickActionsSection(
                        isLoadingYourLocation: _isLoadingYourLocation,
                        isLoadingChooseOnMap: _isLoadingChooseOnMap,
                        onYourLocation: widget.onYourLocation != null
                            ? () async {
                                if (_isLoadingYourLocation) return;
                                HapticFeedback.lightImpact();
                                setState(() => _isLoadingYourLocation = true);
                                SearchLocation? location;
                                try {
                                  location = await widget.onYourLocation!();
                                } finally {
                                  if (mounted) {
                                    setState(
                                      () => _isLoadingYourLocation = false,
                                    );
                                  }
                                }
                                _popIfCurrent(location);
                              }
                            : null,
                        onChooseOnMap: widget.onChooseOnMap != null
                            ? () async {
                                if (_isLoadingChooseOnMap) return;
                                HapticFeedback.lightImpact();
                                setState(() => _isLoadingChooseOnMap = true);
                                SearchLocation? location;
                                try {
                                  location = await widget.onChooseOnMap!();
                                } finally {
                                  if (mounted) {
                                    setState(
                                      () => _isLoadingChooseOnMap = false,
                                    );
                                  }
                                }
                                _popIfCurrent(location);
                              }
                            : null,
                        yourLocationText:
                            config.yourLocationText ?? l10n.yourLocation,
                        chooseOnMapText:
                            config.chooseOnMapText ?? l10n.chooseOnMap,
                        yourLocationIcon: config.yourLocationIcon,
                        chooseOnMapIcon: config.chooseOnMapIcon,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Your Places section
                  if (_query.isEmpty && _myPlaces.isNotEmpty) ...[
                    _buildAnimatedItem(
                      index: 2,
                      child: _SectionTitle(
                        title: config.yourPlacesTitle ?? l10n.yourPlaces,
                      ),
                    ),
                    const SizedBox(height: 8),
                    _buildAnimatedItem(
                      index: 3,
                      child: _YourPlacesSection(
                        places: _myPlaces,
                        getIconForPlace: _getIconForPlace,
                        getColorForPlace: _getColorForPlace,
                        onPlaceSelected: (place) {
                          HapticFeedback.selectionClick();
                          Navigator.pop(context, place);
                        },
                      ),
                    ),
                  ],

                  // Search Results
                  if (_query.isNotEmpty) ...[
                    _SectionTitle(
                      title: config.searchResultsTitle ?? l10n.searchResults,
                    ),
                    const SizedBox(height: 8),
                    // "Go to <lat>, <lon>" (trufi-sanaa#22): offered the
                    // moment the query reads as a coordinate pair, above
                    // and regardless of the text search. Long-press copies
                    // the bare pair (the location's name), not the wording.
                    if (_coordinateResult != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _ModernLocationTile(
                          location: _coordinateResult!,
                          // An LRM in front of the pair keeps it reading
                          // left to right inside a right-to-left wording
                          // (UAX #9: with ", " between two numbers in an
                          // RTL paragraph the comma flips and a leading
                          // minus hangs on the wrong side). Display only:
                          // the popped location and the copied text are
                          // the bare pair.
                          displayNameOverride: l10n.goToCoordinates(
                            '${Bidi.LRM}${_coordinateResult!.displayName}',
                          ),
                          icon: Icons.pin_drop_rounded,
                          iconColor: colorScheme.primary,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            Navigator.pop(context, _coordinateResult);
                          },
                        ),
                      ),
                    // With a coordinates row on screen the text search is
                    // a bonus: no spinner while it runs and no "No results
                    // found" when it comes back empty — the row is a result.
                    if (_isSearching) ...[
                      if (_coordinateResult == null)
                        const Padding(
                          padding: EdgeInsets.all(32.0),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                    ] else if (_searchResults.isEmpty) ...[
                      if (_coordinateResult == null)
                        _EmptySearchResults(
                          text: config.noResultsText ?? l10n.noResultsFound,
                        ),
                    ] else
                      ...List.generate(_searchResults.length, (index) {
                        final location = _searchResults[index];
                        final canDrill =
                            _drillDownService?.canDrillDown(location) ?? false;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _ModernLocationTile(
                            location: location,
                            icon: canDrill
                                ? Icons.fork_right_rounded
                                : Icons.place_rounded,
                            iconColor: colorScheme.primary,
                            // A street with known corners is not a point —
                            // picking it directly answers nothing. Tapping
                            // it anywhere opens its corners list instead
                            // (Sam's review on #964); everything else pops
                            // as the selection.
                            onTap: () {
                              HapticFeedback.selectionClick();
                              if (canDrill) {
                                _enterDrillDown(location);
                              } else {
                                Navigator.pop(context, location);
                              }
                            },
                            trailing: canDrill
                                ? Icon(
                                    Icons.chevron_right_rounded,
                                    color: colorScheme.onSurfaceVariant,
                                  )
                                : null,
                          ),
                        );
                      }),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _getIconForPlace(SearchLocation location) {
    if (widget.configuration.placeIconBuilder != null) {
      return widget.configuration.placeIconBuilder!(location.id);
    }
    switch (location.id) {
      case 'home':
        return Icons.home_rounded;
      case 'work':
        return Icons.work_rounded;
      default:
        return Icons.place_rounded;
    }
  }

  Color _getColorForPlace(SearchLocation location) {
    switch (location.id) {
      case 'home':
        return Colors.blue;
      case 'work':
        return Colors.orange;
      default:
        return Colors.purple;
    }
  }
}

/// Modern search header with back button and search field
class _SearchHeader extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final VoidCallback onBack;

  const _SearchHeader({
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.query,
    required this.onChanged,
    required this.onClear,
    required this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: [
          // Back button
          Material(
            color: colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              onTap: () {
                HapticFeedback.lightImpact();
                onBack();
              },
              borderRadius: BorderRadius.circular(14),
              child: Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                child: Icon(
                  Icons.arrow_back_rounded,
                  color: colorScheme.onSurfaceVariant,
                  size: 24,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          // Search field
          Expanded(
            child: Container(
              height: 48,
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const SizedBox(width: 14),
                  Icon(
                    Icons.search_rounded,
                    color: colorScheme.onSurfaceVariant,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      focusNode: focusNode,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: colorScheme.onSurface,
                      ),
                      decoration: InputDecoration(
                        hintText: hintText,
                        hintStyle: theme.textTheme.bodyLarge?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                        isDense: true,
                      ),
                      onChanged: onChanged,
                    ),
                  ),
                  if (query.isNotEmpty) ...[
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: onClear,
                        borderRadius: BorderRadius.circular(20),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(
                            Icons.close_rounded,
                            color: colorScheme.onSurfaceVariant,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Quick actions section (Your Location, Choose on Map)
class _QuickActionsSection extends StatelessWidget {
  final VoidCallback? onYourLocation;
  final VoidCallback? onChooseOnMap;
  final String yourLocationText;
  final String chooseOnMapText;
  final IconData yourLocationIcon;
  final IconData chooseOnMapIcon;
  final bool isLoadingYourLocation;
  final bool isLoadingChooseOnMap;

  const _QuickActionsSection({
    this.onYourLocation,
    this.onChooseOnMap,
    required this.yourLocationText,
    required this.chooseOnMapText,
    required this.yourLocationIcon,
    required this.chooseOnMapIcon,
    this.isLoadingYourLocation = false,
    this.isLoadingChooseOnMap = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        children: [
          if (onYourLocation != null)
            _QuickActionItem(
              icon: yourLocationIcon,
              iconColor: Colors.blue,
              title: yourLocationText,
              onTap: onYourLocation!,
              isFirst: true,
              isLast: onChooseOnMap == null,
              isLoading: isLoadingYourLocation,
            ),
          if (onYourLocation != null && onChooseOnMap != null)
            Divider(
              height: 1,
              indent: 60,
              color: colorScheme.outlineVariant.withValues(alpha: 0.3),
            ),
          if (onChooseOnMap != null)
            _QuickActionItem(
              icon: chooseOnMapIcon,
              iconColor: Colors.green,
              title: chooseOnMapText,
              onTap: onChooseOnMap!,
              isFirst: onYourLocation == null,
              isLast: true,
              isLoading: isLoadingChooseOnMap,
            ),
        ],
      ),
    );
  }
}

/// Single quick action item
class _QuickActionItem extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final VoidCallback onTap;
  final bool isFirst;
  final bool isLast;
  final bool isLoading;

  const _QuickActionItem({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.onTap,
    this.isFirst = false,
    this.isLast = false,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: isLoading ? null : onTap,
        borderRadius: BorderRadius.vertical(
          top: isFirst ? const Radius.circular(16) : Radius.zero,
          bottom: isLast ? const Radius.circular(16) : Radius.zero,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: isLoading
                    ? Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              iconColor,
                            ),
                          ),
                        ),
                      )
                    : Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: isLoading
                        ? colorScheme.onSurface.withValues(alpha: 0.6)
                        : colorScheme.onSurface,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Your Places section (grouped in a single card)
class _YourPlacesSection extends StatelessWidget {
  final List<SearchLocation> places;
  final IconData Function(SearchLocation) getIconForPlace;
  final Color Function(SearchLocation) getColorForPlace;
  final ValueChanged<SearchLocation> onPlaceSelected;

  const _YourPlacesSection({
    required this.places,
    required this.getIconForPlace,
    required this.getColorForPlace,
    required this.onPlaceSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        children: List.generate(places.length, (index) {
          final place = places[index];
          final isFirst = index == 0;
          final isLast = index == places.length - 1;

          return Column(
            children: [
              _YourPlaceItem(
                location: place,
                icon: getIconForPlace(place),
                iconColor: getColorForPlace(place),
                onTap: () => onPlaceSelected(place),
                isFirst: isFirst,
                isLast: isLast,
              ),
              if (!isLast)
                Divider(
                  height: 1,
                  indent: 60,
                  color: colorScheme.outlineVariant.withValues(alpha: 0.3),
                ),
            ],
          );
        }),
      ),
    );
  }
}

/// Single place item in the Your Places section
class _YourPlaceItem extends StatelessWidget {
  final SearchLocation location;
  final IconData icon;
  final Color iconColor;
  final VoidCallback onTap;
  final bool isFirst;
  final bool isLast;

  const _YourPlaceItem({
    required this.location,
    required this.icon,
    required this.iconColor,
    required this.onTap,
    this.isFirst = false,
    this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        // Long-press copies the name (trufi-sanaa#9); tap keeps selecting.
        onLongPress: () => copyToClipboard(
          context,
          location.displayName,
          confirmation: SearchLocationsLocalizations.of(
            context,
          ).copiedToClipboard,
        ),
        borderRadius: BorderRadius.vertical(
          top: isFirst ? const Radius.circular(16) : Radius.zero,
          bottom: isLast ? const Radius.circular(16) : Radius.zero,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      location.displayName,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: colorScheme.onSurface,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (location.address != null &&
                        location.address!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        location.address!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Section title
class _SectionTitle extends StatelessWidget {
  final String title;

  const _SectionTitle({required this.title});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(left: 4, top: 8, bottom: 4),
      child: Text(
        title,
        style: theme.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: colorScheme.onSurfaceVariant,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

/// Title bar of the corners sub-screen: back to the results + the street
/// name as the title (the rows below start at "&", so the street's own
/// name lives only here), with the street's municipality underneath when
/// the index knows it (#972).
class _DrillDownHeader extends StatelessWidget {
  final String title;

  /// Rendered under [title] the way result rows render
  /// [SearchLocation.address]; null or empty leaves the bar as it was.
  final String? subtitle;
  final VoidCallback onBack;

  const _DrillDownHeader({
    required this.title,
    this.subtitle,
    required this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Material(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              onTap: onBack,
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
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Modern location tile
class _ModernLocationTile extends StatelessWidget {
  final SearchLocation location;
  final IconData icon;
  final Color iconColor;
  final VoidCallback onTap;

  /// Optional widget at the row's end (e.g. the street → corners button).
  final Widget? trailing;

  /// Display-only label replacing [SearchLocation.displayName] (e.g. a
  /// corner shown as "& Avenida Aroma" inside its street's corners list).
  /// The location itself — and whatever gets popped on tap — is untouched.
  final String? displayNameOverride;

  /// Whether to render [SearchLocation.address] under the name. Off for
  /// corners whose municipality the corners header already shows (#972).
  final bool showAddress;

  const _ModernLocationTile({
    required this.location,
    required this.icon,
    required this.iconColor,
    required this.onTap,
    this.trailing,
    this.displayNameOverride,
    this.showAddress = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      color: colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        // Long-press copies the full name — not the trimmed
        // [displayNameOverride] — so a corner copied from its street's list
        // keeps both streets (trufi-sanaa#9). Tap keeps selecting.
        onLongPress: () => copyToClipboard(
          context,
          location.displayName,
          confirmation: SearchLocationsLocalizations.of(
            context,
          ).copiedToClipboard,
        ),
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayNameOverride ?? location.displayName,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: colorScheme.onSurface,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (showAddress &&
                        location.address != null &&
                        location.address!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        location.address!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// Empty search results state
class _EmptySearchResults extends StatelessWidget {
  final String text;

  const _EmptySearchResults({required this.text});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.search_off_rounded,
              size: 32,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            text,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

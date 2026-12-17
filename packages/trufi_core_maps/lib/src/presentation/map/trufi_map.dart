import 'dart:async';
import 'dart:math' as math;
import 'dart:math' show Point;

import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:maplibre_gl/maplibre_gl.dart' hide LatLngBounds;
import 'package:latlong2/latlong.dart' as latlng;

import '../../data/spatial/marker_index.dart';
import '../../data/utils/color_utils.dart';
import '../../data/utils/image_tool.dart';
import '../../domain/controller/map_controller.dart';
import '../../domain/entities/bounds.dart';
import '../../domain/entities/camera.dart';
import '../../domain/entities/marker.dart';
import '../../domain/entities/widget_marker.dart';
import '../../domain/layers/trufi_layer.dart';
import '../utils/trufi_camera_fit.dart';

/// Declarative map widget backed by MapLibre.
///
/// Pass layers and markers as data — all synchronization with the native
/// map engine is handled internally.
///
/// ```dart
/// TrufiMap(
///   styleString: 'https://tiles.openfreemap.org/styles/liberty',
///   initialCamera: TrufiCameraPosition(target: LatLng(-17.39, -66.15), zoom: 14),
///   onCameraChanged: (cam) => setState(() => _camera = cam),
///   onMapClick: (latLng) => print('Tapped $latLng'),
///   layers: [
///     TrufiLayer(id: 'route', markers: routeMarkers, lines: routeLines),
///     TrufiLayer(id: 'pois', markers: poiMarkers),
///   ],
///   widgetMarkers: [
///     WidgetMarker(id: 'bus', position: busPos, child: BusIcon()),
///   ],
/// )
/// ```
/// Whether two native camera positions are effectively the same place.
///
/// Used to skip no-op camera moves (and, crucially, their callback
/// suppression: a no-movement `moveCamera` may emit no camera-idle on some
/// platforms, leaving the suppression armed and swallowing the next genuine
/// gesture's callback). Bearing compares by minimal angular difference, so
/// 270° and -90° match — the web renderer reports bearing in (-180, 180]
/// while native uses [0, 360).
bool camerasEffectivelyEqual(CameraPosition a, CameraPosition b) {
  double angularDiff(double x, double y) {
    final d = (x - y).abs() % 360.0;
    return d > 180.0 ? 360.0 - d : d;
  }

  const eps = 1e-9;
  return (a.target.latitude - b.target.latitude).abs() < eps &&
      (a.target.longitude - b.target.longitude).abs() < eps &&
      (a.zoom - b.zoom).abs() < eps &&
      angularDiff(a.bearing, b.bearing) < eps &&
      (a.tilt - b.tilt).abs() < eps;
}

class TrufiMap extends StatefulWidget {
  const TrufiMap({
    super.key,
    required this.styleString,
    this.initialCamera = const TrufiCameraPosition(
      target: latlng.LatLng(0, 0),
    ),
    this.camera,
    this.controller,
    this.onCameraChanged,
    this.onMapClick,
    this.onMapLongClick,
    this.layers = const [],
    this.widgetMarkers = const [],
  });

  /// MapLibre style URL or local path.
  final String styleString;

  /// Initial camera position (used only when uncontrolled).
  final TrufiCameraPosition initialCamera;

  /// Controlled camera position. When non-null, the map tracks this value.
  final TrufiCameraPosition? camera;

  /// Optional controller for imperative operations (moveCamera, fitBounds, pickMarkers).
  final TrufiMapController? controller;

  /// Called when the user moves the camera (pan/zoom/rotate).
  final ValueChanged<TrufiCameraPosition>? onCameraChanged;

  /// Called when the map is tapped.
  final void Function(latlng.LatLng)? onMapClick;

  /// Called when the map is long-pressed.
  final void Function(latlng.LatLng)? onMapLongClick;

  /// Layers with markers and lines rendered natively by MapLibre.
  /// Markers are converted to PNG for GPU-accelerated rendering.
  final List<TrufiLayer> layers;

  /// Flutter widgets rendered as overlays on the map.
  /// Use for interactive/animated markers (limited quantity).
  final List<WidgetMarker> widgetMarkers;

  @override
  State<TrufiMap> createState() => _TrufiMapState();
}

class _TrufiMapState extends State<TrufiMap> implements TrufiMapDelegate {
  MapLibreMapController? _mapCtl;
  bool _mapReady = false;
  bool _suppressCameraCallback = false;
  bool _syncInProgress = false;
  bool _syncPending = false;

  late TrufiCameraPosition _currentCamera;

  // Image caching
  final Set<String> _loadedImages = {};
  final Map<String, Future<void>> _imageLoaders = {};

  // Images that failed to load; skipped until the failure retry or a style
  // load, so every sync does not spend the rasterization timeout on them.
  final Set<String> _failedImageIds = {};
  bool _imageFailedDuringSync = false;

  // Source tracking
  final Set<String> _initializedSources = {};
  final Map<String, int> _initializedLayerLevels = {};
  final Map<String, Future<void>> _sourceInit = {};

  // Spatial indices for marker picking
  final Map<String, MarkerIndex> _markerIndices = {};

  // Content fingerprint of what each source last received; a layer whose
  // fingerprint is unchanged is not sent again (trufi-lima#16).
  final Map<String, int> _sentFingerprints = {};

  // Bumped on every style load and image retry; a send that started before
  // either must not record its fingerprint (sources or icons were reset).
  int _sendGeneration = 0;

  static const int _maxConcurrentImageLoads = 5;

  static const List<Duration> _failedSyncRetryDelays = [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
  ];

  // Consecutive retries after a failed sync; reset by a sync that completes.
  int _failedSyncRetries = 0;
  Timer? _failedSyncRetryTimer;

  // ──────────────────────────────────────────────
  // Lifecycle
  // ──────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    // Render the native map with hybrid composition. Despite its docs, the
    // plugin's actual default is Virtual Display, whose resize-after-dispose
    // race kills the app with an NPE in VirtualDisplayController when map
    // views are created and destroyed repeatedly — e.g. picking locations
    // on the map or from search over and over (#948/#949).
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      MapLibreMap.useHybridComposition = true;
    }
    _currentCamera = widget.camera ?? widget.initialCamera;
    widget.controller?.attach(this);
  }

  @override
  void didUpdateWidget(TrufiMap oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.detach(this);
      widget.controller?.attach(this);
    }

    // Controlled camera mode
    if (widget.camera != null && widget.camera != _currentCamera) {
      _moveCameraTo(widget.camera!);
    }

    // Always schedule sync on rebuild; _updateLayerData skips unchanged layers
    _scheduleSync();
  }

  @override
  void dispose() {
    _failedSyncRetryTimer?.cancel();
    widget.controller?.detach(this);
    super.dispose();
  }

  // ──────────────────────────────────────────────
  // TrufiMapDelegate implementation
  // ──────────────────────────────────────────────

  @override
  TrufiCameraPosition get cameraPosition => _currentCamera;

  @override
  void moveCamera(TrufiCameraPosition position) => _moveCameraTo(position);

  @override
  void fitBounds(
    LatLngBounds bounds, {
    EdgeInsets padding = EdgeInsets.zero,
    double minZoom = 2.0,
    double maxZoom = 20.0,
  }) {
    final newCam = TrufiCameraFit.fitBoundsOnCamera(
      camera: _currentCamera.copyWith(
        // viewportSize is never tracked internally; fall back to the actual
        // rendered size so fitBounds zooms-to-fit instead of only recentering.
        viewportSize: _currentCamera.viewportSize ?? context.size,
      ),
      bounds: bounds,
      padding: padding,
      minZoom: minZoom,
      maxZoom: maxZoom,
    );
    _moveCameraTo(newCam);
  }

  @override
  List<TrufiMarker> pickMarkersAt(
    latlng.LatLng tap, {
    double hitboxPx = 24.0,
    int? perLayerLimit,
    int? globalLimit,
  }) {
    final leafletZoom = _currentCamera.zoom;
    final mapLibreZoom = leafletZoom - 1.0;
    final radiusMeters = hitboxPxToMeters(
      centerLatDeg: tap.latitude,
      zoomMapLibre: mapLibreZoom,
      hitboxPx: hitboxPx,
    );
    final dist = const latlng.Distance();
    final all = <TrufiMarker>[];
    for (final layer in widget.layers) {
      if (!layer.visible) continue;
      final index = _markerIndices[layer.id];
      if (index == null || index.isEmpty) continue;
      final local = index.getMarkers(
        tap,
        radiusMeters,
        limit: perLayerLimit,
      );
      all.addAll(local);
    }
    if (all.isEmpty) return const [];
    all.sort(
      (a, b) => dist
          .distance(tap, a.position)
          .compareTo(dist.distance(tap, b.position)),
    );
    if (globalLimit != null && globalLimit > 0 && all.length > globalLimit) {
      return all.take(globalLimit).toList(growable: false);
    }
    return all;
  }

  // ──────────────────────────────────────────────
  // Camera
  // ──────────────────────────────────────────────

  /// Camera set before the style finished loading; replayed on style load.
  /// Without this, a controlled camera that arrives while the style is still
  /// loading (common with offline styles: local data loads faster than the
  /// style) only updates [_currentCamera] and the native map never moves.
  bool _pendingCameraApply = false;

  void _moveCameraTo(TrufiCameraPosition position) {
    _currentCamera = position;
    if (_mapReady && _mapCtl != null) {
      final target = _toCameraPosition(position);
      final native = _mapCtl!.cameraPosition;
      if (native != null && camerasEffectivelyEqual(native, target)) {
        // Already there: don't arm the callback suppression for a no-op
        // move — a no-movement moveCamera may emit no camera-idle on some
        // platforms, which would swallow the next genuine gesture's
        // callback (e.g. TrufiMapController.moveCamera with the current
        // position).
        return;
      }
      _suppressCameraCallback = true;
      _mapCtl!.moveCamera(CameraUpdate.newCameraPosition(target));
    } else {
      _pendingCameraApply = true;
    }
  }

  Future<void> _handleCameraIdle() async {
    if (_suppressCameraCallback) {
      _suppressCameraCallback = false;
      return;
    }
    // A controlled camera is waiting for the style to load. The idle events
    // the native map emits meanwhile describe its initial position (Android
    // fires one before the style has loaded), not a move anyone asked for:
    // recording it as the current camera would turn the replay in
    // onStyleLoadedCallback into an "already there" no-op and silently drop
    // the camera the parent set (#995).
    if (_pendingCameraApply) return;
    final ctl = _mapCtl;
    if (ctl == null) return;
    final cam = ctl.cameraPosition;
    if (cam == null) return;
    final visibleRegion = await ctl.getVisibleRegion();
    final newCamera = _currentCamera.copyWith(
      target: latlng.LatLng(cam.target.latitude, cam.target.longitude),
      zoom: _toLeafletZoom(cam.zoom),
      bearing: _toLeafletBearing(cam.bearing),
      visibleRegion: LatLngBounds(
        latlng.LatLng(
          visibleRegion.southwest.latitude,
          visibleRegion.southwest.longitude,
        ),
        latlng.LatLng(
          visibleRegion.northeast.latitude,
          visibleRegion.northeast.longitude,
        ),
      ),
    );

    _currentCamera = newCamera;
    widget.onCameraChanged?.call(newCamera);

    // Rebuild for widget marker overlay repositioning
    if (widget.widgetMarkers.isNotEmpty && mounted) {
      setState(() {});
    }
  }

  // ──────────────────────────────────────────────
  // Layer synchronization
  // ──────────────────────────────────────────────

  void _scheduleSync() {
    if (!_mapReady || _mapCtl == null) return;
    if (_syncInProgress) {
      _syncPending = true;
      return;
    }
    _runSync();
  }

  Future<void> _runSync() async {
    if (_syncInProgress) return;
    _syncInProgress = true;
    _syncPending = false;

    try {
      _imageFailedDuringSync = false;
      final visibleLayers =
          widget.layers.where((l) => l.visible).toList(growable: false);
      await _syncLayers(visibleLayers);
      if (_imageFailedDuringSync) {
        _scheduleFailedSyncRetry();
      } else if (_failedImageIds.isEmpty) {
        // A sync that skipped still-failed images must not refill the budget.
        _failedSyncRetries = 0;
      }
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'trufi_core_maps',
          context: ErrorDescription('while syncing the map layers'),
        ),
      );
      _scheduleFailedSyncRetry();
    } finally {
      _syncInProgress = false;
      if (_syncPending && mounted) {
        _syncPending = false;
        _runSync();
      }
    }
  }

  /// Retries with growing delays, at most [_failedSyncRetryDelays] times in a
  /// row. Failed images are forgotten and the layers resent, so those images
  /// are rasterized again.
  void _scheduleFailedSyncRetry() {
    if (!mounted || _failedSyncRetries >= _failedSyncRetryDelays.length) return;
    final delay = _failedSyncRetryDelays[_failedSyncRetries++];
    _failedSyncRetryTimer?.cancel();
    _failedSyncRetryTimer = Timer(delay, () {
      if (!mounted) return;
      _failedImageIds.clear();
      _sentFingerprints.clear();
      _sendGeneration++;
      _scheduleSync();
    });
  }

  Future<void> _syncLayers(List<TrufiLayer> visibleLayers) async {
    final ctl = _mapCtl;
    if (ctl == null) return;

    final sorted = [...visibleLayers]
      ..sort((a, b) => a.layerLevel.compareTo(b.layerLevel));

    final currentLayerIds = sorted.map((l) => l.id).toSet();

    // Remove layers that no longer exist
    final removedSources = _initializedSources
        .where((id) => !currentLayerIds.contains(id))
        .toList();
    for (final sourceId in removedSources) {
      await _removeMapLibreLayer(sourceId, ctl);
    }

    for (final layer in sorted) {
      await _ensureLayerInitialized(layer, ctl);
    }

    await Future.wait(
      sorted.map((l) => _updateLayerData(l, ctl)),
      eagerError: true,
    );
  }

  Future<void> _removeMapLibreLayer(
    String sourceId,
    MapLibreMapController ctl,
  ) async {
    try {
      await ctl.removeLayer('${sourceId}_marker_overlap');
      await ctl.removeLayer('${sourceId}_marker_no_overlap');
      await ctl.removeLayer('${sourceId}_solid');
      await ctl.removeLayer('${sourceId}_dotted');
      await ctl.removeSource(sourceId);
    } catch (_) {}
    _initializedSources.remove(sourceId);
    _initializedLayerLevels.remove(sourceId);
    _markerIndices.remove(sourceId);
    _sentFingerprints.remove(sourceId);
  }

  Future<void> _ensureLayerInitialized(
    TrufiLayer layer,
    MapLibreMapController ctl,
  ) async {
    final sourceId = layer.id;
    if (_initializedSources.contains(sourceId)) return;

    final inFlight = _sourceInit[sourceId];
    if (inFlight != null) {
      await inFlight;
      return;
    }

    // MapLibre z-order is determined by layer addition order, not by any
    // native "level" concept. To render this TrufiLayer between existing
    // ones, find the lowest-layerLevel layer already initialized whose level
    // is higher than ours and insert this one below its sublayers.
    String? belowLayerId;
    int? lowestHigherLevel;
    for (final entry in _initializedLayerLevels.entries) {
      if (entry.value > layer.layerLevel) {
        if (lowestHigherLevel == null || entry.value < lowestHigherLevel) {
          lowestHigherLevel = entry.value;
          belowLayerId = '${entry.key}_dotted';
        }
      }
    }

    final future = () async {
      await ctl.addGeoJsonSource(sourceId, const {
        "type": "FeatureCollection",
        "features": [],
      });

      await ctl.addLineLayer(
        sourceId,
        "${sourceId}_dotted",
        LineLayerProperties(
          lineColor: ["get", "color"],
          lineWidth: ["get", "width"],
          lineSortKey: ["get", "layerLevel"],
          lineDasharray: [2, 1],
          lineJoin: "round",
        ),
        belowLayerId: belowLayerId,
        filter: [
          "==",
          ["get", "dotted"],
          true,
        ],
        enableInteraction: false,
      );

      await ctl.addLineLayer(
        sourceId,
        "${sourceId}_solid",
        LineLayerProperties(
          lineColor: ["get", "color"],
          lineWidth: ["get", "width"],
          lineSortKey: ["get", "layerLevel"],
          lineJoin: "round",
          lineCap: "round",
        ),
        belowLayerId: belowLayerId,
        filter: [
          "==",
          ["get", "dotted"],
          false,
        ],
        enableInteraction: false,
      );

      await ctl.addSymbolLayer(
        sourceId,
        "${sourceId}_marker_no_overlap",
        SymbolLayerProperties(
          iconImage: ["get", "icon"],
          iconSize: 1.0,
          iconAllowOverlap: false,
          iconOffset: ["get", "offset"],
          iconRotate: ["get", "rotate"],
          symbolSortKey: ["get", "layerLevel"],
        ),
        belowLayerId: belowLayerId,
        filter: [
          "==",
          ["get", "allowOverlap"],
          false,
        ],
        enableInteraction: false,
      );

      await ctl.addSymbolLayer(
        sourceId,
        "${sourceId}_marker_overlap",
        SymbolLayerProperties(
          iconImage: ["get", "icon"],
          iconSize: 1.0,
          iconAllowOverlap: true,
          iconOffset: ["get", "offset"],
          iconRotate: ["get", "rotate"],
          symbolSortKey: ["get", "layerLevel"],
        ),
        belowLayerId: belowLayerId,
        filter: [
          "==",
          ["get", "allowOverlap"],
          true,
        ],
        enableInteraction: false,
      );

      _initializedSources.add(sourceId);
      _initializedLayerLevels[sourceId] = layer.layerLevel;
    }();

    _sourceInit[sourceId] = future;
    try {
      await future;
    } finally {
      _sourceInit.remove(sourceId);
    }
  }

  Future<void> _updateLayerData(
    TrufiLayer layer,
    MapLibreMapController ctl,
  ) async {
    // The picking index holds the markers' callbacks (onTap, buildPanel),
    // which a rebuild may replace without changing what is drawn: refresh it
    // every time; only the GeoJSON send is skipped.
    final index = _markerIndices.putIfAbsent(layer.id, () => MarkerIndex());
    index.rebuild(layer.markers);

    final fingerprint = _layerFingerprint(layer);
    if (_sentFingerprints[layer.id] == fingerprint) return;
    final sendGeneration = _sendGeneration;

    final geojson = await _buildGeoJsonForLayer(layer, ctl);

    final features = geojson['features'] as List;
    if (features.isEmpty) {
      await ctl.setGeoJsonSource(layer.id, geojson);
      await SchedulerBinding.instance.endOfFrame;
    }
    await ctl.setGeoJsonSource(layer.id, geojson);
    if (sendGeneration == _sendGeneration) {
      _sentFingerprints[layer.id] = fingerprint;
    }
  }

  /// `-1.0.hashCode == 0.0.hashCode`: Alignment.topCenter would hash like
  /// center. The sign tells them apart.
  int _hashDouble(double value) => Object.hash(value, value.isNegative);

  /// Hash of every field [_buildGeoJsonForLayer] writes, far cheaper than
  /// building and sending the GeoJSON.
  int _layerFingerprint(TrufiLayer layer) => Object.hash(
    Object.hashAll([
      for (final m in layer.markers)
        Object.hash(
          m.id,
          m.position,
          m.imageCacheKey ?? m.widget.hashCode,
          _hashDouble(m.alignment.x),
          _hashDouble(m.alignment.y),
          m.size,
          _hashDouble(m.rotation),
          m.layerLevel,
          m.allowOverlap,
        ),
    ]),
    Object.hashAll([
      for (final l in layer.lines)
        Object.hash(
          l.id,
          Object.hashAll(l.position),
          l.color,
          l.lineWidth,
          l.layerLevel,
          l.activeDots,
        ),
    ]),
  );

  // ──────────────────────────────────────────────
  // GeoJSON building
  // ──────────────────────────────────────────────

  List<double> _alignmentOffsetPx(Alignment a, Size s) {
    final dx = (a.x) * (s.width / 2.0);
    final dy = (a.y) * (s.height / 2.0);
    return [dx, dy];
  }

  Future<Map<String, dynamic>> _buildGeoJsonForLayer(
    TrufiLayer layer,
    MapLibreMapController ctl,
  ) async {
    final markers = [...layer.markers];

    await _loadImagesInBatches(markers, ctl);

    final features = <Map<String, dynamic>>[];
    for (final marker in markers) {
      final imageId = marker.imageCacheKey ?? '${marker.widget.hashCode}';
      final offset = _alignmentOffsetPx(marker.alignment, marker.size);

      features.add({
        "type": "Feature",
        "id": marker.id,
        "geometry": {
          "type": "Point",
          "coordinates": [marker.position.longitude, marker.position.latitude],
        },
        "properties": {
          "type": "marker",
          "icon": imageId,
          "markerId": marker.id,
          "offset": offset,
          "rotate": marker.rotation,
          "layerLevel": marker.layerLevel,
          "allowOverlap": marker.allowOverlap,
        },
      });
    }

    for (final line in layer.lines) {
      features.add({
        "type": "Feature",
        "id": line.id,
        "geometry": {
          "type": "LineString",
          "coordinates":
              line.position.map((e) => [e.longitude, e.latitude]).toList(),
        },
        "properties": {
          "color": decodeFillColor(line.color),
          "width": line.lineWidth,
          "layerLevel": line.layerLevel,
          "dotted": line.activeDots,
        },
      });
    }

    return {"type": "FeatureCollection", "features": features};
  }

  // ──────────────────────────────────────────────
  // Image loading
  // ──────────────────────────────────────────────

  Future<void> _loadImagesInBatches(
    List<TrufiMarker> markers,
    MapLibreMapController ctl,
  ) async {
    if (!mounted) return;

    final toLoad = <(String, TrufiMarker)>[];
    for (final marker in markers) {
      final imageId = marker.imageCacheKey ?? '${marker.widget.hashCode}';
      if (!_loadedImages.contains(imageId) &&
          !_imageLoaders.containsKey(imageId) &&
          !_failedImageIds.contains(imageId) &&
          !toLoad.any((e) => e.$1 == imageId)) {
        toLoad.add((imageId, marker));
      }
    }

    if (toLoad.isEmpty) return;

    for (var i = 0; i < toLoad.length; i += _maxConcurrentImageLoads) {
      if (!mounted) return;
      final batch = toLoad.skip(i).take(_maxConcurrentImageLoads);
      await Future.wait(
        batch.map((entry) => _loadSingleImage(entry.$1, entry.$2, ctl)),
        eagerError: false,
      );
    }
  }

  Future<void> _loadSingleImage(
    String imageId,
    TrufiMarker marker,
    MapLibreMapController ctl,
  ) async {
    try {
      await _ensureImageLoaded(imageId, () async {
        if (!mounted) return;
        final bytes =
            marker.widgetBytes ??
            await ImageTool.widgetToBytes(marker, context);
        if (!mounted) return;
        await ctl.addImage(imageId, bytes);
      });
    } catch (error, stack) {
      // One image that never loads must not keep the rest of its layer off
      // the map: report it and let the layer be sent without it.
      _failedImageIds.add(imageId);
      _imageFailedDuringSync = true;
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'trufi_core_maps',
          context: ErrorDescription('while loading the map image $imageId'),
        ),
      );
    }
  }

  Future<void> _ensureImageLoaded(
    String imageId,
    Future<void> Function() loader,
  ) async {
    if (_loadedImages.contains(imageId)) return;
    final inFlight = _imageLoaders[imageId];
    if (inFlight != null) {
      await inFlight;
      return;
    }
    final future = loader()
        .then((_) {
          _loadedImages.add(imageId);
          _imageLoaders.remove(imageId);
        })
        .catchError((e, st) {
          _imageLoaders.remove(imageId);
          throw e;
        });
    _imageLoaders[imageId] = future;
    await future;
  }

  // ──────────────────────────────────────────────
  // Web long-press workaround
  // ──────────────────────────────────────────────

  Future<void> _handleWebLongPress(Offset localPosition) async {
    final ctl = _mapCtl;
    if (ctl == null) return;
    final point = Point(localPosition.dx, localPosition.dy);
    final coordinates = await ctl.toLatLng(point);
    widget.onMapLongClick?.call(
      latlng.LatLng(coordinates.latitude, coordinates.longitude),
    );
  }

  // ──────────────────────────────────────────────
  // Build
  // ──────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    Widget result = MapLibreMap(
      initialCameraPosition: _toCameraPosition(_currentCamera),
      styleString: widget.styleString,
      trackCameraPosition: true,
      rotateGesturesEnabled: false,
      compassEnabled: false,
      onMapCreated: (ctl) async {
        _mapCtl = ctl;
      },
      onStyleLoadedCallback: () async {
        _mapReady = true;
        if (_pendingCameraApply) {
          // Clear unconditionally so a stale camera is never replayed on a
          // later style load.
          _pendingCameraApply = false;
          final ctl = _mapCtl;
          if (ctl != null) {
            // Skip the replay (and the callback suppression) when the map is
            // already at the target — e.g. the user panned to it while the
            // style was loading. A no-movement moveCamera may emit no
            // camera-idle on some platforms, which would leave
            // _suppressCameraCallback armed and swallow the next genuine
            // gesture's callback.
            final target = _toCameraPosition(_currentCamera);
            final native = ctl.cameraPosition;
            final alreadyThere =
                native != null && camerasEffectivelyEqual(native, target);
            if (!alreadyThere) {
              _suppressCameraCallback = true;
              ctl.moveCamera(CameraUpdate.newCameraPosition(target));
            }
          }
        }
        _initializedSources.clear();
        _initializedLayerLevels.clear();
        _imageLoaders.clear();
        _loadedImages.clear();
        _failedImageIds.clear();
        _failedSyncRetryTimer?.cancel();
        _failedSyncRetries = 0;
        _sourceInit.clear();
        _sentFingerprints.clear();
        _sendGeneration++;
        _scheduleSync();
        // Retry sync after a delay to handle race conditions in profile/release
        // where widget-to-image rasterization may fail on first attempt
        Future.delayed(const Duration(seconds: 1), () {
          if (mounted && _mapReady) {
            _loadedImages.clear();
            _imageLoaders.clear();
            // Unchanged layers must re-render the icons that failed to
            // rasterize the first time.
            _sentFingerprints.clear();
            _sendGeneration++;
            _scheduleSync();
          }
        });
      },
      onCameraIdle: _handleCameraIdle,
      onMapLongClick: kIsWeb
          ? null
          : (point, coordinates) {
              widget.onMapLongClick?.call(
                latlng.LatLng(coordinates.latitude, coordinates.longitude),
              );
            },
      onMapClick: (points, coordinates) {
        widget.onMapClick?.call(
          latlng.LatLng(coordinates.latitude, coordinates.longitude),
        );
      },
    );

    // Widget marker overlay
    if (widget.widgetMarkers.isNotEmpty) {
      result = Stack(
        children: [
          result,
          _WidgetMarkerOverlay(
            markers: widget.widgetMarkers,
            camera: _currentCamera,
            mapController: _mapCtl,
          ),
        ],
      );
    }

    // Web long-press workaround
    if (kIsWeb && widget.onMapLongClick != null) {
      result = GestureDetector(
        onLongPressStart: (details) =>
            _handleWebLongPress(details.localPosition),
        child: result,
      );
    }

    return result;
  }

  // ──────────────────────────────────────────────
  // Zoom/bearing conversions (Leaflet ↔ MapLibre)
  // ──────────────────────────────────────────────

  CameraPosition _toCameraPosition(TrufiCameraPosition cam) => CameraPosition(
        target: LatLng(cam.target.latitude, cam.target.longitude),
        zoom: _toMapLibreZoom(cam.zoom),
        bearing: _toMapLibreBearing(cam.bearing),
      );

  double _toMapLibreZoom(double leafletZoom) => leafletZoom - 1.0;
  double _toLeafletZoom(double mapLibreZoom) => mapLibreZoom + 1.0;
  double _toMapLibreBearing(double leafletBearing) =>
      (360 - leafletBearing) % 360;
  double _toLeafletBearing(double mapLibreBearing) =>
      (360 - mapLibreBearing) % 360;
}

// ──────────────────────────────────────────────
// Widget Marker Overlay
// ──────────────────────────────────────────────

class _WidgetMarkerOverlay extends StatelessWidget {
  const _WidgetMarkerOverlay({
    required this.markers,
    required this.camera,
    required this.mapController,
  });

  final List<WidgetMarker> markers;
  final TrufiCameraPosition camera;
  final MapLibreMapController? mapController;

  @override
  Widget build(BuildContext context) {
    if (mapController == null) return const SizedBox.shrink();

    return IgnorePointer(
      ignoring: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final viewSize = Size(constraints.maxWidth, constraints.maxHeight);
          return Stack(
            children: markers.map((marker) {
              final screenPos = _latLngToScreen(
                marker.position,
                camera,
                viewSize,
              );
              if (screenPos == null) return const SizedBox.shrink();

              // Apply alignment offset
              final dx =
                  screenPos.dx - (marker.size.width / 2) * (1 + marker.alignment.x);
              final dy =
                  screenPos.dy - (marker.size.height / 2) * (1 + marker.alignment.y);

              return Positioned(
                left: dx,
                top: dy,
                width: marker.size.width,
                height: marker.size.height,
                child: marker.child,
              );
            }).toList(),
          );
        },
      ),
    );
  }

  Offset? _latLngToScreen(
    latlng.LatLng position,
    TrufiCameraPosition camera,
    Size viewSize,
  ) {
    // WebMercator projection
    const tileSize = 256.0;
    const maxLat = 85.05112878;
    final zoom = camera.zoom; // Leaflet zoom

    double lngToX(double lng) => (lng + 180.0) / 360.0;
    double latToY(double lat) {
      final clamped = lat.clamp(-maxLat, maxLat);
      final phi = clamped * math.pi / 180.0;
      final s = math.tan(phi) + 1 / math.cos(phi);
      return (1 - (math.log(s) / math.pi)) / 2;
    }

    final worldPx = tileSize * math.pow(2.0, zoom);

    final cx = lngToX(camera.target.longitude) * worldPx;
    final cy = latToY(camera.target.latitude) * worldPx;

    final px = lngToX(position.longitude) * worldPx;
    final py = latToY(position.latitude) * worldPx;

    final dx = px - cx + viewSize.width / 2;
    final dy = py - cy + viewSize.height / 2;

    // Cull off-screen markers
    if (dx < -100 ||
        dy < -100 ||
        dx > viewSize.width + 100 ||
        dy > viewSize.height + 100) {
      return null;
    }

    return Offset(dx, dy);
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' as latlng;
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:trufi_core_maps/trufi_core_maps.dart' hide LatLngBounds;

/// trufi-lima#16: every rebuild of the home re-sent the GeoJSON of every
/// visible layer to MapLibre (816 "Paraderos" markers: 3.4 s of lag on a
/// mid-range phone). `TrufiMap` must send a layer only when its content
/// changed since the last send.
///
/// Drives the real [TrufiMap] over a fake [MapLibrePlatform] (same seam as
/// `trufi_map_idle_guard_test.dart`) and counts `setGeoJsonSource` per
/// source. Layers are rebuilt from scratch on every pump, as the home does:
/// new marker and line objects, new widgets, equal content.
class _FakePlatform extends MapLibrePlatform {
  bool _created = false;

  /// Every `setGeoJsonSource`: source id, in call order.
  final sent = <String>[];

  int sentCount(String id) => sent.where((s) => s == id).length;

  /// Every `addImage`: image id, in call order.
  final addedImages = <String>[];

  /// When set, `setGeoJsonSource` waits for it (a send in flight).
  Completer<void>? gate;

  @override
  Widget buildView(
    Map<String, dynamic> creationParams,
    OnPlatformViewCreatedCallback onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
  ) {
    if (!_created) {
      _created = true;
      scheduleMicrotask(() => onPlatformViewCreated(0));
    }
    return const SizedBox.expand();
  }

  @override
  Future<void> initPlatform(int id) async {}

  @override
  Future<void> setGeoJsonSource(
    String sourceId,
    Map<String, dynamic> geojson,
  ) async {
    sent.add(sourceId);
    await gate?.future;
  }

  /// Every `addImage` call, failed or not.
  int addImageAttempts = 0;

  /// The next this many `addImage` calls throw STYLE_NOT_READY.
  int addImageFailuresLeft = 0;

  /// Every `addImage` call throws STYLE_NOT_READY.
  bool addImageAlwaysFails = false;

  @override
  Future<void> addImage(String name, Uint8List bytes, [bool sdf = false]) async {
    addImageAttempts++;
    if (addImageAlwaysFails || addImageFailuresLeft > 0) {
      if (addImageFailuresLeft > 0) addImageFailuresLeft--;
      throw PlatformException(code: 'STYLE_NOT_READY');
    }
    addedImages.add(name);
  }

  @override
  Future<CameraPosition?> updateMapOptions(
    Map<String, dynamic> optionsUpdate,
  ) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

const _initial = TrufiCameraPosition(
  target: latlng.LatLng(-12.0464, -77.0428),
  zoom: 14,
);

// Pre-rendered image bytes: the test needs no widget-to-PNG rasterisation.
final _png = Uint8List.fromList(const [137, 80, 78, 71]);

/// [count] markers on a grid; [moved] shifts the marker with that index.
List<TrufiMarker> _markers(int count, {int? moved}) => [
  for (var i = 0; i < count; i++)
    TrufiMarker(
      id: 'stop-$i',
      position: latlng.LatLng(
        -12.0 - (i ~/ 40) * 0.001 - (i == moved ? 0.0005 : 0),
        -77.0 + (i % 40) * 0.001,
      ),
      widget: const SizedBox(width: 8, height: 8),
      widgetBytes: _png,
      imageCacheKey: 'stop',
    ),
];

TrufiLayer _stops({int count = 800, int? moved}) =>
    TrufiLayer(id: 'stops', markers: _markers(count, moved: moved));

TrufiLayer _route({double lastLat = -12.05}) => TrufiLayer(
  id: 'route',
  lines: [
    TrufiLine(
      id: 'leg-1',
      position: [
        const latlng.LatLng(-12.0464, -77.0428),
        latlng.LatLng(lastLat, -77.03),
      ],
      color: Colors.red,
    ),
  ],
);

class _Harness {
  _Harness(this.tester) {
    MapLibrePlatform.createInstance = () => platform;
  }

  final WidgetTester tester;
  final platform = _FakePlatform();

  final controller = TrufiMapController();

  Widget _build(List<TrufiLayer> layers) => MaterialApp(
    home: TrufiMap(
      styleString: 'asset://style.json',
      initialCamera: _initial,
      layers: layers,
      controller: controller,
    ),
  );

  /// Mounts the map, plays `map#onStyleLoaded` and lets the sync (and its 1 s
  /// retry) finish.
  Future<void> mount(List<TrufiLayer> layers) async {
    await tester.pumpWidget(_build(layers));
    await tester.pump(); // platform view created
    await styleLoaded();
  }

  Future<void> styleLoaded() async {
    platform.onMapStyleLoadedPlatform(null);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  }

  /// A rebuild of the parent with [layers] (fresh objects, as the home does).
  Future<void> rebuild(List<TrufiLayer> layers) async {
    await tester.pumpWidget(_build(layers));
    await tester.pumpAndSettle();
  }
}

void main() {
  tearDown(() {
    MapLibrePlatform.createInstance = () => MapLibreMethodChannel();
  });

  group('TrufiMap sends a layer to MapLibre only when it changed', () {
    testWidgets('known positive: the first sync sends each layer', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.mount([_stops(), _route()]);

      expect(h.platform.sentCount('stops'), greaterThanOrEqualTo(1));
      expect(h.platform.sentCount('route'), greaterThanOrEqualTo(1));
    });

    testWidgets('10 rebuilds with an unchanged 800-marker layer: 0 more sends '
        'for it (nor for the unchanged line layer)', (tester) async {
      final h = _Harness(tester);
      await h.mount([_stops(), _route()]);
      final stopsBefore = h.platform.sentCount('stops');
      final routeBefore = h.platform.sentCount('route');

      for (var i = 0; i < 10; i++) {
        await h.rebuild([_stops(), _route()]);
      }

      expect(
        h.platform.sentCount('stops') - stopsBefore,
        0,
        reason: 'equal markers (new objects, same content) must not be re-sent',
      );
      expect(h.platform.sentCount('route') - routeBefore, 0);
    });

    testWidgets('one marker of the 800 moves: that layer is sent again, once, '
        'and the other layer is not', (tester) async {
      final h = _Harness(tester);
      await h.mount([_stops(), _route()]);
      final stopsBefore = h.platform.sentCount('stops');
      final routeBefore = h.platform.sentCount('route');

      await h.rebuild([_stops(moved: 123), _route()]);

      expect(
        h.platform.sentCount('stops') - stopsBefore,
        1,
        reason: 'same count, one position changed: still a change',
      );
      expect(h.platform.sentCount('route') - routeBefore, 0);
    });

    testWidgets('one layer changes (the line): only that layer is sent', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.mount([_stops(), _route()]);
      final stopsBefore = h.platform.sentCount('stops');
      final routeBefore = h.platform.sentCount('route');

      await h.rebuild([_stops(), _route(lastLat: -12.06)]);

      expect(h.platform.sentCount('route') - routeBefore, 1);
      expect(
        h.platform.sentCount('stops') - stopsBefore,
        0,
        reason: 'the 800-marker layer did not change',
      );
    });

    testWidgets('a marker removed from the layer: it is sent again', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.mount([_stops()]);
      final before = h.platform.sentCount('stops');

      await h.rebuild([_stops(count: 799)]);

      expect(h.platform.sentCount('stops') - before, 1);
    });

    testWidgets('a new layer is sent; the existing ones are not', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.mount([_stops()]);
      final stopsBefore = h.platform.sentCount('stops');
      expect(h.platform.sentCount('route'), 0);

      await h.rebuild([_stops(), _route()]);

      expect(h.platform.sentCount('route'), 1, reason: 'new layer: sent');
      expect(h.platform.sentCount('stops') - stopsBefore, 0);
    });

    testWidgets('hidden then shown again (removed, re-added): sent again', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.mount([_stops(), _route()]);
      final before = h.platform.sentCount('stops');

      await h.rebuild([_stops().copyWith(visible: false), _route()]);
      await h.rebuild([_stops(), _route()]);

      expect(
        h.platform.sentCount('stops') - before,
        greaterThanOrEqualTo(1),
        reason: 'the source was removed and re-created: it needs its data',
      );
    });

    testWidgets('after a style reload every layer is sent again', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.mount([_stops(), _route()]);
      final stopsBefore = h.platform.sentCount('stops');
      final routeBefore = h.platform.sentCount('route');

      await h.styleLoaded();

      expect(
        h.platform.sentCount('stops') - stopsBefore,
        greaterThanOrEqualTo(1),
        reason: 'the new style has empty sources',
      );
      expect(h.platform.sentCount('route') - routeBefore, greaterThanOrEqualTo(1));
    });

    testWidgets('the delayed 1 s retry sends every layer again and adds its '
        'images again (rasterization may fail on the first pass)', (
      tester,
    ) async {
      final h = _Harness(tester);
      await tester.pumpWidget(h._build([_stops(count: 3), _route()]));
      await tester.pump();
      h.platform.onMapStyleLoadedPlatform(null);
      await tester.pumpAndSettle(); // the 1 s retry has not fired yet
      final stopsBefore = h.platform.sentCount('stops');
      final routeBefore = h.platform.sentCount('route');
      final imagesBefore = h.platform.addedImages.length;
      expect(stopsBefore, 1);
      expect(imagesBefore, 1);

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(h.platform.sentCount('stops') - stopsBefore, 1);
      expect(h.platform.sentCount('route') - routeBefore, 1);
      expect(h.platform.addedImages.length - imagesBefore, 1);
    });

    testWidgets('a style reload during a send in flight: the stale send does '
        'not record its fingerprint, so the layer is sent again', (
      tester,
    ) async {
      final h = _Harness(tester);
      await tester.pumpWidget(h._build([_route()]));
      await tester.pump();
      h.platform.gate = Completer<void>();
      h.platform.onMapStyleLoadedPlatform(null);
      await tester.pump();
      await tester.pump();
      expect(h.platform.sentCount('route'), 1, reason: 'send in flight');

      final gate = h.platform.gate!;
      h.platform.gate = null;
      h.platform.onMapStyleLoadedPlatform(null); // reload mid-send
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle(); // before any 1 s retry

      expect(
        h.platform.sentCount('route'),
        2,
        reason: 'the new style has an empty source: it needs the data',
      );

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    });

    testWidgets('the 1 s retry during a send in flight: the stale send does '
        'not record its fingerprint, so the layer and its images are sent '
        'again', (tester) async {
      final h = _Harness(tester);
      await tester.pumpWidget(h._build([_stops(count: 3)]));
      await tester.pump();
      h.platform.gate = Completer<void>();
      h.platform.onMapStyleLoadedPlatform(null);
      await tester.pump();
      await tester.pump();
      expect(h.platform.sentCount('stops'), 1, reason: 'send in flight');
      final imagesBefore = h.platform.addedImages.length;

      await tester.pump(const Duration(seconds: 2)); // the retry fires
      final gate = h.platform.gate!;
      h.platform.gate = null;
      gate.complete();
      await tester.pumpAndSettle();

      expect(
        h.platform.sentCount('stops'),
        2,
        reason: 'the retry reset the icons: the layer must be re-rasterized',
      );
      expect(h.platform.addedImages.length - imagesBefore, 1);
    });

    testWidgets('same content, new onTap/buildPanel: the picking index returns '
        'the new marker without a new send', (tester) async {
      final h = _Harness(tester);
      TrufiLayer layer(WidgetBuilder panel) => TrufiLayer(
        id: 'stops',
        markers: [
          TrufiMarker(
            id: 'stop-0',
            position: const latlng.LatLng(-12.0464, -77.0428),
            widget: const SizedBox(width: 8, height: 8),
            widgetBytes: _png,
            imageCacheKey: 'stop',
            buildPanel: panel,
          ),
        ],
      );
      Widget oldPanel(BuildContext _) => const SizedBox();
      Widget newPanel(BuildContext _) => const SizedBox();
      await h.mount([layer(oldPanel)]);
      final before = h.platform.sentCount('stops');

      await h.rebuild([layer(newPanel)]);

      final picked = h.controller.pickMarkersAt(_initial.target);
      expect(picked, hasLength(1));
      expect(picked.single.buildPanel, same(newPanel));
      expect(h.platform.sentCount('stops') - before, 0);
    });

    group('changing one fingerprinted field gives exactly 1 send', () {
      TrufiMarker marker({
        String imageCacheKey = 'stop',
        Alignment alignment = Alignment.center,
        Size size = const Size(30, 30),
        double rotation = 0,
        int layerLevel = 1,
        bool allowOverlap = false,
      }) => TrufiMarker(
        id: 'm',
        position: const latlng.LatLng(-12.0464, -77.0428),
        widget: const SizedBox(width: 8, height: 8),
        widgetBytes: _png,
        imageCacheKey: imageCacheKey,
        alignment: alignment,
        size: size,
        rotation: rotation,
        layerLevel: layerLevel,
        allowOverlap: allowOverlap,
      );
      TrufiLine line({
        Color color = Colors.red,
        double lineWidth = 2,
        int layerLevel = 1,
        bool activeDots = false,
      }) => TrufiLine(
        id: 'l',
        position: const [
          latlng.LatLng(-12.0464, -77.0428),
          latlng.LatLng(-12.05, -77.03),
        ],
        color: color,
        lineWidth: lineWidth,
        layerLevel: layerLevel,
        activeDots: activeDots,
      );

      final variants = <String, (TrufiLayer, TrufiLayer)>{
        'imageCacheKey': (
          TrufiLayer(id: 'x', markers: [marker()]),
          TrufiLayer(id: 'x', markers: [marker(imageCacheKey: 'other')]),
        ),
        'alignment': (
          TrufiLayer(id: 'x', markers: [marker()]),
          TrufiLayer(id: 'x', markers: [marker(alignment: Alignment.topCenter)]),
        ),
        'size': (
          TrufiLayer(id: 'x', markers: [marker()]),
          TrufiLayer(id: 'x', markers: [marker(size: const Size(40, 40))]),
        ),
        'rotation': (
          TrufiLayer(id: 'x', markers: [marker()]),
          TrufiLayer(id: 'x', markers: [marker(rotation: 45)]),
        ),
        'marker layerLevel': (
          TrufiLayer(id: 'x', markers: [marker()]),
          TrufiLayer(id: 'x', markers: [marker(layerLevel: 2)]),
        ),
        'allowOverlap': (
          TrufiLayer(id: 'x', markers: [marker()]),
          TrufiLayer(id: 'x', markers: [marker(allowOverlap: true)]),
        ),
        'line color': (
          TrufiLayer(id: 'x', lines: [line()]),
          TrufiLayer(id: 'x', lines: [line(color: Colors.blue)]),
        ),
        'lineWidth': (
          TrufiLayer(id: 'x', lines: [line()]),
          TrufiLayer(id: 'x', lines: [line(lineWidth: 5)]),
        ),
        'line layerLevel': (
          TrufiLayer(id: 'x', lines: [line()]),
          TrufiLayer(id: 'x', lines: [line(layerLevel: 2)]),
        ),
        'activeDots': (
          TrufiLayer(id: 'x', lines: [line()]),
          TrufiLayer(id: 'x', lines: [line(activeDots: true)]),
        ),
      };

      for (final entry in variants.entries) {
        testWidgets(entry.key, (tester) async {
          final h = _Harness(tester);
          await h.mount([entry.value.$1]);
          final before = h.platform.sentCount('x');

          await h.rebuild([entry.value.$2]);

          expect(h.platform.sentCount('x') - before, 1);
        });
      }
    });
  });

  group('TrufiMap retries a sync that failed', () {
    /// Replaces `FlutterError.onError` with a collector for the test.
    List<FlutterErrorDetails> captureReportedErrors() {
      final reported = <FlutterErrorDetails>[];
      final previous = FlutterError.onError;
      FlutterError.onError = reported.add;
      addTearDown(() => FlutterError.onError = previous);
      return reported;
    }

    Future<void> pumpSeconds(WidgetTester tester, int seconds) async {
      for (var i = 0; i < seconds; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    testWidgets('addImage throws for a layer added after the style load: the '
        'error is reported, the layer is still sent, and the failure retry '
        'adds the image and sends the layer again', (tester) async {
      final reported = captureReportedErrors();
      final h = _Harness(tester);
      await h.mount([]); // past the style load and its 1 s retry
      h.platform.addImageFailuresLeft = 1;

      await h.rebuild([_stops(count: 3)]);

      expect(reported, hasLength(1));
      expect(reported.single.library, 'trufi_core_maps');
      expect(reported.single.exception, isA<PlatformException>());
      expect(h.platform.addedImages, isEmpty);
      expect(h.platform.sentCount('stops'), 1);

      await pumpSeconds(tester, 1);
      await tester.pumpAndSettle();

      expect(h.platform.addedImages, ['stop']);
      expect(h.platform.sentCount('stops'), 2);
    });

    testWidgets('a sync that keeps failing retries at most 3 times, then '
        'stops', (tester) async {
      final reported = captureReportedErrors();
      final h = _Harness(tester);
      h.platform.addImageAlwaysFails = true;
      await tester.pumpWidget(h._build([_stops(count: 3)]));
      await tester.pump();
      h.platform.onMapStyleLoadedPlatform(null);
      await tester.pumpAndSettle();

      await pumpSeconds(tester, 30);

      // Attempts: t=0 first sync; t=1 s the 1 s failure retry (the
      // onStyleLoaded retry just before it skips the failed image);
      // t=3 s and t=7 s the other two failure retries. After 3 retries
      // nothing is armed. Each of those 5 syncs sends the layer without the
      // icon.
      expect(h.platform.addImageAttempts, 4);
      expect(reported, hasLength(4));
      expect(h.platform.sentCount('stops'), 5);
    });

    testWidgets('after a failed sync the retry counter resets: a later '
        'successful sync clears it', (tester) async {
      final reported = captureReportedErrors();
      final h = _Harness(tester);
      h.platform.addImageFailuresLeft = 3;
      await tester.pumpWidget(h._build([_stops(count: 3)]));
      await tester.pump();
      h.platform.onMapStyleLoadedPlatform(null);
      await tester.pumpAndSettle();
      await pumpSeconds(tester, 30);
      expect(reported, hasLength(3));
      expect(h.platform.addedImages, ['stop'], reason: 'the 4th attempt wins');

      h.platform.addImageAlwaysFails = true;
      final attemptsBefore = h.platform.addImageAttempts;
      h.platform.onMapStyleLoadedPlatform(null); // empty style: images reset
      await tester.pumpAndSettle();
      await pumpSeconds(tester, 30);

      expect(
        h.platform.addImageAttempts - attemptsBefore,
        4,
        reason: 'a full new retry budget, not the 3 already spent',
      );
    });

    testWidgets('a marker widget that paints nothing on its first '
        'rasterization: the other image and the layer are sent, the blank one '
        'is never added, and the failure retry adds it', (tester) async {
      final reported = captureReportedErrors();
      final previousTimeout = ImageTool.defaultTimeout;
      ImageTool.defaultTimeout = const Duration(milliseconds: 200);
      addTearDown(() => ImageTool.defaultTimeout = previousTimeout);

      var flakyBuilds = 0;
      final layer = TrufiLayer(
        id: 'stops',
        markers: [
          TrufiMarker(
            id: 'valid',
            position: const latlng.LatLng(-12.0464, -77.0428),
            widget: const ColoredBox(color: Colors.red),
            imageCacheKey: 'valid',
          ),
          TrufiMarker(
            id: 'flaky',
            position: const latlng.LatLng(-12.05, -77.03),
            widget: Builder(
              builder: (_) => ++flakyBuilds == 1
                  ? const SizedBox.shrink()
                  : const ColoredBox(color: Colors.red),
            ),
            imageCacheKey: 'flaky',
          ),
        ],
      );
      final h = _Harness(tester);
      await tester.pumpWidget(h._build([layer]));
      await tester.pump();

      // Rasterization (toImage) needs the real event loop.
      final addedAfterFirstSync = await tester.runAsync(() async {
        h.platform.onMapStyleLoadedPlatform(null);
        await _waitUntil(() => h.platform.sentCount('stops') >= 1);
        final added = [...h.platform.addedImages];
        // t=1 s the style retry (skips the failed image), then the 1 s
        // failure retry rasterizes it again and sends the layer: 3 sends.
        await _waitUntil(
          () =>
              h.platform.addedImages.contains('flaky') &&
              h.platform.sentCount('stops') >= 3,
        );
        return added;
      });

      expect(addedAfterFirstSync, ['valid']);
      expect(reported, hasLength(1));
      expect(reported.single.exception, isA<TimeoutException>());
      expect(h.platform.addedImages.where((id) => id == 'flaky'), hasLength(1));
    });
  });
}

/// Polls [condition] in real time; for use inside `tester.runAsync`.
Future<void> _waitUntil(bool Function() condition) async {
  const limit = Duration(seconds: 10);
  final stopwatch = Stopwatch()..start();
  while (!condition()) {
    if (stopwatch.elapsed > limit) {
      throw TimeoutException('condition not met', limit);
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../domain/entities/marker.dart';

/// Utility for converting widgets and SVGs to PNG images.
///
/// Used by MapLibre to convert Flutter widgets to images for markers.
/// Note: Caching is handled at the MapLibre level via `_loadedImages`,
/// not here. This class just does the conversion.
abstract class ImageTool {
  static Future<Uint8List> svgToPng(String svgString) async {
    final pictureInfo = await vg.loadPicture(SvgStringLoader(svgString), null);
    final ui.Image image = await pictureInfo.picture.toImage(100, 100);
    final ByteData? data = await image.toByteData(
      format: ui.ImageByteFormat.png,
    );
    return data!.buffer.asUint8List();
  }

  /// Converts a marker's widget to PNG bytes.
  ///
  /// Note: This method does NOT cache. Caching is handled by MapLibre
  /// internally via `_loadedImages` in maplibre_map.dart.
  static Future<Uint8List> widgetToBytes(
    TrufiMarker marker,
    BuildContext context,
  ) async {
    final mediaQuery = MediaQuery.of(context);
    return ImageTool.widgetToPng(
      marker.widget,
      devicePixelRatio: mediaQuery.devicePixelRatio,
      size: marker.size,
    );
  }

  static const Duration _settleInterval = Duration(milliseconds: 16);

  /// Timeout of [widgetToPng] when the caller passes none.
  @visibleForTesting
  static Duration defaultTimeout = const Duration(seconds: 5);

  /// Rasterizes [widget] at [size] and [devicePixelRatio] into PNG bytes.
  ///
  /// The widget is mounted in a separate render tree and re-rendered every
  /// settle interval while it schedules rebuilds. It is captured once it
  /// paints something and its rebuilds settle within one interval, so a
  /// simple child that loads asynchronously (for example `SvgPicture`) is
  /// captured once it paints. Composite widgets with slow asynchronous
  /// children are not guaranteed to be captured complete: supply those as
  /// pre-rendered `widgetBytes`. The returned image always has at least one
  /// non-transparent pixel.
  ///
  /// Throws a [TimeoutException] if the widget is still fully transparent
  /// after [timeout] (default [defaultTimeout]).
  static Future<Uint8List> widgetToPng(
    Widget widget, {
    double devicePixelRatio = 1.0,
    required Size size,
    Duration? timeout,
  }) async {
    final effectiveTimeout = timeout ?? defaultTimeout;
    final repaintBoundary = RenderRepaintBoundary();

    final renderView = RenderView(
      view: WidgetsBinding.instance.platformDispatcher.views.first,
      configuration: ViewConfiguration(
        logicalConstraints: BoxConstraints.tight(size),
        devicePixelRatio: devicePixelRatio,
      ),
      child: RenderPositionedBox(
        alignment: Alignment.center,
        child: repaintBoundary,
      ),
    );

    var isBuildPending = false;
    final pipelineOwner = PipelineOwner();
    final buildOwner = BuildOwner(
      focusManager: FocusManager(),
      onBuildScheduled: () => isBuildPending = true,
    );

    pipelineOwner.rootNode = renderView;
    renderView.prepareInitialFrame();

    final renderWidget = Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(size: size, devicePixelRatio: devicePixelRatio),
        child: Center(
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: widget,
          ),
        ),
      ),
    );

    final renderElement = RenderObjectToWidgetAdapter<RenderBox>(
      container: repaintBoundary,
      child: renderWidget,
    ).attachToRenderTree(buildOwner);

    void renderFrame() {
      isBuildPending = false;
      buildOwner.buildScope(renderElement);
      buildOwner.finalizeTree();

      pipelineOwner.flushLayout();
      pipelineOwner.flushCompositingBits();
      pipelineOwner.flushPaint();
    }

    renderFrame();

    final stopwatch = Stopwatch()..start();
    var isLastAttempt = false;
    while (!isLastAttempt) {
      await Future<void>.delayed(_settleInterval);
      isLastAttempt = stopwatch.elapsed >= effectiveTimeout;
      if (isBuildPending) {
        renderFrame();
        // Animated widgets keep a build pending forever: capture them anyway
        // on the last attempt.
        if (!isLastAttempt) continue;
      }

      final image = await repaintBoundary.toImage(pixelRatio: devicePixelRatio);
      try {
        if (await _hasVisiblePixels(image)) {
          final byteData = await image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          return byteData!.buffer.asUint8List();
        }
      } finally {
        image.dispose();
      }
    }

    throw TimeoutException(
      'ImageTool.widgetToPng: ${widget.runtimeType} rendered a fully '
      'transparent image after $effectiveTimeout',
      effectiveTimeout,
    );
  }

  static Future<bool> _hasVisiblePixels(ui.Image image) async {
    final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final bytes = rgba!.buffer.asUint8List();
    for (var alphaIndex = 3; alphaIndex < bytes.length; alphaIndex += 4) {
      if (bytes[alphaIndex] != 0) return true;
    }
    return false;
  }
}

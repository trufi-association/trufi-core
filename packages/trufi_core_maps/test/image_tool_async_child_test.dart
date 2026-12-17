import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trufi_core_maps/src/data/utils/image_tool.dart';

const _iconSize = Size(63, 63);
const _devicePixelRatio = 2.0;
const _filledCircleSvg =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">'
    '<circle cx="12" cy="12" r="10" fill="#000000"/></svg>';

/// Delivers the SVG after a delay, like the isolate `compute` flutter_svg
/// uses outside debug mode; in debug (tests) it parses synchronously.
class _AsyncSvgStringLoader extends SvgStringLoader {
  const _AsyncSvgStringLoader(super.svg);

  @override
  Future<void> prepareMessage(BuildContext? context) =>
      Future<void>.delayed(const Duration(milliseconds: 50));
}

Future<bool> _pngHasVisiblePixels(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final frame = await codec.getNextFrame();
  final rgba = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
  frame.image.dispose();
  final bytes = rgba!.buffer.asUint8List();
  for (var alphaIndex = 3; alphaIndex < bytes.length; alphaIndex += 4) {
    if (bytes[alphaIndex] != 0) return true;
  }
  return false;
}

void main() {
  testWidgets('widgetToPng of an SvgPicture is not blank', (tester) async {
    final hasVisiblePixels = await tester.runAsync(() async {
      final png = await ImageTool.widgetToPng(
        const SvgPicture(_AsyncSvgStringLoader(_filledCircleSvg)),
        size: _iconSize,
        devicePixelRatio: _devicePixelRatio,
      );
      return _pngHasVisiblePixels(png);
    });

    expect(hasVisiblePixels, isTrue);
  });

  testWidgets('widgetToPng of a coloured Container is not blank', (
    tester,
  ) async {
    final hasVisiblePixels = await tester.runAsync(() async {
      final png = await ImageTool.widgetToPng(
        Container(color: Colors.red),
        size: _iconSize,
        devicePixelRatio: _devicePixelRatio,
      );
      return _pngHasVisiblePixels(png);
    });

    expect(hasVisiblePixels, isTrue);
  });

  testWidgets(
    'widgetToPng of a widget that draws nothing throws TimeoutException',
    (tester) async {
      final error = await tester.runAsync(() async {
        try {
          await ImageTool.widgetToPng(
            const SizedBox.shrink(),
            size: _iconSize,
            devicePixelRatio: _devicePixelRatio,
            timeout: const Duration(milliseconds: 100),
          );
          return null;
        } on TimeoutException catch (e) {
          return e;
        }
      });

      expect(error, isA<TimeoutException>());
    },
  );
}

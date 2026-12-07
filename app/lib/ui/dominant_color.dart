import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'resized_image.dart';

/// The most present clearly saturated color in a picture, found on a tiny decode. Saturation is
/// weighted over raw count so a colorful glyph beats its white or gray
/// backdrop, but never zeroed, so a genuinely monochrome icon still
/// yields its own tone rather than nothing.
Future<Color?> dominantColorOf(Uint8List bytes) async {
  Color? result;
  try {
    final cpu = await cpuRgba(bytes, 24, 24);
    final ByteData? data;
    if (cpu != null) {
      data = ByteData.sublistView(cpu);
    } else if (GpuResize.risky) {
      // Flutter's resize and read back both go through a framebuffer on
      // the GPU (GpuResize). The icon keeps the default backdrop.
      data = null;
    } else {
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 24,
        targetHeight: 24,
      );
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
    }
    if (data != null) {
      // Cluster the clearly colored pixels by hue (30-degree buckets) and
      // let the largest single hue win, averaged over its own pixels
      // only. Averaging across hues is what a multicolored icon (Chrome)
      // must never get: red plus green plus blue is mud. Gray pixels are
      // kept aside as the fallback for genuinely monochrome icons.
      const buckets = 12;
      final count = List<int>.filled(buckets, 0);
      final sum = List.generate(buckets, (_) => [0, 0, 0]);
      var grayCount = 0;
      final graySum = [0, 0, 0];
      for (var i = 0; i + 3 < data.lengthInBytes; i += 4) {
        final a = data.getUint8(i + 3);
        if (a < 200) continue;
        final r = data.getUint8(i);
        final g = data.getUint8(i + 1);
        final b = data.getUint8(i + 2);
        final hsv = HSVColor.fromColor(Color.fromARGB(255, r, g, b));
        if (hsv.saturation >= 0.28 && hsv.value >= 0.15) {
          final k = (hsv.hue ~/ (360 / buckets)) % buckets;
          count[k]++;
          sum[k]
            ..[0] += r
            ..[1] += g
            ..[2] += b;
        } else {
          grayCount++;
          graySum
            ..[0] += r
            ..[1] += g
            ..[2] += b;
        }
      }
      var best = 0;
      for (var k = 1; k < buckets; k++) {
        if (count[k] > count[best]) best = k;
      }
      // A hue needs to be more than a stray anti-aliased edge to speak
      // for the icon; below that the icon is effectively monochrome.
      final total = count.fold(0, (a, b) => a + b) + grayCount;
      if (total > 0 && count[best] >= total * 0.04) {
        result = Color.fromARGB(
          255,
          sum[best][0] ~/ count[best],
          sum[best][1] ~/ count[best],
          sum[best][2] ~/ count[best],
        );
      } else if (grayCount > 0) {
        result = Color.fromARGB(
          255,
          graySum[0] ~/ grayCount,
          graySum[1] ~/ grayCount,
          graySum[2] ~/ grayCount,
        );
      }
    }
  } catch (_) {
    // A broken picture has no color; the caller keeps its own.
  }
  return result;
}

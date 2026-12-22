import 'package:alchemy/ui/cached_image.dart';
import 'package:alchemy/ui/liquid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const EdgeInsets padding = EdgeInsets.only(top: 24, bottom: 24);
  const List<Size> screens = [
    Size(360, 640),
    Size(390, 844),
    Size(412, 915),
    Size(640, 360),
    Size(915, 412),
  ];

  for (final Size screen in screens) {
    test('player goes from the mini bar to the whole screen on $screen', () {
      final PlayerMetrics metrics = PlayerMetrics.of(screen, padding);

      expect(metrics.outline(0).outerRect, rectMoreOrLessEquals(metrics.mini));
      expect(
        metrics.outline(1).outerRect,
        rectMoreOrLessEquals(Offset.zero & screen),
      );
      // Square corners once open, never negative on the way
      expect(metrics.outline(1).tlRadiusX, closeTo(0, 0.001));
      for (double t = 0; t <= 1; t += 0.05) {
        expect(metrics.outline(t).tlRadiusX, greaterThanOrEqualTo(-0.001));
      }
    });

    test('cover fits on $screen', () {
      final PlayerMetrics metrics = PlayerMetrics.of(screen, padding);
      expect(metrics.cover.left, greaterThanOrEqualTo(0));
      expect(metrics.cover.top, greaterThanOrEqualTo(padding.top));
      expect(metrics.cover.right, lessThanOrEqualTo(screen.width));
      expect(metrics.cover.bottom, lessThan(screen.height));
      expect(metrics.cover.width, metrics.cover.height);
    });
  }

  test('covers are requested at the size they are shown', () {
    const String url = 'https://e-cdns-images.dzcdn.net/images/cover/hash/'
        '1000x1000-000000-80-0-0.jpg';
    expect(ImagesDatabase.sizedUrl(url, 264), contains('/264x264-000000'));
    expect(
      ImagesDatabase.sizedUrl('https://example.com/1000x1000-a.jpg', 264),
      'https://example.com/1000x1000-a.jpg',
    );
  });
}

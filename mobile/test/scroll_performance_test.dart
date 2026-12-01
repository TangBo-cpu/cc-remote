import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import '../tool/scroll_performance.dart';

void main() {
  FrameTiming frame({int buildUs = 1000, int rasterUs = 4000}) => FrameTiming(
    vsyncStart: 0,
    buildStart: 0,
    buildFinish: buildUs,
    rasterStart: buildUs,
    rasterFinish: buildUs + rasterUs,
    rasterFinishWallTime: buildUs + rasterUs,
  );

  test('60 Hz cannot satisfy a 120 Hz target even with fast frames', () {
    final result = summarizeScrollSample(
      List.filled(480, frame()),
      elapsedUs: 8000000,
      displayHz: 60,
      targetHz: 120,
    );
    expect(result['budget_ms'], closeTo(8.3333, .0001));
    expect(result['slow_frames'], 0);
    expect(result['display_meets_target'], isFalse);
    expect(result['cadence_meets_target'], isFalse);
    expect(result['within_budget'], isFalse);
  });

  test('120 Hz requires both enough frames and sub-budget UI/raster work', () {
    Map<String, Object> sample(List<FrameTiming> frames) =>
        summarizeScrollSample(
          frames,
          elapsedUs: 8000000,
          displayHz: 119.88,
          targetHz: 120,
        );
    expect(sample(List.filled(960, frame()))['within_budget'], isTrue);
    expect(sample(List.filled(480, frame()))['within_budget'], isFalse);
    expect(sample(List.filled(920, frame()))['cadence_meets_target'], isFalse);
    final frames = List.filled(960, frame());
    frames[0] = frame(buildUs: 9000);
    frames[1] = frame(rasterUs: 9000);
    final slow = sample(frames);
    expect(slow['slow_frames'], 2);
    expect(slow['within_budget'], isFalse);
  });
}

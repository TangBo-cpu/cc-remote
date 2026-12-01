import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cc_remote/chat_surfaces.dart';
import 'package:cc_remote/noto_icon.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

void main() {
  testWidgets('glass shader preserves the center and refracts the rim', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/chat_glass.frag',
      );
      for (final optics in [
        [5.0, 3.5, 0.0, 0.0],
        [14.0, 6.5, 4.8, 0.12],
      ]) {
        for (final radii in [
          [40.0, 40.0, 40.0, 40.0],
          [28.0, 28.0, 0.0, 0.0],
        ]) {
          final sourceRecorder = ui.PictureRecorder();
          final sourceCanvas = Canvas(sourceRecorder);
          for (var x = 0; x < 160; x++) {
            sourceCanvas.drawRect(
              Rect.fromLTWH(x.toDouble(), 0, 1, 80),
              Paint()..color = Color.fromARGB(255, x, 40, 100),
            );
          }
          final sourcePicture = sourceRecorder.endRecording();
          final source = await sourcePicture.toImage(160, 80);
          sourcePicture.dispose();
          final shader = program.fragmentShader()
            ..setFloat(0, 160)
            ..setFloat(1, 80)
            ..setFloat(2, 160)
            ..setFloat(3, 80)
            ..setFloat(8, 0)
            ..setFloat(9, 0)
            ..setFloat(10, 0)
            ..setFloat(11, 0)
            ..setFloat(12, 0)
            ..setFloat(13, 0)
            ..setFloat(14, 1)
            ..setFloat(15, 1)
            ..setFloat(16, optics[0])
            ..setFloat(17, optics[1])
            ..setFloat(18, optics[2])
            ..setFloat(19, optics[3])
            ..setImageSampler(0, source);
          for (var i = 0; i < radii.length; i++) {
            shader.setFloat(4 + i, radii[i]);
          }
          final recorder = ui.PictureRecorder();
          Canvas(recorder).drawRect(
            const Rect.fromLTWH(0, 0, 160, 80),
            Paint()..shader = shader,
          );
          final picture = recorder.endRecording();
          final image = await picture.toImage(160, 80);
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          final center = (40 * 160 + 80) * 4;
          final clearRim = optics[2] > 0;
          if (clearRim) {
            expect(bytes.getUint8(center), closeTo(83, 3));
            expect(bytes.getUint8(center + 1), closeTo(38, 3));
            expect(bytes.getUint8(center + 2), closeTo(106, 3));
          } else {
            expect(bytes.getUint8(center), closeTo(80, 1));
            expect(bytes.getUint8(center + 1), 40);
            expect(bytes.getUint8(center + 2), 100);
          }
          expect(
            bytes.getUint8((40 * 160 + 1) * 4),
            greaterThan(clearRim ? 5 : 4),
          );
          if (clearRim) {
            // Monotonic progression past the outer specular glint band.
            final r8 = bytes.getUint8((40 * 160 + 8) * 4);
            final r12 = bytes.getUint8((40 * 160 + 12) * 4);
            final r16 = bytes.getUint8((40 * 160 + 16) * 4);
            expect(r12, greaterThan(r8));
            expect(r16, greaterThan(r12));
          }
          expect(bytes.getUint8(center + 3), 255);
          image.dispose();
          picture.dispose();
          shader.dispose();
          source.dispose();
        }
      }
    });
  });

  testWidgets('clear-rim shader keeps rim crisp while diffusing the center', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/chat_glass.frag',
      );
      final sourceRecorder = ui.PictureRecorder();
      final sourceCanvas = Canvas(sourceRecorder);
      sourceCanvas.drawRect(
        const Rect.fromLTWH(0, 0, 160, 80),
        Paint()..color = const Color(0xFFFFFFFF),
      );
      // High-contrast vertical stripe at x=80..81 (center) and x=6..7 (near rim).
      sourceCanvas.drawRect(
        const Rect.fromLTWH(80, 0, 2, 80),
        Paint()..color = const Color(0xFF000000),
      );
      sourceCanvas.drawRect(
        const Rect.fromLTWH(6, 0, 2, 80),
        Paint()..color = const Color(0xFF000000),
      );
      final sourcePicture = sourceRecorder.endRecording();
      final source = await sourcePicture.toImage(160, 80);
      sourcePicture.dispose();
      final shader = program.fragmentShader()
        ..setFloat(0, 160)
        ..setFloat(1, 80)
        ..setFloat(2, 160)
        ..setFloat(3, 80)
        ..setFloat(4, 28)
        ..setFloat(5, 28)
        ..setFloat(6, 28)
        ..setFloat(7, 28)
        ..setFloat(8, 0)
        ..setFloat(9, 0)
        ..setFloat(10, 0)
        ..setFloat(11, 0)
        ..setFloat(12, 0)
        ..setFloat(13, 0)
        ..setFloat(14, 1)
        ..setFloat(15, 1)
        ..setFloat(16, 14)
        ..setFloat(17, 6.5)
        ..setFloat(18, 4.8)
        ..setFloat(19, 0.0)
        ..setImageSampler(0, source);
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 160, 80),
        Paint()..shader = shader,
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(160, 80);
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      // Center stripe diffuses across neighbors (lighter than pure black, darker than white).
      final centerOnStripe = bytes.getUint8((40 * 160 + 80) * 4);
      final centerNeighbor = bytes.getUint8((40 * 160 + 82) * 4);
      expect(centerOnStripe, inInclusiveRange(80, 235));
      expect(centerNeighbor, lessThan(250));
      // Outer rim refracts the x=6 stripe cleanly toward x=1..2 without blurring it out.
      final rimSamples = [
        for (var x = 1; x <= 4; x++) bytes.getUint8((40 * 160 + x) * 4),
      ];
      expect(rimSamples.reduce((a, b) => a < b ? a : b), lessThan(120));
      image.dispose();
      picture.dispose();
      shader.dispose();
      source.dispose();
    });
  });

  testWidgets('clear-rim shader adapts edge optics for light and dark tints', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/chat_glass.frag',
      );
      Future<ByteData> renderTint(Color tint) async {
        final sourceRecorder = ui.PictureRecorder();
        Canvas(sourceRecorder).drawRect(
          const Rect.fromLTWH(0, 0, 160, 80),
          Paint()..color = const Color(0xFF808080),
        );
        final sourcePicture = sourceRecorder.endRecording();
        final source = await sourcePicture.toImage(160, 80);
        sourcePicture.dispose();
        final shader = program.fragmentShader()
          ..setFloat(0, 160)
          ..setFloat(1, 80)
          ..setFloat(2, 160)
          ..setFloat(3, 80)
          ..setFloat(4, 28)
          ..setFloat(5, 28)
          ..setFloat(6, 28)
          ..setFloat(7, 28)
          ..setFloat(8, tint.r)
          ..setFloat(9, tint.g)
          ..setFloat(10, tint.b)
          ..setFloat(11, tint.a)
          ..setFloat(12, 0)
          ..setFloat(13, 0)
          ..setFloat(14, 1)
          ..setFloat(15, 1)
          ..setFloat(16, 14)
          ..setFloat(17, 6.5)
          ..setFloat(18, 4.8)
          ..setFloat(19, 0.12)
          ..setImageSampler(0, source);
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawRect(
          const Rect.fromLTWH(0, 0, 160, 80),
          Paint()..shader = shader,
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(160, 80);
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        image.dispose();
        picture.dispose();
        shader.dispose();
        source.dispose();
        return bytes;
      }

      final lightBytes = await renderTint(const Color(0x75FFFFFF));
      final darkBytes = await renderTint(const Color(0x61242424));
      // Light glass stays brighter in the center than dark glass on neutral gray.
      final center = (40 * 160 + 80) * 4;
      expect(lightBytes.getUint8(center), greaterThan(170));
      expect(darkBytes.getUint8(center), lessThan(110));
      // Dark glass gets directional Fresnel rim lift on top edge vs center.
      final topRim = (1 * 160 + 80) * 4;
      expect(darkBytes.getUint8(topRim), greaterThan(darkBytes.getUint8(center)));
    });
  });

  testWidgets('interrupted snapshots stay cached until motion settles', (
    tester,
  ) async {
    final animation = AnimationController(
      vsync: tester,
      duration: AppMotion.standard,
    );
    Widget host({bool reduced = false}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: SnapshotWhileAnimating(
          animation: animation,
          child: const SizedBox(width: 50, height: 50),
        ),
      ),
    );
    await tester.pumpWidget(host());
    final snapshot = tester.widget<SnapshotWidget>(find.byType(SnapshotWidget));
    animation.forward();
    await tester.pump(const Duration(milliseconds: 16));
    expect(snapshot.controller.allowSnapshotting, isTrue);
    animation.value = 1;
    animation.reverse();
    await tester.pump(const Duration(milliseconds: 16));
    expect(snapshot.controller.allowSnapshotting, isTrue);
    await tester.pumpAndSettle();
    expect(snapshot.controller.allowSnapshotting, isFalse);
    animation.forward();
    await tester.pumpWidget(host(reduced: true));
    expect(snapshot.controller.allowSnapshotting, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    animation.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets('moving snapshots preserve the device metrics of their content', (
    tester,
  ) async {
    late double contentRatio;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(devicePixelRatio: 3.5),
          child: SnapshotWhileAnimating(
            child: Builder(
              builder: (context) {
                contentRatio = MediaQuery.devicePixelRatioOf(context);
                return const SizedBox(width: 50, height: 50);
              },
            ),
          ),
        ),
      ),
    );
    expect(contentRatio, 3.5);
    expect(
      MediaQuery.devicePixelRatioOf(
        tester.element(find.byType(SnapshotWidget)),
      ),
      2,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('glass fallback keeps the field mounted and the draft intact', (
    tester,
  ) async {
    final controller = TextEditingController(text: '保留草稿');
    addTearDown(controller.dispose);
    Element? field;
    for (final mode in ['rest', 'scrolling', 'highContrast', 'rest']) {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(highContrast: mode == 'highContrast'),
            child: SignalScrollBlurState(
              scrolling: mode == 'scrolling',
              child: Center(
                child: ChatGlass(
                  shape: const StadiumBorder(),
                  child: SizedBox(
                    width: 300,
                    child: Material(child: TextField(controller: controller)),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final current = tester.element(find.byType(TextField));
      if (field != null) expect(current, same(field));
      field = current;
      expect(controller.text, '保留草稿');
      expect(
        tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
        mode == 'rest',
      );
      final fill = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((w) => w.decoration)
          .whereType<ShapeDecoration>()
          .single;
      expect(fill.color!.a, mode == 'rest' ? lessThan(1) : 1);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'floating glass shares a bounded blur without losing input state',
    (tester) async {
      final controller = TextEditingController(text: '保留草稿');
      final focus = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focus.dispose);
      Element? field;
      for (final brightness in Brightness.values) {
        for (final mode in [
          'rest',
          'scrolling',
          'highContrast',
          'solid',
          'rest',
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: buildSignalConsoleTheme(brightness),
              home: MediaQuery(
                data: MediaQueryData(highContrast: mode == 'highContrast'),
                child: SignalScrollBlurState(
                  scrolling: mode == 'scrolling',
                  child: BackdropGroup(
                    child: Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ChatGlass(
                            shape: const StadiumBorder(),
                            blurWhileScrolling: true,
                            translucent: mode != 'solid',
                            child: const SizedBox(width: 96, height: 48),
                          ),
                          const SizedBox(width: 16),
                          ChatGlass(
                            shape: const StadiumBorder(),
                            blurWhileScrolling: true,
                            translucent: mode != 'solid',
                            fillOpacity: 0.76,
                            child: SizedBox(
                              width: 300,
                              child: Material(
                                color: Colors.transparent,
                                child: TextField(
                                  controller: controller,
                                  focusNode: focus,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          focus.requestFocus();
          await tester.pump();
          final current = tester.element(find.byType(TextField));
          if (field != null) expect(current, same(field));
          field = current;
          expect(controller.text, '保留草稿');
          expect(focus.hasFocus, isTrue);
          final filters = tester
              .widgetList<BackdropFilter>(find.byType(BackdropFilter))
              .toList();
          expect(filters, hasLength(2));
          expect(filters.first.filter, same(filters.last.filter));
          final layers = tester
              .renderObjectList<RenderBackdropFilter>(
                find.byType(BackdropFilter),
              )
              .toList();
          expect(layers.first.backdropKey, isNotNull);
          expect(layers.first.backdropKey, same(layers.last.backdropKey));
          final opaque = mode == 'highContrast' || mode == 'solid';
          expect(filters.every((filter) => filter.enabled), !opaque);
          expect(find.byType(ClipPath), findsNWidgets(2));
          final fills = tester
              .widgetList<DecoratedBox>(find.byType(DecoratedBox))
              .map((box) => box.decoration)
              .whereType<ShapeDecoration>()
              .toList();
          expect(fills.first.color!.a, closeTo(opaque ? 1 : 0.44, 0.001));
          expect(fills.last.color!.a, closeTo(opaque ? 1 : 0.76, 0.001));
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets(
    'bottom veil samples the stationary page through keyboard resizing',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const underlay = Color(0xFF4080C0);
      for (final brightness in Brightness.values) {
        for (final inset in [0.0, 300.0]) {
          final captures = <List<int>>[];
          for (final showVeil in [false, true]) {
            await tester.pumpWidget(
              MaterialApp(
                theme: buildSignalConsoleTheme(brightness),
                themeAnimationDuration: Duration.zero,
                home: RepaintBoundary(
                  key: const ValueKey('capture'),
                  child: ChatBackdrop(
                    child: Padding(
                      padding: EdgeInsets.only(bottom: inset),
                      child: Stack(
                        children: [
                          const Positioned(
                            top: 0,
                            bottom: 0,
                            right: 0,
                            width: 240,
                            child: ColoredBox(color: underlay),
                          ),
                          if (showVeil)
                            const Positioned(
                              bottom: 0,
                              left: 0,
                              right: 0,
                              child: ChatBackdrop(
                                veil: true,
                                child: SizedBox(height: 120),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(const ValueKey('capture')),
            );
            final pixels = <int>[];
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              final bytes = (await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!;
              for (final x in [20, 180, 370]) {
                for (final y in [
                  844 - inset.toInt() - 10,
                  844 - inset.toInt() - 90,
                ]) {
                  final offset = (y * image.width + x) * 4;
                  pixels.addAll(bytes.buffer.asUint8List(offset, 4));
                }
              }
              image.dispose();
            });
            captures.add(pixels);
          }
          for (var i = 0; i < 8; i++) {
            expect(
              (captures[0][i] - captures[1][i]).abs(),
              lessThanOrEqualTo(1),
            );
          }
          final paper = brightness == Brightness.dark
              ? AppPalette.dark.paper
              : AppPalette.light.paper;
          for (var sample = 2; sample < 6; sample++) {
            final alpha = sample.isEven ? 0.142 : 0.013;
            final expected = Color.alphaBlend(
              paper.withValues(alpha: alpha),
              underlay,
            );
            for (final (channel, value) in [
              (0, expected.r),
              (1, expected.g),
              (2, expected.b),
              (3, expected.a),
            ]) {
              expect(
                captures.last[sample * 4 + channel],
                closeTo(value * 255, 1),
              );
            }
          }
        }
      }
    },
  );

  testWidgets('chat line icons retain disabled, danger and filled states', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      final palette = brightness == Brightness.light
          ? AppPalette.light
          : AppPalette.dark;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildSignalConsoleTheme(brightness),
          home: Row(
            children: [
              const SmartIcon(LucideIcons.folder, semanticLabel: '项目'),
              SmartIcon(LucideIcons.folder, color: palette.inactive),
              SmartIcon(
                LucideIcons.shieldAlert,
                color: palette.danger,
                semanticLabel: '完全访问',
              ),
              SmartIcon(LucideIcons.trash2, color: palette.danger),
              SmartIcon(LucideIcons.check, color: palette.onCta),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NotoIcon), findsNothing);
      final folders = tester.widgetList<Icon>(find.byIcon(LucideIcons.folder));
      expect(folders.last.color, palette.inactive);
      expect(
        tester.widget<Icon>(find.byIcon(LucideIcons.shieldAlert)).color,
        palette.danger,
      );
      expect(
        tester.widget<Icon>(find.byIcon(LucideIcons.trash2)).color,
        palette.danger,
      );
      expect(
        tester.widget<Icon>(find.byIcon(LucideIcons.check)).color,
        palette.onCta,
      );
      expect(find.bySemanticsLabel('项目'), findsOneWidget);
      expect(find.bySemanticsLabel('完全访问'), findsOneWidget);
    }
  });
}

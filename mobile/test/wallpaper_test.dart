import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cc_remote/chat_surfaces.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/signal_console_theme.dart';
import 'package:cc_remote/wallpaper_background.dart';
import 'package:cc_remote/wallpaper_preference.dart';
import 'package:cc_remote/wallpaper_renderer.dart';
import 'package:cc_remote/wake_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (const bool.fromEnvironment('CAPTURE_WALLPAPER')) {
      final fonts =
          jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
      for (final entry in fonts.cast<Map>()) {
        final loader = FontLoader(entry['family'] as String);
        for (final font in (entry['fonts'] as List).cast<Map>()) {
          loader.addFont(rootBundle.load(font['asset'] as String));
        }
        await loader.load();
      }
      final font = ByteData.sublistView(
        await File(r'C:\Windows\Fonts\msyh.ttc').readAsBytes(),
      );
      for (final family in ['Ahem', 'Roboto']) {
        await (FontLoader(family)..addFont(Future.value(font))).load();
      }
    }
  });
  late Directory directory;
  late WallpaperStore store;
  late XFile source;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('cc-wallpaper-test-');
    store = WallpaperStore(directory: () async => directory);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 80, 120),
      Paint()..color = Colors.black,
    );
    canvas.drawRect(
      const Rect.fromLTWH(40, 0, 40, 120),
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(const Offset(40, 60), 25, Paint()..color = Colors.blue);
    final picture = recorder.endRecording();
    final image = await picture.toImage(80, 120);
    picture.dispose();
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    image.dispose();
    final file = await File(
      '${directory.path}/source.png',
    ).writeAsBytes(bytes.buffer.asUint8List());
    source = XFile(file.path);
  });
  tearDown(() async => directory.delete(recursive: true));

  for (final fixture in {
    'JPEG':
        '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAACAAIDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAb/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAABgf/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCLAGVxf//Z',
    'WebP':
        'UklGRjwAAABXRUJQVlA4IDAAAADQAQCdASoCAAIAAUAmJaACdLoB+AADsAD+8ut//NgVzXPv9//S4P0uD9Lg/9KQAAA=',
  }.entries) {
    test('static ${fixture.key} imports and renders', () async {
      await File(source.path).writeAsBytes(base64Decode(fixture.value));
      final value = await store.importImage(source);
      expect(value.width, 2);
      expect(value.height, 2);
      final renderer = WallpaperRenderer(store);
      try {
        final image = await renderer.render(
          value,
          const Size(80, 120),
          1,
          Brightness.light,
          framing: true,
        );
        image?.dispose();
        expect(image, isNotNull);
      } finally {
        renderer.dispose();
      }
    });
  }

  for (final fixture in {
    'PNG':
        'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACGFjVEwAAAACAAAAAPONk3AAAAAaZmNUTAAAAAAAAAACAAAAAgAAAAAAAAAAAAEACgAA6FTcAAAAABBJREFUeJxj/M8AAkxgkgEADR0BA4LJcf8AAAAaZmNUTAAAAAEAAAACAAAAAgAAAAAAAAAAAAEACgAAcyc21AAAABZmZEFUAAAAAnicY2Rg+M/AwMDEAAYACx8BAyVgX34AAAAASUVORK5CYII=',
    'WebP':
        'UklGRsQAAABXRUJQVlA4WAoAAAACAAAAAQAAAQAAQU5JTQYAAAAAAAAAAABBTk1GSgAAAAAAAAAAAAEAAAEAAGQAAAJWUDggMgAAADABAJ0BKgIAAgABQCYloAADcAD+8ut///mwP/bz/wR6Af//0uD//pcH//S4P/SkAAAAQU5NRkYAAAAAAAAAAAABAAABAABkAAAAVlA4IC4AAAA0AQCdASoCAAIAAAAmJaAAA3AA/vtV4///S4P/+lwf/9Lg/9Lg//rV5Vesq6AA',
  }.entries) {
    test('animated ${fixture.key} is rejected on import and restore', () async {
      final previous = await store.importImage(source);
      await store.save(previous);
      final bytes = base64Decode(fixture.value);
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        expect(codec.frameCount, 2);
      } finally {
        codec.dispose();
      }
      await File(source.path).writeAsBytes(bytes);
      await expectLater(
        store.importImage(source, previous: previous),
        throwsA(
          isA<WallpaperImportException>().having(
            (error) => error.message,
            'message',
            '不支持动图，请选择静态图片',
          ),
        ),
      );
      expect((await store.load())!.file, previous.file);
      expect(
        await directory.list().where((f) => f.path.endsWith('.img')).length,
        1,
      );

      const saved = WallpaperPreference(
        file: 'wallpaper_1_1.img',
        width: 2,
        height: 2,
      );
      await (await store.fileFor(saved)).writeAsBytes(bytes);
      await store.save(saved);
      final renderer = WallpaperRenderer(store);
      try {
        final image = await renderer.render(
          (await store.load())!,
          const Size(80, 120),
          1,
          Brightness.light,
        );
        image?.dispose();
        expect(image, isNull);
        expect(renderer.decodes, 0);
      } finally {
        renderer.dispose();
      }
    });
  }

  test(
    'import owns a validated copy and preference survives default and restart',
    () async {
      final value = await store.importImage(source);
      expect(value.width, 80);
      expect(value.height, 120);
      final controller = WallpaperController(store);
      await controller.apply(
        value.copyWith(zoom: 2, x: 0.5, lighten: 0.4, dim: 0.8),
      );
      await File(source.path).delete();
      final restored = await store.load();
      expect(restored!.zoom, 2);
      expect(restored.lighten, 0.4);
      expect(restored.dim, 0.8);
      await controller.apply(restored.copyWith(enabled: false));
      expect((await store.load())!.enabled, isFalse);
      expect(await (await store.fileFor(restored)).exists(), isTrue);
      await controller.apply(restored.copyWith(enabled: true));
      final next = WallpaperController(store);
      await next.initialize();
      expect(next.value!.file, restored.file);
      controller.dispose();
      next.dispose();
    },
  );

  test(
    'bad imports leave no copies and malformed preferences fall back',
    () async {
      for (final bytes in [
        <int>[1, 2, 3],
        <int>[137, 80, 78, 71, 13, 10, 26, 10],
      ]) {
        await File(source.path).writeAsBytes(bytes);
        await expectLater(
          store.importImage(source),
          throwsA(isA<WallpaperImportException>()),
        );
      }
      expect(
        await directory.list().where((f) => f.path.endsWith('.img')).length,
        0,
      );
      final huge = await File(
        '${directory.path}/huge.png',
      ).open(mode: FileMode.write);
      await huge.truncate(WallpaperStore.maxBytes + 1);
      await huge.close();
      await expectLater(
        store.importImage(XFile('${directory.path}/huge.png')),
        throwsA(isA<WallpaperImportException>()),
      );
      await store.storage.write(key: WallpaperStore.key, value: '{broken');
      expect(await store.load(), isNull);
      expect(
        WallpaperPreference.fromJson({
          'file': '../source.png',
          'width': 80,
          'height': 120,
        }),
        isNull,
      );
      final absent = const WallpaperPreference(
        file: 'wallpaper_1_1.img',
        width: 80,
        height: 120,
      );
      await store.storage.write(
        key: WallpaperStore.key,
        value: jsonEncode(absent.toJson()),
      );
      expect(await store.load(), isNull);
      final clamped = WallpaperPreference.fromJson({
        ...absent.toJson(),
        'zoom': 200,
        'dim': -2,
      })!;
      expect(clamped.zoom, 5);
      expect(clamped.dim, 0);
    },
  );

  test(
    'save failure and replacement keep the previous image until restart',
    () async {
      final failing = _FailingStore(directory);
      final first = await failing.importImage(source);
      final second = await failing.importImage(source);
      final controller = WallpaperController(failing);
      await controller.apply(first);
      failing.fail = true;
      await expectLater(controller.apply(second), throwsStateError);
      expect(controller.value, same(first));
      expect((await failing.load())!.file, first.file);
      expect(await (await failing.fileFor(first)).exists(), isTrue);
      failing.fail = false;
      await controller.apply(second);
      expect(await (await failing.fileFor(first)).exists(), isTrue);
      expect(await (await failing.fileFor(second)).exists(), isTrue);
      expect(await File(source.path).exists(), isTrue);
      controller.dispose();
    },
  );

  test(
    'restart preserves whichever replacement reached durable storage',
    () async {
      final controller = WallpaperController(store);
      final versions = <WallpaperPreference>[];
      for (var i = 0; i < 3; i++) {
        final next = await store.importImage(source);
        versions.add(next);
        await controller.apply(next);
      }
      controller.dispose();
      final warm = WallpaperController(
        WallpaperStore(directory: () async => directory),
      );
      await warm.initialize();
      warm.dispose();
      for (final value in versions) {
        expect(await (await store.fileFor(value)).exists(), isTrue);
      }

      for (var committed = 0; committed < versions.length; committed++) {
        final cold = await Directory(
          '${directory.path}/restart-$committed',
        ).create();
        for (final value in versions) {
          await (await store.fileFor(value)).copy('${cold.path}/${value.file}');
        }
        final unrelated = await File(
          source.path,
        ).copy('${cold.path}/notes.img');
        final nested = await Directory('${cold.path}/archive').create();
        final archived = await File(
          source.path,
        ).copy('${nested.path}/wallpaper_1_1.img');
        // 模拟进程退出：内存中的新配置丢失，只恢复已经落盘的版本。
        FlutterSecureStorage.setMockInitialValues({
          WallpaperStore.key: jsonEncode(
            versions[committed].copyWith(enabled: false).toJson(),
          ),
        });
        final restartedStore = WallpaperStore(directory: () async => cold);
        final restarted = WallpaperController(restartedStore);
        await restarted.initialize();
        expect(restarted.value!.file, versions[committed].file);
        expect(restarted.value!.enabled, isFalse);
        for (var i = 0; i < versions.length; i++) {
          expect(
            await (await restartedStore.fileFor(versions[i])).exists(),
            i == committed,
          );
        }
        expect(await unrelated.exists(), isTrue);
        expect(await archived.exists(), isTrue);
        restarted.dispose();
      }
    },
  );

  test('unreadable startup preference does not delete saved images', () async {
    final file = await File(
      source.path,
    ).copy('${directory.path}/wallpaper_1_1.img');
    FlutterSecureStorage.setMockInitialValues({WallpaperStore.key: '{broken'});
    final controller = WallpaperController(store);
    await controller.initialize();
    expect(controller.value, isNull);
    expect(await file.exists(), isTrue);
    controller.dispose();
  });

  test('late initialization cannot overwrite an applied preference', () async {
    final delayed = _DelayedStore(directory);
    const previous = WallpaperPreference(
      file: 'wallpaper_1_1.img',
      width: 80,
      height: 120,
    );
    await File(source.path).copy((await delayed.fileFor(previous)).path);
    final controller = WallpaperController(delayed);
    final initializing = controller.initialize();
    final value = await delayed.importImage(source);
    await controller.apply(value);
    delayed.loaded.complete(previous);
    await initializing;
    expect(controller.value, same(value));
    expect(await (await delayed.fileFor(previous)).exists(), isTrue);
    expect(await (await delayed.fileFor(value)).exists(), isTrue);
    controller.dispose();
  });

  test(
    'crop remains in the picture for portrait, landscape and maximum zoom',
    () {
      const value = WallpaperPreference(
        file: 'wallpaper_1_1.img',
        width: 1200,
        height: 800,
      );
      for (final screen in [const Size(390, 844), const Size(844, 390)]) {
        for (final zoom in [1.0, 5.0]) {
          for (final align in [-1.0, 0.0, 1.0]) {
            final crop = value
                .copyWith(zoom: zoom, x: align, y: align)
                .crop(const Size(1200, 800), screen);
            expect(crop.left, greaterThanOrEqualTo(0));
            expect(crop.top, greaterThanOrEqualTo(0));
            expect(crop.right, lessThanOrEqualTo(1200.001));
            expect(crop.bottom, lessThanOrEqualTo(800.001));
            expect(
              crop.width / crop.height,
              closeTo(screen.aspectRatio, 0.001),
            );
          }
        }
      }
    },
  );

  test(
    'rendered pixels protect text and inline code in both modes and reuse decode',
    () async {
      final value = await store.importImage(source);
      final renderer = WallpaperRenderer(store);
      for (final brightness in Brightness.values) {
        final p = AppPalette.forWallpaper(brightness);
        final image = await renderer.render(
          value.copyWith(blur: 0, lighten: 0, dim: 0),
          const Size(80, 120),
          1,
          p.brightness,
        );
        expect(image, isNotNull);
        final bytes = (await image!.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!.buffer.asUint8List();
        for (var i = 0; i < bytes.length; i += 4) {
          final bg = Color.fromARGB(255, bytes[i], bytes[i + 1], bytes[i + 2]);
          for (final fg in wallpaperTextColors(p)) {
            expect(wallpaperContrast(fg, bg), greaterThanOrEqualTo(4.5));
          }
          final inline = Color.alphaBlend(p.inlineCodeBackground, bg);
          for (final fg in [p.inlineCodeForeground, p.link]) {
            expect(wallpaperContrast(fg, inline), greaterThanOrEqualTo(4.5));
          }
        }
        image.dispose();
      }
      expect(renderer.decodes, 1);
      renderer.dispose();
    },
  );

  for (final brightness in Brightness.values) {
    test(
      'default ${brightness.name} wallpaper preserves image detail',
      () async {
        final value = await store.importImage(source);
        final renderer = WallpaperRenderer(store);
        addTearDown(renderer.dispose);
        for (final tone in [value, value.copyWith(lighten: 1, dim: 1)]) {
          final image = (await renderer.render(
            tone,
            const Size(80, 120),
            1,
            brightness,
          ))!;
          try {
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            final left = bytes.getUint8((10 * 80 + 5) * 4);
            final right = bytes.getUint8((10 * 80 + 74) * 4);
            expect(right - left, greaterThanOrEqualTo(tone == value ? 55 : 48));
          } finally {
            image.dispose();
          }
        }
      },
    );
  }

  testWidgets(
    'wallpaper and bottom veil stay aligned across keyboard changes',
    (tester) async {
      final value = (await tester.runAsync(() => store.importImage(source)))!;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final brightness in Brightness.values) {
        for (final inset in [0.0, 300.0]) {
          final captures = <List<int>>[];
          for (final veil in [false, true]) {
            await tester.pumpWidget(
              MaterialApp(
                theme: buildSignalConsoleTheme(brightness),
                home: RepaintBoundary(
                  key: const ValueKey('capture'),
                  child: WallpaperBackground(
                    wallpaper: value,
                    store: store,
                    child: Padding(
                      padding: EdgeInsets.only(bottom: inset),
                      child: Stack(
                        children: [
                          const Positioned.fill(child: SizedBox.expand()),
                          if (veil)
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
            await _finishRender(tester);
            expect(
              tester
                  .widget<ChatBackdrop>(
                    find.byKey(const ValueKey('chat-background-layer')),
                  )
                  .picture,
              isNotNull,
            );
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
                for (final y in [834 - inset.toInt(), 754 - inset.toInt()]) {
                  pixels.addAll(
                    bytes.buffer.asUint8List((y * image.width + x) * 4, 4),
                  );
                }
              }
              image.dispose();
            });
            captures.add(pixels);
          }
          for (var i = 0; i < captures[0].length; i++) {
            expect(
              (captures[0][i] - captures[1][i]).abs(),
              lessThanOrEqualTo(1),
            );
          }
        }
      }
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(highContrast: true),
            child: WallpaperBackground(
              wallpaper: value,
              store: store,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await _finishRender(tester);
      expect(
        tester
            .widget<ChatBackdrop>(
              find.byKey(const ValueKey('chat-background-layer')),
            )
            .picture,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
      await _finishRender(tester);
    },
  );

  testWidgets(
    'editor and preview fit both themes, small screens and large text',
    (tester) async {
      final value = (await tester.runAsync(() => store.importImage(source)))!;
      final controller = WallpaperController(store);
      await tester.runAsync(() => controller.apply(value));
      addTearDown(controller.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final size in [
        const Size(390, 844),
        const Size(320, 568),
        const Size(568, 320),
        const Size(844, 390),
      ]) {
        for (final brightness in Brightness.values) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey((size, brightness)),
              theme: buildSignalConsoleTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(size.width == 320 ? 1.6 : 1),
                ),
                child: RepaintBoundary(
                  key: const ValueKey('wallpaper-capture'),
                  child: child!,
                ),
              ),
              home: WallpaperSettingsPage(controller: controller),
            ),
          );
          await _finishRender(tester);
          expect(tester.takeException(), isNull);
          final thumbnails = find.byType(WallpaperBackground);
          expect(thumbnails, findsNWidgets(2));
          for (final thumbnail in thumbnails.evaluate()) {
            final renderedSize = (thumbnail.renderObject! as RenderBox).size;
            expect(renderedSize.aspectRatio, closeTo(size.aspectRatio, 0.001));
            expect(renderedSize.height, lessThanOrEqualTo(180));
          }
          final beforeSelection = tester.getSize(thumbnails.last);
          await tester.tap(find.text('默认'));
          await _finishRender(tester);
          expect(tester.getSize(thumbnails.last), beforeSelection);
          await tester.tap(find.text('自定义'));
          await _finishRender(tester);
          if (size.width == 390) {
            expect(find.byType(WakeSlider), findsNWidgets(2));
            await _capture(tester, 'settings-${brightness.name}');
            if (const bool.fromEnvironment('CAPTURE_WALLPAPER')) {
              final rect = tester.getRect(find.byType(Slider).first);
              Offset at(double v) => Offset(
                rect.left + 12 + (rect.width - 24) * v,
                rect.center.dy,
              );
              await tester.tapAt(at(0.2));
              await _finishRender(tester);
              final gesture = await tester.startGesture(at(0.2));
              for (var frame = 0; frame < 40; frame++) {
                if (frame < 12) {
                  await gesture.moveTo(
                    at(0.2 + frame / 11 * 0.6),
                    timeStamp: Duration(milliseconds: frame * 16),
                  );
                } else if (frame == 12) {
                  await gesture.up();
                }
                await tester.pump(const Duration(milliseconds: 16));
                await _capture(tester, 'wake-${brightness.name}-$frame');
              }
              await _finishRender(tester);
            }
          }
          await tester.scrollUntilVisible(find.text('调整位置'), 200);
          await tester.tap(find.text('调整位置'));
          await _finishRender(tester);
          expect(tester.takeException(), isNull);
          if (size.width == 390) {
            await _capture(tester, 'framing-${brightness.name}');
          }
          await tester.tap(find.text('完成'));
          await _finishRender(tester);
          await tester.scrollUntilVisible(find.text('全屏预览'), 200);
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('全屏预览'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('全屏预览'));
          await _finishRender(tester);
          expect(find.text('背景预览'), findsNWidgets(2));
          expect(
            tester.widget<Text>(find.text('查看文件')).style?.color,
            AppPalette.forWallpaper(brightness).messageLink,
          );
          expect(tester.takeException(), isNull);
          if (size.width == 390) {
            await _capture(tester, 'preview-${brightness.name}');
          }
          await tester.pumpWidget(const SizedBox());
          await _finishRender(tester);
        }
      }
    },
  );

  testWidgets(
    'settings cancel discards import; apply preserves session and draft',
    (tester) async {
      await tester.pumpWidget(
        CcRemoteApp(enableCamera: false, demoMode: true, wallpaperStore: store),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('连接这台电脑'));
      await tester.pumpAndSettle();
      final shell = tester.state(find.byType(DemoShell));
      final chat = tester.widget<ChatScreen>(find.byType(ChatScreen));
      final initialPalette = AppPalette.of(
        tester.element(find.byType(ChatScreen)),
      );
      await tester.enterText(find.byType(TextField), '保留草稿');
      final context = tester.element(find.byType(ChatScreen));
      final controller = WallpaperScope.maybeOf(context)!;
      Future<void> open() async {
        unawaited(
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => WallpaperSettingsPage(
                controller: controller,
                pickImage: () async => source,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open();
      await tester.tap(find.text('自定义'));
      await _finishRender(tester);
      expect(find.text('调整位置'), findsOneWidget);
      expect(controller.value, isNull);
      await tester.pageBack();
      await _finishRender(tester);
      expect(
        await tester.runAsync(
          () => directory.list().where((f) => f.path.endsWith('.img')).length,
        ),
        0,
      );
      await open();
      await tester.tap(find.text('自定义'));
      await _finishRender(tester);
      final blur = tester.getRect(find.byType(Slider).first);
      await tester.tapAt(
        Offset(blur.left + 12 + (blur.width - 24) * 0.7, blur.center.dy),
      );
      await _finishRender(tester);
      expect(controller.value, isNull);
      await tester.tap(find.text('应用'));
      await _finishRender(tester);
      expect(controller.value, isNotNull);
      expect(controller.value!.blur, closeTo(0.7, 0.01));
      expect(tester.state(find.byType(DemoShell)), same(shell));
      expect(
        AppPalette.of(tester.element(find.byType(ChatScreen))),
        same(AppPalette.forWallpaper(initialPalette.brightness)),
      );
      final after = tester.widget<ChatScreen>(find.byType(ChatScreen));
      expect(after.activeSessionId, chat.activeSessionId);
      expect(after.promptController.text, '保留草稿');
      await tester.pumpWidget(const SizedBox());
      await _finishRender(tester);
    },
  );

  testWidgets(
    'closing the app during save does not delete the committed image',
    (tester) async {
      final pending = _PendingWriteStore(directory);
      final controller = WallpaperController(pending);
      await tester.pumpWidget(
        MaterialApp(
          home: WallpaperSettingsPage(
            controller: controller,
            pickImage: () async => source,
          ),
        ),
      );
      await tester.tap(find.text('自定义'));
      await _finishRender(tester);
      await tester.tap(find.text('应用'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      pending.ready.complete();
      await _finishRender(tester);
      final saved = await tester.runAsync(pending.load);
      expect(saved, isNotNull);
      expect(
        await tester.runAsync(
          () async => (await pending.fileFor(saved!)).exists(),
        ),
        isTrue,
      );
    },
  );
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('CAPTURE_WALLPAPER')) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('wallpaper-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final output = await Directory(
      'build/wallpaper-preview',
    ).create(recursive: true);
    await File(
      '${output.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
  });
}

Future<void> _finishRender(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
  }
  await tester.pumpAndSettle();
}

class _FailingStore extends WallpaperStore {
  _FailingStore(Directory dir) : super(directory: () async => dir);
  bool fail = false;
  @override
  Future<void> save(WallpaperPreference? value) async {
    if (fail) throw StateError('disk full');
    await super.save(value);
  }
}

class _DelayedStore extends WallpaperStore {
  _DelayedStore(Directory dir) : super(directory: () async => dir);
  final loaded = Completer<WallpaperPreference?>();
  @override
  Future<WallpaperPreference?> load() => loaded.future;
}

class _PendingWriteStore extends WallpaperStore {
  _PendingWriteStore(Directory dir) : super(directory: () async => dir);
  final ready = Completer<void>();
  @override
  Future<void> save(WallpaperPreference? value) async {
    await ready.future;
    await super.save(value);
  }
}

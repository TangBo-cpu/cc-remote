import 'package:cc_remote/data/remote_models.dart';
import 'package:cc_remote/main.dart';
import 'package:cc_remote/tick_rail.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _header = 100.0;
const _track = ValueKey('tick-rail-track');
const _preview = ValueKey('tick-rail-preview');
const _transcript = ValueKey('transcript-list');

List<TranscriptMessage> _turns(int count) => [
  for (var i = 0; i < count; i++) ...[
    TranscriptMessage.user('Question ${i + 1}'),
    TranscriptMessage.assistant('Answer ${i + 1}\n\n${'Paragraph.\n\n' * 12}'),
  ],
];

Widget _host(
  List<TranscriptMessage> messages, {
  bool reduced = false,
  int start = 0,
}) => MaterialApp(
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(
        disableAnimations: reduced,
        highContrast: reduced,
        textScaler: const TextScaler.linear(2),
        systemGestureInsets: const EdgeInsets.only(right: 24),
      ),
      child: TranscriptView(
        messages: messages,
        messageStart: start,
        connected: true,
        topPadding: _header,
        contentPadding: 20,
        railBottomPadding: const AlwaysStoppedAnimation(180.0),
        pendingPermissions: const [],
        respondingPermissionIds: const {},
        onFillPrompt: (_) {},
        onReconnect: () {},
        onPermissionAllow: (_) {},
        onPermissionDeny: (_) {},
      ),
    ),
  ),
);

ScrollController _controller(WidgetTester tester) =>
    tester.widget<CustomScrollView>(find.byKey(_transcript)).controller!;

String _position(WidgetTester tester) =>
    tester.getSemantics(find.bySemanticsLabel('对话轮次')).getSemanticsData().value;

Future<void> _toEdge(WidgetTester tester, {required bool bottom}) async {
  final controller = _controller(tester);
  for (var attempt = 0; attempt < 8; attempt++) {
    controller.jumpTo(
      bottom
          ? controller.position.maxScrollExtent
          : controller.position.minScrollExtent,
    );
    await tester.pumpAndSettle();
    if ((bottom
            ? controller.position.extentAfter
            : controller.position.extentBefore) <
        1) {
      return;
    }
  }
}

void main() {
  testWidgets('shows at four loaded user turns and tracks the reading row', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final messages = _turns(6);
    await tester.pumpWidget(_host(messages.sublist(6), start: 6));
    await tester.pumpAndSettle();
    expect(find.byType(TickRail), findsNothing);
    await tester.pumpWidget(_host(messages.sublist(4), start: 4));
    await tester.pumpAndSettle();
    expect(find.byType(TickRail), findsOneWidget);
    await _toEdge(tester, bottom: false);
    expect(_position(tester), '第 1 轮，共 4 轮');
    await _toEdge(tester, bottom: true);
    expect(_position(tester), '第 4 轮，共 4 轮');
    final track = tester.getRect(find.byKey(_track));
    expect(track.height, greaterThanOrEqualTo(48));
    expect(track.width, 32);
    expect(track.right, 800 - 24);
    expect(tester.getSemantics(find.bySemanticsLabel('对话轮次')).rect.width, 48);
    expect(track.top, greaterThan(_header));
    expect(track.bottom, lessThan(600 - 180));
    semantics.dispose();
  });

  testWidgets('scrubs a glass preview and jumps below the header on release', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final haptics = <Object?>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(_host(_turns(6)));
    await tester.pumpAndSettle();
    await _toEdge(tester, bottom: true);
    final track = tester.getRect(find.byKey(_track));
    final initialOffset = _controller(tester).offset;
    final drag = await tester.startGesture(
      Offset(track.center.dx, track.bottom - 9),
    );
    await drag.moveTo(Offset(track.center.dx, track.top + 9));
    await tester.pump();
    expect(find.text('第 1 轮 · Question 1'), findsOneWidget);
    expect(haptics, contains('HapticFeedbackType.selectionClick'));
    expect(_controller(tester).offset, initialOffset);
    final preview = tester.getRect(find.byKey(_preview));
    expect(preview.left, greaterThanOrEqualTo(0));
    expect(preview.right, lessThan(track.left));
    expect(preview.top, greaterThanOrEqualTo(_header));
    expect(preview.bottom, lessThanOrEqualTo(600 - 180));
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.byKey(_preview), findsNothing);
    expect(_position(tester), '第 1 轮，共 6 轮');
    expect(
      tester.getTopLeft(find.text('Question 1')).dy,
      greaterThanOrEqualTo(_header),
    );
    semantics.dispose();
  });

  testWidgets('dragging the right edge of a message scrolls the transcript', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_turns(6)));
    await tester.pumpAndSettle();
    await _toEdge(tester, bottom: false);
    final controller = _controller(tester);
    final before = controller.offset;
    final message = tester.getRect(find.byType(MessageBlock).first);
    final track = tester.getRect(find.byKey(_track));
    expect(track.left, greaterThanOrEqualTo(message.right));
    final drag = await tester.startGesture(
      Offset(message.right - 12, track.center.dy),
    );
    await drag.moveBy(const Offset(0, -30));
    await drag.moveBy(const Offset(0, -45));
    await tester.pump();
    expect(find.byKey(_preview), findsNothing);
    final during = controller.offset;
    expect(during, greaterThan(before));
    await drag.up();
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThanOrEqualTo(during));
  });

  testWidgets('dense rails space painted marks and still select every turn', (
    tester,
  ) async {
    int? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 320,
            child: TickRail(
              anchors: [
                for (var i = 0; i < 100; i++) (messageIndex: i, text: '$i'),
              ],
              current: 0,
              onSelect: (index) => selected = index,
            ),
          ),
        ),
      ),
    );
    final marks = find.descendant(
      of: find.byType(TickRail),
      matching: find.byType(CustomPaint),
    );
    expect(marks, paintsExactlyCountTimes(#drawLine, 50));
    final track = tester.getRect(find.byKey(_track));
    await tester.tapAt(Offset(track.center.dx, track.bottom - 9));
    expect(selected, 99);
    Focus.of(tester.element(find.byKey(_track))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(selected, 1);
  });

  testWidgets('reduced motion taps directly to a laid-out turn', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_turns(5), reduced: true));
    await tester.pumpAndSettle();
    await _toEdge(tester, bottom: false);
    final controller = _controller(tester);
    controller.jumpTo(controller.offset + 80);
    await tester.pumpAndSettle();
    final before = controller.offset;
    final track = tester.getRect(find.byKey(_track));
    await tester.tapAt(Offset(track.center.dx, track.top + 9));
    expect(controller.offset, lessThan(before));
    expect(controller.position.isScrollingNotifier.value, isFalse);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Question 1')).dy,
      greaterThanOrEqualTo(_header),
    );
  });
}

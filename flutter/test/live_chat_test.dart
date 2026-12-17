import 'package:dash_chat_2/dash_chat_2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/live_chat.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late FocusNode input;
  late TextEditingController draft;
  late LiveChatController chat;
  late bool blocked;
  late List<String> sent;

  setUp(() {
    input = FocusNode();
    draft = TextEditingController();
    blocked = false;
    sent = [];
    chat = LiveChatController(
      inputNode: input,
      blockRemoteInput: (value) => blocked = value,
    );
  });

  tearDown(() {
    chat.dispose();
    input.dispose();
    draft.dispose();
  });

  Widget viewer({double width = 800}) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const Focus(autofocus: true, child: Text('Video')),
                LiveChatSidebar(
                  controller: chat,
                  translate: (key) => key,
                  chatBuilder: (_) => DashChat(
                    currentUser: ChatUser(id: 'viewer'),
                    messages: const [],
                    inputOptions:
                        InputOptions(focusNode: input, textController: draft),
                    onSend: (message) => sent.add(message.text),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  testWidgets(
      'Incoming messages leave focus on video until the viewer opens chat',
      (tester) async {
    await tester.pumpWidget(viewer());
    await tester.pumpAndSettle();
    expect(find.byType(Badge), findsNothing);
    chat.receive();
    chat.receive();
    await tester.pumpAndSettle();
    expect(find.byType(Badge), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(Focus.of(tester.element(find.text('Video'))).hasFocus, isTrue);
    expect(blocked, isFalse);

    // The session survives a replacement of the remote image overlay.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(viewer());
    await tester.tap(find.byTooltip('Text chat'));
    await tester.pumpAndSettle();
    expect(input.hasFocus, isTrue);
    expect(blocked, isTrue);
    chat.receive();
    await tester.pump();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(Badge), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(blocked, isFalse);
  });

  testWidgets('Folding preserves a draft without sending it', (tester) async {
    await tester.pumpWidget(viewer());
    chat.toggle();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Still watching');
    chat.toggle();
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    expect(input.hasFocus, isFalse);
    chat.toggle();
    await tester.pumpAndSettle();
    expect(find.text('Still watching'), findsOneWidget);
    expect(input.hasFocus, isTrue);
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(sent, ['Still watching']);
  });

  testWidgets('The panel stays at the right edge and fits a narrow session',
      (tester) async {
    await tester.pumpWidget(viewer());
    chat.toggle();
    await tester.pumpAndSettle();
    final panel = find.byType(DashChat);
    expect(tester.getRect(panel).right, 800);
    expect(tester.getRect(panel).left, greaterThan(400));
    await tester.pumpWidget(viewer(width: 250));
    await tester.pumpAndSettle();
    expect(tester.getRect(panel).right, 250);
    expect(tester.takeException(), isNull);
  });
}

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/desktop/widgets/pair_studio.dart';

void main() {
  String clipboard = '';
  int copies = 0;
  Map<String, dynamic>? view;
  final writes = <Map<String, dynamic>>[];
  final launches = <String>[];
  const share = 'RS2.test.opaque';
  const reply = 'RA2.response';

  Future<void> show(WidgetTester tester) async {
    clipboard = '';
    copies = 0;
    writes.clear();
    launches.clear();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': clipboard};
      if (call.method == 'Clipboard.setData') {
        copies++;
        clipboard = call.arguments['text'];
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PairStudio(
      read: () async => jsonEncode(view),
      write: (raw) async {
        final cmd = jsonDecode(raw) as Map<String, dynamic>;
        writes.add(cmd);
        switch (cmd['op']) {
          case 'host':
          case 'join':
            view = {'id': 'a', 'phase': 'gather', 'host': cmd['op'] == 'host'};
            break;
          case 'answer':
            if (cmd['answer'] != reply) throw Exception('wrong reply');
            view = {'id': 'a', 'phase': 'done'};
            break;
          case 'cancel':
            view = null;
            break;
          default:
            fail('Unexpected command');
        }
      },
      onReady: launches.add,
      chinese: true,
    ))));
    await tester.pump();
    await tester.pump();
  }

  Future<void> tick(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  testWidgets(
      'One creation copies once, host paste starts without a confirmation',
      (tester) async {
    view = null;
    await show(tester);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.textContaining(RegExp('WEBRTC|STUN|P2P|端到端|中继|安全码|配对密钥')),
        findsNothing);
    await tester.tap(find.text('生成并复制分享密钥'));
    await tick(tester);
    expect(copies, 0);
    view = {'phase': 'invite', 'packet': share, 'id': 'a'};
    await tick(tester);
    expect(clipboard, share);
    clipboard = reply;
    await tick(tester);
    expect(copies, 1);
    expect(clipboard, reply);
    expect(find.textContaining('仅当房主仍显示'), findsNothing);
    await tester.tap(find.text('粘贴'));
    await tick(tester);
    expect(writes.map((e) => e['op']), ['host', 'answer']);
    expect(writes.last['answer'], reply);
    expect(find.text('返回首页'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'Pasting the key creates and copies one response, then opens one viewer',
      (tester) async {
    view = null;
    await show(tester);
    await tester.enterText(find.byType(TextField), '  $share ');
    await tick(tester);
    expect(writes.single['op'], 'join');
    expect(writes.single['invite'], share);
    expect(writes.single.containsKey('key'), isFalse);
    view = {'id': 'a', 'phase': 'answer', 'packet': reply};
    await tick(tester);
    await tick(tester);
    expect(clipboard, reply);
    expect(find.textContaining('仅当房主仍显示'), findsOneWidget);
    expect(copies, 1);
    view = {'id': 'a', 'phase': 'ready', 'peer': 'viewer'};
    await tick(tester);
    await tick(tester);
    expect(launches, ['viewer']);
    expect(writes.length, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Automatic return opens the viewer without copying a reply',
      (tester) async {
    view = null;
    await show(tester);
    clipboard = share;
    await tester.tap(find.text('粘贴'));
    await tick(tester);
    view = {'id': 'a', 'phase': 'connecting'};
    await tick(tester);
    expect(find.text('复制应答'), findsNothing);
    view = {'id': 'a', 'phase': 'ready', 'peer': 'live'};
    await tick(tester);
    await tick(tester);
    expect(clipboard, share);
    expect(copies, 0);
    expect(writes.single['op'], 'join');
    expect(launches, ['live']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'Restoring an invite never reads the clipboard or starts a stream; bad replies allow retry',
      (tester) async {
    view = {'id': 'a', 'phase': 'invite', 'packet': share};
    await show(tester);
    clipboard = reply;
    await tick(tester);
    expect(copies, 0);
    expect(writes, isEmpty);
    await tester.enterText(find.byType(TextField), share);
    await tick(tester);
    expect(writes, isEmpty);
    await tester.enterText(find.byType(TextField), 'RA2.invalid');
    await tick(tester);
    expect(find.textContaining('应答无效'), findsOneWidget);
    expect(find.text('撤销密钥'), findsOneWidget);
    await tester.tap(find.text('撤销密钥'));
    await tick(tester);
    expect(writes.last['op'], 'cancel');
    expect(find.text('生成并复制分享密钥'), findsOneWidget);
    expect(launches, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}

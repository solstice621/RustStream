import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/desktop/widgets/pair_studio.dart';

void main() {
  testWidgets('No viewer window until the matching handshake is approved once',
      (tester) async {
    var phase = 'idle';
    final launches = <String>[];
    final commands = <String>[];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PairStudio(
      read: () async => jsonEncode({
        'phase': phase,
        'id': 'job',
        'peer': 'viewer',
        'code': '12345678',
        'expires': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 30
      }),
      write: (raw) async {
        final cmd = jsonDecode(raw);
        commands.add(cmd['op']);
        if (cmd['op'] == 'join') {
          expect(cmd['invite'], 'offer');
          expect(cmd['key'], 'secret');
          phase = 'answer';
        } else if (cmd['op'] == 'confirm') {
          expect(cmd['code'], '12345678');
          phase = 'waiting';
        }
      },
      chinese: true,
      onReady: launches.add,
    ))));
    await tester.pump();
    await tester.tap(find.text('加入直播'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, 'offer');
    await tester.enterText(find.byType(TextField).last, 'secret');
    await tester.tap(find.text('生成应答'));
    await tester.pump();
    await tester.pump();
    expect(find.text('复制应答'), findsOneWidget);
    phase = 'verify';
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('1234  5678'), findsOneWidget);
    await tester.tap(find.text('一致，确认观看'));
    await tester.pump();
    expect(commands, ['join', 'confirm']);
    expect(launches, isEmpty);
    phase = 'ready';
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(launches, ['viewer']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Host can revoke without revealing the key on screen',
      (tester) async {
    final actions = <String>[];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PairStudio(
      read: () async => jsonEncode(actions.isEmpty
          ? {
              'id': 'job',
              'phase': 'invite',
              'key': 'secret',
              'packet': 'packet'
            }
          : null),
      write: (raw) async {
        actions.add(jsonDecode(raw)['op']);
      },
      onReady: (_) => fail('not authorized'),
      chinese: true,
    ))));
    await tester.pump();
    await tester.pump();
    expect(find.text('secret'), findsNothing);
    expect(find.text('复制配对密钥'), findsOneWidget);
    await tester.tap(find.text('取消配对'));
    await tester.pump();
    await tester.pump();
    expect(actions, ['cancel']);
    expect(find.text('创建一次性邀请'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

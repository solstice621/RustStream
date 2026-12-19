import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/desktop/widgets/live_voice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  var toggles = 0;
  var changes = 0;
  Widget panel(String status,
          {bool noise = true, bool host = false, bool horizontal = true}) =>
      MaterialApp(
          home: Scaffold(
              body: Center(
        child: SizedBox(
          width: host
              ? 240
              : horizontal
                  ? 72
                  : 36,
          height: horizontal ? 36 : 72,
          child: LiveVoiceControls(
            status: status,
            noise: noise,
            host: host,
            horizontal: horizontal,
            mac: true,
            translate: (key) => key,
            onToggle: () => toggles++,
            onNoise: () => changes++,
          ),
        ),
      )));

  testWidgets(
      'Mic and noise actions stay independent in both toolbar orientations',
      (tester) async {
    await tester.pumpWidget(panel('muted'));
    await tester.tap(find.byIcon(Icons.mic_off_rounded));
    expect(toggles, 1);
    expect(changes, 0);
    await tester.tap(find.byIcon(Icons.graphic_eq_rounded));
    expect(changes, 1);
    expect(toggles, 1);
    await tester.pumpWidget(panel('open', noise: false, horizontal: false));
    await tester.tap(find.byIcon(Icons.mic_rounded));
    expect(toggles, 2);
    expect(find.byIcon(Icons.equalizer_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Host shows pending, revoked, active and failed input states',
      (tester) async {
    toggles = 0;
    for (final state in ['connecting', 'blocked']) {
      await tester.pumpWidget(panel(state, host: true));
      await tester.tap(find.byIcon(Icons.mic_off_rounded));
    }
    expect(toggles, 0);
    await tester.pumpWidget(panel('starting', host: true));
    await tester.tap(find.text('Starting microphone'));
    expect(toggles, 1);
    await tester.pumpWidget(panel('open', host: true));
    expect(find.text('Microphone on'), findsOneWidget);
    await tester.pumpWidget(panel('error', host: true));
    await tester.tap(find.byIcon(Icons.error_outline_rounded));
    expect(toggles, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Speaker echo cancellation is independent of the noise filter',
      (tester) async {
    bool echo = true;
    bool noise = true;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 300,
                child: Column(children: [
                  VoiceNoiseSetting(
                      echo: true,
                      enabled: echo,
                      translate: (s) => s,
                      onChanged: (value) => echo = value),
                  VoiceNoiseSetting(
                      enabled: noise,
                      translate: (s) => s,
                      onChanged: (value) => noise = value),
                ])))));
    await tester.tap(find.text('Speaker echo cancellation'));
    expect(echo, isFalse);
    expect(noise, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Audio setting switches only the microphone filter',
      (tester) async {
    bool? saved;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 280,
                child: VoiceNoiseSetting(
                    enabled: true,
                    onChanged: (value) => saved = value,
                    translate: (key) => key)))));
    await tester.tap(find.byType(Switch));
    expect(saved, false);
    expect(find.textContaining('RNNoise'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Mic shortcut requires exactly primary+shift+M and ignores repeats',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    for (final mac in [true, false]) {
      int count = 0;
      KeyEventResult handle(KeyEvent event) {
        if (isMicShortcut(event, mac: mac)) count++;
        return KeyEventResult.ignored;
      }

      FocusManager.instance.addEarlyKeyEventHandler(handle);
      final primary =
          mac ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(primary);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      expect(count, 0);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(primary);
      FocusManager.instance.removeEarlyKeyEventHandler(handle);
      expect(count, 1);
    }
  });
}

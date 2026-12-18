import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/live_mac_permissions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  var screen = false;
  var accessibility = false;
  bool? microphone;
  final requests = <String>[];
  final panes = <String>[];

  setUp(() {
    requests.clear();
    panes.clear();
    screen = accessibility = false;
    microphone = null;
  });

  Widget card({bool micUnavailable = false, bool studio = false}) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: studio ? 302 : 200,
            child: LiveMacPermissions(
              studio: studio,
              translate: (key) => key,
              screen: ({required prompt}) {
                if (prompt) requests.add('screen');
                return screen;
              },
              accessibility: ({required prompt}) {
                if (prompt) requests.add('accessibility');
                return accessibility;
              },
              microphone: () async {
                if (micUnavailable) throw StateError('Unavailable');
                return microphone;
              },
              requestMicrophone: () async {
                requests.add('microphone');
                microphone = false;
                return false;
              },
              openSettings: (uri) async {
                panes.add(uri.query);
                return true;
              },
            ),
          ),
        ),
      );

  testWidgets('Studio shows each state and requests only the selected permission',
      (tester) async {
    screen = true;
    await tester.pumpWidget(card(studio: true));
    await tester.pumpAndSettle();
    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('Configure'), findsNWidgets(2));
    expect(requests, isEmpty);
    await tester.tap(find.text('Microphone'));
    await tester.pumpAndSettle();
    expect(requests, ['microphone']);
    expect(panes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Launch only checks access and the card refreshes on return',
      (tester) async {
    screen = true;
    await tester.pumpWidget(card());
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.byIcon(Icons.open_in_new), findsNWidgets(2));
    expect(requests, isEmpty);
    expect(panes, isEmpty);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    microphone = accessibility = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsNWidgets(3));
    expect(requests, isEmpty);
    expect(panes, isEmpty);
  });

  testWidgets(
      'Each action targets its own permission and a denial is respected',
      (tester) async {
    await tester.pumpWidget(card());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Microphone'));
    await tester.pumpAndSettle();
    expect(requests, ['microphone']);
    expect(panes, isEmpty);
    for (final label in [
      'Microphone',
      'Screen & system audio recording',
      'Accessibility'
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(requests, ['microphone', 'screen', 'accessibility']);
    expect(panes, [
      'Privacy_Microphone',
      'Privacy_ScreenCapture',
      'Privacy_Accessibility'
    ]);
  });

  testWidgets(
      'An unavailable microphone check can be retried without prompting',
      (tester) async {
    await tester.pumpWidget(card(micUnavailable: true));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.open_in_new), findsNWidgets(2));
    microphone = true;
    await tester.pumpWidget(card());
    await tester.tap(find.text('Microphone'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(requests, isEmpty);
  });
}

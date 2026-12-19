import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/live_control.dart';
import 'package:flutter_test/flutter_test.dart';

String _english(String key) => key;
Widget _screen(Widget child) => MaterialApp(
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  testWidgets('Host grants and revokes control, policy can lock the switch',
      (tester) async {
    var granted = false;
    bool? requested;
    Widget host({bool locked = false}) => _screen(SizedBox(
          width: 230,
          child: LiveHostControl(
            granted: granted,
            translate: _english,
            onChanged: locked ? null : (value) => requested = value,
          ),
        ));
    await tester.pumpWidget(host());
    expect(find.text('View only'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(requested, isTrue);
    expect(find.text('View only'), findsOneWidget);
    granted = true;
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    expect(find.text('Control granted'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(requested, isFalse);
    expect(find.text('Control granted'), findsOneWidget);
    granted = false;
    await tester.pumpWidget(host(locked: true));
    expect(find.text('View only'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
  });

  testWidgets('A request cannot grant control or override local view mode',
      (tester) async {
    var requests = 0;
    Widget viewer(bool? permission, {bool localViewOnly = false}) => _screen(
          LiveViewerControl(
            hostGranted: permission,
            localViewOnly: localViewOnly,
            horizontal: true,
            translate: _english,
            onRequest: () => requests++,
          ),
        );
    await tester.pumpWidget(viewer(null));
    expect(find.text('Control granted'), findsNothing);
    expect(find.text('Request control'), findsNothing);
    await tester.pumpWidget(viewer(false));
    await tester.tap(find.text('Request control'));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.text('View only'), findsOneWidget);
    await tester.pumpWidget(viewer(true));
    expect(find.text('Control granted'), findsOneWidget);
    expect(find.text('Request control'), findsNothing);
    await tester.pumpWidget(viewer(true, localViewOnly: true));
    expect(find.text('View only'), findsOneWidget);
    expect(find.text('Request control'), findsNothing);
    await tester.pumpWidget(viewer(false));
    expect(find.text('Request control'), findsOneWidget);
  });

  testWidgets('Vertical toolbar fits a single column and allows requests',
      (tester) async {
    var requests = 0;
    await tester.pumpWidget(_screen(SizedBox(
      width: 32,
      child: LiveViewerControl(
        hostGranted: false,
        localViewOnly: false,
        horizontal: false,
        translate: _english,
        onRequest: () => requests++,
      ),
    )));
    expect(find.bySemanticsLabel('View only'), findsOneWidget);
    await tester.tap(find.byTooltip('Request control'));
    expect(requests, 1);
    expect(tester.takeException(), isNull);
  });
}

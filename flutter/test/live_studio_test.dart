import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/live_studio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final copied = <String>[];
  final joins = <(String, bool)>[];
  var refreshed = 0;
  setUp(() {
    copied.clear();
    joins.clear();
    refreshed = 0;
  });

  Widget studio(
          {String room = '123 456 789',
          String password = 'test42',
          bool approval = false,
          bool liveMode = true,
          StudioLayout layout = StudioLayout.full}) =>
      MaterialApp(
          theme: ThemeData(useMaterial3: false),
          home: Scaffold(
              body: LiveStudio(
            translate: (key) => key,
            roomId: room,
            liveMode: liveMode,
            layout: layout,
            lastRoom: '999123456',
            password: password,
            requireApproval: approval,
            status: const Text('Ready'),
            onCopy: copied.add,
            onRefresh: () => refreshed++,
            onJoin: (id, approval) => joins.add((id, approval)),
            permissions: const Text('Permissions'),
          )));

  StudioLayout windows(
          {bool live = false, bool host = false, bool viewer = false}) =>
      StudioLayout.select(
          windows: true,
          macOS: false,
          liveMode: live,
          incomingOnly: host,
          outgoingOnly: viewer);

  testWidgets('Windows opens the studio even with a saved opt-out',
      (tester) async {
    for (final live in [false, true]) {
      final layout = windows(live: live);
      expect(layout, StudioLayout.full);
      await tester.pumpWidget(studio(liveMode: live, layout: layout));
      expect(find.text('My stream'), findsOneWidget);
      expect(find.text('Join a stream'), findsOneWidget);
      expect(
          find.text('Live mode · Off'), live ? findsNothing : findsOneWidget);
      expect(find.text('New viewers start in view-only mode.'),
          live ? findsOneWidget : findsNothing);
    }
  });

  testWidgets('Windows studio respects one-way clients', (tester) async {
    await tester.binding.setSurfaceSize(const Size(280, 300));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(studio(layout: windows(host: true)));
    expect(find.text('My stream'), findsOneWidget);
    expect(find.text('Watch now'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.binding.setSurfaceSize(const Size(600, 540));
    await tester.pumpWidget(studio(layout: windows(viewer: true)));
    expect(find.text('Join a stream'), findsOneWidget);
    expect(find.text('My stream'), findsNothing);
    expect(find.byTooltip('Show password'), findsNothing);
    expect(find.text('Copy room ID'), findsNothing);
  });

  testWidgets('Room copy excludes the password and losing focus masks it again',
      (tester) async {
    await tester.pumpWidget(studio());
    expect(find.text('test42'), findsNothing);
    await tester.tap(find.text('Copy room ID'));
    expect(copied, ['123456789']);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(find.text('test42'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('test42'), findsNothing);
    await tester.tap(find.byTooltip('Copy password'));
    expect(copied.last, 'test42');
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    await tester.tap(find.byTooltip('Refresh Password'));
    await tester.pumpWidget(studio(password: 'next99'));
    expect(refreshed, 1);
    expect(find.text('next99'), findsNothing);
  });

  testWidgets('Approval-only rooms and a missing ID expose no credentials',
      (tester) async {
    await tester.pumpWidget(studio(room: '', password: '', approval: true));
    expect(find.text('Host approval'), findsOneWidget);
    expect(find.byTooltip('Show password'), findsNothing);
    expect(find.byTooltip('Copy password'), findsNothing);
    await tester.tap(find.text('Copy room ID'));
    expect(copied, isEmpty);
  });

  testWidgets(
      'Watch normalizes room IDs, rejects self and can request approval',
      (tester) async {
    await tester.pumpWidget(studio());
    await tester.tap(find.text('Watch now'));
    await tester.pump();
    expect(joins, isEmpty);
    final input = find.byType(TextField);
    await tester.enterText(input, '123456789');
    await tester.tap(find.text('Watch now'));
    await tester.pumpAndSettle();
    expect(joins, isEmpty);
    expect(find.text('Your own room ID cannot be used here.'), findsOneWidget);
    await tester.enterText(input, ' 456 777 888\n');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(joins, [('456777888', false)]);
    await tester.tap(find.byIcon(Icons.history_rounded));
    await tester.tap(find.text('Ask to join without a password'));
    await tester.pump();
    await tester.tap(find.text('Watch now'));
    expect(joins.last, ('999123456', true));
  });

  testWidgets('Changing window width keeps entered room and approval choice',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1050, 660));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(studio());
    await tester.enterText(find.byType(TextField), '777888999');
    await tester.tap(find.text('Ask to join without a password'));
    await tester.binding.setSurfaceSize(const Size(360, 490));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('777 888 999'), findsOneWidget);
    await tester.ensureVisible(find.text('Watch now'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Watch now'));
    expect(joins, [('777888999', true)]);
  });

  testWidgets('Studio header has tools and respects disabled settings',
      (tester) async {
    var tools = false;
    Widget header() => MaterialApp(
        home: Scaffold(
            body: StudioHeader(
                translate: (k) => k,
                tools: tools,
                toggleTools: () => tools = !tools)));
    await tester.pumpWidget(header());
    expect(find.byTooltip('Settings'), findsNothing);
    await tester.tap(find.text('More tools'));
    await tester.pumpWidget(header());
    expect(find.text('Back to studio'), findsOneWidget);
  });
}

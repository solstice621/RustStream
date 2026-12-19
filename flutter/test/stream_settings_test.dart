import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/stream_settings.dart';
import 'package:flutter_test/flutter_test.dart';

Widget screen(Widget child, {bool dark = false}) => MaterialApp(
      theme: streamSettingsTheme(ThemeData(
          brightness: dark ? Brightness.dark : Brightness.light,
          useMaterial3: false)),
      home: Scaffold(body: child),
    );

void main() {
  testWidgets(
      'Settings navigation preserves filtered tab indices in both layouts',
      (tester) async {
    var selected = 0;
    for (final compact in [false, true]) {
      await tester.pumpWidget(screen(StreamSettingsNav(
          title: 'Studio preferences',
          compact: compact,
          selected: selected,
          items: const [
            (label: 'General', icon: Icons.settings),
            (label: 'About', icon: Icons.info)
          ],
          onSelect: (n) => selected = n)));
      await tester.pumpAndSettle();
      await tester
          .tap(compact ? find.byIcon(Icons.settings) : find.text('About'));
      expect(selected, compact ? 0 : 1);
      expect(tester.takeException(), isNull);
    }
  });
  testWidgets(
      'Theme selection follows the saved value and honors a policy lock',
      (tester) async {
    final changes = <String>[];
    Widget appearance(String mode, {bool locked = false}) => screen(
        SizedBox(
            width: 445,
            child: StreamSettingGroup(
                title: 'Theme',
                icon: Icons.palette_outlined,
                children: [
                  StreamAppearance(
                      value: mode,
                      translate: (s) => s,
                      onChanged: locked ? null : changes.add)
                ])),
        dark: mode == 'dark');
    await tester.pumpWidget(appearance('system'));
    await tester.tap(find.text('Dark'));
    expect(changes, ['dark']);
    await tester.pumpWidget(appearance('dark', locked: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Light'));
    expect(changes, ['dark']);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'A switch and its row each submit once and locked values stay fixed',
      (tester) async {
    final changes = <bool>[];
    Widget option(bool value, {bool locked = false}) => screen(StreamOption(
        label: 'View only',
        value: value,
        onChanged: locked ? null : changes.add));
    await tester.pumpWidget(option(false));
    await tester.tap(find.text('View only'));
    await tester.pumpWidget(option(true));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    expect(changes, [true, false]);
    await tester.pumpWidget(option(true, locked: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View only'));
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
    expect(changes, [true, false]);
  });
  testWidgets('About uses RustStream and the supplied build version',
      (tester) async {
    await tester.pumpWidget(screen(const SizedBox(
        width: 410,
        child: StreamAboutBanner(
            caption: 'Private screen streaming', version: '1.5.5'))));
    expect(find.text('RustStream'), findsOneWidget);
    expect(find.text('v1.5.5'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  test('Default option filter removes disabled RustDesk options', () {
    const input = <(String, String)>[
      ('View Mode', 'view-only'),
      ('Show remote cursor', 'show-remote-cursor'),
      ('Mute', 'disable-audio'),
      ('Enable file copy and paste', 'enable-file-copy-paste'),
      ('Disable clipboard', 'disable_clipboard'),
      ('Lock after session end', 'lock_after_session_end'),
      ('Privacy mode', 'privacy_mode'),
      ('True color (4:4:4)', 'i444'),
      ('Keep terminal sessions on disconnect', 'terminal-persistent'),
      (
        'Allow terminal apps to copy to clipboard',
        'allow-terminal-clipboard-write'
      ),
    ];
    final filtered = filterStreamDefaultOptions(input);
    expect(
      filtered.map((entry) => entry.$2).toList(),
      ['view-only', 'show-remote-cursor', 'disable-audio', 'i444'],
    );
  });
}

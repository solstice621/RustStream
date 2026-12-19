import 'package:flutter/material.dart';
import 'stream_art.dart';

const _lightCanvas = Color(0xfff5f5f8);
const _lightBorder = Color(0xffe3e3eb);
const _ink = Color(0xff20212b);
const _lightAccent = Color(0xffb73c1b);

ThemeData streamSettingsTheme(ThemeData base) {
  final dark = base.brightness == Brightness.dark;
  final accent = dark ? streamAccent : _lightAccent;
  final surface = dark ? streamPanel : Colors.white;
  final canvas = dark ? streamCanvas : _lightCanvas;
  final ink = dark ? Colors.white : _ink;
  final border = dark ? streamBorder : _lightBorder;
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
  return base.copyWith(
    scaffoldBackgroundColor: canvas,
    canvasColor: surface,
    cardColor: surface,
    primaryColor: accent,
    dividerColor: border,
    hoverColor: accent.withAlpha(16),
    colorScheme: base.colorScheme.copyWith(
      primary: accent,
      secondary: accent,
      surface: surface,
      onSurface: ink,
      onPrimary: dark ? _ink : Colors.white,
      outline: border,
    ),
    textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
    textSelectionTheme: TextSelectionThemeData(
        cursorColor: accent, selectionColor: accent.withAlpha(60)),
    appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: canvas,
        foregroundColor: ink,
        elevation: 0,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
            color: ink, fontWeight: FontWeight.w700, fontSize: 20)),
    elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
            backgroundColor: streamAccent,
            foregroundColor: const Color(0xff29130f),
            elevation: 0,
            textStyle: base.textTheme.labelLarge?.copyWith(
                fontSize: 14, fontWeight: FontWeight.w600),
            minimumSize: const Size(68, 40),
            shape: shape)),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            foregroundColor: ink,
            shape: shape,
            side: BorderSide(color: border))),
    textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: accent, shape: shape)),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
        filled: true,
        fillColor: canvas,
        enabledBorder: OutlineInputBorder(
            borderSide: BorderSide(color: border),
            borderRadius: BorderRadius.circular(10)),
        focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: accent),
            borderRadius: BorderRadius.circular(10))),
    switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.disabled) ? null : Colors.white),
        trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.disabled)
                ? null
                : s.contains(WidgetState.selected)
                    ? streamAccent
                    : dark
                        ? const Color(0xff515465)
                        : const Color(0xffa8aabb))),
    radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) &&
                    !s.contains(WidgetState.disabled)
                ? accent
                : null)),
    checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        fillColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) &&
                    !s.contains(WidgetState.disabled)
                ? accent
                : null)),
  );
}

class StreamSettingsNav extends StatelessWidget {
  const StreamSettingsNav(
      {super.key,
      required this.title,
      required this.items,
      required this.selected,
      required this.onSelect,
      required this.compact});
  final String title;
  final List<({String label, IconData icon})> items;
  final int selected;
  final ValueChanged<int> onSelect;
  final bool compact;
  @override
  Widget build(BuildContext context) => Material(
      color: streamCanvas,
      child: Container(
          decoration: const BoxDecoration(
              border: Border(right: BorderSide(color: streamBorder))),
          width: compact ? 68 : 210,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
                height: 78,
                child: compact
                    ? const Center(
                        child: Icon(Icons.tune_rounded, color: streamMuted))
                    : Padding(
                        padding: const EdgeInsets.only(left: 24, right: 10),
                        child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(title,
                                style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white))))),
            Expanded(
                child: ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                  for (var i = 0; i < items.length; i++)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Semantics(
                            selected: i == selected,
                            button: true,
                            child: Tooltip(
                                message: compact ? items[i].label : '',
                                child: Material(
                                    color: selected == i
                                        ? const Color(0xff382421)
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(12),
                                    child: InkWell(
                                        borderRadius: BorderRadius.circular(12),
                                        hoverColor: Colors.white10,
                                        onTap: () => onSelect(i),
                                        child: Container(
                                            constraints: const BoxConstraints(
                                                minHeight: 44),
                                            padding: EdgeInsets.symmetric(
                                                horizontal: compact ? 0 : 14,
                                                vertical: 8),
                                            child: Row(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  Icon(items[i].icon,
                                                      size: 20,
                                                      color: selected == i
                                                          ? streamAccent
                                                          : streamMuted,
                                                      semanticLabel: compact
                                                          ? items[i].label
                                                          : null),
                                                  if (!compact) ...[
                                                    const SizedBox(width: 12),
                                                    Expanded(
                                                        child: Text(
                                                            items[i].label,
                                                            style: TextStyle(
                                                                fontSize: 14,
                                                                color: selected ==
                                                                        i
                                                                    ? streamAccent
                                                                    : streamMuted,
                                                                fontWeight: i ==
                                                                        selected
                                                                    ? FontWeight
                                                                        .w700
                                                                    : FontWeight
                                                                        .w500))),
                                                    if (i == selected)
                                                      const Icon(
                                                          Icons
                                                              .chevron_right_rounded,
                                                          size: 17,
                                                          color: streamAccent),
                                                  ],
                                                ]))))))),
                ])),
          ])));
}

class StreamSettingsTitle extends StatelessWidget {
  const StreamSettingsTitle(
      {super.key, required this.title, required this.caption});
  final String title, caption;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title,
            style: const TextStyle(
                fontWeight: FontWeight.w700, fontSize: 25, letterSpacing: -.4)),
        const SizedBox(height: 5),
        Text(caption,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).brightness == Brightness.dark
                    ? streamMuted
                    : const Color(0xff666878))),
      ]));
}

class StreamSettingGroup extends StatelessWidget {
  const StreamSettingGroup(
      {super.key,
      required this.title,
      required this.icon,
      required this.children,
      this.actions});
  final String title;
  final IconData icon;
  final List<Widget> children;
  final List<Widget>? actions;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 14),
        decoration: BoxDecoration(
            color: theme.cardColor,
            border: Border.all(color: theme.dividerColor),
            borderRadius: BorderRadius.circular(16)),
        child: Material(
            type: MaterialType.transparency,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                      padding: const EdgeInsets.fromLTRB(17, 15, 16, 11),
                      child: Row(children: [
                        Icon(icon, color: theme.colorScheme.primary, size: 19),
                        const SizedBox(width: 10),
                        Expanded(
                            child: Text(title,
                                style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700))),
                        ...?actions,
                      ])),
                  Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: theme.dividerColor),
                  Padding(
                      padding: const EdgeInsets.fromLTRB(0, 10, 16, 12),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final item in children)
                              Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 2),
                                  child: item)
                          ])),
                ])));
  }
}

class StreamOption extends StatelessWidget {
  const StreamOption(
      {super.key,
      required this.label,
      required this.value,
      required this.onChanged,
      this.extra,
      this.checkedIcon});
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? extra, checkedIcon;
  @override
  Widget build(BuildContext context) => Semantics(
      toggled: value,
      enabled: onChanged != null,
      child: InkWell(
          onTap: onChanged == null ? null : () => onChanged!(!value),
          borderRadius: BorderRadius.circular(9),
          child: Padding(
              padding: const EdgeInsets.only(left: 16, top: 3, bottom: 3),
              child: Row(children: [
                Expanded(
                    child: Row(children: [
                  Flexible(
                      child: Text(label,
                          style: TextStyle(
                              fontSize: 14,
                              color: onChanged == null
                                  ? Theme.of(context).disabledColor
                                  : null))),
                  if (value && checkedIcon != null) checkedIcon!,
                  if (extra != null) extra!,
                ])),
                const SizedBox(width: 8),
                ExcludeSemantics(
                    child: Switch(
                        value: value,
                        onChanged: onChanged,
                        materialTapTargetSize:
                            MaterialTapTargetSize.shrinkWrap)),
              ]))));
}

class StreamAppearance extends StatelessWidget {
  const StreamAppearance(
      {super.key,
      required this.value,
      required this.onChanged,
      required this.translate});
  final String value;
  final ValueChanged<String>? onChanged;
  final String Function(String) translate;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = theme.colorScheme.primary;
    return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 0, 4),
        child: Row(children: [
          for (final mode in ['light', 'dark', 'system']) ...[
            if (mode != 'light') const SizedBox(width: 10),
            Expanded(
                child: Semantics(
                    selected: mode == value,
                    button: true,
                    child: InkWell(
                        onTap:
                            onChanged == null ? null : () => onChanged!(mode),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                            decoration: BoxDecoration(
                                border: Border.all(
                                    color: mode == value
                                        ? active
                                        : theme.dividerColor,
                                    width: 1.5),
                                color:
                                    mode == value ? active.withAlpha(15) : null,
                                borderRadius: BorderRadius.circular(12)),
                            padding: const EdgeInsets.all(9),
                            child: Column(children: [
                              SizedBox(
                                  height: 56,
                                  width: double.infinity,
                                  child: ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: CustomPaint(
                                          painter: _ThemePreview(mode)))),
                              const SizedBox(height: 9),
                              Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (value == mode) ...[
                                      Icon(Icons.check_circle_rounded,
                                          size: 15, color: active),
                                      const SizedBox(width: 5)
                                    ],
                                    Flexible(
                                        child: Text(
                                            translate(switch (mode) {
                                              'light' => 'Light',
                                              'dark' => 'Dark',
                                              _ => 'Follow System'
                                            }),
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                                fontSize: 13,
                                                color: onChanged == null
                                                    ? theme.disabledColor
                                                    : mode == value
                                                        ? active
                                                        : null))),
                                  ])
                            ])))))
          ]
        ]));
  }
}

class _ThemePreview extends CustomPainter {
  const _ThemePreview(this.mode);
  final String mode;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final p = Paint();
    for (final dark in [false, true]) {
      if (mode == 'light' && dark || mode == 'dark' && !dark) continue;
      canvas.save();
      if (mode == 'system') {
        canvas.clipRect(Rect.fromLTWH(dark ? w * .5 : 0, 0, w * .5, 56));
      }
      canvas.drawColor(dark ? streamCanvas : _lightCanvas, BlendMode.srcOver);
      void bar(double x, double y, double width, double height, Color c) =>
          canvas.drawRRect(
              RRect.fromRectAndRadius(
                  Rect.fromLTWH(x, y, width, height), const Radius.circular(3)),
              p..color = c);
      bar(5, 5, w * .23, 46, dark ? streamPanel : Colors.white);
      bar(8, 11, w * .14, 4, streamAccent);
      for (final y in [20.0, 29.0, 38.0]) {
        bar(8, y, w * .12, 3, dark ? streamBorder : _lightBorder);
      }
      bar(w * .34, 5, w * .60, 19, dark ? streamPanel : Colors.white);
      bar(w * .34, 29, w * .60, 22, dark ? streamPanel : Colors.white);
      bar(w * .40, 12, w * .30, 5,
          dark ? streamMuted : const Color(0xffb6b8c3));
      bar(w * .40, 37, w * .20, 6, streamAccent);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ThemePreview oldDelegate) => mode != oldDelegate.mode;
}

const streamHiddenDefaultOptionKeys = <String>{
  'enable-file-copy-paste',
  'disable_clipboard',
  'lock_after_session_end',
  'privacy_mode',
  'terminal-persistent',
  'allow-terminal-clipboard-write',
};

List<(String, String)> filterStreamDefaultOptions(
        List<(String, String)> options) =>
    options
        .where((option) => !streamHiddenDefaultOptionKeys.contains(option.$2))
        .toList();

class StreamAboutBanner extends StatelessWidget {
  const StreamAboutBanner(
      {super.key, required this.caption, required this.version});
  final String caption, version;
  @override
  Widget build(BuildContext context) => ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: CustomPaint(
          painter: const StreamHorizon(),
          child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(children: [
                      StreamMark(size: 34),
                      SizedBox(width: 9),
                      Flexible(
                          child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('RustStream',
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 26,
                                      letterSpacing: -.9))))
                    ]),
                    const SizedBox(height: 14),
                    Text(caption,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 15)),
                    const SizedBox(height: 6),
                    SelectableText('v$version',
                        style: const TextStyle(
                            color: Color(0xffdcd9eb), fontSize: 13)),
                  ]))));
}

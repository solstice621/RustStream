import 'package:flutter/material.dart';
import '../../common/formatter/id_formatter.dart';
import 'stream_art.dart';

typedef StudioTranslate = String Function(String);

// The Windows shell is independent of the user's connection permissions.
enum StudioLayout {
  classic,
  full,
  host,
  viewer;

  static StudioLayout select({
    required bool windows,
    required bool macOS,
    required bool liveMode,
    required bool incomingOnly,
    required bool outgoingOnly,
  }) {
    if (windows) {
      if (incomingOnly) return host;
      if (outgoingOnly) return viewer;
      return full;
    }
    return macOS && liveMode && !incomingOnly && !outgoingOnly ? full : classic;
  }
}

class StudioHeader extends StatelessWidget {
  const StudioHeader(
      {super.key,
      required this.translate,
      required this.tools,
      required this.toggleTools,
      this.settings});
  final StudioTranslate translate;
  final bool tools;
  final VoidCallback? toggleTools;
  final VoidCallback? settings;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final label = translate(tools ? 'Back to studio' : 'More tools');
        final icon = Icon(
            tools ? Icons.arrow_back_rounded : Icons.grid_view_rounded,
            size: 17);
        return Row(children: [
          const StreamMark(size: 29),
          const SizedBox(width: 8),
          const Expanded(
              child: Text('RustStream',
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  softWrap: false,
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.65))),
          if (toggleTools != null && box.maxWidth >= 335)
            TextButton.icon(
                onPressed: toggleTools,
                icon: icon,
                label: Text(label,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w500)),
                style: TextButton.styleFrom(foregroundColor: streamMuted))
          else if (toggleTools != null)
            IconButton(
                onPressed: toggleTools,
                tooltip: label,
                icon: icon,
                color: streamMuted),
          if (settings != null) ...[
            const SizedBox(
                height: 16,
                child: VerticalDivider(width: 22, color: streamBorder)),
            IconButton(
                onPressed: settings,
                tooltip: translate('Settings'),
                color: streamMuted,
                icon: const Icon(Icons.settings_outlined, size: 20))
          ]
        ]);
      });
}

class StudioPanel extends StatelessWidget {
  const StudioPanel(
      {super.key,
      required this.title,
      required this.icon,
      required this.child,
      this.trailing});
  final String title;
  final IconData icon;
  final Widget child;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Container(
      constraints: const BoxConstraints(minHeight: 220),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
      decoration: BoxDecoration(
          color: streamPanel,
          border: Border.all(color: streamBorder),
          borderRadius: BorderRadius.circular(18)),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 32),
                child: Row(children: [
                  Icon(icon, size: 21, color: streamAccent),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(title,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w700))),
                  if (trailing != null) trailing!,
                ])),
            const SizedBox(height: 12),
            child,
          ]));
}

class LiveStudio extends StatelessWidget {
  const LiveStudio(
      {super.key,
      required this.translate,
      required this.roomId,
      required this.password,
      required this.status,
      required this.onCopy,
      required this.onRefresh,
      required this.onJoin,
      this.layout = StudioLayout.full,
      this.liveMode = true,
      this.requireApproval = false,
      this.permissions,
      this.lastRoom = '',
      this.alert});
  final StudioTranslate translate;
  final String roomId, password, lastRoom;
  final StudioLayout layout;
  final bool liveMode;
  final bool requireApproval;
  final Widget status;
  final Widget? permissions, alert;
  final ValueChanged<String> onCopy;
  final VoidCallback onRefresh;
  final void Function(String roomId, bool approval) onJoin;

  @override
  Widget build(BuildContext context) {
    final join = _JoinPanel(
        translate: translate,
        roomId: roomId,
        lastRoom: lastRoom,
        onJoin: onJoin);
    return ColoredBox(
        color: streamCanvas,
        child: LayoutBuilder(builder: (context, box) {
          final gap = box.maxWidth < 640 ? 14.0 : 20.0;
          final heroHeight = (box.maxHeight - 278).clamp(224.0, 380.0);
          return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(gap * 1.4, 4, gap * 1.4, gap),
              child: Center(
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1080),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (alert != null) alert!,
                            if (layout != StudioLayout.viewer)
                              _RoomBanner(studio: this, height: heroHeight),
                            if (layout != StudioLayout.host) ...[
                              SizedBox(height: gap),
                              LayoutBuilder(builder: (context, inner) {
                                final width = inner.maxWidth;
                                final split =
                                    permissions != null && width >= 650;
                                final left = split
                                    ? ((width - gap) * .52).floorToDouble()
                                    : width;
                                return Wrap(
                                    spacing: gap,
                                    runSpacing: gap,
                                    children: [
                                      SizedBox(width: left, child: join),
                                      if (permissions != null)
                                        SizedBox(
                                            width: split
                                                ? width - gap - left
                                                : width,
                                            child: permissions),
                                    ]);
                              }),
                            ],
                          ]))));
        }));
  }
}

class _RoomBanner extends StatefulWidget {
  const _RoomBanner({required this.studio, required this.height});
  final LiveStudio studio;
  final double height;
  @override
  State<_RoomBanner> createState() => _RoomBannerState();
}

class _RoomBannerState extends State<_RoomBanner> with WidgetsBindingObserver {
  bool reveal = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && reveal && mounted) {
      setState(() => reveal = false);
    }
  }

  @override
  void didUpdateWidget(_RoomBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.studio.password != widget.studio.password) reveal = false;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.studio;
    final tr = s.translate;
    final valid = s.roomId.isNotEmpty;
    Widget action(IconData icon, String label, VoidCallback onTap) =>
        IconButton(
            tooltip: tr(label),
            icon: Icon(icon, size: 17),
            color: Colors.white70,
            onPressed: onTap,
            constraints: const BoxConstraints.tightFor(width: 33, height: 34),
            padding: EdgeInsets.zero);
    return ClipRRect(
        borderRadius: BorderRadius.circular(21),
        child: Stack(children: [
          const Positioned.fill(
              child: RepaintBoundary(
                  child: CustomPaint(painter: StreamHorizon()))),
          Positioned.fill(
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(21),
                      border: Border.all(color: const Color(0x26ffffff))))),
          LayoutBuilder(builder: (context, box) {
            final pad = box.maxWidth < 520 ? 18.0 : 30.0;
            return Container(
                constraints: BoxConstraints(minHeight: widget.height),
                width: double.infinity,
                padding: EdgeInsets.symmetric(horizontal: pad, vertical: 22),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 14,
                          runSpacing: 6,
                          children: [
                            Text(tr('My stream'),
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 19,
                                    fontWeight: FontWeight.w700)),
                            s.status,
                          ]),
                      const SizedBox(height: 14),
                      Semantics(
                          label: tr('Room ID'),
                          child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                  valid ? s.roomId : tr('Generating ...'),
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontSize: valid
                                          ? (box.maxWidth > 720 ? 43 : 36)
                                          : 26,
                                      letterSpacing: valid ? 1.3 : 0,
                                      height: 1.12,
                                      fontWeight: FontWeight.w700)))),
                      const SizedBox(height: 4),
                      if (s.password.isNotEmpty)
                        Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(tr('One-time Password'),
                                  style: const TextStyle(
                                      color: Color(0xffd1cdde), fontSize: 13)),
                              const SizedBox(width: 12),
                              Text(reveal ? s.password : '••••••',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 1.8)),
                              const SizedBox(width: 4),
                              action(
                                  reveal
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  reveal ? 'Hide password' : 'Show password',
                                  () => setState(() => reveal = !reveal)),
                              action(Icons.copy_rounded, 'Copy password',
                                  () => s.onCopy(s.password)),
                              action(Icons.refresh_rounded, 'Refresh Password',
                                  () {
                                setState(() => reveal = false);
                                s.onRefresh();
                              }),
                            ])
                      else
                        Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                                tr(s.requireApproval
                                    ? 'Host approval'
                                    : 'Password Required'),
                                style: const TextStyle(color: Colors.white70))),
                      const SizedBox(height: 16),
                      Wrap(
                          spacing: 16,
                          runSpacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FilledButton.icon(
                                onPressed: valid
                                    ? () => s.onCopy(trimID(s.roomId))
                                    : null,
                                style: FilledButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: const Color(0xff1d1b30),
                                    disabledBackgroundColor: Colors.white24,
                                    disabledForegroundColor: Colors.white60,
                                    minimumSize: const Size(0, 40),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 18),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(11))),
                                icon: const Icon(Icons.copy_rounded, size: 16),
                                label: Text(tr('Copy room ID'),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600))),
                            Tooltip(
                                message: tr(
                                    'Only share your password with people you trust.'),
                                child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.shield_outlined,
                                          color: Colors.white70, size: 15),
                                      const SizedBox(width: 5),
                                      Flexible(
                                          child: Text(
                                              s.liveMode
                                                  ? tr(
                                                      'New viewers start in view-only mode.')
                                                  : "${tr('Live mode')} · ${tr('Off')}",
                                              style: const TextStyle(
                                                  color: Color(0xffe1dfe9),
                                                  fontSize: 12))),
                                    ])),
                          ])
                    ]));
          })
        ]));
  }
}

class _JoinPanel extends StatefulWidget {
  const _JoinPanel(
      {required this.translate,
      required this.roomId,
      required this.lastRoom,
      required this.onJoin});
  final String roomId, lastRoom;
  final StudioTranslate translate;
  final void Function(String, bool) onJoin;
  @override
  State<_JoinPanel> createState() => _JoinPanelState();
}

class _JoinPanelState extends State<_JoinPanel> {
  final input = IDTextEditingController();
  final focus = FocusNode();
  bool approval = false;
  bool showError = false;
  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  void submit() {
    if (input.id.isEmpty || input.id == trimID(widget.roomId)) {
      setState(() => showError = true);
      focus.requestFocus();
      return;
    }
    widget.onJoin(input.id, approval);
  }

  @override
  Widget build(BuildContext context) {
    final tr = widget.translate;
    final last = widget.lastRoom;
    return StudioPanel(
        title: tr('Join a stream'),
        icon: Icons.play_circle_outline_rounded,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
              controller: input,
              focusNode: focus,
              inputFormatters: [IDTextInputFormatter()],
              autocorrect: false,
              enableSuggestions: false,
              cursorColor: streamAccent,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => submit(),
              onChanged: (_) {
                if (showError) setState(() => showError = false);
              },
              style: const TextStyle(
                  color: Colors.white, fontSize: 16, letterSpacing: .4),
              decoration: InputDecoration(
                errorText: showError
                    ? tr(input.id.isEmpty
                        ? 'Enter a room ID'
                        : 'Your own room ID cannot be used here.')
                    : null,
                errorStyle: const TextStyle(color: Color(0xffffa585)),
                hintText: tr('Enter a room ID'),
                hintStyle:
                    const TextStyle(color: Color(0xff9395aa), fontSize: 14),
                filled: true,
                fillColor: streamCanvas,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                isDense: true,
                prefixIcon:
                    const Icon(Icons.tag_rounded, size: 20, color: streamMuted),
                suffixIcon: last.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '${tr("Last watched")} · ${formatID(last)}',
                        icon: const Icon(Icons.history_rounded,
                            color: streamMuted, size: 20),
                        onPressed: () {
                          input.id = last;
                          setState(() => showError = false);
                          focus.requestFocus();
                        }),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                    borderSide: const BorderSide(color: streamBorder)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                    borderSide: const BorderSide(color: streamAccent)),
              )),
          const SizedBox(height: 10),
          FilledButton(
              onPressed: submit,
              style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 42),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11)),
                  backgroundColor: streamAccent,
                  foregroundColor: const Color(0xff2b100c)),
              child:
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Flexible(
                    child: Text(tr('Watch now'),
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w700))),
                const SizedBox(width: 8),
                const Icon(Icons.arrow_forward_rounded, size: 18),
              ])),
          const SizedBox(height: 6),
          TextButton(
              style: TextButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: streamMuted),
              onPressed: () => setState(() => approval = !approval),
              child: Semantics(
                  checked: approval,
                  child: Row(children: [
                    Icon(
                        approval
                            ? Icons.check_box_rounded
                            : Icons.check_box_outline_blank_rounded,
                        color: approval ? streamAccent : streamMuted,
                        size: 17),
                    const SizedBox(width: 7),
                    Expanded(
                        child: Text(tr('Ask to join without a password'),
                            style: const TextStyle(fontSize: 12))),
                  ]))),
        ]));
  }
}

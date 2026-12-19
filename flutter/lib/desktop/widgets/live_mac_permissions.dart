import 'package:flutter/material.dart';
import 'live_studio.dart';
import 'stream_art.dart';

enum _Permission {
  screen('Screen & system audio recording', 'ScreenCapture'),
  microphone('Microphone', 'Microphone'),
  accessibility('Accessibility', 'Accessibility');

  const _Permission(this.label, this.pane);
  final String label;
  final String pane;

  Uri get settings => Uri.parse(
      'x-apple.systempreferences:com.apple.preference.security?Privacy_$pane');
}

class LiveMacPermissions extends StatefulWidget {
  const LiveMacPermissions({
    super.key,
    this.studio = false,
    required this.translate,
    required this.screen,
    required this.accessibility,
    required this.microphone,
    required this.requestMicrophone,
    required this.openSettings,
  });

  final bool studio;
  final String Function(String) translate;
  final bool Function({required bool prompt}) screen;
  final bool Function({required bool prompt}) accessibility;
  // null means macOS has not asked about microphone access yet.
  final Future<bool?> Function() microphone;
  final Future<bool> Function() requestMicrophone;
  final Future<bool> Function(Uri) openSettings;

  @override
  State<LiveMacPermissions> createState() => _LiveMacPermissionsState();
}

class _LiveMacPermissionsState extends State<LiveMacPermissions>
    with WidgetsBindingObserver {
  late Future<bool?> _microphone = widget.microphone();
  _Permission? _busy;
  _Permission? _failed;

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
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _refresh() => setState(() {
        _microphone = widget.microphone();
        _failed = null;
      });

  Future<void> _configure(_Permission permission, bool? granted) async {
    if (_busy != null) return;
    setState(() {
      _busy = permission;
      _failed = null;
    });
    try {
      if (permission == _Permission.microphone && granted == null) {
        await widget.requestMicrophone();
      } else {
        // Register the app with macOS before opening its privacy pane.
        if (permission == _Permission.screen) widget.screen(prompt: true);
        if (permission == _Permission.accessibility) {
          widget.accessibility(prompt: true);
        }
        if (!await widget.openSettings(permission.settings)) {
          _failed = permission;
        }
      }
    } catch (error) {
      debugPrint('Could not configure ${permission.label}: $error');
      _failed = permission;
    } finally {
      if (mounted) {
        setState(() {
          _busy = null;
          _microphone = widget.microphone();
        });
      }
    }
  }

  Widget _row(_Permission permission, bool? granted,
      {bool loading = false, bool error = false}) {
    final translate = widget.translate;
    final ready = granted == true;
    final failed = error || _failed == permission;
    final label = translate(permission.label);
    final status = translate(ready
        ? 'Ready'
        : failed
            ? 'Retry'
            : 'Configure');
    return TextButton(
      style: TextButton.styleFrom(
        padding: EdgeInsets.symmetric(
            horizontal: widget.studio ? 0 : 8, vertical: 6),
        minimumSize: Size(0, widget.studio ? 43 : 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: ready || loading || _busy != null
          ? null
          : error
              ? _refresh
              : () => _configure(permission, granted),
      child: Row(
        children: [
          if (widget.studio) ...[
            Icon(
                switch (permission) {
                  _Permission.screen => Icons.monitor_outlined,
                  _Permission.microphone => Icons.mic_none_rounded,
                  _Permission.accessibility => Icons.mouse_outlined,
                },
                color: streamMuted,
                size: 18),
            const SizedBox(width: 10)
          ],
          Expanded(
              child: Text(label,
                  style: widget.studio
                      ? const TextStyle(color: Color(0xffe0e1ec), fontSize: 13)
                      : Theme.of(context).textTheme.bodySmall)),
          const SizedBox(width: 4),
          if (loading || _busy == permission)
            const SizedBox.square(
                dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
          else if (widget.studio)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text(status,
                  style: TextStyle(
                      color: ready ? const Color(0xff73efc1) : streamAccent,
                      fontSize: 12)),
              const SizedBox(width: 4),
              Icon(
                  ready
                      ? Icons.check_circle
                      : failed
                          ? Icons.refresh
                          : Icons.north_east_rounded,
                  size: 15,
                  color: ready ? const Color(0xff73efc1) : streamAccent),
            ])
          else if (ready)
            Icon(Icons.check_circle,
                size: 17, color: Colors.teal, semanticLabel: status)
          else
            Icon(failed ? Icons.refresh : Icons.open_in_new,
                size: 16, semanticLabel: status),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final refresh = IconButton(
      tooltip: widget.translate('Check permissions again'),
      iconSize: 16,
      color: widget.studio ? streamMuted : null,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      onPressed: _busy == null ? _refresh : null,
      icon: const Icon(Icons.refresh),
    );
    final microphone = FutureBuilder<bool?>(
      future: _microphone,
      builder: (_, snapshot) => _row(_Permission.microphone, snapshot.data,
          loading: snapshot.connectionState != ConnectionState.done,
          error: snapshot.hasError),
    );
    if (widget.studio) {
      return StudioPanel(
        title: widget.translate('Stream permissions'),
        icon: Icons.verified_user_outlined,
        trailing: refresh,
        child: Column(children: [
          _row(_Permission.screen, widget.screen(prompt: false)),
          const Divider(color: streamBorder, height: 1),
          microphone,
          const Divider(color: streamBorder, height: 1),
          _row(_Permission.accessibility, widget.accessibility(prompt: false)),
        ]),
      );
    }
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 8, right: 4),
            child: Row(
              children: [
                Expanded(
                    child: Text(widget.translate('Permissions'),
                        style: Theme.of(context).textTheme.titleSmall)),
                refresh,
              ],
            ),
          ),
          const Divider(height: 1),
          _row(_Permission.screen, widget.screen(prompt: false)),
          microphone,
          _row(_Permission.accessibility, widget.accessibility(prompt: false)),
        ],
      ),
    );
  }
}

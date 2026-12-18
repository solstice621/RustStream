import 'package:flutter/material.dart';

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
    required this.translate,
    required this.screen,
    required this.accessibility,
    required this.microphone,
    required this.requestMicrophone,
    required this.openSettings,
  });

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
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: ready || loading || _busy != null
          ? null
          : error
              ? _refresh
              : () => _configure(permission, granted),
      child: Row(
        children: [
          Expanded(
              child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
          const SizedBox(width: 4),
          if (loading || _busy == permission)
            const SizedBox.square(
                dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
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
                IconButton(
                  tooltip: widget.translate('Check permissions again'),
                  iconSize: 16,
                  constraints:
                      const BoxConstraints.tightFor(width: 32, height: 32),
                  onPressed: _busy == null ? _refresh : null,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          _row(_Permission.screen, widget.screen(prompt: false)),
          FutureBuilder<bool?>(
            future: _microphone,
            builder: (_, snapshot) => _row(
                _Permission.microphone, snapshot.data,
                loading: snapshot.connectionState != ConnectionState.done,
                error: snapshot.hasError),
          ),
          _row(_Permission.accessibility, widget.accessibility(prompt: false)),
        ],
      ),
    );
  }
}

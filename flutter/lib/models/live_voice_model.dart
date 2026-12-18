import 'dart:async';

import 'package:flutter/material.dart';

import '../common.dart';
import '../desktop/widgets/live_voice.dart';
import 'platform_model.dart';

const _noiseKey = 'voice-noise-suppression';
const _echoKey = 'voice-echo-cancellation';
bool get voiceEchoEnabled => bind.mainGetOptionSync(key: _echoKey) != 'N';
bool get voiceNoiseEnabled => bind.mainGetOptionSync(key: _noiseKey) != 'N';

typedef VoiceCommand = Future<void> Function(String);

Future<void> toggleLiveMic(
    String Function() status, VoiceCommand command) async {
  final current = status();
  if (current == 'open' || current == 'starting') {
    await command('mute');
    return;
  }
  if (current != 'muted' && current != 'error') return;
  if (isMacOS) {
    try {
      final access = await osxCanRecordAudio();
      if (access != PermissionAuthorizeType.authorized &&
          (access == PermissionAuthorizeType.denied ||
              !await osxRequestAudio())) {
        showToast(translate('Check microphone access and retry'));
        return;
      }
    } catch (e) {
      debugPrint('Microphone permission check failed: $e');
      showToast(translate('Check microphone access and retry'));
      return;
    }
  }
  if (status() == current) {
    final mode = voiceNoiseEnabled ? 'open' : 'open-raw';
    await command(voiceEchoEnabled ? mode : '$mode-no-aec');
  }
}

// A settings window and a remote window can have separate Flutter engines.
// Observe the shared options cache while a live mic control is mounted.
class VoiceNoisePreference extends StatefulWidget {
  const VoiceNoisePreference(
      {super.key, this.command, this.echo = false, required this.builder});
  final bool echo;
  final VoiceCommand? command;
  final Widget Function(bool, ValueChanged<bool>) builder;

  @override
  State<VoiceNoisePreference> createState() => _VoiceNoisePreferenceState();
}

class _VoiceNoisePreferenceState extends State<VoiceNoisePreference> {
  late bool _enabled;
  late bool _echo;
  bool get _read => widget.echo ? voiceEchoEnabled : voiceNoiseEnabled;
  late Timer _timer;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _enabled = _read;
    _echo = voiceEchoEnabled;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_saving) _apply(_read);
      if (widget.command != null && _echo != voiceEchoEnabled) {
        _echo = !_echo;
        widget.command?.call(_echo ? 'echo-on' : 'echo-off');
      }
    });
  }

  void _apply(bool enabled) {
    if (_enabled == enabled) return;
    setState(() => _enabled = enabled);
    widget.command?.call(enabled ? 'noise-on' : 'noise-off');
  }

  Future<void> _save(bool enabled) async {
    if (_saving) return;
    _saving = true;
    _apply(enabled);
    try {
      await bind.mainSetOption(
          key: widget.echo ? _echoKey : _noiseKey, value: enabled ? '' : 'N');
    } catch (e) {
      if (mounted) _apply(_read);
      showToast(e.toString());
    } finally {
      _saving = false;
    }
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_enabled, _save);
}

class LiveVoicePanel extends StatelessWidget {
  const LiveVoicePanel(
      {super.key,
      required this.status,
      required this.command,
      required this.toggle,
      this.horizontal = true,
      this.host = false});
  final String status;
  final VoiceCommand command;
  final VoidCallback toggle;
  final bool horizontal;
  final bool host;

  @override
  Widget build(BuildContext context) => VoiceNoisePreference(
        command: command,
        builder: (noise, save) => LiveVoiceControls(
          status: status,
          noise: noise,
          host: host,
          horizontal: horizontal,
          mac: isMacOS,
          translate: translate,
          onToggle: toggle,
          onNoise: () => save(!noise),
        ),
      );
}

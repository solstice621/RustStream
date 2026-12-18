import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'stream_art.dart';

bool isMicShortcut(KeyEvent event, {required bool mac}) {
  final keys = HardwareKeyboard.instance;
  return event is KeyDownEvent &&
      !event.synthesized &&
      event.physicalKey == PhysicalKeyboardKey.keyM &&
      keys.isShiftPressed &&
      keys.isMetaPressed == mac &&
      keys.isControlPressed != mac &&
      !keys.isAltPressed;
}

class LiveVoiceControls extends StatelessWidget {
  const LiveVoiceControls({
    super.key,
    required this.status,
    required this.translate,
    required this.onToggle,
    required this.onNoise,
    required this.noise,
    required this.mac,
    this.host = false,
    this.horizontal = true,
  });

  final String status;
  final String Function(String) translate;
  final VoidCallback onToggle;
  final VoidCallback onNoise;
  final bool noise;
  final bool mac;
  final bool host;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final active = status == 'open';
    final starting = status == 'starting';
    final error = status == 'error';
    final enabled = active || starting || error || status == 'muted';
    final label = translate(switch (status) {
      'open' => 'Microphone on',
      'starting' => 'Starting microphone',
      'muted' => 'Microphone muted',
      'error' => 'Check microphone access and retry',
      'blocked' => 'Enable audio to use voice chat',
      _ => 'Connecting voice chat',
    });
    final action =
        translate(active || starting ? 'Mute microphone' : 'Unmute microphone');
    final shortcut = mac ? '⌘ ⇧ M' : 'Ctrl + Shift + M';
    final micColor = active
        ? streamAccent
        : error
            ? const Color(0xffffa475)
            : enabled
                ? Colors.white
                : streamMuted;
    final mic = Tooltip(
      message: enabled ? '$label\n$action  ·  $shortcut' : label,
      child: Semantics(
        button: true,
        enabled: enabled,
        toggled: active,
        label: label,
        child: Material(
          color: active ? streamAccent.withOpacity(.16) : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: enabled ? onToggle : null,
            child: SizedBox(
              width: host ? null : 34,
              height: 34,
              child:
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                if (host) const SizedBox(width: 9),
                if (starting)
                  const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: streamAccent))
                else
                  Icon(
                      active
                          ? Icons.mic_rounded
                          : error
                              ? Icons.error_outline_rounded
                              : Icons.mic_off_rounded,
                      color: micColor,
                      size: 19),
                if (host) ...[
                  const SizedBox(width: 7),
                  Expanded(
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: micColor,
                              fontSize: 12,
                              fontWeight: FontWeight.w600))),
                  const SizedBox(width: 6),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
    return Material(
      color: streamCanvas,
      shape: RoundedRectangleBorder(
          side: BorderSide(color: active ? streamAccent : streamBorder),
          borderRadius: BorderRadius.circular(10)),
      child: Flex(
        direction: horizontal ? Axis.horizontal : Axis.vertical,
        mainAxisSize: host ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (host) Expanded(child: mic) else mic,
          SizedBox(
              width: horizontal ? 1 : 16,
              height: horizontal ? 16 : 1,
              child: const ColoredBox(color: streamBorder)),
          Semantics(
              toggled: noise,
              child: SizedBox.square(
                  dimension: 34,
                  child: IconButton(
                    tooltip:
                        '${translate('Microphone noise suppression')} · RNNoise  ${noise ? '✓' : '○'}',
                    onPressed: onNoise,
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints.tightFor(width: 34, height: 34),
                    visualDensity: VisualDensity.standard,
                    color: noise ? const Color(0xff73efc1) : streamMuted,
                    icon: Icon(
                        noise
                            ? Icons.graphic_eq_rounded
                            : Icons.equalizer_rounded,
                        size: 18),
                  ))),
        ],
      ),
    );
  }
}

class VoiceNoiseSetting extends StatelessWidget {
  const VoiceNoiseSetting(
      {super.key,
      this.echo = false,
      required this.enabled,
      required this.onChanged,
      required this.translate});

  final bool echo;
  final bool enabled;
  final ValueChanged<bool> onChanged;
  final String Function(String) translate;

  @override
  Widget build(BuildContext context) {
    return Material(
        type: MaterialType.transparency,
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          activeColor: streamAccent,
          title: Text(
              echo
                  ? translate('Speaker echo cancellation')
                  : '${translate('Microphone noise suppression')} · RNNoise',
              style:
                  const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          subtitle: Text(
              translate(echo
                  ? 'Reduce speaker sound picked up by your microphone'
                  : 'Reduce background noise from your microphone only'),
              style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).brightness == Brightness.dark
                      ? streamMuted
                      : const Color(0xff555969))),
          value: enabled,
          onChanged: onChanged,
        ));
  }
}

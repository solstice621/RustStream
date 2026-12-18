import 'package:flutter/material.dart';
import 'stream_art.dart';

class LiveHostControl extends StatelessWidget {
  const LiveHostControl({
    super.key,
    required this.granted,
    required this.translate,
    required this.onChanged,
  });

  final bool granted;
  final String Function(String) translate;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final status = translate(granted ? 'Control granted' : 'View only');
    final label = translate('Enable keyboard/mouse');
    final color = granted ? streamAccent : const Color(0xff73efc1);
    return Tooltip(
      message: label,
      child: Row(
        children: [
          const SizedBox(width: 6),
          Icon(granted ? Icons.mouse : Icons.visibility,
              color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(translate('Viewer access'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          Semantics(
            label: label,
            child: Switch(
              value: granted,
              activeTrackColor: color,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class LiveViewerControl extends StatelessWidget {
  const LiveViewerControl({
    super.key,
    required this.hostGranted,
    required this.localViewOnly,
    required this.horizontal,
    required this.translate,
    required this.onRequest,
  });

  final bool? hostGranted;
  final bool localViewOnly;
  final bool horizontal;
  final String Function(String) translate;
  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context) {
    // No explicit permission has arrived yet, including during reconnection.
    final granted = hostGranted;
    if (granted == null) return const SizedBox.shrink();
    final enabled = granted && !localViewOnly;
    final status = translate(enabled ? 'Control granted' : 'View only');
    final request = translate('Request control');
    final color = enabled ? streamAccent : const Color(0xff73efc1);
    return Tooltip(
      message: granted ? status : '$status · $request',
      child: Flex(
        direction: horizontal ? Axis.horizontal : Axis.vertical,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 32,
            child: Icon(enabled ? Icons.mouse : Icons.visibility,
                size: 18,
                color: color,
                semanticLabel: horizontal ? null : status),
          ),
          if (horizontal)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(status,
                  style: TextStyle(
                      color: color, fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          if (!granted)
            if (horizontal)
              TextButton(
                style: TextButton.styleFrom(
                    foregroundColor: streamAccent,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                onPressed: onRequest,
                child: Text(request),
              )
            else
              IconButton(
                tooltip: request,
                constraints:
                    const BoxConstraints.tightFor(width: 32, height: 32),
                padding: EdgeInsets.zero,
                onPressed: onRequest,
                icon: const Icon(Icons.pan_tool_outlined, size: 18),
              ),
        ],
      ),
    );
  }
}

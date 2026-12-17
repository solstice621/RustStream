import 'package:flutter/material.dart';

enum LiveChatState { closed, unread, open }

class LiveChatController extends ValueNotifier<LiveChatState> {
  LiveChatController({required this.inputNode, required this.blockRemoteInput})
      : super(LiveChatState.closed);

  final FocusNode inputNode;
  final ValueChanged<bool> blockRemoteInput;

  void receive() {
    if (value == LiveChatState.closed) value = LiveChatState.unread;
  }

  void toggle() {
    final opening = value != LiveChatState.open;
    blockRemoteInput(opening);
    value = opening ? LiveChatState.open : LiveChatState.closed;
    if (opening) {
      inputNode.requestFocus();
    } else {
      inputNode.unfocus();
    }
  }
}

class LiveChatSidebar extends StatelessWidget {
  const LiveChatSidebar({
    super.key,
    required this.controller,
    required this.translate,
    required this.chatBuilder,
  });

  final LiveChatController controller;
  final String Function(String) translate;
  final WidgetBuilder chatBuilder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder<LiveChatState>(
      valueListenable: controller,
      builder: (context, state, _) {
        if (state == LiveChatState.closed) return const SizedBox.shrink();
        if (state == LiveChatState.unread) {
          return Align(
            alignment: Alignment.centerRight,
            child: Padding(
              // Leave room for the toolbar when docked on the right.
              padding: const EdgeInsets.only(right: 64),
              child: Material(
                color: theme.colorScheme.surface,
                elevation: 4,
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: translate('Text chat'),
                  onPressed: controller.toggle,
                  icon: Badge(
                    backgroundColor: Colors.red,
                    smallSize: 9,
                    child: Icon(Icons.chat_bubble_outline,
                        color: theme.colorScheme.primary, size: 20),
                  ),
                ),
              ),
            ),
          );
        }
        return Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: 320,
            height: double.infinity,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              // Clicking the remote image can return input to the session.
              onPointerDown: (_) => controller.blockRemoteInput(true),
              child: Material(
                elevation: 8,
                color: theme.scaffoldBackgroundColor,
                child: Column(
                  children: [
                    Row(
                      children: [
                        const SizedBox(width: 16),
                        Icon(Icons.chat_bubble_outline,
                            color: theme.colorScheme.primary, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(translate('Text chat'),
                              style: theme.textTheme.titleSmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                        ),
                        IconButton(
                          tooltip: translate('Close'),
                          onPressed: controller.toggle,
                          icon: const Icon(Icons.chevron_right),
                        ),
                      ],
                    ),
                    const Divider(height: 1),
                    Expanded(child: chatBuilder(context)),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

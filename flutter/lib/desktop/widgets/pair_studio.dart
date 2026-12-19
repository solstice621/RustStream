import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'stream_art.dart';

const pairChannel = 'ruststream-pair-v2';

class PairStudio extends StatefulWidget {
  const PairStudio(
      {super.key,
      required this.read,
      required this.write,
      required this.onReady,
      required this.chinese,
      this.permissions,
      this.canHost = true,
      this.canJoin = true});
  final Future<String> Function() read;
  final Future<void> Function(String) write;
  final void Function(String) onReady;
  final bool chinese, canHost, canJoin;
  final Widget? permissions;

  @override
  State<PairStudio> createState() => _PairStudioState();
}

class _PairStudioState extends State<PairStudio> {
  final input = TextEditingController();
  Map<String, dynamic> session = {};
  bool qr = false, lan = false, busy = false, reading = false;
  String launched = '', note = '', pendingCopy = '';
  Timer? timer;
  int revision = 0;
  String t(String cn, String en) => widget.chinese ? cn : en;
  String get phase => session['phase'] ?? 'idle';

  @override
  void initState() {
    super.initState();
    refresh();
    timer = Timer.periodic(const Duration(milliseconds: 350), (_) {
      if (phase != 'idle' && phase != 'error' && phase != 'done' ||
          pendingCopy.isNotEmpty) {
        refresh();
      }
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    input.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    if (busy || reading) return;
    reading = true;
    final seq = revision;
    try {
      final raw = await widget.read();
      if (!mounted || seq != revision) return;
      final s = jsonDecode(raw) as Map<String, dynamic>? ?? {};
      if (phase != (s['phase'] ?? 'idle') || s['id'] != session['id']) {
        qr = false;
        input.clear();
        note = '';
      }
      setState(() => session = s);
      // Only a local action may write to the clipboard, never a restored window
      // or a subsequent poll of the same packet.
      if (phase == pendingCopy) {
        pendingCopy = '';
        await copy();
      } else if (phase == 'error' || phase == 'done') {
        pendingCopy = '';
      } else if (phase == 'ready' && launched != s['id']) {
        launched = s['id'];
        widget.onReady(s['peer']);
      }
    } catch (_) {
      if (mounted) {
        setState(() => note = t('暂时无法读取直播状态。', 'Cannot read stream status.'));
      }
    } finally {
      reading = false;
    }
  }

  Future<void> send(String op, [String? text]) async {
    if (busy) return;
    revision++;
    setState(() {
      busy = true;
      note = '';
      pendingCopy = '';
    });
    try {
      await widget.write(jsonEncode({
        'op': op,
        'id': session['id'],
        'lan': lan,
        if (op == 'join') 'invite': text,
        if (op == 'answer') 'answer': text,
      }));
      if (!mounted) return;
      if (op == 'host') pendingCopy = 'invite';
      if (op == 'join') pendingCopy = 'answer';
    } catch (_) {
      if (mounted) {
        setState(() => note = op == 'answer'
            ? t('应答无效，请重新粘贴这次直播的应答。', 'Paste the reply for this invitation.')
            : t('操作失败，请检查服务状态后重试。', 'Check service status and try again.'));
      }
    } finally {
      if (mounted) {
        while (reading && mounted) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        if (mounted) {
          setState(() => busy = false);
          await refresh();
        }
      }
    }
  }

  Future<void> copy() async {
    final id = session['id'];
    final step = phase;
    final text = session['packet'];
    if (text is! String || text.isEmpty) return;
    String message;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      message = step == 'invite'
          ? t('分享密钥已复制，请私发给一位观众。',
              'Key copied. Send it privately to one viewer.')
          : t('应答已复制。仅当房主仍显示「等待观众加入」时发回。',
              'Reply copied. Send it only if the host still sees “Waiting for a viewer”.');
    } catch (_) {
      message =
          t('未能复制，请点击下方的复制按钮重试。', 'Copy failed. Use the copy button to retry.');
    }
    if (mounted && session['id'] == id && phase == step) {
      setState(() => note = message);
    }
  }

  void submit(String raw, bool reply) {
    input.clear();
    if (busy || phase != (reply ? 'invite' : 'idle')) return;
    final text = raw.trim();
    if (text.length > 49152 || !text.startsWith(reply ? 'RA2.' : 'RS2.')) {
      setState(() => note = reply
          ? t('请粘贴观众发回的应答。', 'Paste the viewer’s reply.')
          : t('请粘贴房主发来的完整分享密钥。', 'Paste the complete share key.'));
      return;
    }
    send(reply ? 'answer' : 'join', text);
  }

  Future<void> paste(bool reply) async {
    final id = session['id'];
    final seq = revision;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (mounted && seq == revision && session['id'] == id) {
        submit(data?.text ?? '', reply);
      }
    } catch (_) {
      if (mounted) {
        setState(() => note = t('请使用键盘粘贴。', 'Use the paste shortcut.'));
      }
    }
  }

  Widget field({required bool reply}) => TextField(
      key: ValueKey(reply),
      controller: input,
      enabled: !busy,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      maxLines: 1,
      onChanged: (value) {
        if (value.isNotEmpty) submit(value, reply);
      },
      cursorColor: streamAccent,
      style: const TextStyle(color: Colors.white, fontSize: 14),
      decoration: InputDecoration(
          hintText: reply
              ? t('粘贴观众的应答', 'Paste viewer reply')
              : t('粘贴分享密钥', 'Paste share key'),
          hintStyle: const TextStyle(color: streamMuted, fontSize: 14),
          filled: true,
          fillColor: streamCanvas,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: BorderSide.none),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: const BorderSide(color: streamAccent)),
          suffixIcon: Padding(
              padding: const EdgeInsets.all(6),
              child: TextButton(
                  style: TextButton.styleFrom(
                      foregroundColor: streamCanvas,
                      backgroundColor: streamAccent,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9))),
                  onPressed: busy ? null : () => paste(reply),
                  child: Text(t('粘贴', 'Paste'),
                      style: const TextStyle(fontWeight: FontWeight.bold))))));

  Widget title(String value) => Text(value,
      style: const TextStyle(
          color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700));
  Widget label(String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(text,
          style: const TextStyle(
              color: Color(0xffd8d8e4), fontSize: 14, height: 1.5)));

  Widget action(String text, VoidCallback fn, {bool primary = false}) =>
      TextButton(
          onPressed: busy ? null : fn,
          style: TextButton.styleFrom(
              foregroundColor: primary ? streamCanvas : Colors.white,
              backgroundColor: primary ? streamAccent : const Color(0xff343443),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12))),
          child:
              Text(text, style: const TextStyle(fontWeight: FontWeight.w700)));

  Widget get options => PopupMenuButton<bool>(
      tooltip: t('更多选项', 'More options'),
      icon: const Icon(Icons.more_horiz, color: Colors.white),
      onSelected: (value) => setState(() => lan = value),
      itemBuilder: (_) => [
            CheckedPopupMenuItem(
                value: !lan,
                checked: lan,
                child: Text(t('允许共享局域网地址（仅限可信网络）',
                    'Include local addresses on a trusted network')))
          ]);

  Widget panel(List<Widget> children, {bool landscape = false}) => ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: Stack(children: [
        if (landscape)
          const Positioned.fill(
              child: RepaintBoundary(
                  child: CustomPaint(painter: StreamHorizon()))),
        Container(
            width: double.infinity,
            constraints: BoxConstraints(minHeight: landscape ? 190 : 0),
            padding: const EdgeInsets.all(22),
            decoration: landscape
                ? const BoxDecoration(
                    gradient: LinearGradient(colors: [
                    Color(0xf0101117),
                    Color(0xc0231e35),
                    Color(0x33101117)
                  ], stops: [
                    0,
                    .48,
                    1
                  ]))
                : const BoxDecoration(color: streamPanel),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: children)),
      ]));

  String get error {
    switch (session['error']) {
      case 'address':
        return t('无法连接。在同一可信网络内，可从更多选项开启局域网地址后重试。',
            'No connection. On a trusted LAN, try enabling local addresses in More options.');
      case 'invalid':
        return t('分享密钥无效或已过期，请房主重新生成。',
            'The share key is invalid or expired. Ask for a new key.');
      case 'replay':
        return t('分享密钥已使用，请房主重新生成。',
            'This key has already been used. Request a new one.');
      case 'verify':
        return t('验证失败，连接已关闭。', 'Verification failed. Disconnected.');
      case 'expired':
        return t('分享密钥已过期，请重新生成。', 'Key expired. Start again.');
      default:
        return t('未能连接，对方可能已取消或应答已超时。请重新生成密钥。',
            'Connection failed or timed out. Start again with a new key.');
    }
  }

  List<Widget> content() {
    final expires = session['expires'] as int? ?? 0;
    final left =
        (expires - DateTime.now().millisecondsSinceEpoch ~/ 1000).clamp(0, 300);
    final time = '${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}';
    switch (phase) {
      case 'idle':
        return [
          if (widget.canHost)
            panel([
              Row(children: [
                Expanded(child: title(t('我的直播间', 'My stream'))),
                options
              ]),
              label(t('持有密钥的人可直接观看你的屏幕，请勿公开分享。',
                  'Anyone with the key can view your screen. Keep it private.')),
              action(t('生成并复制分享密钥', 'Create and copy share key'),
                  () => send('host'),
                  primary: true),
              if (!widget.canJoin && note.isNotEmpty) label(note),
            ], landscape: true),
          if (widget.canJoin)
            panel([
              Row(children: [
                Expanded(child: title(t('加入直播', 'Join a stream'))),
                if (!widget.canHost) options
              ]),
              const SizedBox(height: 14),
              field(reply: false),
              if (note.isNotEmpty) label(note),
            ]),
        ];
      case 'invite':
      case 'answer':
        final host = phase == 'invite';
        return [
          panel([
            title(host
                ? t('等待观众加入', 'Waiting for a viewer')
                : t('备用应答', 'Backup reply')),
            label(note.isNotEmpty
                ? note
                : host
                    ? t('仅分享给一位可信观众。', 'Share only with one trusted viewer.')
                    : t('房主若仍在等待，请发回应答。',
                        'Send the reply if the host is still waiting.')),
            Text(
                host
                    ? t('密钥有效期剩余 $time', 'Key expires in $time')
                    : t('应答剩余 $time', 'Reply expires in $time'),
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              action(host ? t('复制分享密钥', 'Copy key') : t('复制应答', 'Copy reply'),
                  copy),
              action(qr ? t('收起二维码', 'Hide QR') : t('显示二维码', 'Show QR'),
                  () => setState(() => qr = !qr)),
              action(host ? t('撤销密钥', 'Revoke key') : t('取消', 'Cancel'),
                  () => send('cancel')),
            ]),
            if (qr) ...[
              if (host)
                label(t('二维码包含完整分享密钥，请勿公开。',
                    'This QR contains the full key. Keep it private.')),
              Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: QrImageView(
                      data: session['packet'],
                      size: 300,
                      backgroundColor: Colors.white,
                      errorStateBuilder: (_, __) => Text(
                          t('内容较长，请改用复制。', 'Use Copy for a long message.'),
                          style: const TextStyle(color: Colors.black))))
            ],
          ], landscape: true),
          if (host)
            panel([
              title(t('手动连接', 'Manual connection')),
              label(t('仅在观众发回应答时使用。粘贴后自动开播。',
                  'If the viewer sends a reply, paste it here to start sharing.')),
              field(reply: true),
            ]),
        ];
      case 'done':
        return [
          panel([
            title(t('已建立连接', 'Connection established')),
            label(t('邀请其他观众时请生成新密钥。',
                'The key has been used. Create a fresh key for another viewer.')),
            action(t('返回首页', 'Back to home'), () => send('cancel')),
          ], landscape: true)
        ];
      case 'error':
        return [
          panel([
            title(t('连接已结束', 'Connection ended')),
            label(error),
            action(t('重新开始', 'Start again'), () => send('cancel'),
                primary: true)
          ])
        ];
      default:
        return [
          panel([
            title(phase == 'gather'
                ? (session['host'] == true
                    ? t('正在生成分享密钥…', 'Creating share key…')
                    : t('正在加入直播…', 'Joining stream…'))
                : phase == 'waiting'
                    ? t('已收到应答，正在连接…', 'Reply received. Connecting…')
                    : t('正在连接…', 'Connecting…')),
            const SizedBox(height: 20),
            const LinearProgressIndicator(
                color: streamAccent, backgroundColor: streamBorder),
            const SizedBox(height: 18),
            action(t('取消', 'Cancel'), () => send('cancel')),
            if (note.isNotEmpty) label(note),
          ], landscape: true)
        ];
    }
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
      color: streamCanvas,
      child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
          child: Center(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final card in content()) ...[
                          card,
                          const SizedBox(height: 14)
                        ],
                        if (widget.permissions != null) widget.permissions!,
                      ])))));
}

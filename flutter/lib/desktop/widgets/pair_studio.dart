import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'stream_art.dart';

/// Ephemeral commands. The native bridge intercepts this before option storage.
const pairChannel = 'ruststream-pair-v1';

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
  final packet = TextEditingController();
  final secret = TextEditingController();
  Map<String, dynamic> session = {};
  bool qr = false;
  bool joining = false, lan = false, busy = false, reading = false;
  String launched = '', note = '';
  Timer? timer;
  int revision = 0;
  String t(String cn, String en) => widget.chinese ? cn : en;
  String get phase => session['phase'] ?? 'idle';

  @override
  void initState() {
    super.initState();
    joining = !widget.canHost;
    refresh();
    timer = Timer.periodic(const Duration(milliseconds: 350), (_) {
      if (phase != 'idle' && phase != 'error' && phase != 'done') refresh();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    packet.dispose();
    secret.dispose();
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
      if (phase != (s['phase'] ?? 'idle')) {
        qr = false;
        packet.clear();
        secret.clear();
        note = '';
      }
      setState(() => session = s);
      if (phase == 'ready' && launched != s['id']) {
        launched = s['id'];
        widget.onReady(s['peer']);
      }
    } catch (_) {
      if (mounted) {
        setState(() => note = t('读取配对状态失败', 'Cannot read pairing status'));
      }
    } finally {
      reading = false;
    }
  }

  Future<void> send(String op) async {
    if (busy) return;
    revision++;
    setState(() {
      busy = true;
      note = '';
    });
    try {
      await widget.write(jsonEncode({
        'op': op,
        'id': session['id'],
        'lan': lan,
        if (op == 'join') 'invite': packet.text.trim(),
        if (op == 'join') 'key': secret.text.trim(),
        if (op == 'answer') 'answer': packet.text.trim(),
        if (op == 'confirm') 'code': session['code'],
      }));
      if (!mounted) return;
      packet.clear();
      secret.clear();
      if (op == 'cancel') joining = !widget.canHost;
    } catch (_) {
      if (mounted) {
        setState(() => note = t(
            '操作未完成，请检查服务状态或重新配对。', 'Check service status or restart pairing.'));
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
        while (reading && mounted) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        if (mounted) await refresh();
      }
    }
  }

  Future<void> copy(String field, String message) async {
    await Clipboard.setData(ClipboardData(text: session[field]));
    if (mounted) setState(() => note = message);
  }

  Widget get qrToggle => action(
      qr ? t('收起二维码', 'Hide QR') : t('显示二维码', 'Show QR'),
      () => setState(() => qr = !qr));

  Widget get qrPacket => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: QrImageView(
          data: session['packet'],
          size: 320,
          backgroundColor: Colors.white,
          errorStateBuilder: (_, __) => Text(
              t('内容较长，请改用复制。', 'Use Copy for a long message.'),
              style: const TextStyle(color: Colors.black))));

  Widget label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Text(text,
          style:
              const TextStyle(fontSize: 14, color: streamMuted, height: 1.5)));

  Widget action(String text, VoidCallback fn, {bool primary = false}) {
    final style = TextButton.styleFrom(
        foregroundColor: primary ? streamCanvas : Colors.white,
        backgroundColor: primary ? streamAccent : const Color(0xff353747),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)));
    return TextButton(
        onPressed: busy ? null : fn,
        style: style,
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700)));
  }

  Widget input(String hint, TextEditingController ctrl,
          {bool keyField = false}) =>
      Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
              controller: ctrl,
              key: ValueKey(hint),
              autocorrect: false,
              enableSuggestions: false,
              obscureText: keyField,
              maxLines: 1,
              maxLength: keyField ? 64 : 49152,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                  counterText: '',
                  hintText: hint,
                  hintStyle: const TextStyle(color: streamMuted),
                  filled: true,
                  fillColor: streamCanvas,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                  suffixIcon: IconButton(
                      icon: const Icon(Icons.content_paste_rounded,
                          size: 18, color: streamMuted),
                      tooltip: t('粘贴', 'Paste'),
                      onPressed: () async {
                        final seq = revision;
                        final data =
                            await Clipboard.getData(Clipboard.kTextPlain);
                        if (mounted && seq == revision && data?.text != null) {
                          final text = data!.text!.trim();
                          if (text.length <= (keyField ? 64 : 49152)) {
                            ctrl.text = text;
                          }
                        }
                      }))));

  Widget buttons(List<Widget> list) =>
      Wrap(spacing: 10, runSpacing: 10, children: list);
  Widget get cancel => action(t('取消配对', 'Cancel'), () => send('cancel'));

  String get error {
    switch (session['error']) {
      case 'address':
        return t('没有可用的公网地址。请检查网络，或在同一可信局域网内重新配对并允许本地地址。',
            'No public candidate. Check your network or enable local addresses on a trusted LAN.');
      case 'invalid':
        return t('邀请或应答无效。请检查配对密钥、有效期和双方的网络选项。',
            'Check the invitation, key, expiry and network options.');
      case 'replay':
        return t(
            '此邀请已使用，请主播重新创建。', 'Invitation already used. Request a new one.');
      case 'verify':
        return t('安全验证失败，已断开连接。', 'Authentication failed. Disconnected.');
      case 'expired':
        return t('配对超时，请重新创建邀请。', 'Pairing expired. Start again.');
      default:
        return t('未能建立直连。可能是应答超时、对方取消或网络限制。未使用中继。',
            'Direct connection failed or was cancelled. No relay was used.');
    }
  }

  List<Widget> content() {
    final code = session['code'] as String? ?? '';
    final host = session['host'] == true;
    final expires = session['expires'] as int?;
    final left = expires == null
        ? 0
        : (expires - DateTime.now().millisecondsSinceEpoch ~/ 1000)
            .clamp(0, 300);
    Widget title(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(text,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 26,
                fontWeight: FontWeight.w700)));
    switch (phase) {
      case 'idle':
        return [
          title(joining
              ? t('加入直播', 'Join a stream')
              : t('私密直播', 'Private stream')),
          if (!joining)
            label(t('邀请一位观众。双方核对安全码后，才会共享画面和声音。',
                'Invite one viewer. Sharing starts only after you both verify the code.')),
          if (joining) ...[
            label(t('先准备好将应答发回主播。生成后请立即发送。',
                'Be ready to send your reply to the host immediately.')),
            input(t('粘贴主播的邀请', 'Paste invitation'), packet),
            input(t('粘贴单独收到的配对密钥', 'Paste the separate pairing key'), secret,
                keyField: true),
          ],
          buttons([
            if (!joining && widget.canHost)
              action(t('创建一次性邀请', 'Create invitation'), () => send('host'),
                  primary: true),
            if (!joining && widget.canJoin)
              action(t('加入直播', 'Join a stream'),
                  () => setState(() => joining = true)),
            if (joining)
              action(t('生成应答', 'Create reply'), () => send('join'),
                  primary: true),
            if (joining && widget.canHost)
              action(t('返回', 'Back'), () {
                packet.clear();
                secret.clear();
                setState(() => joining = false);
              }),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Checkbox(
                value: lan,
                activeColor: streamAccent,
                side: const BorderSide(color: streamMuted),
                onChanged: (v) => setState(() => lan = v == true)),
            Expanded(
                child: Text(
                    t('允许共享局域网地址，仅在可信网络开启',
                        'Include private addresses on a trusted network'),
                    style: const TextStyle(color: streamMuted, fontSize: 13)))
          ]),
        ];
      case 'invite':
        return [
          title(t('发送邀请 · 剩余 $left 秒', 'Send invitation · $left s')),
          label(t('将邀请和配对密钥分两个可信渠道发送。请勿发到群聊。',
              'Send the invitation and key via separate trusted channels.')),
          buttons([
            action(t('复制邀请', 'Copy invitation'),
                () => copy('packet', t('已复制邀请', 'Invitation copied'))),
            action(
                t('复制配对密钥', 'Copy key'),
                () => copy(
                    'key',
                    t('已复制密钥，请通过另一个渠道发送',
                        'Key copied. Use a different channel.'))),
            qrToggle
          ]),
          if (qr) qrPacket,
          const SizedBox(height: 18),
          input(t('粘贴观众的应答', 'Paste reply'), packet),
          buttons([
            action(t('验证应答', 'Check reply'), () => send('answer'),
                primary: true),
            cancel
          ])
        ];
      case 'answer':
        return [
          title(t('立即发回应答 · $left 秒', 'Return reply now · $left s')),
          label(t('请主播立即粘贴并验证。等待直连期间保持窗口打开。',
              'Ask the host to paste and check the reply now. Keep this window open.')),
          buttons([
            action(t('复制应答', 'Copy reply'),
                () => copy('packet', t('已复制应答', 'Reply copied')),
                primary: true),
            qrToggle,
            cancel
          ]),
          if (qr) qrPacket
        ];
      case 'verify':
        return [
          title(t('核对安全码 · $left 秒', 'Check security code · $left s')),
          Text(
              code.length == 8
                  ? '${code.substring(0, 4)}  ${code.substring(4)}'
                  : code,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 32,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2)),
          const SizedBox(height: 14),
          label(t('请和对方通话，逐位核对这 8 个数字。不一致或无法确认身份，请拒绝连接。',
              'Compare all eight digits over a trusted call. Reject if uncertain.')),
          buttons([
            action(
                host
                    ? t('一致，批准直播', 'Match · Start sharing')
                    : t('一致，确认观看', 'Match · Watch'),
                () => send('confirm'),
                primary: true),
            action(t('拒绝连接', 'Reject'), () => send('cancel'))
          ])
        ];
      case 'done':
        return [
          title(t('已完成配对', 'Paired')),
          label(t('这份邀请已失效。断线后需要重新配对。',
              'This invitation is used. Reconnect with a fresh invitation.')),
          action(t('返回直播间', 'Back to studio'), () => send('cancel'))
        ];
      case 'error':
        return [
          title(t('配对已结束', 'Pairing ended')),
          label(error),
          action(t('重新开始', 'Start again'), () => send('cancel'), primary: true)
        ];
      default:
        return [
          title(phase == 'gather'
              ? t('正在获取网络地址', 'Gathering addresses')
              : t('等待安全连接', 'Waiting for secure connection')),
          const LinearProgressIndicator(
              color: streamAccent, backgroundColor: streamBorder),
          const SizedBox(height: 18),
          cancel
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
                        ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: Stack(children: [
                              const Positioned.fill(
                                  child: RepaintBoundary(
                                      child: CustomPaint(
                                          painter: StreamHorizon()))),
                              Container(
                                  width: double.infinity,
                                  color: const Color(0x8a101117),
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Row(children: [
                                          Icon(Icons.lock_outline,
                                              size: 16, color: streamAccent),
                                          SizedBox(width: 7),
                                          Text('WEBRTC   /   P2P',
                                              style: TextStyle(
                                                  color: streamAccent,
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  letterSpacing: 1.6))
                                        ]),
                                        const SizedBox(height: 18),
                                        ...content(),
                                        if (note.isNotEmpty)
                                          Padding(
                                              padding: const EdgeInsets.only(
                                                  top: 14),
                                              child: Text(note,
                                                  style: const TextStyle(
                                                      color: Colors.white))),
                                      ]))
                            ])),
                        const SizedBox(height: 14),
                        label(t('直连会向对方透露 IP 地址。公共 STUN 用于查找地址，连接失败时不会转入中继。',
                            'Peers see each other’s IP. Public STUN discovers addresses. No relay fallback.')),
                        if (widget.permissions != null) widget.permissions!,
                      ])))));
}

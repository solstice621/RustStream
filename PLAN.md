# RustStream 私密点对点直播客户端实施计划（Windows 与 macOS）

## 1. 项目目标与边界

### 1.1 核心目标
**RustStream** 是一款基于开源 [RustDesk](https://github.com/rustdesk/rustdesk) 二次开发的**默认无需自建服务器的点对点（P2P）私密直播客户端**，面向双人或小圈子直播，满足以下核心体验：
1. **默认直播模式（仅观看）**：朋友连入后默认只能看画面和听声音，点击画面不抢占主播键鼠。
2. **按需一键控屏**：主播端可随时一键授权/收回对方的鼠标与键盘控制权；观众端可清晰看到当前权限状态。
3. **默认高清与默认传声**：连入即默认高码率、60fps、硬件编解码，并自动传输主播端系统声音（游戏/视频原声）。
4. **快捷开麦与打字**：将语音通道从“每次拨打/挂断”改造为常驻语音 + 一键本地静音/开麦（支持热键）；提供可折叠侧边打字栏。
5. **麦克风人声降噪**：为上行麦克风语音接入本地开源降噪算法（RNNoise），压低键盘声与风扇底噪，且不影响系统原声音质。

### 1.2 硬性边界（Non-Goals）
- **不改动 Protobuf 网络通信协议**：所有改造严格限制在客户端默认策略、本地 UI、FFI 状态和音频编码前 PCM 预处理层，沿用 RustDesk 的连接协商、打洞和中继机制。通过 ID 连接时仍会依赖相应服务。
- **不维护无关平台**：仅构建与验证 **Windows（x64）** 与 **macOS（Apple Silicon / Intel）** 的 Flutter 桌面版，裁剪 Linux / Android / iOS / 32 位 Sciter 构建任务。
- **分阶段处理回声消除（AEC）**。Phase 4 增加扬声器播放参考与独立的回声处理开关，麦克风降噪仍可单独使用。

---

## 2. 技术架构与音频双路设计

### 2.1 分层改动视图
- **Rust 后端核心**：新连接权限（`src/server/connection.rs`、`src/live_mode.rs`）、系统音频与麦克风采集/重采样/降噪/Opus 编码（`src/server/audio_service.rs`、`src/client.rs`）。
- **FFI 桥接层**：`src/flutter_ffi.rs` + `flutter_rust_bridge` 自动生成的 Dart/Rust 胶水代码（新增或修改 FFI 签名后必须重新运行 bridge 生成）。
- **Flutter 桌面前端**：`flutter/lib/desktop/` 下的连接管理悬浮条、远程观看页工具栏、可折叠侧边聊天栏、音频/权限设置面板。

### 2.2 音频双路严格隔离（核心原则）
系统声（看电影/打游戏）与麦克风人声（语音聊天）必须走不同处理路径，**严禁将降噪作用于系统 loopback 音频流**：

```text
[路径 A：系统原声]
Windows (WASAPI Loopback) / macOS (ScreenCaptureKit)
  ──▶ 状态保持重采样 ──▶ Opus 编码（立体声高码率，原声直出）──▶ P2P 传输

[路径 B：双向语音麦克风]
每个连接在本地开麦后启动 CPAL 默认输入，静音时关闭输入并丢弃待发帧
  ──▶ 混为单声道并重采样至 48 kHz ──▶ 480 个采样点组成一帧，时长 10 ms
  ──▶ [开关: voice-echo-cancellation] 对齐播放参考，减去预测的声音回传
  ──▶ [开关: voice-noise-suppression] nnnoiseless (RNNoise 降噪 + VAD 门限)
  ──▶ Opus 单声道编码 ──▶ 独立的语音帧 ──▶ 远端单独解码播放
```

**兼容性与权限**　使用原有 `PeerInfo.platform_additions` 和 `AudioFrame.data`。主播声明 `ruststream_voice_v1`，观众只向声明该能力的主播发送握手。已认证的普通桌面连接可建立通道。语音帧以 `03 00 52 53 56 31` 开头，前两字节表示无效的 Opus 帧数，避免和系统声混淆。随后一字节分别为请求（1）、允许（2）、禁用（3）或麦克风 Opus 数据（4）。前 3 类载荷为空，最后一类固定为 48 kHz 单声道。权限变更由主播侧确认。只有本机的界面事件可以启动麦克风，远端允许传声时默认静音。未协商的连接保留原手动通话入口。

---

## 3. Windows 与 macOS 双端平台约束

| 维度 | Windows（x64） | macOS（Apple Silicon / Intel） |
| --- | --- | --- |
| 目标三元组 | `x86_64-pc-windows-msvc` (`x64-windows-static`) | `aarch64-apple-darwin` (`arm64-osx`) / 按需 `x86_64-apple-darwin` (`x64-osx`) |
| 关键编译特性 | 默认 Flutter + 硬件编解码 | 必须通过 `build.py --screencapturekit` 开启 `screencapturekit` 特性 |
| 系统声音采集 | WASAPI Loopback（开箱即用） | ScreenCaptureKit 原生 Loopback（无需 BlackHole，需“录屏与系统录音”权限） |
| 控屏权限 | 普通窗口直接可控；控制 UAC/管理员窗口需以服务或管理员权限运行 | 必须开启“辅助功能（Accessibility）”权限 |
| 硬件编解码 | NVENC / AMF / Intel QSV | Apple VideoToolbox |
| 无付费证书分发 | 未签名的便携版可能触发 SmartScreen 提示 | 测试包使用临时签名，未经 Apple 公证。升级后需复核系统授权 |

---

## 4. 分阶段实施计划（Phase 0 – Phase 4）

> 上游基线为 [RustDesk 1.5.5](https://github.com/rustdesk/rustdesk/releases/tag/1.5.5)。勾选表示已完成该项代码或配置，双端打包和真机验收单独记录。

### Phase 0 仓库初始化与双端本地构建

- [x] 从 `rustdesk/rustdesk` 创建公开 Fork `solstice621/RustStream`，从 `1.5.5` 切出 `feat/live-mode`。
- [x] 移除上游及 RustStream 的自动化构建、测试和发布工作流，禁用仓库的 GitHub Actions。
- [ ] 按 [本地构建与验证](README.md#本地构建与验证) 准备两端的 Rust、Flutter、vcpkg 和桥接文件。
- [ ] 在 Windows x64 本地编译 Flutter 客户端，验证启动和便携打包。
- [x] 在 Apple Silicon 本地编译启用 ScreenCaptureKit 的 Flutter 客户端，完成临时签名与 DMG 打包，从只读挂载的镜像运行 `--version` 验证程序入口。
- [ ] 在测试环境验证 macOS 图形界面启动、权限引导与首次连接。
- [ ] 用两台设备验证 ID 和一次性密码登录、P2P 直连、画面、声音、文字和语音通话。

---

### Phase 1：默认直播态与高清高声策略（后端默认行为改造）
**目标**：把连接默认语义从“远程接管电脑”改为“进入高清带声直播间”。

**核心切入点**：
- `src/server/connection.rs` 与 `src/live_mode.rs` 决定新连接权限，`src/ui_cm_interface.rs` 负责显示与会话内切换。
- `src/ipc.rs`（配置项读写、登录权限载荷）
- `src/server/audio_service.rs` 与 `src/client.rs`（音频默认启用与播放链路）
- 观看端默认画质与编解码配置模块

**任务清单**：
- [x] 新增本地模式配置项 `live-mode-default`（默认 `true`）。
- [x] 当 `live-mode-default == true` 时，新接入会话默认初始化权限为：
  - `keyboard = false`（禁止键鼠控制）
  - `clipboard = false`（禁止剪贴板同步，保护隐私）
  - `file = false`（禁止文件传输）
  - `audio = true`（默认传系统声，保留主播已有的禁音设置和上游拒绝策略）
- [x] 新观众配置采用自定义 240% 画质，目标 60 fps。按上游 1080p 基准换算约 10 Mbps，保留硬件编解码默认值、公共中继限制和网络自适应。
- [ ] 确认 Windows 下 WASAPI Loopback 默认自动采集；确认 macOS 下 ScreenCaptureKit 音频采集在权限已授予时自动启动，权限缺失时返回明确状态码给前端提示。

**验收标准（DoD）**：
- 朋友连入后零额外点击，直接看到高清 60fps 画面并听到主机播放的视频/游戏声音；
- 朋友在画面上随意点击/打字，主机鼠标与窗口完全不受影响。

---

### Phase 2：直播交互壳（一键控屏 + 快捷开关麦 + 折叠打字栏）
**目标**：把高频直播操作做到 1 次点击或 1 个快捷键即可完成，交互接近专业协作/直播软件。

**核心切入点**：
- `src/flutter_ffi.rs`（暴露本地开关麦、权限切换、权限自检接口，改完后在本地更新桥接代码）
- `flutter/lib/desktop/` 下连接管理器（主播端悬浮控制窗）与远程会话页（观众端工具栏与聊天组件）

**任务清单**：
- [x] **桌面直播首页**。Windows 和 macOS 的双向客户端默认展示「我的直播间」和「加入直播」。一次性密码默认遮挡，单独复制。设备列表和高级连接方式保留在「更多工具」中。Windows 首页独立于直播权限开关，单向客户端只显示允许的操作。macOS 单向客户端和非直播模式保留原有首页。
- [x] **桌面设置与应用名称**。设置侧栏、主题预览、设置分组、开关、快捷键页与关于页采用 RustStream 设计。macOS 与 Windows 的 Flutter 构建目标和原生服务使用 RustStream 名称。旧版配置保留在原目录，首次启动不自动迁移凭据。
- [ ] 在 Windows 实测新文件名、服务及托盘。在 macOS 实测首次授权和旧版同时安装时的配置隔离。
- [x] **主播端一键控屏开关**。主播在当前连接的权限面板授权或收回键鼠控制，开关收到主机确认后更新。撤权、观众切换到浏览模式或断开连接时，按输入顺序向该连接的输入队列补发仍按下的修饰键的松键事件。
- [x] **观众端状态提示与操控申请**。工具栏结合主机权限和本地浏览模式显示「仅观看」或「已授权操控」。申请使用当前会话的文字聊天，收到消息不会自动授权。
- [ ] 在 Windows 和 Mac 之间双向验证以下场景。观众申请后仍不能输入，授权后可操作，按住 `Ctrl`、`Alt`、`Shift` 或 `Win` / `Cmd` 时撤权不残留按键，重新连接后恢复仅观看。
- [x] **常驻语音与一键开关麦**。新版直播客户端协商后保持双向语音连接。主播和观众各自默认静音，按连接打开系统默认麦克风，静音立即丢弃该连接待发的语音并释放采集流。使用工具栏、主播连接卡或应用内快捷键 `Ctrl/Cmd + Shift + M` 操作。
- [ ] 双机验证 T4，记录开麦耗时、反复静音、权限撤销与恢复、Windows 回录对方语音、断开重连后麦克风状态。
- [x] **折叠式打字侧栏**。Windows 和 macOS 观众端在直播模式下可以一键打开右侧聊天栏，收起后保留草稿。新消息以未读红点提示，不自动展开聊天、切换标签或还原最小化窗口。
- [ ] 双机验证 T5，检查全屏帧率、聊天焦点和已授权操控时的输入隔离。
- [x] **macOS 首次启动权限自检卡片**。直播模式下，支持被连接的 Mac 首页显示录屏与系统录音、麦克风和辅助功能状态。点击未授权项可发起首次授权或打开系统设置，回到应用自动复查。
- [ ] 在 macOS 桌面包验证首次授权、拒绝后重试和重启后的状态，并按 T2 验证观众能听到系统声。

**验收标准（DoD）**：
- 主播端 1 次点击即可在“纯直播”和“允许对方操控”间来回切换，无卡键；
- 双方可在 100 ms 内一键静音/开麦，不中断语音通话；
- 全屏观看时可流畅展开/收起打字侧栏，不影响视频播放帧率。

---

### Phase 3：麦克风人声降噪（接入纯 Rust RNNoise）
**目标**：在不引入 C/C++ 交叉编译负担的前提下，显著压低麦克风中的机械键盘声、风扇声与环境底噪。

**核心切入点**：
- `Cargo.toml`（引入 `nnnoiseless`）
- `src/live_voice/capture.rs` 处理双端麦克风采集，`src/server/audio_service.rs` 处理独立的系统声。
- `src/flutter_ffi.rs` 复用现有会话与主窗口命令，`voice-noise-suppression` 保存用户偏好。

**技术实现要点**：
1. **依赖引入**：在 `Cargo.toml` 加入 `nnnoiseless`（纯 Rust 实现的 RNNoise，内置模型权重，Windows/macOS 零额外系统库依赖）。
2. **帧长与采样率对齐**：
   - RNNoise 严格要求 **48,000 Hz、单声道、每帧 480 个 `f32` 样本（10 ms）**，且输入幅值范围为 `[-32768.0, 32767.0]`（即 `i16` 刻度，不是 `[-1.0, 1.0]`——**这是最常见踩坑点，忘记缩放会导致降噪失效或无声**）。
   - 通过已有的固定帧重采样器和有界队列处理长度不定的 PCM 回调，凑满 480 个样本送入 `DenoiseState::process_frame` 处理一帧，再送往 Opus 编码器（尽量保持采集线程零堆分配，避免音频卡顿爆音）。
3. **处理管线参考骨架（Rust 伪代码）**：
```rust
pub struct MicNoiseSuppressor {
    state: Box<nnnoiseless::DenoiseState<'static>>,
    in_buf: Vec<f32>,
    enabled: std::sync::Arc<std::sync::atomic::AtomicBool>,
}

impl MicNoiseSuppressor {
    pub const FRAME_SIZE: usize = nnnoiseless::DenoiseState::FRAME_SIZE; // 480 @ 48kHz

    pub fn process_mono_48k(&mut self, samples_norm: &[f32], out: &mut Vec<f32>) {
        if !self.enabled.load(std::sync::atomic::Ordering::Relaxed) {
            out.extend_from_slice(samples_norm);
            return;
        }
        self.in_buf.extend_from_slice(samples_norm);
        let mut frame_in = [0.0f32; Self::FRAME_SIZE];
        let mut frame_out = [0.0f32; Self::FRAME_SIZE];
        while self.in_buf.len() >= Self::FRAME_SIZE {
            for (dst, src) in frame_in.iter_mut().zip(self.in_buf.drain(..Self::FRAME_SIZE)) {
                *dst = (src * 32768.0).clamp(-32768.0, 32767.0);
            }
            let _vad_prob = self.state.process_frame(&mut frame_out, &frame_in);
            for s in frame_out {
                out.push((s / 32768.0).clamp(-1.0, 1.0));
            }
        }
    }
}
```
4. **热开关与零风险旁路**：在 UI 麦克风设置里提供“人声降噪（RNNoise）”实时开关；一旦某款特定麦克风出现兼容异常，可一键关闭旁路回退到原音，不中断当前通话。

**任务清单**：
- [x] 引入 `nnnoiseless`，以 48 kHz 合成 PCM 验证降噪、归一化、热切换和 Opus 编解码。
- [ ] 录制实机人声与键盘声 WAV，对比原音和降噪输出。
- [x] 仅在**双向语音麦克风上行链路**挂载 `MicNoiseSuppressor`（确认系统 loopback 音频流完全不经过该模块）。
- [x] 在 Flutter 语音工具栏与音频设置中添加降噪开关并持久化配置。
- [ ] 实测 CPU 占用与端到端语音增量延迟（预期增量约 10 ms 帧缓冲 + <1 ms 推理）。

**验收标准（DoD）**：
- 开启降噪后，敲击机械键盘、空调/电脑风扇声被明显抑制，人声清晰自然无明显电音或截断；
- 关闭/开启降噪切换平滑无刺耳爆音；
- 同步播放的电影/游戏背景音音质与改造前完全一致。

---

### Phase 4：外放场景回声消除（AEC）

- [x] 从播放回调取得缓冲欠载修复后的实际输出样本。主播端还使用本机系统声作为参考，回调只写有限长度的单声道缓冲，滤波在独立工作线程执行。
- [x] 使用已有的 rustfft 做互相关延迟估计，连续两次确认后更新。每路播放参考独立维护自适应滤波器，比较冻结预测与当前预测，保护近端同时说话。回声消除在 RNNoise 之前执行，可独立关闭。
- [x] 在 Windows 系统回录编码之前减去与本机播放相关的居中信号。通过合成双声道样本检查左右差分保留和无参考时的原样通过。
- [ ] Windows、Mac 双机外放实测。先让一方讲话，另一方保持开麦，交换方向后同时讲话。对比开关前后的返听、丢字、延迟和音乐立体声。测试设备切换与蓝牙高延迟场景。
- [ ] 自动增益控制另行评估，本次不改变麦克风音量设置。

---

## 5. 双端交叉测试与验收矩阵

每次打版后，用一台 Windows 和一台 Mac 按以下矩阵做全量回归：

| 编号 | 场景 | 核心检查点 |
| --- | --- | --- |
| T1 | Win 主播 → Mac 观众 | 自动 P2P 直连；默认高清 60fps；Win 系统声自动传到 Mac；Mac 点击屏幕默认不抢鼠标 |
| T2 | Mac 主播 → Win 观众 | macOS 权限引导清晰；ScreenCaptureKit 原生传系统声无报错；授权后 Win 可控 Mac 且 `Ctrl/Cmd` 不卡键 |
| T3 | 控屏权限动态切换 | 授权 → 操作 → 立刻收回，观察按键释放、光标恢复和双方状态栏同步是否准确 |
| T4 | 语音开麦 + 降噪对比 | 连续快捷键开关麦 10 次无断连无爆音；敲键盘说话开关 RNNoise 对比降噪效果；系统音乐不受降噪影响 |
| T5 | 全屏打字体验 | 全屏观看 1080p/2K 视频时反复开合侧栏，检查帧率和草稿。获准操控后在聊天框打字，确认主机没有收到键盘输入。收起侧栏、切换标签或最小化后收消息，确认焦点不变，回到原会话可点红点查看消息 |
| T6 | 弱网/中继退化测试 | 模拟严格内网或切手机热点走中继时，能手动下调码率保持画面与语音可用 |

---

## 6. 风险清单与应对预案

1. **官方公共节点访问策略变化**
   - *应对*：严格不改网络协议，同时完整保留设置页里的“自定义 ID/中继服务器”入口；若未来公共节点受限，可随时切到自建 `hbbs/hbbr` 或配合 EasyTier/Tailscale 局域网直连。
2. **macOS 系统升级导致 ScreenCaptureKit 音频异常或 TCC 权限丢失**
   - *应对*：启动时提供明确的权限状态自检；打包 macOS `.app` 时使用同一套本地自签名证书而非每次随机 ad-hoc 签名，避免覆盖安装后反复重勾“辅助功能/录屏”权限。
3. **音频重采样/帧长边界引发爆音（Click/Pop）**
   - *应对*：确保重采样器与 `DenoiseState` 随语音流生命周期复用（切勿每包重新初始化），并通过环形缓冲严格对齐 480 samples；保留前端一键关闭降噪的旁路开关。
4. **开源协议合规（AGPL-3.0）**
   - *应对*：保留上游 [LICENCE](LICENCE) 及版权信息。分发时提供与构建提交一致的源码和构建说明，按许可证核对具体义务。

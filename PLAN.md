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
- **分阶段处理回声消除（AEC）**：Phase 1–3 假设双方主要佩戴耳机，只做单路麦克风降噪（NS）；外放音响所需的回声消除（AEC）作为可选 Phase 4 独立推进，不阻塞核心可用版本上线。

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
CPAL 麦克风采集
  ──▶ 统一重采样为 48 kHz 单声道 ──▶ 环形缓冲切分 480 samples (10 ms/帧)
  ──▶ [开关: voice-noise-suppression] nnnoiseless (RNNoise 降噪 + VAD 门限)
  ──▶ [开关: voice-mic-muted] 本地静音门控（静音时丢弃或发送静音帧，不断开会话）
  ──▶ Opus 编码 ──▶ P2P 传输
```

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

### Phase 0：仓库初始化与精简双端 CI 打包（基线建立）
**目标**：不改业务代码，先跑通 Windows + macOS 的自动化云端打包，拿到可互连的基线安装包。

**任务清单**：
- [x] 从 `rustdesk/rustdesk` 创建公开 Fork `solstice621/RustStream`，从 `1.5.5` 切出 `feat/live-mode`。
- [x] 参考 `.github/workflows/flutter-build.yml` 新建精简 workflow `.github/workflows/live-build.yml`：
  - 保留 `generate-bridge` Job；
  - 保留 `windows-2022`（仅 x64 Flutter）；
  - 使用 `macos-15`（Apple Silicon，开启 `--screencapturekit`，Intel 按需补充）。基线使用的 `macos-26` 曾因构建机容量不足超时；
  - 仅生成 Windows x64 便携包和 Apple Silicon DMG，附带 SHA-256 校验文件。
- [x] 配置 vcpkg / Cargo / Flutter 缓存，缩短二次构建耗时。
- [ ] 确认本地开发环境（如果要在本地调试）：安装与 CI 一致的 Rust 版本（macOS 需满足 `cidre` 最低 Rust 版本要求）及 Flutter 版本。

**验收标准（DoD）**：
- GitHub Actions 绿色通过并产出 Windows 安装包/可执行文件与 macOS `.dmg`；
- 两台设备安装后，输入 ID + 一次性密码可建立 **P2P 绿色直连**，原版画面、声音、文字和语音通话均正常。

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
- `src/flutter_ffi.rs`（暴露本地开关麦、权限切换、权限自检接口，改完重跑 `generate-bridge`）
- `flutter/lib/desktop/` 下连接管理器（主播端悬浮控制窗）与远程会话页（观众端工具栏与聊天组件）

**任务清单**：
- [ ] **主播端一键控屏开关**：
  - 在主播端连接悬浮条突出显示“**允许操控键鼠**”拨动开关与状态指示灯（红/绿区分“仅观看”和“对方可控”）；
  - 关闭控制权瞬间，主动向输入注入层释放所有可能按住的修饰键（`Ctrl` / `Alt` / `Shift` / `Win` / `Cmd`），防止 Win↔Mac 跨端卡键。
- [ ] **观众端状态提示与操控申请**：
  - 工具栏清晰显示当前处于 `仅观看` 或 `可操控`；仅观看模式下点击工具栏“申请操控”可向主播端弹出轻量提示（可借用现有聊天/通知通道）。
- [ ] **常驻语音 + 一键开关麦（Mute/Unmute）**：
  - 在 Rust 侧新增原子状态 `VOICE_MIC_MUTED: AtomicBool` 及 FFI 接口 `set_voice_mic_muted(bool)` / `get_voice_mic_muted() -> bool`；
  - 语音通道建立后，点击麦克风图标或按下全局/应用内快捷键（如 `Ctrl/Cmd + Shift + M`）仅切换静音门控，不挂断重拨；
  - 可选配置“接入会话后自动发起语音（默认静音状态，按需开麦）”。
- [ ] **折叠式打字侧栏**：
  - 将聊天窗口改造成可停靠右侧、可一键收起/展开的抽屉面板；收起状态下收到消息显示轻量未读红点或 3 秒半透明提示，不遮挡主画面。
- [ ] **macOS 首次启动权限自检卡片**：
  - 检测并展示三项权限状态：*录屏与系统录音*、*麦克风*、*辅助功能*，未开启项提供直达系统设置对应页的按钮。

**验收标准（DoD）**：
- 主播端 1 次点击即可在“纯直播”和“允许对方操控”间来回切换，无卡键；
- 双方可在 100 ms 内一键静音/开麦，不中断语音通话；
- 全屏观看时可流畅展开/收起打字侧栏，不影响视频播放帧率。

---

### Phase 3：麦克风人声降噪（接入纯 Rust RNNoise）
**目标**：在不引入 C/C++ 交叉编译负担的前提下，显著压低麦克风中的机械键盘声、风扇声与环境底噪。

**核心切入点**：
- `Cargo.toml`（引入 `nnnoiseless`）
- `src/server/audio_service.rs` 与观看端语音上行采集逻辑
- `src/flutter_ffi.rs`（新增 `set_voice_noise_suppression(bool)` 与状态读取）

**技术实现要点**：
1. **依赖引入**：在 `Cargo.toml` 加入 `nnnoiseless`（纯 Rust 实现的 RNNoise，内置模型权重，Windows/macOS 零额外系统库依赖）。
2. **帧长与采样率对齐**：
   - RNNoise 严格要求 **48,000 Hz、单声道、每帧 480 个 `f32` 样本（10 ms）**，且输入幅值范围为 `[-32768.0, 32767.0]`（即 `i16` 刻度，不是 `[-1.0, 1.0]`——**这是最常见踩坑点，忘记缩放会导致降噪失效或无声**）。
   - 使用固定容量环形缓冲（Ring Buffer）累积采集回调来的任意长度 PCM 样本，凑满 480 个样本送入 `DenoiseState::process_frame` 处理一帧，再送往 Opus 编码器（尽量保持采集线程零堆分配，避免音频卡顿爆音）。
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
- [ ] 引入 `nnnoiseless` 并在独立单元测试中验证 48kHz PCM WAV 降噪效果与幅值缩放正确性。
- [ ] 仅在**双向语音麦克风上行链路**挂载 `MicNoiseSuppressor`（确认系统 loopback 音频流完全不经过该模块）。
- [ ] 在 Flutter 语音工具栏与音频设置中添加降噪开关并持久化配置。
- [ ] 实测 CPU 占用与端到端语音增量延迟（预期增量约 10 ms 帧缓冲 + <1 ms 推理）。

**验收标准（DoD）**：
- 开启降噪后，敲击机械键盘、空调/电脑风扇声被明显抑制，人声清晰自然无明显电音或截断；
- 关闭/开启降噪切换平滑无刺耳爆音；
- 同步播放的电影/游戏背景音音质与改造前完全一致。

---

### Phase 4（可选）：外放场景回声消除（AEC）与自动增益（AGC）
**触发条件**：仅当你们存在**不戴耳机、用音箱外放边播边聊**的刚需，且明显出现对方人声回声时才启动；若双方均佩戴耳机，Phase 3 即可收官。

**任务清单**：
- [ ] 评估引入 `webrtc-audio-processing`（纯 Rust 移植版或 C++ binding）替代/前置在 RNNoise 之前。
- [ ] 在播放回调前旁路一份即将输出到扬声器的远端音频流，喂入 `ProcessReverseStream` 作为回声参考。
- [ ] 校准 Windows WASAPI 与 macOS CoreAudio 的播放→采集环路延迟，开启 AEC + NS + AGC 并进行双端外放实测。

---

## 5. 双端交叉测试与验收矩阵

每次打版后，用一台 Windows 和一台 Mac 按以下矩阵做全量回归：

| 编号 | 场景 | 核心检查点 |
| --- | --- | --- |
| T1 | Win 主播 → Mac 观众 | 自动 P2P 直连；默认高清 60fps；Win 系统声自动传到 Mac；Mac 点击屏幕默认不抢鼠标 |
| T2 | Mac 主播 → Win 观众 | macOS 权限引导清晰；ScreenCaptureKit 原生传系统声无报错；授权后 Win 可控 Mac 且 `Ctrl/Cmd` 不卡键 |
| T3 | 控屏权限动态切换 | 授权 → 操作 → 立刻收回，观察按键释放、光标恢复和双方状态栏同步是否准确 |
| T4 | 语音开麦 + 降噪对比 | 连续快捷键开关麦 10 次无断连无爆音；敲键盘说话开关 RNNoise 对比降噪效果；系统音乐不受降噪影响 |
| T5 | 全屏打字体验 | 全屏看 1080p/2K 视频时展开/收起聊天侧栏，画面不掉帧、不抢全屏焦点 |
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

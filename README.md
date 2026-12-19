# RustStream

RustStream 是基于 [RustDesk 1.5.5](https://github.com/rustdesk/rustdesk/tree/1.5.5) 的桌面端私密直播实验项目。本地配对分支为 `feat/offline-pairing`，目前面向 Windows x64 和 Apple Silicon。

## 试用直播模式

Windows 和 macOS 的 Flutter 桌面版采用一次性分享密钥。请先完全退出旧版及其后台服务，双方使用关于页标记为 `RustStream Share 2` 的版本。每位观众使用独立密钥，上行流量随人数增加。

1. 房主先确认录屏与系统音频权限，准备好要分享的内容。在「常规 → 音频输入设备」检查音源。同一可信局域网内，双方可在首页「…」中开启「允许共享局域网地址」。此选项默认关闭。
2. 房主点击「生成并复制分享密钥」，等提示已复制后，私发给一位可信观众。生成密钥即授权观看。有效期内先成功连接的人可直接观看屏幕和听到共享声音，无需再点允许。请勿公开密钥或二维码，发错后立即撤销。如果观众已连入，请在连接面板断开。
3. 观众在「加入直播」粘贴一次密钥，应用自动尝试进入。若出现「备用应答」且房主仍显示「等待观众加入」，将已复制的应答立即发回，房主在「手动连接」粘贴这条应答后自动开播。密钥最多有效五分钟，应答另有较短倒计时。断线或超时后重新生成密钥。建议清理聊天记录和剪贴板历史。
4. 观众工具栏显示「仅观看」时，可以点「申请操控」。竖向工具栏使用举手图标。申请会通过当前连接发送一条聊天消息，主播需要亲自授权。
5. 主播在对应观众的连接面板打开键鼠开关，主机确认后显示「已授权操控」。关闭开关会收回权限并释放这名观众按住的修饰键。断开后再次连接应恢复「仅观看」。
6. 如果主播已授权，观众仍显示「仅观看」，请展开观看工具栏的「更多工具」，检查键盘菜单中的「浏览模式」。本地浏览模式会阻止输入。
7. 观众端启用直播模式后，点工具栏的「直播聊天」打开右侧栏，点栏顶的右箭头收起。草稿会保留在当前会话里。收起时收到消息，点画面右侧带未读标记的气泡即可查看。点击工具栏上的麦克风即可开麦。
8. 双方都使用新版 Windows 或 macOS 客户端并开启直播模式时，语音随直播连接建立，默认双方静音。主播在连接管理器中选择观众，观众在观看工具栏中操作。按 `⌘ ⇧ M`（Mac）或 `Ctrl + Shift + M`（Windows）切换当前窗口的麦克风。首次开麦需要麦克风权限，使用系统默认输入设备。切换标签不会自动静音。断开、关闭音频权限或重新接入后要重新开麦。
9. 点麦克风旁的声波按钮切换降噪，或前往「常规 → 音频输入设备 → 麦克风降噪」。绿色表示开启，初始开启。该选项保存在本机，使用 RNNoise 处理本机麦克风，不处理游戏和电影声音。

10. 「常规 → 音频输入设备 → 外放回声消除」默认开启，独立于 RNNoise。外放时两端都建议开启，首次播放和音频设备切换后需短暂适应。佩戴耳机时可关掉，减少约 30 ms 麦克风等待时间。切换不会挂断语音或自动开麦。

Mac 主播可在首页「直播权限」查看录屏与系统录音、麦克风和辅助功能。点具体项目才会请求授权或打开对应的系统设置，返回应用时自动复查。只分享画面和系统声时可以保留麦克风和辅助功能关闭，语音聊天和授权控屏时再按需开启。

**从早期测试包升级**　新版桌面客户端使用独立的 RustStream 应用名、配置目录和服务名，macOS 应用标识为 `io.github.solstice621.ruststream`。应用文件名为 `RustStream.app` 和 `RustStream.exe`，深链使用 `ruststream://`。先退出旧客户端，避免同时运行两个服务。首次启动请核对系统授权。旧版服务器设置不参与配对。

**设置**　点击直播间右上角齿轮进入「直播偏好」。常规页提供浅色、深色和跟随系统三种主题预览。安全页沿用原有解锁校验，系统或管理员锁定的选项无法在界面中改写。窄窗口下侧栏收成图标，悬停可查看名称。关于页保留上游开源归属与许可。

**语音兼容性**　建议先用两台新版客户端配合耳机测试。macOS 13 及以上通过 ScreenCaptureKit 排除本进程播放声。Windows 从系统回录中估计并减去与本机播放相关的居中人声，独立于麦克风回声消除。音箱音量过高、严重混响或不同音频设备的时钟漂移仍可能造成残余回声。新语音按连接发送，主播要分别为每位观众开麦。此版本不兼容旧版 ID 连接。

## 本地构建与验证

RustStream 在 Windows 和 macOS 上分别编译与测试。先运行 `git submodule update --init --recursive`，按 `vcpkg.json` 准备原生依赖。下表列出 `build.py` 的编译参数。Windows 的 `--skip-portable-pack` 会跳过打包，生成可运行的程序目录。

| 平台 | Rust | Flutter | 构建选项 |
| --- | --- | --- | --- |
| Windows x64 | 1.75 | 3.24.5 | `--portable --flutter --skip-portable-pack --hwcodec --vram` |
| macOS arm64 | 1.81 | 3.44.9 | `--flutter --hwcodec --unix-file-copy-paste --screencapturekit` |

编译前需在本地准备 Flutter Rust Bridge 生成文件，工具版本为 `flutter_rust_bridge_codegen 1.80.1` 和 `cargo-expand 1.0.95`。Windows 基线使用 Flutter 3.22.3 生成桥接代码，应用本身使用 3.24.5。macOS 的桥接和应用使用同一套 Flutter 3.44.9 源码补丁，见 [补丁目录](.github/patches)。生成文件不随 Git 提交。

Windows x64 可以在包含上述桥接文件和子模块的源码目录执行 `python .github/scripts/build-windows-live.py`。需要 64 位 Python 3.10+、Git、Rustup、LLVM x64、Visual Studio 2022 的 C++ 桌面开发工作负载及 Windows SDK，并允许 Flutter 创建插件符号链接。脚本会联网准备固定版本的 Flutter、vcpkg、Rust 工具链和原生依赖，工具目录位于源码目录旁。构建后会检查四个主程序文件的 PE 架构、运行时资源与 `--version`，确认编译后的 `data/app.so` 包含 RustStream Share 2 标识及原生库中的协议标识，再生成 `dist/RustStream-Share2-windows-x64.zip` 和 SHA-256 校验文件。将运行包完整解压后打开 `RustStream.exe`，不要只复制 EXE。

**Windows 版本检查**　使用本分支的完整 BuildKit。先从托盘退出旧版，完整解压到新目录。在关于页确认版本标记为 `RustStream Share 2`。只替换 EXE 会继续加载旧的 Flutter 页面。

**网络和安全边界**　公共 STUN 仅用于查找公网映射，直播数据通过 WebRTC DataChannel 的 DTLS 通道传输。双方会知道彼此的 IP。无法穿透的 NAT、UDP 限制、过期映射或不兼容的网络策略会导致直连失败，没有 TURN 或 RustDesk 回退。旧版 IP/ID 白名单可能阻止新连接。网络无法自动传回应答时仍需手动粘贴，无法建立媒体直连时请更换网络。请参阅 [配对协议和验证步骤](docs/manual-pairing.md)。


在 Mac 上用独立的构建副本运行以下命令。脚本应用 Flutter 3.44 补丁，统一将该副本的 Rust、CocoaPods 和 Xcode 部署目标设为 macOS 12.3，并仅在本项目中使用 CocoaPods。脚本支持 macOS 自带的 `sed`，可重复运行。仓库保留 Windows 所用的未打补丁版本。

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -version
export MACOSX_DEPLOYMENT_TARGET=12.3
python3 .github/patches/prepare_macos_live.py
flutter precache --macos
(cd flutter && flutter pub get --enforce-lockfile)
(cd flutter/macos && pod install)
```

完成环境准备后，用表中的参数运行 `python3 build.py`。在相同命令后追加 `--print-features` 可获取对应的 Cargo 特性，供 `cargo test --locked --release --lib --features "<特性列表>" live_` 使用。双机互连、声音、授权与重连验收见 [实施计划](PLAN.md) 第 5 节。

在 macOS 13 或以上可用合成音频检查系统声的双声道顺序和停止回调行为。测试不会启动采集。

```sh
xcrun clang -fobjc-arc -mmacosx-version-min=13 src/platform/live_audio_test.m \
  -framework Foundation -framework ScreenCaptureKit -framework CoreMedia -o "$TMPDIR/ruststream-audio-test"
"$TMPDIR/ruststream-audio-test"
```

在 Mac 构建副本的仓库根目录中，用以下命令制作本机测试镜像。临时签名没有开发团队 ID，测试包不启用强化运行时，未经 Apple 公证。使用正式签名身份时，签名脚本会启用强化运行时和时间戳。

```sh
(
  set -e
  stage=$(mktemp -d)
  app="$stage/RustStream.app"
  ditto flutter/build/macos/Build/Products/Release/RustStream.app "$app"
  bash .github/scripts/sign-macos-app.sh "$app" - flutter/macos/Runner/Release.entitlements
  "$app/Contents/MacOS/RustStream" --version
  ln -s /Applications "$stage/Applications"
  hdiutil create -volname RustStream -srcfolder "$stage" -format UDZO RustStream-macOS-arm64.dmg
  hdiutil verify RustStream-macOS-arm64.dmg
  shasum -a 256 RustStream-macOS-arm64.dmg > RustStream-macOS-arm64.dmg.sha256
)
```

在准备好对应版本依赖的 `flutter/` 目录运行 `flutter test --no-pub test/pair_studio_test.dart test/live_studio_test.dart test/live_voice_test.dart test/live_control_test.dart test/live_chat_test.dart test/live_mac_permissions_test.dart test/stream_settings_test.dart`，可以独立检查直播首页、控屏、聊天侧栏、权限卡片和设置组件，无需构建桌面应用或生成原生桥接文件。

## 上游 RustDesk 文档

下方内容保留上游使用说明，下载链接指向原版 RustDesk。

<p align="center">
  <img src="res/logo-header.svg" alt="RustDesk - Your remote desktop"><br>
  <a href="#raw-steps-to-build">Build</a> •
  <a href="#how-to-build-with-docker">Docker</a> •
  <a href="#file-structure">Structure</a> •
  <a href="#screenshots">Screenshots</a><br>
  [<a href="docs/README-UA.md">Українська</a>] | [<a href="docs/README-CS.md">česky</a>] | [<a href="docs/README-ZH.md">中文</a>] | [<a href="docs/README-HU.md">Magyar</a>] | [<a href="docs/README-ES.md">Español</a>] | [<a href="docs/README-FA.md">فارسی</a>] | [<a href="docs/README-FR.md">Français</a>] | [<a href="docs/README-DE.md">Deutsch</a>] | [<a href="docs/README-PL.md">Polski</a>] | [<a href="docs/README-ID.md">Indonesian</a>] | [<a href="docs/README-FI.md">Suomi</a>] | [<a href="docs/README-ML.md">മലയാളം</a>] | [<a href="docs/README-JP.md">日本語</a>] | [<a href="docs/README-NL.md">Nederlands</a>] | [<a href="docs/README-IT.md">Italiano</a>] | [<a href="docs/README-RU.md">Русский</a>] | [<a href="docs/README-PTPT.md">Português (Portugal)</a>] | [<a href="docs/README-PTBR.md">Português (Brasil)</a>] | [<a href="docs/README-EO.md">Esperanto</a>] | [<a href="docs/README-KR.md">한국어</a>] | [<a href="docs/README-AR.md">العربي</a>] | [<a href="docs/README-VN.md">Tiếng Việt</a>] | [<a href="docs/README-DA.md">Dansk</a>] | [<a href="docs/README-GR.md">Ελληνικά</a>] | [<a href="docs/README-TR.md">Türkçe</a>] | [<a href="docs/README-NO.md">Norsk</a>] | [<a href="docs/README-RO.md">Română</a>] | [<a href="docs/README-KA.md">ქართული</a>]<br>
  <b>We need your help to translate this README, <a href="https://github.com/rustdesk/rustdesk/tree/master/src/lang">RustDesk UI</a> and <a href="https://github.com/rustdesk/doc.rustdesk.com">RustDesk Doc</a> to your native language</b>
</p>

> [!Caution]
> **Misuse Disclaimer:** <br>
> The developers of RustDesk do not condone or support any unethical or illegal use of this software. Misuse, such as unauthorized access, control or invasion of privacy, is strictly against our guidelines. The authors are not responsible for any misuse of the application.


Chat with us: [Discord](https://discord.gg/nDceKgxnkV) | [Twitter](https://twitter.com/rustdesk) | [Reddit](https://www.reddit.com/r/rustdesk) | [YouTube](https://www.youtube.com/@rustdesk)

[![RustDesk Server Pro](https://img.shields.io/badge/RustDesk%20Server%20Pro-Advanced%20Features-blue)](https://rustdesk.com/pricing.html)

Yet another remote desktop solution, written in Rust. Works out of the box with no configuration required. You have full control of your data, with no concerns about security. You can use our rendezvous/relay server, [set up your own](https://rustdesk.com/server), or [write your own rendezvous/relay server](https://github.com/rustdesk/rustdesk-server-demo).

![image](https://user-images.githubusercontent.com/71636191/171661982-430285f0-2e12-4b1d-9957-4a58e375304d.png)

RustDesk welcomes contribution from everyone. See [CONTRIBUTING.md](docs/CONTRIBUTING.md) for help getting started.

[**FAQ**](https://github.com/rustdesk/rustdesk/wiki/FAQ)

[**BINARY DOWNLOAD**](https://github.com/rustdesk/rustdesk/releases)

[**NIGHTLY BUILD**](https://github.com/rustdesk/rustdesk/releases/tag/nightly)

[<img src="https://f-droid.org/badge/get-it-on.png"
    alt="Get it on F-Droid"
    height="80">](https://f-droid.org/en/packages/com.carriez.flutter_hbb)
[<img src="https://flathub.org/api/badge?svg&locale=en"
    alt="Get it on Flathub"
    height="80">](https://flathub.org/apps/com.rustdesk.RustDesk)

## Dependencies

Desktop versions use Flutter or Sciter (deprecated) for GUI. This tutorial is for Sciter only, since it is easier and more friendly to start.

Please download Sciter dynamic library yourself.

[Windows](https://raw.githubusercontent.com/c-smile/sciter-sdk/master/bin.win/x64/sciter.dll) |
[Linux](https://raw.githubusercontent.com/c-smile/sciter-sdk/master/bin.lnx/x64/libsciter-gtk.so) |
[macOS](https://raw.githubusercontent.com/c-smile/sciter-sdk/master/bin.osx/libsciter.dylib)

## Raw Steps to build

- Prepare your Rust development env and C++ build env

- Install [vcpkg](https://github.com/microsoft/vcpkg), and set `VCPKG_ROOT` env variable correctly

  - Windows: vcpkg install libvpx:x64-windows-static libyuv:x64-windows-static opus:x64-windows-static aom:x64-windows-static
  - Linux/macOS: vcpkg install libvpx libyuv opus aom

- run `cargo run`

## [Build](https://rustdesk.com/docs/en/dev/build/)

## How to Build on Linux

### Ubuntu 18 (Debian 10)

```sh
sudo apt install -y zip g++ gcc git curl wget nasm yasm libgtk-3-dev clang libxcb-randr0-dev libxdo-dev \
        libxfixes-dev libxcb-shape0-dev libxcb-xfixes0-dev libasound2-dev libpulse-dev cmake make \
        libclang-dev ninja-build libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev
```

### openSUSE Tumbleweed

```sh
sudo zypper install gcc-c++ git curl wget nasm yasm gcc gtk3-devel clang libxcb-devel libXfixes-devel cmake alsa-lib-devel gstreamer-devel gstreamer-plugins-base-devel xdotool-devel
```

### Fedora 28 (CentOS 8)

```sh
sudo yum -y install gcc-c++ git curl wget nasm yasm gcc gtk3-devel clang libxcb-devel libxdo-devel libXfixes-devel pulseaudio-libs-devel cmake alsa-lib-devel gstreamer1-devel gstreamer1-plugins-base-devel
```

### Arch (Manjaro)

```sh
sudo pacman -Syu --needed unzip git cmake gcc curl wget yasm nasm zip make pkg-config clang gtk3 xdotool libxcb libxfixes alsa-lib pipewire
```

### Install vcpkg

```sh
git clone https://github.com/microsoft/vcpkg
cd vcpkg
git checkout 2023.04.15
cd ..
vcpkg/bootstrap-vcpkg.sh
export VCPKG_ROOT=$HOME/vcpkg
vcpkg/vcpkg install libvpx libyuv opus aom
```

### Fix libvpx (For Fedora)

```sh
cd vcpkg/buildtrees/libvpx/src
cd *
./configure
sed -i 's/CFLAGS+=-I/CFLAGS+=-fPIC -I/g' Makefile
sed -i 's/CXXFLAGS+=-I/CXXFLAGS+=-fPIC -I/g' Makefile
make
cp libvpx.a $HOME/vcpkg/installed/x64-linux/lib/
cd
```

### Build

```sh
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
source $HOME/.cargo/env
git clone --recurse-submodules https://github.com/rustdesk/rustdesk
cd rustdesk
mkdir -p target/debug
wget https://raw.githubusercontent.com/c-smile/sciter-sdk/master/bin.lnx/x64/libsciter-gtk.so
mv libsciter-gtk.so target/debug
VCPKG_ROOT=$HOME/vcpkg cargo run
```

## How to build with Docker

Begin by cloning the repository and building the Docker container:

```sh
git clone https://github.com/rustdesk/rustdesk
cd rustdesk
git submodule update --init --recursive
docker build -t "rustdesk-builder" .
```

Then, each time you need to build the application, run the following command:

```sh
docker run --rm -it -v $PWD:/home/user/rustdesk -v rustdesk-git-cache:/home/user/.cargo/git -v rustdesk-registry-cache:/home/user/.cargo/registry -e PUID="$(id -u)" -e PGID="$(id -g)" rustdesk-builder
```

Note that the first build may take longer before dependencies are cached, subsequent builds will be faster. Additionally, if you need to specify different arguments to the build command, you may do so at the end of the command in the `<OPTIONAL-ARGS>` position. For instance, if you wanted to build an optimized release version, you would run the command above followed by `--release`. The resulting executable will be available in the target folder on your system, and can be run with:

```sh
target/debug/rustdesk
```

Or, if you're running a release executable:

```sh
target/release/rustdesk
```

Please ensure that you run these commands from the root of the RustDesk repository, or the application may not find the required resources. Also note that other cargo subcommands such as `install` or `run` are not currently supported via this method as they would install or run the program inside the container instead of the host.

## File Structure

- **[libs/hbb_common](https://github.com/rustdesk/hbb_common)**: config, tcp/udp wrapper, and some other utility functions shared with the server
- **[libs/base](https://github.com/rustdesk/rustdesk/tree/master/libs/base)**: protobuf, fs functions for file transfer, keyboard and platform code used only by this app
- **[libs/scrap](https://github.com/rustdesk/rustdesk/tree/master/libs/scrap)**: screen capture and video codecs
- **[libs/enigo](https://github.com/rustdesk/rustdesk/tree/master/libs/enigo)**: platform specific keyboard/mouse control
- **[libs/clipboard](https://github.com/rustdesk/rustdesk/tree/master/libs/clipboard)**: file copy and paste implementation for Windows, Linux, macOS.
- **[src/ui](https://github.com/rustdesk/rustdesk/tree/master/src/ui)**: obsolete Sciter UI (deprecated)
- **[src/server](https://github.com/rustdesk/rustdesk/tree/master/src/server)**: audio/clipboard/input/video services, and network connections
- **[src/client.rs](https://github.com/rustdesk/rustdesk/tree/master/src/client.rs)**: start a peer connection
- **[src/rendezvous_mediator.rs](https://github.com/rustdesk/rustdesk/tree/master/src/rendezvous_mediator.rs)**: Communicate with [rustdesk-server](https://github.com/rustdesk/rustdesk-server), wait for remote direct (TCP hole punching) or relayed connection
- **[src/platform](https://github.com/rustdesk/rustdesk/tree/master/src/platform)**: platform specific code
- **[flutter](https://github.com/rustdesk/rustdesk/tree/master/flutter)**: Flutter code for desktop and mobile

## Screenshots

![Connection Manager](https://github.com/rustdesk/rustdesk/assets/28412477/db82d4e7-c4bc-4823-8e6f-6af7eadf7651)

![Connected to a Windows PC](https://github.com/rustdesk/rustdesk/assets/28412477/9baa91e9-3362-4d06-aa1a-7518edcbd7ea)

![File Transfer](https://github.com/rustdesk/rustdesk/assets/28412477/39511ad3-aa9a-4f8c-8947-1cce286a46ad)

![TCP Tunneling](https://github.com/rustdesk/rustdesk/assets/28412477/78e8708f-e87e-4570-8373-1360033ea6c5)


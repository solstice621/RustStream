#!/usr/bin/env python3

import argparse
import contextlib
import os
import platform
import shutil
import sys

windows = platform.platform().startswith('Windows')
osx = platform.platform().startswith('Darwin') or platform.platform().startswith('macOS')
hbb_name = 'rustdesk' + ('.exe' if windows else '')
exe_path = 'target/release/' + hbb_name
if windows:
    win_arch = 'arm64' if platform.machine().lower() in ('arm64', 'aarch64') else 'x64'
    flutter_build_dir = f'build/windows/{win_arch}/runner/Release/'
elif osx:
    flutter_build_dir = 'build/macos/Build/Products/Release/'
else:
    flutter_build_dir = ''
flutter_build_dir_2 = f'flutter/{flutter_build_dir}'
skip_cargo = False


def system2(cmd):
    exit_code = os.system(cmd)
    if exit_code != 0:
        sys.stderr.write(f"Error occurred when executing: `{cmd}`. Exiting.\n")
        sys.exit(-1)


def get_version():
    with open('Cargo.toml', encoding='utf-8') as fh:
        for line in fh:
            if line.startswith('version'):
                return line.replace('version', '').replace('=', '').replace('"', '').strip()
    return ''


def make_parser():
    parser = argparse.ArgumentParser(description='RustStream desktop build script.')
    parser.add_argument(
        '--flutter',
        action='store_true',
        help='Build flutter package',
        default=False,
    )
    parser.add_argument(
        '--hwcodec',
        action='store_true',
        help='Enable feature hwcodec',
    )
    parser.add_argument(
        '--vram',
        action='store_true',
        help='Enable feature vram, only available on windows now.',
    )
    parser.add_argument(
        '--portable',
        action='store_true',
        help='Build windows portable',
    )
    parser.add_argument(
        '--unix-file-copy-paste',
        action='store_true',
        help='Build with unix file copy paste feature',
    )
    parser.add_argument(
        '--print-features',
        action='store_true',
        help='Print the cargo feature list these flags select, and exit without building.',
    )
    parser.add_argument(
        '--skip-cargo',
        action='store_true',
        help='Skip cargo build process',
    )
    if windows:
        parser.add_argument(
            '--skip-portable-pack',
            action='store_true',
            help='Skip packing, only flutter version + Windows supported',
        )
    if osx:
        parser.add_argument(
            '--screencapturekit',
            action='store_true',
            help='Enable feature screencapturekit',
        )
    return parser


def get_features(args):
    features = ['inline'] if not args.flutter else []
    if args.hwcodec:
        features.append('hwcodec')
    if args.vram:
        features.append('vram')
    if args.flutter:
        features.append('flutter')
    if args.unix_file_copy_paste:
        features.append('unix-file-copy-paste')
    if osx and args.screencapturekit:
        features.append('screencapturekit')
    print('features:', features)
    return features


def build_flutter_dmg(version, features):
    if not skip_cargo:
        system2(
            f'MACOSX_DEPLOYMENT_TARGET=10.14 cargo build --locked --features {features} --release')
    system2('cp target/release/liblibrustdesk.dylib target/release/librustdesk.dylib')
    os.chdir('flutter')
    mac_arch = 'arm64' if platform.machine().lower() in ('arm64', 'aarch64') else 'x86_64'
    system2(
        f'FLUTTER_XCODE_ARCHS={mac_arch} FLUTTER_XCODE_ONLY_ACTIVE_ARCH=YES flutter build macos --release')
    system2('cp -rf ../target/release/service ./build/macos/Build/Products/Release/RustStream.app/Contents/MacOS/')
    os.chdir('..')


def build_flutter_windows(version, features, skip_portable_pack):
    if not skip_cargo:
        system2(f'cargo build --locked --features {features} --lib --release')
        if not os.path.exists('target/release/librustdesk.dll'):
            print('cargo build failed, please check rust source code.')
            sys.exit(-1)
    os.chdir('flutter')
    system2('flutter build windows --release')
    os.chdir('..')
    shutil.copy2('target/release/deps/dylib_virtual_display.dll', flutter_build_dir_2)
    if skip_portable_pack:
        return
    os.chdir('libs/portable')
    system2('pip3 install -r requirements.txt')
    system2(
        f'python3 ./generate.py -f ../../{flutter_build_dir_2} -o . -e ../../{flutter_build_dir_2}/RustStream.exe')
    os.chdir('../..')
    if os.path.exists('./rustdesk_portable.exe'):
        os.replace('./target/release/rustdesk-portable-packer.exe', './rustdesk_portable.exe')
    else:
        os.rename('./target/release/rustdesk-portable-packer.exe', './rustdesk_portable.exe')
    print(f'output location: {os.path.abspath(os.curdir)}/rustdesk_portable.exe')
    os.rename('./rustdesk_portable.exe', f'./RustStream-{version}-install.exe')
    print(f'output location: {os.path.abspath(os.curdir)}/RustStream-{version}-install.exe')


def main():
    global skip_cargo
    parser = make_parser()
    args = parser.parse_args()

    if args.print_features:
        with contextlib.redirect_stdout(sys.stderr):
            feats = ','.join(get_features(args))
        print(feats)
        return

    if not args.flutter or not (windows or osx):
        sys.stderr.write('RustStream only supports Windows and macOS Flutter desktop builds.\n')
        sys.exit(1)

    if os.path.exists(exe_path):
        os.unlink(exe_path)
    version = get_version()
    features = ','.join(get_features(args))
    print(args.skip_cargo)
    if args.skip_cargo:
        skip_cargo = True

    if windows:
        os.chdir('libs/virtual_display/dylib')
        system2('cargo build --locked --release')
        os.chdir('../../..')
        build_flutter_windows(version, features, args.skip_portable_pack)
    else:
        build_flutter_dmg(version, features)


if __name__ == '__main__':
    main()

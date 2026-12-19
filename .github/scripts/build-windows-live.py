"""Build and verify an unpack-and-run Windows x64 RustStream ZIP."""

import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[2]
SDK = ROOT.parent / "RustStream-build-tools"
FLUTTER = SDK / "flutter-3.24.5"
FLUTTER_SHA = "dec2ee5c1f98f8e84a7d5380c05eb8a3d0a81668"
VCPKG_SHA = json.loads((ROOT / "vcpkg.json").read_text())["vcpkg-configuration"]["default-registry"]["baseline"]
VCPKG = SDK / "vcpkg"
ENGINE_SHA = "ec8cabf36ee4ff24c8d98de25b00e70781eb03876265aee84d0fe554a110036e"
ENGINE_URL = "https://github.com/rustdesk/engine/releases/download/main/windows-x64-release.zip"
BRIDGE = ["src/bridge_generated.rs", "src/bridge_generated.io.rs",
          "flutter/lib/generated_bridge.dart", "flutter/lib/generated_bridge.freezed.dart"]


def run(*args, cwd=ROOT):
    print("+", *args, flush=True)
    subprocess.run(args, cwd=cwd, check=True)


def digest(path):
    with path.open("rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def checkout(name, where, revision, tag=None):
    if not where.exists():
        if tag:
            run("git", "clone", "--depth", "1", "--branch", tag, f"https://github.com/{name}.git", where)
        else:
            run("git", "init", where)
            # The manifest pins ffnvcodec and amd-amf trees older than the baseline.
            run("git", "fetch", "--no-tags", f"https://github.com/{name}.git", revision, cwd=where)
            run("git", "checkout", "--detach", "FETCH_HEAD", cwd=where)
    head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=where, text=True).strip()
    if head != revision:
        raise RuntimeError(f"Unexpected revision in {where}. Use a clean tools directory.")


def verify_x64(path):
    with path.open("rb") as f:
        if f.read(2) != b"MZ":
            raise RuntimeError(f"Missing Windows header on {path}")
        f.seek(0x3C)
        f.seek(struct.unpack("<I", f.read(4))[0])
        if f.read(6) != b"PE\0\0\x64\x86":
            raise RuntimeError(f"Expected AMD64 PE file at {path}")


def verify_studio(snapshot):
    # A Rust core version alone cannot distinguish a stale Flutter frontend.
    data = snapshot.read_bytes()
    marker = "RustStream Share 2"
    if marker.encode("ascii") not in data and marker.encode("utf-16le") not in data:
        raise RuntimeError("Wrong Flutter UI in data/app.so. Rebuild from the complete Share 2 kit.")


def package(release):
    exe = release / "RustStream.exe"
    for name in [exe.name, "flutter_windows.dll", "librustdesk.dll", "dylib_virtual_display.dll"]:
        verify_x64(release / name)
    for name in ["data/app.so", "data/icudtl.dat", "data/flutter_assets/AssetManifest.bin"]:
        if not (release / name).stat().st_size:
            raise RuntimeError(f"Empty runtime asset {name}")
    verify_studio(release / "data/app.so")
    if b"RustStream/pair/v2" not in (release / "librustdesk.dll").read_bytes():
        raise RuntimeError("The native library does not include the P2P pairing bridge.")
    if (release / "RustDesk.exe").exists():
        raise RuntimeError("Mixed release directory. Close previous builds and retry in a fresh folder.")
    result = subprocess.run([exe, "--version"], cwd=release, capture_output=True,
                            timeout=30, text=True, check=True)
    if result.stdout.strip() != "1.5.5":
        raise RuntimeError(f"Unexpected client version {result.stdout!r}")
    out = ROOT / "dist"
    out.mkdir(exist_ok=True)
    zip_path = out / "RustStream-Share2-windows-x64.zip"
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(release.rglob("*")):
            if path.is_file() and path.suffix.lower() not in {".pdb", ".exp", ".lib"}:
                archive.write(path, "RustStream-Share2/" + path.relative_to(release).as_posix())
    with zipfile.ZipFile(zip_path) as archive:
        if archive.testzip() is not None:
            raise RuntimeError("ZIP CRC check failed")
    zip_path.with_suffix(".zip.sha256").write_text(f"{digest(zip_path)}  {zip_path.name}\n", encoding="ascii")
    print("Verified", zip_path)


def main():
    if sys.platform != "win32" or os.environ.get("PROCESSOR_ARCHITECTURE") != "AMD64":
        raise SystemExit("Run with x64 Python on a Windows x64 build machine.")
    missing = [name for name in BRIDGE + ["libs/hbb_common/Cargo.toml"] if not (ROOT / name).is_file()]
    if missing:
        raise SystemExit("Prepare native bridge and submodule files first: " + ", ".join(missing))
    tools = [name for name in ["git", "rustup", "cargo"] if not shutil.which(name)]
    if tools:
        raise SystemExit("Missing prerequisites: " + ", ".join(tools))
    llvm = Path(os.environ.get("LIBCLANG_PATH", r"C:\Program Files\LLVM\bin"))
    if not (llvm / "libclang.dll").exists():
        raise SystemExit("Install LLVM x64 or set LIBCLANG_PATH to the directory of libclang.dll.")
    os.environ.update(LIBCLANG_PATH=str(llvm), VCPKG_ROOT=str(VCPKG),
                      VCPKG_DEFAULT_HOST_TRIPLET="x64-windows-static",
                      VCPKG_INSTALLED_ROOT=str(VCPKG / "installed"),
                      RUSTUP_TOOLCHAIN="1.75.0-x86_64-pc-windows-msvc",
                      FLUTTER_SUPPRESS_ANALYTICS="true")
    SDK.mkdir(exist_ok=True)
    run("rustup", "toolchain", "install", os.environ["RUSTUP_TOOLCHAIN"], "--profile", "minimal")
    checkout("flutter/flutter", FLUTTER, FLUTTER_SHA, "3.24.5")
    os.environ["PATH"] = str(FLUTTER / "bin") + os.pathsep + os.environ["PATH"]
    patch = ROOT / ".github/patches/flutter_3.24.4_dropdown_menu_enableFilter.diff"
    if subprocess.run(["git", "apply", "--reverse", "--check", patch], cwd=FLUTTER,
                      stderr=subprocess.DEVNULL).returncode:
        run("git", "apply", patch, cwd=FLUTTER)
    flutter = FLUTTER / "bin/flutter.bat"
    run(flutter, "precache", "--windows")
    engine = ROOT / "windows-x64-release.zip"
    if not engine.is_file():
        engine = SDK / engine.name
    if not engine.is_file():
        urllib.request.urlretrieve(ENGINE_URL, engine)
    if digest(engine) != ENGINE_SHA:
        raise RuntimeError("Flutter Windows engine checksum failed")
    with zipfile.ZipFile(engine) as archive:
        archive.extractall(FLUTTER / "bin/cache/artifacts/engine/windows-x64-release")
    run(flutter, "clean", cwd=ROOT / "flutter")
    run(flutter, "pub", "get", "--enforce-lockfile", cwd=ROOT / "flutter")
    run(flutter, "test", "--no-pub", "test/live_studio_test.dart", "test/pair_studio_test.dart",
        "test/stream_settings_test.dart", "test/live_voice_test.dart", cwd=ROOT / "flutter")
    checkout("microsoft/vcpkg", VCPKG, VCPKG_SHA)
    run(VCPKG / "bootstrap-vcpkg.bat", "-disableMetrics", cwd=VCPKG)
    run(VCPKG / "vcpkg.exe", "install", "--triplet", "x64-windows-static",
        f"--x-install-root={VCPKG / 'installed'}")
    run(sys.executable, "build.py", "--portable", "--flutter", "--skip-portable-pack", "--hwcodec", "--vram")
    package(ROOT / "flutter/build/windows/x64/runner/Release")


if __name__ == "__main__":
    main()

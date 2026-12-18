"""Prepare an isolated macOS ScreenCaptureKit build from the repository root."""

import subprocess
from pathlib import Path


def main():
    changes = [
        ("build.py", "MACOSX_DEPLOYMENT_TARGET=10.14", "MACOSX_DEPLOYMENT_TARGET=12.3", 1),
        ("Cargo.toml", 'osx_minimum_system_version = "10.14"', 'osx_minimum_system_version = "12.3"', 1),
        ("flutter/macos/Podfile", "platform :osx, '10.14'", "platform :osx, '12.3'", 1),
        ("flutter/macos/Runner.xcodeproj/project.pbxproj",
         "MACOSX_DEPLOYMENT_TARGET = 10.14;", "MACOSX_DEPLOYMENT_TARGET = 12.3;", 6),
        # Keep CocoaPods for this project without changing the user's Flutter configuration.
        ("flutter/pubspec.yaml", "\nflutter:\n  #",
         "\nflutter:\n  config:\n    enable-swift-package-manager: false\n  #", 1),
    ]
    subprocess.run(["bash", ".github/patches/apply_flutter_3.44_source_patches.sh"], check=True)
    updates = {}
    for name, old, new, count in changes:
        path = Path(name)
        source = path.read_text()
        if source.count(new) == count and old not in source:
            continue
        if (source.count(old) != count or new in source
                or (name == "flutter/pubspec.yaml" and "\n  config:" in source)):
            raise SystemExit(f"Unexpected macOS build settings in {name}")
        updates[path] = source.replace(old, new)
    for path, source in updates.items():
        path.write_text(source)


if __name__ == "__main__":
    main()

"""Prepare an isolated macOS ScreenCaptureKit build from the repository root."""

import subprocess
from pathlib import Path


def main():
    changes = [
        ("build.py", "MACOSX_DEPLOYMENT_TARGET=10.14", "MACOSX_DEPLOYMENT_TARGET=12.3", 1),
        ("Cargo.toml", 'osx_minimum_system_version = "10.14"', 'osx_minimum_system_version = "12.3"', 1),
        ("flutter/macos/Podfile", "platform :osx, '10.14'", "platform :osx, '12.3'", 1),
        # Some plugin resource bundles pin 10.x even after changing the Podfile platform.
        ("flutter/macos/Podfile", "    flutter_additional_macos_build_settings(target)\n  end",
         """    flutter_additional_macos_build_settings(target)
    target.build_configurations.each do |config|
      version = config.build_settings['MACOSX_DEPLOYMENT_TARGET']
      if version && Gem::Version.new(version) < Gem::Version.new('12.3')
        config.build_settings.delete('MACOSX_DEPLOYMENT_TARGET')
      end
    end
  end""", 1),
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
        source = updates[path] if path in updates else path.read_text()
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

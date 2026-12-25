# Android development environment

Provisioned on Apple Silicon macOS for the local Android port.

## Toolchain

| Component | Version / path |
| --- | --- |
| JDK | OpenJDK 17.0.21.1 (Homebrew `openjdk@17`) |
| `JAVA_HOME` | `/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home` |
| Android SDK | `~/Library/Android/sdk` |
| `ANDROID_HOME` / `ANDROID_SDK_ROOT` | `~/Library/Android/sdk` |
| Android command-line tools | 24.0 (`cmdline-tools/latest`; SDK manager reports Android CLI 1.1.17205650) |
| Platform Tools / adb | 37.0.3 |
| Emulator | 37.3.10 |
| Platform | Android 35 |
| Build Tools | 35.0.0 |
| Emulator system image | `system-images;android-35;google_apis;arm64-v8a` |
| AVD | `TransitSF_Pixel_9a_API_35` (Pixel 9a profile, ARM64, API 35) |

The SDK manager is available at
`$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager`. The emulator and adb are at
`$ANDROID_HOME/emulator/emulator` and `$ANDROID_HOME/platform-tools/adb`.
Homebrew's command-line-tools installation is also linked into the SDK's
`cmdline-tools/latest` directory so `avdmanager` can resolve SDK packages.

Set the environment in a shell before running Gradle or Android tools:

```sh
export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
export ANDROID_HOME="$HOME/Library/Android/sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export PATH="$JAVA_HOME/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
```

This matches the intended Android build baseline: compile/target SDK 35,
AGP 8.9.1, Gradle 8.11.1, and JDK 17. AGP and Gradle are project-wrapper
versions and are not installed globally by this environment setup.

## Emulator

Start the AVD:

```sh
emulator -avd TransitSF_Pixel_9a_API_35
```

The emulator was started for this session; adb serial is `emulator-5554`.
Check its state with `adb devices -l`. To start without restoring a snapshot:

```sh
emulator -avd TransitSF_Pixel_9a_API_35 -no-snapshot -no-audio -no-boot-anim
```

No physical Android device is required. The app's local launch contract is
package `com.local.transitsf`, activity `.MainActivity`; demo/dashboard can be
launched with:

```sh
adb shell am start -n com.local.transitsf/.MainActivity --ez demo true
```

Other supported intent extras:

```sh
# screen is chooser, location, or places
adb shell am start -n com.local.transitsf/.MainActivity \
  --ez demo true --es screen chooser

# optional focused index and theme (light or dark)
adb shell am start -n com.local.transitsf/.MainActivity \
  --ez demo true --es focus 2 --es theme dark
```

`screen` and `focus` are string extras. No live transit feeds should be used
for emulator/demo validation.

## Installation notes

Installed the ARM64 JDK through Homebrew's user-space formula because the
Temurin cask's system installer requires interactive administrator approval.
Android SDK components came from Google's Android SDK repository via
`sdkmanager`: platform-tools, platform 35, Build Tools 35.0.0, emulator, and
the API 35 Google APIs ARM64 image. No Android Studio was installed; command
line tools are sufficient for this port and avoid a large IDE installation.

# LoomDesktop

LoomDesktop runs Loom screens in a GPUI window on macOS, Linux and Windows. LoomCompiler and LoomCore compile, run and lay out the screen. GPUI shapes the text and paints. The `loom_media` crate decodes pictures, GIFs, stickers and video.

## Run

```sh
./LoomDesktop
./LoomDesktop fixtures/settings.root.loom
./LoomDesktop my.loom --mock my.mock.json --prelude prelude.loom
```

Without arguments it opens a list of screens. Escape returns to the list. `--help` prints every option.

Video needs `ffmpeg` with libvpx beside the program or on PATH. The Windows package has it. Linux needs a Vulkan driver, Wayland or X11, fontconfig and libxkbcommon.

## Telegram screens

`fixtures` has the screens and mock data. The prelude, contracts, icons, theme and strings are private, so they are not in this repository and public packages don't have them. Make them from a Telegram for macOS checkout:

```sh
python3 sync-fixtures.py <telegram checkout>
```

This fills `assets`. To see the Telegram screens in a downloaded package, copy `assets` next to the program.

## Build

```sh
./package.sh
```

The result is `dist/LoomDesktop`, with a `.tar.gz` beside it on macOS and Linux. It needs Rust, Swift 6.2 and, on macOS, Xcode's Metal toolchain. `LOOM_HOST_CAPTURE=0` leaves out `--shot`.

## Check

`--shot` draws without a window and saves a PNG. The steps before it go through GPUI's event dispatch in order:

```sh
./LoomDesktop demo/welcome.loom --click 60,220 --click 200,220 --type Loom --scroll 200,500,0,-200 --shot out.png
```

`--preedit text@start,end` sets marked text the way an input method does and `--commit text` commits it. The range is the selection inside the marked text in UTF-16 units.

Surface lifetime is covered without a desktop session. Resize updates the surface and keeps coverage. A minimized window skips redraws until it is restored at the same size. Losing the surface, closing, and opening again resets text and image counts, and the last close leaves zero live surfaces:

```sh
cargo test --manifest-path ../gpui/Cargo.toml --features capture --locked
cargo test --manifest-path Tests/lifecycle/Cargo.toml
swift test --filter SurfaceLifecycleTests
```

`swift test` needs `libloom_gpui` on the library search path, built with the capture feature.

## Input methods

Text fields take composition from the system: `zwp_text_input_v3` on Wayland, IMM32 on Windows, NSTextInputClient on macOS. Every offset that crosses `loom_host.h` counts UTF-16 units and never splits a character's surrogates. Each focus starts a new session number and edits from an older session are dropped. Blur keeps the marked text, Escape removes it, and one composition is one undo step. A secure field turns the input method off and never passes its text to the system.

`Tests/ime` replays one scenario through a real input method and compares the results:

```sh
python3 Tests/ime/check.py replay dist/LoomDesktop
python3 Tests/ime/linux.py dist/LoomDesktop 1.5 out/linux
powershell -ExecutionPolicy Bypass -File Tests\ime\windows.ps1 -App dist\LoomDesktop -Out out\windows -Dpi 144
python3 Tests/ime/check.py compare out/linux/trace.log out/windows/trace.log
python3 Tests/ime/check.py caret out/linux/trace.log out/linux/caret.png 1.5 caret
```

The first line needs no window or input method. The Linux run starts its own headless sway with fcitx5 and mozc, so install `sway grim fcitx5 fcitx5-mozc fonts-noto-cjk`. The Windows run needs the Japanese language with MS-IME and an unlocked desktop at the given DPI. It sends real keys and clicks, so leave the desktop alone until it ends. Both write a trace, screenshots and the peak memory. `caret` fails when the rectangle given to the system is more than one logical pixel from the painted caret.

## Windows clipboard

With the portable PlatformServices package beside Loom in a Telegram checkout, LoomDesktop installs the Windows general pasteboard at startup. For separate checkouts set `LOOM_PLATFORM_SERVICES` to the absolute path of that package. The package must build on Windows. The standalone demo without this dependency retains GPUI's text clipboard. The provider delegates named boards and other services to the installed platform.

Windows publishes Unicode text, UniformResourceLocatorW with a plain text fallback, ordered wide CF_HDROP paths and the registered PNG format. The limits are 4 MiB each for text and file lists, 4,096 paths, 128 KiB for URLs and 16 MiB for PNG. Readers choose the first usable type in their own preference order. A sequence change invalidates an in-progress read or incremental write. Each copy starts a new offer. Use `setData(_:forType: .png)` for encoded bytes. The host cannot render clipboard images without an isolated decoder.

Run `swift test` here with the desktop GPUI library on the library search path. On Windows put its directory on PATH as well. The default tests use a fake owner. Set `LOOM_CLIPBOARD_SMOKE=1` for native round trips, fixture comparison and the handle check. Set `LOOM_CLIPBOARD_INTEROP=1` in an unlocked, disposable Windows desktop to also exercise Notepad and Explorer. These tests replace the clipboard and the interactive test sends keyboard input. Keep the desktop idle until it finishes.

## Linux file panels

With the same PlatformServices package, LoomDesktop on Linux installs file panels backed by the FileChooser portal. The Rust host owns the D-Bus connection and checks every reply: the sender must own the portal's name, and a selection holds at most 4,096 `file://` URIs of up to 32 KiB each. Swift receives only the result. Without a session bus the installed panels stay in place.

`swift test --filter LinuxPortalTests` skips the native test by default. In a disposable X session with a portal, set `LOOM_PORTAL_SMOKE` to a program that operates the dialog. It receives the step name and the folder.

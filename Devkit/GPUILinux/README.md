# GPUI Linux surface

Standalone Linux window that opens a GPUI surface, draws a two-stop gradient and a trimmed ring at two fixed phases, then resizes, closes, and reopens. The example stays inside this folder. It does not use the Telegram app, the macOS backend, or the shared Loom bridge.

## Window system

This example uses **X11**. GPUI is built with the `x11` feature only.

Display prerequisites:

- An X11 session with `DISPLAY` set (XWayland is enough when `DISPLAY` is present)
- A Vulkan or OpenGL adapter. Mesa llvmpipe/lavapipe is enough on a software rasterizer
- Build packages on Debian or Ubuntu:

```sh
sudo apt install build-essential pkg-config libfontconfig-dev \
  libxkbcommon-dev libxcb1-dev libxkbcommon-x11-dev libvulkan1 \
  mesa-vulkan-drivers
```

`WAYLAND_DISPLAY` is unused. Leave it unset if both variables exist, so the process stays on X11.

## Headless tests

`cargo test` drives a fake surface. It does not open a display.

```sh
cargo test --manifest-path Devkit/GPUILinux/Cargo.toml
cargo test --manifest-path Devkit/GPUILinux/Cargo.toml -- --nocapture
```

The tests print `open`, `resize`, `close`, and `reopen`, then compare gradient direction, ring coverage at both phases, resize dimensions, and resource counts after reopen. They also assert zero live surfaces after the final close and no redraw while idle. Lifecycle lint starts at 4 missing traces and must reach 0.

## Target OS smoke command

On a Linux machine with an X11 display:

```sh
DISPLAY="${DISPLAY:-:0}" cargo run --manifest-path Devkit/GPUILinux/Cargo.toml -- --smoke
```

`--smoke` opens one window, submits both ring phases, resizes, closes, reopens, and closes again. Without `--smoke`, the same binary opens one interactive window and paints the gradient and both ring phases until the window closes.

```sh
DISPLAY="${DISPLAY:-:0}" cargo run --manifest-path Devkit/GPUILinux/Cargo.toml
```

Headless lifecycle without a display:

```sh
cargo run --manifest-path Devkit/GPUILinux/Cargo.toml -- --headless
```

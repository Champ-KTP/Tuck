# Tuck 2

<a href="https://github.com/Champ-KTP/Tuck/releases/download/v2.5.9/Tuck-2-preview.mp4">
  <picture>
    <source media="(prefers-reduced-motion: no-preference)" srcset="docs/tuck-2.webp">
    <img src="docs/tuck-2.jpg" alt="Tuck hides five selected icons behind a dot. The audio control, Wi-Fi, battery and clock stay visible. Download the short demo." width="100%">
  </picture>
</a>

**Keep the icons you use most in sight.** Tuck the rest behind one dot on your Mac. Click to bring them all back, or pick just one from a floating bar. After setup, System Settings can stay closed.

**[Download Tuck 2.5.9](https://github.com/Champ-KTP/Tuck/releases/tag/v2.5.9)** · [Demo video · 16.5 seconds, MP4](https://github.com/Champ-KTP/Tuck/releases/download/v2.5.9/Tuck-2-preview.mp4) · [English guide](docs/Guide.md) · [คู่มือภาษาไทย](docs/Guide.th.md)

For **Apple silicon** and **macOS 27 or later**. On macOS 26, see the [original 1.0 release](https://github.com/Champ-KTP/Tuck/releases/tag/v1.0). The demo uses sample icons and slows down the motion for clarity.

## Two ways to use the dot

| Choose under **On click** | What happens |
| --- | --- |
| **Floating Bar** · default | Click the dot, then pick one running app. Option-click the dot for the whole group. |
| **Show / Hide** | Click once to reveal your selection in the menu bar. Click again to tuck it away. When space is tight, scroll through a row of shortcuts beside the dot. |

Right-click the dot for **Manage Icons…**. Choose which apps to tuck, drag saved apps into order and adjust **Liquid Glass** for both modes. A new app stays visible until you select it. Try **Line**, **Thin Chevron** or **Ellipsis** under **Icon Style** if you prefer a different handle.

## Install

1. **Upgrading from 1.0?** [Show your hidden icons first](docs/Guide.md#upgrade-from-tuck-1), then quit the old copy.
2. Download the [DMG](https://github.com/Champ-KTP/Tuck/releases/download/v2.5.9/Tuck-2.5.9.dmg) or [ZIP](https://github.com/Champ-KTP/Tuck/releases/download/v2.5.9/Tuck-2.5.9.zip). Move **Tuck.app** to Applications and open it. Keep one installed copy.
3. Follow the [setup prompts](docs/Guide.md#first-launch) for the Control Center file and Accessibility. Select one app to try. Right-click Tuck or reopen the app to change your choices.

The download uses an ad hoc signature with hardened runtime. It has no Developer ID signature or Apple notarization. macOS may block first launch. Read [Apple’s guidance on opening apps](https://support.apple.com/en-us/102445) and [check the download](docs/Guide.md#check-the-download) before deciding whether to proceed. You can also build from source.

## What changed in Tuck 2

- **Per-app control.** Tuck 2 uses the saved menu bar file and the preferences service. The System Settings window used by version 1 is no longer part of everyday clicks.
- **Room around the notch.** The row adapts to the current position of Tuck and its neighbours. When needed, scroll both ways to reach other apps. One borderless glass background stays in place.
- **A quieter click.** The group opens from the handle and folds back. Version 2.5.9 keeps the Line handle and row from lighting up on press on a fixed menu bar.
- **Optional controls.** Keep your group beside Tuck or tuck the Focus icon separately. Your active Focus mode stays the same. macOS manages Live Activities and the microphone, camera and protection indicators.

## Privacy and recovery

Tuck keeps its choices, file bookmarks and pending restores on your Mac. It uses Accessibility to find icons and request menu actions. Hiding needs access to `group.com.apple.controlcenter.plist`. Only optional grouping needs `com.apple.MenuBar.plist`. Tuck does not need Full Disk Access, Screen Recording, an account or a background network service.

Quit normally to restore switches Tuck changed. macOS can change its internal formats between updates. See [permissions and recovery](docs/Guide.md#permissions-and-recovery) if an icon stays hidden or a file becomes unavailable.

## Build and verify

On an Apple silicon Mac with the macOS 27.3 SDK or newer and Swift 6, run these checks from the repository root. They leave the installed app in place.

```sh
zsh build.sh --check
zsh test.sh --ui
```

The [developer guide](docs/Development.md) covers local installation, packaging, diagnostics, resource measurements, real menu bar checks and rollback.

[MIT license](LICENSE) · [Support Tuck on Ko-fi](https://ko-fi.com/champktp)

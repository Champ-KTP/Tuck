# Tuck 2 user guide

[Home](../README.md) · [คู่มือภาษาไทย](Guide.th.md) · [Download 2.5.9](https://github.com/Champ-KTP/Tuck/releases/tag/v2.5.9) · [Watch the illustrated demo (MP4)](https://github.com/Champ-KTP/Tuck/releases/download/v2.5.9/Tuck-2-preview.mp4)

Tuck keeps selected app icons behind a small handle in the Mac menu bar. Start with an app you only need occasionally, such as a clipboard manager. Keep your most-used icons visible.

**Already installed?** Jump to [first launch](#first-launch), [click modes](#choose-what-a-click-does) or [troubleshooting](#troubleshooting).

## Upgrade from Tuck 1

Version 2 needs an Apple silicon Mac running macOS 27 or later. On macOS 26, stay with [version 1.0](https://github.com/Champ-KTP/Tuck/releases/tag/v1.0) and its [original guide](https://github.com/Champ-KTP/Tuck/blob/v1.0/README.md#using-tuck).

1. In 1.0, right-click Tuck. To keep icons visible during the change, choose **Hide Again After → Never**. Make a note of your usual delay.
2. Choose **Show Tucked Icons**. If the menu already says **Hide Tucked Icons**, leave the icons visible. Confirm that the running apps’ icons are back, then choose **Quit Tuck**.
3. If you already quit with icons hidden, restore the affected app switches once in **System Settings → Menu Bar**. Version 2 leaves switches that were already off alone.
4. Replace the old app in the same Applications folder and complete [first launch](#first-launch). Both versions use the same preferences for your saved list, handle style and delay. Check the list for renamed apps or helpers. Restore your usual delay if you chose **Never**.
5. For the familiar click-to-reveal behaviour, choose **On Click → Show / Hide**. The new default is **Floating Bar**.

### Check the download

Get either the [DMG](https://github.com/Champ-KTP/Tuck/releases/download/v2.5.9/Tuck-2.5.9.dmg) or [ZIP](https://github.com/Champ-KTP/Tuck/releases/download/v2.5.9/Tuck-2.5.9.zip) from this project. To check the downloaded bytes, compare the output for your file with the matching line in [SHA256SUMS.txt](https://github.com/Champ-KTP/Tuck/releases/download/v2.5.9/SHA256SUMS.txt).

```sh
shasum -a 256 ~/Downloads/Tuck-2.5.9.dmg
```

For the ZIP, replace `.dmg` with `.zip`. A mismatch means you should discard the file. A match checks file integrity only. The build uses an ad hoc signature and hardened runtime, without Developer ID signing or Apple notarization. macOS may block it. Review [Apple’s app security guidance](https://support.apple.com/en-us/102445). If in doubt, stop and [review or build the source](Development.md#build-and-verify).

### Install

Open the DMG and drag **Tuck.app** to Applications, then eject the image. For a ZIP, unzip it and move the same app to Applications. Keep a single copy. Open the installed app. Tuck lives in the menu bar, so look for a small **dot** near the clock. If you chose another style before, look for that symbol instead.

## First launch

Follow the prompts you see. Tuck remembers successful file choices on this Mac. You can close System Settings after setup.

| When Tuck shows | What to do |
| --- | --- |
| **Menu bar file unavailable** | Click **Choose File…**. In **Tuck • Menu Bar Access**, select only `group.com.apple.controlcenter.plist` and click **Allow**. This lets Tuck use the per-app visibility switches. |
| **Accessibility access needed** | Click **Allow Accessibility**. Review the macOS prompt for Tuck. If needed, enable Tuck under **System Settings → Privacy & Security → Accessibility**. Return to Tuck. |
| **Reading menu bar…** | Let the scan finish. If it offers **Retry**, click it after the menu bar is available. |

Right-click the handle and choose **Manage Icons…**. Before setup finishes, this item can say **Open Tuck…**. Opening Tuck again from Applications also brings up this window.

<img src="chooser.png" width="480" alt="Manage Icons with Floating Bar selected, Liquid Glass at 35%, three saved sample apps and Audio Mixer left visible.">

*Example selection in the Tuck 2.5.9 interface. Cloud Sync, Clipboard and Focus Timer are tucked. Audio Mixer stays visible.*

### Try it with one app

1. Start an app that has a visible menu bar icon. Type its name in **Find an app**.
2. Turn its switch **on** under **Other apps**. It moves to **Saved**. If the group is open, click **Hide Again**. Turn the switch off to leave that app visible.
3. Clear the search and drag the three-line handles under **Saved** to arrange your shortcuts. **Not active** keeps the saved choice until the app runs again.
4. Click **Show All**, then **Hide Again**. Check that the other icons stay visible. With **Floating Bar** selected, you can also try **Open Bar** and **Close Bar**.

New apps need your selection before Tuck hides them. An app and its helper can share one macOS switch. All icons assigned to that switch move together.

## Choose what a click does

Set **On click** in the window or right-click the handle and choose **On Click**.

| Mode | Gesture | Result |
| --- | --- | --- |
| **Floating Bar** | Click the dot | Running favourites appear below the menu bar in your saved order. Click a shortcut to reveal the app and request its menu. |
| **Floating Bar** | Option-click the dot | Show or hide the entire selection. The diagonal arrows in the bar also show the group. |
| **Floating Bar** | Click the sliders | Return to the icon chooser. Press Esc or click outside the bar to close it. |
| **Show / Hide** | Click, then click again | Reveal the group in the menu bar, then tuck it away. On a fixed menu bar, release inside the handle to toggle. Drag off before releasing to cancel. |

If a menu does not open automatically, click its revealed icon. On macOS 27.3 or later, permission for the menu bar and permission to act on an individual app can differ.

### Make space and adjust the look

- **Grouping** is optional. Beside **Keep icons together beside Tuck**, click **Choose File…**. In **Tuck • Icon Order**, allow only `com.apple.MenuBar.plist`. With enough room, the selected icons sit together beside the handle. You can cancel and keep using both modes.
- **Near the notch**, Tuck checks the handle, neighbours and available space, including a visible My Notch panel. If native icons would overlap, a scrollable row opens beside the handle. Swipe horizontally, use the mouse wheel or click the chevrons. Scroll past the selection to reach other apps on either side. Their softer shortcuts stay outside your saved set.
- **Liquid Glass** changes the entire group in both modes. Move from **Clear** (0%) to **Frosted** (100%). The default is 35%. Try the slider with the bar open. The icons stay sharp. The system’s Reduce Transparency and Reduce Motion settings take priority.
- Right-click for **Hide Again After**. Choose 5, 10 or 30 seconds, 1 or 5 minutes, or **Never**. The default is 10 seconds after a reveal. **Launch at Login** starts Tuck with your session.
- **Icon Style** offers **Dot**, **Line**, **Thin Chevron** and **Ellipsis**. Dot becomes a ring when open. Line changes from one stroke to two. To move the handle, hold Command and drag it in the menu bar.

[See the four handle styles](icon-styles.png)

## Permissions and recovery

Tuck keeps your saved choices, file bookmarks and pending restores locally. It needs no Full Disk Access, Screen Recording, microphone or camera access. The file picker opens the expected folder. If the name differs, cancel. Never select a folder or upload your preference files.

| Control | Scope and how to undo it |
| --- | --- |
| **Menu Bar Access** | Tuck works with the individual switches in `trackedApplications`. Right-click **Forget Menu Bar File… → Restore & Forget** to restore the switches and remove this bookmark. Your saved list remains. |
| **Accessibility** | Tuck finds icons and requests menu actions. To revoke it, first restore your icons and quit Tuck, then remove its access in macOS. |
| **Keep icons together beside Tuck** | Tuck uses only `TrailingItemPreferredPositions` in the second file. Turn grouping off to forget the file. Confirmed positions stay in place. If offered, **Forget Icon Order File** removes a saved choice that is no longer active. |
| **Tuck the Focus icon** | Off by default. This changes only the Focus icon’s visibility. **Show All**, the moon in the Floating Bar, turning the option off or normal quit restores the original display preference. Focus itself stays active or inactive as before. |

macOS controls Live Activities and the microphone, camera and protection indicators. Tuck cannot add those to the hidden set. If Focus normally appears only while active, restoring the setting may leave its icon invisible while Focus is off.

## Troubleshooting

| Symptom | Try this |
| --- | --- |
| The dot is hard to find | Reopen the installed app. Check **Icon Style** for a line, chevron or ellipsis. Make room in the menu bar if macOS has moved items into overflow. |
| A new app is missing | Start it, enable its own menu bar icon and reopen **Manage Icons…**. Clear the search. Look for the parent app if it uses a helper. |
| The bar appears instead of all icons | Option-click once, or choose **On Click → Show / Hide**. |
| An icon stays hidden after a crash | Reopen Tuck, restore the requested file access if needed, then choose **Show Tucked Icons** or **Show All**. Quit normally after the icons return. |
| **Menu bar unavailable** after login or wake | Give macOS time to restore the bar. Tuck retries briefly. Click Tuck or **Retry** once the bar is ready. If asked, reselect the exact file. |
| **Couldn’t update the menu bar** | Pause other menu bar managers, check the affected app switches and use **Retry**. Avoid changing the same switches in two places at once. |
| **Unsupported menu bar format** | Tuck stops writes when the underlying format changes. Check for a compatible release. Avoid editing the preference files manually. |

**To remove Tuck**, turn off **Launch at Login**, grouping and the optional Focus setting. Use **Forget Menu Bar File… → Restore & Forget** and confirm that your icons are back. Choose **Quit Tuck** and remove the app. Removing the app alone can leave local preferences in place.

[Developer notes and verification](Development.md) · [Report a problem](https://github.com/Champ-KTP/Tuck/issues)

# Developing Tuck 2

[Home](../README.md) · [User guide](Guide.md) · [คู่มือภาษาไทย](Guide.th.md)

Tuck is a Swift 6 menu bar app for Apple silicon. The release target is macOS 27.0. Use the Xcode Command Line Tools with the macOS 27.3 SDK or newer to compile the per-app Accessibility checks. The app links against system frameworks.

## Build and verify

Run these commands from the repository root. The first builds a temporary candidate. The second exercises the UI offscreen in a logged-in Mac session. Neither installs the app.

```sh
zsh build.sh --check
zsh test.sh --ui
```

Run `zsh build.sh --check` to exercise simulated menu switches, order recovery, group geometry, glass levels and bookmark migration on a disposable local file, build the candidate, verify its signature and hardened runtime, and compare disk usage without installing. `zsh test.sh` runs the data tests. Use `zsh test.sh --ui` for the offscreen AppKit scrolling, button routing and glass tests. These include a transparent width reservation, a late neighbour, a right-anchored glass reveal, stationary shortcuts, interrupted animation, fractional screen coordinates, Reduce Motion, both extremes of the range, stationary glass coverage, new or removed neighbours, stale clicks and converting padded and full-colour icons to templates.

### Local installation and rollback

The build script uses a local ad hoc signature with hardened runtime. It does not sign with Developer ID or submit a build for notarization. It installs to `~/Applications/Tuck.app`. If you already use a copy in `/Applications`, keep one installation and avoid running a second copy.

1. Before changing a running version, use `zsh build.sh --measure` with Tuck idle. Record the installed size, CPU, memory and change in idle wakeups over five seconds. Repeat under comparable conditions after the update. These are indicators of resource use. Direct battery consumption requires separate measurement.
2. Quit Tuck normally to restore its switches. Run `zsh build.sh` to test, build and install the candidate. An update keeps the old contents under the private `~/Applications/.Tuck-update` directory. A first install has no previous version to restore.
3. Run the installed app and complete the [real menu bar checks](#real-menu-bar-checks) below.
4. Compare `--measure` results and investigate regressions. Only after the functional checks pass, run `zsh build.sh --finish` on a normally running update. Running this command confirms that the updater completed the manual checks. It verifies build identity and signature, samples the running app and removes only that update's recovery copy. It cannot observe the earlier manual checks. For a failed update, quit Tuck, run `zsh build.sh --rollback`, then reopen the restored build. Never discard the recovery copy to bypass a failed check.

Measurements exit after sampling. No helper or schedule is installed. For diagnosis, launch Tuck with `-debugLog` and direct stdout to a private temporary file. Remove the diagnostic files after verification. Normal launches do not create log files. Use the launch argument for this version. The old persistent logging preference from version 1 is no longer the control. Keep logs private as they can contain menu details.

### Real menu bar checks

- **Everyday use.** With System Settings closed, try both modes, one app menu, a helper, a neighbour outside the selection, automatic hiding, normal quit and relaunch. Check saved settings, login status and existing permissions. Try the physical button and the signal toggle separately.
- **Layout.** With grouping enabled, check that the unselected neighbour stays outside the capsule and returns on collapse. Test the handle with neighbours on both sides. Check scrolling in both directions, the safe gap beside a visible My Notch panel and the original icon positions after closing. At either end, glass must cover the entire viewport. Test apps starting or quitting while Floating Bar is open.
- **Animation.** Verify that the handle clears at its original width before reserving space and reappears after the gap opens. Glass grows left from Tuck and the controls remain fixed. Check a narrow row at both ends for flashes. Reverse during reservation, expansion and collapse. Verify that the gap lasts through the final closing frame and that no old completion closes a reopened row.
- **Glass.** Try the two slider limits and a value between them. Change modes, relaunch and check that the setting persists and icons stay clickable. Check Reduce Motion and Reduce Transparency.
- **Line.** For press feedback, hold the left mouse button on Line in both the compact and expanded states. Check that neither the handle nor the row lights up. Release inside to toggle once and outside to cancel. Check a second press during each width change. The compact target should stay in place and remain separate from the shortcuts. Check Option-click, right-click, and Command-drag separately. The AppKit test holds and releases local mouse events and checks the target at both widths. An Accessibility press or signal skips mouse tracking, so also verify with the physical mouse.
- **Permissions and wake.** Exercise Focus visibility only with consent. After changes to session handling, check recovery after a normal unlock, a late menu, an early unlock, a missed signal followed by a click, cancellation on sleep and a denied permission. Do not lock a user’s Mac for a test. After file-access changes, confirm the diagnostic reports a persistent file on a fresh launch. Check cold login at the next user-initiated reboot. An app restart alone cannot establish reboot behaviour.
- **Cleanup.** Leave the user's selection, mode and settings as found. Keep the recovery copy until the checks pass.

### Optional signals

When scripting a known running Tuck process, `SIGUSR1` toggles the selection and `SIGUSR2` opens the chooser. `SIGTERM` requests a normal quit. A signal cannot verify physical pointer tracking or press feedback.

## Package a release

Run `zsh build.sh --package` on a Mac with the required SDK. The script builds a fresh candidate, runs the data tests, verifies the app and produces a compressed read-only DMG, a ZIP and `SHA256SUMS.txt` in a new `dist/Tuck-<version>/` directory. It leaves the installed app alone and stops if that output directory already exists.

Before publishing a version, check the following.

1. Match the tag, version, build number, minimum OS and architecture to `Info.plist` and the compiled binary. Check permissions, stored data, links and resource use. Run the data and UI checks again with release optimizations when changing the app.
2. Verify the checksums in the output directory with `shasum -a 256 -c SHA256SUMS.txt`. Mount the image read-only and extract the ZIP separately. Compare the two app bundles, check the executable bit and run `codesign --verify --strict --verbose=2` on each app. Include the license and exclude local preferences, bookmarks, working files and promotional assets.
3. Update both user guides, the README, release notes and any media affected by UI changes. Include the signing status and upgrade instructions. Keep the previous tag and downloads available.
4. After publishing, verify the public links, download the assets again and compare their sizes and hashes to the local files.

## What Tuck can change

### Discovery and file access

Tuck uses Accessibility for menu bar discovery and to request menu actions. On macOS 27.3 or later it checks the menu host and, on a click, the selected app separately. Without access to an app’s actions, Tuck leaves the icon available for a manual click. To hide icons, it asks for a single Control Center file through the standard Open panel. Choose only `group.com.apple.controlcenter.plist`. The app validates the path, remembers the file choice locally and uses the preferences service to read or change the `trackedApplications` value. **Forget Menu Bar File…** restores Tuck’s switches and removes the saved bookmark. You can keep System Settings closed.

Since 2.3.1 Tuck has used an explicit [security-scoped bookmark](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox) for this file. The [temporary scope](https://developer.apple.com/documentation/foundation/nsurl/bookmarkcreationoptions/withoutimplicitsecurityscope) in 2.3 can expire on reboot. Tuck upgrades a still-working choice after it reads the menu list and validates the replacement bookmark. It rejects mismatched paths, links and non-regular files. If macOS has already invalidated the old choice, use **Choose File…** once to select that same file.

At login, a temporarily unavailable saved file or preferences service gets four delayed retries over about 29 seconds. Tuck then waits for a relevant app, screen, unlock or user event. It keeps pending restore records and retries a requested hide after reconnecting. It never opens a file dialog for a background retry.

Tuck only turns off switches that were on. It records the IDs it changed in its own preferences before writing. Show, normal quit and sleep restore those switches. After forced termination the switches may stay off until you reopen Tuck. It recovers the pending changes and then applies the saved selection. Quit Tuck normally before removing it. If access was revoked, reselect the file so recovery can finish. The saved selections and the small pending restore list are needed for these behaviors.

### Grouping and available space

Grouping has a separate file choice and bookmark. Only `TrailingItemPreferredPositions` in the chosen `com.apple.MenuBar.plist` is used. Tuck places the selected items beside its own position and preserves the weights of other apps and system modules. It checks the result and rolls back unconfirmed edits without overwriting a later change to a position. If access is missing or declined, normal hiding and Floating Bar still work. No file prompt is needed for the slider. Its only stored value is one integer in Tuck’s settings.

Tuck checks the actual dot position, the space used by its neighbours, screen geometry and the width of the chosen items each time you expand. On a Mac with My Notch, it also uses the on-screen bounds of its top panel and allows space for the larger compact Live Status. This calculation uses window geometry only. No My Notch content, screenshot, status history or saved geometry is needed.

When the native buttons fit, they remain clickable through one borderless wash on the menu bar. When they would overlap the notch or the system overflow control, Tuck reserves width in its own status item and presents app shortcuts there. The original switches stay tucked and this path does not rewrite menu order. The scrollable row follows the right edge of the Tuck button. If the system cannot allocate a safe slot it is placed just below the menu bar. Tuck does not click the overflow indicator. System and privacy indicators are never shortcuts. The floating window clips the outer edge of its [native glass material](https://developer.apple.com/documentation/appkit/nsglasseffectview). Both views release their panels and placement observers when dismissed.

### Pointer handling and animation

On a visible, fixed menu bar, a nonactivating window takes mouse clicks over the compact Tuck handle. It has no pressed appearance. The system button underneath still draws the icon and handles Accessibility actions. Tuck keeps this target in place while its own slot changes width. It checks the position on entry and on release, and discards an old target when the handle moves. If the position is ambiguous, outside the menu bar or intersects another control, the native button handles input. Command-drag still uses macOS. Tuck checks modifier changes only while hovering the handle or finishing Command-drag. It does not read typed characters, record mouse paths or install an event tap. The surface is removed on sleep or session suspension. No timer runs to track the pointer.

The scrolling row opens in two stages. First Tuck clears the whole button at its original width, including any press highlight. The transparent button stays clickable while it reserves an empty space so neighbouring buttons can move aside. It checks the original trailing edge, the available area and adjacent edges twice, with a short settling interval. It prepares the panel out of sight during that interval. If the slot cannot be confirmed after a bounded number of checks, the row opens below the menu instead. A second click cancels either stage.

The system status button draws only the Tuck handle. The glass, arrows and shortcuts stay in a separate panel clipped to the confirmed area. Once the gap is clear, the glass opens from its edge next to the Tuck handle toward the left over 150 ms. A soft reveal follows over 225 ms, leaving every shortcut in its final position. The window stays inside the confirmed gap throughout. A press in a part of the row that is still hidden cannot launch a shortcut. Scrolling finishes the opening effect immediately.

On a click to hide or on automatic hide, the shortcuts fade from left to right and the glass retracts toward Tuck in 150 ms. Tuck releases the reserved space only when the effect is complete. Clicking the handle again during that interval reverses the animation on the current page. Reduce Motion skips both animations. A layout change, sleep or a menu action can close the strip immediately. For native icons next to Tuck, the glass opens inside the selected group and macOS controls the icons. A detached group or a row below the menu bar fades in where it is. Scrolling moves only the contents inside the glass. The row uses template images up to 16 pt after trimming transparent margins. AppKit draws the shortcuts over the glass in the menu button's appearance using the dynamic label colour. The full column remains clickable.

### Shortcut images

Floating Bar uses 28 pt marks. Tuck first looks for a neutral menu bar template in the running app or its menu helper. It uses known resource names and common template names through AppKit in `/Applications` or `~/Applications`. Support depends on how each app packages its icon. Otherwise it makes a monochrome mask from the app icon supplied by macOS, falling back to a letter for indistinct images. These are shortcuts and do not mirror live badges or private status. A small in-memory cache holds up to 24 marks. No image files are saved. Opening the row, scrolling and app or position changes refresh the shortcut list without adding a repeating timer. A new neighbour does not change the saved selection.

### Focus and macOS indicators

The optional Focus control uses only the display value `FocusModes` in Control Center for this Mac. It is read only while selected or pending recovery. The default (absent) preference is restored by removing the temporary value. A change made elsewhere takes precedence. Unknown values are left alone.

Tuck leaves the microphone, camera, Live Activities and protection controls to macOS. [Apple describes the privacy indicators](https://support.apple.com/en-euro/guide/mac-help/mchl50f94f8f/27/mac/27) and the [duration of a hidden Live Activity](https://support.apple.com/en-us/120684). Tuck never dismisses activities or changes privacy permissions. It does not use a global menu filter, screen recording, a camera monitor, keyboard event capture from other apps, an administrator helper or a network service. The Support menu command opens a web link only when chosen.

### Format changes and recovery

The macOS list format, order weights and numeric Focus icon settings are undocumented and may change. Tuck checks the schema, skips protected or ambiguous entries, rechecks for concurrent edits and reads the result back. macOS provides no atomic compare-and-swap for the whole list. Avoid editing the same switches in two menu managers at once. Restore availability depends on macOS keeping the list readable. If macOS wakes before the menu is available, Tuck accepts an early unlock and retries a missing menu at most four more times over about a minute after the initial recheck. While waiting, the first application activation can trigger one earlier read. Tuck uses no application details from that notification. A successful read stops recovery. If the menu is still unavailable, unlocking or clicking Tuck can retry. No repeated background timer or extra permission is needed.

## Design references

Tuck uses its own Swift implementation and artwork. Earlier design research included Ice 2 (Teddy Chan, based on Jordan Baird’s Ice, GPL-3.0-or-later, revision `ea2a9e496483854b429c5cc28626555bd964d164`) and the [Thaw menu bar behavior notes](https://www.getthaw.app/docs/thaw/frequent-issues).

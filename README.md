# Monitor Brightness (DDC/CI) — KDE Plasma 6 widget

Control the brightness of **external monitors** right from the Plasma panel.
Talks to Plasma's own brightness service when it manages your monitors, and to
[`ddcutil`](https://www.ddcutil.com/) directly when it doesn't: no daemon, no root.

[![KDE Store](https://img.shields.io/badge/KDE%20Store-Monitor%20Brightness-1d99f3?logo=kde)](https://store.kde.org/p/2383694/)

![In the taskbar](screenshots/taskbar.png)

![Panel close-up](screenshots/panel.png)

![Popup](screenshots/popup.png)

## Features

- Slider and percentage directly in the panel (both optional)
- **Scroll** over it to change brightness in steps (default 5%)
- **Middle-click** to jump to 100% and back
- Popup with a slider and presets for **each** monitor
- Multi-monitor: the panel slider can drive all monitors at once
- Stays in sync instantly with brightness keys, Plasma's own applet and other tools
- **Dimming-aware:** when Plasma dims an idle screen, the widget keeps showing and setting your
  normal brightness, and Plasma restores it correctly when you come back
- Works in horizontal and vertical panels; shows the full view when placed on the desktop
- Clear messages when ddcutil is missing, permissions are wrong, or no monitor answers

## Requirements

- KDE Plasma 6 (developed and tested on 6.6)
- Nothing else if *System Settings → Display* already shows a brightness slider for the monitor.
  Otherwise `ddcutil` 1.4 or newer (`sudo apt install ddcutil`, `sudo dnf install ddcutil`, `sudo pacman -S ddcutil`)
- DDC/CI enabled in the monitor's on-screen menu (it is on by default on most monitors)
- Access to `/dev/i2c-*`. Most distributions grant it to the logged-in user once ddcutil
  is installed. If not: `sudo usermod -aG i2c $USER`, then log out and in.
  See <https://www.ddcutil.com/i2c_permissions/>.

Check that it works from a terminal first: `ddcutil getvcp 10`.

## Install

**From the [KDE Store](https://store.kde.org/p/2383694/):** right-click the panel → *Add Widgets…* →
*Get New Widgets…* → *Download New Plasma Widgets* → search for **Monitor Brightness**.

**From a release file:** download the `.plasmoid` and run

    kpackagetool6 -t Plasma/Applet -i com.teramips.ddcbrightness-*.plasmoid

**From source:**

    git clone https://github.com/pavel-teramips/plasma-ddc-brightness
    kpackagetool6 -t Plasma/Applet -i plasma-ddc-brightness/package

Then add **Monitor Brightness (DDC/CI)** to your panel. To update an installed copy, use `-u` instead of `-i`
and restart Plasma (`plasmashell --replace &`).

## Settings

Right-click the widget → *Configure…*: slider visibility and width, percentage label, scroll step,
middle-click value, presets (comma-separated), whether the panel slider controls all monitors,
and how often to re-read the monitors.

## How it works

**Preferred: Plasma's brightness service** (PowerDevil, D-Bus `org.kde.ScreenBrightness`). The widget lists the
displays PowerDevil manages, sets them with `SetBrightnessWithContext`, and listens to `BrightnessChanged` for live
updates. PowerDevil applies idle dimming as a separate ratio, so the value the widget sees and sets is always the
normal brightness. Using the same service as Plasma also avoids two programs fighting over the monitor.

PowerDevil waits about half a second to a second before writing to a DDC monitor. To make scrolling feel
immediate, when ddcutil is installed and can reach the same monitor, the widget also writes the new value directly,
while still telling PowerDevil, so both stay in agreement.

**Fallback: ddcutil.** If PowerDevil isn't running or manages no display,
`package/contents/code/ddcbright.sh` wraps three ddcutil calls (`detect`, `getvcp 10`, `setvcp 10`), run through
Plasma's executable data engine. Slider moves are coalesced per monitor, so dragging never queues up a backlog of
slow DDC writes. In this mode the widget re-reads the monitors periodically (configurable).

## Building

    ./build.sh        # -> dist/com.teramips.ddcbrightness-<version>.plasmoid

## License

GPL-2.0-or-later. See [LICENSE](LICENSE).

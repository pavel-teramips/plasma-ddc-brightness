# Monitor Brightness (DDC/CI) — KDE Plasma 6 widget

Control the brightness of **external monitors** right from the Plasma panel.
Uses DDC/CI through [`ddcutil`](https://www.ddcutil.com/): no daemon, no root.

![Panel](screenshots/panel.png)

![Popup](screenshots/popup.png)

## Features

- Slider and percentage directly in the panel (both optional)
- **Scroll** over it to change brightness in steps (default 5%)
- **Middle-click** to jump to 100% and back
- Popup with a slider and presets for **each** monitor
- Multi-monitor: the panel slider can drive all monitors at once
- Picks up changes made with the monitor's own buttons
- Works in horizontal and vertical panels; shows the full view when placed on the desktop
- Clear messages when ddcutil is missing, permissions are wrong, or no monitor answers

## Requirements

- KDE Plasma 6.0 or newer
- `ddcutil` 1.4 or newer (`sudo apt install ddcutil`, `sudo dnf install ddcutil`, `sudo pacman -S ddcutil`)
- DDC/CI enabled in the monitor's on-screen menu (it is on by default on most monitors)
- Access to `/dev/i2c-*`. Most distributions grant it to the logged-in user once ddcutil
  is installed. If not: `sudo usermod -aG i2c $USER`, then log out and in.
  See <https://www.ddcutil.com/i2c_permissions/>.

Check that it works from a terminal first: `ddcutil getvcp 10`.

## Install

**From the KDE Store:** right-click the panel → *Add Widgets…* → *Get New Widgets…* →
*Download New Plasma Widgets* → search for **Monitor Brightness (DDC/CI)**.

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

`package/contents/code/ddcbright.sh` wraps three ddcutil calls (`detect`, `getvcp 10`, `setvcp 10`).
The widget runs it through Plasma's executable data engine. Slider moves are coalesced per monitor,
so dragging never queues up a backlog of slow DDC writes.

## Building

    ./build.sh        # -> dist/com.teramips.ddcbrightness-<version>.plasmoid

## License

GPL-2.0-or-later. See [LICENSE](LICENSE).

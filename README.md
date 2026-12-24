# ResourceBar

ResourceBar is a small native macOS menu bar app that shows CPU usage, CPU temperature, memory pressure, battery estimate, network throughput, and SSD throughput in one compact fixed-width menu bar item. Click it for a panel with recent-history graphs, battery power, fan speed and the apps using the most CPU and memory.

This repository also includes DisplayBar, a native menu bar display-control app for brightness, RGB/YCbCr-style output modes, bit depth, HiDPI/scaled modes, and XDR/EDR brightness boosting on built-in HDR-capable displays.

## Build

```sh
swift build
```

## Run for development

```sh
swift run ResourceBar
```

The app is menu-bar-only, so it does not show a Dock icon or main window. Click the ResourceBar menu bar item to see detailed readings or quit it.

## Package as a macOS app and installer

```sh
chmod +x Scripts/package-app.sh
./Scripts/package-app.sh
open Build/ResourceBar.app
```

The package script creates:

- `Build/ResourceBar.app`: local app bundle.
- `Build/ResourceBar.zip`: single-file drag-install copy of the app.
- `Build/ResourceBar.pkg`: installer package that installs `ResourceBar.app` into `/Applications`. If ResourceBar is already running, it quits the old version, replaces it and opens the new one. Settings are kept.

Because the app is not notarized with an Apple Developer ID, another Mac may require right-clicking the app or installer and choosing `Open` the first time.

## DisplayBar

Build and run during development:

```sh
swift run DisplayBar
```

Package as a menu-bar-only macOS app:

```sh
chmod +x Scripts/package-displaybar.sh
./Scripts/package-displaybar.sh
open Build/DisplayBar.app
```

DisplayBar shows a single menu bar display icon. Its per-display menus include:

- Hardware brightness through IOKit, DisplayServices/CoreDisplay fallback paths, and DDC/CI VCP code `0x10` for external monitors that expose it.
- `Color Mode / Bit Depth` selection from CoreGraphics display modes, including duplicate low-resolution modes so HiDPI/scaled modes are visible.
- Color output labels parsed from the display mode pixel encoding, including RGB/YCbCr-style model, chroma sampling when exposed, and bit depth when exposed.
- Built-in display brightness-range boosting on EDR-capable screens. The menu still shows a 0-100% brightness slider, but when boost is enabled 100% maps to a brighter CoreDisplay/EDR linear brightness target.

Notes:

- DDC/CI brightness support depends on the monitor, cable path, GPU driver, and macOS exposing an I2C bus for that display.
- RGB vs YCbCr and bit-depth switching depends on macOS exposing those variants as selectable display modes for the monitor.
- The brightness boost uses private CoreDisplay symbols when available. macOS may change those symbols, so DisplayBar keeps this path best-effort and falls back to public EDR/CoreGraphics behavior.
- The HDR boost is intentionally disabled during app termination so the internal display is not left in an overdriven state.

## Display

The strip uses a fixed width for the selected display mode, so values update without moving neighboring menu bar icons:

Full:

```text
CPU  12%   MP  43%   D 0.0MB/s   R 1.4MB/s
     48C   BAT 5:00  U 0.0MB/s   W 16.6MB/s
```

Reduced:

```text
CPU  12%   MP  43%
     48C   BAT 5:00
```

Tiny:

```text
CPU  12%
MP   43%
```

`MP` is memory pressure derived from macOS's memorystatus free-level signal, not raw RAM-used percentage. `D` and `U` are download and upload. `R` and `W` are SSD read and write. The unlabeled temperature under the CPU usage is the CPU or processor-cluster temperature. Throughput values are fixed to MB/s in stable slots so neighboring values do not move around.

CPU temperature text uses Mac-oriented thresholds: normal below 80C, orange from 80C, and red from 95C.

Click the menu bar item to open the panel:

- Each graph covers up to the last ten minutes (or 5, 30 or 60, set under `Graph History`) and scales to fit its own data. The range in the corner of each card gives the scale. Point at one to see the values at that moment. History is kept in memory only and starts again when the app restarts.
- `Top apps` counts helper processes with their app. Energy is the average CPU power macOS reports for the app, in watts; it leaves out the GPU and display, and needs Apple silicon. Its CPU figure is a percentage of one core, as in Activity Monitor. macOS does not report its own system processes to apps without admin rights, so those are missing. Apps are only measured while the panel is open.
- The `Settings` button sets the menu bar layout, the refresh speed, the graph history and `Open at Login`, and quits the app.

Refresh speeds:

| Speed | CPU, network, SSD | Battery power, memory, temperature, fans | Battery time, adapter |
| --- | --- | --- | --- |
| `Efficient` | 5s | 10s | 20s |
| `Balanced` | 2s | 4s | 10s |
| `Fast` | 1s | 2s | 5s |

## Notes

- Readings keep updating while the panel is open, and refresh at once when the charger is connected or disconnected.
- Battery power is read live from the SMC on Apple silicon and lightly smoothed. Other Macs fall back to the battery driver, which only updates about once a minute.
- Metrics are read on a background queue, so slow sensors do not block the menu bar.
- Timer tolerance is enabled so macOS can coalesce wakeups.
- Metrics use native Mach, BSD, and IOKit calls. The app does not shell out to `powermetrics`, `pmset`, `memory_pressure`, or `ioreg` during normal operation.
- The menu bar temperature is read from SMC processor sensors when available. The panel also shows battery temperature, and warns when macOS reports serious heat.
- The panel shows which way battery power flows: `in` while charging, `out` while draining, including when the Mac is supplementing a weak adapter.
- While plugged in, the panel shows the connected adapter's negotiated maximum wattage. This is a limit, not the Mac's current consumption.
- When the Mac is plugged in but net battery power is flowing out, the menu bar battery slot shows `OUT` instead of `CHG`.
- Fan RPM is read through AppleSMC when available and shown only in the panel.

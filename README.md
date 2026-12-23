# Power Graph

A KDE Plasma 6 panel widget that displays a live scrolling graph of battery
power in watts, with the current draw overlaid as text. Discharging draw is
plotted positive; charging power is plotted negative below a zero baseline,
so plugging in dips the graph below zero.

Clicking the widget opens a resizable history window with a horizontally
scrollable graph (watt gridlines including negative charging values, time
axis) and a stats bar showing current / average / min / max power over the
retained history (~2 hours at the default 2 s polling interval). Values are
signed throughout: Min is the deepest charging power and Average is the net
drain. Hovering the graph shows a crosshair and a tooltip with the sample's
time, wattage, system CPU load and the top three CPU consumers over that
sample interval, as a hint to what drove the power draw.

Optional extras, all on by default:

- **Time to empty / full** under the wattage, from a moving average of the
  last few minutes (cut off at the last plug/unplug) and the battery's
  `energy_now` / `energy_full`. Charging estimates allow for the slower
  constant-voltage tail near full.
- **Process annotation**: each sample records the top CPU processes since the
  previous sample (shown in the hover tooltip and in the CSV log).
- **CSV log**: samples are appended once a minute to
  `~/.local/share/powerGraph/power-YYYY-MM-DD.csv`.

## Requirements

- KDE Plasma 6 / Qt 6
- A battery under `/sys/class/power_supply/` (any name: `BAT0`, `BAT1`,
  `qcom-battmgr-bat`, ...) exposing `power_now`, or `current_now` + `voltage_now`

## Install

```bash
cp -r com.pgratz.powerGraph ~/.local/share/plasma/plasmoids/
kquitapp6 plasmashell && kstart plasmashell
```

Then add the **Power Graph** widget to a panel.

## Configuration

Right-click the widget → *Configure…* to set the update interval, panel
history length, bold text, the charging ⚡ indicator, the history window's
stats bar, process annotation, CSV logging, the time estimate and the length
of its averaging window.

## Development

Quick iteration without restarting plasmashell (prints QML errors to the
terminal):

```bash
plasmoidviewer -a com.pgratz.powerGraph
```

See `CLAUDE.md` and `AGENTS.md` for architecture notes and Plasma 6 / Qt 6
conventions used in this codebase.

## License

GPL-2.0-or-later — see [LICENSE](LICENSE).

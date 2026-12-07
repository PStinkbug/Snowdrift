# Snowdrift ❄️

A tiny free macOS menu bar app that makes it snow on your desktop. Snow falls over
your apps, piles up on the top edge of your windows and on the Dock, and slides off
when you move or close a window. Clicks go straight through the snow.

Independent open-source project, not affiliated with any other snow app.

## Features

- Menu bar only (no Dock icon)
- Light / Normal / Blizzard intensity
- Wind: Calm / Breeze / Windy / Gale, blowing left, right, or shifting
- Three depth layers of flakes (small and faint in back, big and bright up front)
- Hides itself on any screen that windows fully cover (maximized, fullscreen, or tiled), so you can see
- Snow buried under a newly opened window disappears
- Snow never draws in front of windows: it falls behind them and piles up on their top edges
- Shake or move a window and its snow drops off and lands on the bottom pile
- The pile at the bottom builds up tall and fast. Click it and a little snowmobile clears it away
- A Max Snow Height slider in the menu: when the bottom pile reaches it, the snowmobile comes by itself (or turn that off and the pile just stops growing)
- Windows dragged into the bottom pile don't wipe it out; the pile hides behind them
- Settings are remembered between launches
- Snow piles up on windows and the Dock, and falls when a window moves or closes
- Works on multiple monitors
- Click-through overlay, never gets in your way
- Launch at login
- Needs no special permissions (it only reads window positions, never contents)

## Build

Requires macOS 13+ and the Xcode command line tools (`xcode-select --install`).

```bash
git clone <your repo url>
cd snowdrift
./build_app.sh
open Snowdrift.app
```

If your mac thinks that this software is malware, go to privacy & security in System Settings and click open anyway.

Look for the snowflake in your menu bar.

## Project layout

| File | What it does |
|---|---|
| `Simulation.swift` | Flakes, snow piles, window tracking, physics |
| `SnowView.swift` | Draws the snow |
| `AppDelegate.swift` | Overlay windows, animation loop, menu bar menu |
| `main.swift` | App entry point |

## Ideas for contributions

- A ton of the cpu is used currently when the app is ran
- Push snow around with the mouse
- A snowman that builds itself on the Dock
- Icicles under windows
- Snow on desktop icons
- Sleep when nothing is moving to save battery
- Windows version

## License

MIT

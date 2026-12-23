# Better Driving for VISE (Luau)

The VISE twin of [Better Driving](https://github.com/mirrox1337/better-driving): one Luau script for VISE's Luau
runtime (`vise-luau.asi`). No ViceHook needed. Works on Windows and Linux (Vodka, Proton). GTA VI, game build 1.0.2.1.

- **Steadier launches and corners** without changing the feel: a mild push against sideways speed, only on small
  slides, so a slide you provoke is yours. A little more in the rain. Motorcycles optionally, at half.
- **Follows the road's speed limit** on part throttle by easing the engine off. Floor the throttle to go past it.
- **Autodrive**: cruise, or drive to the map waypoint. Brake to take over.
- **Engine power** x1.25 to x2, a **sturdy vehicle**, **tyres that never burst**, a **seatbelt**.

Settings: VISE menu (F4 or Insert, pad RB + D-pad left) > Extensions & Custom Menus > Better Driving. They are
remembered between starts.

## Install

Copy `scripts/better_driving.luau` into VISE's `scripts` folder, beside the game: `<game>/scripts/better_driving.luau`.
VISE loads it on the next start, or right away if the game runs. Remove: delete the file.

## Controllers

Xbox, PlayStation (DualSense, DualShock 4) and other pads all work. Throttle and handbrake are read from the game's
own controls, so the pad's kind does not matter. Autodrive ends when you brake: the left trigger (LT on Xbox, L2 on
PlayStation) or S on the keyboard.

## What differs from the PengVIn version

- **No Sport gearbox.** It writes to the game's memory, which a VISE script cannot do.
- **No state file for HUDs**, so Pulse Dash shows no Better Driving marks here.

## Tried and not tried

**Not yet tried in the game.** It passes its test against a stub VISE and game (`lua tests/test.lua` from the `vise`
folder, 426 checks), with the same numbers as the PengVIn version's unit tests. The script keeps to the part of Luau
that is also plain Lua so the test runs with `lua`; it was not compiled by Luau itself. The PengVIn version was seen
working in the game: vehicle recognition, steadying, the speed limit, waypoint autodrive.

MIT licence. Source: branch `vise`, folder `vise/`.

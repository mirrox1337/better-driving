# Better Driving for Vodka (Lua)

The Lua twin of [Better Driving](https://github.com/mirrox1337/better-driving), for ViceMenu on Vodka (ViceHook
0.12.0 or newer). The same files work on Windows and Linux. GTA VI, game build 1.0.2.1.

- **Steadier launches and corners** without changing the feel: a mild push against sideways speed, only on small
  slides, so a slide you provoke is yours. A little more in the rain. Motorcycles optionally, at half.
- **Follows the road's speed limit** on part throttle by easing the engine off. Floor the throttle to go past it.
- **Autodrive**: cruise, or drive to the map waypoint. Brake (left trigger) to take over.
- **Engine power** x1.25 to x2, a **sturdy vehicle**, **tyres that never burst**, a **seatbelt**.

Settings are in ViceMenu under Mods > Better Driving. The page "Better Driving" has three actions: *Steadying on or
off*, *Autodrive: cruise* and *Autodrive: to the waypoint*.

## Install

Close the game and put the folder `betterdriving` into `mods/scripts/`, beside `ViceMenu.asi`'s `mods` folder:
`mods/scripts/betterdriving/main.lua`.

## Controllers

Xbox, PlayStation (DualSense, DualShock 4) and other pads all work: throttle and handbrake are read from the game's
own controls, and autodrive's brake is the pad's left trigger (LT on Xbox, L2 on PlayStation).

## What differs from the PengVIn version

- **No Sport gearbox.** It writes to the game's memory, which a Lua mod cannot do.
- **No state file for HUDs**, so Pulse Dash shows no Better Driving marks on Vodka.
- **The sideways speed is worked out from where the vehicle stood a frame ago**, since ViceHook's table has no usable
  signature for the game's own speed vector. It is checked against the game's plain speed every frame.
- **Autodrive's brake is the pad's left trigger only**; from the keyboard, pick the action again to take over.
- **If this ViceHook cannot ask the game what kind of vehicle it is**, everything that is not a bike counts as a car.

## Tried and not tried

**Not yet tried in the game.** It passes its test against a stub game (`lua tests/test.lua` from the `vodka` folder,
530 checks), with the same numbers as the PengVIn version's unit tests. The PengVIn version was seen working in the
game: vehicle recognition, steadying, the speed limit, waypoint autodrive.

MIT licence. Source: branch `vodka`, folder `vodka/`.

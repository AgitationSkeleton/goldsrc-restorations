# GoldSrc Restorations

An AMX Mod X plugin that puts back the Half-Life movement features that other GoldSrc
games removed. Each feature is ported from the Half-Life SDK (`pm_shared.c`,
`player.cpp`) rather than approximated, so it behaves like Half-Life:

| feature | restored in | why it's missing |
|---|---|---|
| **Jump** | Ricochet | `PM_Jump` starts with `return;` ("Discwar: Prevent jumping") |
| **Crouch** | Deathmatch Classic, Ricochet | DMC has no `PM_Duck`; Ricochet's starts with `return;` |
| **Ladders** | Deathmatch Classic | `func_ladder` exists, `PM_LadderMove` doesn't |
| **Flashlight** | Deathmatch Classic | HL's flashlight code is there, but there's no impulse 100 and no HEV suit |
| **Long jump module** | Team Fortress Classic | `item_longjump` spawns but does nothing |
| **HL map items** | Deathmatch Classic | HL weapons/ammo/items don't exist in DMC, so they vanish |

Every feature defaults to **auto**: it only switches on in the games that lack it, so the
same plugin and config can go on all your GoldSrc servers. Half-Life DM and Sven Co-op
have everything natively and get nothing by default.

## How each one matches Half-Life

* **Jump**: launches at `sqrt(2 * 800 * 45)` = 268.3 u/s, needs a fresh press (no
  pogo-sticking), and applies `PM_PreventMegaBunnyJumping` (speed above 1.7 × maxspeed
  is cut to 0.65 of the cap). It plays the surface footstep for the texture you jump
  from, using `materials.txt`. In water you swim up at 100/80/50 u/s with wade sounds,
  like HL.
* **Crouch**: the real duck hull (32×32×36, using the engine's hull 3, so collisions are
  real). On the ground the duck takes HL's 0.4 s with the same spline-eased view drop;
  in the air it is instant and pulls your legs up (+18 units for duck jumps). Speed is
  HL's ×0.333, and standing up only happens when there's room. DMC's player model
  has crouch animations; **Ricochet's models have none**, so other players see a
  standing model even though the hull is crouched.
* **Ladders**: HL's ladder maths: 200 u/s, along the ladder plane relative to where
  you look, jump-off velocity `normal × 270`, half speed while ducked, and ladder
  footsteps from the game's own step code. It works with:
  * `func_ladder` volumes (HL maps run on DMC: e.g. crossfire's 4 ladders),
  * **ladder-textured walls** (`rs_ladder_textures`), because DMC's conversions of HL maps
    (dmc_crossfire, dmc_casbah, dmc_hellmouth) kept the ladder texture but dropped the
    `func_ladder`. The map's BSP texture list is read once, so this costs nothing on maps
    without ladders.
* **Flashlight**: impulse 100 (the normal flashlight key) toggles the engine's
  `EF_DIMLIGHT`, which is exactly what HL does, so the light looks and casts the same.
  It plays `items/flashlight1.wav`. Battery drain is **off by default**; set
  `rs_flashlight_drain 1` for HL's battery (−1% per 1.2 s, +1% per 0.2 s, turns off when
  empty). The HUD icon is sent where the client has one (Ricochet/TFC; DMC's HUD has none).
* **Long jump**: touching `item_longjump` gives the module until death (HEV
  "power move" voice). The super jump follows HL's rule: duck must have been pressed
  within the last second and still be held, and you must be moving over 50 u/s. You
  then go `forward × 560` along your view, with HL's 56-unit jump height and a −5°
  view punch.
* **HL map items (DMC)**: HL weapons, ammo and items on HL maps are replaced with
  their DMC equivalents at the same spot. The mapping lives in
  `goldsrc_restorations_hlitems.ini` (e.g. `weapon_rpg → weapon_rocketlauncher`,
  `ammo_buckshot → item_shells`, `item_battery → item_armor1`; `-` drops an item). Only
  classnames the game doesn't have are touched, so DMC's own maps are never changed.

All of it runs on the server. Jump, crouch and ladders are not client-predicted in games
whose client code lacks them, so on high ping they react one round trip late.

## Install

1. `plugins/goldsrc_restorations.amxx` → `addons/amxmodx/plugins/`, and add
   `goldsrc_restorations.amxx` to `configs/plugins.ini`.
2. Optionally copy `configs/*` to `addons/amxmodx/configs/`. If you skip this, the plugin
   writes defaults on first start.
3. Change map. `rs_status` shows what's active.

Needs AMX Mod X 1.8.1+ (tested on 1.8.2 and 1.9) with fakemeta. All sounds it uses are
standard Half-Life ones.

## Cvars (`configs/goldsrc_restorations.cfg`)

| cvar | default | |
|---|---|---|
| `rs_jump` `rs_duck` `rs_ladders` `rs_flashlight` `rs_longjump` `rs_hlitems` | -1 | -1 auto · 0 off · 1 force on |
| `rs_jump_height` | 45 | jump height in units |
| `rs_jump_bhopcap` | 1 | HL bunny-hop speed cap |
| `rs_jump_sound` | 1 | surface footstep on jump |
| `rs_duck_time` | 0.4 | seconds to crouch on the ground |
| `rs_duck_view` | 12 | crouched eye height |
| `rs_duck_speed_mult` / `rs_duck_input_speed` | 0.333 / 400 | crouched speed = input × mult |
| `rs_ladder_speed` / `rs_ladder_jumpoff` | 200 / 270 | |
| `rs_ladder_textures` / `rs_ladder_texture_match` | 1 / ladder | climb walls whose texture contains this |
| `rs_flashlight_drain` | 0 | 1 = HL battery |
| `rs_flashlight_drain_time` / `rs_flashlight_charge_time` | 1.2 / 0.2 | seconds per 1% |
| `rs_flashlight_hud` | 1 | |
| `rs_longjump_speed` / `rs_longjump_height` / `rs_longjump_punch` | 560 / 56 / 5 | |
| `rs_longjump_respawn` | 30 | item respawn (games where the item doesn't respawn itself) |
| `rs_longjump_voice` / `rs_longjump_keep` | 1 / 0 | keep = don't lose the module on death |

## Admin and testing

* `rs_status`: what's active on this map (ladders found, items converted, ...).
* `rs_flashlight_toggle <player>`: toggle someone's flashlight.
* `rs_ladder_test <x> <y> <z> <yaw>`: test textured-ladder detection at a point.
* With `rs_debug 1` (rcon access): `rs_inspect`, `rs_sim`, `rs_tp`, `rs_push`, `rs_givelj`,
  `rs_testlj` drive and inspect bots for testing, plus a log line per event.

## Building

```
amxxpc scripting/goldsrc_restorations.sma -o plugins/goldsrc_restorations.amxx
```

## License

GPL-3.0.

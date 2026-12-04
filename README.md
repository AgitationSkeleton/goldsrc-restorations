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
| **Spectate** | DMC, Ricochet | DMC: `spectate` only works for HLTV proxies; Ricochet: `Observer_HandleButtons` starts with `return;` |
| **Autohop** | Half-Life DM, DMC, TFC, Ricochet | `PM_Jump`: `if (oldbuttons & IN_JUMP) return; // don't pogo stick` |

Every feature defaults to **auto**: it only switches on in the games that lack it, so the
same plugin and config can go on all your GoldSrc servers. Sven Co-op gets nothing by
default, and Half-Life DM gets only autohop.

## How each one matches Half-Life

* **Jump**: launches at `sqrt(2 * 800 * 45)` = 268.3 u/s, needs a fresh press (no
  pogo-sticking), and applies `PM_PreventMegaBunnyJumping` (speed above 1.7 × maxspeed
  is cut to 0.65 of the cap). It plays the surface footstep for the texture you jump
  from, using `materials.txt`. In water you swim up at 100/80/50 u/s with wade sounds,
  like HL.
* **Crouch**: the real duck hull (32×32×36, using the engine's hull 3, so collisions are
  real), HL's crouched eye height (12), and HL's ×0.333 crouch speed. The speed is client-
  predicted, because DMC/Ricochet clients clamp their own movement commands to the
  server-sent max speed (`CL_CreateMove` → `GetClientMaxspeed`), just like HL's. In the air
  it is instant and pulls your legs up (+18 units for duck jumps), and standing up only
  happens when there's room (HL's +18 step, which the client's own stair smoothing glides
  over). On the ground, the client can't predict a duck its own pmove doesn't have, and it
  only smooths *upward* steps. So instead of teleporting you down 18 units, the plugin
  switches to the crouch hull in place and you settle onto the floor under normal gravity
  (~0.2 s, below the landing-sound speed). The client predicts that motion frame by frame,
  so it's smooth. Any remaining eye-height difference (Ricochet's 28 → 12) is eased with
  HL's spline over the same time. DMC's player model has crouch animations; **Ricochet's
  models have none**.
* **Ladders**: HL's ladder maths: 200 u/s, along the ladder plane relative to where
  you look, jump-off velocity `normal × 270`, half speed while ducked, and ladder
  footsteps from the game's own step code. It works with:
  * `func_ladder` volumes (HL maps run on DMC: e.g. crossfire's 4 ladders),
  * **ladder-textured walls** (`rs_ladder_textures`), because DMC's conversions of HL maps
    (dmc_crossfire, dmc_casbah, dmc_hellmouth) kept the ladder texture on a `func_wall` but
    dropped the `func_ladder`. At map start the plugin finds those brushes and their
    climbable face, then treats the 8 units in front of the face as an HL ladder volume.
    You're on the ladder whenever your hull overlaps it, with no aiming or centring
    needed, just like HL. Maps without ladder textures pay nothing.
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
  classnames the game doesn't have are touched, and only on maps with **none** of the
  game's own weapons or items. DMC's ports of HL maps still contain a few HL leftovers that
  DMC drops on purpose (e.g. dmc_crossfire's `weapon_rpg`/`item_battery`); those stay
  dropped unless you set `rs_hlitems_mixed 1`.
* **Autohop**: hold jump to keep hopping. Half-Life refuses to jump while the jump button
  is still held from the last jump (`pmove->oldbuttons & IN_JUMP`). The engine copies
  `pev->oldbuttons` into pmove right after `PlayerPreThink`, so the plugin clears that bit
  for players holding jump on the ground. The **game's own** `PM_Jump` then fires on the
  first ground frame, *before* `PM_Friction`, so landings cost no speed, and jump height
  and sounds are each game's own. (In Ricochet the plugin's own jump simply keeps hopping.)
  **No speed cap by default** (`rs_autohop_speedcap 0`): `PM_PreventMegaBunnyJumping` doesn't
  scale speed by a ratio, it *sets* anything over 1.7 × maxspeed to 0.65 of that limit
  (≈354 u/s at 320 maxspeed), so it can't be undone afterwards. Instead the plugin trims
  the horizontal speed to just under the limit for that one pmove frame and adds the
  trimmed part back right after, keeping whatever pmove did that frame. Measured: 700 u/s
  in, 700 u/s out, hop after hop (353.5 with `rs_autohop_speedcap 1`, which is HL's rule).
  The engine never sends a player their own server-side movement sounds, so the hopper is
  given their jump sound locally (`rs_autohop_selfsound`). Like any server-side bhop, the
  client doesn't predict the re-jump, so on high ping you'll see it start one round trip
  late.

* **Spectate**: uses each game's **own** observer code instead of re-implementing it.
  DMC still has Half-Life's observer (modes, `specmode`, `follownext`, the client's spectator
  HUD), but its `spectate` command refuses anyone who isn't an HLTV proxy. The plugin
  marks the caller as a proxy for that one command, so DMC's own `StartObserver` runs.
  Jump cycles modes and attack goes to the next player (DMC's own handling); attack2 goes
  to the previous player like current Half-Life; `spectate` again rejoins the game.
  Ricochet's arena code decides who plays and who watches, but its observer button
  handling was stubbed out, so the plugin maps Half-Life's buttons onto Ricochet's own
  `ob_mode`/`ob_next`/`ob_prev` (jump = mode, attack = next, attack2 = previous).
  In both games `spectate <player>` (or `spec <player>`) jumps straight to watching that
  player through the game's own target cycling.

All of it runs on the server. Jump, crouch, ladders and autohop are not client-predicted in
games whose client code lacks them, so on high ping they react one round trip late.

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
| `rs_jump` `rs_duck` `rs_ladders` `rs_flashlight` `rs_longjump` `rs_hlitems` `rs_autohop` | -1 | -1 auto · 0 off · 1 force on |
| `rs_autohop_speedcap` | 0 | 0 no bunny-hop speed cap while autohop is on · 1 keep HL's cap |
| `rs_autohop_selfsound` | 1 | hopper hears their own auto-jump |
| `rs_spectate` / `rs_spectate_announce` | -1 / 1 | spectate restoration (auto: DMC, Ricochet) · HL's "switched to spectator mode" notice |
| `rs_hlitems_mixed` | 0 | 1 = also convert HL leftovers on maps that have the game's own items |
| `rs_jump_height` | 45 | jump height in units |
| `rs_jump_bhopcap` | 1 | HL bunny-hop speed cap |
| `rs_jump_sound` | 1 | surface footstep on jump |
| `rs_duck_view` | 12 | crouched eye height |
| `rs_duck_speed_mult` / `rs_duck_input_speed` | 0.333 / 400 | crouched speed = input × mult (HL) |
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
* Players: `spectate [player]`, `spec [player]`.
* `rs_ladder_test <x> <y> <z> <yaw>`: test textured-ladder detection at a point.
* `tests/rs_movetest.sma`: a test-only fake-client driver (not for live servers).
* With `rs_debug 1` (rcon access): `rs_inspect`, `rs_sim`, `rs_tp`, `rs_push`, `rs_givelj`,
  `rs_testlj`, `rs_clcmd` drive and inspect bots for testing, plus a log line per event.

## Building

```
amxxpc scripting/goldsrc_restorations.sma -o plugins/goldsrc_restorations.amxx
```

## License

GPL-3.0.

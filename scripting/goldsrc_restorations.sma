/*
 * GoldSrc Restorations - Half-Life movement features for GoldSrc games that
 * removed them, ported from the Half-Life SDK (pm_shared.c / player.cpp).
 *
 *   jump        Ricochet          (PM_Jump is stubbed out: "Discwar: Prevent jumping")
 *   duck        DMC, Ricochet     (no PM_Duck / stubbed: "Discwar: Prevent ducking")
 *   ladders     DMC               (func_ladder exists, PM_LadderMove does not)
 *   flashlight  DMC               (HL code present, no impulse 100 / no suit)
 *   longjump    TFC               (item_longjump spawns but does nothing)
 *   hlitems     DMC               (HL map weapons/ammo/items -> DMC equivalents)
 *   autohop     HLDM, DMC, TFC, Ricochet (hold jump to bunny-hop, using the game's own jump)
 *   spectate    DMC (spectate is HLTV-only), Ricochet (observer buttons stubbed out)
 *
 * Each feature is "auto" by default: it only switches on in the games that
 * lack it. Everything is done on the server with the engine's own hulls,
 * flags and effects, so clients need nothing extra.
 *
 * Copyright (C) 2026 AgitationSkeleton - GPL-3.0-or-later (see LICENSE)
 */

#include <amxmodx>
#include <amxmisc>
#include <fakemeta>

#define PLUGIN  "GoldSrc Restorations"
#define VERSION "1.3.0"
#define AUTHOR  "AgitationSkeleton"

enum { GAME_OTHER = 0, GAME_HL, GAME_TFC, GAME_DMC, GAME_RICO, GAME_SVEN };
enum { F_JUMP = 0, F_DUCK, F_LADDER, F_FLASH, F_LJ, F_HLITEMS, F_AUTOHOP, F_SPEC, F_COUNT };

new const FEAT_CVAR[F_COUNT][] = { "rs_jump", "rs_duck", "rs_ladders", "rs_flashlight", "rs_longjump", "rs_hlitems", "rs_autohop", "rs_spectate" };
// auto table: which games are missing which feature
new const bool:AUTO_ON[6][F_COUNT] =
{
	{ false, false, false, false, false, false, false, false },   // other
	{ false, false, false, false, false, false, true,  false },   // Half-Life DM (+ autohop)
	{ false, false, false, false, true,  false, true,  false },   // TFC (+ autohop)
	{ false, true,  true,  true,  false, true,  true,  true  },   // DMC (+ HL map items, autohop, spectate)
	{ true,  true,  false, false, false, false, true,  true  },   // Ricochet (+ autohop, spectator controls)
	{ false, false, false, false, false, false, false, false }    // Sven Co-op (all native)
};

// --- Half-Life constants (pm_shared.c / player.cpp) ---
#define HL_GRAVITY          800.0     // PM_Jump uses a literal 800
#define TIME_TO_DUCK        0.4
#define VEC_HULL_MIN_Z      -36.0
#define VEC_DUCK_HULL_MIN_Z -18.0
#define DUCK_SHIFT          18.0      // player_mins[1] - player_mins[0]
#define MAX_CLIMB_SPEED     200.0
#define DUCK_MULT           0.333
#define BUNNYJUMP_FACTOR    1.7

#define IN_ATTACK_      (1<<0)
#define IN_JUMP_        (1<<1)
#define IN_ATTACK2_     (1<<11)
#define IN_DUCK_        (1<<2)
#define IN_FORWARD_     (1<<3)
#define IN_BACK_        (1<<4)
#define IN_MOVELEFT_    (1<<9)
#define IN_MOVERIGHT_   (1<<10)

#define FL_ONGROUND_    (1<<9)
#define FL_DUCKING_     (1<<14)
#define FL_ONTRAIN_     (1<<24)
#define EF_DIMLIGHT_    8

#define MOVETYPE_WALK_  3
#define MOVETYPE_FLY_   5
#define MOVETYPE_NOCLIP_ 8

#define CONTENTS_SOLID_ -2
#define CONTENTS_WATER_ -3
#define CONTENTS_SLIME_ -4

#define HULL_HUMAN_     1
#define HULL_HEAD_      3

new const SND_FLASH[]   = "items/flashlight1.wav";
new const SND_LJ_ON[]   = "fvox/powermove_on.wav";
new const SND_RESPAWN[] = "items/suitchargeok1.wav";

new const STEP_SND[7][4][] =
{
	{ "player/pl_step1.wav",  "player/pl_step3.wav",  "player/pl_step2.wav",  "player/pl_step4.wav"  },
	{ "player/pl_metal1.wav", "player/pl_metal3.wav", "player/pl_metal2.wav", "player/pl_metal4.wav" },
	{ "player/pl_dirt1.wav",  "player/pl_dirt3.wav",  "player/pl_dirt2.wav",  "player/pl_dirt4.wav"  },
	{ "player/pl_duct1.wav",  "player/pl_duct3.wav",  "player/pl_duct2.wav",  "player/pl_duct4.wav"  },
	{ "player/pl_grate1.wav", "player/pl_grate3.wav", "player/pl_grate2.wav", "player/pl_grate4.wav" },
	{ "player/pl_tile1.wav",  "player/pl_tile3.wav",  "player/pl_tile2.wav",  "player/pl_tile4.wav"  },
	{ "player/pl_slosh1.wav", "player/pl_slosh3.wav", "player/pl_slosh2.wav", "player/pl_slosh4.wav" }
};
new const WADE_SND[4][] = { "player/pl_wade1.wav", "player/pl_wade2.wav", "player/pl_wade3.wav", "player/pl_wade4.wav" };
new const LADDER_SND[4][] = { "player/pl_ladder1.wav", "player/pl_ladder2.wav", "player/pl_ladder3.wav", "player/pl_ladder4.wav" };

// --- cvars ---
new pc_feat[F_COUNT];
new pc_jump_height, pc_jump_bhopcap, pc_jump_sound;
new pc_duck_view, pc_duck_mult, pc_duck_input;
new pc_lad_speed, pc_lad_jumpoff, pc_lad_textures, pc_lad_match;
new pc_fl_drain, pc_fl_drain_time, pc_fl_charge_time, pc_fl_hud;
new pc_lj_speed, pc_lj_height, pc_lj_punch, pc_lj_respawn, pc_lj_voice, pc_lj_keep;
new pc_debug;
new pc_ah_cap, pc_ah_sound, pc_hl_mixed, pc_spec_announce;

// --- state ---
new g_iGame;
new bool:g_on[F_COUNT];
new g_iMaxPlayers;

new g_lastButtons[33];
new g_cmdButtons[33];
new g_cmdMsec[33];
new g_simButtons[33];
new Float:g_simUntil[33];
new Float:g_simYaw[33];
new bool:g_simHasYaw[33];

// duck emulation
new bool:g_inDuck[33];
new Float:g_duckTime[33];     // ms, counts down like pmove->flDuckTime
new Float:g_standView[33];
new Float:g_standMax[33];
new bool:g_capped[33];
new Float:g_viewEaseStart[33];
new Float:g_viewEaseFrom[33];
new Float:g_dbgDuckUntil[33];

// jump / longjump
new bool:g_ljPending[33];
new Float:g_ljUntil[33];
new bool:g_hasLJ[33];
new Float:g_swimTime[33];
new bool:g_ahArmed[33];
new bool:g_ahWasGround[33];
new bool:g_ahTrim[33];
new Float:g_ahTrimDelta[33][2];

// ladders
new g_ladders[64];
new g_numLadders;
new bool:g_ladderFly[33];
new bool:g_texLadders;                 // this map has ladder-textured brushes
new Float:g_ladNormal[33][3];
// ladder-textured brush entities found at map start, used as HL-style volumes
new g_texLadEnt[32];
new Float:g_texLadN[32][3];
new g_numTexLad;

// flashlight
new g_battery[33];
new Float:g_flashTime[33];
new bool:g_flashOn[33];
new g_msgFlashlight, g_msgFlashBat;

// HL map item conversion
#define MAX_MAP 64
new g_mapFrom[MAX_MAP][32], g_mapTo[MAX_MAP][32], g_mapFlags[MAX_MAP];
new g_numMap;
new g_hlConverted;
#define MAX_HLPEND 256
new g_pendMap[MAX_HLPEND], Float:g_pendO[MAX_HLPEND][3], Float:g_pendA[MAX_HLPEND][3];
new g_numPend, g_nativeItems;

// materials.txt (texture name -> type char)
new Trie:g_tMaterials;

// ======================================================================

public plugin_precache()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);
	register_cvar("goldsrc_restorations_version", VERSION, FCVAR_SERVER | FCVAR_SPONLY);

	for (new f = 0; f < F_COUNT; f++)
		pc_feat[f] = register_cvar(FEAT_CVAR[f], "-1");   // -1 auto | 0 off | 1 on

	pc_jump_height    = register_cvar("rs_jump_height",      "45");    // units (HL: 45 -> 268.3 u/s)
	pc_jump_bhopcap   = register_cvar("rs_jump_bhopcap",     "1");     // HL PM_PreventMegaBunnyJumping
	pc_jump_sound     = register_cvar("rs_jump_sound",       "1");     // surface step sound on jump (HL)

	pc_duck_view      = register_cvar("rs_duck_view",        "12");    // VEC_DUCK_VIEW
	pc_duck_mult      = register_cvar("rs_duck_speed_mult",  "0.333"); // PLAYER_DUCKING_MULTIPLIER (clients clamp their own cmds to it)
	pc_duck_input     = register_cvar("rs_duck_input_speed", "400");   // cl_forwardspeed the cap is based on

	pc_lad_speed      = register_cvar("rs_ladder_speed",     "200");   // MAX_CLIMB_SPEED
	pc_lad_jumpoff    = register_cvar("rs_ladder_jumpoff",   "270");
	pc_lad_textures   = register_cvar("rs_ladder_textures",  "1");     // climb ladder-textured walls (maps that lost func_ladder)
	pc_lad_match      = register_cvar("rs_ladder_texture_match", "ladder");

	pc_fl_drain       = register_cvar("rs_flashlight_drain", "0");     // 1 = HL battery drain/recharge
	pc_fl_drain_time  = register_cvar("rs_flashlight_drain_time",  "1.2");
	pc_fl_charge_time = register_cvar("rs_flashlight_charge_time", "0.2");
	pc_fl_hud         = register_cvar("rs_flashlight_hud",   "1");     // HUD icon where the client has one

	pc_lj_speed       = register_cvar("rs_longjump_speed",   "560");   // PLAYER_LONGJUMP_SPEED * 1.6
	pc_lj_height      = register_cvar("rs_longjump_height",  "56");
	pc_lj_punch       = register_cvar("rs_longjump_punch",   "5");
	pc_lj_respawn     = register_cvar("rs_longjump_respawn", "30");    // item respawn seconds (HL MP: 30)
	pc_lj_voice       = register_cvar("rs_longjump_voice",   "1");
	pc_lj_keep        = register_cvar("rs_longjump_keep",    "0");     // 1 = keep module after death

	pc_debug          = register_cvar("rs_debug",            "0");
	pc_ah_cap         = register_cvar("rs_autohop_speedcap", "0");     // 0 no bunny-hop speed cap while autohop is on | 1 keep HL's cap
	pc_ah_sound       = register_cvar("rs_autohop_selfsound","1");     // let the hopper hear their own auto-jumps
	pc_hl_mixed       = register_cvar("rs_hlitems_mixed",    "0");
	pc_spec_announce  = register_cvar("rs_spectate_announce","1");     // HL's "<name> switched to spectator mode"     // 1 = also convert HL leftovers on maps that have the game's own items

	new mod[32];
	get_modname(mod, charsmax(mod));
	if (equali(mod, "valve") || equali(mod, "valve_hd")) g_iGame = GAME_HL;
	else if (equali(mod, "tfc"))      g_iGame = GAME_TFC;
	else if (equali(mod, "dmc"))      g_iGame = GAME_DMC;
	else if (equali(mod, "ricochet")) g_iGame = GAME_RICO;
	else if (equali(mod, "svencoop")) g_iGame = GAME_SVEN;
	else g_iGame = GAME_OTHER;

	load_config();
	for (new f = 0; f < F_COUNT; f++)
	{
		new v = get_pcvar_num(pc_feat[f]);
		g_on[f] = (v < 0) ? AUTO_ON[g_iGame][f] : (v != 0);
	}

	if (g_on[F_JUMP])
	{
		for (new t = 0; t < 7; t++) for (new i = 0; i < 4; i++) precache_sound_safe(STEP_SND[t][i]);
		for (new i = 0; i < 4; i++) precache_sound_safe(WADE_SND[i]);
		load_materials();
	}
	if (g_on[F_LADDER])
		for (new i = 0; i < 4; i++) precache_sound_safe(LADDER_SND[i]);   // played by the game's own step code
	if (g_on[F_FLASH])
		precache_sound_safe(SND_FLASH);
	if (g_on[F_LJ])
	{
		precache_sound_safe(SND_LJ_ON);
		precache_sound_safe(SND_RESPAWN);
	}
	// must run during precache: the DMC items' Spawn() precaches their models
	if (g_on[F_HLITEMS])
		hlitems_convert();
}

public plugin_init()
{
	register_forward(FM_CmdStart, "fw_CmdStart");
	register_forward(FM_PlayerPreThink, "fw_PreThink");
	register_forward(FM_PlayerPostThink, "fw_PostThink");
	register_event("ResetHUD", "ev_ResetHUD", "be");

	if (g_on[F_LJ])
		register_forward(FM_Touch, "fw_Touch");

	g_msgFlashlight = get_user_msgid("Flashlight");
	g_msgFlashBat   = get_user_msgid("FlashBat");
	g_iMaxPlayers   = get_maxplayers();

	register_concmd("rs_status", "cmd_status", ADMIN_CVAR, "- show GoldSrc Restorations state");
	if (g_on[F_SPEC])
	{
		register_clcmd("spectate", "cmd_spectate", 0, "[player] - spectate (again to rejoin in DMC)");
		register_clcmd("spec", "cmd_spectate", 0, "[player] - spectate a player");
	}
	register_concmd("rs_ladder_test", "cmd_ladder_test", ADMIN_CVAR, "<x> <y> <z> <yaw> - test textured-ladder detection at a point");
	register_concmd("rs_sim", "cmd_sim", ADMIN_RCON, "<#userid> <buttons> <seconds> - (rs_debug 1) add buttons to a player's commands");
	register_concmd("rs_tp", "cmd_tp", ADMIN_RCON, "<#userid> <x> <y> <z> <yaw> - (rs_debug 1) teleport for testing");
	register_concmd("rs_push", "cmd_push", ADMIN_RCON, "<#userid> <vx> <vy> <vz> - (rs_debug 1) set velocity for testing");
	register_concmd("rs_givelj", "cmd_givelj", ADMIN_RCON, "<#userid> - (rs_debug 1) give the long jump module");
	register_concmd("rs_testlj", "cmd_testlj", ADMIN_RCON, "<#userid> - (rs_debug 1) simulate a ducked jump to test the long jump");
	register_concmd("rs_clcmd", "cmd_clcmd", ADMIN_RCON, "<#userid> <command> [arg] - (rs_debug 1) run a client command as that player");
	register_concmd("rs_inspect", "cmd_inspect", ADMIN_RCON, "<#userid> - (debug) print movement state");
	register_concmd("rs_flashlight_toggle", "cmd_fl_toggle", ADMIN_CVAR, "<#userid|name> - toggle a player's flashlight");
}

public plugin_cfg()
{
	// func_ladder brushes are SOLID_NOT and invisible to PointContents; find them once
	g_numLadders = 0;
	if (g_on[F_LADDER])
	{
		new ent = -1;
		while ((ent = engfunc(EngFunc_FindEntityByString, ent, "classname", "func_ladder")) > 0 && g_numLadders < sizeof g_ladders)
			g_ladders[g_numLadders++] = ent;
		g_texLadders = get_pcvar_num(pc_lad_textures) != 0 && map_has_ladder_texture();
		if (g_texLadders) discover_texture_ladders();
	}
	log_amx("[restorations] game=%d jump=%d duck=%d ladders=%d(func_ladder=%d textured=%d) flashlight=%d longjump=%d",
		g_iGame, g_on[F_JUMP], g_on[F_DUCK], g_on[F_LADDER], g_numLadders, g_texLadders, g_on[F_FLASH], g_on[F_LJ]);
}

public plugin_end()
{
	if (g_tMaterials) TrieDestroy(g_tMaterials);
}

load_config()
{
	new path[256];
	get_configsdir(path, charsmax(path));
	format(path, charsmax(path), "%s/goldsrc_restorations.cfg", path);
	if (!file_exists(path))
	{
		new f = fopen(path, "wt");
		if (f)
		{
			fputs(f, "// GoldSrc Restorations - read at every map start. -1 = auto (on only where the game lacks it)^n");
			fputs(f, "rs_jump ^"-1^"^nrs_duck ^"-1^"^nrs_ladders ^"-1^"^nrs_flashlight ^"-1^"^nrs_longjump ^"-1^"^nrs_hlitems ^"-1^"^nrs_autohop ^"-1^"^n^n");
			fputs(f, "rs_autohop_speedcap ^"0^"     // 0 = no bunny-hop speed cap while autohop is on | 1 = keep Half-Life's cap^n");
			fputs(f, "rs_autohop_selfsound ^"1^"    // the hopper hears their own auto-jump sound^n");
			fputs(f, "rs_spectate ^"-1^"            // DMC: restores 'spectate'; Ricochet: HL observer buttons + spectate <player>^n");
			fputs(f, "rs_spectate_announce ^"1^"^n");
			fputs(f, "rs_hlitems_mixed ^"0^"        // 1 = also convert HL leftovers on maps that have the game's own items^n");
			fputs(f, "rs_ladder_textures ^"1^"     // climb ladder-textured walls on maps that lost their func_ladder^n");
			fputs(f, "rs_jump_height ^"45^"^nrs_jump_bhopcap ^"1^"^nrs_jump_sound ^"1^"^n");
			fputs(f, "rs_duck_view ^"12^"^nrs_duck_speed_mult ^"0.333^"^nrs_duck_input_speed ^"400^"^n");
			fputs(f, "rs_ladder_speed ^"200^"^nrs_ladder_jumpoff ^"270^"^n");
			fputs(f, "rs_flashlight_drain ^"0^"    // 1 = Half-Life battery: drains 1% per 1.2 s, recharges 1% per 0.2 s^n");
			fputs(f, "rs_flashlight_drain_time ^"1.2^"^nrs_flashlight_charge_time ^"0.2^"^nrs_flashlight_hud ^"1^"^n");
			fputs(f, "rs_longjump_speed ^"560^"^nrs_longjump_height ^"56^"^nrs_longjump_punch ^"5^"^nrs_longjump_respawn ^"30^"^n");
			fputs(f, "rs_longjump_voice ^"1^"^nrs_longjump_keep ^"0^"^n");
			fclose(f);
		}
	}
	// parse ourselves (no server_exec during precache)
	new f = fopen(path, "rt");
	if (!f) return;
	new line[256], key[48], val[64];
	while (!feof(f))
	{
		fgets(f, line, charsmax(line));
		trim(line);
		if (!line[0] || line[0] == '/' || line[0] == ';') continue;
		strbreak(line, key, charsmax(key), val, charsmax(val));
		if (!equal(key, "rs_", 3) || !cvar_exists(key)) continue;
		trim(val);
		if (val[0] == '"') { new e = contain(val[1], "^""); if (e >= 0) val[e + 1] = 0; copy(val, charsmax(val), val[1]); }
		else { new sp = contain(val, " "); if (sp >= 0) val[sp] = 0; }
		set_cvar_string(key, val);
	}
	fclose(f);
}

// ======================================================================
//  per-player bookkeeping
// ======================================================================

public client_putinserver(id)
{
	g_lastButtons[id] = 0;
	g_inDuck[id] = false;
	g_duckTime[id] = 0.0;
	g_standView[id] = 0.0;
	g_standMax[id] = 0.0;
	g_capped[id] = false;
	g_ljPending[id] = false;
	g_hasLJ[id] = false;
	g_ladderFly[id] = false;
	g_battery[id] = 99;          // CBasePlayer::Precache
	g_flashTime[id] = 0.0;
	g_flashOn[id] = false;
	g_swimTime[id] = 0.0;
}

public ev_ResetHUD(id)
{
	// new life (HL Spawn: m_fLongJump = FALSE, effects cleared)
	if (!get_pcvar_num(pc_lj_keep)) g_hasLJ[id] = false;
	g_inDuck[id] = false;
	g_duckTime[id] = 0.0;
	g_ladderFly[id] = false;
	g_capped[id] = false;
	if (g_flashOn[id]) { g_flashOn[id] = false; g_flashTime[id] = get_gametime() + get_pcvar_float(pc_fl_charge_time); }
}

// AMXX's is_user_alive() misses bots that persist across a changelevel in
// some games (seen with TFC foxbot), so check the entity directly.
// AMXX only knows clients it saw connect through its own hooks; bot
// frameworks that connect clients directly are invisible to it, so ask the
// engine instead.
bool:is_client(id)
{
	return 1 <= id <= g_iMaxPlayers && pev_valid(id) && (pev(id, pev_flags) & FL_CLIENT) != 0;
}

bool:is_playing(id)
{
	if (!is_client(id)) return false;
	new Float:hp; pev(id, pev_health, hp);
	return hp > 0.0 && pev(id, pev_deadflag) == 0 && pev(id, pev_iuser1) == 0 && pev(id, pev_solid) != SOLID_NOT;
}

// ======================================================================
//  CmdStart: runs before the game's PreThink and pmove for this usercmd
// ======================================================================

public fw_CmdStart(id, uc, seed)
{
	if (!is_client(id))
		return FMRES_IGNORED;

	new buttons = get_uc(uc, UC_Buttons);
	if (g_simUntil[id] > 0.0)
	{
		if (get_gametime() < g_simUntil[id] && get_pcvar_num(pc_debug))
		{
			buttons = (buttons & ~(IN_FORWARD_ | IN_BACK_ | IN_MOVELEFT_ | IN_MOVERIGHT_ | IN_JUMP_ | IN_DUCK_)) | g_simButtons[id];
			set_uc(uc, UC_Buttons, buttons);
			if (g_simHasYaw[id])
			{
				new Float:ang[3]; ang[1] = g_simYaw[id];
				set_uc(uc, UC_ViewAngles, ang);
				set_pev(id, pev_v_angle, ang);
				set_uc(uc, UC_ForwardMove, 0.0); set_uc(uc, UC_SideMove, 0.0);
			}
		}
		else g_simUntil[id] = 0.0;
	}
	g_cmdButtons[id] = buttons;
	g_cmdMsec[id] = get_uc(uc, UC_Msec);

	// flashlight: impulse 100 (CBasePlayer::ImpulseCommands)
	if (g_on[F_FLASH] && get_uc(uc, UC_Impulse) == 100)
	{
		set_uc(uc, UC_Impulse, 0);
		if (is_playing(id)) flashlight_toggle(id);
	}

	if (g_on[F_SPEC] && pev(id, pev_iuser1) != 0)
		spec_buttons(id, buttons);

	if (!is_playing(id))
	{
		if (g_on[F_DUCK] && (pev(id, pev_flags) & FL_DUCKING_ || g_inDuck[id])) duck_force_stand(id);
		g_lastButtons[id] = buttons;
		return FMRES_IGNORED;
	}

	if (g_on[F_DUCK])
		duck_update(id, buttons);

	if (g_ljPending[id] && get_gametime() > g_ljUntil[id])
		g_ljPending[id] = false;
	if (g_on[F_LJ] && g_hasLJ[id] && !g_ljPending[id])
		longjump_precheck(id, buttons);

	if (g_on[F_JUMP])
		jump_update(id, buttons);

	if (g_on[F_AUTOHOP])
		autohop_pre(id, buttons);

	g_lastButtons[id] = buttons;
	return FMRES_IGNORED;
}

// ======================================================================
//  Jump (PM_Jump)
// ======================================================================

jump_update(id, buttons)
{
	if (!(buttons & IN_JUMP_))
		return;

	new flags = pev(id, pev_flags);
	new Float:vel[3];
	pev(id, pev_velocity, vel);

	if (pev(id, pev_waterlevel) >= 2)
	{
		// swimming, not jumping
		new wt = pev(id, pev_watertype);
		vel[2] = (wt == CONTENTS_WATER_) ? 100.0 : ((wt == CONTENTS_SLIME_) ? 80.0 : 50.0);
		set_pev(id, pev_velocity, vel);
		new Float:now = get_gametime();
		if (now >= g_swimTime[id])
		{
			g_swimTime[id] = now + 1.0;
			emit_sound(id, CHAN_BODY, WADE_SND[random_num(0, 3)], 1.0, ATTN_NORM, 0, PITCH_NORM);
		}
		return;
	}

	if (!(flags & FL_ONGROUND_))
		return;                         // in air: no effect
	new bool:autohop = bool:g_on[F_AUTOHOP];
	if ((g_lastButtons[id] & IN_JUMP_) && !autohop)
		return;                         // don't pogo stick (autohop: keep hopping)

	if (get_pcvar_num(pc_jump_bhopcap) && !(autohop && get_pcvar_num(pc_ah_cap) <= 0))
	{
		new Float:maxs = BUNNYJUMP_FACTOR * Float:pev_float(id, pev_maxspeed);
		new Float:spd = vlen3(vel);
		if (maxs > 0.0 && spd > maxs)
		{
			new Float:frac = (maxs / spd) * 0.65;
			vel[0] *= frac; vel[1] *= frac; vel[2] *= frac;
		}
	}

	if (get_pcvar_num(pc_jump_sound))
		play_surface_step(id, 1.0);

	vel[2] = floatsqroot(2.0 * HL_GRAVITY * get_pcvar_float(pc_jump_height));
	set_pev(id, pev_velocity, vel);
	dbg("jump #%d vz=%.1f", id, vel[2]);
	set_pev(id, pev_flags, flags & ~FL_ONGROUND_);
}

// ======================================================================
//  Duck (PM_Duck / PM_UnDuck / PM_FixPlayerCrouchStuck)
// ======================================================================

duck_update(id, buttons)
{
	new flags = pev(id, pev_flags);
	new bool:ducked = (flags & FL_DUCKING_) != 0;
	new bool:onground = (flags & FL_ONGROUND_) != 0;

	if (!ducked)
	{
		new Float:vo[3]; pev(id, pev_view_ofs, vo);
		if (vo[2] > 0.0) g_standView[id] = vo[2];
		g_standMax[id] = Float:pev_float(id, pev_maxspeed);
	}

	// PM_ReduceTimers (flDuckTime only matters for the long jump)
	if (g_duckTime[id] > 0.0)
	{
		g_duckTime[id] -= float(g_cmdMsec[id]);
		if (g_duckTime[id] < 0.0) g_duckTime[id] = 0.0;
	}

	if (buttons & IN_DUCK_)
	{
		if (!ducked)
		{
			if (!(g_lastButtons[id] & IN_DUCK_)) g_duckTime[id] = 1000.0;
			duck_finish(id, onground);
		}
		else
		{
			duck_view_ease(id);
			if (get_pcvar_float(pc_duck_mult) < 0.999) duck_speed_cap(id);
		}
	}
	else if (ducked)
		duck_unduck(id, onground);
}

// Eases view_ofs from where it was to the crouched eye height (only used for
// the part the settling motion doesn't cover, e.g. Ricochet's 28 -> 12).
duck_view_ease(id)
{
	if (g_viewEaseStart[id] <= 0.0) return;
	new Float:dur = 0.21;                            // ~ time to settle 18 units
	new Float:t = get_gametime() - g_viewEaseStart[id];
	new Float:target = get_pcvar_float(pc_duck_view);
	new Float:vo[3]; pev(id, pev_view_ofs, vo);
	if (t >= dur)
	{
		vo[2] = target;
		g_viewEaseStart[id] = 0.0;
	}
	else
		vo[2] = g_viewEaseFrom[id] + (target - g_viewEaseFrom[id]) * spline(t, 1.0 / dur);
	set_pev(id, pev_view_ofs, vo);
	if (get_pcvar_num(pc_debug) >= 2) { new Float:o[3]; pev(id, pev_origin, o); dbg("ease #%d t=%.2f view=%.1f eye=%.1f", id, t, vo[2], o[2] + vo[2]); }
}

// The client can't predict a duck its own pmove doesn't have, and it only
// smooths *upward* origin steps. So instead of teleporting the origin down 18
// units, switch to the duck hull in place: the hull's bottom is then 18 units
// above the floor and both server and client pmove let the player settle onto
// the floor with normal gravity - a motion the client predicts frame by frame.
duck_finish(id, bool:onground)
{
	set_pev(id, pev_flags, pev(id, pev_flags) | FL_DUCKING_);
	g_inDuck[id] = false;
	dbg("duck #%d (onground=%d)", id, onground);
	g_dbgDuckUntil[id] = get_gametime() + 0.4;

	new Float:mins[3] = { -16.0, -16.0, VEC_DUCK_HULL_MIN_Z }, Float:maxs[3] = { 16.0, 16.0, 18.0 };
	engfunc(EngFunc_SetSize, id, mins, maxs);
	if (onground)
		set_pev(id, pev_flags, pev(id, pev_flags) & ~FL_ONGROUND_);

	new Float:vo[3]; pev(id, pev_view_ofs, vo);
	new Float:sv = stand_view(id), Float:dv = get_pcvar_float(pc_duck_view);
	// standing eye = origin + sv; after settling it is origin - 18 + dv.
	// The fall covers 18 units; ease only what's left (sv - dv), if it's noticeable.
	if (onground && sv - dv > 8.0)
	{
		vo[2] = sv;
		g_viewEaseFrom[id] = sv;
		g_viewEaseStart[id] = get_gametime();
	}
	else
	{
		vo[2] = dv;
		g_viewEaseStart[id] = 0.0;
	}
	set_pev(id, pev_view_ofs, vo);
	if (get_pcvar_float(pc_duck_mult) < 0.999) duck_speed_cap(id);
}

duck_unduck(id, bool:onground)
{
	new Float:o[3]; pev(id, pev_origin, o);
	if (onground) o[2] += DUCK_SHIFT;

	if (hull_blocked(id, o, HULL_HUMAN_))
		return;                          // no room to stand: stay ducked

	set_pev(id, pev_flags, pev(id, pev_flags) & ~FL_DUCKING_);
	g_inDuck[id] = false;
	g_duckTime[id] = 0.0;
	g_viewEaseStart[id] = 0.0;
	dbg("duck #%d stood up (onground=%d)", id, onground);
	new Float:vo[3]; pev(id, pev_view_ofs, vo);
	vo[2] = stand_view(id);
	set_pev(id, pev_view_ofs, vo);

	new Float:mins[3] = { -16.0, -16.0, VEC_HULL_MIN_Z }, Float:maxs[3] = { 16.0, 16.0, 36.0 };
	engfunc(EngFunc_SetSize, id, mins, maxs);
	engfunc(EngFunc_SetOrigin, id, o);
	duck_speed_restore(id);
}

duck_force_stand(id)
{
	g_inDuck[id] = false;
	if (pev(id, pev_flags) & FL_DUCKING_)
	{
		new Float:o[3]; pev(id, pev_origin, o);
		if (!hull_blocked(id, o, HULL_HUMAN_))
		{
			set_pev(id, pev_flags, pev(id, pev_flags) & ~FL_DUCKING_);
			new Float:mins[3] = { -16.0, -16.0, VEC_HULL_MIN_Z }, Float:maxs[3] = { 16.0, 16.0, 36.0 };
			engfunc(EngFunc_SetSize, id, mins, maxs);
		}
	}
	duck_speed_restore(id);
}

// HL scales the movement input by 0.333 while ducked; capping maxspeed at
// input*0.333 gives the same wish speed and is predicted by the client.
duck_speed_cap(id)
{
	new Float:cap = get_pcvar_float(pc_duck_input) * get_pcvar_float(pc_duck_mult);
	new Float:cur = Float:pev_float(id, pev_maxspeed);
	if (cur > cap || !g_capped[id])
	{
		if (!g_capped[id] && cur > 0.0) g_standMax[id] = cur;
		set_pev(id, pev_maxspeed, gx_min(cap, (g_standMax[id] > 0.0) ? g_standMax[id] : cap));
		g_capped[id] = true;
	}
}

duck_speed_restore(id)
{
	if (g_capped[id] && g_standMax[id] > 0.0)
		set_pev(id, pev_maxspeed, g_standMax[id]);
	g_capped[id] = false;
}

Float:stand_view(id)
{
	return (g_standView[id] > 0.0) ? g_standView[id] : 28.0;
}

// ======================================================================
//  Long jump (PM_Jump with "slj")
// ======================================================================

longjump_precheck(id, buttons)
{
	new flags = pev(id, pev_flags);
	if (!(flags & FL_ONGROUND_) || !(buttons & IN_JUMP_) || (g_lastButtons[id] & IN_JUMP_))
		return;
	if (pev(id, pev_waterlevel) >= 2)
		return;

	// duck state: native pmove fields where the game ducks itself, ours otherwise
	new bool:inDuck, Float:duckTime;
	if (g_on[F_DUCK])
	{
		inDuck = g_inDuck[id] || (flags & FL_DUCKING_) != 0;
		duckTime = g_duckTime[id];
	}
	else
	{
		inDuck = pev(id, pev_bInDuck) != 0 || (flags & FL_DUCKING_) != 0;
		duckTime = float(pev(id, pev_flDuckTime));
		// PM_Duck runs before PM_Jump in the same frame: a duck press in this
		// very command already counts (flDuckTime = 1000, bInDuck = true)
		if ((buttons & IN_DUCK_) && !(g_lastButtons[id] & IN_DUCK_) && !(flags & FL_DUCKING_))
		{
			inDuck = true;
			duckTime = 1000.0;
		}
	}
	new Float:vel[3]; pev(id, pev_velocity, vel);
	dbg("lj check #%d inDuck=%d duckBtn=%d duckTime=%.0f speed=%.0f", id, inDuck, (buttons & IN_DUCK_) != 0, duckTime, vlen3(vel));
	if (!inDuck || !(buttons & IN_DUCK_) || duckTime <= 0.0)
		return;
	if (vlen3(vel) <= 50.0)
		return;

	g_ljPending[id] = true;
	g_ljUntil[id] = get_gametime() + 0.1;     // the game's own jump may land a command later
}

new g_dbgPrevBtn[33];
public fw_PostThink(id)
{
	if (g_on[F_AUTOHOP])
	{
		ahop_restore(id);
		autohop_post(id);
	}
	if (get_pcvar_num(pc_debug) >= 2 && get_gametime() < g_dbgDuckUntil[id])
	{
		new Float:o[3], Float:vo[3], Float:v[3]; pev(id, pev_origin, o); pev(id, pev_view_ofs, vo); pev(id, pev_velocity, v);
		dbg("settle #%d z=%.1f vz=%.1f onground=%d view=%.1f eye=%.1f", id, o[2], v[2], (pev(id, pev_flags) & FL_ONGROUND_) != 0, vo[2], o[2] + vo[2]);
	}
	if (get_pcvar_num(pc_debug) && (g_cmdButtons[id] & IN_JUMP_) && !(g_dbgPrevBtn[id] & IN_JUMP_))
	{
		new Float:v[3]; pev(id, pev_velocity, v);
		dbg("jumpcmd post #%d onground=%d vz=%.1f ducking=%d pending=%d", id, (pev(id, pev_flags) & FL_ONGROUND_) != 0, v[2], (pev(id, pev_flags) & FL_DUCKING_) != 0, g_ljPending[id]);
	}
	g_dbgPrevBtn[id] = g_cmdButtons[id];
	if (!g_ljPending[id])
		return FMRES_IGNORED;
	new Float:vel[3]; pev(id, pev_velocity, vel);
	if (!is_playing(id) || !(g_cmdButtons[id] & IN_DUCK_))
	{
		g_ljPending[id] = false;        // released duck / died: no super jump
		return FMRES_IGNORED;
	}
	if ((pev(id, pev_flags) & FL_ONGROUND_) || vel[2] < 180.0)
		return FMRES_IGNORED;           // the game hasn't jumped yet
	g_ljPending[id] = false;

	new Float:ang[3], Float:fwd[3];
	pev(id, pev_v_angle, ang);
	engfunc(EngFunc_MakeVectors, ang);
	global_get(glb_v_forward, fwd);

	new Float:spd = get_pcvar_float(pc_lj_speed);
	vel[0] = fwd[0] * spd;
	vel[1] = fwd[1] * spd;
	// keep the game's own jump + gravity fix-up, swap 45-unit height for long-jump height
	vel[2] += floatsqroot(2.0 * HL_GRAVITY * get_pcvar_float(pc_lj_height)) - floatsqroot(2.0 * HL_GRAVITY * 45.0);
	set_pev(id, pev_velocity, vel);

	new Float:punch[3]; pev(id, pev_punchangle, punch);
	punch[0] = -get_pcvar_float(pc_lj_punch);
	set_pev(id, pev_punchangle, punch);

	if (get_pcvar_num(pc_debug)) server_print("[restorations] longjump #%d vel=%.1f %.1f %.1f horiz=%.1f punch=%.1f", id, vel[0], vel[1], vel[2], floatsqroot(vel[0]*vel[0]+vel[1]*vel[1]), punch[0]);
	return FMRES_IGNORED;
}

public fw_Touch(ent, other)
{
	if (!g_on[F_LJ] || !pev_valid(ent) || !pev_valid(other))
		return FMRES_IGNORED;
	// the engine calls Touch both ways round: normalise to (item, player)
	if (1 <= ent <= g_iMaxPlayers) { new t = ent; ent = other; other = t; }
	if (other < 1 || other > g_iMaxPlayers)
		return FMRES_IGNORED;

	new cls[16];
	pev(ent, pev_classname, cls, charsmax(cls));
	if (!equal(cls, "item_longjump"))
		return FMRES_IGNORED;
	dbg("touch item_longjump ent=%d other=%d playing=%d has=%d eff=%d", ent, other, is_playing(other), g_hasLJ[other], pev(ent, pev_effects));
	if (!is_playing(other) || g_hasLJ[other] || (pev(ent, pev_effects) & 128))
		return FMRES_IGNORED;
	// TFC's own item_longjump already hides/respawns itself on touch
	new bool:nativeRespawn = (g_iGame == GAME_TFC);

	g_hasLJ[other] = true;
	dbg("longjump module picked up by #%d", other);
	if (get_pcvar_num(pc_lj_voice))
		emit_sound(other, CHAN_STATIC, SND_LJ_ON, 0.85, ATTN_NORM, 0, PITCH_NORM);   // EMIT_SOUND_SUIT "!HEV_A1"

	// HL multiplayer: the item disappears and respawns after 30 s
	new Float:rs = get_pcvar_float(pc_lj_respawn);
	if (rs > 0.0 && !nativeRespawn)
	{
		set_pev(ent, pev_effects, pev(ent, pev_effects) | 128);   // EF_NODRAW
		set_pev(ent, pev_solid, SOLID_NOT);
		new data[1]; data[0] = ent;
		set_task(rs, "task_lj_respawn", ent + 1000, data, 1);
	}
	return FMRES_IGNORED;
}

public task_lj_respawn(data[])
{
	new ent = data[0];
	if (!pev_valid(ent)) return;
	set_pev(ent, pev_effects, pev(ent, pev_effects) & ~128);
	set_pev(ent, pev_solid, SOLID_TRIGGER);
	new Float:o[3]; pev(ent, pev_origin, o);
	engfunc(EngFunc_SetOrigin, ent, o);
	emit_sound(ent, CHAN_WEAPON, SND_RESPAWN, 1.0, ATTN_NORM, 0, 150);
}

// ======================================================================
//  PreThink: ladders + flashlight battery
// ======================================================================

new Float:g_dbgThink[33];
public fw_PreThink(id)
{
	if (get_pcvar_num(pc_debug) >= 2 && 1 <= id <= 32 && get_gametime() > g_dbgThink[id])
	{
		g_dbgThink[id] = get_gametime() + 1.0;
		new Float:n[3], Float:hp; pev(id, pev_health, hp);
		dbg("think #%d client=%d playing=%d hp=%.0f dead=%d iuser1=%d solid=%d vol=%d btn=%d", id, is_client(id), is_playing(id), hp, pev(id, pev_deadflag), pev(id, pev_iuser1), pev(id, pev_solid), (g_numTexLad && is_playing(id)) ? find_ladder_volume(id, n) : false, g_cmdButtons[id]);
	}
	if (!is_playing(id))
	{
		if (g_ladderFly[id]) { g_ladderFly[id] = false; }
		return FMRES_IGNORED;
	}
	if (g_on[F_LADDER] && (g_numLadders || g_texLadders))
		ladder_update(id);
	if (g_on[F_FLASH])
		flashlight_think(id);
	return FMRES_IGNORED;
}

ladder_update(id)
{
	new mt = pev(id, pev_movetype);
	if (mt == MOVETYPE_NOCLIP_ || (pev(id, pev_flags) & FL_ONTRAIN_))
	{
		g_ladderFly[id] = false;
		return;
	}

	new Float:normal[3];
	new ladder = find_ladder(id);
	new bool:found = ladder != 0;
	if (!found && g_numTexLad)
		found = find_ladder_volume(id, normal);
	if (!found && g_texLadders)
		found = find_texture_ladder(id, normal);
	if (!found)
	{
		// PM_PlayerMove: leaving the ladder puts you back on MOVETYPE_WALK
		if (g_ladderFly[id])
		{
			if (pev(id, pev_movetype) == MOVETYPE_FLY_) set_pev(id, pev_movetype, MOVETYPE_WALK_);
			g_ladderFly[id] = false;
		}
		return;
	}

	// PM_LadderMove
	new bool:ducked = (pev(id, pev_flags) & FL_DUCKING_) != 0;
	new hull = ducked ? HULL_HEAD_ : HULL_HUMAN_;
	new Float:org[3];
	pev(id, pev_origin, org);

	if (!g_ladderFly[id]) dbg("ladder #%d on %s ladder (ent %d) normal %.2f %.2f %.2f", id, ladder ? "func_ladder" : "textured", ladder, normal[0], normal[1], normal[2]);
	g_ladNormal[id] = normal;
	set_pev(id, pev_movetype, MOVETYPE_FLY_);
	g_ladderFly[id] = true;

	new Float:floorp[3]; floorp = org;
	floorp[2] += (ducked ? VEC_DUCK_HULL_MIN_Z : VEC_HULL_MIN_Z) - 1.0;
	new bool:onFloor = engfunc(EngFunc_PointContents, floorp) == CONTENTS_SOLID_;

	if (ladder)
	{
		new Float:amin[3], Float:amax[3], Float:center[3];
		pev(ladder, pev_absmin, amin);
		pev(ladder, pev_absmax, amax);
		for (new i = 0; i < 3; i++) center[i] = (amin[i] + amax[i]) * 0.5;
		engfunc(EngFunc_TraceModel, org, center, hull, ladder, 0);
		new Float:frac; get_tr2(0, TR_flFraction, frac);
		if (frac == 1.0)
			return;
		get_tr2(0, TR_vecPlaneNormal, normal);
	}
	new Float:ang[3], Float:vpn[3], Float:vright[3];
	pev(id, pev_v_angle, ang);
	engfunc(EngFunc_MakeVectors, ang);
	global_get(glb_v_forward, vpn);
	global_get(glb_v_right, vright);

	new Float:speed = get_pcvar_float(pc_lad_speed);
	new Float:maxspeed = Float:pev_float(id, pev_maxspeed);
	if (maxspeed > 0.0 && speed > maxspeed) speed = maxspeed;
	if (ducked) speed *= DUCK_MULT;

	new b = g_cmdButtons[id];
	new Float:fwd = 0.0, Float:right = 0.0;
	if (b & IN_BACK_)      fwd -= speed;
	if (b & IN_FORWARD_)   fwd += speed;
	if (b & IN_MOVELEFT_)  right -= speed;
	if (b & IN_MOVERIGHT_) right += speed;

	new Float:vel[3];
	if (b & IN_JUMP_)
	{
		set_pev(id, pev_movetype, MOVETYPE_WALK_);
		new Float:j = get_pcvar_float(pc_lad_jumpoff);
		for (new i = 0; i < 3; i++) vel[i] = normal[i] * j;
		set_pev(id, pev_velocity, vel);
		return;
	}

	if (fwd != 0.0 || right != 0.0)
	{
		new Float:velocity[3], Float:perp[3], Float:cross[3], Float:lateral[3], Float:tmp[3];
		for (new i = 0; i < 3; i++) velocity[i] = vpn[i] * fwd + vright[i] * right;

		// perp = up x normal
		perp[0] = -normal[1]; perp[1] = normal[0]; perp[2] = 0.0;
		vnorm(perp);

		new Float:nd = velocity[0]*normal[0] + velocity[1]*normal[1] + velocity[2]*normal[2];
		for (new i = 0; i < 3; i++) { cross[i] = normal[i] * nd; lateral[i] = velocity[i] - cross[i]; }

		// tmp = normal x perp
		tmp[0] = normal[1]*perp[2] - normal[2]*perp[1];
		tmp[1] = normal[2]*perp[0] - normal[0]*perp[2];
		tmp[2] = normal[0]*perp[1] - normal[1]*perp[0];
		for (new i = 0; i < 3; i++) vel[i] = lateral[i] - nd * tmp[i];

		if (onFloor && nd > 0.0)        // on ground moving away from the ladder
			for (new i = 0; i < 3; i++) vel[i] += MAX_CLIMB_SPEED * normal[i];
	}
	set_pev(id, pev_velocity, vel);
}

find_ladder(id)
{
	new bool:ducked = (pev(id, pev_flags) & FL_DUCKING_) != 0;
	new hull = ducked ? HULL_HEAD_ : HULL_HUMAN_;
	new Float:org[3], Float:pmin[3], Float:pmax[3];
	pev(id, pev_origin, org);
	pev(id, pev_absmin, pmin);
	pev(id, pev_absmax, pmax);

	for (new i = 0; i < g_numLadders; i++)
	{
		new l = g_ladders[i];
		if (!pev_valid(l)) continue;
		new Float:lmin[3], Float:lmax[3];
		pev(l, pev_absmin, lmin);
		pev(l, pev_absmax, lmax);
		if (pmin[0] > lmax[0] + 1.0 || pmax[0] < lmin[0] - 1.0 ||
		    pmin[1] > lmax[1] + 1.0 || pmax[1] < lmin[1] - 1.0 ||
		    pmin[2] > lmax[2] + 1.0 || pmax[2] < lmin[2] - 1.0)
			continue;
		// PM_Ladder: player origin tested against the ladder model in the player's hull
		engfunc(EngFunc_TraceModel, org, org, hull, l, 0);
		if (get_tr2(0, TR_StartSolid) || get_tr2(0, TR_AllSolid))
			return l;
	}
	return 0;
}

// ---------------------------------------------------------------- flashlight

flashlight_toggle(id)
{
	if (g_flashOn[id]) flashlight_off(id);
	else flashlight_on(id);
}

flashlight_on(id)
{
	emit_sound(id, CHAN_WEAPON, SND_FLASH, 1.0, ATTN_NORM, 0, PITCH_NORM);
	set_pev(id, pev_effects, pev(id, pev_effects) | EF_DIMLIGHT_);
	g_flashOn[id] = true;
	flashlight_msg(id, 1);
	g_flashTime[id] = get_gametime() + get_pcvar_float(pc_fl_drain_time);
}

flashlight_off(id)
{
	emit_sound(id, CHAN_WEAPON, SND_FLASH, 1.0, ATTN_NORM, 0, PITCH_NORM);
	set_pev(id, pev_effects, pev(id, pev_effects) & ~EF_DIMLIGHT_);
	g_flashOn[id] = false;
	flashlight_msg(id, 0);
	g_flashTime[id] = get_gametime() + get_pcvar_float(pc_fl_charge_time);
}

flashlight_msg(id, on)
{
	if (g_msgFlashlight > 0 && get_pcvar_num(pc_fl_hud))
	{
		message_begin(MSG_ONE, g_msgFlashlight, _, id);
		write_byte(on);
		write_byte(get_pcvar_num(pc_fl_drain) ? g_battery[id] : 100);
		message_end();
	}
}

flashlight_think(id)
{
	// keep the light bit set while on (the game may rewrite pev->effects)
	if (g_flashOn[id] && !(pev(id, pev_effects) & EF_DIMLIGHT_))
		set_pev(id, pev_effects, pev(id, pev_effects) | EF_DIMLIGHT_);

	if (!get_pcvar_num(pc_fl_drain))
		return;

	new Float:now = get_gametime();
	if (g_flashTime[id] == 0.0 || g_flashTime[id] > now)
		return;

	if (g_flashOn[id])
	{
		if (g_battery[id] > 0)
		{
			g_flashTime[id] = now + get_pcvar_float(pc_fl_drain_time);
			g_battery[id]--;
			if (!g_battery[id]) flashlight_off(id);
		}
	}
	else
	{
		if (g_battery[id] < 100)
		{
			g_flashTime[id] = now + get_pcvar_float(pc_fl_charge_time);
			g_battery[id]++;
		}
		else
			g_flashTime[id] = 0.0;
	}
	if (g_msgFlashBat > 0 && get_pcvar_num(pc_fl_hud))
	{
		message_begin(MSG_ONE, g_msgFlashBat, _, id);
		write_byte(g_battery[id]);
		message_end();
	}
}

// ======================================================================
//  surface step sounds (PM_CatagorizeTextureType + PM_PlayStepSound)
// ======================================================================

load_materials()
{
	g_tMaterials = TrieCreate();
	new paths[2][] = { "sound/materials.txt", "../valve/sound/materials.txt" };
	for (new p = 0; p < 2; p++)
	{
		if (!file_exists(paths[p])) continue;
		new f = fopen(paths[p], "rt");
		if (!f) continue;
		new line[64], t[4], name[32];
		while (!feof(f))
		{
			fgets(f, line, charsmax(line));
			trim(line);
			if (!line[0] || line[0] == '/') continue;
			strbreak(line, t, charsmax(t), name, charsmax(name));
			trim(name);
			if (!t[0] || !name[0]) continue;
			name[12] = 0;                          // CBTEXTURENAMEMAX - 1
			strtoupper(name);
			if (!TrieKeyExists(g_tMaterials, name))
				TrieSetCell(g_tMaterials, name, toupper(t[0]));
		}
		fclose(f);
		break;
	}
}

play_surface_step(id, Float:vol)
{
	new step = 0;                                  // STEP_CONCRETE
	if (g_tMaterials)
	{
		new Float:s[3], Float:e[3], tex[32];
		pev(id, pev_origin, s);
		e = s; e[2] -= 64.0;
		engfunc(EngFunc_TraceTexture, 0, s, e, tex, charsmax(tex));
		// skip special prefixes, as PM_CatagorizeTextureType does
		new pos = 0;
		if ((tex[0] == '-' || tex[0] == '+') && strlen(tex) > 2) pos = 2;
		if (tex[pos] == '{' || tex[pos] == '!' || tex[pos] == '~' || tex[pos] == ' ') pos++;
		new name[16];
		copy(name, 12, tex[pos]);
		strtoupper(name);
		new c;
		if (TrieGetCell(g_tMaterials, name, c))
		{
			switch (c)
			{
				case 'M': step = 1;
				case 'D': step = 2;
				case 'V': step = 3;
				case 'G': step = 4;
				case 'T': step = 5;
				case 'S': step = 6;
			}
		}
	}
	emit_sound(id, CHAN_BODY, STEP_SND[step][random_num(0, 3)], vol, ATTN_NORM, 0, PITCH_NORM);
}

// ======================================================================
//  helpers
// ======================================================================

bool:hull_blocked(id, const Float:o[3], hull)
{
	engfunc(EngFunc_TraceHull, o, o, DONT_IGNORE_MONSTERS, hull, id, 0);
	return (get_tr2(0, TR_StartSolid) || get_tr2(0, TR_AllSolid)) ? true : false;
}

Float:spline(Float:value, Float:scale)
{
	value = scale * value;
	new Float:sq = value * value;
	return 3.0 * sq - 2.0 * sq * value;
}

Float:pev_float(id, field)
{
	new Float:v;
	pev(id, field, v);
	return v;
}

Float:vlen3(const Float:v[3]) { return floatsqroot(v[0]*v[0] + v[1]*v[1] + v[2]*v[2]); }
vnorm(Float:v[3]) { new Float:l = vlen3(v); if (l > 0.0) { v[0] /= l; v[1] /= l; v[2] /= l; } }
Float:gx_min(Float:a, Float:b) { return a < b ? a : b; }

precache_sound_safe(const snd[])
{
	new p[96];
	formatex(p, charsmax(p), "sound/%s", snd);
	new v[96];
	formatex(v, charsmax(v), "../valve/sound/%s", snd);
	if (file_exists(p) || file_exists(v))
		precache_sound(snd);
}

public cmd_status(id, level, cid)
{
	if (!cmd_access(id, level, cid, 1)) return PLUGIN_HANDLED;
	console_print(id, "[restorations] v%s game=%d jump=%d duck=%d ladders=%d (func_ladder %d, textured %d) flashlight=%d (drain %d) longjump=%d hlitems=%d (converted %d) laddervolumes=%d autohop=%d",
		VERSION, g_iGame, g_on[F_JUMP], g_on[F_DUCK], g_on[F_LADDER], g_numLadders, g_texLadders, g_on[F_FLASH], get_pcvar_num(pc_fl_drain), g_on[F_LJ], g_on[F_HLITEMS], g_hlConverted, g_numTexLad, g_on[F_AUTOHOP]);
	for (new k = 0; k < g_numTexLad; k++)
	{
		new e = g_texLadEnt[k], Float:mn[3], Float:mx[3];
		pev(e, pev_absmin, mn); pev(e, pev_absmax, mx);
		console_print(id, "[restorations]   ladder volume ent %d (%.0f %.0f %.0f)-(%.0f %.0f %.0f) normal %.0f %.0f", e, mn[0], mn[1], mn[2], mx[0], mx[1], mx[2], g_texLadN[k][0], g_texLadN[k][1]);
	}
	if (g_on[F_LJ])
	{
		new ent = -1, n = 0, holders[64], hl = 0;
		while ((ent = engfunc(EngFunc_FindEntityByString, ent, "classname", "item_longjump")) > 0)
		{
			new Float:o[3]; pev(ent, pev_origin, o);
			console_print(id, "[restorations]   item_longjump #%d at %.0f %.0f %.0f solid=%d effects=%d", ent, o[0], o[1], o[2], pev(ent, pev_solid), pev(ent, pev_effects));
			n++;
		}
		for (new i = 1; i <= g_iMaxPlayers; i++) if (g_hasLJ[i]) hl += formatex(holders[hl], charsmax(holders) - hl, "%d ", i);
		console_print(id, "[restorations]   %d item_longjump, module holders: %s", n, hl ? holders : "none");
	}
	return PLUGIN_HANDLED;
}

public cmd_fl_toggle(id, level, cid)
{
	if (!cmd_access(id, level, cid, 2)) return PLUGIN_HANDLED;
	new arg[32]; read_argv(1, arg, charsmax(arg));
	new t = cmd_target(id, arg, CMDTARGET_ALLOW_SELF);
	if (!t) return PLUGIN_HANDLED;
	if (!g_on[F_FLASH] || !is_playing(t)) { console_print(id, "[restorations] flashlight not available"); return PLUGIN_HANDLED; }
	flashlight_toggle(t);
	console_print(id, "[restorations] flashlight %s for #%d (effects=%d)", g_flashOn[t] ? "ON" : "OFF", t, pev(t, pev_effects));
	return PLUGIN_HANDLED;
}

dbg(const fmt[], any:...)
{
	if (!get_pcvar_num(pc_debug)) return;
	new msg[128];
	vformat(msg, charsmax(msg), fmt, 2);
	server_print("[restorations] %s", msg);
}

// Ladder-textured walls (HL maps converted without their func_ladder volumes).
// Trace from the player's centre along the view yaw, and back into the ladder
// we were already on, looking for a near-vertical face whose texture matches.
bool:find_texture_ladder(id, Float:normal[3])
{
	new Float:org[3], Float:ang[3];
	pev(id, pev_origin, org);
	pev(id, pev_v_angle, ang);
	return texture_ladder_at(id, org, ang[1], g_ladderFly[id], g_ladNormal[id], normal);
}

bool:texture_ladder_at(skip, const Float:org[3], Float:yaw, bool:usePrev, const Float:prevN[3], Float:normal[3])
{
	new Float:ang[3], Float:dirs[2][3];
	ang[1] = yaw;
	engfunc(EngFunc_MakeVectors, ang);
	global_get(glb_v_forward, dirs[0]);
	new nd = 1;
	if (usePrev)
	{
		dirs[1][0] = -prevN[0]; dirs[1][1] = -prevN[1]; dirs[1][2] = 0.0;
		vnorm(dirs[1]);
		nd = 2;
	}

	new match[32];
	get_pcvar_string(pc_lad_match, match, charsmax(match));
	for (new k = nd - 1; k >= 0; k--)
	{
		new Float:e[3];
		for (new i = 0; i < 3; i++) e[i] = org[i] + dirs[k][i] * 22.0;   // 16 hull half-width + reach
		engfunc(EngFunc_TraceLine, org, e, IGNORE_MONSTERS, skip, 0);
		new Float:frac; get_tr2(0, TR_flFraction, frac);
		if (frac >= 1.0) continue;
		new Float:n[3]; get_tr2(0, TR_vecPlaneNormal, n);
		if (floatabs(n[2]) > 0.7) continue;
		new hit = get_tr2(0, TR_pHit);
		if (hit < 0) hit = 0;
		new tex[32];
		engfunc(EngFunc_TraceTexture, hit, org, e, tex, charsmax(tex));
		if (containi(tex, match) == -1) continue;
		normal = n;
		return true;
	}
	return false;
}

// Read the map's texture lump once: only bother tracing when some texture
// name contains the ladder match string.
bool:map_has_ladder_texture()
{
	new map[64], path[96];
	get_mapname(map, charsmax(map));
	formatex(path, charsmax(path), "maps/%s.bsp", map);
	new f = fopen(path, "rb");
	if (!f) return false;
	new match[32];
	get_pcvar_string(pc_lad_match, match, charsmax(match));

	new ver, ofs, len;
	fread(f, ver, BLOCK_INT);
	fseek(f, 4 + 2 * 8, SEEK_SET);              // lump 2 = textures
	fread(f, ofs, BLOCK_INT);
	fread(f, len, BLOCK_INT);
	new bool:found = false;
	if (ver == 30 && ofs > 0 && len > 4)
	{
		new count;
		fseek(f, ofs, SEEK_SET);
		fread(f, count, BLOCK_INT);
		if (count > 0 && count < 4096)
		{
			static offs[4096];
			for (new i = 0; i < count; i++) fread(f, offs[i], BLOCK_INT);
			for (new i = 0; i < count && !found; i++)
			{
				if (offs[i] < 0) continue;
				fseek(f, ofs + offs[i], SEEK_SET);
				new name[17], c;
				for (new j = 0; j < 16; j++) { fread(f, c, BLOCK_BYTE); name[j] = c & 0xFF; }
				name[16] = 0;
				if (containi(name, match) != -1) found = true;
			}
		}
	}
	fclose(f);
	return found;
}

public cmd_ladder_test(id, level, cid)
{
	if (!cmd_access(id, level, cid, 5)) return PLUGIN_HANDLED;
	new a[16], Float:o[3], Float:yaw, Float:n[3], Float:z[3];
	for (new i = 0; i < 3; i++) { read_argv(i + 1, a, charsmax(a)); o[i] = str_to_float(a); }
	read_argv(4, a, charsmax(a)); yaw = str_to_float(a);
	new bool:hit = texture_ladder_at(0, o, yaw, false, z, n);
	console_print(id, "[restorations] ladder at (%.0f %.0f %.0f) yaw %.0f: %s normal %.2f %.2f %.2f (map textured ladders: %d)",
		o[0], o[1], o[2], yaw, hit ? "YES" : "no", n[0], n[1], n[2], g_texLadders);
	return PLUGIN_HANDLED;
}

public cmd_sim(id, level, cid)
{
	if (!cmd_access(id, level, cid, 4) || !get_pcvar_num(pc_debug)) return PLUGIN_HANDLED;
	new a[32]; read_argv(1, a, charsmax(a));
	new t = cmd_target(id, a, CMDTARGET_ALLOW_SELF);
	if (!t) return PLUGIN_HANDLED;
	read_argv(2, a, charsmax(a)); g_simButtons[t] = str_to_num(a);
	read_argv(3, a, charsmax(a)); g_simUntil[t] = get_gametime() + str_to_float(a);
	g_simHasYaw[t] = read_argc() > 4;
	if (g_simHasYaw[t]) { read_argv(4, a, charsmax(a)); g_simYaw[t] = str_to_float(a); }
	console_print(id, "[restorations] sim #%d buttons=%d", t, g_simButtons[t]);
	return PLUGIN_HANDLED;
}

public cmd_inspect(id, level, cid)
{
	if (!cmd_access(id, level, cid, 2)) return PLUGIN_HANDLED;
	new a[32]; read_argv(1, a, charsmax(a));
	new t = cmd_target(id, a, CMDTARGET_ALLOW_SELF);
	if (!t) return PLUGIN_HANDLED;
	new Float:o[3], Float:mn[3], Float:mx[3], Float:vo[3], Float:v[3], Float:ms;
	pev(t, pev_origin, o); pev(t, pev_mins, mn); pev(t, pev_maxs, mx); pev(t, pev_view_ofs, vo); pev(t, pev_velocity, v); pev(t, pev_maxspeed, ms);
	new fl = pev(t, pev_flags);
	{ new Float:hp; pev(t, pev_health, hp); console_print(id, "[restorations] #%d alive=%d conn=%d iuser1=%d deadflag=%d health=%.0f solid=%d team=%d", t, is_user_alive(t), is_user_connected(t), pev(t, pev_iuser1), pev(t, pev_deadflag), hp, pev(t, pev_solid), pev(t, pev_team)); }
	console_print(id, "[restorations] #%d z=%.1f ducking=%d onground=%d inDuck=%d mins_z=%.0f maxs_z=%.0f view=%.1f maxspeed=%.1f movetype=%d vel=%.0f %.0f %.0f eff=%d",
		t, o[2], (fl & FL_DUCKING_) != 0, (fl & FL_ONGROUND_) != 0, g_inDuck[t], mn[2], mx[2], vo[2], ms, pev(t, pev_movetype), v[0], v[1], v[2], pev(t, pev_effects));
	return PLUGIN_HANDLED;
}

public cmd_tp(id, level, cid)
{
	if (!cmd_access(id, level, cid, 6) || !get_pcvar_num(pc_debug)) return PLUGIN_HANDLED;
	new a[32]; read_argv(1, a, charsmax(a));
	new t = cmd_target(id, a, CMDTARGET_ALLOW_SELF);
	if (!t) return PLUGIN_HANDLED;
	new Float:o[3], Float:ang[3];
	for (new i = 0; i < 3; i++) { read_argv(i + 2, a, charsmax(a)); o[i] = str_to_float(a); }
	read_argv(5, a, charsmax(a)); ang[1] = str_to_float(a);
	engfunc(EngFunc_SetOrigin, t, o);
	set_pev(t, pev_v_angle, ang); set_pev(t, pev_angles, ang); set_pev(t, pev_fixangle, 1);
	new Float:z[3]; set_pev(t, pev_velocity, z);
	return PLUGIN_HANDLED;
}

// ======================================================================
//  HL map items -> DMC items
// ======================================================================


new const HLITEM_DEFAULTS[][] =
{
	"; GoldSrc Restorations - Half-Life map entity -> DMC entity (rs_hlitems)",
	"; <hl classname>  <dmc classname | ->  [spawnflags]      '-' = drop it",
	"; Only HL classnames the game doesn't have are converted, so DMC maps are never touched.",
	"weapon_crowbar        -",
	"weapon_9mmhandgun     item_shells",
	"weapon_glock          item_shells",
	"weapon_357            weapon_supershotgun",
	"weapon_python         weapon_supershotgun",
	"weapon_shotgun        weapon_supershotgun",
	"weapon_9mmAR          weapon_nailgun",
	"weapon_mp5            weapon_nailgun",
	"weapon_crossbow       weapon_supernailgun",
	"weapon_hornetgun      weapon_supernailgun",
	"weapon_satchel        weapon_grenadelauncher",
	"weapon_rpg            weapon_rocketlauncher",
	"weapon_gauss          weapon_lightning",
	"weapon_egon           weapon_lightning",
	"weapon_handgrenade    item_rockets",
	"weapon_tripmine       item_rockets",
	"weapon_snark          item_spikes",
	"ammo_9mmclip          item_spikes",
	"ammo_glockclip        item_spikes",
	"ammo_9mmAR            item_spikes",
	"ammo_mp5clip          item_spikes",
	"ammo_9mmbox           item_spikes    1",
	"ammo_chainammo        item_spikes    1",
	"ammo_ARgrenades       item_rockets",
	"ammo_mp5grenades      item_rockets",
	"ammo_buckshot         item_shells",
	"ammo_357              item_shells",
	"ammo_crossbow         item_spikes",
	"ammo_rpgclip          item_rockets",
	"ammo_gaussclip        item_cells",
	"ammo_egonclip         item_cells",
	"item_healthkit        item_health",
	"item_battery          item_armor1",
	"item_longjump         -",
	"item_suit             -"
};

hlitems_load_table()
{
	g_numMap = 0;
	new path[256];
	get_configsdir(path, charsmax(path));
	format(path, charsmax(path), "%s/goldsrc_restorations_hlitems.ini", path);
	if (!file_exists(path))
	{
		new f = fopen(path, "wt");
		if (f)
		{
			for (new i = 0; i < sizeof HLITEM_DEFAULTS; i++) { fputs(f, HLITEM_DEFAULTS[i]); fputs(f, "^n"); }
			fclose(f);
		}
	}
	new f = fopen(path, "rt");
	if (!f) return;
	new line[128], a[32], b[32], c[16];
	while (!feof(f) && g_numMap < MAX_MAP)
	{
		fgets(f, line, charsmax(line));
		trim(line);
		if (!line[0] || line[0] == ';' || line[0] == '/') continue;
		a[0] = b[0] = c[0] = 0;
		parse(line, a, charsmax(a), b, charsmax(b), c, charsmax(c));
		if (!a[0] || !b[0]) continue;
		copy(g_mapFrom[g_numMap], 31, a);
		copy(g_mapTo[g_numMap], 31, b);
		g_mapFlags[g_numMap] = c[0] ? str_to_num(c) : -1;
		g_numMap++;
	}
	fclose(f);
}

hlitems_convert()
{
	g_hlConverted = 0;
	g_numPend = 0;
	g_nativeItems = 0;
	hlitems_load_table();
	if (!g_numMap) return;

	new map[64], path[96];
	get_mapname(map, charsmax(map));
	formatex(path, charsmax(path), "maps/%s.bsp", map);
	new f = fopen(path, "rb");
	if (!f)
	{
		formatex(path, charsmax(path), "../valve/maps/%s.bsp", map);
		f = fopen(path, "rb");
	}
	if (!f) return;

	new ver, ofs, len;
	fread(f, ver, BLOCK_INT);
	fread(f, ofs, BLOCK_INT);          // lump 0 = entities
	fread(f, len, BLOCK_INT);
	if (ver != 30 || ofs <= 0 || len <= 0) { fclose(f); return; }
	fseek(f, ofs, SEEK_SET);

	new line[256], key[64], val[192];
	new cls[64], Float:origin[3], Float:angles[3], bool:inEnt, bool:haveOrigin;
	while (!feof(f) && ftell(f) < ofs + len)
	{
		fgets(f, line, charsmax(line));
		trim(line);
		if (line[0] == '{') { inEnt = true; cls[0] = 0; haveOrigin = false; angles[0] = angles[1] = angles[2] = 0.0; continue; }
		if (line[0] == '}')
		{
			if (inEnt && cls[0] && haveOrigin) hlitems_collect(cls, origin, angles);
			inEnt = false;
			continue;
		}
		if (!inEnt || line[0] != '"') continue;
		key[0] = val[0] = 0;
		parse(line, key, charsmax(key), val, charsmax(val));
		if (equal(key, "classname")) copy(cls, charsmax(cls), val);
		else if (equal(key, "origin")) { parse_vec(val, origin); haveOrigin = true; }
		else if (equal(key, "angles")) parse_vec(val, angles);
		else if (equal(key, "angle")) { angles[1] = str_to_float(val); }
	}
	fclose(f);

	// A map that already has the game's own weapons/items was made for this
	// game; its HL leftovers were dropped on purpose, so leave them dropped.
	if (g_nativeItems == 0 || get_pcvar_num(pc_hl_mixed))
		for (new i = 0; i < g_numPend; i++) hlitems_spawn(g_pendMap[i], g_pendO[i], g_pendA[i]);
	else
		dbg("%s has %d native items: skipping %d HL leftovers", map, g_nativeItems, g_numPend);
	if (g_hlConverted) log_amx("[restorations] %s: converted %d Half-Life items to DMC items", map, g_hlConverted);
}

hlitems_collect(const cls[], const Float:origin[3], const Float:angles[3])
{
	if (!(equal(cls, "weapon_", 7) || equal(cls, "item_", 5) || equal(cls, "ammo_", 5)))
		return;
	if (class_exists(cls)) { g_nativeItems++; return; }
	for (new i = 0; i < g_numMap; i++)
	{
		if (!equali(cls, g_mapFrom[i])) continue;
		if (g_mapTo[i][0] == '-' || g_numPend >= MAX_HLPEND) return;
		g_pendMap[g_numPend] = i;
		for (new k = 0; k < 3; k++) { g_pendO[g_numPend][k] = origin[k]; g_pendA[g_numPend][k] = angles[k]; }
		g_numPend++;
		return;
	}
}

hlitems_spawn(m, const Float:origin[3], const Float:angles[3])
{
	new ent = engfunc(EngFunc_CreateNamedEntity, engfunc(EngFunc_AllocString, g_mapTo[m]));
	if (!pev_valid(ent)) return;
	set_pev(ent, pev_angles, angles);
	set_pev(ent, pev_spawnflags, (g_mapFlags[m] >= 0) ? g_mapFlags[m] : 0);
	engfunc(EngFunc_SetOrigin, ent, origin);
	dllfunc(DLLFunc_Spawn, ent);
	g_hlConverted++;
	dbg("hlitem %s -> %s at %.0f %.0f %.0f", g_mapFrom[m], g_mapTo[m], origin[0], origin[1], origin[2]);
}

// a class exists if the engine could create it (probe once per name)
bool:class_exists(const cls[])
{
	static Trie:cache;
	if (!cache) cache = TrieCreate();
	new r;
	if (TrieGetCell(cache, cls, r)) return r != 0;
	new ent = engfunc(EngFunc_CreateNamedEntity, engfunc(EngFunc_AllocString, cls));
	r = pev_valid(ent) ? 1 : 0;
	if (r) engfunc(EngFunc_RemoveEntity, ent);
	TrieSetCell(cache, cls, r);
	return r != 0;
}

parse_vec(const s[], Float:v[3])
{
	new a[16], b[16], c[16];
	parse(s, a, charsmax(a), b, charsmax(b), c, charsmax(c));
	v[0] = str_to_float(a); v[1] = str_to_float(b); v[2] = str_to_float(c);
}

public cmd_push(id, level, cid)
{
	if (!cmd_access(id, level, cid, 5) || !get_pcvar_num(pc_debug)) return PLUGIN_HANDLED;
	new a[32]; read_argv(1, a, charsmax(a));
	new t = cmd_target(id, a, CMDTARGET_ALLOW_SELF);
	if (!t) return PLUGIN_HANDLED;
	new Float:v[3];
	for (new i = 0; i < 3; i++) { read_argv(i + 2, a, charsmax(a)); v[i] = str_to_float(a); }
	set_pev(t, pev_velocity, v);
	g_simButtons[t] = IN_JUMP_ | IN_DUCK_;
	g_simUntil[t] = get_gametime() + 0.1;
	return PLUGIN_HANDLED;
}

public cmd_givelj(id, level, cid)
{
	if (!cmd_access(id, level, cid, 2) || !get_pcvar_num(pc_debug)) return PLUGIN_HANDLED;
	new a[32]; read_argv(1, a, charsmax(a));
	new t = cmd_target(id, a, CMDTARGET_ALLOW_SELF);
	if (t) g_hasLJ[t] = true;
	return PLUGIN_HANDLED;
}

public cmd_testlj(id, level, cid)
{
	if (!cmd_access(id, level, cid, 2) || !get_pcvar_num(pc_debug)) return PLUGIN_HANDLED;
	new a[32]; read_argv(1, a, charsmax(a));
	new t = cmd_target(id, a, CMDTARGET_ALLOW_SELF);
	if (!t) return PLUGIN_HANDLED;
	// what the game's PM_Jump would leave behind: airborne, vz = 268.3 (HL jump)
	new Float:v[3] = { 150.0, 0.0, 268.3 };
	set_pev(t, pev_velocity, v);
	set_pev(t, pev_flags, pev(t, pev_flags) & ~FL_ONGROUND_);
	g_hasLJ[t] = true;
	g_ljPending[t] = true;
	g_ljUntil[t] = get_gametime() + 0.5;
	g_simButtons[t] = IN_DUCK_;
	g_simUntil[t] = get_gametime() + 0.5;
	new Float:ang[3]; pev(t, pev_v_angle, ang);
	console_print(id, "[restorations] testlj #%d armed; v_angle pitch %.1f yaw %.1f", t, ang[0], ang[1]);
	return PLUGIN_HANDLED;
}

// Find brush entities whose faces carry the ladder texture (HL maps converted
// to DMC keep the ladder as a func_wall but lose the func_ladder volume).
discover_texture_ladders()
{
	g_numTexLad = 0;
	new match[32];
	get_pcvar_string(pc_lad_match, match, charsmax(match));
	new maxents = global_get(glb_maxEntities);
	static const Float:DIRS[4][3] = { {1.0,0.0,0.0}, {-1.0,0.0,0.0}, {0.0,1.0,0.0}, {0.0,-1.0,0.0} };
	for (new e = g_iMaxPlayers + 1; e < maxents && g_numTexLad < sizeof g_texLadEnt; e++)
	{
		if (!pev_valid(e)) continue;
		new model[8]; pev(e, pev_model, model, charsmax(model));
		if (model[0] != '*') continue;
		new Float:mn[3], Float:mx[3], Float:c[3];
		pev(e, pev_absmin, mn); pev(e, pev_absmax, mx);
		for (new i = 0; i < 3; i++) c[i] = (mn[i] + mx[i]) * 0.5;
		// the climbable face is the broadest ladder-textured face with open
		// space in front of it (the thin sides and the wall side don't count)
		new best = -1, Float:bestArea = 0.0;
		for (new d = 0; d < 4; d++)
		{
			new Float:st[3];
			for (new i = 0; i < 3; i++) st[i] = c[i] + DIRS[d][i] * ((mx[i] - mn[i]) * 0.5 + 8.0);
			if (engfunc(EngFunc_PointContents, st) == CONTENTS_SOLID_) continue;
			new tex[32];
			engfunc(EngFunc_TraceTexture, e, st, c, tex, charsmax(tex));
			if (containi(tex, match) == -1) continue;
			new Float:area = (d < 2) ? (mx[1] - mn[1]) * (mx[2] - mn[2]) : (mx[0] - mn[0]) * (mx[2] - mn[2]);
			if (area > bestArea) { bestArea = area; best = d; }
		}
		if (best >= 0)
		{
			g_texLadEnt[g_numTexLad] = e;
			for (new i = 0; i < 3; i++) g_texLadN[g_numTexLad][i] = DIRS[best][i];
			g_numTexLad++;
		}
	}
	dbg("found %d ladder-textured brush entities", g_numTexLad);
}

// Half-Life's PM_Ladder treats the player as on a ladder when the player hull
// overlaps the ladder volume. Emulate a volume 8 units deep in front of each
// ladder-textured face (crossfire's func_ladder volumes are 8 deep).
bool:find_ladder_volume(id, Float:normal[3])
{
	new Float:pmin[3], Float:pmax[3];
	pev(id, pev_absmin, pmin);
	pev(id, pev_absmax, pmax);
	for (new k = 0; k < g_numTexLad; k++)
	{
		new e = g_texLadEnt[k];
		if (!pev_valid(e)) continue;
		new Float:lmin[3], Float:lmax[3];
		pev(e, pev_absmin, lmin); pev(e, pev_absmax, lmax);
		for (new i = 0; i < 2; i++)
		{
			if (g_texLadN[k][i] > 0.5)  lmax[i] += 8.0;
			if (g_texLadN[k][i] < -0.5) lmin[i] -= 8.0;
		}
		if (pmin[0] > lmax[0] || pmax[0] < lmin[0] ||
		    pmin[1] > lmax[1] || pmax[1] < lmin[1] ||
		    pmin[2] > lmax[2] || pmax[2] < lmin[2])
			continue;
		for (new i = 0; i < 3; i++) normal[i] = g_texLadN[k][i];
		return true;
	}
	return false;
}

// ======================================================================
//  Autohop
// ======================================================================
// PM_Jump refuses to jump while pmove->oldbuttons has IN_JUMP ("don't pogo
// stick"). The engine copies pev->oldbuttons into pmove after PlayerPreThink,
// so clearing the bit here, while jump is held on the ground, lets the game's
// own PM_Jump fire on the first ground frame - before PM_Friction - with the
// game's own jump height and sound.
autohop_pre(id, buttons)
{
	g_ahArmed[id] = false;
	g_ahTrim[id] = false;
	new flags = pev(id, pev_flags);
	g_ahWasGround[id] = (flags & FL_ONGROUND_) != 0;
	if (!(buttons & IN_JUMP_) || !(flags & FL_ONGROUND_)) return;
	if (pev(id, pev_waterlevel) >= 2 || pev(id, pev_movetype) != MOVETYPE_WALK_) return;
	if (g_on[F_JUMP]) return;                    // emulated-jump games handle their own

	new ob = pev(id, pev_oldbuttons);
	if (ob & IN_JUMP_)
	{
		set_pev(id, pev_oldbuttons, ob & ~IN_JUMP_);
		g_ahArmed[id] = true;                    // an automatic (held) jump
	}

	// No bunny-hop speed cap (default while autohop is on).
	// PM_PreventMegaBunnyJumping doesn't scale by a ratio, it *sets* any speed
	// above 1.7 x maxspeed to 0.65 x that limit, so it can't be pre-compensated.
	// Instead keep the game from triggering it: trim the horizontal speed to
	// just under the limit for this one pmove frame and add the trimmed part
	// back in PostThink (anything pmove changed that frame is kept).
	if (get_pcvar_num(pc_ah_cap) <= 0)
	{
		new Float:ms = Float:pev_float(id, pev_maxspeed);
		new Float:sv = get_cvar_float("sv_maxspeed");
		if (sv > 0.0 && (ms <= 0.0 || sv < ms)) ms = sv;
		new Float:vel[3]; pev(id, pev_velocity, vel);
		new Float:lim = BUNNYJUMP_FACTOR * ms * 0.98;
		new Float:spd = vlen3(vel);
		if (ms > 0.0 && spd > lim)
		{
			new Float:h = floatsqroot(vel[0]*vel[0] + vel[1]*vel[1]);
			new Float:hz2 = lim*lim - vel[2]*vel[2];
			new Float:hz = (hz2 > 0.0) ? floatsqroot(hz2) : 0.0;
			if (h > 0.0 && hz < h)
			{
				new Float:k = hz / h;
				g_ahTrimDelta[id][0] = vel[0] - vel[0] * k;
				g_ahTrimDelta[id][1] = vel[1] - vel[1] * k;
				vel[0] *= k; vel[1] *= k;
				set_pev(id, pev_velocity, vel);
				g_ahTrim[id] = true;
			}
		}
	}
}

ahop_restore(id)
{
	if (!g_ahTrim[id]) return;
	g_ahTrim[id] = false;
	new Float:vel[3]; pev(id, pev_velocity, vel);
	vel[0] += g_ahTrimDelta[id][0];
	vel[1] += g_ahTrimDelta[id][1];
	set_pev(id, pev_velocity, vel);
}

// The engine never sends a player their own server-side movement sounds
// (the client is expected to play its predicted ones), and the client can't
// predict an auto-jump, so give the hopper their jump sound locally.
autohop_post(id)
{
	if (!g_ahArmed[id]) return;
	g_ahArmed[id] = false;
	if (!g_ahWasGround[id] || (pev(id, pev_flags) & FL_ONGROUND_)) return;
	new Float:v[3]; pev(id, pev_velocity, v);
	if (v[2] < 150.0) return;
	dbg("autohop #%d vz=%.1f speed=%.1f", id, v[2], floatsqroot(v[0]*v[0] + v[1]*v[1]));
	if (!get_pcvar_num(pc_ah_sound) || is_user_bot(id)) return;
	new snd[48];
	if (g_iGame == GAME_HL) surface_step_name(id, snd, charsmax(snd));
	else copy(snd, charsmax(snd), "player/plyrjmp8.wav");
	client_cmd(id, "spk ^"%s^"", snd);
}

surface_step_name(id, out[], len)
{
	new step = 0;
	if (!g_tMaterials) load_materials();
	new Float:st[3], Float:e[3], tex[32];
	pev(id, pev_origin, st);
	e = st; e[2] -= 64.0;
	engfunc(EngFunc_TraceTexture, 0, st, e, tex, charsmax(tex));
	new pos = 0;
	if ((tex[0] == '-' || tex[0] == '+') && strlen(tex) > 2) pos = 2;
	if (tex[pos] == '{' || tex[pos] == '!' || tex[pos] == '~' || tex[pos] == ' ') pos++;
	new name[16]; copy(name, 12, tex[pos]); strtoupper(name);
	new c;
	if (TrieGetCell(g_tMaterials, name, c))
	{
		switch (c) { case 'M': step = 1; case 'D': step = 2; case 'V': step = 3; case 'G': step = 4; case 'T': step = 5; case 'S': step = 6; }
	}
	copy(out, len, STEP_SND[step][random_num(0, 3)]);
}

// ======================================================================
//  Spectate
// ======================================================================
// DMC keeps Half-Life's observer (StartObserver, modes, follownext, the
// spectator HUD) but its "spectate" command only works for HLTV proxies
// (FL_PROXY). The plugin flags the caller as a proxy for that one command
// and lets DMC's own code run. Ricochet's arena code manages observers itself
// but its Observer_HandleButtons is stubbed out, so HL's buttons are mapped
// onto Ricochet's own ob_next / ob_prev / ob_mode commands.

#define FL_PROXY_   (1<<20)
#define OBS_ROAMING_ 3

new bool:g_specProxy[33];
new g_specWant[33];
new Float:g_specNextInput[33];

new bool:g_inSpecCmd;

public cmd_spectate(id)
{
	if (!g_on[F_SPEC] || !is_client(id) || g_inSpecCmd) return PLUGIN_CONTINUE;
	new arg[32];
	read_argv(1, arg, charsmax(arg));
	return spec_do(id, arg);
}

spec_do(id, const arg[])
{
	new target = 0;
	if (arg[0])
	{
		target = cmd_target(id, arg, CMDTARGET_ALLOW_SELF);
		if (!target || target == id) return PLUGIN_HANDLED;   // cmd_target already explained why
	}

	if (pev(id, pev_iuser1) != 0)
	{
		if (target) { spec_follow(id, target); return PLUGIN_HANDLED; }
		if (g_iGame == GAME_DMC)
		{
			// leave spectator mode: DMC's Spawn() doesn't reset the observer fields
			set_pev(id, pev_iuser1, 0);
			set_pev(id, pev_iuser2, 0);
			dllfunc(DLLFunc_Spawn, id);
			return PLUGIN_HANDLED;
		}
		// Ricochet: the arena brings you back for your next round
	}

	if (g_iGame == GAME_DMC)
	{
		set_pev(id, pev_flags, pev(id, pev_flags) | FL_PROXY_);
		g_specProxy[id] = true;
	}
	g_specWant[id] = target;
	g_inSpecCmd = true;
	engclient_cmd(id, "spectate");       // the game's own handler
	g_inSpecCmd = false;
	spec_after(id);
	return PLUGIN_HANDLED;
}

spec_after(id)
{
	new bool:wasProxy = g_specProxy[id];
	if (wasProxy)
	{
		set_pev(id, pev_flags, pev(id, pev_flags) & ~FL_PROXY_);
		g_specProxy[id] = false;
	}
	if (pev(id, pev_iuser1) == 0) { g_specWant[id] = 0; return; }   // the game refused
	if (wasProxy && get_pcvar_num(pc_spec_announce))
	{
		new name[32]; get_user_name(id, name, charsmax(name));
		client_print(0, print_notify, "%s switched to spectator mode", name[0] ? name : "unconnected");
	}
	if (g_specWant[id]) spec_follow(id, g_specWant[id]);
	g_specWant[id] = 0;
}

// step the game's own target cycling until it lands on the wanted player
spec_follow(id, target)
{
	if (g_iGame == GAME_RICO && pev(id, pev_iuser1) == OBS_ROAMING_)
		engclient_cmd(id, "ob_mode");                 // roaming has no target
	for (new i = 0; i <= g_iMaxPlayers && pev(id, pev_iuser2) != target; i++)
		engclient_cmd(id, g_iGame == GAME_RICO ? "ob_next" : "follownext");
	if (pev(id, pev_iuser2) != target)
		client_print(id, print_console, "[spectate] That player can't be watched right now.");
}

// the previous valid target before the current one (same rules as the games)
spec_prev_target(id)
{
	new cur = pev(id, pev_iuser2);
	if (cur < 1) cur = id;
	for (new k = 1; k < g_iMaxPlayers; k++)
	{
		new c = cur - k;
		while (c < 1) c += g_iMaxPlayers;
		if (c == id || !is_client(c) || pev(c, pev_iuser1) != 0 || (pev(c, pev_effects) & 128)) continue;
		return c;
	}
	return 0;
}

spec_buttons(id, buttons)
{
	new pressed = buttons & ~g_lastButtons[id];
	if (!pressed) return;
	new Float:now = get_gametime();
	if (now < g_specNextInput[id]) return;

	if (g_iGame == GAME_RICO)
	{
		// Half-Life: jump = mode, attack = next, attack2 = previous
		if (pressed & IN_JUMP_)        { engclient_cmd(id, "ob_mode"); g_specNextInput[id] = now + 0.2; }
		else if (pressed & IN_ATTACK_)
		{
			engclient_cmd(id, pev(id, pev_iuser1) == OBS_ROAMING_ ? "ob_mode" : "ob_next");
			g_specNextInput[id] = now + 0.2;
		}
		else if (pressed & IN_ATTACK2_)
		{
			if (pev(id, pev_iuser1) == OBS_ROAMING_) engclient_cmd(id, "ob_mode");
			engclient_cmd(id, "ob_prev");
			g_specNextInput[id] = now + 0.2;
		}
	}
	else if (g_iGame == GAME_DMC)
	{
		// DMC handles jump/attack itself; add HL's attack2 = previous player
		if (pressed & IN_ATTACK2_)
		{
			new t = spec_prev_target(id);
			if (t) spec_follow(id, t);
			g_specNextInput[id] = now + 0.2;
		}
	}
}

public cmd_clcmd(id, level, cid)
{
	if (!cmd_access(id, level, cid, 3) || !get_pcvar_num(pc_debug)) return PLUGIN_HANDLED;
	new a[32], c[32], x[32];
	read_argv(1, a, charsmax(a)); read_argv(2, c, charsmax(c)); read_argv(3, x, charsmax(x));
	new t = cmd_target(id, a, CMDTARGET_ALLOW_SELF);
	if (!t) return PLUGIN_HANDLED;
	if (equali(c, "spectate") || equali(c, "spec")) spec_do(t, x);
	else if (x[0]) engclient_cmd(t, c, x); else engclient_cmd(t, c);
	console_print(id, "[restorations] #%d ran %s %s -> iuser1=%d iuser2=%d solid=%d effects=%d deadflag=%d", t, c, x, pev(t, pev_iuser1), pev(t, pev_iuser2), pev(t, pev_solid), pev(t, pev_effects), pev(t, pev_deadflag));
	return PLUGIN_HANDLED;
}

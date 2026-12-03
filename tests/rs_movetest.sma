// Test-only helper (not shipped in plugins/): a fake client driven through
// RunPlayerMove, so the game's own pmove sees exactly the buttons we give it.
//   rs_mt_spawn               create the test client
//   rs_mt_run <buttons> <fwd> <seconds> [yaw]   e.g. 2 400 4 = hold jump + forward
#include <amxmodx>
#include <fakemeta>

new g_bot;
new g_btn, Float:g_fwd, Float:g_until, Float:g_yaw;
new g_jumps, bool:g_wasGround;
new Float:g_lastLog;

public plugin_init()
{
	register_plugin("rs movetest", "1", "test");
	register_srvcmd("rs_mt_spawn", "cmd_spawn");
	register_srvcmd("rs_mt_run", "cmd_run");
	register_srvcmd("rs_mt_tp", "cmd_tp");
	register_srvcmd("rs_mt_push", "cmd_push");
	register_forward(FM_StartFrame, "fw_StartFrame");
}

public cmd_spawn()
{
	g_bot = engfunc(EngFunc_CreateFakeClient, "MoveTest");
	if (!g_bot) { server_print("[mt] no slot"); return PLUGIN_HANDLED; }
	new ip[] = "127.0.0.1", rej[128];
	dllfunc(DLLFunc_ClientConnect, g_bot, "MoveTest", ip, rej);
	dllfunc(DLLFunc_ClientPutInServer, g_bot);
	set_pev(g_bot, pev_flags, pev(g_bot, pev_flags) | FL_FAKECLIENT);
	dllfunc(DLLFunc_Spawn, g_bot);
	server_print("[mt] bot %d", g_bot);
	return PLUGIN_HANDLED;
}

public cmd_run()
{
	new a[16];
	read_argv(1, a, charsmax(a)); g_btn = str_to_num(a);
	read_argv(2, a, charsmax(a)); g_fwd = str_to_float(a);
	read_argv(3, a, charsmax(a)); g_until = get_gametime() + str_to_float(a);
	read_argv(4, a, charsmax(a)); g_yaw = str_to_float(a);
	g_jumps = 0;
	server_print("[mt] run buttons=%d fwd=%.0f", g_btn, g_fwd);
	return PLUGIN_HANDLED;
}

public fw_StartFrame()
{
	if (!g_bot || !pev_valid(g_bot)) return;
	new Float:ang[3]; ang[1] = g_yaw;
	new Float:now = get_gametime();
	new btn = (now < g_until) ? g_btn : 0;
	new Float:fwd = (now < g_until) ? g_fwd : 0.0;
	new Float:ft; global_get(glb_frametime, ft); new msec = floatround(ft * 1000.0);
	if (msec < 1) msec = 1; if (msec > 100) msec = 100;
	set_pev(g_bot, pev_v_angle, ang); if (Float:pev_f(g_bot) <= 0.0) set_pev(g_bot, pev_maxspeed, get_cvar_float("sv_maxspeed"));
	engfunc(EngFunc_RunPlayerMove, g_bot, ang, fwd, 0.0, 0.0, btn, 0, msec);

	new bool:g = (pev(g_bot, pev_flags) & FL_ONGROUND) != 0;
	new Float:v[3]; pev(g_bot, pev_velocity, v);
	if (g_wasGround && !g && v[2] > 150.0 && now < g_until)
	{
		g_jumps++;
		server_print("[mt] jump %d vz=%.1f hspeed=%.1f", g_jumps, v[2], floatsqroot(v[0]*v[0] + v[1]*v[1]));
	}
	g_wasGround = g;
	if (now < g_until && now - g_lastLog > 0.5)
	{
		g_lastLog = now;
		new Float:o[3], Float:vo[3]; pev(g_bot, pev_origin, o); pev(g_bot, pev_view_ofs, vo);
		server_print("[mt] t x=%.1f y=%.1f z=%.1f ground=%d hspeed=%.1f view=%.1f flags=%d movetype=%d", o[0], o[1], o[2], g, floatsqroot(v[0]*v[0] + v[1]*v[1]), vo[2], pev(g_bot, pev_flags), pev(g_bot, pev_movetype));
	}
}

Float:pev_f(e) { new Float:f; pev(e, pev_maxspeed, f); return f; }

public cmd_tp()
{
	new a[16], Float:o[3];
	for (new i = 0; i < 3; i++) { read_argv(i + 1, a, charsmax(a)); o[i] = str_to_float(a); }
	engfunc(EngFunc_SetOrigin, g_bot, o);
	new Float:z[3]; set_pev(g_bot, pev_velocity, z);
	server_print("[mt] tp %.0f %.0f %.0f", o[0], o[1], o[2]);
	return PLUGIN_HANDLED;
}

public cmd_push()
{
	new a[16], Float:v[3];
	for (new i = 0; i < 3; i++) { read_argv(i + 1, a, charsmax(a)); v[i] = str_to_float(a); }
	set_pev(g_bot, pev_velocity, v);
	return PLUGIN_HANDLED;
}

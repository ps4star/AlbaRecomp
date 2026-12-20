// AlbaRecomp: the AlbaRecomp launcher (renamed by tools/launcher_rename.sh + tools/launcher_alba.diff) for FINAL FANTASY XIII-2. What is FF13's own
// is hidden here (ALBA): the Cross-Compile tab; on Features & Mods FF13's rows (HD Project, button icons, save folders)
// -- XIII-2's tab has the FF XIII-2 HD mod (hd2.odin), the 4K GUI mod (HD Fonts and GUI, Nexus Mods 40,
// imported from its ZIP: hd.odin; the runtime swaps textures by content, hle_d3d9.c hdt_*), the Language section (its
// own voice and text languages: features.odin) and the Boosters (XIII-2's own keys: ALBA_BOOST_KEYS, overrides/Final
// Fantasy XIII-2/ovr_alba_boost.c); HDR and the temporal anti-aliasing (not tried on XIII-2 yet), the minimap shape,
// effects resolution and the Memory choice (Steam Integration is shown since v3: XIII-2's sgw.dll is the same design as
// FF13's). Since 12-01: Convert / Discard Movies (movies.odin: XIII-2's cutscenes are Bink 2 in archives, alba_data/movie
// and a few in alba_data/zone) and the volume sliders (XIII-2's sound engine's categories: ovr_alba.c alba_bus_volumes). The .cfg (alba_cfg_lines)
// carries only what XIII-2 uses. The 4K GUI mod's shader fixes are not imported: AlbaRecomp has its own, always on
// (hle_d3d9.c shader_fix, tools/shader_fixes). 2026-11-29. Since 11-30: every aspect ratio (overrides/Final Fantasy XIII-2/
// ovr_alba_wide.c), FPS over 60 (ovr_alba.c alba_rate), the Cutscenes section (movie colors), the XIII-2 HD mod.
package launcher

import "core:fmt"
import "core:strings"

ALBA :: true

// XIII-2's game arguments: as FF13's (its exe reads the same -Width= / -Height= / -Shadow= / -MSAA=), and never its
// exclusive fullscreen (the port's window: F11 fullscreen)
ALBA_GAME_ARGS :: " -FullScreenMode=Disable"

// the Boosters' keys in XIII-2 (ovr_alba_boost.c), shown under the switch while it is on
ALBA_BOOST_KEYS := [5][2]string {
	{"F1", "Game speed: 1x to 8x in steps of 0.25x (F1 opens the menu, F1 again picks the slider, Left / Right change it)"},
	{"F2", "Invincible party on / off: your party takes no damage"},
	{"F3", "Max gil on / off: 999,999,999 gil; your own gil comes back when off"},
	{"F4", "One-hit kills on / off"},
	{"F8", "Max CP on / off: 999,999 CP; your own CP (still earned) comes back when off"},
}

boost_key_list :: proc() -> [][2]string {
	when ALBA {return ALBA_BOOST_KEYS[:]} else {return FF13_BOOST_KEYS[:]}
}
// the Booster hotkeys (Input Map, inputmap.odin): XIII-2's, and FF13's
ALBA_HOT_ROWS := [7]Hot_Row {
	{10, "Speedhack Button"},
	{0, "Game Speed Up"},
	{1, "Game Speed Down"},
	{4, "Invincible Party"},
	{5, "Max Gil"},
	{6, "One-Hit Kills"},
	{7, "Max CP"},
}
FF13_HOT_ROWS := [9]Hot_Row {
	{10, "Speedhack Button"},
	{0, "Game Speed Up"},
	{1, "Game Speed Down"},
	{4, "Max Stats"},
	{5, "Max Gil"},
	{6, "One-Hit Kills"},
	{7, "Max CP"},
	{8, "CP Multiplier"},
	{9, "Item Drops"},
}
hot_rows :: proc() -> []Hot_Row {
	when ALBA {return ALBA_HOT_ROWS[:]} else {return FF13_HOT_ROWS[:]}
}
// a booster_key_list row's hotkey (HOT_IDS index; -1 none): row 0 the speed (the F1 menu), then b1, b2, ...
boost_row_hot :: proc(i: int) -> int {return i == 0 ? -1 : 3 + i}

alba_cfg_lines :: proc(b: ^strings.Builder, s: Settings, spec: Build_Spec) {
	fmt.sbprintf(b, "XRC_GAME_ARGS=%s\n", game_args(s))
	{rr := RESOLUTIONS; r := rr[clamp(s.resolution, 0, len(rr) - 1)]; fmt.sbprintf(b, "XRC_RESOLUTION=%dx%d\n", r.w, r.h)} // (the same again, alone: RecompLauncher's game page sets it -- the runtime takes it over the -Width= / -Height= above, hle_kernel32.c)
	fmt.sbprintf(b, "XRC_LANGUAGE=%s\n", tl_language(s, subtitle_for_game(s.subs))) // (Features & Mods > Language: the text -- or the Translation's, translation.odin; the voices are -VoiceJPMode in XRC_GAME_ARGS)
	fmt.sbprintf(b, "XRC_VOICE=%s\n", s.voice_jp ? "japanese" : "english") // (the same as XRC_GAME_ARGS's -VoiceJPMode, alone: RecompLauncher's game page sets it -- hle_kernel32.c)
	// Options > Audio & Controls: Music / Sound Effects / Voices, percent (the sound engine's category volumes: ovr_alba.c)
	if s.vol_music != 100 {fmt.sbprintf(b, "XRC_VOL_MUSIC=%d\n", s.vol_music)}
	if s.vol_sfx != 100 {fmt.sbprintf(b, "XRC_VOL_SFX=%d\n", s.vol_sfx)}
	if s.vol_voice != 100 {fmt.sbprintf(b, "XRC_VOL_VOICE=%d\n", s.vol_voice)}
	// Cutscene Files: Bink2 (the game's own cutscenes through its translated bink2w32.dll) or MP4 (Convert Movies'; one without
	// its MP4 still plays from Bink2: hle_bink.c)
	switch movie_files() {
	case .Bink: fmt.sbprintf(b, "XRC_MOVIES=bink\n")
	case .MP4: fmt.sbprintf(b, spec.cross != nil && spec.cross.windows ? "XRC_MOVIES=bink\n" : "XRC_MOVIES=mp4\n") // (Windows on ARM: no MP4 player -- cross.odin)
	case .None:
	}
	// Features & Mods > Cutscenes: Cutscene Colors (Original: the retail limited-range look) and the picture, percent
	if s.movie_colors_orig {fmt.sbprintf(b, "XRC_MOVIE_COLORS=original\n")}
	if s.movie_brightness != 100 {fmt.sbprintf(b, "XRC_MOVIE_BRIGHTNESS=%d\n", s.movie_brightness)}
	if s.movie_contrast != 100 {fmt.sbprintf(b, "XRC_MOVIE_CONTRAST=%d\n", s.movie_contrast)}
	if s.movie_saturation != 100 {fmt.sbprintf(b, "XRC_MOVIE_SATURATION=%d\n", s.movie_saturation)}
	// Options > Graphics: the game's own picture, percent (vk_d3d9.c pic_adjust -- the cutscenes keep theirs, above)
	if s.game_brightness != 100 {fmt.sbprintf(b, "XRC_GAME_BRIGHTNESS=%d\n", s.game_brightness)}
	if s.game_contrast != 100 {fmt.sbprintf(b, "XRC_GAME_CONTRAST=%d\n", s.game_contrast)}
	if s.game_saturation != 100 {fmt.sbprintf(b, "XRC_GAME_SATURATION=%d\n", s.game_saturation)}
	if s.shadow_res == 0 {fmt.sbprintf(b, "XRC_NO_SHADOWS=1\n")}
	if s.stretch {fmt.sbprintf(b, "XRC_STRETCH=1\n")}
	if s.aniso {fmt.sbprintf(b, "XRC_VK_ANISO=16\n")}
	if s.fx_full {fmt.sbprintf(b, "XRC_VK_HALF_FX=0\n")} else if s.fx_quarter {fmt.sbprintf(b, "XRC_VK_HALF_FX=2\n")} // (Effects Resolution: Full -- vk_d3d9.c; 12-09: was never written here, an F1 "FULL" lost at the next launch)
	if s.hud_adjusted {fmt.sbprintf(b, "XRC_UW_HUD=1\n")} // (HUD Layout: Adjusted -- ovr_alba_wide.c; 12-09: as Effects Resolution, was never written)
	fmt.sbprintf(b, "%s", internal_res_cfg(s)) // (Display > Internal Resolution, with DLSS / FSR: the game drawn at that height, upscaled -- hle_kernel32.c)
	if s.fov != 100 {fmt.sbprintf(b, "XRC_FOV=%d\n", s.fov)} // (Display > Field of View: ovr_alba_wide.c alba_uw_proj, live)
	if s.fullscreen {fmt.sbprintf(b, "XRC_FULLSCREEN=1\n")}
	if s.display == 5 {fmt.sbprintf(b, "XRC_DISPLAY=last\n")} else if s.display > 0 {fmt.sbprintf(b, "XRC_DISPLAY=%d\n", s.display)} // (Options > Display > Display)
	if s.mouse_confine {fmt.sbprintf(b, "XRC_MOUSE_CONFINE=1\n")}
	if s.hdr {fmt.sbprintf(b, "XRC_HDR=1\nXRC_HDR_PEAK=%d\nXRC_HDR_PAPER=%d\n", s.hdr_peak, s.hdr_paper)} // (Options > Display > HDR: vk_hdr.h -- 12-07: was never written, an F1 "HDR: On" lost at the next launch)
	// Options > Steam Integration (as FF13's: achievements through the install's sgw.dll -- 31 --, the overlay, Steam Cloud
	// saves ff13_2-NN.dat kept in step with the save folder, Discord/Steam "playing": host_steam.c, host_discord.c)
	if s.steam_off {fmt.sbprintf(b, "XRC_NO_STEAM=1\n")}
	android := spec.cross != nil && spec.cross.android
	if s.tools && s.profiler && !android {fmt.sbprintf(b, "XRC_PROF=1\n")}
	// Anti-alias Method (as FF13's, build_game.odin: TAA, FSR 3.1 / 4, DLSS -- vk_taa.h; never on Android)
	if s.aa_dlss && DLSS_PLATFORM && spec.cross == nil {fmt.sbprintf(b, "XRC_DLSS=1\nXRC_TAA=1\n%s", dlss_preset_cfg(s))} else if s.aa_fsr4 && FSR4_PLATFORM && spec.cross == nil && fsr4_have() {fmt.sbprintf(b, "XRC_FSR=4\nXRC_FSR4_DLL=%s\nXRC_FSR_DLL=%s\n", fsr4_loader(), data_path("tools", "amd_fidelityfx_vk.dll"))} else if s.aa_fsr && ODIN_OS == .Windows && spec.cross == nil {fmt.sbprintf(b, "XRC_FSR=1\nXRC_FSR_DLL=%s\n", data_path("tools", "amd_fidelityfx_vk.dll"))} else if s.aa_fsr && fsr_so_build(spec) {fmt.sbprintf(b, "XRC_FSR=1\n")} else if s.aa_taa && !android {fmt.sbprintf(b, "XRC_TAA=1\n")} else if s.aa_fxaa && s.aa_quality > 1 {fmt.sbprintf(b, "XRC_FXAA=%d\n", s.aa_quality)}
	// (Android: the Options tab's own count, not this computer's;
	// the runtime there runs one builder per background core anyway, as FF13's does)
	fmt.sbprintf(b, "XRC_VK_PIPE_THREADS=%d\n", android ? s.pipe_threads : pipe_threads())
	// Features & Mods: the 4K GUI textures (this computer's folder: not for a cross-compiled game) and the Boosters
	if spec.cross == nil {hd_cfg_line(b)} // (the FF XIII-2 HD mod's archives and/or the 4K GUI textures: one folder, one switch)
	mp_cfg_line(b, spec) // (Features & Mods > Console DLC: megapatch.odin -- this computer's folder, a Linux ARM64 build's own)
	if spec.cross == nil {bb_cfg_line(b)} // (Features & Mods > Better Button Icons: buttons.odin -- this computer's folder)
	force_buttons_cfg_line(b) // (Force Console Buttons: every build's)
	if s.boost {fmt.sbprintf(b, "XRC_BOOST=1\n")}
	when KAIZO_DEV {if kz_active() {fmt.sbprintf(b, "XRC_KAIZO_MODE=1\n")}} // (Kaizo, dev launchers: the boosters' gating -- kaizo.odin)
	// Options > FPS over 60 (and Uncapped: the display's rate): a 60 build, the rate here -- ovr_alba.c alba_rate; every screen at it
	if s.fps == FPS_VSYNC {fmt.sbprintf(b, "XRC_FPS=vsync\n")} else if s.fps > 60 || s.fps == 30 {fmt.sbprintf(b, "XRC_FPS=%d\n", s.fps)} // (30: ovr_alba.c m_pacer_tick takes XRC_FPS over the built-in 60 -- build_game.odin's XRC_FRAME_LIMIT=30 line is not reached under ALBA)
	// Options (read by the game as it starts, or live through the F1 menu; until 2026-11-30 XIII-2 never had these written --
	// cfg_game_lines' are XIII's): Audio, Gamepad Scanning, Mouse Sensitivity, Vibration (ovr_alba_boost.c
	// alba_m_damage -> hle_dinput.c xrc_vibrate), Cutscene Blur and Depth of Field (hle_d3d9.c dof_bind_for)
	if !s.audio {fmt.sbprintf(b, "XRC_NO_AUDIO=1\n")}
	if s.pad_once {fmt.sbprintf(b, "XRC_PAD_ONCE=1\n")}
	if s.mouse_sens != 100 {fmt.sbprintf(b, "XRC_MOUSE_SENS=%d\n", s.mouse_sens)}
	if !s.vibration {fmt.sbprintf(b, "XRC_VIBRATION=0\n")}
	if !s.cutscene_blur {fmt.sbprintf(b, "XRC_CUTSCENE_BLUR=0\n")}
	if s.skip_recap {fmt.sbprintf(b, "XRC_SKIP_RECAP=1\n")} // (Skip Recaps: "The story so far..." after a load -- hle_bink.c recap_skip, ovr_alba.c m_cut_cmd)
	if !s.dof {fmt.sbprintf(b, "XRC_DOF=0\n")} // (Depth of Field: Off -- hle_d3d9.c dof_bind_for)
	input_map_cfg_lines(b, s) // (Input Map: XRC_PAD_MAP / XRC_KEY_MAP -- inputmap.odin)
}

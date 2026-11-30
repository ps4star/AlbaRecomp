// AlbaRecomp: the AlbaRecomp launcher (renamed by tools/launcher_rename.sh + tools/launcher_alba.diff) for FINAL FANTASY XIII-2. What is FF13's own
// is hidden here (ALBA): the Cross-Compile tab; on Features & Mods FF13's rows (HD Project, button icons, Japanese voices,
// subtitle languages, save folders) -- XIII-2's tab has the FF XIII-2 HD mod (hd2.odin), the 4K GUI mod (HD Fonts and GUI, Nexus Mods 40,
// imported from its ZIP: hd.odin; the runtime swaps textures by content, hle_d3d9.c hdt_*) and the Boosters (XIII-2's own
// keys: ALBA_BOOST_KEYS, overrides/Final Fantasy XIII-2/ovr_alba_boost.c); Convert / Discard Movies (XIII-2's cutscenes
// are Bink 2 in alba_data/movie's archives, played through the game's own bink2w32.dll),
// HDR and the temporal anti-aliasing (not tried on XIII-2 yet), the minimap
// shape, effects resolution, the volume sliders (FF13's sound categories) and the Memory choice (Steam
// Integration is shown since v3: XIII-2's sgw.dll is the same design as FF13's). The .cfg (alba_cfg_lines)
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

alba_cfg_lines :: proc(b: ^strings.Builder, s: Settings, spec: Build_Spec) {
	fmt.sbprintf(b, "XRC_GAME_ARGS=%s\n", game_args(s))
	fmt.sbprintf(b, "XRC_LANGUAGE=english\n")
	if movie_files() == .Bink {fmt.sbprintf(b, "XRC_MOVIES=bink\n")} // (the game's Bink 2 cutscenes through its translated bink2w32.dll)
	// Features & Mods > Cutscenes: Cutscene Colors (Original: the retail limited-range look) and the picture, percent
	if s.movie_colors_orig {fmt.sbprintf(b, "XRC_MOVIE_COLORS=original\n")}
	if s.movie_brightness != 100 {fmt.sbprintf(b, "XRC_MOVIE_BRIGHTNESS=%d\n", s.movie_brightness)}
	if s.movie_contrast != 100 {fmt.sbprintf(b, "XRC_MOVIE_CONTRAST=%d\n", s.movie_contrast)}
	if s.movie_saturation != 100 {fmt.sbprintf(b, "XRC_MOVIE_SATURATION=%d\n", s.movie_saturation)}
	if s.shadow_res == 0 {fmt.sbprintf(b, "XRC_NO_SHADOWS=1\n")}
	if s.stretch {fmt.sbprintf(b, "XRC_STRETCH=1\n")}
	if s.aniso {fmt.sbprintf(b, "XRC_VK_ANISO=16\n")}
	if s.fullscreen {fmt.sbprintf(b, "XRC_FULLSCREEN=1\n")}
	// Options > Steam Integration (as FF13's: achievements through the install's sgw.dll -- 31 --, the overlay, Steam Cloud
	// saves ff13_2-NN.dat kept in step with the save folder, Discord/Steam "playing": host_steam.c, host_discord.c)
	if s.steam_off {fmt.sbprintf(b, "XRC_NO_STEAM=1\n")}
	android := spec.cross != nil && spec.cross.android
	if s.tools && s.profiler && !android {fmt.sbprintf(b, "XRC_PROF=1\n")}
	// Anti-alias Method (as FF13's, build_game.odin: TAA, FSR 3.1 / 4, DLSS -- vk_taa.h; never on Android)
	if s.aa_dlss && DLSS_PLATFORM && spec.cross == nil {fmt.sbprintf(b, "XRC_DLSS=1\nXRC_TAA=1\n")} else if s.aa_fsr4 && FSR4_PLATFORM && spec.cross == nil && fsr4_have() {fmt.sbprintf(b, "XRC_FSR=4\nXRC_FSR4_DLL=%s\nXRC_FSR_DLL=%s\n", fsr4_loader(), data_path("tools", "amd_fidelityfx_vk.dll"))} else if s.aa_fsr && ODIN_OS == .Windows && spec.cross == nil {fmt.sbprintf(b, "XRC_FSR=1\nXRC_FSR_DLL=%s\n", data_path("tools", "amd_fidelityfx_vk.dll"))} else if s.aa_fsr && fsr_so_build(spec) {fmt.sbprintf(b, "XRC_FSR=1\n")} else if s.aa_taa && !android {fmt.sbprintf(b, "XRC_TAA=1\n")} else if s.aa_fxaa && s.aa_quality > 1 {fmt.sbprintf(b, "XRC_FXAA=%d\n", s.aa_quality)}
	// (Android: the Options tab's own count -- the Cross-Compile tab's Use Android Preset sets 2 -- not this computer's;
	// the runtime there runs one builder per background core anyway, as FF13's does)
	fmt.sbprintf(b, "XRC_VK_PIPE_THREADS=%d\n", android ? s.pipe_threads : pipe_threads())
	// Features & Mods: the 4K GUI textures (this computer's folder: not for a cross-compiled game) and the Boosters
	if spec.cross == nil && hd_ready() {hd_cfg_line(b)} // (the FF XIII-2 HD mod's archives and/or the 4K GUI textures: one folder, one switch)
	mp_cfg_line(b, spec) // (Features & Mods > Console DLC: megapatch.odin -- this computer's folder, a Linux ARM64 build's own)
	if s.boost {fmt.sbprintf(b, "XRC_BOOST=1\n")}
	// Options > FPS over 60 (and Uncapped: the display's rate): a 60 build, the rate here -- ovr_alba.c alba_rate; every screen at it
	if s.fps == FPS_VSYNC {fmt.sbprintf(b, "XRC_FPS=vsync\n")} else if s.fps > 60 {fmt.sbprintf(b, "XRC_FPS=%d\n", s.fps)}
	// Options (read by the game as it starts, or live through the F1 menu; until 2026-11-30 XIII-2 never had these written --
	// cfg_game_lines' are XIII's): Audio, Gamepad Scanning, Cutscenes Auto-skip, Mouse Sensitivity, Vibration (ovr_alba_boost.c
	// alba_m_damage -> hle_dinput.c xrc_vibrate), Cutscene Blur (hle_d3d9.c cut_sharp_for)
	if !s.audio {fmt.sbprintf(b, "XRC_NO_AUDIO=1\n")}
	if s.pad_once {fmt.sbprintf(b, "XRC_PAD_ONCE=1\n")}
	if s.skip_movies || movie_files() == .None {fmt.sbprintf(b, "XRC_SKIP_MOVIES=1\n")}
	if s.mouse_sens != 100 {fmt.sbprintf(b, "XRC_MOUSE_SENS=%d\n", s.mouse_sens)}
	if !s.vibration {fmt.sbprintf(b, "XRC_VIBRATION=0\n")}
	if !s.cutscene_blur {fmt.sbprintf(b, "XRC_CUTSCENE_BLUR=0\n")}
	input_map_cfg_lines(b, s) // (Input Map: XRC_PAD_MAP / XRC_KEY_MAP -- inputmap.odin)
}

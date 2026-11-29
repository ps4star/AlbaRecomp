// AlbaRecomp: the AlbaRecomp launcher (renamed by tools/launcher_rename.sh + tools/launcher_alba.diff) for FINAL FANTASY XIII-2. What is FF13's own
// is hidden here (ALBA): the Cross-Compile tab; on Features & Mods FF13's rows (HD Project, button icons, Japanese voices,
// subtitle languages, cutscene colors, save folders) -- XIII-2's tab has the 4K GUI mod (HD Fonts and GUI, Nexus Mods 40,
// imported from its ZIP: hd.odin; the runtime swaps textures by content, hle_d3d9.c hdt_*) and the Boosters (XIII-2's own
// keys: ALBA_BOOST_KEYS, overrides/Final Fantasy XIII-2/ovr_alba_boost.c); Convert / Discard Movies (XIII-2's cutscenes
// are Bink 2 in alba_data/movie's archives, played through the game's own bink2w32.dll), the aspect ratios but 16:9
// (FF13's widescreen patches), HDR, FPS over 60 and the temporal anti-aliasing (not tried on XIII-2 yet), the minimap
// shape, effects resolution, the volume sliders (FF13's sound categories) and the Memory choice (Steam
// Integration is shown since v3: XIII-2's sgw.dll is the same design as FF13's). The .cfg (alba_cfg_lines)
// carries only what XIII-2 uses. The 4K GUI mod's shader fixes are not imported: AlbaRecomp has its own, always on
// (hle_d3d9.c shader_fix, tools/shader_fixes). 2026-11-29.
package launcher

import "core:fmt"
import "core:strings"

ALBA :: true

// XIII-2's game arguments: as FF13's (its exe reads the same -Width= / -Height= / -Shadow= / -MSAA=), and never its
// exclusive fullscreen (the port's window: F11 fullscreen)
ALBA_GAME_ARGS :: " -FullScreenMode=Disable"

// the Boosters' keys in XIII-2 (ovr_alba_boost.c), shown under the switch while it is on
ALBA_BOOST_KEYS := [5][2]string {
	{"F1", "Game speed: 1x, 2x, 4x, 8x, then back to 1x"},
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
	if s.shadow_res == 0 {fmt.sbprintf(b, "XRC_NO_SHADOWS=1\n")}
	if s.stretch {fmt.sbprintf(b, "XRC_STRETCH=1\n")}
	if s.aniso {fmt.sbprintf(b, "XRC_VK_ANISO=16\n")}
	if s.fullscreen {fmt.sbprintf(b, "XRC_FULLSCREEN=1\n")}
	// Options > Steam Integration (as FF13's: achievements through the install's sgw.dll -- 31 --, the overlay, Steam Cloud
	// saves ff13_2-NN.dat kept in step with the save folder, Discord/Steam "playing": host_steam.c, host_discord.c)
	if s.steam_off {fmt.sbprintf(b, "XRC_NO_STEAM=1\n")}
	if s.tools && s.profiler {fmt.sbprintf(b, "XRC_PROF=1\n")}
	if s.aa_fxaa && !s.aa_taa && s.aa_quality > 1 {fmt.sbprintf(b, "XRC_FXAA=%d\n", s.aa_quality)}
	fmt.sbprintf(b, "XRC_VK_PIPE_THREADS=%d\n", pipe_threads())
	// Features & Mods: the 4K GUI textures (this computer's folder: not for a cross-compiled game) and the Boosters
	if spec.cross == nil && hd_gui_ready() {hd_cfg_line(b)}
	if s.boost {fmt.sbprintf(b, "XRC_BOOST=1\n")}
}

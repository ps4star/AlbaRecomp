// AlbaRecomp: the AlbaRecomp launcher (renamed by tools/launcher_rename.sh + tools/launcher_alba.diff) for FINAL FANTASY XIII-2. What is FF13's own
// is hidden here (ALBA): the Cross-Compile and Features & Mods tabs (HD Project, button icons, boosters, Japanese voices),
// Convert / Discard Movies (XIII-2's cutscenes are Bink 2 in alba_data/movie's archives, played through the game's own
// bink2w32.dll), the aspect ratios but 16:9 (FF13's widescreen patches), HDR, FPS over 60 and the temporal anti-aliasing
// (not tried on XIII-2 yet), the minimap shape, effects resolution, the volume sliders (FF13's sound categories),
// Steam integration (XIII-2's achievements are not wired: the game runs without Steam's overlay or cloud) and the
// Memory choice. The .cfg (alba_cfg_lines) carries only what XIII-2 uses. 2026-11-29.
package launcher

import "core:fmt"
import "core:strings"

ALBA :: true

// XIII-2's game arguments: as FF13's (its exe reads the same -Width= / -Height= / -Shadow= / -MSAA=), and never its
// exclusive fullscreen (the port's window: F11 fullscreen)
ALBA_GAME_ARGS :: " -FullScreenMode=Disable"

alba_cfg_lines :: proc(b: ^strings.Builder, s: Settings, spec: Build_Spec) {
	fmt.sbprintf(b, "XRC_GAME_ARGS=%s\n", game_args(s))
	fmt.sbprintf(b, "XRC_LANGUAGE=english\n")
	if movie_files() == .Bink {fmt.sbprintf(b, "XRC_MOVIES=bink\n")} // (the game's Bink 2 cutscenes through its translated bink2w32.dll)
	if s.shadow_res == 0 {fmt.sbprintf(b, "XRC_NO_SHADOWS=1\n")}
	if s.stretch {fmt.sbprintf(b, "XRC_STRETCH=1\n")}
	if s.aniso {fmt.sbprintf(b, "XRC_VK_ANISO=16\n")}
	if s.fullscreen {fmt.sbprintf(b, "XRC_FULLSCREEN=1\n")}
	// (no Steam: XIII-2's achievements and cloud saves are not wired up -- never the FF13 ones)
	fmt.sbprintf(b, "XRC_NO_STEAM=1\nXRC_STEAM_CLOUD=0\n")
	if s.tools && s.profiler {fmt.sbprintf(b, "XRC_PROF=1\n")}
	if s.aa_fxaa && !s.aa_taa && s.aa_quality > 1 {fmt.sbprintf(b, "XRC_FXAA=%d\n", s.aa_quality)}
	fmt.sbprintf(b, "XRC_VK_PIPE_THREADS=%d\n", pipe_threads())
}

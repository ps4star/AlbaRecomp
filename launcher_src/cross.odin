// The Cross-Compile tab: builds the game for another kind of computer than the one the launcher runs on (Linux on
// ARM64: a Raspberry Pi, an ARM laptop, Asahi Linux on a Mac; Android on ARM64: phones, tablets, handhelds), from any
// launcher -- Windows or Linux, x86-64.
// The same Build as the Home tab's (build_game.odin), with the Options tab's options, but:
//   - the compiler is Clang (every Clang can target every architecture) with LLVM's linker, lld (it links ELF files
//     on Windows too), told the target (--target=aarch64-linux-gnu) and the target's system files: the bundle carries
//     them (cross/linux_arm64/sysroot: the C library, kernel headers, libgcc, OpenSSL, zlib, zstd -- Ubuntu's ARM64
//     packages, trimmed: tools/arm64_toolchain.sh) with that target's FFmpeg (cross/linux_arm64/ffmpeg/lib)
//   - CPU: -mcpu=<the chosen CPU> instead of -march=native (the machine that builds is not the one that plays)
//   - its own objects (data dir obj-<target>/) and output folder beside the launcher (AlbaRecomp-<target>/): the
//     program, a AlbaRecomp.cfg whose paths start with ./ (the game reads them from its own folder:
//     src/runtime/xrc_rt.c load_cfg), an empty cdrive/ for the saves, and a README.txt that says how to set it up there
// Android (ARM64) differs again: the game is the app's libmain.so (a NativeActivity: src/runtime/xrc_android.c),
// position-independent, linked against the bundle's Android system files (cross/android_arm64/sysroot: Android 10's
// API, no NDK needed) with Clang's runtime for it named outright (another computer's Clang has none); no FFmpeg (no
// cutscenes yet); and the launcher packs it into AlbaRecomp.apk itself (apk.odin), with the options as the APK's
// AlbaRecomp.cfg asset.
// --cross-build <target> on the command line does the same without a window.
package launcher

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "shared:iv_system/platform"
import "shared:iv_system/ren"
import ui "shared:iv_ui"

Cross_Cpu :: struct {
	key:  string, // -mcpu=
	name: string,
}

Cross_Target :: struct {
	key:     string, // the bundle's cross/<key>/, and the names of its objects' and output folders
	name:    string,
	triple:  string,
	cpus:    []Cross_Cpu,
	note:    string, // (the tab's line about it)
	android: bool,
	ios:     bool, // (ios_build.odin: an .ipa)
	windows: bool, // (Windows on ARM: a PE exe, linked with LLVM-MinGW's ARM64 files -- cross_toolchain)
}

cross_targets := []Cross_Target {
	{
		key = "linux_arm64",
		name = "Linux ARM64",
		triple = "aarch64-linux-gnu",
		cpus = {
			{"generic", "Any ARM64 CPU (Default)"},
			{"cortex-a72", "Raspberry Pi 4 (Cortex-A72)"},
			{"cortex-a76", "Raspberry Pi 5 (Cortex-A76)"},
			{"apple-m1", "Apple M1 / M2 (Asahi Linux)"},
			{"neoverse-n1", "Ampere / Graviton 2 servers"},
		},
		note = "64-bit ARM Linux (glibc 2.34 or newer: Debian 12, Ubuntu 22.04, Raspberry Pi OS 12 and later)",
	},
	{
		key = "android_arm64",
		name = "Android ARM64",
		triple = "aarch64-linux-android29",
		cpus = {
			{"generic", "Any ARM64 phone (Default)"},
			{"cortex-a76", "2019 and later flagships (Cortex-A76)"},
			{"cortex-x1", "2021 and later flagships (Cortex-X1)"},
		},
		note = "Android 10 or newer, 64-bit ARM, Vulkan: an APK to install",
		android = true,
	},
	{
		key = "ios_arm64",
		name = "iOS / iPadOS",
		triple = "arm64-apple-ios15.0",
		cpus = {
			{"apple-a12", "iPhone XS / XR, iPad 8 and later (Default)"},
			{"apple-a14", "iPhone 12, iPad Air 4 and later (A14)"},
			{"apple-m1", "iPad Pro / Air with M1 and later"},
		},
		note = "iPhone / iPad, iOS 15 or newer: an .ipa to sideload (AltStore, SideStore); needs Apple's iPhoneOS SDK",
		ios = true,
	},
	{ 	// (2026-12-13: Snapdragon PCs -- the same runtime as x64 Windows, SDL2 linked in (the bundle's
		// cross/windows_arm64/sdl2/libSDL2.a), movies through the game's translated Bink2 (no FFmpeg), no DLSS / FSR DLLs)
		key = "windows_arm64",
		name = "Windows ARM64",
		triple = "aarch64-w64-mingw32",
		cpus = {
			{"generic", "Any ARM64 CPU (Default)"},
			{"cortex-x1", "Snapdragon 8cx Gen 3 (Surface Pro 9 5G and alike)"},
			{"oryon-1", "Snapdragon X Elite / Plus (Copilot+ PCs)"},
		},
		note = "Windows 11 on ARM with Vulkan drivers (Snapdragon PCs): a folder with the game's exe",
		windows = true,
	},
}

// what a target's Build makes in its folder: the program, or Android's APK
cross_out_file :: proc(x: ^Cross_Target) -> string {
	if x.android {return GAME_NAME + ".apk"}
	if x.ios {return GAME_NAME + ".ipa"}
	if x.windows {return GAME_NAME + ".exe"}
	return appimage_on({cross = x}) ? appimage_file(appimage_arch({cross = x})) : GAME_NAME
}

cross_target :: proc() -> ^Cross_Target {
	for &x in cross_targets {if x.key == settings.cross_target {return &x}}
	return &cross_targets[0]
}

cross_cpu :: proc(x: ^Cross_Target) -> string {
	for c in x.cpus {if c.key == settings.cross_cpu {return c.key}}
	return x.cpus[0].key
}

// where a target's game is built: a folder beside the launcher
cross_out_dir :: proc(x: ^Cross_Target) -> string {
	k, _ := strings.replace_all(x.key, "_", "-", context.temp_allocator)
	return pjoin({game_out_dir(), fmt.tprintf("%s-%s", GAME_NAME, k)}, context.temp_allocator)
}

// The cross toolchain: a Clang (the chosen compiler if it is one, else any found) and LLVM's linker (beside it, else
// in PATH, as ld.lld or a versioned ld.lld-N). why: what is missing ("" when both are there).
cross_toolchain :: proc() -> (cc, lld, why: string) {
	if cross_target().windows {return cross_toolchain_mingw()}
	for c in compilers_get() {if c.clang && c.path == settings.compiler {cc = c.path}}
	if cc == "" {for c in compilers_get() {if c.clang {cc = c.path; break}}}
	if cc == "" {
		return "", "", "Needs Clang (GCC compiles only for its own computer): install Clang, then Check again on the Home tab."
	}
	lld = lld_beside(cc)
	if lld == "" {lld = find_program("ld.lld")}
	if lld == "" {for v := 30; v >= 10 && lld == ""; v -= 1 {lld = find_program(fmt.tprintf("ld.lld-%d", v))}}
	if lld == "" {lld = find_program("lld")} // (the generic driver alone: used as a copy named for the kind of file, lld_flavor)
	if lld == "" {
		when ODIN_OS == .Windows {
			why = "Needs LLVM's linker (ld.lld.exe) beside Clang: LLVM-MinGW and MSYS2's Clang have it."
		} else when ODIN_OS == .Darwin {
			why = "Needs LLVM's linker, lld (e.g. brew install lld)."
		} else {
			why = "Needs LLVM's linker, lld (e.g. sudo apt install lld)."
		}
	}
	return
}

// Windows on ARM's: a Clang with MinGW's ARM64 files beside it (LLVM-MinGW: <root>/aarch64-w64-mingw32/lib) -- the
// chosen compiler, the launcher's own LLVM-MinGW, any other found, or aarch64-w64-mingw32-clang in PATH; and LLVM's
// linker beside it. On Windows with none, cc and why are both "": the Build installs LLVM-MinGW first (cross_build_task)
mingw_arm64_ok :: proc(cc: string) -> bool {
	if cc == "" {return false}
	root := filepath.dir(filepath.dir(cc))
	return os.is_dir(pjoin({root, "aarch64-w64-mingw32", "lib"}, context.temp_allocator))
}
cross_toolchain_mingw :: proc() -> (cc, lld, why: string) {
	if mingw_arm64_ok(settings.compiler) {cc = settings.compiler}
	when ODIN_OS == .Windows {if cc == "" {if l := llvm_mingw_clang(); mingw_arm64_ok(l) {cc = l}}}
	if cc == "" {for c in compilers_get() {if c.clang && mingw_arm64_ok(c.path) {cc = c.path; break}}}
	if cc == "" {cc = find_program("aarch64-w64-mingw32-clang")}
	if cc == "" {
		when ODIN_OS == .Windows {return "", "", ""}
		return "", "", "Needs LLVM-MinGW (github.com/mstorsjo/llvm-mingw, the release for this computer): put its bin folder in PATH, then Check again on the Home tab."
	}
	lld = lld_beside(cc)
	if lld == "" {why = "Needs LLVM's linker (ld.lld) beside LLVM-MinGW's Clang: is that LLVM-MinGW whole?"}
	return
}

cross_build_task :: proc(t: ^Task) {
	x := cross_target()
	cc, lld, why := cross_toolchain()
	when ODIN_OS == .Windows {
		if x.windows && cc == "" && why == "" { 	// (no Clang with Windows on ARM's files: the launcher's LLVM-MinGW, installed now -- the Home tab's compiler kept)
			log_line(t, "Windows ARM64 needs LLVM-MinGW (its Clang has Windows on ARM's files): installing it")
			keep := strings.clone(settings.compiler, context.temp_allocator)
			if w := llvm_mingw_install(t); w != "" {log_line(t, w); t.failed = true; return}
			if keep != "" {select_compiler(keep)}
			cc, lld, why = cross_toolchain()
			if cc == "" && why == "" {why = "LLVM-MinGW was installed, but its Clang has no Windows on ARM files."}
		}
	}
	if why != "" {log_line(t, why); t.failed = true; return}
	src := data_path("cross", x.key)
	spec := Build_Spec {
		cross     = x,
		cc        = cc,
		lld       = lld,
		cpu       = cross_cpu(x),
		sysroot   = pjoin({src, "sysroot"}, context.allocator),
		ffdir     = pjoin({src, "ffmpeg"}, context.allocator),
		obj       = data_path(fmt.tprintf("obj-%s", x.key)),
		out_dir   = cross_out_dir(x),
	}
	if x.android || x.windows {spec.ffdir = ""}
	if x.windows {spec.sysroot = ""} // (LLVM-MinGW's Clang finds its own: <root>/aarch64-w64-mingw32)
	if x.ios { 	// (Apple's SDK, the player's own -- ios_build.odin; Mach-O linked by ld64.lld)
		spec.ffdir = ""
		sdk := ios_sdk_path()
		if sdk == "" {log_line(t, ios_sdk_why()); t.failed = true; return}
		if !ios_sdk_repair(t, sdk) {t.failed = true; return} // (an SDK copied without its symlinks: ios_sdk_fix.odin)
		spec.sysroot = sdk
		if spec.lld = ios_ld64(t, lld); spec.lld == "" {t.failed = true; return}
		logf(t, "iOS SDK: %s", sdk)
	}
	logf(t, "Target: %s, CPU %s", x.name, spec.cpu)
	if b := filepath.base(lld); !x.ios && !x.windows && (b == "lld" || b == "lld.exe") {if spec.lld = lld_flavor(t, lld, "ld.lld"); spec.lld == "" {t.failed = true; return}} // (the generic driver links nothing by itself)
	logf(t, "Linker: %s", spec.lld)
	build_task(t, spec)
}

// the output folder's README.txt and AlbaRecomp.cfg (paths from the game's own folder); Android: the APK (from the
// linked lib), its README
cross_write_extras :: proc(t: ^Task, x: ^Cross_Target, dir, lib: string, appimage := false) -> bool {
	if x.ios {return ios_write_output(t, x, dir, lib)}
	if x.android {return android_write_output(t, x, dir, lib)}
	if x.windows {return cross_write_windows(t, x, dir)}
	if appimage {return cross_write_appimage(t, x, dir, lib)}
	_ = os.remove(pjoin({dir, appimage_file(appimage_arch({cross = x}))}, context.temp_allocator)) // (an earlier AppImage build's)
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "# AlbaRecomp's settings for %s, written by the launcher's Cross-Compile Build.\n", x.name)
	fmt.sbprintf(&b, "# A path that starts with ./ is from this folder. The environment overrides any of them.\n")
	fmt.sbprintf(&b, "XRC_GAME_DIR=./FINAL FANTASY XIII-2\n")
	fmt.sbprintf(&b, "XRC_EXE=./FINAL FANTASY XIII-2/alba_data/prog/win/bin/ffxiii2img.exe\n")
	fmt.sbprintf(&b, "XRC_CDRIVE=./cdrive\n")
	cfg_game_lines(&b, {cross = x})
	if os.write_entire_file(pjoin({dir, GAME_NAME + ".cfg"}, context.temp_allocator), b.buf[:]) != nil {return false}
	_ = os.make_directory_all(pjoin({dir, "cdrive"}, context.temp_allocator))
	if !x.android { 	// (Features & Mods > Console DLC: its files in mods/, the .cfg's XRC_MOD_DIR=mods -- megapatch.odin, from the install's archives)
		log := strings.builder_make(context.temp_allocator)
		if mp_wanted() && !mp_make(pjoin({dir, "mods"}, context.temp_allocator), false, &log) {fmt.eprint(strings.to_string(log))}
	}
	if x.key == "linux_arm64" && !ALBA {fsr_so_write(dir, "aarch64")} // (FSR 3.1: build_game.odin fsr_so_write -- not offered for XIII-2, not in its bundle)
	if x.key == "linux_arm64" { 	// (Steam's x86-64 helper, beside the game: src/runtime/host_steam.c looks there)
		if h, hok := bundle_read(STEAMHELPER_LINUX, context.temp_allocator); hok {
			hp := pjoin({dir, "steamhelper_linux_x64"}, context.temp_allocator)
			_ = os.write_entire_file(hp, h)
			when ODIN_OS != .Windows {_ = os.chmod(hp, {.Read_User, .Write_User, .Execute_User, .Read_Group, .Execute_Group, .Read_Other, .Execute_Other})}
		}
	}
	r := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&r, "AlbaRecomp for %s\n", x.name)
	fmt.sbprintf(&r, "==========================\n\n")
	fmt.sbprintf(&r, "Built by the AlbaRecomp launcher's Cross-Compile tab, for another computer (CPU: %s).\n\n", cross_cpu(x))
	fmt.sbprintf(&r, "To play there:\n")
	fmt.sbprintf(&r, "  1. Copy this whole folder to that computer.\n")
	fmt.sbprintf(&r, "  2. Put your FINAL FANTASY XIII-2 folder (the one with alba_data in it) inside it, named \"FINAL FANTASY XIII-2\",\n")
	fmt.sbprintf(&r, "     or link it there:   ln -s \"/path/to/FINAL FANTASY XIII-2\" \"FINAL FANTASY XIII-2\"\n")
	fmt.sbprintf(&r, "     (or change XRC_GAME_DIR and XRC_EXE in %s.cfg to where it is).\n", GAME_NAME)
	fmt.sbprintf(&r, "     Cutscenes play from the game's own movie files (Bink 2): nothing to convert.\n")
	fmt.sbprintf(&r, "  3. Run ./%s  (it needs Vulkan graphics drivers and SDL2: e.g. sudo apt install libsdl2-2.0-0 mesa-vulkan-drivers,\n", GAME_NAME)
	fmt.sbprintf(&r, "     and OpenSSL 3, which every current distribution has).\n\n")
	if x.key == "linux_arm64" {
		fmt.sbprintf(&r, "Steam (achievements, cloud saves, \"Playing\" on your profile): start Steam first. It runs on ARM64 under FEX or\n")
		fmt.sbprintf(&r, "Box64, and so does steamhelper_linux_x64 here, which the game starts for it (chmod +x it if the copy lost that).\n\n")
	}
	fmt.sbprintf(&r, "Saves go in cdrive/ here. To bring your saves from the PC, copy the launcher's cdrive folder over this one.\n")
	return os.write_entire_file(pjoin({dir, "README.txt"}, context.temp_allocator), r.buf[:]) == nil
}

// Windows on ARM: AlbaRecomp.exe (linked) with its .cfg (paths from its own folder), cdrive/, the Steam helper (32-bit
// x86: Windows on ARM runs it emulated -- src/runtime/host_steam.c looks beside the game) and README.txt
@(private = "file")
cross_write_windows :: proc(t: ^Task, x: ^Cross_Target, dir: string) -> bool {
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "# AlbaRecomp's settings for %s, written by the launcher's Cross-Compile Build.\n", x.name)
	fmt.sbprintf(&b, "# A path that starts with ./ is from this folder. The environment overrides any of them.\n")
	fmt.sbprintf(&b, "XRC_GAME_DIR=./FINAL FANTASY XIII-2\n")
	fmt.sbprintf(&b, "XRC_EXE=./FINAL FANTASY XIII-2/alba_data/prog/win/bin/ffxiii2img.exe\n")
	fmt.sbprintf(&b, "XRC_CDRIVE=./cdrive\n")
	cfg_game_lines(&b, {cross = x})
	if os.write_entire_file(pjoin({dir, GAME_NAME + ".cfg"}, context.temp_allocator), b.buf[:]) != nil {return false}
	_ = os.make_directory_all(pjoin({dir, "cdrive"}, context.temp_allocator))
	if h, hok := bundle_read("tools/steamhelper.exe", context.temp_allocator); hok {_ = os.write_entire_file(pjoin({dir, "steamhelper.exe"}, context.temp_allocator), h)}
	r := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&r, "AlbaRecomp for %s\n", x.name)
	fmt.sbprintf(&r, "============================\n\n")
	fmt.sbprintf(&r, "Built by the AlbaRecomp launcher's Cross-Compile tab, for a Windows on ARM PC (CPU: %s).\n\n", cross_cpu(x))
	fmt.sbprintf(&r, "To play there:\n")
	fmt.sbprintf(&r, "  1. Copy this whole folder to that PC.\n")
	fmt.sbprintf(&r, "  2. Put your FINAL FANTASY XIII-2 folder inside it, named \"FINAL FANTASY XIII-2\"\n")
	fmt.sbprintf(&r, "     (or change XRC_GAME_DIR and XRC_EXE in %s.cfg to where it is, e.g. your Steam library's).\n", GAME_NAME)
	fmt.sbprintf(&r, "     A shortcut there doesn't work: copy the folder itself. If the game is installed with Steam on that PC,\n")
	fmt.sbprintf(&r, "     there is nothing to copy: when the folder here is missing, the game uses Steam's.\n")
	fmt.sbprintf(&r, "     Cutscenes play from the game's own movie files (Bink2): nothing to convert.\n")
	fmt.sbprintf(&r, "  3. Run %s.exe. It needs the PC's Vulkan driver (Snapdragon X PCs have one; on older ones install\n", GAME_NAME)
	fmt.sbprintf(&r, "     Qualcomm's latest graphics driver, or Microsoft's \"OpenCL, OpenGL, and Vulkan Compatibility Pack\").\n\n")
	fmt.sbprintf(&r, "Steam (achievements, \"Playing\" on your profile): start Steam first; steamhelper.exe here talks to it.\n")
	fmt.sbprintf(&r, "Saves go in cdrive/ here. To bring your saves from your other PC, copy the launcher's cdrive folder over this one.\n")
	return os.write_entire_file(pjoin({dir, "README.txt"}, context.temp_allocator), r.buf[:]) == nil
}

// As AppImage: AlbaRecomp-<arch>.AppImage (its .cfg inside: the game's options; the install and the saves beside it,
// set by its AppRun) and README.txt -- in place of the program, its .cfg and cdrive/ (an earlier plain build's go)
@(private = "file")
cross_write_appimage :: proc(t: ^Task, x: ^Cross_Target, dir, exe: string) -> bool {
	arch := appimage_arch({cross = x})
	name := appimage_file(arch)
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "# AlbaRecomp's settings for %s, written by the launcher's Cross-Compile Build (inside its AppImage).\n", x.name)
	fmt.sbprintf(&b, "# The game's install and the saves are beside the .AppImage (its AppRun). The environment overrides any of them.\n")
	cfg_game_lines(&b, {cross = x})
	if !appimage_pack(t, pjoin({dir, name}, context.temp_allocator), exe, strings.to_string(b), arch, portable = true) {return false}
	_ = os.remove(pjoin({dir, GAME_NAME}, context.temp_allocator))
	_ = os.remove(pjoin({dir, GAME_NAME + ".cfg"}, context.temp_allocator))
	if os.is_dir(pjoin({dir, "cdrive"}, context.temp_allocator)) {_ = os.remove(pjoin({dir, "cdrive"}, context.temp_allocator))} // (only when empty)
	r := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&r, "AlbaRecomp for %s (AppImage)\n", x.name)
	fmt.sbprintf(&r, "======================================\n\n")
	fmt.sbprintf(&r, "Built by the AlbaRecomp launcher's Cross-Compile tab, for another computer (CPU: %s).\n\n", cross_cpu(x))
	fmt.sbprintf(&r, "To play there:\n")
	fmt.sbprintf(&r, "  1. Copy %s to a folder on that computer.\n", name)
	fmt.sbprintf(&r, "  2. Put your FINAL FANTASY XIII-2 folder (the one with alba_data in it) next to it, named \"FINAL FANTASY XIII-2\",\n")
	fmt.sbprintf(&r, "     or link it there:   ln -s \"/path/to/FINAL FANTASY XIII-2\" \"FINAL FANTASY XIII-2\"\n")
	fmt.sbprintf(&r, "     (or start it with XRC_GAME_DIR set to where it is).\n")
	fmt.sbprintf(&r, "     Cutscenes play from the game's own movie files (Bink 2): nothing to convert.\n")
	fmt.sbprintf(&r, "  3. chmod +x %s, then run ./%s\n", name, name)
	fmt.sbprintf(&r, "     It needs Vulkan graphics drivers and SDL2 (e.g. sudo apt install libsdl2-2.0-0 mesa-vulkan-drivers),\n")
	fmt.sbprintf(&r, "     OpenSSL 3, and FUSE 2 to open AppImages (sudo apt install libfuse2, or libfuse2t64). Without FUSE:\n")
	fmt.sbprintf(&r, "     ./%s --appimage-extract-and-run\n\n", name)
	fmt.sbprintf(&r, "Saves go in cdrive/ next to the AppImage. To bring your saves from the PC, copy the launcher's cdrive folder there.\n")
	return os.write_entire_file(pjoin({dir, "README.txt"}, context.temp_allocator), r.buf[:]) == nil
}

// ---------------------------------------------------------------------------------------------- the tab
cross_rows: int // (the Cross-Compile card's rows as drawn last frame: its height)
draw_cross :: proc(g: ^Gui, w: ^platform.Window, r: ui.Rect) {
	running := sync.atomic_load(&task.running)
	active := !running
	gs := get_game()
	x := cross_target()
	cc, lld, why := cross_toolchain()

	bottom, top := ui.cut_bottom(r, px(g, 44))
	_, top = ui.cut_bottom(top, px(g, 16))
	ai_row: ui.Rect // (a Linux target: As AppImage, above the Build button)
	if !x.android && !x.ios && !x.windows {
		ai_row, top = ui.cut_bottom(top, px(g, 32))
		_, top = ui.cut_bottom(top, px(g, 10))
	}
	head, rest := ui.cut_top(top, px(g, 24))
	label(g, g.font, "Builds the game for another kind of computer, with the Game Options and Build Options. It runs there, not here.", head, DIM)
	_, rest = ui.cut_top(rest, px(g, 8))

	row_h := px(g, 46)
	nrows := cross_rows > 0 ? cross_rows : 6 // (the rows drawn last frame -- 12-14: was a count by hand; the first frame room for six)
	oc, after := ui.cut_top(rest, nrows * row_h + px(g, 16) + px(g, 38))
	card(g, oc)
	oi := ui.inset_xy(oc, px(g, 20), px(g, 8))
	section_head(g, oi.x, oi.y + px(g, 4), oi.w, "Cross-Compile Settings")
	_, oi = ui.cut_top(oi, px(g, 38))
	label_w := clamp(cross_label_need + px(g, 16), px(g, 230), max(px(g, 230), r.w * 2 / 5)) // (the widest label drawn last frame, 12-14: long translations were cut with "…")
	ctrl_w := px(g, 270)
	label_seen = 0
	row := 0
	changed := false
	next :: proc(g: ^Gui, oi: ui.Rect, row: ^int, row_h, label_w, ctrl_w: int, name: string) -> (ctrl, note: ui.Rect) {
		y := oi.y + row^ * row_h
		if row^ > 0 {separator(g, {oi.x, y, oi.w, 1})}
		label_seen = max(label_seen, text_w(g.font, tr(name)))
		label(g, g.font, name, {oi.x, y, label_w, row_h}, TEXT)
		ctrl = {oi.x + label_w, y + (row_h - px(g, 32)) / 2, ctrl_w, px(g, 32)}
		note = {ctrl.x + ctrl_w + px(g, 16), y, oi.w - label_w - ctrl_w - px(g, 16), row_h}
		row^ += 1
		return
	}
	// Target
	{
		ctrl, note := next(g, oi, &row, row_h, label_w, ctrl_w, "Target:")
		names := make([]string, len(cross_targets), context.temp_allocator)
		sel := 0
		for t, i in cross_targets {
			names[i] = t.name
			if t.key == x.key {sel = i}
		}
		if n, ch := dropdown(g, "xtarget", ctrl, names, sel, active = active); ch {settings.cross_target = cross_targets[n].key; changed = true}
		label(g, g.small, x.note, note, DIM)
	}
	// CPU
	{
		ctrl, note := next(g, oi, &row, row_h, label_w, ctrl_w, "CPU:")
		names := make([]string, len(x.cpus), context.temp_allocator)
		sel := 0
		cur := cross_cpu(x)
		for c, i in x.cpus {
			names[i] = c.name
			if c.key == cur {sel = i}
		}
		if n, ch := dropdown(g, "xcpu", ctrl, names, sel, active = active); ch {settings.cross_cpu = x.cpus[n].key; changed = true}
		label(g, g.small, sel == 0 ? (x.android ? "Runs on every 64-bit ARM phone" : "Runs on every ARM64 CPU") : "Faster there, but only that CPU and newer ones", note, DIM)
	}
	// (Android: built with the Options tab as set, as every target)
	// Compiler and linker
	{
		ctrl, note := next(g, oi, &row, row_h, label_w, ctrl_w, "Compiler:")
		if !deps_checked {
			label(g, g.font, "Looking for compilers…", ctrl, DIM)
		} else if cc == "" && why == "" && x.windows {
			label(g, g.font, "LLVM-MinGW at Build", ctrl, TEXT)
			label(g, g.small, "Windows on ARM needs LLVM-MinGW's Clang: the Build downloads and installs it first (once).", note, DIM)
		} else if cc == "" {
			label(g, g.font, "No Clang found", ctrl, BAD)
			label(g, g.small, why, note, BAD)
		} else {
			label(g, g.font, compiler_label(cc), ctrl, TEXT)
			label(g, g.small, cc, note, DIM)
		}
	}
	{
		ctrl, note := next(g, oi, &row, row_h, label_w, ctrl_w, "Linker:")
		if cc != "" && lld == "" {
			label(g, g.font, "No lld found", ctrl, BAD)
			label(g, g.small, why, note, BAD)
		} else if lld != "" {
			label(g, g.font, "LLVM lld", ctrl, TEXT)
			label(g, g.small, lld, note, DIM)
		}
	}
	// (iOS: Apple's SDK, found -- ios_build.odin)
	if x.ios {
		ctrl, note := next(g, oi, &row, row_h, label_w, ctrl_w, "iOS SDK:")
		if sdk := ios_sdk_path_cached(); sdk == "" {
			label(g, g.font, "Not found", ctrl, BAD)
			label(g, g.small, ios_sdk_why(), note, BAD)
		} else {
			label(g, g.font, "Found", ctrl, GOOD)
			label(g, g.small, sdk, note, DIM)
		}
	}
	// (Android / iOS: the game folder's files in the app itself -- pack.odin)
	if x.android || x.ios {
		{
			ctrl, note := next(g, oi, &row, row_h, label_w, ctrl_w, "Game Data in App:")
			if on, ch := toggle(g, ctrl, settings.mobile_game, active); ch {settings.mobile_game = on; changed = true}
			label(g, g.small, settings.mobile_game ? (x.android ? "Your game folder goes into the APKs (the app and its data APKs): nothing to copy to the phone" : "Your game folder goes into the app: nothing to copy to the iPhone / iPad") : "Off: only the program; copy the game folder to the device yourself (README.txt)", note, DIM)
		}
		if settings.mobile_game {
			{
				ctrl, note := next(g, oi, &row, row_h, label_w, ctrl_w, "Cutscenes in the App:")
				if on, ch := toggle(g, ctrl, settings.mobile_movies, active); ch {settings.mobile_movies = on; changed = true}
				label(g, g.small, !settings.mobile_movies ? "Off: no cutscenes (a much smaller app)" : x.android ? "The converted cutscenes (Convert Movies, Home tab) go in too" : "The game's own movie files go in whole (a much bigger app)", note, DIM)
			}
		}
	}
	// (Android: the GPU driver -- Mesa's Turnip for Qualcomm Adreno GPUs in the APK, or the phone's own: apk.odin, src/runtime/xrc_android.c)
	if x.android {
		ctrl, note := next(g, oi, &row, row_h, label_w, ctrl_w, "Turnip Driver:")
		if on, ch := toggle(g, ctrl, settings.android_turnip, active); ch {settings.android_turnip = on; changed = true}
		label(g, g.small, settings.android_turnip ? "Mesa's Turnip for Adreno GPUs (Qualcomm, 6xx and newer) in place of the phone's own; other phones keep theirs" : "Off: the phone's own Vulkan driver", note, DIM)
	}
	// Output
	out := cross_out_dir(x)
	{
		ctrl, note := next(g, oi, &row, row_h, label_w, ctrl_w, "Output:")
		have := file_exists(pjoin({out, cross_out_file(x)}, context.temp_allocator))
		label(g, g.font, have ? "Built" : "Not built yet", ctrl, have ? GOOD : DIM)
		label(g, g.small, out, note, DIM)
	}
	cross_rows = row
	cross_label_need = label_seen
	if changed {save_settings()}

	// the button, and what is running
	build_r, left := ui.cut_right(bottom, px(g, 220), px(g, 8))
	build_r = ui.Rect{build_r.x, build_r.y, build_r.w, px(g, 44)}
	can := active && gs.ok && why == "" && deps_checked && (!x.ios || ios_sdk_path_cached() != "")
	if button(g, build_r, fmt.tprintf("Build for %s", x.name), can, primary = true, f = g.bold) {
		task_start(fmt.tprintf("Build for %s", x.name), proc(t: ^Task) {cross_build_task(t)})
	}
	if !x.android && !x.ios && !x.windows && appimage_switch(g, "xappimage", build_r, ai_row, &settings.cross_appimage, active) {save_settings()}
	tip := running ? "Wait for the current task to finish." : !gs.ok ? "Needs the game (its exe is read for the build): choose its folder on the Home tab." : why != "" ? why : x.ios && ios_sdk_path_cached() == "" ? ios_sdk_why() : fmt.tprintf("Builds the game for %s into %s.", x.name, out)
	tooltip_zone(g, "xbuild", build_r, tip)
	if running {
		cr := ui.Rect{left.x, build_r.y + px(g, 6), px(g, 100), px(g, 32)}
		if button(g, cr, "Cancel") {task_cancel()}
	}
	_, after = ui.cut_top(after, px(g, 10))
	draw_task(g, w, after, running)
}

cross_label_need: int // (the widest row label drawn last frame: the label column)

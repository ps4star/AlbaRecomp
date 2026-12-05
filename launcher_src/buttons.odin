// Features & Mods > Better Button Icons: the "Console Button Prompts" mod (www.nexusmods.com/finalfantasy13/mods/60),
// imported from its ZIP. The mod is two copies of the game's system.win32.imgb (mod/prog/misc/system.win32.ps3 and
// .360), installed by its .bat with ff13tool; they differ from the game's only in "button_set01", the 256 x 128
// A8R8G8B8 texture of the controller prompts. Here only that texture is cut from each (at BB_OFFSET) and written as a
// .dds (button_ps.dds, button_xb.dds) in the launcher's data folder; the game's files are not changed. The game is
// given the folder (XRC_BUTTON_ICONS in the .cfg) and picks by the controllers plugged in (hle_d3d9.c bbi_*): none --
// the keyboard's keys, a PlayStation one -- Cross Square Circle Triangle, any other -- the Xbox 360 buttons.
package launcher

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

BB_URL :: "https://community.pcgamingwiki.com/files/file/2870-final-fantasy-xiii-2-console-button-prompts-mod-v21/" when ALBA else "https://www.nexusmods.com/finalfantasy13/mods/60?tab=files&file_id=1250" // (XIII-2's: not on Nexus -- PCGamingWiki's re-upload of v2.1)
BB_DIR :: "button_icons"
BB_IMGB_SIZE :: 9247264 // (system.win32.imgb, every edition; the mod's copies are the same size)
BB_OFFSET :: 0x4cbc20 // (button_set01's level 0 in it)
BB_W :: 256
BB_H :: 128
BB_BYTES :: BB_W * BB_H * 4

bb_dir :: proc() -> string {return data_path(BB_DIR)}
bb_ready :: proc() -> bool {
	d := bb_dir()
	return file_exists(pjoin({d, "button_ps.dds"}, context.temp_allocator)) && file_exists(pjoin({d, "button_xb.dds"}, context.temp_allocator))
}
bb_open_page :: proc() {open_url(BB_URL)}

// the .cfg's line: the switch On and the icons there (this computer's folder: not for a cross-compiled build)
bb_cfg_line :: proc(b: ^strings.Builder) {
	if (settings.button_icons || settings.force_buttons >= 3) && bb_ready() {fmt.sbprintf(b, "XRC_BUTTON_ICONS=%s\n", bb_dir())} // (PS / XB forced: the imported icons too)
}

// Features & Mods > Force Console Buttons: the dropdown's values as the .cfg and the settings file write them
// (XRC_FORCE_BUTTONS; hle_d3d9.c bbi_init); 0 Auto writes nothing
FORCE_BUTTON_IDS := [5]string{"auto", "keyboard", "generic", "ps", "xb"}
FORCE_BUTTON_NAMES := [5]string{"Auto", "Keyboard", "Generic Buttons", "PS Buttons", "XB Buttons"}
force_buttons_cfg_line :: proc(b: ^strings.Builder) {
	f := clamp(settings.force_buttons, 0, len(FORCE_BUTTON_IDS) - 1)
	if f > 0 {fmt.sbprintf(b, "XRC_FORCE_BUTTONS=%s\n", FORCE_BUTTON_IDS[f])}
}

// the ZIP is the button mod's: it has both of its imgb copies
bb_is_mod :: proc(entries: []Zip_Entry) -> bool {
	ps, xb := false, false
	for e in entries {
		l := strings.to_lower(e.name, context.temp_allocator)
		if strings.has_suffix(l, "system.win32.ps3") {ps = true}
		if strings.has_suffix(l, "system.win32.360") {xb = true}
	}
	return ps && xb
}

// a .dds of the texture (A8R8G8B8, one level: as hdt_load_file reads it)
@(private = "file")
bb_dds :: proc(pixels: []u8) -> []u8 {
	out := make([]u8, 128 + len(pixels), context.temp_allocator)
	put :: proc(b: []u8, o: int, v: u32) {b[o] = u8(v); b[o + 1] = u8(v >> 8); b[o + 2] = u8(v >> 16); b[o + 3] = u8(v >> 24)}
	put(out, 0, 0x20534444) // "DDS "
	put(out, 4, 124)
	put(out, 8, 0x1 | 0x2 | 0x4 | 0x8 | 0x1000) // CAPS HEIGHT WIDTH PITCH PIXELFORMAT
	put(out, 12, BB_H)
	put(out, 16, BB_W)
	put(out, 20, BB_W * 4)
	put(out, 76, 32) // the pixel format's size
	put(out, 80, 0x40 | 0x1) // DDPF_RGB | DDPF_ALPHAPIXELS
	put(out, 88, 32)
	put(out, 92, 0x00ff0000)
	put(out, 96, 0x0000ff00)
	put(out, 100, 0x000000ff)
	put(out, 104, 0xff000000)
	put(out, 108, 0x1000) // DDSCAPS_TEXTURE
	copy(out[128:], pixels)
	return out
}

bb_import :: proc(t: ^Task, path: string, f: ^os.File, entries: []Zip_Entry) {
	set_status(t, 0, "Checking %s", filepath.base(path))
	dest := bb_dir()
	tmp := pjoin({dest, "unpack"}, context.temp_allocator)
	_ = os.remove_all(tmp)
	if !make_dirs(tmp) {logf(t, "Cannot make %s.", tmp); t.failed = true; return}
	defer os.remove_all(tmp)
	for kind in ([2]string{"ps3", "360"}) {
		ent: Zip_Entry
		found := false
		for e in entries {if strings.has_suffix(strings.to_lower(e.name, context.temp_allocator), fmt.tprintf("system.win32.%s", kind)) {ent = e; found = true; break}}
		if !found {continue}
		if ent.usize != BB_IMGB_SIZE {
			logf(t, "%s's system.win32.%s is %d bytes, not %d: not the version this launcher knows (v2.0). Get it with Get.", filepath.base(path), kind, ent.usize, BB_IMGB_SIZE)
			t.failed = true
			return
		}
		out := pjoin({tmp, kind}, context.temp_allocator)
		if !zip_extract(f, ent, out) {logf(t, "Cannot unpack %s from the ZIP: %s.", ent.name, zip_why()); t.failed = true; return}
		data, err := os.read_entire_file(out, context.temp_allocator)
		if err != nil || len(data) != BB_IMGB_SIZE {logf(t, "Cannot read %s.", out); t.failed = true; return}
		px := data[BB_OFFSET:BB_OFFSET + BB_BYTES]
		// (the prompts: mostly see-through, but not all -- a slice of something else would not be)
		clear_px, solid_px := 0, 0
		for i := 3; i < len(px); i += 4 {if px[i] == 0 {clear_px += 1} else if px[i] == 0xff {solid_px += 1}}
		if clear_px < BB_W * BB_H / 4 || solid_px < 500 {logf(t, "system.win32.%s does not hold button icons where the launcher expects them.", kind); t.failed = true; return}
		name := kind == "ps3" ? "button_ps.dds" : "button_xb.dds"
		if os.write_entire_file(pjoin({dest, name}, context.temp_allocator), bb_dds(px)) != nil {logf(t, "Cannot write in %s.", dest); t.failed = true; return}
		logf(t, "%s: the %s icons", name, kind == "ps3" ? "PlayStation" : "Xbox 360")
	}
	settings.button_icons = true
	save_settings()
	gdir := game_out_dir()
	if file_exists(pjoin({gdir, GAME_NAME + ".cfg"}, context.temp_allocator)) {_ = write_cfg(gdir)}
	logf(t, "Better Button Icons imported into %s. It is On: with no controller the game shows the keyboard's keys, with a PlayStation controller its buttons, with any other the Xbox 360 ones.", dest)
	set_status(t, 1, "Imported")
}

// XIII-2: "FFXIII-2 - Console Button Prompts (v2.1).7z" (Krisan Thyme): mod/Misc/system.win32.ps3 and .360, two copies of
// XIII-2's gui/resident/system.win32.imgb (4175944 bytes), installed by its .bat with Cocoon into the game's archives.
// They differ from the game's in two textures only (checked 2026-12-05 against the game's own, with the .xgr's headers):
// button_set01 -- the very texture of FF13's mod, 256 x 128 A8R8G8B8 -- and cinema_parts02, the Cinematic Action
// prompts, 256 x 256 DXT5 (one level). Both cut from each copy as .dds; the game's files are not changed.
// (hle_d3d9.c bbi_set: the originals' hashes; XIII-2's own On-Screen Button Explanations option is not forced there.)
BB2_IMGB_SIZE :: 4175944
BB2_BUTTON_AT :: 1143520 // (button_set01's level 0)
BB2_CINEMA_AT :: 3345968 // (cinema_parts02's)
BB2_CINEMA_BYTES :: 256 * 256 // (DXT5: 16 bytes a 4 x 4 block)

// a .dds of one DXT5 level (as hdt_load_file reads it)
@(private = "file")
bb_dds_dxt5 :: proc(blocks: []u8, w, h: u32) -> []u8 {
	out := make([]u8, 128 + len(blocks), context.temp_allocator)
	put :: proc(b: []u8, o: int, v: u32) {b[o] = u8(v); b[o + 1] = u8(v >> 8); b[o + 2] = u8(v >> 16); b[o + 3] = u8(v >> 24)}
	put(out, 0, 0x20534444) // "DDS "
	put(out, 4, 124)
	put(out, 8, 0x1 | 0x2 | 0x4 | 0x1000 | 0x80000) // CAPS HEIGHT WIDTH PIXELFORMAT LINEARSIZE
	put(out, 12, h)
	put(out, 16, w)
	put(out, 20, u32(len(blocks)))
	put(out, 76, 32)
	put(out, 80, 0x4) // DDPF_FOURCC
	put(out, 84, 0x35545844) // "DXT5"
	put(out, 108, 0x1000)
	copy(out[128:], blocks)
	return out
}

bb_import_7z :: proc(t: ^Task, path: string) {
	set_status(t, 0, "Checking %s", filepath.base(path))
	a: Sz_Archive
	defer sz_close(&a)
	if why := sz_open(path, &a); why != "" {logf(t, "%s: %s.", filepath.base(path), why); t.failed = true; return}
	idx := [2]int{-1, -1} // (ps3, 360)
	for f, i in a.files {
		l := strings.to_lower(f.name, context.temp_allocator)
		if strings.has_suffix(l, "system.win32.ps3") {idx[0] = i}
		if strings.has_suffix(l, "system.win32.360") {idx[1] = i}
	}
	if idx[0] < 0 || idx[1] < 0 {logf(t, "%s is not a mod this launcher imports (for Better Button Icons: FFXIII-2 - Console Button Prompts (v2.1).7z).", filepath.base(path)); t.failed = true; return}
	dest := bb_dir()
	if !make_dirs(dest) {logf(t, "Cannot make %s.", dest); t.failed = true; return}
	unpacked: map[int][]u8
	unpacked.allocator = context.temp_allocator
	for k in 0 ..< 2 {
		f := a.files[idx[k]]
		kind := k == 0 ? "ps3" : "360"
		if f.size != BB2_IMGB_SIZE {
			logf(t, "%s's system.win32.%s is %d bytes, not %d: not the version this launcher knows (v2.1). Get it with Get.", filepath.base(path), kind, f.size, BB2_IMGB_SIZE)
			t.failed = true
			return
		}
		if f.folder not_in unpacked {
			set_status(t, 0, "Unpacking %s", filepath.base(path))
			u := sz_unpack(&a, f.folder, context.temp_allocator)
			if u == nil {logf(t, "Cannot unpack %s from %s (packed in a way the launcher cannot read, or damaged).", f.name, filepath.base(path)); t.failed = true; return}
			unpacked[f.folder] = u
		}
		u := unpacked[f.folder]
		if f.offset + f.size > u64(len(u)) {logf(t, "%s is damaged (%s).", filepath.base(path), f.name); t.failed = true; return}
		data := u[f.offset:][:f.size]
		px := data[BB2_BUTTON_AT:][:BB_BYTES]
		// (the prompts: mostly see-through, but not all -- a slice of something else would not be)
		clear_px, solid_px := 0, 0
		for i := 3; i < len(px); i += 4 {if px[i] == 0 {clear_px += 1} else if px[i] == 0xff {solid_px += 1}}
		if clear_px < BB_W * BB_H / 4 || solid_px < 500 {logf(t, "system.win32.%s does not hold button icons where the launcher expects them.", kind); t.failed = true; return}
		names := k == 0 ? [2]string{"button_ps.dds", "cinema_ps.dds"} : [2]string{"button_xb.dds", "cinema_xb.dds"}
		if os.write_entire_file(pjoin({dest, names[0]}, context.temp_allocator), bb_dds(px)) != nil ||
		   os.write_entire_file(pjoin({dest, names[1]}, context.temp_allocator), bb_dds_dxt5(data[BB2_CINEMA_AT:][:BB2_CINEMA_BYTES], 256, 256)) != nil {
			logf(t, "Cannot write in %s.", dest); t.failed = true; return
		}
		logf(t, "%s, %s: the %s icons", names[0], names[1], k == 0 ? "PlayStation" : "Xbox 360")
	}
	settings.button_icons = true
	save_settings()
	gdir := game_out_dir()
	if file_exists(pjoin({gdir, GAME_NAME + ".cfg"}, context.temp_allocator)) {_ = write_cfg(gdir)}
	logf(t, "Better Button Icons imported into %s. It is On: with a PlayStation controller the game shows its buttons, with any other the Xbox 360 ones (the Cinematic Action prompts too); with none, the game's own prompts.", dest)
	set_status(t, 1, "Imported")
}

// The FF XIII-2 HD mod (Nexus Mods: FINAL FANTASY XIII-2, mod 1 -- its ZIP "FF XIII-2 HD-1-1-0-0-....zip", 2021): HD
// textures for the characters, monsters, weapons and 15 zones, and the main characters' and NPCs' models. Its batch
// files ("FFXIII-2 HD.bat", which calls supportfiles\HD2Setup.bat) unpack the game's white_img and zone archives with
// ff13tool (-ff132; the filelists are encrypted: ffxiiicrypt -d / -e), put the HD textures into each model and block
// (FFXIII2_HDProject.exe), the models' changes in ("FF XIII HD Models.exe" -s data\<model>.txt), pack white_img again
// and inject each changed zone -- into the install's alba_data. Here the same steps run, the same tools with the same
// arguments, in the same order, but on copies: the archives they make go into <game>/alba_data_hd/ (sys/, zone/ -- or
// the launcher's data folder's hd/), which the runtime reads in place of the install's (hle_kernel32_io.c hd_overlay).
// Not done: its 4 GB patch of the game's exe (the port's guest has 4 GB anyway -- xrc_rt.h) and its game-folder search.
// The voices: English ("u" archives) when the install has them, as the game here reads (else Japanese, "c").
// Called from hd_import_any (hd.odin) when the ZIP has supportfiles/FFXIII2_HDProject.exe. 2026-11-30.
package launcher

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:time"

// the zones its install does (HD2Setup's COPYZONE list, FFXIII-2 HD.bat's MODZONE list: the same 15)
@(private = "file")
HD2_ZONES := []string{"z0010", "z0020", "z0030", "z0043", "z0052", "z0060", "z0070", "z0080", "z0092", "z0114", "z0130", "z0157", "z0160", "z0191", "z0210"}
// the texture categories (its :MODTYPE calls -- Exte is commented out there) and the chr/ folders its setup copies
@(private = "file")
HD2_TYPES := []string{"fa", "npc", "mon", "pc", "weapon"}
@(private = "file")
HD2_CHR := []string{"pc", "npc", "fa", "mon", "exte", "weapon"}
// its check that the models are the game's own (HD2Setup :CHECKFILES): other sizes are another mod's, and it stops
@(private = "file")
HD2_SIZES := [][2]string{{"chr/pc/c108/bin/c108.win32.trb", "677433"}, {"chr/pc/c159/bin/c159.win32.trb", "848878"}, {"chr/npc/n012/bin/n012.win32.trb", "205897"}}

hd2_is_mod :: proc(entries: []Zip_Entry) -> bool {
	for e in entries {if strings.to_lower(e.name, context.temp_allocator) == "supportfiles/ffxiii2_hdproject.exe" {return true}}
	return false
}

// every file under dir whose name ends in ext (lower case), sorted (for /R)
@(private = "file")
hd2_find :: proc(dir, ext: string, out: ^[dynamic]string) {
	list, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {return}
	slice.sort_by(list, proc(a, b: os.File_Info) -> bool {return a.name < b.name})
	for e in list {
		if e.type == .Directory {hd2_find(e.fullpath, ext, out)} else if strings.has_suffix(strings.to_lower(e.name, context.temp_allocator), ext) {append(out, e.fullpath)}
	}
}
// path's folder relative to root, as the batch files pass it: backslashes and one at the end ("chr\fa\f001\bin\")
@(private = "file")
hd2_partial :: proc(root, path: string) -> string {
	rel, _ := filepath.rel(root, filepath.dir(path), context.temp_allocator)
	s, _ := strings.replace_all(rel, "/", "\\", context.temp_allocator)
	return s == "." ? "" : strings.concatenate({s, "\\"}, context.temp_allocator)
}
// ff13tool -i's output as the batch files check it: 4 lines starting Added / Updated / Imported / Wrote
@(private = "file")
hd2_injected :: proc(out: string) -> bool {
	n := 0
	text := out
	for line in strings.split_lines_iterator(&text) {
		w := strings.fields(line, context.temp_allocator)
		if len(w) > 0 && (w[0] == "Added" || w[0] == "Updated" || w[0] == "Imported" || w[0] == "Wrote") {n += 1}
	}
	return n == 4
}
@(private = "file")
hd2_size :: proc(p: string) -> i64 {
	fi, err := os.stat(p, context.temp_allocator)
	return err == nil ? fi.size : -1
}
// the files directly in dir copied into dst (copy dir\*.* dst\*.*), then deleted from dir (del /q dir\*.*)
@(private = "file")
hd2_move_files :: proc(h: ^Hd, dir, dst: string) -> bool {
	list, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {return true}
	for e in list {
		if e.type == .Directory {continue}
		if !copy_into(h, e.fullpath, pjoin({dst, e.name}, context.temp_allocator)) {return false}
		_ = os.remove(e.fullpath)
	}
	return true
}

hd2_import_task :: proc(t: ^Task, zip_path: string, f: ^os.File, entries: []Zip_Entry) {
	h := Hd {
		t     = t,
		tools = "supportfiles",
	}
	game := settings.game_dir
	if game == "" || !dir_exists(pjoin({game, "alba_data"}, context.temp_allocator)) {log_line(t, "Choose the FINAL FANTASY XIII-2 folder first (Home)."); t.failed = true; return}
	if hd_discarded() {log_line(t, "The game's original archives were discarded (Discard Old Assets): an import needs them. Have Steam restore them (Properties > Installed Files > Verify integrity of game files), then Import again."); t.failed = true; return}
	gsys := pjoin({game, "alba_data", "sys"}, context.temp_allocator)
	gzone := pjoin({game, "alba_data", "zone"}, context.temp_allocator)
	// (the voices the game plays with: Voice = Japanese reads the "c" set -- white_imgc, white_zNNNNc_img --, a whole copy of
	// the "u" one: HD made for the other set is never read -- 2026-12-07 player report "imported, but not in the game")
	r := hd_voice_region()
	h.r = r

	// ---- the ZIP: its tools and lists there?
	have := make(map[string]bool, context.temp_allocator)
	ntex := 0
	for e in entries {
		l := strings.to_lower(e.name, context.temp_allocator)
		have[l] = true
		if strings.has_prefix(l, "textures/") && !strings.has_suffix(l, "/") {ntex += 1}
	}
	for n in ([]string{"supportfiles/ff13tool.exe", "supportfiles/ffxiiicrypt.exe", "supportfiles/ffxiii2_hdproject.exe", "supportfiles/ff xiii hd models.exe", "data/pcmodels.txt", "data/npcmodels.txt"}) {
		if !have[n] || ntex == 0 {logf(t, "%s is not the FF XIII-2 HD mod's ZIP (it has no %s). Get it with Get, from %s.", filepath.base(zip_path), ntex == 0 ? "textures/" : n, HD_URL); t.failed = true; return}
	}
	for x in ([]string{"filelist", "white_img"}) {
		if !file_exists(pjoin({gsys, fmt.tprintf("%s%s.win32.bin", x, r)}, context.temp_allocator)) {logf(t, "The game has no alba_data/sys/%s%s.win32.bin.", x, r); t.failed = true; return}
	}

	// ---- Wine (Linux, macOS)
	when ODIN_OS != .Windows {
		h.wine = dep_get(.Wine).path
		if h.wine == "" {log_line(t, "The mod's tools are Windows programs: install Wine (Home tab: Check) and Import again."); t.failed = true; return}
		if !file_exists(pjoin({wine_prefix(), "system.reg"}, context.temp_allocator)) {
			set_status(t, -1, "Setting up Wine (the first time: about a minute)")
			_ = os.make_directory_all(wine_prefix())
			if code, started := run(t, wine_cmd(h.wine, {"wineboot", "--init"}), mode = .Quiet, timeout = WINE_SETUP_TIMEOUT); !started || code != 0 {logf(t, "Wine could not set up its folder (%s).", wine_prefix()); t.failed = true; return}
		}
	}

	// ---- where: beside alba_data (else the launcher's data folder), the mod's working folder beside that
	parent, final := hd_place()
	h.work = pjoin({parent, parent == game ? "alba_data_hd_work" : "hd_work"}, context.temp_allocator)
	h.out = pjoin({h.work, "out"}, context.temp_allocator)
	zip_keep := make(map[string]bool, context.temp_allocator)
	for e in entries {
		l := strings.to_lower(e.name, context.temp_allocator)
		if !strings.has_suffix(l, "/") && hd_zip_wanted(l) {zip_keep[l] = true}
	}
	hd_work_clean(h.work, zip_keep)
	if !make_dirs(h.out) {logf(t, "Cannot make %s.", h.out); t.failed = true; return}
	{ // (room: the ZIP's textures (5 GB), white_img unpacked and packed again, each zone's archive copied, unpacked and the
		// changed ones kept -- about 30 GB at the most, less what an earlier import already unpacked)
		have_b: u64 = 0
		for e in entries {
			l := strings.to_lower(e.name, context.temp_allocator)
			if strings.has_suffix(l, "/") || !hd_zip_wanted(l) {continue}
			if hd2_size(pjoin({h.work, e.name}, context.temp_allocator)) == i64(e.usize) {have_b += e.usize}
		}
		NEED :: u64(30e9)
		need := NEED - min(have_b, NEED / 2)
		if free, ok := disk_free(h.work); ok && free < need {
			logf(t, "Not enough room: the import needs about %.0f GB free on the disk of %s while it runs, and there are %.1f GB. Free some space and Import again.", f64(need) / 1e9, h.work, f64(free) / 1e9)
			t.failed = true
			if have_b == 0 {_ = os.remove_all(h.work)}
			return
		}
	}
	finished := false
	defer if finished {_ = os.remove_all(h.work)} else {
		hd_work_clean(h.work, zip_keep)
		if dir_exists(h.work) {logf(t, "The files unpacked from the ZIP were kept in %s: the next Import goes on from them (delete that folder to free the space).", h.work)}
	}
	ws_out := pjoin({h.work, ".wineserver_output.txt"}, context.temp_allocator)
	wine_server_keep(t, h.wine, ws_out)
	defer wine_server_end(t, h.wine, ws_out)
	logp := data_path("hd_import.log")
	if lf, err := os.open(logp, {.Write, .Create, .Trunc}); err == nil {h.log = lf}
	defer if h.log != nil {os.close(h.log)}
	logf(t, "Importing %s (%d textures) into %s", filepath.base(zip_path), ntex, final)
	log_line(t, "This takes a while and needs about 30 GB free while it runs (about 10 GB stay). The game's own files are not changed.")
	hlog(&h, "FF XIII-2 HD import: %s -> %s (region %s)", zip_path, final, r)

	// ---- 1. the ZIP's textures, data and tools (those already there whole -- an earlier import's -- are not unpacked again)
	{
		total, done: u64 = 0, 0
		nfiles, n, skipped := 0, 0, 0
		for e in entries {
			l := strings.to_lower(e.name, context.temp_allocator)
			if !strings.has_suffix(l, "/") && hd_zip_wanted(l) {total += e.usize; nfiles += 1}
		}
		prog := Zip_Progress{t = t, what = "Unpacking the ZIP", files = nfiles, total = total, lo = 0, hi = 0.15}
		for e in entries {
			l := strings.to_lower(e.name, context.temp_allocator)
			if strings.has_suffix(l, "/") || !hd_zip_wanted(l) {continue}
			if strings.contains(e.name, "..") {logf(t, "The ZIP has a file outside its folder (%s): not the mod's ZIP.", e.name); t.failed = true; return}
			if cancelled(t) {return}
			n += 1
			prog.n, prog.done, prog.name = n, done, e.name
			zip_progress(&prog, 0, force = n == 1 || n == nfiles)
			dest := pjoin({h.work, e.name}, context.temp_allocator)
			if zip_have(e, dest, &prog) {skipped += 1} else if !zip_extract(f, e, dest, &prog) {
				if cancelled(t) {return}
				logf(t, "Cannot unpack %s from the ZIP: %s.", e.name, zip_why())
				t.failed = true
				return
			}
			done += e.usize
		}
		set_status(t, 0.15, "Unpacked the ZIP: %d files (%.1f GB)", nfiles, f64(total) / 1e9)
		logf(t, "Unpacked the ZIP: %d files.", nfiles)
		if skipped > 0 {logf(t, "%d of the ZIP's %d files were already unpacked (an earlier import's): kept.", skipped, nfiles)}
		hlog(&h, "ZIP: %d files, %d unpacked before", nfiles, skipped)
	}
	// (the tools run at all? -- Wine's 32-bit support)
	{
		set_status(t, 0.15, "Checking that the mod's tools run%s", ODIN_OS == .Windows ? "" : " (Wine)")
		out := strings.builder_make(context.temp_allocator)
		_, started := hd_tool(&h, "ff13tool.exe", {}, capture = &out)
		if !started || !strings.contains(strings.to_lower(strings.to_string(out), context.temp_allocator), "ff13") {
			log_line(t, "The mod's ff13tool.exe does not run here.")
			when ODIN_OS != .Windows {log_line(t, "Wine needs its 32-bit support for it (see the Home tab's Wine line).")}
			t.failed = true
			return
		}
	}
	fl := fmt.tprintf("filelist%s.win32.bin", r)
	img := fmt.tprintf("white_img%s.win32.bin", r)
	unp := pjoin({h.work, fmt.tprintf("white_img%s", r)}, context.temp_allocator) // (white_img unpacked: packed again in step 4)
	orig := pjoin({h.work, "models", "orig"}, context.temp_allocator)
	mod := pjoin({h.work, "models", "mod"}, context.temp_allocator)
	zone := pjoin({h.work, "zone"}, context.temp_allocator)

	// ---- 2. HD2Setup: white_img decrypted and unpacked; the models and the zones' filelists copied out of it
	set_status(t, 0.15, "Copying the game's white_img%s", r)
	if !copy_into(&h, pjoin({gsys, fl}, context.temp_allocator), pjoin({h.work, fl}, context.temp_allocator)) || !copy_into(&h, pjoin({gsys, img}, context.temp_allocator), pjoin({h.work, img}, context.temp_allocator)) {t.failed = true; return}
	hd_tool(&h, "ffxiiicrypt.exe", {"-d", fl, "filelist"})
	set_status(t, 0.18, "Unpacking white_img%s", r)
	hd_tool(&h, "ff13tool.exe", {"-x", fl, img, "-ff132"})
	if h.failed || cancelled(t) {t.failed = true; return}
	_ = os.remove(pjoin({h.work, img}, context.temp_allocator)) // (the unpacked folder is what step 4 packs)
	for s in HD2_SIZES {
		if hd2_size(pjoin({unp, s[0]}, context.temp_allocator)) != i64(parse_int_or(s[1], -2)) {
			logf(t, "The game's character files are not the original ones (another mod's, or damaged: %s). Have Steam verify the game's files (Properties > Installed Files > Verify integrity), then Import again.", s[0])
			logf(t, "Log: %s", logp)
			t.failed = true
			return
		}
	}
	{
		zl, _ := os.read_all_directory_by_path(pjoin({unp, "zone"}, context.temp_allocator), context.temp_allocator)
		for e in zl {
			l := strings.to_lower(e.name, context.temp_allocator)
			if e.type == .Directory || !strings.has_prefix(l, "filelist_z") || !strings.has_suffix(l, fmt.tprintf("%s.win32.bin", r)) {continue}
			if !copy_into(&h, e.fullpath, pjoin({zone, fmt.tprintf("%s_orig.win32.bin", e.name[:len(e.name) - len(".win32.bin")])}, context.temp_allocator)) {t.failed = true; return}
		}
	}
	for c in HD2_CHR {if !copy_tree(&h, pjoin({unp, "chr", c}, context.temp_allocator), pjoin({orig, "chr", c}, context.temp_allocator), {".trb", ".imgb"}) {t.failed = true; return}}
	mirror_dirs(orig, mod)
	// (each zone: its archive copied, its filelist decrypted, unpacked; its bg/ models kept -- COPYZONE)
	for z, i in HD2_ZONES {
		if cancelled(t) {return}
		set_status(t, 0.25 + 0.15 * f32(i) / f32(len(HD2_ZONES)), "Unpacking zone %s", z)
		zimg := fmt.tprintf("white_%s%s_img.win32.bin", z, r)
		zorig := fmt.tprintf("white_%s%s_img_orig.win32.bin", z, r)
		zfl := fmt.tprintf("filelist_%s%s.win32.bin", z, r)
		if !file_exists(pjoin({gzone, zimg}, context.temp_allocator)) || !file_exists(pjoin({zone, fmt.tprintf("filelist_%s%s_orig.win32.bin", z, r)}, context.temp_allocator)) {hlog(&h, "zone %s: not in the game", z); continue}
		if !copy_into(&h, pjoin({gzone, zimg}, context.temp_allocator), pjoin({zone, zorig}, context.temp_allocator)) || !copy_into(&h, pjoin({zone, fmt.tprintf("filelist_%s%s_orig.win32.bin", z, r)}, context.temp_allocator), pjoin({zone, zfl}, context.temp_allocator)) {t.failed = true; return}
		hd_tool(&h, "ffxiiicrypt.exe", {"-d", zfl, "filelist"}, zone)
		hd_tool(&h, "ff13tool.exe", {"-x", zfl, zorig, "-ff132"}, zone)
		if h.failed {t.failed = true; return}
		x := pjoin({zone, fmt.tprintf("white_%s%s_img_orig", z, r)}, context.temp_allocator)
		if !copy_tree(&h, pjoin({x, "bg"}, context.temp_allocator), pjoin({zone, z, "orig", "bg"}, context.temp_allocator), {".trb", ".imgb"}) {t.failed = true; return}
		_ = os.remove_all(x)
		_ = os.remove(pjoin({zone, zfl}, context.temp_allocator))
		_ = os.remove(pjoin({zone, zorig}, context.temp_allocator)) // (MODZONE copies the game's again: no second copy kept)
		mirror_dirs(pjoin({zone, z, "orig"}, context.temp_allocator), pjoin({zone, z, "mod"}, context.temp_allocator))
	}

	// ---- 3. the texture categories (MODTYPE): each model's textures, the changed ones into the unpacked white_img
	textures := 0
	errors := 0
	{
		all := make([dynamic]string, context.temp_allocator)
		for c in HD2_TYPES {hd2_find(pjoin({orig, "chr", c}, context.temp_allocator), ".imgb", &all)}
		done := 0
		for c in HD2_TYPES {
			list := make([dynamic]string, context.temp_allocator)
			hd2_find(pjoin({orig, "chr", c}, context.temp_allocator), ".imgb", &list)
			for p in list {
				if cancelled(t) {return}
				done += 1
				if done % 5 == 0 {set_status(t, 0.4 + 0.2 * f32(done) / f32(max(1, len(all))), "HD textures for the models: %d of %d", done, len(all))}
				if hd2_size(p) <= 0 {continue}
				part := hd2_partial(orig, p)
				name := strings.trim_suffix(filepath.base(p), filepath.ext(p))
				code, _ := hd_tool(&h, "FFXIII2_HDProject.exe", {"/s", name, fmt.tprintf("models\\orig\\%s", part), fmt.tprintf("models\\mod\\%s", part), fmt.tprintf("%s\\", c)})
				if h.failed {t.failed = true; return}
				if code < 0 {errors += 1}
				if code > 0 {
					textures += code
					rel, _ := strings.replace_all(part, "\\", "/", context.temp_allocator)
					if !hd2_move_files(&h, pjoin({mod, rel}, context.temp_allocator), pjoin({unp, rel}, context.temp_allocator)) {t.failed = true; return}
				}
			}
		}
	}
	// ---- the models (MODEL: data\PCModels.txt, data\NPCModels.txt)
	models := 0
	for li in ([][2]string{{"pc", "PCModels.txt"}, {"npc", "NPCModels.txt"}}) {
		data, err := os.read_entire_file(pjoin({h.work, "data", li[1]}, context.temp_allocator), context.temp_allocator)
		if err != nil {continue}
		text := string(data)
		for raw in strings.split_lines_iterator(&text) {
			code_s := strings.trim_space(raw)
			if code_s == "" || code_s[0] == ';' {continue}
			if cancelled(t) {return}
			set_status(t, 0.6 + 0.05 * f32(models) / 70, "HD models: %s", code_s)
			// (one model takes seconds; the tool loops on one it cannot do -- n134 with the Steam data: 30 minutes of a stuck
			// process, 2026-12-04 -- so 5 minutes at most: that model is left as the game's, as an error)
			code, _ := hd_tool(&h, "FF XIII HD Models.exe", {"-s", fmt.tprintf("data\\%s.txt", code_s)}, timeout = 5 * time.Minute)
			if h.failed {t.failed = true; return}
			if code != 0 {errors += 1; hlog(&h, "Error %d with model %s", code, code_s); continue}
			if !hd2_move_files(&h, pjoin({mod, "chr", li[0], code_s, "bin"}, context.temp_allocator), pjoin({unp, "chr", li[0], code_s, "bin"}, context.temp_allocator)) {t.failed = true; return}
			models += 1
		}
	}
	// ---- 4. white_img packed again (ff13tool -c -ff132), its filelist kept decrypted here for the zones' injections
	set_status(t, 0.65, "Packing white_img%s again", r)
	osys := pjoin({h.out, "sys"}, context.temp_allocator)
	hd_tool(&h, "ff13tool.exe", {"-c", "-ff132", fl, fmt.tprintf("white_img%s", r)})
	if h.failed || hd2_size(pjoin({h.work, img}, context.temp_allocator)) <= 0 {log_line(t, "ff13tool could not pack white_img again (see the import log)."); logf(t, "Log: %s", logp); t.failed = true; return}
	if !move_into(&h, pjoin({h.work, img}, context.temp_allocator), pjoin({osys, img}, context.temp_allocator)) {t.failed = true; return}
	_ = os.remove_all(unp)
	clear_files(mod)
	oimg := hw(pjoin({osys, img}, context.temp_allocator))

	// ---- 5. the zones (MODZONE): each block's textures, the changed ones into a copy of the zone's archive; that
	// archive into the HD folder and its filelist into white_img
	zones_done := 0
	for z, i in HD2_ZONES {
		if cancelled(t) {return}
		zimg := fmt.tprintf("white_%s%s_img.win32.bin", z, r)
		zfl := fmt.tprintf("filelist_%s%s.win32.bin", z, r)
		if !dir_exists(pjoin({zone, z, "orig"}, context.temp_allocator)) {continue}
		set_status(t, 0.7 + 0.27 * f32(i) / f32(len(HD2_ZONES)), "Zone %s: copying its archive", z)
		if !copy_into(&h, pjoin({zone, fmt.tprintf("filelist_%s%s_orig.win32.bin", z, r)}, context.temp_allocator), pjoin({zone, zfl}, context.temp_allocator)) || !copy_into(&h, pjoin({gzone, zimg}, context.temp_allocator), pjoin({zone, zimg}, context.temp_allocator)) {t.failed = true; return}
		hd_tool(&h, "ffxiiicrypt.exe", {"-d", fmt.tprintf("zone\\%s", zfl), "filelist"})
		zo := pjoin({zone, z, "orig"}, context.temp_allocator)
		zm := pjoin({zone, z, "mod"}, context.temp_allocator)
		list := make([dynamic]string, context.temp_allocator)
		hd2_find(zo, ".imgb", &list)
		count := 0
		for p, k in list {
			if cancelled(t) {return}
			if k % 5 == 0 {set_status(t, 0.7 + 0.27 * (f32(i) + f32(k) / f32(max(1, len(list)))) / f32(len(HD2_ZONES)), "Zone %s: %d of %d blocks", z, k + 1, len(list))}
			name := strings.trim_suffix(filepath.base(p), filepath.ext(p))
			if hd2_size(p) <= 0 || !file_exists(pjoin({filepath.dir(p), fmt.tprintf("%s.trb", name)}, context.temp_allocator)) {continue}
			part := hd2_partial(zo, p)
			code, _ := hd_tool(&h, "FFXIII2_HDProject.exe", {name, fmt.tprintf("zone\\%s\\orig\\%s", z, part), fmt.tprintf("zone\\%s\\mod\\%s", z, part), fmt.tprintf("%s\\", z), "/s"})
			if h.failed {t.failed = true; return}
			if code < 0 {errors += 1; continue}
			if code == 0 {continue}
			count += code
			for x in ([]string{".trb", ".imgb"}) {
				out := strings.builder_make(context.temp_allocator)
				hd_tool(&h, "ff13tool.exe", {"-i", "-ff132", fmt.tprintf("..\\..\\%s", zfl), fmt.tprintf("..\\..\\%s", zimg), fmt.tprintf("%s%s%s", part, name, x)}, zm, &out)
				if h.failed {t.failed = true; return}
				if !hd2_injected(strings.to_string(out)) {errors += 1; hlog(&h, "Error loading %s%s%s", part, name, x)}
			}
		}
		textures += count
		hlog(&h, "%s textures updated: %d", z, count)
		if count > 0 {
			hd_tool(&h, "ffxiiicrypt.exe", {"-e", fmt.tprintf("zone\\%s", zfl), "filelist"})
			if !move_into(&h, pjoin({zone, zimg}, context.temp_allocator), pjoin({h.out, "zone", zimg}, context.temp_allocator)) {t.failed = true; return}
			out := strings.builder_make(context.temp_allocator)
			hd_tool(&h, "ff13tool.exe", {"-i", "-ff132", fl, oimg, fmt.tprintf("zone\\%s", zfl)}, capture = &out)
			if h.failed {t.failed = true; return}
			if !hd2_injected(strings.to_string(out)) {logf(t, "Could not put zone %s's filelist into white_img (see the import log).", z); logf(t, "Log: %s", logp); t.failed = true; return}
			zones_done += 1
		}
		_ = os.remove(pjoin({zone, zimg}, context.temp_allocator))
		_ = os.remove(pjoin({zone, zfl}, context.temp_allocator))
		clear_files(zm)
	}
	// (white_img's filelist encrypted again, as the game reads it)
	hd_tool(&h, "ffxiiicrypt.exe", {"-e", fl, "filelist"})
	if h.failed || !move_into(&h, pjoin({h.work, fl}, context.temp_allocator), pjoin({osys, fl}, context.temp_allocator)) {t.failed = true; return}
	if textures == 0 && models == 0 {log_line(t, "No texture could be put in (see the import log): nothing was changed."); logf(t, "Log: %s", logp); t.failed = true; return}

	// ---- done: the new folder in place of an earlier import's (the GUI mod's textures carried over), the switch On
	set_status(t, 0.98, "Finishing")
	// (an earlier import's archives for the other voices kept: both sets can be there, each read with its own voices)
	regions := r
	if old := hd_dir(); old != "" && hd_project_ready() {
		o := r == "u" ? "c" : "u"
		if strings.contains(hd_info("region"), o) {
			kept := 0
			for sub in ([]string{"sys", "zone"}) {
				fis, _ := os.read_directory_by_path(pjoin({old, sub}, context.temp_allocator), -1, context.temp_allocator)
				for fi in fis {
					n := strings.to_lower(fi.name, context.temp_allocator)
					if !(n == fmt.tprintf("filelist%s.win32.bin", o) || n == fmt.tprintf("white_img%s.win32.bin", o) || (sub == "zone" && strings.has_suffix(n, fmt.tprintf("%s_img.win32.bin", o)))) {continue}
					_ = make_dirs(pjoin({h.out, sub}, context.temp_allocator))
					if os.rename(fi.fullpath, pjoin({h.out, sub, fi.name}, context.temp_allocator)) == nil {kept += 1}
				}
			}
			if kept > 0 {regions = r == "u" ? "u c" : "c u"; hlog(&h, "kept the earlier import's %d archives for the %s voices", kept, o == "c" ? "Japanese" : "English")}
		}
	}
	marker := fmt.tprintf("# FF XIII-2 HD, imported by AlbaRecomp's launcher (Features & Mods > HD Textures)\nzip=%s\nzip_path=%s\nregion=%s\nzones=%d\nmodels=%d\ntextures=%d\nerrors=%d\n", filepath.base(zip_path), zip_path, regions, zones_done, models, textures, errors)
	if os.write_entire_file(pjoin({h.out, HD_MARKER}, context.temp_allocator), transmute([]u8)marker) != nil {logf(t, "Cannot write %s.", h.out); t.failed = true; return}
	if old := hd_dir(); old != "" {
		if dir_exists(pjoin({old, "hd_textures"}, context.temp_allocator)) {
			if os.rename(pjoin({old, "hd_textures"}, context.temp_allocator), pjoin({h.out, "hd_textures"}, context.temp_allocator)) == nil {
				_ = os.rename(pjoin({old, HD_GUI_MARKER}, context.temp_allocator), pjoin({h.out, HD_GUI_MARKER}, context.temp_allocator))
			} else {log_line(t, "Could not keep the 4K GUI textures: import that mod's ZIP again.")}
		}
		_ = os.remove_all(old)
	}
	_ = os.remove_all(final)
	if os.rename(h.out, final) != nil {logf(t, "Cannot move the new archives to %s.", final); t.failed = true; return}
	finished = true
	settings.hd_on = true
	save_settings()
	gdir := game_out_dir()
	if file_exists(pjoin({gdir, GAME_NAME + ".cfg"}, context.temp_allocator)) {_ = write_cfg(gdir)}
	logf(t, "FF XIII-2 HD imported: %d textures, %d models and %d zones, in %s. HD Textures is On.", textures, models, zones_done, final)
	if errors > 0 {logf(t, "%d of the mod's steps reported an error (as its own install can): see %s.", errors, logp)}
	set_status(t, 1, "Imported")
}

@(private = "file")
parse_int_or :: proc(s: string, d: int) -> int {
	v := 0
	if s == "" {return d}
	for c in s {if c < '0' || c > '9' {return d}; v = v * 10 + int(c - '0')}
	return v
}

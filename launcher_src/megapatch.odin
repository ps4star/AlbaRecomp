// megapatch.odin -- Features & Mods > Mega Patch (DLC): the console versions' DLC content (costumes, weapons, Classic
// Serah: Krisan Thyme's "Console Content Patch" v2.0.1, also in the "Final Fantasy XIII2 Mega fix pack" ZIP) from the
// player's own ZIP. Only that patch is used; the pack's other mods (rain, button prompts, music) are not. 2026-11-30.
//
// The patch's own way -- xdelta its white_img<r> / filelist<r> (a repacked archive, the DLC entries in it), then
// ff13tool -i its wdbpack.bin (the resident tables, r_dlc among them) into white_scr<r>, changing the install -- is done
// here natively, never touching the install:
//   Import   (mp_import) for each region the game has (u: English voices, c: Japanese), the patch's xdeltas applied in
//            memory to the install's files (vcdiff.odin; their Adler-32s checked, so a game of another version is
//            refused), and each entry of the patched list compared with the original's (filelist2.odin): what the patch
//            really changes -- the DLC models, 30 entries -- kept in <data>/mod_src/megapatch/dlc_img_<r>.bin (+ .txt:
//            "code size csize offset path" each); the patched archive's build stamp (sys/debug/version.txt) is not
//            content and stays the game's. wdbpack.bin kept as it is.
//   The game (mp_make, at each write of the .cfg): <data>/mods/ (XRC_MOD_DIR: the runtime's hle_kernel32_io.c
//            mod_overlay / mod_attach / mod_read) -- each archive's filelist, the DLC entries pointing past the
//            archive's end, and <archive>.xrcext with them ("XRCEXT01", the archive's size, then the bytes), made from
//            the files the game opens (HD Textures' copies when they are on, else the install's), and xrc_mods.txt.
//            Kept while its inputs are the same (xrc_mods.key), made again when they are not.
//   Other platforms: a Linux ARM64 cross build gets the same in its folder (mods/, XRC_MOD_DIR=mods: next to the .cfg);
//            the Android APK carries it as assets/mods/ (the app copies it out at its start: xrc_android.c mods_from_apk).
package launcher

import "core:bytes"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:time"
import "rar5"

MP_MARKER :: "megapatch.txt"
MP_STAMP :: "sys/debug/version.txt" // (the patched archive's build stamp: not DLC)
MP_WDB :: "db/resident/wdbpack.bin"

mp_running: bool // (an import running: its row shows the progress)

mp_src_dir :: proc() -> string {return data_path("mod_src", "megapatch")}
mp_ready :: proc() -> bool {return file_exists(pjoin({mp_src_dir(), MP_MARKER}, context.temp_allocator))}
mp_out_dir :: proc() -> string {return data_path("mods")}
// a line of the import's marker ("zip", "regions", "entries")
mp_info :: proc(key: string) -> string {
	d, err := os.read_entire_file(pjoin({mp_src_dir(), MP_MARKER}, context.temp_allocator), context.temp_allocator)
	if err != nil {return ""}
	for l in strings.split_lines(string(d), context.temp_allocator) {
		if strings.has_prefix(l, key) && len(l) > len(key) && l[len(key)] == '=' {return l[len(key) + 1:]}
	}
	return ""
}

// the Console Content Patch's files among an archive's (or a folder's): its archive xdeltas and its wdbpack.bin
mp_is_mod_names :: proc(names: []string) -> bool {
	x, w := false, false
	for n in names {
		l := strings.to_lower(n, context.temp_allocator)
		if strings.has_suffix(l, "white_imgu.win32.xdelta") || strings.has_suffix(l, "white_imgc.win32.xdelta") {x = true}
		if strings.has_suffix(l, MP_WDB) {w = true}
	}
	return x && w
}
mp_is_mod :: proc(entries: []Zip_Entry) -> bool {
	names := make([]string, len(entries), context.temp_allocator)
	for e, i in entries {names[i] = e.name}
	return mp_is_mod_names(names)
}

@(private = "file")
mp_find :: proc(names: []string, suffix: string, prefix := "") -> (int, bool) {
	for n, k in names {
		l := strings.to_lower(n, context.temp_allocator)
		if strings.has_suffix(l, suffix) && strings.has_prefix(l, prefix) {return k, true}
	}
	return -1, false
}

// ---------------------------------------------------------------------------------------------- where the patch comes from
// 2026-12-06 (a player's import kept failing, shown only as "HD Textures -- failed"): the patch is read from the pack's ZIP
// as before, or from a RAR 5 or 7z archive, an archive inside the pack's archive, or unpacked (any file of its folder
// picked, its Readme.txt say). Picked from the Console DLC row (mp_intent), whatever else it is gets said.

mp_intent: bool // (Import ZIP… on the Console DLC row: the file picked is meant to be the Mega Patch -- hd_import_start)

Mp_Src :: struct {
	kind:    string, // ("ZIP", "RAR", "7z", "folder": for the log)
	names:   [dynamic]string, // ('/'-separated, as the archive has them; a folder's: relative to dir)
	f:       ^os.File, // (a ZIP's or a RAR's, open)
	zip:     []Zip_Entry,
	rar:     []rar5.Entry,
	sz:      ^Sz_Archive,
	szi:     [dynamic]int, // (names[k]: sz.files[szi[k]])
	sz_fold: int,
	sz_data: []u8, // (the 7z folder sz_fold unpacked: a 7z's files share one)
	dir:     string,
}

@(private = "file")
mp_src_zip :: proc(f: ^os.File, entries: []Zip_Entry) -> (s: Mp_Src) {
	s = {kind = "ZIP", f = f, zip = entries, sz_fold = -1}
	s.names = make([dynamic]string, context.temp_allocator)
	for e in entries {if !strings.has_suffix(e.name, "/") {append(&s.names, e.name)} else {append(&s.names, "")}}
	return
}
@(private = "file")
mp_src_rar :: proc(f: ^os.File, entries: []rar5.Entry) -> (s: Mp_Src) {
	s = {kind = "RAR", f = f, rar = entries, sz_fold = -1}
	s.names = make([dynamic]string, context.temp_allocator)
	for e in entries {
		n, _ := strings.replace_all(e.name, "\\", "/", context.temp_allocator)
		append(&s.names, e.dir ? "" : n)
	}
	return
}
@(private = "file")
mp_src_7z :: proc(a: ^Sz_Archive) -> (s: Mp_Src) {
	s = {kind = "7z", sz = a, sz_fold = -1}
	s.names = make([dynamic]string, context.temp_allocator)
	s.szi = make([dynamic]int, context.temp_allocator)
	for f, i in a.files {
		if f.is_dir {continue}
		n, _ := strings.replace_all(f.name, "\\", "/", context.temp_allocator)
		append(&s.names, n)
		append(&s.szi, i)
	}
	return
}
// the patch unpacked: picked is a file in it (its Readme.txt, an .xdelta) or its folder; that folder and up to three above
// it are looked through (six levels down, 5000 files at most each) for the patch's files
@(private = "file")
mp_src_folder :: proc(picked: string) -> (s: Mp_Src, ok: bool) {
	d := dir_exists(picked) ? picked : filepath.dir(picked)
	for _ in 0 ..< 4 {
		names := make([dynamic]string, context.temp_allocator)
		count := 0
		mp_walk(d, "", 0, &names, &count)
		if mp_is_mod_names(names[:]) {return {kind = "folder", names = names, dir = d, sz_fold = -1}, true}
		up := filepath.dir(d)
		if up == d || up == "" || up == "." {break}
		d = up
	}
	return
}
@(private = "file")
mp_walk :: proc(dir, rel: string, depth: int, names: ^[dynamic]string, count: ^int) {
	if depth > 6 || count^ > 5000 {return}
	list, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {return}
	for e in list {
		count^ += 1
		if count^ > 5000 {return}
		r := rel == "" ? e.name : strings.concatenate({rel, "/", e.name}, context.temp_allocator)
		if e.type == .Directory {mp_walk(e.fullpath, r, depth + 1, names, count)} else if e.type == .Regular {append(names, r)}
	}
}
@(private = "file")
mp_src_close :: proc(s: ^Mp_Src) {
	if s.sz_data != nil {delete(s.sz_data); s.sz_data = nil}
}

// names[k]'s contents written to dest: "" or why not
@(private = "file")
mp_src_get :: proc(s: ^Mp_Src, k: int, dest: string) -> string {
	unpack_hint :: "unpack the archive (7-Zip, WinRAR) and import the unpacked patch's Readme.txt, or make a ZIP of it"
	if s.zip != nil {
		if !zip_extract(s.f, s.zip[k], dest) {return zip_why()}
		return ""
	}
	if s.dir != "" {
		if err := os.copy_file(dest, pjoin({s.dir, s.names[k]}, context.temp_allocator)); err != nil {return fmt.tprintf("cannot copy %s: %s", s.names[k], os.error_string(err))}
		return ""
	}
	data: []u8
	owned := false
	if s.rar != nil {
		b, ok := rar5.extract(s.f, s.rar[k])
		if !ok {return fmt.tprintf("%s: %s", rar5.last_error != "" ? rar5.last_error : "damaged", unpack_hint)}
		data, owned = b, true
	} else {
		f := s.sz.files[s.szi[k]]
		if f.folder != s.sz_fold {
			mp_src_close(s)
			s.sz_data = sz_unpack(s.sz, f.folder)
			s.sz_fold = f.folder
		}
		if s.sz_data == nil || f.offset + f.size > u64(len(s.sz_data)) {return fmt.tprintf("packed in a way this launcher cannot read, or damaged: %s", unpack_hint)}
		data = s.sz_data[f.offset:][:f.size]
	}
	defer if owned {delete(data)}
	if err := os.write_entire_file(dest, data); err != nil {return fmt.tprintf("cannot write %s: %s", dest, os.error_string(err))}
	return ""
}

// an archive inside the archive that may be the patch (the pack's own, or a re-upload's): the first .zip / .7z / .rar whose
// name says Console Content (loose: also Console, Content, DLC or Mega -- only for a file meant to be the patch, so that
// another mod's archive is never taken for it); -1 if none
@(private = "file")
mp_nested :: proc(names: []string, loose: bool) -> int {
	for n, k in names {
		l := strings.to_lower(n, context.temp_allocator)
		if !strings.has_suffix(l, ".zip") && !strings.has_suffix(l, ".7z") && !strings.has_suffix(l, ".rar") {continue}
		if strings.contains(l, "console content") || (loose && (strings.contains(l, "console") || strings.contains(l, "content") || strings.contains(l, "dlc") || strings.contains(l, "mega"))) {return k}
	}
	return -1
}

// what an archive (or folder) that is not the patch is instead, when it can be told -- for the Console DLC row's import
@(private = "file")
mp_describe :: proc(names: []string) -> string {
	has :: proc(names: []string, suffix: string) -> bool {
		for n in names {if strings.has_suffix(strings.to_lower(n, context.temp_allocator), suffix) {return true}}
		return false
	}
	if has(names, "ffxiii2_hdproject.exe") {return "It is the FF XIII-2 HD mod: import it on the HD Textures row (Features & Mods > HD Textures > Import ZIP…)."}
	if has(names, "hd_textures/hash_database.txt") {return "It is the HD Fonts and GUI mod: import it on the 4K GUI row (Features & Mods > HD Textures)."}
	if has(names, "system.win32.ps3") || has(names, "system.win32.360") {return "It is the Console Button Prompts mod: import it on the Button Icons row."}
	if has(names, "translation.txt") {return "It is a translation pack: import it on the Language page (Features & Mods > Language)."}
	cc := false
	for n in names {if strings.contains(strings.to_lower(n, context.temp_allocator), "console content") {cc = true; break}}
	if cc {
		missing := make([dynamic]string, context.temp_allocator)
		for want in ([?]string{"patch/white_imgu.win32.xdelta", "patch/filelistu.win32.xdelta", "patch/white_imgc.win32.xdelta", "patch/filelistc.win32.xdelta", MP_WDB}) {
			if !has(names, want) {append(&missing, want)}
		}
		return fmt.tprintf("It has a Console Content Patch folder, but without %s: an incomplete copy, or another version than the one this launcher knows (2.0.1). Download the Mega fix pack again.", strings.join(missing[:], ", ", context.temp_allocator))
	}
	return "It has neither the Console Content Patch's Mod/Patch/white_imgu.win32.xdelta nor its Mod/Data/db/resident/wdbpack.bin. Pick the Final Fantasy XIII2 Mega fix pack's ZIP (Get), or the Console Content Patch (v2.0.1) alone, as an archive or unpacked (its Readme.txt)."
}

// The Mega Patch, whichever way it comes: true when path was it (imported, or why not logged), or when it was meant to be
// (intent: picked on the Console DLC row) and is not -- then what it is instead. false: not the patch, and not meant to
// be (hd_import_any goes on with the other mods).
mp_try_import :: proc(t: ^Task, path: string, intent: bool, depth := 0) -> bool {
	base := filepath.base(path)
	fail :: proc(t: ^Task, f: string, args: ..any) -> bool {logf(t, f, ..args); t.failed = true; return true}
	if dir_exists(path) {
		if s, ok := mp_src_folder(path); ok {mp_import(t, path, &s); return true}
		return intent ? fail(t, "%s has no Console Content Patch in it (Mod/Patch/white_imgu.win32.xdelta and Mod/Data/db/resident/wdbpack.bin).", path) : false
	}
	f, ferr := os.open(path)
	if ferr != nil {return intent ? fail(t, "Cannot open %s: %s.", path, os.error_string(ferr)) : false}
	defer os.close(f)
	sig: [8]u8
	n, _ := os.read_at(f, sig[:], 0)
	names: []string
	s: Mp_Src
	a: Sz_Archive
	defer sz_close(&a)
	is_archive := true
	if n == 8 && sig == rar5.SIGNATURE {
		entries, ok := rar5.list(f, context.temp_allocator)
		if !ok {return intent ? fail(t, "%s is a RAR archive this launcher cannot read (encrypted, multi-part, or damaged): unpack it with WinRAR or 7-Zip and import the unpacked patch's Readme.txt.", base) : false}
		s = mp_src_rar(f, entries[:])
	} else if n >= 6 && string(sig[:6]) == "7z\xbc\xaf\x27\x1c" {
		if why := sz_open(path, &a); why != "" {return !intent ? false : fail(t, "%s: %s. Unpack it with 7-Zip and import the unpacked patch's Readme.txt (in its Console Content Patch (v2.0.1) folder), or make a ZIP of that folder.", base, why)}
		s = mp_src_7z(&a)
	} else if n >= 4 && sig[0] == 'R' && sig[1] == 'a' && sig[2] == 'r' && sig[3] == '!' {
		return intent ? fail(t, "%s is an old RAR (RAR 4) archive: unpack it with 7-Zip or WinRAR and import the unpacked patch's Readme.txt.", base) : false
	} else if entries, ok := zip_entries(f, context.temp_allocator); ok {
		s = mp_src_zip(f, entries[:])
	} else {
		is_archive = false
	}
	if !is_archive { 	// (a file of the patch unpacked: its folder and those above it looked through)
		if fs, ok := mp_src_folder(path); ok {mp_import(t, path, &fs); return true}
		if !intent {return false}
		if n >= 2 && sig[0] == 'P' && sig[1] == 'K' {return fail(t, "%s is a ZIP whose list of files cannot be read: it is damaged or cut short. Download it again.", base)}
		return fail(t, "%s is not an archive, and no Console Content Patch is in its folder. Pick the Mega fix pack's ZIP (or .7z / .rar), or the Readme.txt of the unpacked Console Content Patch (v2.0.1).", base)
	}
	names = s.names[:]
	if mp_is_mod_names(names) {mp_import(t, path, &s); return true}
	if k := mp_nested(names, intent); k >= 0 && depth == 0 {
		ext := strings.to_lower(filepath.ext(names[k]), context.temp_allocator)
		dest := mp_src_dir()
		if !make_dirs(dest) {return fail(t, "Cannot make %s.", dest)}
		inner := pjoin({dest, strings.concatenate({"nested", ext}, context.temp_allocator)})
		defer _ = os.remove(inner)
		set_status(t, 0, "Mega Patch (DLC): unpacking %s from %s", filepath.base(names[k]), base)
		if why := mp_src_get(&s, k, inner); why != "" {mp_src_close(&s); return fail(t, "Cannot unpack %s from %s: %s.", names[k], base, why)}
		mp_src_close(&s)
		logf(t, "(The patch is in %s, inside %s: read from there.)", filepath.base(names[k]), base)
		if mp_try_import(t, inner, intent, depth + 1) {return true}
	}
	mp_src_close(&s)
	if !intent {return false}
	return fail(t, "%s is not the Mega Patch (the Console Content Patch). %s", base, mp_describe(names))
}

// (the task's name, before it starts: "Mega Patch (DLC)" when path is plainly the patch -- its archive's list, or its
// folder; a 7z is only read whole by the import itself)
mp_looks_like :: proc(path: string) -> bool {
	if dir_exists(path) {_, ok := mp_src_folder(path); return ok}
	f, err := os.open(path)
	if err != nil {return false}
	defer os.close(f)
	sig: [8]u8
	n, _ := os.read_at(f, sig[:], 0)
	s: Mp_Src
	if n == 8 && sig == rar5.SIGNATURE {
		entries, ok := rar5.list(f, context.temp_allocator)
		if !ok {return false}
		s = mp_src_rar(f, entries[:])
	} else if n >= 6 && string(sig[:6]) == "7z\xbc\xaf\x27\x1c" {
		return false
	} else if entries, ok := zip_entries(f, context.temp_allocator); ok {
		s = mp_src_zip(f, entries[:])
	} else {
		_, fok := mp_src_folder(path)
		return fok
	}
	return mp_is_mod_names(s.names[:]) || mp_nested(s.names[:], false) >= 0
}

// the reason the last import failed, for the Console DLC row ("" : it did not, or none ran)
@(private = "file")
mp_fail_mutex: sync.Mutex
@(private = "file")
mp_fail_text: string
mp_import_failed :: proc() -> string {
	sync.mutex_lock(&mp_fail_mutex)
	defer sync.mutex_unlock(&mp_fail_mutex)
	return strings.clone(mp_fail_text, context.temp_allocator)
}
@(private = "file")
mp_set_failed :: proc(t: ^Task) {
	why := ""
	if t.failed && !cancelled(t) {
		sync.mutex_lock(&t.mutex)
		for i := len(t.log) - 1; i >= 0; i -= 1 {if l := t.log[i]; l != "" && !strings.has_prefix(l, "(") {why = strings.clone(l); break}}
		sync.mutex_unlock(&t.mutex)
	}
	sync.mutex_lock(&mp_fail_mutex)
	delete(mp_fail_text)
	mp_fail_text = why
	sync.mutex_unlock(&mp_fail_mutex)
}

// ---------------------------------------------------------------------------------------------- import

MP_NEEDS_BYTES :: u64(300 << 20) // (free space beside the launcher's data: the DLC files kept, the patch's files while it runs)

mp_import :: proc(t: ^Task, path: string, s: ^Mp_Src) {
	sync.atomic_store(&mp_running, true)
	defer sync.atomic_store(&mp_running, false)
	defer mp_set_failed(t)
	defer mp_src_close(s)
	set_status(t, 0, "Mega Patch (DLC): reading %s", filepath.base(path))
	if s.kind != "ZIP" {logf(t, "(The patch read from a %s: %s.)", s.kind, path)}
	if settings.game_dir == "" {logf(t, "Choose the game's folder first (Home)."); t.failed = true; return}
	gsys := pjoin({settings.game_dir, "alba_data", "sys"}, context.temp_allocator)
	if !dir_exists(gsys) {logf(t, "The game's folder (%s) has no alba_data/sys: choose the FINAL FANTASY XIII-2 folder on Home.", settings.game_dir); t.failed = true; return}
	dest := mp_src_dir()
	if !make_dirs(dest) {logf(t, "Cannot make %s.", dest); t.failed = true; return}
	if free, ok := disk_free(dest); ok && free < MP_NEEDS_BYTES {
		logf(t, "Only %d MB are free on the drive of %s: the import needs about %d MB there. Free some space and Import again.", free >> 20, dest, MP_NEEDS_BYTES >> 20)
		t.failed = true
		return
	}
	work := pjoin({dest, "work"})
	clear_dir(work)
	if !make_dirs(work) {logf(t, "Cannot make %s.", work); t.failed = true; return}
	defer clear_dir(work)
	// (the patch's folder: the one its xdeltas' Patch/ is in -- the wdbpack.bin there, not another mod's)
	names := s.names[:]
	k0, _ := mp_find(names, "white_imgu.win32.xdelta")
	if k0 < 0 {k0, _ = mp_find(names, "white_imgc.win32.xdelta")}
	root := strings.to_lower(filepath.dir(filepath.dir(names[k0])), context.temp_allocator)
	if root == "." {root = ""}
	wk, has_wdb := mp_find(names, MP_WDB, root)
	if !has_wdb {wk, has_wdb = mp_find(names, MP_WDB)}
	if !has_wdb {logf(t, "%s has no %s.", filepath.base(path), MP_WDB); t.failed = true; return}
	if why := mp_src_get(s, wk, pjoin({work, "wdbpack.bin"})); why != "" {logf(t, "Cannot unpack %s from %s: %s.", MP_WDB, filepath.base(path), why); t.failed = true; return}
	regions := make([dynamic]string, context.temp_allocator)
	total := 0
	for r, ri in ([2]string{"u", "c"}) {
		lp := pjoin({gsys, fmt.tprintf("filelist%s.win32.bin", r)})
		ap := pjoin({gsys, fmt.tprintf("white_img%s.win32.bin", r)})
		if !file_exists(lp) || !file_exists(ap) {continue} // (a region the game does not have)
		xl, ok1 := mp_find(names, fmt.tprintf("filelist%s.win32.xdelta", r), root)
		xi, ok2 := mp_find(names, fmt.tprintf("white_img%s.win32.xdelta", r), root)
		if !ok1 || !ok2 {logf(t, "(The patch has nothing for the %s voices' archive: skipped.)", r == "u" ? "English" : "Japanese"); continue}
		xlp, xip := pjoin({work, filepath.base(names[xl])}), pjoin({work, filepath.base(names[xi])})
		if why := mp_src_get(s, xl, xlp); why != "" {logf(t, "Cannot unpack %s from %s: %s.", names[xl], filepath.base(path), why); t.failed = true; return}
		if why := mp_src_get(s, xi, xip); why != "" {logf(t, "Cannot unpack %s from %s: %s.", names[xi], filepath.base(path), why); t.failed = true; return}
		n, ok := mp_region(t, r, ri, lp, ap, xlp, xip, work)
		if !ok {t.failed = true; return}
		_ = os.remove(xlp); _ = os.remove(xip)
		append(&regions, r)
		total += n
	}
	if len(regions) == 0 {
		if hd_discarded() {
			logf(t, "The game's original archives (alba_data/sys/white_imgu / white_imgc) were deleted by HD Textures' Discard Old Assets, and the patch is made for them. In Steam: the game's Properties > Installed Files > Verify integrity of game files brings them back; then Import again (and Discard Old Assets again if you like).")
		} else {
			logf(t, "%s has no white_imgu.win32.bin / filelistu.win32.bin (nor the Japanese voices' white_imgc / filelistc): is the game's folder right (Home), and are its files all there (Steam: Verify integrity of game files)?", gsys)
		}
		t.failed = true
		return
	}
	// (the new import in place of the old one, whole)
	for name in ([?]string{"dlc_img_u.bin", "dlc_img_u.txt", "dlc_img_c.bin", "dlc_img_c.txt", "wdbpack.bin", MP_MARKER}) {_ = os.remove(pjoin({dest, name}))}
	for name in ([?]string{"dlc_img_u.bin", "dlc_img_u.txt", "dlc_img_c.bin", "dlc_img_c.txt", "wdbpack.bin"}) {
		if !file_exists(pjoin({work, name})) {continue}
		if err := os.rename(pjoin({work, name}), pjoin({dest, name})); err != nil {logf(t, "Cannot write in %s: %s.", dest, os.error_string(err)); t.failed = true; return}
	}
	marker := fmt.tprintf("zip=%s\nregions=%s\nentries=%d\n", filepath.base(path), strings.join(regions[:], ",", context.temp_allocator), total)
	if err := os.write_entire_file(pjoin({dest, MP_MARKER}), transmute([]u8)marker); err != nil {logf(t, "Cannot write in %s: %s.", dest, os.error_string(err)); t.failed = true; return}
	settings.megapatch = true
	save_settings()
	voices := len(regions) == 2 ? "English and Japanese" : regions[0] == "u" ? "English" : "Japanese"
	logf(t, "Mega Patch (DLC): the console versions' DLC imported (%d files, %s voices). It is on (Features & Mods); the game's own files are unchanged.", total, voices)
	gdir := game_out_dir()
	if file_exists(pjoin({gdir, GAME_NAME + ".cfg"}, context.temp_allocator)) {_ = write_cfg(gdir)}
	set_status(t, 1, "Mega Patch (DLC) imported")
}

@(private = "file")
clear_dir :: proc(dir: string) {
	list, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {return}
	for e in list {
		if e.type == .Directory {clear_dir(e.fullpath)} else {_ = os.remove(e.fullpath)}
	}
	_ = os.remove(dir)
}

@(private = "file")
Mp_Ent :: struct {
	lo, hi: u64, // (in the patched archive)
	olo:    u64, // (the original entry's, in the install's)
	idx:    int,
	take:   bool, // (its bytes kept: the DLC)
	differs: bool, // (same size and path, other bytes)
	data:   [dynamic]u8,
}
@(private = "file")
Mp_Ctx :: struct {
	t:     ^Task,
	src:   ^os.File,
	ents:  []Mp_Ent,
	cur:   int,
	cmp:   [dynamic]u8,
	pass:  int,
	total: u64,
	base:  f32, // (the progress bar: this pass's share)
	span:  f32,
	last:  time.Tick,
	what:  string, // ("English" / "Japanese")
}

// the game's file rel (alba_data/sys/...) said the way the player knows it
@(private = "file")
mp_rel :: proc(p: string) -> string {return fmt.tprintf("alba_data/sys/%s", filepath.base(p))}

// why the game's list (lp) and archive (ap) will not take the patch (xl, xi), from their sizes ("": nothing seen -- the
// patch's own checks still run): the patch already installed by its own .bat files, or the files changed (another mod's
// installer) or of another version of the game
@(private = "file")
mp_install_why :: proc(what, lp, ap: string, xl, xi: []u8) -> string {
	lfi, lerr := os.stat(lp, context.temp_allocator)
	afi, aerr := os.stat(ap, context.temp_allocator)
	if lerr != nil || aerr != nil {return ""}
	ls, as := u64(lfi.size), u64(afi.size)
	lt, lsrc, lok := vcdiff_sizes(xl)
	it, isrc, iok := vcdiff_sizes(xi)
	if lok && iok && ls == lt && as == it {
		return fmt.tprintf("The game's %s voices' files already have the Console Content Patch in them (its own \"- Patch\" .bat files changed %s and %s): the DLC is in the game already, so there is nothing to import. To use the launcher's import instead (the game's own files unchanged, the DLC switchable in Features & Mods), first get the original files back -- in Steam: the game's Properties > Installed Files > Verify integrity of game files -- then Import again.", what, mp_rel(ap), mp_rel(lp))
	}
	if iok && as < isrc {return mp_changed_why(ap, fmt.tprintf("%d MB, the patch reads %d MB of it", as >> 20, isrc >> 20))}
	if lok && ls < lsrc {return mp_changed_why(lp, fmt.tprintf("%d bytes, the patch reads %d", ls, lsrc))}
	return ""
}
@(private = "file")
mp_changed_why :: proc(p, detail: string) -> string {
	return fmt.tprintf("The game's %s is not the file the patch was made for (%s): another mod's installer changed it (the Mega Patch's own .bat files, the FF XIII-2 HD mod's own installer, a translation patch...), or it is not the Steam version of the game. In Steam, the game's Properties > Installed Files > Verify integrity of game files brings the original back (the launcher's own imports -- HD Textures, translations, this one -- never change the game's files); then Import again.", mp_rel(p), detail)
}
// a failed vcdiff_apply on p (the game's list or archive) said: the game's file is not the patch's, or the patch is damaged
@(private = "file")
mp_apply_why :: proc(p, e: string) -> string {
	if strings.contains(e, "another version of the game") {return mp_changed_why(p, "it does not give what the patch makes")}
	return fmt.tprintf("The patch for %s cannot be applied: %s. The Mega Patch's archive is damaged or of another kind: download it again.", mp_rel(p), e)
}

// one region's DLC entries: the patched list and archive (the xdeltas, applied to the install's) against the install's;
// they go to work/dlc_img_<r>.bin + .txt. Returns how many.
@(private = "file")
mp_region :: proc(t: ^Task, r: string, ri: int, lp, ap, xlp, xip, work: string) -> (int, bool) {
	what := r == "u" ? "English" : "Japanese"
	orig, oerr := os.read_entire_file(lp, context.temp_allocator)
	if oerr != nil {logf(t, "Cannot read %s: %s.", lp, os.error_string(oerr)); return 0, false}
	xl, xerr := os.read_entire_file(xlp, context.temp_allocator)
	if xerr != nil {logf(t, "Cannot read %s: %s.", xlp, os.error_string(xerr)); return 0, false}
	xi, ierr := os.read_entire_file(xip, context.allocator)
	if ierr != nil {logf(t, "Cannot read %s: %s.", xip, os.error_string(ierr)); return 0, false}
	defer delete(xi)
	// (the game's files as the patch needs them, by their sizes first: already patched, or changed by another mod)
	if why := mp_install_why(what, lp, ap, xl, xi); why != "" {log_line(t, why); return 0, false}
	// the patched list
	Buf :: struct {src: []u8, out: [dynamic]u8}
	b := Buf{src = orig, out = make([dynamic]u8, context.temp_allocator)}
	rd :: proc(pos: u64, buf: []u8, data: rawptr) -> bool {b := (^Buf)(data); if pos + u64(len(buf)) > u64(len(b.src)) {return false}; copy(buf, b.src[pos:]); return true}
	em :: proc(pos: u64, w: []u8, data: rawptr) -> bool {b := (^Buf)(data); append(&b.out, ..w); return true}
	if e := vcdiff_apply(xl, rd, em, &b); e != "" {log_line(t, mp_apply_why(lp, e)); return 0, false}
	od, e1 := fl2_decrypt(orig)
	pd, e2 := fl2_decrypt(b.out[:])
	// (the list's patch copies only 32 bytes of the game's: a changed list shows here, not in vcdiff_apply)
	if e1 != "" {log_line(t, mp_changed_why(lp, e1)); return 0, false}
	if e2 != "" {logf(t, "The patched %s voices' file list cannot be read (%s): the Mega Patch's archive is damaged or of another kind -- download it again.", what, e2); return 0, false}
	ol, pl: Fl2_List
	if e := fl2_parse(od, &ol); e != "" {log_line(t, mp_changed_why(lp, e)); return 0, false}
	if e := fl2_parse(pd, &pl); e != "" {logf(t, "The patched %s voices' file list cannot be read (%s): the Mega Patch's archive is damaged or of another kind -- download it again.", what, e); return 0, false}
	if len(ol.entries) != len(pl.entries) {log_line(t, mp_changed_why(lp, fmt.tprintf("it lists %d files, the patch expects %d", len(ol.entries), len(pl.entries)))); return 0, false}
	// its entries, by where they are in the patched archive
	ents := make([dynamic]Mp_Ent, context.temp_allocator)
	for e, i in pl.entries {
		o := ol.entries[i]
		if e.code != o.code {log_line(t, mp_changed_why(lp, "its files are not the ones the patch expects")); return 0, false}
		if e.csize == 0 {continue}
		meta := e.size != o.size || e.csize != o.csize || e.path != o.path
		append(&ents, Mp_Ent{lo = e.pos * 2048, hi = e.pos * 2048 + e.csize, olo = o.pos * 2048, idx = i, take = meta})
	}
	slice.sort_by(ents[:], proc(a, b: Mp_Ent) -> bool {return a.lo < b.lo})
	src, serr := os.open(ap)
	if serr != nil {logf(t, "Cannot open %s: %s.", ap, os.error_string(serr)); return 0, false}
	defer os.close(src)
	c := Mp_Ctx{t = t, src = src, ents = ents[:], pass = 1, what = what}
	defer delete(c.cmp)
	for e in ents {c.total = max(c.total, e.hi)}
	c.base, c.span = f32(ri) * 0.5, 0.45
	ard :: proc(pos: u64, buf: []u8, data: rawptr) -> bool {return read_full_at((^Mp_Ctx)(data).src, buf, i64(pos))}
	aem :: proc(pos: u64, w: []u8, data: rawptr) -> bool {
		c := (^Mp_Ctx)(data)
		end := pos + u64(len(w))
		for c.cur < len(c.ents) && c.ents[c.cur].hi <= pos {c.cur += 1}
		for k := c.cur; k < len(c.ents) && c.ents[k].lo < end; k += 1 {
			e := &c.ents[k]
			lo, hi := max(e.lo, pos), min(e.hi, end)
			if lo >= hi {continue}
			seg := w[lo - pos:hi - pos]
			if e.take {append(&e.data, ..seg); continue}
			if c.pass != 1 || e.differs {continue}
			resize(&c.cmp, len(seg))
			if !read_full_at(c.src, c.cmp[:], i64(e.olo + (lo - e.lo))) || !bytes.equal(c.cmp[:], seg) {e.differs = true}
		}
		if time.tick_since(c.last) > 200 * time.Millisecond {
			c.last = time.tick_now()
			set_status(c.t, c.base + c.span * f32(f64(end) / f64(max(c.total, 1))), "Mega Patch (DLC): %s the %s voices' archive, %d%%", c.pass == 1 ? "checking" : "reading", c.what, int(100 * f64(end) / f64(max(c.total, 1))))
		}
		return !cancelled(c.t)
	}
	if e := vcdiff_apply(xi, ard, aem, &c); e != "" {
		if cancelled(t) {logf(t, "Stopped.")} else {log_line(t, mp_apply_why(ap, e))}
		return 0, false
	}
	// (the same size and path, other bytes: taken too -- the build stamp excepted; read in a second pass)
	again := false
	for &e in ents {
		if !e.differs || e.take {continue}
		p := pl.entries[e.idx].path
		if p == MP_STAMP {continue}
		logf(t, "(The patch also changes %s: taken.)", p)
		e.take = true
		again = true
	}
	if again {
		c.pass, c.cur = 2, 0
		for &e in ents {if e.take {clear(&e.data)}}
		if e := vcdiff_apply(xi, ard, aem, &c); e != "" {
			if cancelled(t) {logf(t, "Stopped.")} else {log_line(t, mp_apply_why(ap, e))}
			return 0, false
		}
	}
	pack := make([dynamic]u8, context.allocator)
	defer delete(pack)
	idx := strings.builder_make(context.temp_allocator)
	n := 0
	for &e in ents {
		defer delete(e.data)
		if !e.take {continue}
		pe := pl.entries[e.idx]
		if u64(len(e.data)) != pe.csize {logf(t, "The patched archive is cut short at %s.", pe.path); return 0, false}
		fmt.sbprintf(&idx, "%08x %x %x %x %s\n", pe.code, pe.size, pe.csize, len(pack), pe.path)
		append(&pack, ..e.data[:])
		n += 1
	}
	if n == 0 {logf(t, "The patch changes nothing in the %s voices' archive.", what); return 0, false}
	for f in ([2]struct {name: string, data: []u8}{{fmt.tprintf("dlc_img_%s.bin", r), pack[:]}, {fmt.tprintf("dlc_img_%s.txt", r), idx.buf[:]}}) {
		if err := os.write_entire_file(pjoin({work, f.name}, context.temp_allocator), f.data); err != nil {
			logf(t, "Cannot write %s in %s: %s.", f.name, work, os.error_string(err))
			return 0, false
		}
	}
	logf(t, "Mega Patch (DLC): %d DLC files for the %s voices.", n, what)
	return n, true
}

// ---------------------------------------------------------------------------------------------- the game's files

Mp_Change :: struct {
	code:        u32,
	by_code:     bool, // (else by path)
	path:        string,
	size, csize: u64,
	data:        []u8,
	alias:       string, // (set: the entry pointed at this other entry's data as the archive has it -- nothing appended; rando.odin's music)
}

// the file the game opens for alba_data/<rel>: HD Textures' copy when hd and it has one, else the install's
mp_game_file :: proc(rel: string, hd: bool) -> string {
	if hd {
		if d := hd_dir(); d != "" {if p := pjoin({d, rel}, context.temp_allocator); file_exists(p) {return p}}
	}
	return pjoin({settings.game_dir, "alba_data", rel}, context.temp_allocator)
}
// the voice set the game plays with, as its archives' letter: "c" (Japanese) with Voice = Japanese, or when the install
// has no "u" set (an Asian edition with only the Japanese one, as XIII's: 2026-12-03 player report there); else "u"
voice_region :: proc() -> string {
	if settings.voice_jp {return "c"}
	return file_exists(mp_game_file("sys/filelistu.win32.bin", mp_hd_active())) ? "u" : "c"
}
// (HD Textures' copies in use: as hd_cfg_line has it)
mp_hd_active :: proc() -> bool {return (settings.hd_on || hd_discarded()) && hd_dir() != ""}

mp_file_key :: proc(b: ^strings.Builder, p: string) {
	fi, err := os.stat(p, context.temp_allocator)
	if err != nil {fmt.sbprintf(b, "%s -\n", p); return}
	fmt.sbprintf(b, "%s %d %d\n", p, fi.size, time.to_unix_nanoseconds(fi.modification_time))
}

// dir made for the game's archives (removed when off): true when the .cfg is to name it. hd: HD Textures' copies as
// the base (this computer's game). log: what happened.
mp_make :: proc(dir: string, hd: bool, log: ^strings.Builder) -> bool {
	manifest := pjoin({dir, "xrc_mods.txt"}, context.temp_allocator)
	keyf := pjoin({dir, "xrc_mods.key"}, context.temp_allocator)
	mp_on := settings.megapatch && mp_ready()
	_, tl_on := tl_chosen() // (Features & Mods > Language > Translation: translation.odin, translation_alba.odin)
	rando_on := rando_any(settings) // (Features & Mods > Randomizer: white_scr's tables, rando.odin)
	kz_on := kz_active() // (Kaizo, dev launchers only: <data>/kaizo's tables, kaizo.odin)
	sc_on := serah_active() // (Serah Sculpting: the models Apply Sculpting made, serah.odin)
	if !rando_on {rando_spoiler_write(dir, "")}
	if (!mp_on && !tl_on && !rando_on && !kz_on && !sc_on) || settings.game_dir == "" {_ = os.remove(manifest); _ = os.remove(keyf); return false}
	src := mp_src_dir()
	Pair :: struct {list, arc: string, scr: bool, r: string, mp: bool}
	pairs := make([dynamic]Pair, context.temp_allocator)
	key := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&key, "megapatch 2 hd %v mp %v\n", hd, mp_on)
	tl_cache_key(&key)
	fmt.sbprintf(&key, "rando %d %s\n", RANDO_VERSION, rando_on ? rando_text(settings) : "off")
	if kz_on {kz_cache_key(&key)}
	if sc_on {serah_cache_key(&key)}
	for r in ([2]string{"u", "c"}) {
		for scr in ([2]bool{false, true}) {
			list_rel := fmt.tprintf(scr ? "sys/filelist_scr%s.win32.bin" : "sys/filelist%s.win32.bin", r)
			arc_rel := fmt.tprintf(scr ? "sys/white_scr%s.win32.bin" : "sys/white_img%s.win32.bin", r)
			from := pjoin({src, scr ? "wdbpack.bin" : fmt.tprintf("dlc_img_%s.bin", r)})
			use_mp := mp_on && file_exists(from)
			if (!use_mp && !tl_on && !((rando_on && scr) || kz_on || (sc_on && !scr))) || !file_exists(mp_game_file(list_rel, hd)) || !file_exists(mp_game_file(arc_rel, hd)) {continue}
			append(&pairs, Pair{list_rel, arc_rel, scr, r, use_mp})
			mp_file_key(&key, mp_game_file(list_rel, hd))
			mp_file_key(&key, mp_game_file(arc_rel, hd))
			if use_mp {mp_file_key(&key, from)}
		}
	}
	if len(pairs) == 0 {_ = os.remove(manifest); _ = os.remove(keyf); return false}
	if old, err := os.read_entire_file(keyf, context.temp_allocator); err == nil && string(old) == strings.to_string(key) && file_exists(manifest) {return true}
	_ = os.remove(manifest)
	_ = os.remove(keyf)
	m := strings.builder_make(context.temp_allocator)
	tl: Tl_Text
	if tl_on {tl, tl_on = tl_load(log)}
	rando_spoil = strings.builder_make(context.temp_allocator)
	rando_spoiled = false
	for p in pairs {
		changes := make([dynamic]Mp_Change, context.temp_allocator)
		if !p.mp {
		} else if p.scr {
			data, err := os.read_entire_file(pjoin({src, "wdbpack.bin"}), context.temp_allocator)
			if err != nil {fmt.sbprintf(log, "Mega Patch (DLC): cannot read its wdbpack.bin: import the ZIP again\n"); return false}
			append(&changes, Mp_Change{path = MP_WDB, size = u64(len(data)), csize = u64(len(data)), data = data}) // (stored as it is: as the game's own uncompressed entries)
		} else {
			idx, ierr := os.read_entire_file(pjoin({src, fmt.tprintf("dlc_img_%s.txt", p.r)}), context.temp_allocator)
			pack, perr := os.read_entire_file(pjoin({src, fmt.tprintf("dlc_img_%s.bin", p.r)}), context.temp_allocator)
			if ierr != nil || perr != nil {fmt.sbprintf(log, "Mega Patch (DLC): its files cannot be read: import the ZIP again\n"); return false}
			for l in strings.split_lines(string(idx), context.temp_allocator) {
				f := strings.split_n(l, " ", 5, context.temp_allocator)
				if len(f) != 5 {continue}
				code, ok1 := strconv.parse_u64_of_base(f[0], 16)
				size, ok2 := strconv.parse_u64_of_base(f[1], 16)
				csize, ok3 := strconv.parse_u64_of_base(f[2], 16)
				at, ok4 := strconv.parse_u64_of_base(f[3], 16)
				if !ok1 || !ok2 || !ok3 || !ok4 || at + csize > u64(len(pack)) {fmt.sbprintf(log, "Mega Patch (DLC): its files are damaged: import the ZIP again\n"); return false}
				append(&changes, Mp_Change{code = u32(code), by_code = true, path = f[4], size = size, csize = csize, data = pack[at:][:csize]})
			}
		}
		if tl_on && !tl_mp_changes(log, &tl, p.list, p.arc, hd, &changes) {return false}
		if rando_on && p.scr && !rando_mp_changes(log, p.list, p.arc, hd, &changes) {return false}
		if kz_on && !kz_mp_changes(log, p.list, p.arc, hd, &changes) {return false}
		if sc_on && !p.scr && !serah_mp_changes(log, &changes) {return false}
		if len(changes) == 0 {continue}
		if !mp_archive(log, &m, dir, p.list, p.arc, hd, changes[:]) {return false}
	}
	if rando_on {rando_spoiler_write(dir, strings.to_string(rando_spoil))}
	if strings.builder_len(m) == 0 {return false}
	if os.write_entire_file(manifest, m.buf[:]) != nil {fmt.sbprintf(log, "Mega Patch (DLC): cannot write in %s\n", dir); return false}
	_ = os.write_entire_file(keyf, key.buf[:])
	return true
}

// one archive's filelist (the changes' entries pointing past the archive's end) and .xrcext (their bytes)
@(private = "file")
mp_archive :: proc(log, m: ^strings.Builder, dir, list_rel, arc_rel: string, hd: bool, changes: []Mp_Change) -> bool {
	lp, ap := mp_game_file(list_rel, hd), mp_game_file(arc_rel, hd)
	raw, rerr := os.read_entire_file(lp, context.temp_allocator)
	if rerr != nil {fmt.sbprintf(log, "Mega Patch (DLC): cannot read %s\n", lp); return false}
	dec, derr := fl2_decrypt(raw)
	l: Fl2_List
	if derr == "" {derr = fl2_parse(dec, &l)}
	if derr != "" {fmt.sbprintf(log, "Mega Patch (DLC): %s: %s\n", lp, derr); return false}
	fi, serr := os.stat(ap, context.temp_allocator)
	if serr != nil {fmt.sbprintf(log, "Mega Patch (DLC): cannot open %s\n", ap); return false}
	base := u64(fi.size)
	// (an archive need not end on a 2048-byte sector: HD Textures' white_img, into which ff13tool -i appends each zone's
	// filelist, does not -- the Console DLC was then left out without a word, 2026-12-03 issue #16. The first new entry
	// starts at the next sector (the padding below); the game reads the archive up to base, the .xrcext after it.)
	ext := make([dynamic]u8, context.temp_allocator)
	append(&ext, ..transmute([]u8)string("XRCEXT01"))
	for k in 0 ..< 8 {append(&ext, u8(base >> uint(8 * k)))}
	orig := slice.clone(l.entries, context.temp_allocator) // (an alias's data: where the archive has it)
	for ch in changes {
		if ch.alias != "" {
			from, to := -1, -1
			for e, k in orig {
				if e.path == ch.alias {from = k}
				if e.path == ch.path {to = k}
			}
			if from < 0 || to < 0 {fmt.sbprintf(log, "Randomizer: %s has no entry %s or %s\n", lp, ch.path, ch.alias); return false}
			l.entries[to].pos, l.entries[to].size, l.entries[to].csize = orig[from].pos, orig[from].size, orig[from].csize
			continue
		}
		found := false
		for &e in l.entries {
			if ch.by_code ? e.code != ch.code : e.path != ch.path {continue}
			for (u64(len(ext) - 16) + base) % 0x800 != 0 {append(&ext, 0)}
			e.pos = (u64(len(ext) - 16) + base) / 0x800
			e.size, e.csize, e.path = ch.size, ch.csize, ch.path
			found = true
			break
		}
		if !found {fmt.sbprintf(log, "Mega Patch (DLC) / translation: %s has no entry %s (%08x): not the game's\n", lp, ch.path, ch.code); return false}
		append(&ext, ..ch.data)
	}
	nl, berr := fl2_build(&l)
	if berr != "" {fmt.sbprintf(log, "Mega Patch (DLC): %s: %s\n", lp, berr); return false}
	enc := fl2_encrypt(nl)
	defer delete(enc)
	if sd := pjoin({dir, "sys"}, context.temp_allocator); !make_dirs(sd) {fmt.sbprintf(log, "Mega Patch (DLC): cannot make %s\n", sd); return false}
	if os.write_entire_file(pjoin({dir, list_rel}, context.temp_allocator), enc) != nil ||
	   os.write_entire_file(pjoin({dir, fmt.tprintf("%s.xrcext", arc_rel)}, context.temp_allocator), ext[:]) != nil {
		fmt.sbprintf(log, "Mega Patch (DLC): cannot write in %s\n", dir)
		return false
	}
	fmt.sbprintf(m, "%s %s %d\n", list_rel, arc_rel, base)
	return true
}

// the game-data mods folder is made: the Console DLC on, or a translation chosen
mp_wanted :: proc() -> bool {_, tl := tl_chosen(); return (settings.megapatch && mp_ready()) || tl || rando_any(settings) || kz_active() || serah_active()}

// the .cfg's XRC_MOD_DIR: this computer's game (HD Textures' copies as the base when on); a Linux ARM64 cross build's
// folder: its own mods/ (cross_write_extras makes it: mp_make there, no HD), named relative to the .cfg
mp_cfg_line :: proc(b: ^strings.Builder, spec: Build_Spec) {
	if spec.cross != nil {
		if !spec.cross.android && mp_wanted() {fmt.sbprintf(b, "XRC_MOD_DIR=mods\n")}
		return
	}
	log := strings.builder_make(context.temp_allocator)
	ok := mp_make(mp_out_dir(), mp_hd_active(), &log)
	if strings.builder_len(log) > 0 {fmt.eprint(strings.to_string(log))}
	if ok {fmt.sbprintf(b, "XRC_MOD_DIR=%s\n", mp_out_dir())}
	// (why the game-data mods are not applied, for Features & Mods: before, only on stderr, which a player never sees)
	mp_set_error(!ok && mp_wanted() ? strings.trim_space(strings.to_string(log)) : "")
}

// why the last .cfg written has no XRC_MOD_DIR though the Console DLC / a translation / the Randomizer is on ("": it has
// it, or none is on): shown on the Console DLC row
mp_error: string
mp_set_error :: proc(s: string) {
	s := s
	if mp_wanted() && s == "" && !file_exists(pjoin({mp_out_dir(), "xrc_mods.txt"}, context.temp_allocator)) {s = "the game's archives were not found"}
	if s == mp_error {return}
	if mp_error != "" {delete(mp_error)}
	mp_error = s == "" ? "" : strings.clone(s)
}

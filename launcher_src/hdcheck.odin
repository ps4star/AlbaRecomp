// HD Textures' checks (XIII-2, 2026-12-09 -- a player's "imported, but the game shows the old textures" with both packs):
//   - each archive an FF XIII-2 HD import makes is compared with the game's own one: it must be another file (its size,
//     else its bytes); one the same as the game's is not used (a zone) or fails the import (white_img, its filelist);
//   - a manifest beside them (HD_FILES: each archive's size and fingerprint, and the game's one's) that the launcher's
//     Status row and Verify, and the game itself (hle_kernel32_io.c hd_init), check -- a damaged or half-copied archive
//     is never read in place of the game's;
//   - the filelists' state: the mod's ffxiiicrypt says the same exit code whatever happens (-2), so the file tells
//     (filelist_decrypted);
//   - the GUI mod's hash_database.txt and the textures it names;
//   - and AlbaRecomp.cfg: XRC_HD_DIR there and this folder (written again when it is not).
package launcher

import "core:fmt"
import "core:hash"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:time"
import "core:unicode"
import "core:unicode/utf8"
import "shared:iv_system/ren"

HD_FILES :: "albarecomp_hd_files.txt"

// a file's fingerprint: its size, and FNV-1a 64 over 16 blocks of 64 KB spread over it (the first and the last
// included) -- 1 MB read of a 2 GB archive. Two archives the same size are compared whole (hd_same_bytes).
hd_fp :: proc(path: string) -> (size: i64, fp: u64, ok: bool) {
	f, err := os.open(path)
	if err != nil {return -1, 0, false}
	defer os.close(f)
	fi, serr := os.fstat(f, context.temp_allocator)
	if serr != nil {return -1, 0, false}
	size = fi.size
	BLK :: 64 * 1024
	buf := make([]u8, BLK, context.temp_allocator)
	sz := transmute([8]u8)size
	fp = hash.fnv64a(sz[:])
	for i in 0 ..< 16 {
		off := size <= BLK ? 0 : i64(i) * (size - BLK) / 15
		n := min(i64(BLK), size - off)
		if n <= 0 {break}
		if !read_full_at(f, buf[:n], off) {return size, 0, false}
		fp = hash.fnv64a(buf[:n], fp)
		if size <= BLK {break}
	}
	return size, fp, true
}

// two files of the same size: the same bytes? (read in 4 MB pieces; the first difference ends it)
hd_same_bytes :: proc(t: ^Task, a, b: string) -> (same: bool, ok: bool) {
	fa, ea := os.open(a)
	if ea != nil {return false, false}
	defer os.close(fa)
	fb, eb := os.open(b)
	if eb != nil {return false, false}
	defer os.close(fb)
	sa, _ := os.file_size(fa)
	sb, _ := os.file_size(fb)
	if sa != sb {return false, true}
	N :: 4 << 20
	ba := make([]u8, N)
	defer delete(ba)
	bb := make([]u8, N)
	defer delete(bb)
	for off: i64 = 0; off < sa; off += N {
		if t != nil && cancelled(t) {return false, false}
		n := min(i64(N), sa - off)
		if !read_full_at(fa, ba[:n], off) || !read_full_at(fb, bb[:n], off) {return false, false}
		if string(ba[:n]) != string(bb[:n]) {return false, true}
	}
	return true, true
}

// a filelist as ffxiiicrypt leaves it: decrypted, its table's head reads as one (the chunks' offsets, then the count of
// files: 12 + 8 per file is where the chunk table starts -- 14381 files, 115060, in the English white_img's); encrypted,
// those bytes are noise. ok: false if it is not a filelist at all (shorter than its header).
filelist_decrypted :: proc(path: string) -> (decrypted: bool, ok: bool) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil || len(data) < 0x30 {return false, false}
	size := u64(len(data))
	rd :: proc(b: []u8, o: int) -> u64 {return u64(b[o]) | u64(b[o + 1]) << 8 | u64(b[o + 2]) << 16 | u64(b[o + 3]) << 24}
	o1, o2, n := rd(data, 0x20), rd(data, 0x24), rd(data, 0x28)
	return n > 0 && n < 2_000_000 && o1 >= 12 && o1 <= o2 && o2 <= size, true
}

Hd_File :: struct {
	rel:        string, // "sys/white_imgu.win32.bin"
	size:       i64,
	fp:         u64,
	game_size:  i64, // the game's own one then (-1: none)
	game_fp:    u64,
}

// the manifest's lines ("rel size fp game_size game_fp", hex fingerprints; # comments)
hd_files_read :: proc(dir: string, allocator := context.temp_allocator) -> (list: [dynamic]Hd_File, ok: bool) {
	list = make([dynamic]Hd_File, allocator)
	data, err := os.read_entire_file(pjoin({dir, HD_FILES}, context.temp_allocator), context.temp_allocator)
	if err != nil {return list, false}
	text := string(data)
	for raw in strings.split_lines_iterator(&text) {
		l := strings.trim_space(raw)
		if l == "" || l[0] == '#' {continue}
		w := strings.fields(l, context.temp_allocator)
		if len(w) < 5 {continue}
		f := Hd_File{rel = strings.clone(w[0], allocator)}
		f.size = i64(hd_num(w[1], 10))
		f.fp = u64(hd_num(w[2], 16))
		f.game_size = w[3] == "-" ? -1 : i64(hd_num(w[3], 10))
		f.game_fp = u64(hd_num(w[4], 16))
		append(&list, f)
	}
	return list, true
}
@(private = "file")
hd_num :: proc(s: string, base: u64) -> u64 {
	v: u64 = 0
	for c in s {
		d: u64
		switch c {
		case '0' ..= '9': d = u64(c - '0')
		case 'a' ..= 'f': d = u64(c - 'a' + 10)
		case 'A' ..= 'F': d = u64(c - 'A' + 10)
		case: return v
		}
		if d >= base {return v}
		v = v * base + d
	}
	return v
}
hd_files_text :: proc(files: []Hd_File) -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "# HD archives made by AlbaRecomp's launcher (Features & Mods > HD Textures), each with the game's own one at the time:\n")
	strings.write_string(&b, "# <file> <size> <fingerprint> <game's size or -> <game's fingerprint>. The game reads a file here only if its size is this one.\n")
	for f in files {
		if f.game_size < 0 {fmt.sbprintf(&b, "%s %d %016x - 0\n", f.rel, f.size, f.fp)} else {fmt.sbprintf(&b, "%s %d %016x %d %016x\n", f.rel, f.size, f.fp, f.game_size, f.game_fp)}
	}
	return strings.to_string(b)
}

// every archive in an HD folder (sys/, zone/) checked against the game's own: fingerprints taken, the same as the
// game's found (whole compare when the sizes agree), filelists checked encrypted. drop_same: an archive that is the
// game's is deleted (a zone the import did not change: nothing to read in its place). Returns the list; fatal: a reason
// the folder cannot be used (white_img or its filelist the game's own, a filelist not encrypted).
hd_check_archives :: proc(t: ^Task, dir: string, drop_same: bool, lo, hi: f32) -> (files: [dynamic]Hd_File, fatal: string, problems: int) {
	files = make([dynamic]Hd_File, context.temp_allocator)
	all := make([dynamic]string, context.temp_allocator)
	for sub in ([]string{"sys", "zone"}) {
		fis, _ := os.read_all_directory_by_path(pjoin({dir, sub}, context.temp_allocator), context.temp_allocator)
		for fi in fis {if fi.type != .Directory {append(&all, fmt.tprintf("%s/%s", sub, fi.name))}}
	}
	for rel, i in all {
		if cancelled(t) {return files, "stopped", problems}
		set_status(t, lo + (hi - lo) * f32(i) / f32(max(1, len(all))), "Checking %s against the game's", filepath.base(rel))
		p := pjoin({dir, rel}, context.temp_allocator)
		g := pjoin({settings.game_dir, "alba_data", rel}, context.temp_allocator)
		f := Hd_File{rel = rel, game_size = -1}
		ok: bool
		f.size, f.fp, ok = hd_fp(p)
		if !ok || f.size <= 0 {
			logf(t, "%s cannot be read (or is empty): not used.", rel)
			_ = os.remove(p)
			problems += 1
			if strings.has_prefix(rel, "sys/") {fatal = fmt.tprintf("%s cannot be read", rel)}
			continue
		}
		if file_exists(g) {f.game_size, f.game_fp, _ = hd_fp(g)}
		same := false
		if f.game_size == f.size && f.game_fp == f.fp {
			set_status(t, lo + (hi - lo) * f32(i) / f32(max(1, len(all))), "%s: the game's size -- comparing all of it", filepath.base(rel))
			s, cok := hd_same_bytes(t, p, g)
			same = s || !cok
		}
		lrel := strings.to_lower(rel, context.temp_allocator)
		is_fl := strings.contains(lrel, "filelist")
		if is_fl {
			if dec, fok := filelist_decrypted(p); !fok || dec {
				logf(t, "%s is %s: the game could not read it.", rel, fok ? "not encrypted" : "not a filelist")
				problems += 1
				fatal = fmt.tprintf("%s is not encrypted", rel)
				continue
			}
		}
		if same {
			problems += 1
			if strings.has_prefix(lrel, "sys/") {
				logf(t, "%s is the same as the game's own: the HD textures were not put in.", rel)
				fatal = fmt.tprintf("%s is the game's own", rel)
				continue
			}
			logf(t, "%s is the same as the game's own: not used.", rel)
			if drop_same {_ = os.remove(p)}
			continue
		}
		if f.game_size < 0 {
			logf(t, "%s: %.1f MB (the game's own is not there: discarded)", rel, f64(f.size) / 1e6)
		} else {
			logf(t, "%s: %.1f MB, the game's %.1f MB -- another file (fingerprint %016x, the game's %016x)", rel, f64(f.size) / 1e6, f64(f.game_size) / 1e6, f.fp, f.game_fp)
		}
		append(&files, f)
	}
	return files, fatal, problems
}

// the GUI mod's folder: its hash_database.txt's entries, and how many of the textures they name are not there
hd_gui_check :: proc(tex_dir: string) -> (hashes, missing: int, ok: bool) {
	data, err := os.read_entire_file(pjoin({tex_dir, "hash_database.txt"}, context.temp_allocator), context.temp_allocator)
	if err != nil {return 0, 0, false}
	text := string(data)
	seen := make(map[string]bool, context.temp_allocator)
	for raw in strings.split_lines_iterator(&text) {
		l := strings.trim_space(raw)
		if l == "" || l[0] == '#' {continue}
		i := strings.index_any(l, " \t")
		if i <= 0 {continue}
		name := l[i:]
		if c := strings.index_byte(name, '#'); c >= 0 {name = name[:c]} // (a comment after the name: "bg_floor00043 # BIG TURTLE IN SUNLETH")
		name = strings.trim_space(name)
		if name == "" {continue}
		hashes += 1
		if name in seen {continue}
		seen[name] = true
		if !file_exists(pjoin({tex_dir, strings.concatenate({name, ".dds"}, context.temp_allocator)}, context.temp_allocator)) {missing += 1}
	}
	return hashes, missing, true
}

// the built game's .cfg: its XRC_HD_DIR ("" none); have: there is a .cfg
hd_cfg_dir :: proc() -> (dir: string, have: bool) {
	d, _, h := hd_cfg_dirs()
	return d, h
}
// the built game's .cfg: its XRC_HD_DIR and XRC_HD_GUI_DIR ("" none); have: there is a .cfg
hd_cfg_dirs :: proc() -> (dir, gui: string, have: bool) {
	gdir := game_out_dir()
	if gdir == "" {return "", "", false}
	data, err := os.read_entire_file(pjoin({gdir, GAME_NAME + ".cfg"}, context.temp_allocator), context.temp_allocator)
	if err != nil {return "", "", false}
	text := string(data)
	for raw in strings.split_lines_iterator(&text) {
		l := strings.trim_space(raw)
		if strings.has_prefix(l, "XRC_HD_DIR=") {dir = l[len("XRC_HD_DIR="):]}
		if strings.has_prefix(l, "XRC_HD_GUI_DIR=") {gui = l[len("XRC_HD_GUI_DIR="):]}
	}
	return dir, gui, true
}

// The folders the game reads (2026-12-11): the FF XIII-2 HD archives' (arc) and the 4K GUI textures' (gui) -- this
// launcher's own HD folder (hd_dir's: beside the game, else in its data folder) when it holds that import, else the
// other place of its own, else a folder the game's .cfg names already that still holds it. That last one: an import
// another launcher made -- RecompLauncher starts the launcher with its own data folder, started by itself the launcher
// has another, and both write the one .cfg. Before, each wrote its own folder over the other's: a player with the HD
// archives in one and the GUI textures in the other got one or the other by turns, whichever launcher was opened last
// ("the HD project started working and the HD GUI stopped, nothing updated"). Now each keeps what the .cfg has when it
// has nothing of its own for it, and the GUI textures may be in a folder of their own (XRC_HD_GUI_DIR).
hd_game_dirs :: proc() -> (arc, gui: string) {
	has :: proc(d, marker: string) -> bool {return d != "" && file_exists(pjoin({d, marker}, context.temp_allocator))}
	own0 := settings.game_dir != "" ? pjoin({settings.game_dir, HD_DIR_NAME}, context.temp_allocator) : ""
	own1 := data_path("hd")
	cfg_hd, cfg_gui, _ := hd_cfg_dirs()
	for d in ([]string{own0, own1, cfg_hd}) {if has(d, HD_MARKER) {arc = d; break}}
	for d in ([]string{arc, own0, own1, cfg_gui, cfg_hd}) {if has(d, HD_GUI_MARKER) {gui = d; break}}
	return
}
// the .cfg's lines as they should be: XRC_HD_DIR (the archives' folder, else the GUI textures'), XRC_HD_GUI_DIR (the GUI
// textures' when in another folder)
hd_cfg_want :: proc() -> (dir, gui: string) {
	if !settings.hd_on && !hd_discarded() {return "", ""}
	arc, g := hd_game_dirs()
	dir = arc != "" ? arc : g
	if g != "" && g != dir {gui = g}
	return
}
// a line in <data>/hd_changes.log: what this launcher changed in the game's HD lines, and when (the log the next report
// can be read from -- which launcher, which data folder, flipping what)
hd_note :: proc(f: string, args: ..any) {
	p := data_path("hd_changes.log")
	old, _ := os.read_entire_file(p, context.temp_allocator)
	if len(old) > 256 << 10 {old = old[len(old) - (128 << 10):]} // (kept short: its last half when it grows past 256 KB)
	line := fmt.tprintf("%v  %s (data folder %s, %v)\n", time.now(), fmt.tprintf(f, ..args), data_dir, data_dir_kind)
	_ = os.write_entire_file(p, transmute([]u8)strings.concatenate({string(old), line}, context.temp_allocator))
}

// the .cfg's XRC_HD_DIR (and XRC_HD_GUI_DIR) as they should be (written again if not, the game not running); "" fine,
// else the problem (may_write false: a task runs -- a Build writes the .cfg itself)
hd_cfg_fix :: proc(may_write := true) -> string {
	want, wgui := hd_cfg_want()
	got, ggui, have := hd_cfg_dirs()
	if !have {return ""} // (no game built yet: Build writes it)
	if got == want && ggui == wgui {return ""}
	if sync.atomic_load(&game_running) {return want != "" ? tr("AlbaRecomp.cfg does not point at the HD folder yet: written when the game closes, start it again then") : ""}
	if !may_write {return ""}
	if gdir := game_out_dir(); gdir != "" {_ = write_cfg(gdir)}
	got2, ggui2, _ := hd_cfg_dirs()
	hd_note("AlbaRecomp.cfg: XRC_HD_DIR=%s XRC_HD_GUI_DIR=%s, now XRC_HD_DIR=%s XRC_HD_GUI_DIR=%s%s", got, ggui, got2, ggui2, got2 == want && ggui2 == wgui ? "" : " (NOT written)")
	if got2 == want && ggui2 == wgui {return ""}
	return trf("Cannot write XRC_HD_DIR in %s", pjoin({game_out_dir(), GAME_NAME + ".cfg"}, context.temp_allocator))
}

// ---------------------------------------------------------------------------------------------- Status row
// (looked at again every 5 s, or at once after an import, Verify, Uninstall: hd_status_bump; only sizes -- Verify reads)
@(private = "file")
st_text: string
@(private = "file")
st_color: ren.Color
@(private = "file")
st_at: time.Tick
@(private = "file")
st_gen, st_seen: int
hd_status_bump :: proc() {sync.atomic_add(&st_gen, 1)}

hd_status :: proc() -> (text: string, color: ren.Color) {
	g := sync.atomic_load(&st_gen)
	if st_text != "" && g == st_seen && time.tick_since(st_at) < 5 * time.Second {return st_text, st_color}
	st_seen = g
	st_at = time.tick_now()
	text, color = hd_status_now()
	delete(st_text)
	st_text = strings.clone(text)
	st_color = color
	return st_text, st_color
}

@(private = "file")
hd_status_now :: proc() -> (string, ren.Color) {
	d := hd_dir()
	if d == "" {return "No HD mod imported", DIM}
	proj := hd_project_ready()
	gui := hd_gui_ready()
	probs := make([dynamic]string, context.temp_allocator)
	good := make([dynamic]string, context.temp_allocator)
	if proj {
		files, mok := hd_files_read(d)
		if !mok {
			append(&probs, tr("the FF XIII-2 HD archives were never checked: press Verify"))
		} else {
			bad, changed, zones := 0, 0, 0
			wimg := false
			for f in files {
				fi, err := os.stat(pjoin({d, f.rel}, context.temp_allocator), context.temp_allocator)
				if err != nil || fi.size != f.size {bad += 1; continue}
				if gi, gerr := os.stat(pjoin({settings.game_dir, "alba_data", f.rel}, context.temp_allocator), context.temp_allocator); gerr == nil && f.game_size >= 0 && gi.size != f.game_size {changed += 1}
				if strings.has_prefix(f.rel, "zone/") {zones += 1}
				if strings.contains(strings.to_lower(f.rel, context.temp_allocator), "white_img") {wimg = true}
			}
			if bad > 0 {append(&probs, bad == 1 ? tr("1 HD archive is missing or damaged: Import ZIP Again") : trf("%d HD archives are missing or damaged: Import ZIP Again", bad))}
			if changed > 0 {append(&probs, tr("the game's own archives changed since the import (an update or another mod): Import ZIP Again"))}
			if len(files) == 0 {append(&probs, tr("no HD archive is left: Import ZIP Again"))}
			if bad == 0 && len(files) > 0 {append(&good, wimg ? trf("HD archives (white_img and %d zones) checked -- not the game's own", zones) : trf("HD archives (%d zones) checked -- not the game's own", zones))}
		}
		if !strings.contains(hd_info("region"), hd_voice_region()) {append(&probs, tr("made for the other voices: these voices read the game's own archives"))}
	}
	garc, gdir := hd_game_dirs()
	if garc != "" && !path_same(garc, d) {append(&good, trf("the HD archives of another launcher's import (%s)", garc))}
	if gdir != "" && !gui {append(&good, trf("the 4K GUI textures of another launcher's import (%s)", gdir))}
	if gui {
		hashes, missing, gok := hd_gui_check_cached(pjoin({gdir != "" ? gdir : d, "hd_textures"}, context.temp_allocator))
		if !gok || hashes == 0 {append(&probs, tr("the 4K GUI textures' hash_database.txt is missing: Import ZIP Again"))} else {
			append(&good, trf("%d GUI textures", hashes))
			// (the mod's own database names a few it does not have -- 2 in v2.2: those stay the game's; many missing is a damaged folder)
			if missing * 20 > hashes {append(&probs, trf("%d of the GUI textures are missing: Import ZIP Again", missing))}
		}
	}
	if p := hd_cfg_fix(!sync.atomic_load(&task.running)); p != "" {append(&probs, p)} // (translated there)
	if !settings.hd_on && !hd_discarded() {
		if len(probs) > 0 {return strings.join(probs[:], "; "), WARN}
		return "HD Textures is Off: the game uses its own textures", DIM
	}
	if len(probs) > 0 {
		s := strings.join(probs[:], "; ")
		// (its first letter a capital: a whole character -- not a byte of a Cyrillic or accented one -- and only a lowercase one)
		r, n := utf8.decode_rune_in_string(s)
		return strings.concatenate({utf8.runes_to_string({unicode.to_upper(r)}, context.temp_allocator), s[n:]}, context.temp_allocator), WARN
	}
	_, have := hd_cfg_dir()
	return trf("OK: %s; %s", strings.join(good[:], ", "), have ? tr("the game reads them (XRC_HD_DIR in AlbaRecomp.cfg)") : tr("Build to use them")), GOOD
}

// (the GUI check reads its hash_database.txt and looks for each texture: kept until the folder's marker changes)
@(private = "file")
gc_key: string
@(private = "file")
gc_h, gc_m: int
@(private = "file")
gc_ok: bool
@(private = "file")
hd_gui_check_cached :: proc(tex: string) -> (int, int, bool) {
	key := tex
	if fi, err := os.stat(pjoin({filepath.dir(tex), HD_GUI_MARKER}, context.temp_allocator), context.temp_allocator); err == nil {key = fmt.tprintf("%s|%v|%d", tex, fi.modification_time, sync.atomic_load(&st_gen))}
	if key != gc_key {
		delete(gc_key)
		gc_key = strings.clone(key)
		gc_h, gc_m, gc_ok = hd_gui_check(tex)
	}
	return gc_h, gc_m, gc_ok
}

// ---------------------------------------------------------------------------------------------- Verify
// every HD archive read against the manifest and compared with the game's own again (a manifest written for an import
// made before these checks), the GUI textures looked for, the .cfg put right. (--hd-verify: the same, no window)
hd_verify_task :: proc(t: ^Task) {
	defer hd_status_bump()
	d := hd_dir()
	if d == "" {log_line(t, "No HD mod is imported."); t.failed = true; return}
	logf(t, "Checking the HD folder %s", d)
	problems := 0
	if hd_project_ready() {
		old, had := hd_files_read(d)
		files, fatal, p := hd_check_archives(t, d, false, 0, 0.8)
		if cancelled(t) {return}
		problems += p
		if had {
			for o in old {
				found := false
				for f in files {
					if f.rel != o.rel {continue}
					found = true
					if f.size != o.size || f.fp != o.fp {logf(t, "%s is not the file the import made (%d bytes, made %d): Import ZIP Again.", o.rel, f.size, o.size); problems += 1}
					if o.game_size >= 0 && f.game_size >= 0 && (f.game_size != o.game_size || f.game_fp != o.game_fp) {logf(t, "The game's own %s changed since the import: Import ZIP Again.", o.rel); problems += 1}
				}
				if !found {logf(t, "%s is missing: Import ZIP Again.", o.rel); problems += 1}
			}
		} else if fatal == "" {
			if os.write_entire_file(pjoin({d, HD_FILES}, context.temp_allocator), transmute([]u8)hd_files_text(files[:])) == nil {logf(t, "Wrote %s (the import was made before these checks).", HD_FILES)}
		}
		if fatal != "" {logf(t, "The FF XIII-2 HD archives cannot be used (%s): Import ZIP Again.", fatal)}
		if !strings.contains(hd_info("region"), hd_voice_region()) {logf(t, "Made for the %s voices: with the voices chosen the game reads its own archives.", hd_info("region") == "c" ? "Japanese" : "English"); problems += 1}
	}
	if hd_gui_ready() {
		set_status(t, 0.85, "Checking the 4K GUI textures")
		h, m, ok := hd_gui_check(pjoin({d, "hd_textures"}, context.temp_allocator))
		if !ok || h == 0 {log_line(t, "The 4K GUI textures' hash_database.txt is missing or empty: Import ZIP Again."); problems += 1} else {
			logf(t, "4K GUI: %d textures in hash_database.txt%s", h, m > 0 ? fmt.tprintf(", %d of them not there (the mod's database names a few it does not have: those stay the game's)", m) : ", all there")
			if m * 20 > h {problems += 1}
		}
	}
	set_status(t, 0.95, "Checking %s.cfg", GAME_NAME)
	{
		arc, gui := hd_game_dirs()
		logf(t, "This launcher's data folder: %s (%v). The HD archives the game should read: %s; the 4K GUI textures: %s.", data_dir, data_dir_kind, arc != "" ? arc : "none", gui != "" ? gui : "none")
	}
	if p := hd_cfg_fix(); p != "" {log_line(t, p); problems += 1} else if got, ggui, have := hd_cfg_dirs(); have {
		logf(t, "%s.cfg: %s", GAME_NAME, got != "" ? fmt.tprintf("XRC_HD_DIR=%s (the game reads the HD files from there)", got) : "HD Textures Off")
		if ggui != "" {logf(t, "%s.cfg: XRC_HD_GUI_DIR=%s (the 4K GUI textures from there)", GAME_NAME, ggui)}
	} else {log_line(t, "No game built yet: Build writes XRC_HD_DIR into its .cfg.")}
	if problems > 0 {
		if problems == 1 {log_line(t, tr("1 problem (above)."))} else {logf(t, "%d problems (above).", problems)}
		t.failed = true
		set_status(t, 1, "Problems found")
		return
	}
	log_line(t, "HD Textures checked: no problem.")
	set_status(t, 1, "Checked")
}

// after an import: the built game's .cfg written again and read back -- XRC_HD_DIR must be the HD folder now
hd_import_done :: proc(t: ^Task) {
	hd_status_bump()
	gdir := game_out_dir()
	cfgp := pjoin({gdir, GAME_NAME + ".cfg"}, context.temp_allocator)
	if gdir == "" || !file_exists(cfgp) {log_line(t, "No game built yet: Build (Home) makes it, and its .cfg points at the HD folder."); return}
	_ = write_cfg(gdir)
	if sync.atomic_load(&game_running) {log_line(t, "The game is running: its .cfg is written when it closes -- start it again then."); return}
	got, _ := hd_cfg_dir()
	if want, _ := hd_cfg_want(); got == want && got != "" {logf(t, "%s: XRC_HD_DIR=%s -- the game reads the HD files from there.", cfgp, got)} else {logf(t, "%s does not point at the HD folder %s (XRC_HD_DIR=%s): press Build.", cfgp, want, got)}
}

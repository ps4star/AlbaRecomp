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

// the ZIP has the Console Content Patch: its archive xdeltas and its wdbpack.bin
mp_is_mod :: proc(entries: []Zip_Entry) -> bool {
	x, w := false, false
	for e in entries {
		l := strings.to_lower(e.name, context.temp_allocator)
		if strings.has_suffix(l, "white_imgu.win32.xdelta") || strings.has_suffix(l, "white_imgc.win32.xdelta") {x = true}
		if strings.has_suffix(l, MP_WDB) {w = true}
	}
	return x && w
}

@(private = "file")
mp_find :: proc(entries: []Zip_Entry, suffix: string, prefix := "") -> (Zip_Entry, bool) {
	for e in entries {
		l := strings.to_lower(e.name, context.temp_allocator)
		if strings.has_suffix(l, suffix) && strings.has_prefix(l, prefix) {return e, true}
	}
	return {}, false
}

// ---------------------------------------------------------------------------------------------- import

mp_import :: proc(t: ^Task, path: string, f: ^os.File, entries: []Zip_Entry) {
	sync.atomic_store(&mp_running, true)
	defer sync.atomic_store(&mp_running, false)
	set_status(t, 0, "Mega Patch (DLC): reading %s", filepath.base(path))
	if settings.game_dir == "" {logf(t, "Choose the game's folder first (Home)."); t.failed = true; return}
	dest := mp_src_dir()
	work := pjoin({dest, "work"})
	clear_dir(work)
	if !make_dirs(work) {logf(t, "Cannot make %s.", work); t.failed = true; return}
	defer clear_dir(work)
	// (the patch's folder: the one its xdeltas' Patch/ is in -- the wdbpack.bin there, not another mod's)
	x0, _ := mp_find(entries, "white_imgu.win32.xdelta")
	if x0.name == "" {x0, _ = mp_find(entries, "white_imgc.win32.xdelta")}
	root := strings.to_lower(filepath.dir(filepath.dir(x0.name)), context.temp_allocator)
	wdb, has_wdb := mp_find(entries, MP_WDB, root)
	if !has_wdb {wdb, has_wdb = mp_find(entries, MP_WDB)}
	if !has_wdb || !zip_extract(f, wdb, pjoin({work, "wdbpack.bin"})) {logf(t, "Cannot unpack %s from the ZIP: %s.", MP_WDB, zip_why()); t.failed = true; return}
	regions := make([dynamic]string, context.temp_allocator)
	total := 0
	for r, ri in ([2]string{"u", "c"}) {
		lp := pjoin({settings.game_dir, "alba_data", "sys", fmt.tprintf("filelist%s.win32.bin", r)})
		ap := pjoin({settings.game_dir, "alba_data", "sys", fmt.tprintf("white_img%s.win32.bin", r)})
		if !file_exists(lp) || !file_exists(ap) {continue} // (a region the game does not have)
		xl, ok1 := mp_find(entries, fmt.tprintf("filelist%s.win32.xdelta", r), root)
		xi, ok2 := mp_find(entries, fmt.tprintf("white_img%s.win32.xdelta", r), root)
		if !ok1 || !ok2 {logf(t, "The ZIP has no patch for the %s voices' archive: skipped.", r == "u" ? "English" : "Japanese"); continue}
		xlp, xip := pjoin({work, filepath.base(xl.name)}), pjoin({work, filepath.base(xi.name)})
		if !zip_extract(f, xl, xlp) || !zip_extract(f, xi, xip) {logf(t, "Cannot unpack the patch from the ZIP: %s.", zip_why()); t.failed = true; return}
		n, ok := mp_region(t, r, ri, lp, ap, xlp, xip, work)
		if !ok {t.failed = true; return}
		_ = os.remove(xlp); _ = os.remove(xip)
		append(&regions, r)
		total += n
	}
	if len(regions) == 0 {logf(t, "No archive of the game's (alba_data/sys/white_imgu or white_imgc) to take the DLC for: is the game's folder right?"); t.failed = true; return}
	// (the new import in place of the old one, whole)
	for name in ([?]string{"dlc_img_u.bin", "dlc_img_u.txt", "dlc_img_c.bin", "dlc_img_c.txt", "wdbpack.bin", MP_MARKER}) {_ = os.remove(pjoin({dest, name}))}
	for name in ([?]string{"dlc_img_u.bin", "dlc_img_u.txt", "dlc_img_c.bin", "dlc_img_c.txt", "wdbpack.bin"}) {
		if file_exists(pjoin({work, name})) && os.rename(pjoin({work, name}), pjoin({dest, name})) != nil {logf(t, "Cannot write in %s.", dest); t.failed = true; return}
	}
	marker := fmt.tprintf("zip=%s\nregions=%s\nentries=%d\n", filepath.base(path), strings.join(regions[:], ",", context.temp_allocator), total)
	if os.write_entire_file(pjoin({dest, MP_MARKER}), transmute([]u8)marker) != nil {logf(t, "Cannot write in %s.", dest); t.failed = true; return}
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

// one region's DLC entries: the patched list and archive (the xdeltas, applied to the install's) against the install's;
// they go to work/dlc_img_<r>.bin + .txt. Returns how many.
@(private = "file")
mp_region :: proc(t: ^Task, r: string, ri: int, lp, ap, xlp, xip, work: string) -> (int, bool) {
	what := r == "u" ? "English" : "Japanese"
	orig, oerr := os.read_entire_file(lp, context.temp_allocator)
	xl, xerr := os.read_entire_file(xlp, context.temp_allocator)
	if oerr != nil || xerr != nil {logf(t, "Cannot read %s.", oerr != nil ? lp : xlp); return 0, false}
	// the patched list
	Buf :: struct {src: []u8, out: [dynamic]u8}
	b := Buf{src = orig, out = make([dynamic]u8, context.temp_allocator)}
	rd :: proc(pos: u64, buf: []u8, data: rawptr) -> bool {b := (^Buf)(data); if pos + u64(len(buf)) > u64(len(b.src)) {return false}; copy(buf, b.src[pos:]); return true}
	em :: proc(pos: u64, w: []u8, data: rawptr) -> bool {b := (^Buf)(data); append(&b.out, ..w); return true}
	if e := vcdiff_apply(xl, rd, em, &b); e != "" {logf(t, "The %s voices' file list (%s) does not take the patch: %s.", what, lp, e); return 0, false}
	od, e1 := fl2_decrypt(orig)
	pd, e2 := fl2_decrypt(b.out[:])
	if e1 != "" || e2 != "" {logf(t, "The %s voices' file list cannot be read: %s.", what, e1 != "" ? e1 : e2); return 0, false}
	ol, pl: Fl2_List
	if e := fl2_parse(od, &ol); e != "" {logf(t, "%s: %s.", lp, e); return 0, false}
	if e := fl2_parse(pd, &pl); e != "" {logf(t, "The patched file list: %s.", e); return 0, false}
	if len(ol.entries) != len(pl.entries) {logf(t, "The patched file list has %d entries, the game's %d: not the patch this launcher knows (2.0.1).", len(pl.entries), len(ol.entries)); return 0, false}
	// its entries, by where they are in the patched archive
	ents := make([dynamic]Mp_Ent, context.temp_allocator)
	for e, i in pl.entries {
		o := ol.entries[i]
		if e.code != o.code {logf(t, "The patched file list's entries are not the game's: not the patch this launcher knows (2.0.1)."); return 0, false}
		if e.csize == 0 {continue}
		meta := e.size != o.size || e.csize != o.csize || e.path != o.path
		append(&ents, Mp_Ent{lo = e.pos * 2048, hi = e.pos * 2048 + e.csize, olo = o.pos * 2048, idx = i, take = meta})
	}
	slice.sort_by(ents[:], proc(a, b: Mp_Ent) -> bool {return a.lo < b.lo})
	xi, ierr := os.read_entire_file(xip, context.allocator)
	if ierr != nil {logf(t, "Cannot read %s.", xip); return 0, false}
	defer delete(xi)
	src, serr := os.open(ap)
	if serr != nil {logf(t, "Cannot open %s.", ap); return 0, false}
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
		if cancelled(t) {logf(t, "Stopped.")} else {logf(t, "The %s voices' archive (%s) does not take the patch: %s.", what, ap, e)}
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
		if e := vcdiff_apply(xi, ard, aem, &c); e != "" {logf(t, "The %s voices' archive: %s.", what, e); return 0, false}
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
	if os.write_entire_file(pjoin({work, fmt.tprintf("dlc_img_%s.bin", r)}), pack[:]) != nil || os.write_entire_file(pjoin({work, fmt.tprintf("dlc_img_%s.txt", r)}), idx.buf[:]) != nil {
		logf(t, "Cannot write in %s.", work)
		return 0, false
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

@(private = "file")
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
	if !rando_on {rando_spoiler_write(dir, "")}
	if (!mp_on && !tl_on && !rando_on) || settings.game_dir == "" {_ = os.remove(manifest); _ = os.remove(keyf); return false}
	src := mp_src_dir()
	Pair :: struct {list, arc: string, scr: bool, r: string, mp: bool}
	pairs := make([dynamic]Pair, context.temp_allocator)
	key := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&key, "megapatch 2 hd %v mp %v\n", hd, mp_on)
	tl_cache_key(&key)
	fmt.sbprintf(&key, "rando %d %s\n", RANDO_VERSION, rando_on ? rando_text(settings) : "off")
	for r in ([2]string{"u", "c"}) {
		for scr in ([2]bool{false, true}) {
			list_rel := fmt.tprintf(scr ? "sys/filelist_scr%s.win32.bin" : "sys/filelist%s.win32.bin", r)
			arc_rel := fmt.tprintf(scr ? "sys/white_scr%s.win32.bin" : "sys/white_img%s.win32.bin", r)
			from := pjoin({src, scr ? "wdbpack.bin" : fmt.tprintf("dlc_img_%s.bin", r)})
			use_mp := mp_on && file_exists(from)
			if (!use_mp && !tl_on && !(rando_on && scr)) || !file_exists(mp_game_file(list_rel, hd)) || !file_exists(mp_game_file(arc_rel, hd)) {continue}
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
mp_wanted :: proc() -> bool {_, tl := tl_chosen(); return (settings.megapatch && mp_ready()) || tl || rando_any(settings)}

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

// translation_alba.odin -- translation packs (translation.odin), what is XIII-2's: the languages, where its text is, and
// the compile into the game-data mods (megapatch.odin mp_make: one folder, one XRC_MOD_DIR, with the Console DLC).
// XIII-2's text: every region's sys/white_scr<r>.win32.bin (r = u, c), listed by the encrypted sys/filelist_scr<r>
// (filelist2.odin): txtres/<kind>/<name>/txtres_<lang>.ztr, the same .ztr as XIII's (2026-12-01: all 423 English files
// read). No zone archives of text, as XIII has. The compiled files are stored (not compressed: size = csize), as the
// game's own uncompressed entries.
package launcher

import "core:compress/deflate"
import "core:fmt"
import "core:os"
import "core:strings"

TL_GAME :: "FF13-2"
TL_TITLE :: "FINAL FANTASY XIII-2"
// the languages a pack can replace (the western five: a pack's text is drawn with the western font sheet; the Japanese, Korean and
// Traditional Chinese text -- features.odin subtitle_choices -- have their own glyph sheets, which a pack cannot extend)
// and the files' suffix (as XIII's: jp us uk it gr fr sp ru kr ck ch)
TL_LANGS :: [5][2]string{{"english", "us"}, {"french", "fr"}, {"german", "gr"}, {"italian", "it"}, {"spanish", "sp"}}

// an archive's list (decrypted, parsed) and the archive
@(private = "file")
tl_list :: proc(list_rel: string, hd: bool) -> (l: Fl2_List, ap: string, why: string) {
	lp := mp_game_file(list_rel, hd)
	raw, rerr := os.read_entire_file(lp, context.temp_allocator)
	if rerr != nil {return {}, "", fmt.tprintf("cannot read %s", lp)}
	dec, derr := fl2_decrypt(raw)
	if derr == "" {derr = fl2_parse(dec, &l)}
	if derr != "" {return {}, "", fmt.tprintf("%s: %s", lp, derr)}
	return l, "", ""
}
// an entry's bytes (unpacked)
@(private = "file")
tl_entry :: proc(f: ^os.File, e: Fl2_Entry) -> (data: []u8, ok: bool) {
	if e.csize > 64 << 20 || e.size > 64 << 20 {return}
	buf := make([]u8, int(e.csize), context.temp_allocator)
	n, err := os.read_at(f, buf, i64(e.pos) * 0x800)
	if err != nil || n != len(buf) {return}
	if e.size == e.csize {return buf, true}
	out := make([dynamic]u8, context.temp_allocator)
	if deflate.inflate_zlib_from_bytes(&out, buf, int(e.size)) != nil || len(out) != int(e.size) {return}
	return out[:], true
}

// every text file of the language (Export Text)
tl_each_text :: proc(t: ^Task, sfx: string, x: ^Tl_Export) {
	hd := mp_hd_active()
	for r in ([2]string{"u", "c"}) {
		list_rel, arc_rel := fmt.tprintf("sys/filelist_scr%s.win32.bin", r), fmt.tprintf("sys/white_scr%s.win32.bin", r)
		if !file_exists(mp_game_file(list_rel, hd)) {continue}
		l, _, why := tl_list(list_rel, hd)
		if why != "" {logf(t, "%s", why); continue}
		f, ferr := os.open(mp_game_file(arc_rel, hd))
		if ferr != nil {continue}
		defer os.close(f)
		for e, k in l.entries {
			if t.failed {return}
			key, ok := tl_text_key(e.path, sfx)
			if !ok || x.seen[key] {continue}
			set_status(t, (f32(k) / f32(max(len(l.entries), 1)) + (r == "c" ? 1 : 0)) / 2, "Exporting the %s text (%d files)", x.lang, x.n)
			if data, dok := tl_entry(f, e); dok {tl_export_one(x, key, data)}
		}
	}
}

// the changes the chosen pack makes to one archive (its text compiled, its files/ as they are): for mp_archive
tl_mp_changes :: proc(log: ^strings.Builder, tl: ^Tl_Text, list_rel, arc_rel: string, hd: bool, changes: ^[dynamic]Mp_Change) -> bool {
	l, _, why := tl_list(list_rel, hd)
	if why != "" {fmt.sbprintf(log, "translation: %s\n", why); return false}
	f, ferr := os.open(mp_game_file(arc_rel, hd))
	if ferr != nil {fmt.sbprintf(log, "translation: cannot open %s\n", mp_game_file(arc_rel, hd)); return false}
	defer os.close(f)
	n := 0
	for e in l.entries {
		if src, has := tl.files[e.path]; has {
			d, rerr := os.read_entire_file(src, context.temp_allocator)
			if rerr != nil {fmt.sbprintf(log, "translation: cannot read %s\n", src); return false}
			append(changes, Mp_Change{path = e.path, size = u64(len(d)), csize = u64(len(d)), data = d})
			n += 1
			continue
		}
		key, ok := tl_text_key(e.path, tl.sfx)
		if !ok || key not_in tl.text {continue}
		data, dok := tl_entry(f, e)
		if !dok {fmt.sbprintf(log, "translation: cannot read %s from %s\n", e.path, arc_rel); return false}
		nz := tl_compile(tl, e.path, data)
		if nz == nil {continue}
		append(changes, Mp_Change{path = e.path, size = u64(len(nz)), csize = u64(len(nz)), data = nz})
		n += 1
	}
	if n > 0 {fmt.sbprintf(log, "translation %s: %d files in %s\n", tl.pack.name, n, arc_rel)}
	return true
}

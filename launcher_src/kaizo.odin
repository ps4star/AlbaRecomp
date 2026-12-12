// Kaizo (DEV / TESTING ONLY -- 2026-12-11; not in release launchers: only a launcher built with -define:KAIZO=true has
// it, `sh launcher/build.sh windows -define:KAIZO=true`). The XIII-2 side of WhiteRecomp's KAIZO MODE scaffolding:
// enemy stats, abilities, damage, statuses, battle constants and the table-driven AI edited as text, put into the game
// through the same overlay as the Randomizer's (megapatch.odin mp_make: changed tables appended to
// <data>/mods/sys/white_scr*.win32.bin.xrcext, the filelist swapped in) -- the install never changes.
//
//   --kaizo-dump [DIR]   every Kaizo table as text into DIR (default <data>/kaizo_dump), without a window
//   --kaizo              the mods folder made with <data>/kaizo/*.txt applied (like --randomize), without a window
//   --kaizo-find TEXT    every file of the game's lists whose path has TEXT (a table's records listed; env
//                        KZ_FIND_SAVE=DIR saves each, KZ_FIND_LIST=1 names only, KZ_FIND_ZONE=z0010 a zone's own list)
//
// Enemy stats: a fight's enemies come from the episode tables (KZ_PACK_TABLES: bt_chsp_x000_<N>.txt, in white_img's
// btscene/pack/wdb/x000.bin), which also hold the party's records (pc*) -- db/resident/bt_chara_spec is the fallback
// for what they lack. Verified in game 2026-12-11: New Bodhum's prologue fights (bt_chsp_x000_8 m270 / m271) at
// u24MaxHp = 1 die in one hit (XRC_BOOST_LOG=1: "its HP 1 of 1"); the same edit in bt_chara_spec alone changed nothing.
//
// Kaizo is on when <data>/kaizo/ holds at least one table file (KZ_TABLES' names + ".txt"): copy the dumped files you
// edit there (or only their blocks / lines you change). Each file: `[record]` then `field = value` lines; the field
// names are the table's own (!structitem: s string, u unsigned, i signed, f float; the digits = its width in bits).
// Only values that differ from the game's are applied (a record or field the game lacks is an error in the log); a
// string field takes one of the strings the table already has (new strings: not yet). Applied after the Randomizer.
// Not done yet (WhiteRecomp has them): a title KAIZO MODE row and save mark (here Kaizo is for the whole install
// while the folder has tables), the boosters' gating, hot reload in a running game, new records, English names.
package launcher

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

KAIZO_DEV :: #config(KAIZO, false)

// the tables (white_scr's db/resident) Kaizo dumps and edits
KZ_TABLES :: [?]string {
	"db/resident/bt_chara_spec.wdb", // enemies (and party): HP, strength, magic, resistances, drops, AI name, ...
	"db/resident/bt_ability.wdb", // abilities: power, motions, damage sources, ATB cost, ...
	"db/resident/bt_auto_ability.wdb", // passive abilities
	"db/resident/damagesrc.wdb", // damage sources: power, element, statuses (with chance / time)
	"db/resident/status_effect.wdb", // status effects
	"db/resident/bt_constants.wdb", // battle constants
	"db/resident/ai.wdb", // the table-driven AI
	"db/resident/bt_chainbonus.wdb", // chain bonus
	"db/resident/bt_summon.wdb", // Feral Links
	"db/resident/bt_scene.wdb", // battle scenes (the enemies of a fight)
	"db/resident/charaspec.wdb",
}

// the battle's own enemy stats: btscene/pack/wdb/x000.bin (white_img) is a pack of bt_chsp_x000_<N> tables -- the
// bt_chara_spec layout, one table a part of the story (8: New Bodhum's prologue, ...) -- and a fight takes its enemies' records
// from the episode's table, not from db/resident/bt_chara_spec (2026-12-11: the prologue Nektons, m270/m271's
// fights, have no record in that one at all; HP 180 / strength 7 came from bt_chsp_x000_8). Each its own .txt.
KZ_PACK :: "btscene/pack/wdb/x000.bin"
KZ_PACK_TABLES :: [?]string{"bt_chsp_x000_2", "bt_chsp_x000_3", "bt_chsp_x000_5", "bt_chsp_x000_6", "bt_chsp_x000_7", "bt_chsp_x000_8", "bt_chsp_x000_9", "bt_chsp_x000_11", "bt_chsp_x000_102", "bt_chsp_x000_104", "bt_chsp_x000_106", "bt_chsp_x000_107", "bt_chsp_x000_108", "bt_chsp_x000_111", "bt_chsp_x000_304"}
kz_pack_file :: proc(name: string) -> string {return pjoin({kz_dir(), fmt.tprintf("%s.txt", name)}, context.temp_allocator)}
kz_pack_active :: proc() -> bool {
	when !KAIZO_DEV {return false}
	t := KZ_PACK_TABLES
	for n in t {if file_exists(kz_pack_file(n)) {return true}}
	return false
}

kz_dir :: proc() -> string {return data_path("kaizo")}
kz_file :: proc(path: string) -> string {
	b := path[strings.last_index_byte(path, '/') + 1:]
	return pjoin({kz_dir(), fmt.tprintf("%s.txt", b[:len(b) - 4])}, context.temp_allocator)
}
// on: a dev launcher and at least one table file in <data>/kaizo
kz_active :: proc() -> bool {
	when !KAIZO_DEV {return false}
	t := KZ_TABLES
	for p in t {if file_exists(kz_file(p)) {return true}}
	return kz_pack_active()
}
// (for mp_make's cache key: the files' sizes and times)
kz_cache_key :: proc(b: ^strings.Builder) {
	t := KZ_TABLES
	fmt.sbprintf(b, "kaizo 1\n")
	for p in t {mp_file_key(b, kz_file(p))}
	pt := KZ_PACK_TABLES
	for n in pt {mp_file_key(b, kz_pack_file(n))}
}

// a field's value as text (the dump's and the parser's form)
kz_show :: proc(w: ^Wpd, r: Wpd_Rec, name: string, f: Fld) -> string {
	if name[0] == 's' || f.kind == 2 {return fmt.tprintf("%q", fld_str(w, r, name))}
	if f.kind == 1 || name[0] == 'f' {
		v := fld_get(w, r, name)
		return fmt.tprintf("%v", transmute(f32)v)
	}
	if name[0] == 'i' {return fmt.tprintf("%d", fld_get_signed(w, r, name))}
	return fmt.tprintf("%d", fld_get(w, r, name))
}
// the fields in record order (word, bit)
kz_fields :: proc(w: ^Wpd) -> []string {
	ns := make([dynamic]string, context.temp_allocator)
	for n in w.flds {append(&ns, n)}
	ctx_flds = w.flds
	slice.sort_by(ns[:], proc(a, b: string) -> bool {
		fa, fb := ctx_flds[a], ctx_flds[b]
		return fa.word != fb.word ? fa.word < fb.word : fa.bit < fb.bit
	})
	return ns[:]
}
@(private = "file")
ctx_flds: map[string]Fld // (kz_fields' sort: the table's fields)

// one table as text
kz_dump_table :: proc(b: ^strings.Builder, path: string, w: ^Wpd) {
	fs := kz_fields(w)
	fmt.sbprintf(b, "# Kaizo (XIII-2, dev) -- %s as the game has it: %d records.\n", path, len(w.recs))
	fmt.sbprintf(b, "# Copy to <data>/kaizo/ and edit; keep only what you change. `[record]`, then `field = value`.\n")
	fmt.sbprintf(b, "# Fields (word.bit:width): ")
	for n, k in fs {f := w.flds[n]; fmt.sbprintf(b, "%s%s %d.%d:%d", k > 0 ? ", " : "", n, f.word, f.bit, f.width)}
	fmt.sbprintf(b, "\n")
	for r in w.recs {
		fmt.sbprintf(b, "\n[%s]\n", r.name)
		for n in fs {
			f := w.flds[n]
			if 4 * f.word + 4 > r.size {continue}
			fmt.sbprintf(b, "%s = %s\n", n, kz_show(w, r, n, f))
		}
	}
}

// --kaizo-dump: every Kaizo table of the first white_scr archive that has it
kz_dump :: proc(dir: string) -> bool {
	if !make_dirs(dir) {fmt.eprintln("kaizo: cannot make", dir); return false}
	t := KZ_TABLES
	done := make(map[string]bool, allocator = context.temp_allocator)
	hd := mp_hd_active()
	for r in ([2]string{"u", "c"}) {
		list_rel := fmt.tprintf("sys/filelist_scr%s.win32.bin", r)
		arc_rel := fmt.tprintf("sys/white_scr%s.win32.bin", r)
		if !file_exists(mp_game_file(list_rel, hd)) || !file_exists(mp_game_file(arc_rel, hd)) {continue}
		l, why := r_list(list_rel, hd)
		if why != "" {fmt.eprintln("kaizo:", why); continue}
		f, ferr := os.open(mp_game_file(arc_rel, hd))
		if ferr != nil {continue}
		defer os.close(f)
		for path in t {
			if path in done {continue}
			for e in l.entries {
				if e.path != path {continue}
				d, ok := r_entry(f, e)
				if !ok {fmt.eprintln("kaizo: cannot read", path); break}
				w, wok := wpd_open(d)
				if !wok {fmt.eprintln("kaizo: not a table:", path); break}
				b := strings.builder_make(context.temp_allocator)
				kz_dump_table(&b, path, &w)
				base := path[strings.last_index_byte(path, '/') + 1:]
				out := pjoin({dir, fmt.tprintf("%s.txt", base[:len(base) - 4])}, context.temp_allocator)
				if os.write_entire_file(out, b.buf[:]) != nil {fmt.eprintln("kaizo: cannot write", out); return false}
				fmt.printfln("kaizo: %s -> %s (%d records)", path, out, len(w.recs))
				done[path] = true
				break
			}
		}
	}
	// the episodes' enemy tables, in white_img's x000.bin
	for r in ([2]string{"u", "c"}) {
		list_rel := fmt.tprintf("sys/filelist%s.win32.bin", r)
		arc_rel := fmt.tprintf("sys/white_img%s.win32.bin", r)
		if !file_exists(mp_game_file(list_rel, hd)) || !file_exists(mp_game_file(arc_rel, hd)) {continue}
		l, why := r_list(list_rel, hd)
		if why != "" {fmt.eprintln("kaizo:", why); continue}
		f, ferr := os.open(mp_game_file(arc_rel, hd))
		if ferr != nil {continue}
		defer os.close(f)
		for e in l.entries {
			if e.path != KZ_PACK {continue}
			d, ok := r_entry(f, e)
			if !ok {fmt.eprintln("kaizo: cannot read", KZ_PACK); break}
			subs, sok := wpd_records(d)
			if !sok {fmt.eprintln("kaizo: not a pack:", KZ_PACK); break}
			for sub in subs {
				if !strings.has_prefix(sub.name, "bt_chsp_") {continue}
				w, wok := wpd_open(d[sub.off:][:sub.size])
				if !wok {fmt.eprintln("kaizo: not a table:", sub.name); continue}
				b := strings.builder_make(context.temp_allocator)
				kz_dump_table(&b, fmt.tprintf("%s:%s", KZ_PACK, sub.name), &w)
				out := pjoin({dir, fmt.tprintf("%s.txt", sub.name)}, context.temp_allocator)
				if os.write_entire_file(out, b.buf[:]) != nil {fmt.eprintln("kaizo: cannot write", out); return false}
				fmt.printfln("kaizo: %s:%s -> %s (%d records)", KZ_PACK, sub.name, out, len(w.recs))
				done[sub.name] = true
			}
			break
		}
		if len(done) > 0 {break}
	}
	return len(done) > 0
}

// a string field's value: the index (packed: into its list) of an existing string; ok false: the table lacks it
kz_str_value :: proc(w: ^Wpd, name, s: string) -> (v: u32, ok: bool) {
	if a, has := w.arrays[name]; has {
		f := w.flds[name]
		for i in u32(0) ..< u32(1) << uint(min(f.width, 20)) {
			at := a.off + 4 * (int(i) / a.per)
			if at + 4 > len(w.d) {break}
			sh := uint((int(i) % a.per) * a.bits)
			o := (rd_be32(w.d, at) >> sh) & (u32(1) << uint(a.bits) - 1)
			if wpd_cstr(w, o) == s {return i, true}
		}
		return 0, false
	}
	// (an offset into !!string)
	for o := 0; o < len(w.str); {
		e := o
		for e < len(w.str) && w.str[e] != 0 {e += 1}
		if string(w.str[o:e]) == s {return u32(o), true}
		o = e + 1
	}
	return 0, false
}

// one table's edits (text) applied to d; log: each change. false: an error (said in the log)
kz_apply :: proc(path: string, text: string, d: []u8, log: ^strings.Builder) -> bool {
	w, ok := wpd_open(d)
	if !ok {fmt.sbprintf(log, "Kaizo: %s is not a table it reads\n", path); return false}
	rec: Wpd_Rec
	have := false
	n := 0
	for raw, ln in strings.split_lines(text, context.temp_allocator) {
		l := strings.trim_space(raw)
		if h := strings.index(l, " #"); h >= 0 && strings.count(l[:h], "\"") % 2 == 0 {l = strings.trim_space(l[:h])}
		if l == "" || l[0] == '#' {continue}
		if l[0] == '[' && l[len(l) - 1] == ']' {
			rec, have = rec_by_name(&w, l[1:len(l) - 1])
			if !have {fmt.sbprintf(log, "Kaizo: %s line %d: no record %s\n", path, ln + 1, l); return false}
			continue
		}
		eq := strings.index_byte(l, '=')
		if eq < 0 || !have {fmt.sbprintf(log, "Kaizo: %s line %d: not `field = value` under a [record]\n", path, ln + 1); return false}
		name, val := strings.trim_space(l[:eq]), strings.trim_space(l[eq + 1:])
		f, hf := w.flds[name]
		if !hf || 4 * f.word + 4 > rec.size {fmt.sbprintf(log, "Kaizo: %s line %d: no field %s\n", path, ln + 1, name); return false}
		old := kz_show(&w, rec, name, f)
		v: u32
		if name[0] == 's' || f.kind == 2 {
			s, _, sok := strconv.unquote_string(val, context.temp_allocator)
			if !sok {fmt.sbprintf(log, "Kaizo: %s line %d: %s takes a quoted string\n", path, ln + 1, name); return false}
			sv, found := kz_str_value(&w, name, s)
			if !found {fmt.sbprintf(log, "Kaizo: %s line %d: %q is not one of %s's strings (new strings: not yet)\n", path, ln + 1, s, name); return false}
			v = sv
		} else if f.kind == 1 || name[0] == 'f' {
			x, xok := strconv.parse_f32(val)
			if !xok {fmt.sbprintf(log, "Kaizo: %s line %d: %s takes a number\n", path, ln + 1, name); return false}
			v = transmute(u32)x
		} else {
			x, xok := strconv.parse_i64(val)
			if !xok {fmt.sbprintf(log, "Kaizo: %s line %d: %s takes a whole number\n", path, ln + 1, name); return false}
			mx := i64(fld_max(&w, name))
			lo: i64 = name[0] == 'i' ? -(mx + 1) / 2 : 0
			hi: i64 = name[0] == 'i' ? mx / 2 : mx
			if x < lo || x > hi {fmt.sbprintf(log, "Kaizo: %s line %d: %s is %d..%d\n", path, ln + 1, name, lo, hi); return false}
			v = u32(x)
		}
		if fld_get(&w, rec, name) & fld_max(&w, name) == v & fld_max(&w, name) {continue}
		fld_set(&w, rec, name, v)
		fmt.sbprintf(log, "Kaizo: %s [%s] %s: %s -> %s\n", path[strings.last_index_byte(path, '/') + 1:], rec.name, name, old, kz_show(&w, rec, name, f))
		n += 1
	}
	if n == 0 {fmt.sbprintf(log, "Kaizo: %s: nothing differs from the game\n", path)}
	return true
}

// the Kaizo tables' changes to one white_scr archive (on top of the changes so far: the Console DLC's, the Randomizer's)
kz_mp_changes :: proc(log: ^strings.Builder, list_rel, arc_rel: string, hd: bool, changes: ^[dynamic]Mp_Change) -> bool {
	if strings.contains(arc_rel, "white_img") {return kz_pack_changes(log, list_rel, arc_rel, hd, changes)}
	if !kz_active() || !strings.contains(arc_rel, "white_scr") {return true}
	l, why := r_list(list_rel, hd)
	if why != "" {fmt.sbprintf(log, "Kaizo: %s\n", why); return false}
	f, ferr := os.open(mp_game_file(arc_rel, hd))
	if ferr != nil {fmt.sbprintf(log, "Kaizo: cannot open %s\n", mp_game_file(arc_rel, hd)); return false}
	defer os.close(f)
	t := KZ_TABLES
	for path in t {
		text, terr := os.read_entire_file(kz_file(path), context.temp_allocator)
		if terr != nil {continue}
		at := -1
		for c, k in changes {if !c.by_code && c.path == path && c.alias == "" {at = k}}
		data: []u8
		if at >= 0 {
			data = slice.clone(changes[at].data, context.temp_allocator)
		} else {
			found := false
			for e in l.entries {
				if e.path != path {continue}
				d, ok := r_entry(f, e)
				if !ok {fmt.sbprintf(log, "Kaizo: cannot read %s from %s\n", path, arc_rel); return false}
				data, found = d, true
				break
			}
			if !found {continue}
		}
		if !kz_apply(path, string(text), data, log) {return false}
		ch := Mp_Change{path = path, size = u64(len(data)), csize = u64(len(data)), data = data}
		if at >= 0 {changes[at] = ch} else {append(changes, ch)}
	}
	return true
}

// the episodes' enemy tables' changes (KZ_PACK_TABLES' files) to x000.bin of one white_img archive
kz_pack_changes :: proc(log: ^strings.Builder, list_rel, arc_rel: string, hd: bool, changes: ^[dynamic]Mp_Change) -> bool {
	if !kz_pack_active() {return true}
	at := -1
	for c, k in changes {if !c.by_code && c.path == KZ_PACK && c.alias == "" {at = k}}
	data: []u8
	if at >= 0 {
		data = slice.clone(changes[at].data, context.temp_allocator)
	} else {
		l, why := r_list(list_rel, hd)
		if why != "" {fmt.sbprintf(log, "Kaizo: %s\n", why); return false}
		f, ferr := os.open(mp_game_file(arc_rel, hd))
		if ferr != nil {fmt.sbprintf(log, "Kaizo: cannot open %s\n", mp_game_file(arc_rel, hd)); return false}
		defer os.close(f)
		for e in l.entries {
			if e.path != KZ_PACK {continue}
			d, ok := r_entry(f, e)
			if !ok {fmt.sbprintf(log, "Kaizo: cannot read %s from %s\n", KZ_PACK, arc_rel); return false}
			data = d
			break
		}
		if data == nil {fmt.sbprintf(log, "Kaizo: %s has no %s\n", arc_rel, KZ_PACK); return true}
	}
	subs, sok := wpd_records(data)
	if !sok {fmt.sbprintf(log, "Kaizo: %s is not a pack it reads\n", KZ_PACK); return false}
	t := KZ_PACK_TABLES
	for n in t {
		text, terr := os.read_entire_file(kz_pack_file(n), context.temp_allocator)
		if terr != nil {continue}
		found := false
		for sub in subs {
			if sub.name != n {continue}
			if !kz_apply(n, string(text), data[sub.off:][:sub.size], log) {return false}
			found = true
		}
		if !found {fmt.sbprintf(log, "Kaizo: %s has no table %s\n", KZ_PACK, n); return false}
	}
	ch := Mp_Change{path = KZ_PACK, size = u64(len(data)), csize = u64(len(data)), data = data}
	if at >= 0 {changes[at] = ch} else {append(changes, ch)}
	return true
}

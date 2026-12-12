// cutaudio.odin -- Features & Mods > Cutscene Audio (XIII-2): the PS3 version's sound for the pre-rendered cutscenes the
// PC version has with poorly compressed sound (28 of them: the opening, the paradox endings...), put into the converted
// MP4s the game plays (Convert Movies: movies.odin). 2026-12-09.
//
// The sound comes from the "Better Quality audio for Pre rendered cutscenes" mod's track files (Nexus Mods, XIII-2 mod 2
// -- the mod's own installer is not used): <name>/<name>_track<i>.wav, <name> a cutscene's Bink file name (tm_abst_010,
// AOP, ...; English voices "<name>_us"), i 0..3 -- one WAV per Bink sound track: 0 the front left/right, 1 the centre,
// 2 the LFE, 3 the back left/right (XIII-2's 5.1 split as four tracks a language: tools/bink2mp4) -- or 0..7 for AOP,
// which has two such sets. Picked as a ZIP of them (hd_import_any sends a ZIP with *_track0.wav files here) or, from the
// command line (--cutaudio-import), a folder.
//
// Where each cutscene is: the movie archive's list sys/movielist<r>.win32.bin (its entries' offsets in
// movie/movie<r>.win32.bin) and the zone archives' lists zone/filelist_z<NNNN><r>.win32.bin (files of
// sys/white_img<r>.win32.bin; offsets in zone/white_z<NNNN><r>_img.win32.bin) -- the install's, and HD Textures' copies,
// whose zone archives have other offsets (the game opens those with HD Textures on, and the runtime names a stream's MP4
// after the archive opened: src/runtime/hle_bink.c open_movie). Each MP4 found (<archive>_<offset>.mp4) gets its sound
// made again by FFmpeg from the WAVs (the video copied as it is; AAC 5.1 448 kbit/s, 48 kHz), the converted one kept as
// <mp4>.pcaudio; Restore puts those back. The list of the MP4s changed: <data>/cutscene_audio.txt. The game's own files
// are never changed; a cutscene without its MP4 (Cutscene Files: Bink2, or not converted yet) keeps the PC sound.
package launcher

import "core:compress/deflate"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"

CA_URL :: "https://www.nexusmods.com/finalfantasyxiii2/mods/2?tab=files"
CA_MARKER :: "cutscene_audio.txt"
CA_BAK :: ".pcaudio"

ca_marker :: proc() -> string {return data_path(CA_MARKER)}
ca_ready :: proc() -> bool {return file_exists(ca_marker())}
ca_open_page :: proc() {open_url(CA_URL)}

// a cutscene's tracks: the WAVs (a file, or a ZIP entry's name), by track number
@(private = "file")
Ca_Set :: struct {
	name:   string, // ("tm_abst_010_us": as the Bink file is called)
	tracks: [8]string,
	n:      int, // (tracks 0..n-1 all there)
}
@(private = "file")
Ca_Where :: struct {
	name: string, // (the Bink file's name, no .bik)
	arc:  string, // (the archive's path)
	off:  u64,
}

// "<dir>/<name>_track<i>.wav" -> name, i (the folder's name must be the file's)
@(private = "file")
ca_track_name :: proc(p: string) -> (name: string, i: int, ok: bool) {
	q, _ := strings.replace_all(p, "\\", "/", context.temp_allocator)
	base := filepath.base(q)
	low := strings.to_lower(base, context.temp_allocator)
	if !strings.has_suffix(low, ".wav") {return}
	k := strings.last_index(low, "_track")
	if k <= 0 {return}
	n, nok := strconv.parse_int(low[k + 6:len(low) - 4])
	if !nok || n < 0 || n > 7 {return}
	dir := filepath.base(filepath.dir(q))
	if !strings.equal_fold(dir, base[:k]) {return}
	return base[:k], n, true
}

@(private = "file")
ca_add :: proc(sets: ^map[string]Ca_Set, name: string, i: int, src: string) {
	key := strings.to_lower(name, context.temp_allocator)
	s := sets[key] or_else Ca_Set{name = strings.clone(name, context.temp_allocator)}
	s.tracks[i] = strings.clone(src, context.temp_allocator)
	sets[strings.clone(key, context.temp_allocator)] = s
}

@(private = "file")
ca_walk :: proc(dir: string, sets: ^map[string]Ca_Set, depth: int) {
	if depth > 6 {return}
	f, err := os.open(dir)
	if err != nil {return}
	defer os.close(f)
	ents, _ := os.read_dir(f, -1, context.temp_allocator)
	for e in ents {
		if e.type == .Directory {ca_walk(e.fullpath, sets, depth + 1); continue}
		if name, i, ok := ca_track_name(e.fullpath); ok {ca_add(sets, name, i, e.fullpath)}
	}
}

// a ZIP with the mod's track files? (hd_import_any)
ca_is_tracks_zip :: proc(entries: []Zip_Entry) -> bool {
	for e in entries {if _, i, ok := ca_track_name(e.name); ok && i == 0 {return true}}
	return false
}

// the mod's own installer (Cutscene Installer Modern: FFXIII2MovieAudioMod.exe) -- not needed, and without the tracks
ca_is_installer_zip :: proc(entries: []Zip_Entry) -> bool {
	for e in entries {if strings.contains(strings.to_lower(e.name, context.temp_allocator), "ffxiii2movieaudiomod") {return true}}
	return false
}
ca_installer_note :: proc(t: ^Task, path: string) {
	logf(t, "%s is the cutscene audio mod's installer (Cutscene Installer Modern): AlbaRecomp does its work itself and does not need it. What it needs is the mod's sound tracks -- the audio_tracks folders of WAV files (<name>_us/<name>_us_track0.wav ...) the installer reads: Import ZIP... a ZIP of those (Features & Mods > Cutscenes > Cutscene Audio).", filepath.base(path))
	t.failed = true
}

// a list file (filelist2.odin) as a list
@(private = "file")
ca_list :: proc(raw: []u8) -> (l: Fl2_List, ok: bool) {
	dec, e := fl2_decrypt(raw)
	if e != "" {return}
	if fl2_parse(dec, &l) != "" {return}
	return l, true
}
// an archive entry's bytes (unpacked)
@(private = "file")
ca_entry :: proc(f: ^os.File, e: Fl2_Entry) -> (data: []u8, ok: bool) {
	if e.csize > 64 << 20 || e.size > 64 << 20 {return}
	buf := make([]u8, int(e.csize), context.temp_allocator)
	if !read_full_at(f, buf, i64(e.pos) * 0x800) {return}
	if e.size == e.csize {return buf, true}
	out := make([dynamic]u8, context.temp_allocator)
	if deflate.inflate_zlib_from_bytes(&out, buf, int(e.size)) != nil || len(out) != int(e.size) {return}
	return out[:], true
}
@(private = "file")
ca_bik_name :: proc(path: string) -> (string, bool) {
	if !strings.has_suffix(strings.to_lower(path, context.temp_allocator), ".bik") {return "", false}
	b := filepath.base(path)
	return b[:len(b) - 4], true
}

// every Bink cutscene of region r (u, c) where the game finds it: in the install, and in HD Textures' copies (hd)
@(private = "file")
ca_locate :: proc(r: string, hd: bool, out: ^[dynamic]Ca_Where) {
	// the movie archive (never in HD Textures' folder)
	if raw, err := os.read_entire_file(pjoin({settings.game_dir, "alba_data", "sys", fmt.tprintf("movielist%s.win32.bin", r)}), context.temp_allocator); err == nil {
		if l, ok := ca_list(raw); ok {
			arc := pjoin({settings.game_dir, "alba_data", "movie", fmt.tprintf("movie%s.win32.bin", r)}, context.temp_allocator)
			for e in l.entries {if n, bok := ca_bik_name(e.path); bok && e.csize > 4096 {append(out, Ca_Where{n, arc, e.pos * 0x800})}}
		}
	}
	// the zone archives, by the zone lists in white_img<r>
	list_rel, img_rel := fmt.tprintf("sys/filelist%s.win32.bin", r), fmt.tprintf("sys/white_img%s.win32.bin", r)
	lp, ip := mp_game_file(list_rel, hd), mp_game_file(img_rel, hd)
	raw, err := os.read_entire_file(lp, context.temp_allocator)
	if err != nil {return}
	l, ok := ca_list(raw)
	if !ok {return}
	f, ferr := os.open(ip)
	if ferr != nil {return}
	defer os.close(f)
	pre := "zone/filelist_z"
	for e in l.entries {
		if !strings.has_prefix(e.path, pre) || !strings.has_suffix(e.path, fmt.tprintf("%s.win32.bin", r)) {continue}
		zid := e.path[len(pre):len(e.path) - len(".win32.bin") - len(r)] // ("0010")
		data, dok := ca_entry(f, e)
		if !dok {continue}
		zl, zok := ca_list(data)
		if !zok {continue}
		arc := mp_game_file(fmt.tprintf("zone/white_z%s%s_img.win32.bin", zid, r), hd)
		for z in zl.entries {if n, bok := ca_bik_name(z.path); bok && z.csize > 4096 {append(out, Ca_Where{n, arc, z.pos * 0x800})}}
	}
}

// --------------------------------------------------------------------------------------------------- import
cutaudio_import :: proc(t: ^Task, path: string) {
	if settings.game_dir == "" || !is_game_dir(settings.game_dir) {logf(t, "Pick the game's folder first (Home)."); t.failed = true; return}
	ff := dep_get(.FFmpeg)
	if ff.path == "" {logf(t, "FFmpeg is needed (Home: Install Dependencies)."); t.failed = true; return}
	sets := make(map[string]Ca_Set, 64, context.temp_allocator)
	zf: ^os.File
	if dir_exists(path) {
		ca_walk(path, &sets, 0)
	} else {
		f, err := os.open(path)
		if err != nil {logf(t, "Cannot open %s.", path); t.failed = true; return}
		zf = f
		ents, ok := zip_entries(f, context.temp_allocator)
		if !ok {logf(t, "%s is no ZIP this launcher reads (%s).", filepath.base(path), zip_why()); os.close(f); t.failed = true; return}
		for e in ents {if name, i, nok := ca_track_name(e.name); nok {ca_add(&sets, name, i, e.name)}}
	}
	defer if zf != nil {os.close(zf)}
	for k, &s in sets {for s.n < 8 && s.tracks[s.n] != "" {s.n += 1}; _ = k}
	if len(sets) == 0 {logf(t, "%s has no cutscene sound tracks in it (folders <name>, files <name>_track0.wav ...: the Better Quality audio for Pre rendered cutscenes mod's audio_tracks).", filepath.base(path)); t.failed = true; return}
	logf(t, "%d cutscenes' sound tracks in %s", len(sets), filepath.base(path))

	// where they are
	wh := make([dynamic]Ca_Where, context.temp_allocator)
	for r in ([2]string{"u", "c"}) {
		ca_locate(r, false, &wh)
		if hd_dir() != "" {ca_locate(r, true, &wh)}
	}
	zents: [dynamic]Zip_Entry
	if zf != nil {zents, _ = zip_entries(zf, context.temp_allocator)}
	{ 	// (the movie archive is the install's either way: once)
		uniq := make(map[string]bool, 64, context.temp_allocator)
		k := 0
		for w in wh {
			key := fmt.tprintf("%s|%d", strings.to_lower(w.arc, context.temp_allocator), w.off)
			if uniq[key] {continue}
			uniq[key] = true
			wh[k] = w
			k += 1
		}
		resize(&wh, k)
	}
	{
		nw := 0
		for w in wh {if _, ok := sets[strings.to_lower(w.name, context.temp_allocator)]; ok {nw += 1}}
		if hd_dir() != "" {logf(t, "%d places in the game's archives for them (the install's and HD Textures')", nw)} else {logf(t, "%d places in the game's archives for them (the install's)", nw)}
	}
	tmp := data_path("tmp", "cutaudio")
	defer _ = os.remove_all(tmp)
	done := make([dynamic]string, context.temp_allocator)
	seen := make(map[string]bool, 64, context.temp_allocator)
	n_set, no_mp4, failed := 0, 0, 0
	todo := 0
	for w in wh {if s, ok := sets[strings.to_lower(w.name, context.temp_allocator)]; ok && (s.n == 4 || s.n == 8) {todo += 1}}
	for w in wh {
		if cancelled(t) {logf(t, "Stopped."); break}
		s, ok := sets[strings.to_lower(w.name, context.temp_allocator)]
		if !ok {continue}
		if s.n != 4 && s.n != 8 {
			if !seen[s.name] {logf(t, "%s: %d sound tracks, not 4 or 8: skipped", s.name, s.n); seen[s.name] = true}
			continue
		}
		mp4 := stream_mp4(w.arc, i64(w.off))
		if seen[mp4] {continue}
		seen[mp4] = true
		bak := strings.concatenate({mp4, CA_BAK}, context.temp_allocator)
		if !file_exists(mp4) && !file_exists(bak) {no_mp4 += 1; continue}
		set_status(t, f32(n_set + no_mp4 + failed) / f32(max(todo, 1)), "Cutscene Audio: %s (%s)", s.name, filepath.base(mp4))
		// the WAVs: the files, or from the ZIP to the temp folder
		wavs: [8]string
		if zf != nil {
			_ = make_dirs(tmp)
			for i in 0 ..< s.n {
				wavs[i] = pjoin({tmp, fmt.tprintf("%s_track%d.wav", s.name, i)})
				if file_exists(wavs[i]) {continue}
				for e in zents {
					if e.name != s.tracks[i] {continue}
					if !zip_extract(zf, e, wavs[i]) {logf(t, "%s: cannot unpack %s (%s)", s.name, e.name, zip_why())}
					break
				}
			}
		} else {for i in 0 ..< s.n {wavs[i] = s.tracks[i]}}
		// the converted MP4 kept (once), its sound made again beside it
		if !file_exists(bak) {
			if err := os.rename(mp4, bak); err != nil {logf(t, "Cannot rename %s (%v): is the game running?", mp4, err); failed += 1; continue}
		}
		out := strings.concatenate({mp4, ".part.mp4"}, context.temp_allocator)
		cmd := make([dynamic]string, context.temp_allocator)
		append(&cmd, ff.path, "-hide_banner", "-loglevel", "error", "-y", "-i", bak)
		for i in 0 ..< s.n {append(&cmd, "-i", wavs[i])}
		fc := strings.builder_make(context.temp_allocator)
		for g in 0 ..< s.n / 4 {
			b := 1 + g * 4
			fmt.sbprintf(&fc, "%s[%d:a][%d:a][%d:a][%d:a]join=inputs=4:channel_layout=5.1:map=0.0-FL|0.1-FR|1.0-FC|2.0-LFE|3.0-BL|3.1-BR[a%d]", g > 0 ? ";" : "", b, b + 1, b + 2, b + 3, g)
		}
		append(&cmd, "-filter_complex", strings.to_string(fc), "-map", "0:v", "-c:v", "copy")
		for g in 0 ..< s.n / 4 {append(&cmd, "-map", fmt.tprintf("[a%d]", g))}
		append(&cmd, "-c:a", "aac", "-b:a", "448k", "-ar", "48000", "-movflags", "+faststart", "-f", "mp4", out)
		code, started := run(t, cmd[:])
		if !started || code != 0 || !file_exists(out) {
			logf(t, "%s: FFmpeg could not make %s (exit %d): the PC sound kept", s.name, filepath.base(mp4), code)
			_ = os.remove(out)
			if !file_exists(mp4) {_ = os.rename(bak, mp4)}
			failed += 1
			continue
		}
		_ = os.remove(mp4)
		if err := os.rename(out, mp4); err != nil {logf(t, "Cannot rename %s (%v)", out, err); _ = os.rename(bak, mp4); failed += 1; continue}
		append(&done, mp4)
		n_set += 1
		logf(t, "%s: the PS3 sound in %s", s.name, filepath.base(mp4))
	}
	if len(done) > 0 || ca_ready() {
		sb := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&sb, "# Cutscene Audio, imported by AlbaRecomp's launcher (Features & Mods): the MP4s whose sound was made from %s (each converted one kept as <mp4>%s)\n", filepath.base(path), CA_BAK)
		old, _ := os.read_entire_file(ca_marker(), context.temp_allocator)
		have := make(map[string]bool, 64, context.temp_allocator)
		for l in strings.split_lines(string(old), context.temp_allocator) {
			if l == "" || l[0] == '#' || have[l] {continue}
			have[l] = true
			fmt.sbprintf(&sb, "%s\n", l)
		}
		for m in done {if !have[m] {have[m] = true; fmt.sbprintf(&sb, "%s\n", m)}}
		_ = make_dirs(data_dir)
		if os.write_entire_file(ca_marker(), transmute([]u8)strings.to_string(sb)) != nil {logf(t, "Could not write %s", ca_marker())}
	}
	if n_set == 0 && no_mp4 > 0 {
		logf(t, "None of these cutscenes has its MP4 yet: Convert Movies first (Home), with Cutscene Files: MP4 (Options), then Import again.")
		t.failed = true
		return
	}
	logf(t, "Cutscene Audio: %d cutscene MP4s with the PS3 sound%s%s.", n_set, no_mp4 > 0 ? fmt.tprintf(", %d not converted yet (Convert Movies, then Import again)", no_mp4) : "", failed > 0 ? fmt.tprintf(", %d failed", failed) : "")
	if failed > 0 {t.failed = true}
}

// Restore: every changed MP4's converted one back
cutaudio_restore :: proc(t: ^Task) {
	raw, err := os.read_entire_file(ca_marker(), context.temp_allocator)
	if err != nil {logf(t, "Nothing to restore."); return}
	n, bad := 0, 0
	for l in strings.split_lines(string(raw), context.temp_allocator) {
		if l == "" || l[0] == '#' {continue}
		bak := strings.concatenate({l, CA_BAK}, context.temp_allocator)
		if !file_exists(bak) {continue}
		_ = os.remove(l)
		if e := os.rename(bak, l); e != nil {logf(t, "Cannot rename %s (%v): is the game running?", bak, e); bad += 1; continue}
		n += 1
	}
	if bad > 0 {t.failed = true; return}
	_ = os.remove(ca_marker())
	logf(t, "Cutscene Audio: the PC sound back in %d cutscene MP4s.", n)
}
cutaudio_restore_task :: proc(t: ^Task) {cutaudio_restore(t)}
ca_cli_src: string // (--cutaudio-import: main.odin)

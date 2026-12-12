// Convert Movies: every Bink 2 cutscene of the install to MP4s next to its file, once, with the bundled converter
// (tools/bink2mp4: the game's own bink2w32.dll decodes, FFmpeg encodes; see its source). The game then plays the MP4s
// (src/runtime/hle_bink.c). XIII-2 keeps its cutscenes in archives: alba_data/movie/movieu.win32.bin (English voices)
// and moviec.win32.bin (Japanese), Bink 2 streams one after the other (the first at 0, each next one at the previous
// one's end rounded up to 2048), and a few more among the other files of the zone archives (alba_data/zone: the title
// screen's, for one), found by a scan of them (once: kept in movie_index.txt in the data folder). Each stream gets its
// own MP4: the one at byte offset N of <name>.win32.bin is <name>.win32_N.mp4 beside it. A stream with its MP4 is
// skipped, so it can be cancelled and run again. The converter is a 32-bit Windows program around the game's Windows
// DLL: on Linux and macOS it runs through Wine (wine.odin).
//
// Discard Old Movies: frees the space of the movie archives (about 2.4 GB) once all their MP4s exist. Each is cut
// down to its first 4 KB instead of deleted: the game still opens it to find a movie. Its streams' headers (frame
// counts and rates, which the game's player reads) are kept first in <name>.win32.bin.heads, a line a stream:
// "offset frames width height rate rate_div" (src/runtime/host_movie_convert.c reads it). An archive without all its
// MP4s is left whole; the zone archives (the game's other files are in them) always.
package launcher

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"

WMP_KEEP :: 4096 // bytes of a discarded .wmp that stay (its header)

Wmp_Stream :: struct {
	off:                     i64,
	frames, w, h, num, den: u32,
	mp4:                     string,
}

Movie_File :: struct {
	wmp, mp4:  string, // mp4: the first stream's
	size:      i64,
	streams:   [dynamic]Wmp_Stream,
	missing:   int, // streams without their MP4
	has_mp4:   bool, // every stream has its MP4
	discarded: bool, // already cut down
	heads:     bool, // discarded with its streams' headers kept (.heads): by this launcher, not an older one
	stub:      bool, // a 16-byte placeholder of the install (no movie)
	embedded:  bool, // a zone archive: a few movies among the game's other files (never cut down)
}

// the MP4 of the stream at off (src/runtime/host_movie_convert.c host_movie_stream_mp4: the same names)
stream_mp4 :: proc(wmp: string, off: i64, allocator := context.temp_allocator) -> string {
	base := wmp[:len(wmp) - 4]
	return off == 16 && !is_archive(wmp) ? strings.concatenate({base, ".mp4"}, allocator) : fmt.aprintf("%s_%d.mp4", base, off, allocator = allocator)
}
is_archive :: proc(p: string) -> bool {return strings.has_suffix(strings.to_lower(p, context.temp_allocator), ".bin")}

@(private = "file")
le32 :: proc(b: []u8) -> u32 {return u32(b[0]) | u32(b[1]) << 8 | u32(b[2]) << 16 | u32(b[3]) << 24}

// the streams of a .wmp: from the file (the first at 16, each next one at the previous one's offset + its size + 8),
// or of an archive of streams (the first at 0, each next one at the previous one's end rounded up to 2048); else (cut
// down) from its .heads
wmp_streams :: proc(wmp: string, allocator := context.temp_allocator) -> (out: [dynamic]Wmp_Stream, from_heads: bool) {
	out = make([dynamic]Wmp_Stream, allocator)
	if f, err := os.open(wmp); err == nil {
		defer os.close(f)
		b: [0x30]u8
		if n, _ := os.read_at(f, b[:16], 0); n == 16 && (string(b[:3]) == "WMP" || string(b[:3]) == "KB2") {
			arc := string(b[:3]) == "KB2"
			off: i64 = arc ? 0 : 16
			for len(out) < 256 {
				n, _ = os.read_at(f, b[:], off)
				if n != len(b) || string(b[:3]) != "KB2" {break}
				s := Wmp_Stream{off = off, frames = le32(b[8:]), w = le32(b[20:]), h = le32(b[24:]), num = le32(b[28:]), den = le32(b[32:])}
				append(&out, s)
				l := le32(b[4:])
				if l == 0 {break}
				off += i64(l) + 8
				if arc {off = (off + 2047) &~ 2047}
			}
		}
	}
	if data, err := os.read_entire_file(strings.concatenate({wmp, ".heads"}, context.temp_allocator), context.temp_allocator); err == nil {
		kept := make([dynamic]Wmp_Stream, allocator)
		for line in strings.split_lines(string(data), context.temp_allocator) {
			p := strings.fields(line, context.temp_allocator)
			if len(p) != 6 {continue}
			s: Wmp_Stream
			ok: bool
			o, _ := strconv.parse_i64(p[0]); s.off = o
			v: [5]u64
			for k in 0 ..< 5 {v[k], ok = strconv.parse_u64(p[k + 1]); if !ok {break}}
			if !ok {continue}
			s.frames, s.w, s.h, s.num, s.den = u32(v[0]), u32(v[1]), u32(v[2]), u32(v[3]), u32(v[4])
			append(&kept, s)
		}
		if len(kept) > len(out) {return kept, true}
	}
	return
}

// every movie file of the install: the movie archives (alba_data/movie/*.bin), and the zone archives the last scan
// found streams in (movie_index.txt: zone_scan)
list_movies :: proc(game: string, allocator := context.temp_allocator) -> [dynamic]Movie_File {
	out := make([dynamic]Movie_File, allocator)
	dir := movie_dir(game)
	list, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {return out}
	for e in list {
		if !strings.has_suffix(strings.to_lower(e.name, context.temp_allocator), ".bin") {continue}
		m := Movie_File{wmp = strings.clone(e.fullpath, allocator), size = e.size}
		if fi, serr := os.stat(e.fullpath, context.temp_allocator); serr == nil {m.size = fi.size} // (a link: the file's size)
		m.mp4 = stream_mp4(m.wmp, 0, allocator)
		m.stub = m.size <= 16
		m.discarded = !m.stub && m.size <= WMP_KEEP
		if !m.stub {m.streams, m.heads = wmp_streams(m.wmp, allocator)}
		count_mp4s(&m, allocator)
		append(&out, m)
	}
	idx := read_zone_index(context.temp_allocator)
	for name, z in idx {
		if len(z.streams) == 0 {continue}
		m := Movie_File{wmp = strings.clone(pjoin({zone_dir(game), name}, context.temp_allocator), allocator), size = z.size, embedded = true}
		m.streams = make([dynamic]Wmp_Stream, allocator)
		for st in z.streams {append(&m.streams, st)}
		m.mp4 = stream_mp4(m.wmp, m.streams[0].off, allocator)
		count_mp4s(&m, allocator)
		append(&out, m)
	}
	return out
}
@(private = "file")
count_mp4s :: proc(m: ^Movie_File, allocator := context.temp_allocator) {
	for &s in m.streams {
		s.mp4 = stream_mp4(m.wmp, s.off, allocator)
		if !file_exists(s.mp4) {m.missing += 1}
	}
	m.has_mp4 = len(m.streams) > 0 && m.missing == 0
}

// ---------------------------------------------------------------------------------------------- the zone archives' movies
// The zone archives (alba_data/zone/*.bin) hold the game's other files and, among them, a few Bink 2 streams (the
// title screen's, ...): found by reading each archive through and looking for a stream's header every 2048 bytes (where
// the archives' files start). Once: kept in movie_index.txt (a line per archive scanned, "F size name", then one per
// stream in it, "S offset frames width height rate rate_div"); an archive of another size is scanned again.
zone_dir :: proc(game: string) -> string {return pjoin({game, "alba_data", "zone"}, context.temp_allocator)}
MOVIE_INDEX :: "movie_index.txt"
Zone_Entry :: struct {
	size:    i64,
	streams: [dynamic]Wmp_Stream,
}
read_zone_index :: proc(allocator := context.temp_allocator) -> map[string]Zone_Entry {
	idx := make(map[string]Zone_Entry, allocator = allocator)
	data, err := os.read_entire_file(data_path(MOVIE_INDEX), context.temp_allocator)
	if err != nil {return idx}
	cur := ""
	for line in strings.split_lines(string(data), context.temp_allocator) {
		if strings.has_prefix(line, "F ") {
			rest := line[2:]
			sp := strings.index_byte(rest, ' ')
			if sp < 0 {cur = ""; continue}
			size, ok := strconv.parse_i64(rest[:sp])
			if !ok {cur = ""; continue}
			cur = strings.clone(rest[sp + 1:], allocator)
			idx[cur] = Zone_Entry{size = size, streams = make([dynamic]Wmp_Stream, allocator)}
		} else if strings.has_prefix(line, "S ") && cur != "" {
			p := strings.fields(line[2:], context.temp_allocator)
			if len(p) != 6 {continue}
			v: [6]u64
			ok := true
			for k in 0 ..< 6 {if v[k], ok = strconv.parse_u64(p[k]); !ok {break}}
			if !ok {continue}
			z := &idx[cur]
			append(&z.streams, Wmp_Stream{off = i64(v[0]), frames = u32(v[1]), w = u32(v[2]), h = u32(v[3]), num = u32(v[4]), den = u32(v[5])})
		}
	}
	return idx
}
@(private = "file")
write_zone_index :: proc(idx: map[string]Zone_Entry) -> bool {
	sb := strings.builder_make(context.temp_allocator)
	names := make([dynamic]string, context.temp_allocator)
	for name in idx {append(&names, name)}
	slice.sort(names[:])
	for name in names {
		z := idx[name]
		fmt.sbprintf(&sb, "F %d %s\n", z.size, name)
		for st in z.streams {fmt.sbprintf(&sb, "S %d %d %d %d %d %d\n", st.off, st.frames, st.w, st.h, st.num, st.den)}
	}
	return os.write_entire_file(data_path(MOVIE_INDEX), transmute([]u8)strings.to_string(sb)) == nil
}
// the Bink 2 streams in an archive of other files: a header ("KB2" and a version letter, a plausible size, rate and
// length that fits the file) at a multiple of 2048; a stream found is skipped over. false: cancelled or unreadable
@(private = "file")
scan_archive :: proc(t: ^Task, path: string, size: i64, before, total: i64, out: ^[dynamic]Wmp_Stream) -> bool {
	f, err := os.open(path)
	if err != nil {return false}
	defer os.close(f)
	CHUNK :: 8 << 20
	buf := make([]u8, CHUNK, context.temp_allocator)
	at: i64 = 0
	last := time.now()
	for at < size {
		if cancelled(t) {return false}
		n, _ := os.read_at(f, buf, at)
		if n <= 0 {return false}
		next := at + i64(n)
		for k := 0; k + 0x30 <= n; k += 2048 {
			b := buf[k:]
			if b[0] != 'K' || b[1] != 'B' || b[2] != '2' || b[3] < 'a' || b[3] > 'z' {continue}
			l := i64(le32(b[4:]))
			st := Wmp_Stream{off = at + i64(k), frames = le32(b[8:]), w = le32(b[20:]), h = le32(b[24:]), num = le32(b[28:]), den = le32(b[32:])}
			if l < 0x30 || st.off + l + 8 > size || st.frames == 0 || st.frames > 1000000 || st.w == 0 || st.w > 4096 || st.h == 0 || st.h > 4096 || st.num == 0 || st.den == 0 {continue}
			append(out, st)
			next = (st.off + l + 8 + 2047) &~ 2047 // (past the stream: read on from there)
			break
		}
		at = next
		if time.since(last) > 200 * time.Millisecond {
			last = time.now()
			set_status(t, f32(f64(before + at) / f64(max(total, 1))), "Looking for cutscenes in %s (%d%%)", filepath.base(path), int(100 * at / max(size, 1)))
		}
	}
	return true
}
// the zone archives not scanned yet (or of another size since): scanned, the index written. false: cancelled
zone_scan :: proc(t: ^Task, game: string) -> bool {
	idx := read_zone_index(context.temp_allocator)
	list, err := os.read_all_directory_by_path(zone_dir(game), context.temp_allocator)
	if err != nil {return true} // (no zone folder: nothing to scan)
	todo := make([dynamic]os.File_Info, context.temp_allocator)
	total: i64 = 0
	for e in list {
		if !strings.has_suffix(strings.to_lower(e.name, context.temp_allocator), ".bin") {continue}
		size := e.size
		if fi, serr := os.stat(e.fullpath, context.temp_allocator); serr == nil {size = fi.size}
		if z, ok := idx[e.name]; ok && z.size == size {continue}
		e2 := e
		e2.size = size
		append(&todo, e2)
		total += size
	}
	// names no longer there: dropped
	for name in idx {
		found := false
		for e in list {if e.name == name {found = true; break}}
		if !found {delete_key(&idx, name)}
	}
	if len(todo) == 0 {return true}
	logf(t, "Looking for cutscenes in %d zone archives (%.1f GB, once)", len(todo), f64(total) / 1e9)
	done: i64 = 0
	found := 0
	for e in todo {
		streams := make([dynamic]Wmp_Stream, context.temp_allocator)
		if !scan_archive(t, e.fullpath, e.size, done, total, &streams) {
			if cancelled(t) {_ = write_zone_index(idx); return false}
			logf(t, "Could not read %s: skipped", e.name)
			continue
		}
		idx[strings.clone(e.name, context.temp_allocator)] = Zone_Entry{size = e.size, streams = streams}
		found += len(streams)
		done += e.size
		_ = write_zone_index(idx) // (as it goes: a cancel keeps what was scanned)
	}
	logf(t, "Found %d cutscenes in the zone archives", found)
	return true
}

// ---------------------------------------------------------------------------------------------- Convert Movies
@(private = "file")
Convert_State :: struct {
	total, done: int,
	current:     string,
}
@(private = "file")
conv: Convert_State

convert_task :: proc(t: ^Task) {
	game := settings.game_dir
	ff := dep_get(.FFmpeg)
	if ok, why := convert_possible(); !ok {
		log_line(t, why)
		t.failed = true
		return
	}
	if bundle_extract(t, data_dir, {"tools/"}) < 0 {t.failed = true; return}
	ffp := ff.path
	when ODIN_OS == .Windows { 	// (started once first: a security program's block named with its path -- ffmpeg_ready)
		ffp = ffmpeg_ready(t, proc(t: ^Task, p: string) -> bool {
			out := strings.builder_make(context.temp_allocator)
			code, started := run(t, {p, "-hide_banner", "-encoders"}, mode = .Quiet, capture = &out)
			return started && code == 0 && strings.contains(strings.to_string(out), " libx264 ") && strings.contains(strings.to_string(out), " aac ")
		})
		if ffp == "" {t.failed = true; return}
	}
	if !zone_scan(t, game) {return} // (cancelled)
	todo, old := 0, 0
	movies := list_movies(game)
	for m in movies {
		if !m.stub && !m.discarded {todo += m.missing}
		if m.discarded && !m.heads {old += 1}
	}
	if old > 0 {
		logf(t, "%d movies were discarded by an older launcher, which converted only the first of the cutscenes a movie file can hold: the others are gone from them. To get them back, have Steam verify the game's files (Properties > Installed Files > Verify integrity), then Convert Movies again.", old)
	}
	if todo == 0 {
		log_line(t, "Every movie already has its MP4s.")
		set_status(t, 1, "Nothing to convert")
		return
	}
	tool := data_path("tools", "bink2mp4.exe")
	dll := pjoin({game, "alba_data", "prog", "win", "bin", "bink2w32.dll"}, context.temp_allocator)
	dir := movie_dir(game)
	// as many encoder threads as the CPU has threads, less one (options.odin convert_threads)
	threads := fmt.tprintf("%d", convert_threads())
	// the streams without their MP4, a line each (the converter's list: archive, offset, MP4)
	list_path := data_path("tools", "convert_list.txt")
	{
		sb := strings.builder_make(context.temp_allocator)
		for m in movies {
			if m.stub || m.discarded {continue}
			for st in m.streams {if !file_exists(st.mp4) {fmt.sbprintf(&sb, "%s\t%d\t%s\n", win_path(m.wmp), st.off, win_path(st.mp4))}}
		}
		if os.write_entire_file(list_path, transmute([]u8)strings.to_string(sb)) != nil {
			logf(t, "Could not write %s", list_path)
			t.failed = true
			return
		}
	}
	args := []string{"--dll", win_path(dll), "--ffmpeg", win_path(ffp), "--threads", threads, "list", win_path(list_path)}
	cmd: []string
	wine := ""
	when ODIN_OS == .Windows {
		cmd = slice.concatenate([][]string{{tool}, args}, context.temp_allocator)
	} else {
		// (Linux, macOS: through Wine, wine.odin)
		wine = dep_get(.Wine).path
		if !wine_ready(t, wine, tool) {t.failed = true; return}
		cmd = wine_cmd(wine, slice.concatenate([][]string{{tool}, args}, context.temp_allocator))
		logf(t, "Converting through %s", wine)
	}
	conv = {total = todo}
	logf(t, "Converting %d cutscenes (all of them, English and Japanese voices; it can be cancelled and continued later)", todo)
	set_status(t, 0, "Converting: 0 of %d", todo)
	logf(t, "Converting with %s threads", threads)
	code, started := run(t, cmd, on_line = proc(t: ^Task, line: string) {
		// "<in>: 1280x736 (out 1280x720), 5160 frames at 29.970 fps, 4 audio tracks -> <out>" starts one,
		// "  frame N / M (x fps)" is its progress, "  done in N s" ends it
		l := strings.trim_space(line)
		if strings.contains(l, " frames at ") && strings.contains(l, " -> ") {
			conv.current = any_base(l[strings.index(l, " -> ") + 4:]) // (the MP4: an archive holds many)
			set_status(t, f32(conv.done) / f32(max(conv.total, 1)), "Converting %s: cutscene %d of %d", conv.current, conv.done + 1, conv.total)
			return
		}
		if strings.has_prefix(l, "done in") {conv.done += 1}
		if strings.has_prefix(l, "frame ") {
			parts := strings.fields(l, context.temp_allocator)
			if len(parts) >= 4 {
				f, _ := strconv.parse_f64(parts[1])
				n, _ := strconv.parse_f64(parts[3])
				if n > 0 {
					p := (f32(conv.done) + f32(f / n)) / f32(conv.total)
					set_status(t, p, "Converting %s: cutscene %d of %d, frame %d of %d", conv.current, conv.done + 1, conv.total, int(f), int(n))
				}
			}
		}
	})
	if wine != "" {wine_stop(t, wine, dir, cancelled(t))} // (a cancel leaves the converter's FFmpeg running under Wine)
	if cancelled(t) {return}
	if !started || code != 0 {
		log_line(t, "The converter failed.")
		t.failed = true
		return
	}
	set_status(t, 1, "Converted %d cutscenes", conv.done)
}

// ---------------------------------------------------------------------------------------------- Discard Old Movies
// What Discard would do (for its confirmation): movies it would cut down, the bytes it frees, movies it would keep.
discard_plan :: proc(game: string) -> (n: int, bytes: i64, kept: int) {
	for m in list_movies(game) {
		if m.stub || m.discarded || m.embedded {continue}
		if m.has_mp4 {
			n += 1
			bytes += m.size - WMP_KEEP
		} else {
			kept += 1
		}
	}
	return
}

discard_task :: proc(t: ^Task) {
	game := settings.game_dir
	freed: i64 = 0
	cut, kept := 0, 0
	list := list_movies(game)
	for m, i in list {
		if cancelled(t) {break}
		if m.stub || m.discarded || m.embedded {continue}
		if !m.has_mp4 {
			logf(t, "Kept %s: %d of its %d cutscenes have no MP4 yet", filepath.base(m.wmp), m.missing, len(m.streams))
			kept += 1
			continue
		}
		set_status(t, f32(i) / f32(len(list)), "Discarding %s", filepath.base(m.wmp))
		// the streams' headers first (the game's player needs their frame counts and rates): without them, not cut down
		{
			sb := strings.builder_make(context.temp_allocator)
			for s in m.streams {fmt.sbprintf(&sb, "%d %d %d %d %d %d\n", s.off, s.frames, s.w, s.h, s.num, s.den)}
			if os.write_entire_file(strings.concatenate({m.wmp, ".heads"}, context.temp_allocator), transmute([]u8)strings.to_string(sb)) != nil {
				logf(t, "Could not write %s.heads: %s kept", filepath.base(m.wmp), filepath.base(m.wmp))
				t.failed = true
				continue
			}
		}
		f, err := os.open(m.wmp, {.Read, .Write})
		if err == nil {
			err = os.truncate(f, WMP_KEEP)
			os.close(f)
		}
		if err != nil {
			logf(t, "Could not cut down %s: %v", filepath.base(m.wmp), err)
			t.failed = true
			continue
		}
		freed += m.size - WMP_KEEP
		cut += 1
	}
	logf(t, "Discarded %d old movies: %.1f GB freed%s", cut, f64(freed) / 1e9, kept > 0 ? fmt.tprintf(" (%d kept: convert them first)", kept) : "")
	set_status(t, 1, "%.1f GB freed", f64(freed) / 1e9)
}


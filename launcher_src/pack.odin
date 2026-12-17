// The game inside the app (the Cross-Compile tab's Android and iOS Builds): the player's game folder's files put into the
// APKs (apk.odin) or the .app (ios_build.odin), so nothing is copied to the phone by hand. The PC's files are only read.
//
// What goes in (mobile_pack_files): the data folder (alba_data) whole, the game folder's own files beside it, but
//   - .bak files (the PC's cutscenes kept by a PS3 import: Restore PC Cutscenes) are left out, and PS3 .sdat files;
//   - a .wmp movie file goes in as its first 4 KB (the stand-in the game reads the header of: src/runtime/hle_bink.c)
//     unless its whole file is wanted -- iOS with Cutscenes on: there the game's own Bink2 movies play; Android plays
//     the converted MP4s (Convert Movies, beside the .wmp files), which go in with Cutscenes on.
// The writers: a zip written as it goes (Zip_Out: stored entries copied from their files a block at a time, the CRC
// put into the local header afterwards; aligned for the APKs; zip64 past 4 GB for the .ipa) and the files' hashes for
// iOS's CodeResources (file_sha).
package launcher

import "core:crypto/legacy/sha1"
import "core:crypto/sha2"
import "core:fmt"
import hc "core:hash"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"

PACK_DATA_DIR :: "alba_data" // (the game folder's data folder: all that goes into the app)
PACK_BLOCK :: 4 << 20
WMP_STAND_IN :: 4096

// a file of the game in the app
Pack_File :: struct {
	rel:   string, // (in the game folder, / separated: alba_data/...)
	src:   string, // the file here -- or
	data:  []u8, // its bytes (a movie's stand-in)
	size:  i64,
	mtime: i64, // (seconds: the cache key)
}

Pack_Opts :: struct {
	ios:     bool, // (iOS: the .wmp movies whole with movies on, no MP4s; Android: the MP4s, the .wmp stand-ins)
	movies:  bool,
	reduced: map[string]string, // rel -> a file to put in instead (WhiteRecomp's Asset Reducer; none here)
}

@(private = "file")
ends_ci :: proc(s, suf: string) -> bool {return len(s) >= len(suf) && strings.equal_fold(s[len(s) - len(suf):], suf)}

// a PS3 NPDRM file (EDATA / SDAT: "NPD\0" first)
@(private = "file")
ps3_npd :: proc(path: string) -> bool {
	h, err := os.open(path)
	if err != nil {return false}
	defer os.close(h)
	m: [4]u8
	n, _ := os.read_at(h, m[:], 0)
	return n == 4 && m == {'N', 'P', 'D', 0}
}

// the game folder's files for the app, sorted by path; total: their bytes. ok false: the folder is not readable
mobile_pack_files :: proc(t: ^Task, o: Pack_Opts) -> (files: [dynamic]Pack_File, total: i64, nmovies: int, ok: bool) {
	files = make([dynamic]Pack_File, context.allocator)
	root := pjoin({settings.game_dir, PACK_DATA_DIR}, context.temp_allocator)
	if !os.is_dir(root) {logf(t, "No %s in %s: is the game folder right (Home tab)?", PACK_DATA_DIR, settings.game_dir); return}
	walk :: proc(t: ^Task, files: ^[dynamic]Pack_File, dir, rel: string, o: Pack_Opts, nmovies: ^int) -> bool {
		ents, err := os.read_all_directory_by_path(dir, context.temp_allocator)
		if err != nil {logf(t, "Cannot read the folder %s.", dir); return false}
		for e in ents {
			r := strings.concatenate({rel, "/", e.name}, context.allocator)
			if e.type == .Directory {
				if !walk(t, files, e.fullpath, r, o, nmovies) {return false}
				continue
			}
			if ends_ci(e.name, ".bak") || ends_ci(e.name, ".tmp") {continue}
			if ends_ci(e.name, ".sdat") && ps3_npd(e.fullpath) {continue} // (XIII's sys/white_scr?.win32.sdat: the PS3's encrypted copies, 1.5 GB the PC game never opens)
			f := Pack_File{rel = r, src = strings.clone(e.fullpath), size = e.size, mtime = time.to_unix_seconds(e.modification_time)}
			if red, has := o.reduced[r]; has {
				if st, serr := os.stat(red, context.temp_allocator); serr == nil {f.src, f.size, f.mtime = strings.clone(red), st.size, time.to_unix_seconds(st.modification_time)}
			}
			if ends_ci(e.name, ".mp4") {
				if o.ios || !o.movies {continue} // (iOS plays the .wmp files: no MP4 player there)
				nmovies^ += 1
			}
			if ends_ci(e.name, ".wmp") && !(o.ios && o.movies) && e.size > WMP_STAND_IN {
				// (the stand-in: the first 4 KB -- the header the game reads; the movie itself is the MP4 or none)
				fh, ferr := os.open(e.fullpath)
				if ferr != nil {logf(t, "Cannot read %s.", e.fullpath); return false}
				buf := make([]u8, WMP_STAND_IN)
				n, _ := os.read_at(fh, buf, 0)
				os.close(fh)
				if n != WMP_STAND_IN {logf(t, "Cannot read %s.", e.fullpath); return false}
				f.data, f.size = buf, WMP_STAND_IN
			} else if ends_ci(e.name, ".wmp") {nmovies^ += 1}
			append(files, f)
		}
		return true
	}
	if !walk(t, &files, root, PACK_DATA_DIR, o, &nmovies) {return}
	// (and the game folder's own files beside it: LIGHTNING RETURNS' exe, setup.xml, ... -- small; its other folders not)
	if ents, err := os.read_all_directory_by_path(settings.game_dir, context.temp_allocator); err == nil {
		for e in ents {
			if e.type == .Directory || ends_ci(e.name, ".bak") || ends_ci(e.name, ".tmp") || ends_ci(e.name, ".log") {continue}
			append(&files, Pack_File{rel = strings.clone(e.name), src = strings.clone(e.fullpath), size = e.size, mtime = time.to_unix_seconds(e.modification_time)})
		}
	}
	slice.sort_by(files[:], proc(a, b: Pack_File) -> bool {return a.rel < b.rel})
	for f in files {total += f.size}
	ok = true
	return
}

// the list's cache key: every file's path, size and time, and what else decides the app's bytes
pack_key :: proc(files: []Pack_File, extra: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "%s\n", extra)
	for f in files {fmt.sbprintf(&b, "%s %d %d %s\n", f.rel, f.size, f.mtime, f.data != nil ? "stand-in" : "")}
	return strings.to_string(b)
}

// ---- reading a file a block at a time (fn gets each block; false from it stops)
pack_read :: proc(f: Pack_File, buf: []u8, fn: proc(ud: rawptr, block: []u8) -> bool, ud: rawptr) -> bool {
	if f.data != nil {return fn(ud, f.data)}
	h, err := os.open(f.src)
	if err != nil {return false}
	defer os.close(h)
	at: i64 = 0
	for at < f.size {
		n, rerr := os.read_at(h, buf[:min(i64(len(buf)), f.size - at)], at)
		if n <= 0 {return false}
		if !fn(ud, buf[:n]) {return false}
		at += i64(n)
		if rerr != nil && rerr != .EOF && at < f.size {return false}
	}
	return true
}

// a file's SHA-1 and SHA-256 (iOS's CodeResources: hash, hash2)
file_sha :: proc(f: Pack_File, buf: []u8) -> (h1: [20]u8, h2: [32]u8, ok: bool) {
	Ctx :: struct {
		c1: sha1.Context,
		c2: sha2.Context_256,
	}
	c: Ctx
	sha1.init(&c.c1)
	sha2.init_256(&c.c2)
	ok = pack_read(f, buf, proc(ud: rawptr, b: []u8) -> bool {
		c := (^Ctx)(ud)
		sha1.update(&c.c1, b)
		sha2.update(&c.c2, b)
		return true
	}, &c)
	sha1.final(&c.c1, h1[:])
	sha2.final(&c.c2, h2[:])
	return
}

// ---- a zip written as it goes: stored entries
Zip_Out :: struct {
	f:     ^os.File,
	path:  string,
	pos:   i64,
	cd:    [dynamic]u8,
	count: int,
	zip64: bool, // (allowed: the .ipa; an APK may not have it)
	buf:   []u8,
	err:   bool,
}
@(private = "file")
zp16 :: proc(b: ^[dynamic]u8, v: u16) {append(b, u8(v), u8(v >> 8))}
@(private = "file")
zp32 :: proc(b: ^[dynamic]u8, v: u32) {append(b, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))}
@(private = "file")
zp64 :: proc(b: ^[dynamic]u8, v: u64) {zp32(b, u32(v)); zp32(b, u32(v >> 32))}

zip_out_open :: proc(path: string, zip64: bool) -> (z: Zip_Out, ok: bool) {
	f, err := os.open(path, {.Write, .Create, .Trunc}, os.Permissions_Default_File)
	if err != nil {return}
	z.f, z.path, z.zip64 = f, strings.clone(path), zip64
	z.cd = make([dynamic]u8)
	z.buf = make([]u8, PACK_BLOCK)
	return z, true
}
@(private = "file")
zip_write :: proc(z: ^Zip_Out, b: []u8) -> bool {
	if z.err {return false}
	if len(b) > 0 {
		if n, e := os.write(z.f, b); e != nil || n != len(b) {z.err = true; return false}
	}
	z.pos += i64(len(b))
	return true
}
// one entry: name, its bytes from f (or none: a folder, name ending in /); data aligned to align (APKs: 4, the .so
// 16384, the game's files 4096 -- zipalign's 0xd935 extra field pads); mode: Unix mode for the .ipa (0: none);
// progress: fn(ud, bytes) as it copies
zip_out_add :: proc(z: ^Zip_Out, name: string, f: ^Pack_File, align := 1, mode: u32 = 0, progress: proc(ud: rawptr, n: i64) -> bool = nil, ud: rawptr = nil) -> bool {
	size: i64 = f != nil ? f.size : 0
	big := size >= 0xffffffff || z.pos >= 0xffffffff
	if big && !z.zip64 {z.err = true; return false} // (an APK: its files stay under 4 GB, cut into splits)
	h := make([dynamic]u8, 0, 64 + len(name), context.temp_allocator)
	start := z.pos + 30 + i64(len(name))
	xl := big ? 20 : 0
	pad := 0
	if align > 1 {
		pad = 6
		for (start + i64(xl + pad)) % i64(align) != 0 {pad += 1}
	}
	lho := z.pos
	zp32(&h, 0x04034b50)
	zp16(&h, big ? 45 : 10)
	zp16(&h, 0x800) // (UTF-8 names)
	zp16(&h, 0)
	zp16(&h, 0)
	zp16(&h, 0x21)
	zp32(&h, 0) // (the CRC: put in after the data)
	zp32(&h, big ? 0xffffffff : u32(size))
	zp32(&h, big ? 0xffffffff : u32(size))
	zp16(&h, u16(len(name)))
	zp16(&h, u16(xl + pad))
	append(&h, ..transmute([]u8)name)
	if big {zp16(&h, 1); zp16(&h, 16); zp64(&h, u64(size)); zp64(&h, u64(size))}
	if pad > 0 {zp16(&h, 0xd935); zp16(&h, u16(pad - 4)); zp16(&h, u16(align)); for _ in 6 ..< pad {append(&h, 0)}}
	if !zip_write(z, h[:]) {return false}
	crc: u32 = 0
	if f != nil && size > 0 {
		Cp :: struct {
			z:        ^Zip_Out,
			crc:      u32,
			progress: proc(ud: rawptr, n: i64) -> bool,
			ud:       rawptr,
		}
		cp := Cp{z, 0, progress, ud}
		if !pack_read(f^, z.buf, proc(ud: rawptr, b: []u8) -> bool {
				c := (^Cp)(ud)
				c.crc = hc.crc32(b, c.crc)
				if c.progress != nil && !c.progress(c.ud, i64(len(b))) {return false}
				return zip_write(c.z, b)
			}, &cp) {z.err = true; return false}
		crc = cp.crc
		cb := [4]u8{u8(crc), u8(crc >> 8), u8(crc >> 16), u8(crc >> 24)}
		if n, e := os.write_at(z.f, cb[:], lho + 14); e != nil || n != 4 {z.err = true; return false}
	}
	// its central directory record
	cbig := big || lho >= 0xffffffff
	zp32(&z.cd, 0x02014b50)
	zp16(&z.cd, mode != 0 ? 0x031e : 20) // (made by: Unix when a mode is given)
	zp16(&z.cd, cbig ? 45 : 10)
	zp16(&z.cd, 0x800)
	zp16(&z.cd, 0)
	zp16(&z.cd, 0)
	zp16(&z.cd, 0x21)
	zp32(&z.cd, crc)
	zp32(&z.cd, big ? 0xffffffff : u32(size))
	zp32(&z.cd, big ? 0xffffffff : u32(size))
	zp16(&z.cd, u16(len(name)))
	x := make([dynamic]u8, 0, 32, context.temp_allocator)
	if cbig {
		n := 0
		if big {n += 16}
		if lho >= 0xffffffff {n += 8}
		zp16(&x, 1); zp16(&x, u16(n))
		if big {zp64(&x, u64(size)); zp64(&x, u64(size))}
		if lho >= 0xffffffff {zp64(&x, u64(lho))}
	}
	zp16(&z.cd, u16(len(x)))
	zp16(&z.cd, 0)
	zp16(&z.cd, 0)
	zp16(&z.cd, 0)
	zp32(&z.cd, mode << 16)
	zp32(&z.cd, lho >= 0xffffffff ? 0xffffffff : u32(lho))
	append(&z.cd, ..transmute([]u8)name)
	append(&z.cd, ..x[:])
	z.count += 1
	return !z.err
}
// the central directory and the end records; cd_off: where the central directory starts (an APK's signing block goes there)
zip_out_close :: proc(z: ^Zip_Out) -> (cd_off: i64, ok: bool) {
	defer {os.close(z.f); delete(z.cd); delete(z.buf)}
	if z.err {return}
	cd_off = z.pos
	if !zip_write(z, z.cd[:]) {return}
	e := make([dynamic]u8, 0, 128, context.temp_allocator)
	if z.zip64 && (cd_off >= 0xffffffff || z.count >= 0xffff) {
		z64 := z.pos
		zp32(&e, 0x06064b50); zp64(&e, 44); zp16(&e, 45); zp16(&e, 45); zp32(&e, 0); zp32(&e, 0)
		zp64(&e, u64(z.count)); zp64(&e, u64(z.count)); zp64(&e, u64(len(z.cd))); zp64(&e, u64(cd_off))
		zp32(&e, 0x07064b50); zp32(&e, 0); zp64(&e, u64(z64)); zp32(&e, 1)
	} else if cd_off >= 0xffffffff || z.count >= 0xffff {return}
	zp32(&e, 0x06054b50)
	zp16(&e, 0)
	zp16(&e, 0)
	zp16(&e, u16(min(z.count, 0xffff)))
	zp16(&e, u16(min(z.count, 0xffff)))
	zp32(&e, u32(min(i64(len(z.cd)), 0xffffffff)))
	zp32(&e, u32(min(cd_off, 0xffffffff)))
	zp16(&e, 0)
	if !zip_write(z, e[:]) {return}
	return cd_off, true
}

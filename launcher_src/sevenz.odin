// sevenz.odin -- reading a 7z archive (7-Zip's format), as much as the mods imported from one need (2026-12-05: the
// XIII-2 Console Button Prompts mod, buttons.odin): the header (plain, or "encoded": itself packed by a folder), its
// folders, the files' names and sizes and where each is in its folder's output. A folder unpacks when it is one coder
// of Copy, LZMA or LZMA2 (lzma/); anything else (BCJ2 and other filters, AES) is listed but not unpacked -- the mods' data
// files are in plain LZMA2 folders (7-Zip puts executables, BCJ2'd, in folders of their own).
// The format as 7-Zip's 7zFormat.txt has it (public domain); written anew here. Read from a whole file in memory.
package launcher

import "core:os"
import "core:strings"
import "core:unicode/utf16"
import "lzma"

Sz_Coder :: struct {
	id:      u64, // (the method id's bytes, big-endian: 0x21 LZMA2, 0x030101 LZMA, 0 Copy)
	n_in:    int,
	n_out:   int,
	props:   []u8,
}
Sz_Folder :: struct {
	coders:      []Sz_Coder,
	pack_first:  int, // (its first pack stream: the archive's pack streams in folder order)
	n_pack:      int,
	unpack_size: u64, // (its final output's size)
	n_files:     int, // (substreams: files with data in it)
	main_out:    int, // (the output stream no bind pair takes: the folder's own)
}
Sz_File :: struct {
	name:    string,
	size:    u64,
	folder:  int, // (-1: no data -- a folder or an empty file)
	offset:  u64, // (in the folder's output)
	is_dir:  bool,
}
Sz_Archive :: struct {
	data:      []u8, // (the whole file)
	pack_pos:  u64, // (the first pack stream, from the end of the 32-byte signature header)
	pack_size: []u64,
	folders:   []Sz_Folder,
	files:     []Sz_File,
}

@(private = "file")
Sz_R :: struct {
	b:   []u8,
	i:   int,
	bad: bool,
}
@(private = "file")
r_byte :: proc(r: ^Sz_R) -> u8 {
	if r.i >= len(r.b) {r.bad = true; return 0}
	r.i += 1
	return r.b[r.i - 1]
}
// 7z's number: the first byte's high bits say how many more bytes follow (little-endian)
@(private = "file")
r_num :: proc(r: ^Sz_R) -> u64 {
	first := r_byte(r)
	mask: u8 = 0x80
	v: u64
	for i in 0 ..< 8 {
		if first & mask == 0 {
			high := u64(first) & (u64(mask) - 1)
			return v | high << (8 * uint(i))
		}
		v |= u64(r_byte(r)) << (8 * uint(i))
		mask >>= 1
	}
	return v
}
@(private = "file")
r_int :: proc(r: ^Sz_R, limit: int) -> int {
	v := r_num(r)
	if v > u64(limit) {r.bad = true; return 0}
	return int(v)
}
@(private = "file")
r_skip :: proc(r: ^Sz_R, n: u64) {
	if n > u64(len(r.b) - r.i) {r.bad = true; r.i = len(r.b); return}
	r.i += int(n)
}
@(private = "file")
r_bits :: proc(r: ^Sz_R, n: int) -> []bool { 	// (a bit vector, most significant bit first)
	v := make([]bool, n, context.temp_allocator)
	b: u8
	for i in 0 ..< n {
		if i % 8 == 0 {b = r_byte(r)}
		v[i] = b & (0x80 >> uint(i % 8)) != 0
	}
	return v
}
@(private = "file")
r_defined :: proc(r: ^Sz_R, n: int) -> []bool { 	// ("all defined" byte, else the vector)
	if r_byte(r) != 0 {v := make([]bool, n, context.temp_allocator); for &x in v {x = true}; return v}
	return r_bits(r, n)
}
@(private = "file")
r_digests :: proc(r: ^Sz_R, n: int) {d := r_defined(r, n); for x in d {if x {r_skip(r, 4)}}}

@(private = "file")
r_folder :: proc(r: ^Sz_R) -> (f: Sz_Folder) {
	nc := r_int(r, 64)
	f.coders = make([]Sz_Coder, nc)
	tin, tout := 0, 0
	for &c in f.coders {
		flags := r_byte(r)
		idn := int(flags & 0xf)
		for _ in 0 ..< idn {c.id = c.id << 8 | u64(r_byte(r))}
		c.n_in, c.n_out = 1, 1
		if flags & 0x10 != 0 {c.n_in = r_int(r, 64); c.n_out = r_int(r, 64)}
		if flags & 0x20 != 0 {
			n := r_int(r, 1 << 16)
			if r.i + n > len(r.b) {r.bad = true; return}
			c.props = r.b[r.i:r.i + n]
			r.i += n
		}
		if flags & 0x80 != 0 {r.bad = true; return} // (alternative methods: not in any 7-Zip archive)
		tin += c.n_in; tout += c.n_out
	}
	nbind := tout - 1
	bound := make([]bool, max(tout, 1), context.temp_allocator)
	for _ in 0 ..< nbind {_ = r_num(r); o := r_num(r); if o < u64(tout) {bound[o] = true}}
	for b, i in bound {if !b {f.main_out = i; break}}
	f.n_pack = tin - nbind
	if f.n_pack > 1 {for _ in 0 ..< f.n_pack {_ = r_num(r)}}
	f.n_files = 1
	return
}

// StreamsInfo: pack sizes, folders, their output sizes, files per folder (sizes of all but each folder's last file)
@(private = "file")
r_streams :: proc(r: ^Sz_R, a: ^Sz_Archive, sizes: ^[dynamic]u64) {
	for !r.bad {
		t := r_byte(r)
		switch t {
		case 0x00:
			return
		case 0x06: // PackInfo
			a.pack_pos = r_num(r)
			n := r_int(r, 1 << 20)
			a.pack_size = make([]u64, n)
			for !r.bad {
				k := r_byte(r)
				if k == 0 {break}
				if k == 0x09 {for &s in a.pack_size {s = r_num(r)}} else if k == 0x0a {r_digests(r, n)} else {r.bad = true}
			}
		case 0x07: // UnpackInfo
			if r_byte(r) != 0x0b {r.bad = true; return}
			n := r_int(r, 1 << 16)
			if r_byte(r) != 0 {r.bad = true; return} // (external: never)
			a.folders = make([]Sz_Folder, n)
			pf := 0
			for &f in a.folders {f = r_folder(r); f.pack_first = pf; pf += f.n_pack}
			if r_byte(r) != 0x0c {r.bad = true; return}
			for &f in a.folders {
				nout := 0
				for c in f.coders {nout += c.n_out}
				for k in 0 ..< nout {s := r_num(r); if k == f.main_out {f.unpack_size = s}}
			}
			for !r.bad {
				k := r_byte(r)
				if k == 0 {break}
				if k == 0x0a {r_digests(r, len(a.folders))} else {r.bad = true}
			}
		case 0x08: // SubStreamsInfo
			k := r_byte(r)
			if k == 0x0d {for &f in a.folders {f.n_files = r_int(r, 1 << 24)}; k = r_byte(r)}
			for f in a.folders {
				if f.n_files == 0 {continue}
				sum: u64
				for j in 0 ..< f.n_files - 1 {
					s: u64
					if k == 0x09 {s = r_num(r)}
					append(sizes, s); sum += s
					_ = j
				}
				append(sizes, f.unpack_size - sum)
			}
			if k == 0x09 {k = r_byte(r)}
			for k != 0 && !r.bad {
				if k == 0x0a {
					n := 0
					for f in a.folders {n += f.n_files}
					r_digests(r, n)
				} else {r.bad = true}
				k = r_byte(r)
			}
		case:
			r.bad = true
		}
	}
}

// a folder's output (nil: not one of the coders read here, or damaged)
sz_unpack :: proc(a: ^Sz_Archive, fi: int, allocator := context.allocator) -> []u8 {
	if fi < 0 || fi >= len(a.folders) {return nil}
	f := a.folders[fi]
	if len(f.coders) != 1 || f.n_pack != 1 || f.pack_first >= len(a.pack_size) || f.unpack_size > 1 << 30 {return nil}
	at := u64(32) + a.pack_pos
	for k in 0 ..< f.pack_first {at += a.pack_size[k]}
	n := a.pack_size[f.pack_first]
	if at > u64(len(a.data)) || n > u64(len(a.data)) - at {return nil}
	src := a.data[at:at + n]
	out := make([]u8, int(f.unpack_size), allocator)
	ok := false
	c := f.coders[0]
	switch c.id {
	case 0x00: if len(src) >= len(out) {copy(out, src); ok = true}
	case 0x21: ok = lzma.decode_lzma2(src, out)
	case 0x030101: ok = lzma.decode_7z_lzma(src, c.props, out)
	}
	if !ok {delete(out, allocator); return nil}
	return out
}

// the archive at path, read whole (up to max_bytes); "" or what was wrong
sz_open :: proc(path: string, a: ^Sz_Archive, max_bytes := 512 << 20) -> string {
	fi, serr := os.stat(path, context.temp_allocator)
	if serr != nil {return "cannot read it"}
	if fi.size > i64(max_bytes) {return "too big for a mod's archive"}
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {return "cannot read it"}
	a.data = data
	if len(data) < 32 || string(data[:6]) != "7z\xbc\xaf\x27\x1c" {return "not a 7z archive"}
	le64 :: proc(b: []u8, o: int) -> u64 {v: u64; for i in 0 ..< 8 {v |= u64(b[o + i]) << (8 * uint(i))}; return v}
	off, size := le64(data, 12), le64(data, 20)
	if off > u64(len(data)) || size > u64(len(data)) - 32 || 32 + off + size > u64(len(data)) {return "a damaged 7z archive (cut short?)"}
	hdr := data[32 + off:][:size]
	for pass := 0; pass < 4; pass += 1 {
		r := Sz_R{b = hdr}
		t := r_byte(&r)
		if t == 0x17 { 	// an encoded header: a streams info whose folder 0 unpacks to the real header
			e: Sz_Archive
			e.data = data
			dummy: [dynamic]u64
			dummy.allocator = context.temp_allocator
			r_streams(&r, &e, &dummy)
			if r.bad || len(e.folders) == 0 {return "a damaged 7z archive (its header)"}
			h := sz_unpack(&e, 0, context.temp_allocator)
			if h == nil {return "a 7z header packed in a way the launcher cannot read"}
			hdr = h
			continue
		}
		if t != 0x01 {return "a damaged 7z archive (its header)"}
		sizes: [dynamic]u64
		sizes.allocator = context.temp_allocator
		k := r_byte(&r)
		if k == 0x02 {for !r.bad {p := r_byte(&r); if p == 0 {break}; r_skip(&r, r_num(&r))}; k = r_byte(&r)} // (archive properties)
		if k == 0x03 {dummy: Sz_Archive; d2: [dynamic]u64; d2.allocator = context.temp_allocator; r_streams(&r, &dummy, &d2); k = r_byte(&r)}
		if k == 0x04 {
			r_streams(&r, a, &sizes)
			if len(sizes) == 0 {for f in a.folders {append(&sizes, f.unpack_size)}} // (no substreams info: one file a folder)
			k = r_byte(&r)
		}
		if k == 0x05 {
			nf := r_int(&r, 1 << 20)
			empty_stream := make([]bool, nf, context.temp_allocator)
			empty_file := make([]bool, nf, context.temp_allocator)
			names := make([]string, nf, context.temp_allocator)
			n_empty := 0
			for !r.bad {
				p := r_byte(&r)
				if p == 0 {break}
				psz := r_num(&r)
				end := r.i + int(min(psz, u64(len(r.b) - r.i)))
				switch p {
				case 0x0e: empty_stream = r_bits(&r, nf); n_empty = 0; for x in empty_stream {if x {n_empty += 1}}
				case 0x0f: ef := r_bits(&r, n_empty); j := 0; for x, i in empty_stream {if x {empty_file[i] = ef[j]; j += 1}}
				case 0x11:
					if r_byte(&r) != 0 {r.bad = true; break}
					for i in 0 ..< nf {
						u: [dynamic]u16
						u.allocator = context.temp_allocator
						for r.i + 1 < end {
							c := u16(r.b[r.i]) | u16(r.b[r.i + 1]) << 8
							r.i += 2
							if c == 0 {break}
							append(&u, c)
						}
						buf := make([]u8, len(u) * 4, context.temp_allocator)
						n := utf16.decode_to_utf8(buf, u[:])
						names[i] = string(buf[:n])
					}
				}
				r.i = end
			}
			if r.bad {return "a damaged 7z archive (its file list)"}
			a.files = make([]Sz_File, nf)
			fo, si, in_f := 0, 0, 0
			off_in: u64
			for i in 0 ..< nf {
				f := &a.files[i]
				f.name = strings.clone(names[i])
				f.folder = -1
				if empty_stream[i] {f.is_dir = !empty_file[i]; continue}
				for fo < len(a.folders) && in_f >= a.folders[fo].n_files {fo += 1; in_f = 0; off_in = 0}
				if fo >= len(a.folders) || si >= len(sizes) {return "a damaged 7z archive (more files than data)"}
				f.folder, f.size, f.offset = fo, sizes[si], off_in
				off_in += sizes[si]; si += 1; in_f += 1
			}
		}
		if r.bad {return "a damaged 7z archive (its header)"}
		return ""
	}
	return "a damaged 7z archive (its header)"
}

sz_close :: proc(a: ^Sz_Archive) {
	delete(a.data)
	for f in a.files {delete(f.name)}
	delete(a.files)
	for f in a.folders {delete(f.coders)}
	delete(a.folders)
	delete(a.pack_size)
	a^ = {}
}

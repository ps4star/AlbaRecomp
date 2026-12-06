// vcdiff.odin -- a VCDIFF (RFC 3284) decoder: the xdelta3 patches of mods (the Mega Patch's Console Content Patch:
// white_img / filelist .xdelta files). xdelta3's own additions read: the application header (VCD_APPHEADER) and the
// window's Adler-32 (VCD_ADLER32, checked). Not read: secondary compression (VCD_DECOMPRESS) and a code table of the
// patch's own (VCD_CODETABLE) -- an error, not a wrong result. The source is read a window's source segment at a time
// (src_read); the target is handed out a window at a time (emit), in order. 2026-11-30.
package launcher

Vcd_Inst :: struct {
	type1, size1, mode1, type2, size2, mode2: u8, // type: 0 NOOP, 1 ADD, 2 RUN, 3 COPY
}

@(private = "file")
vcd_table: [256]Vcd_Inst
@(private = "file")
vcd_table_made: bool

// RFC 3284 5.6: the default code table
@(private = "file")
vcd_make_table :: proc() {
	if vcd_table_made {return}
	vcd_table_made = true
	k := 0
	vcd_table[k] = {2, 0, 0, 0, 0, 0}; k += 1 // RUN 0
	vcd_table[k] = {1, 0, 0, 0, 0, 0}; k += 1 // ADD 0
	for s in 1 ..= 17 {vcd_table[k] = {1, u8(s), 0, 0, 0, 0}; k += 1}
	for m in 0 ..< 9 {
		vcd_table[k] = {3, 0, u8(m), 0, 0, 0}; k += 1
		for s in 4 ..= 18 {vcd_table[k] = {3, u8(s), u8(m), 0, 0, 0}; k += 1}
	}
	for m in 0 ..< 6 {
		for a in 1 ..= 4 {
			for s in 4 ..= 6 {vcd_table[k] = {1, u8(a), 0, 3, u8(s), u8(m)}; k += 1}
		}
	}
	for m in 6 ..< 9 {
		for a in 1 ..= 4 {vcd_table[k] = {1, u8(a), 0, 3, 4, u8(m)}; k += 1}
	}
	for m in 0 ..< 9 {vcd_table[k] = {3, 4, u8(m), 1, 1, 0}; k += 1}
	assert(k == 256)
}

Vcd_Reader :: struct {
	b:   []u8,
	pos: int,
	bad: bool,
}

@(private = "file")
vcd_byte :: proc(r: ^Vcd_Reader) -> u8 {
	if r.pos >= len(r.b) {r.bad = true; return 0}
	v := r.b[r.pos]
	r.pos += 1
	return v
}
// RFC 3284 2: base-128, most significant first
@(private = "file")
vcd_int :: proc(r: ^Vcd_Reader) -> u64 {
	v: u64
	for i in 0 ..< 10 {
		c := vcd_byte(r)
		if r.bad {return 0}
		v = v << 7 | u64(c & 0x7f)
		if c & 0x80 == 0 {return v}
		_ = i
	}
	r.bad = true
	return 0
}
@(private = "file")
vcd_bytes :: proc(r: ^Vcd_Reader, n: u64) -> []u8 {
	if n > u64(len(r.b) - r.pos) {r.bad = true; return nil}
	s := r.b[r.pos:][:n]
	r.pos += int(n)
	return s
}

@(private = "file")
vcd_adler32 :: proc(b: []u8) -> u32 {
	a, s: u32 = 1, 0
	i := 0
	for i < len(b) {
		n := min(len(b) - i, 5552)
		for c in b[i:][:n] {a += u32(c); s += a}
		a %= 65521; s %= 65521
		i += n
	}
	return s << 16 | a
}

// src_read(pos, buf): the source's bytes at pos into buf (all of them: false when it cannot); emit(target_pos, bytes):
// a window of the target. Returns "" or what was wrong.
vcdiff_apply :: proc(patch: []u8, src_read: proc(pos: u64, buf: []u8, data: rawptr) -> bool, emit: proc(pos: u64, b: []u8, data: rawptr) -> bool, data: rawptr) -> string {
	vcd_make_table()
	r := Vcd_Reader{b = patch}
	if len(patch) < 5 || patch[0] != 0xd6 || patch[1] != 0xc3 || patch[2] != 0xc4 || patch[3] != 0 {return "not a VCDIFF file"}
	r.pos = 4
	hi := vcd_byte(&r)
	if hi & 0x01 != 0 {return "secondary compression is not supported"}
	if hi & 0x02 != 0 {return "a code table of its own is not supported"}
	if hi & 0x04 != 0 {_ = vcd_bytes(&r, vcd_int(&r))} // (xdelta3's application header: the file names)
	src_buf := make([dynamic]u8, context.temp_allocator)
	tgt := make([dynamic]u8, context.temp_allocator)
	tpos: u64
	for r.pos < len(r.b) {
		wi := vcd_byte(&r)
		src_len, src_pos: u64
		if wi & 0x03 == 0x03 {return "a window with both a source and a target segment"}
		if wi & 0x02 != 0 {return "a window copying from the target (not supported)"}
		if wi & 0x01 != 0 {src_len = vcd_int(&r); src_pos = vcd_int(&r)}
		_ = vcd_int(&r) // (the delta encoding's length)
		tlen := vcd_int(&r)
		di := vcd_byte(&r)
		if di != 0 {return "a compressed section (secondary compression) is not supported"}
		dlen, ilen, alen := vcd_int(&r), vcd_int(&r), vcd_int(&r)
		ck: u32
		has_ck := wi & 0x04 != 0
		if has_ck {ck = u32(vcd_byte(&r)) << 24 | u32(vcd_byte(&r)) << 16 | u32(vcd_byte(&r)) << 8 | u32(vcd_byte(&r))}
		ds := Vcd_Reader{b = vcd_bytes(&r, dlen)}
		is := Vcd_Reader{b = vcd_bytes(&r, ilen)}
		as := Vcd_Reader{b = vcd_bytes(&r, alen)}
		if r.bad || tlen > 1 << 30 || src_len > 1 << 30 {return "a damaged window"}
		resize(&src_buf, int(src_len))
		if src_len > 0 && !src_read(src_pos, src_buf[:], data) {return "the original file is too short (another version of the game?)"}
		resize(&tgt, 0)
		reserve(&tgt, int(tlen))
		near: [4]u64
		same: [3 * 256]u64
		next_near := 0
		for is.pos < len(is.b) {
			ins := vcd_table[vcd_byte(&is)]
			for h in 0 ..< 2 {
				typ, size, mode := h == 0 ? ins.type1 : ins.type2, u64(h == 0 ? ins.size1 : ins.size2), h == 0 ? ins.mode1 : ins.mode2
				if typ == 0 {continue}
				if size == 0 {size = vcd_int(&is)}
				if is.bad || u64(len(tgt)) + size > tlen {return "a damaged window (its instructions)"}
				switch typ {
				case 1: // ADD
					append(&tgt, ..vcd_bytes(&ds, size))
				case 2: // RUN
					c := vcd_byte(&ds)
					for _ in 0 ..< size {append(&tgt, c)}
				case 3: // COPY
					here := src_len + u64(len(tgt))
					addr: u64
					switch {
					case mode == 0: addr = vcd_int(&as)
					case mode == 1: addr = here - vcd_int(&as)
					case mode < 6: addr = near[mode - 2] + vcd_int(&as)
					case: addr = same[int(mode - 6) * 256 + int(vcd_byte(&as))]
					}
					near[next_near] = addr; next_near = (next_near + 1) % 4
					same[addr % (3 * 256)] = addr
					if addr >= here {return "a damaged window (a copy from ahead)"}
					for i in 0 ..< size {
						a := addr + i
						append(&tgt, a < src_len ? src_buf[a] : tgt[a - src_len])
					}
				}
				if ds.bad || as.bad {return "a damaged window (its data)"}
			}
		}
		if u64(len(tgt)) != tlen {return "a damaged window (its size)"}
		if has_ck && vcd_adler32(tgt[:]) != ck {return "the result is not what the patch makes (another version of the game?)"}
		if !emit(tpos, tgt[:], data) {return "the result could not be written"}
		tpos += tlen
	}
	if r.bad {return "the patch is cut short"}
	return ""
}

// the target's size and how far into the source the patch reads, from its windows' headers only (ok false: not a VCDIFF
// this decoder reads, or damaged) -- for saying why a game file does not take a patch (megapatch.odin mp_install_why)
vcdiff_sizes :: proc(patch: []u8) -> (target, src_end: u64, ok: bool) {
	r := Vcd_Reader{b = patch}
	if len(patch) < 5 || patch[0] != 0xd6 || patch[1] != 0xc3 || patch[2] != 0xc4 || patch[3] != 0 {return}
	r.pos = 4
	hi := vcd_byte(&r)
	if hi & 0x03 != 0 {return}
	if hi & 0x04 != 0 {_ = vcd_bytes(&r, vcd_int(&r))}
	for r.pos < len(r.b) {
		wi := vcd_byte(&r)
		if wi & 0x03 == 0x03 {return}
		if wi & 0x03 != 0 {
			l := vcd_int(&r)
			p := vcd_int(&r)
			if wi & 0x01 != 0 {src_end = max(src_end, p + l)}
		}
		_ = vcd_int(&r) // (the delta encoding's length)
		tlen := vcd_int(&r)
		_ = vcd_byte(&r)
		dlen, ilen, alen := vcd_int(&r), vcd_int(&r), vcd_int(&r)
		if wi & 0x04 != 0 {_ = vcd_bytes(&r, 4)}
		_ = vcd_bytes(&r, dlen)
		_ = vcd_bytes(&r, ilen)
		_ = vcd_bytes(&r, alen)
		if r.bad {return}
		target += tlen
	}
	return target, src_end, true
}

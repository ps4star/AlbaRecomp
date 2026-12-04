// filelist2.odin -- FINAL FANTASY XIII-2's archive file lists (alba_data/sys filelist*.win32.bin): their encryption and
// their contents, for the Mega Patch (DLC) import (megapatch.odin). 2026-11-30.
//
// The file: a 32-byte header (0x00 16 bytes: the MD5 of the list, as the modding tools write it -- the game's own do not match it, so not checked; the key's source, 0x10 the encrypted body's size D big-endian, 0x14 the tag
// 78 34 e0 1d), then D + 8 encrypted bytes (the list; its size D again, little-endian; a checksum: the sum of every 4th
// byte of the list), then 8 zero bytes.
// The encryption: 8-byte blocks. A 264-byte key table from 4 of the header's bytes (0, 2, 9, 12): its first 8 bytes
// mixed from them, each next 8 the previous ones (a u64) times 5. Block n (at 8n): its bytes' chain (each the XOR of it and
// the one before; the first with n ^ 0x45) shifted by 0xc0 - the sum of the table's 8 bytes at (8n & 0xf8); then, as a
// u64, minus those 8 bytes (a u64), XOR (8n | 8n << 10 | 8n << 20 | 8n << 30) + 0xa1652347, XOR those 8 bytes again, and
// its halves swapped. Encryption is that backwards. (The algorithm as the community's tools have it -- Surihix's
// WhiteBinTools, ff13crypt -- written anew here; checked on the game's own lists: decrypted, their size and checksum
// match; encrypted again, the same bytes.)
//
// The list (decrypted): u32 chunk table offset, u32 chunk data offset (both from the list's start), u32 file count; then
// file count entries of 8 bytes (u32 file code, u16 info position: bits 0..14 its offset in the chunk, bit 15 the chunk
// number's low bit; u8 the chunk number >> 1; u8 the file's type); the chunk table (12 bytes each: size, compressed size,
// offset from the chunk data); the chunks: zlib streams of "pos:size:csize:path\0" texts (hex; pos in 2048-byte
// sectors; size = csize: stored as it is, else zlib).
package launcher

import "core:compress/deflate"
import "core:crypto/legacy/md5"
import "core:fmt"
import "core:strconv"
import "core:strings"

@(private = "file")
fl2_le32 :: proc(b: []u8, o: int) -> u32 {return u32(b[o]) | u32(b[o + 1]) << 8 | u32(b[o + 2]) << 16 | u32(b[o + 3]) << 24}
@(private = "file")
fl2_put32 :: proc(b: []u8, o: int, v: u32) {b[o] = u8(v); b[o + 1] = u8(v >> 8); b[o + 2] = u8(v >> 16); b[o + 3] = u8(v >> 24)}
@(private = "file")
fl2_le64 :: proc(b: []u8, o: int) -> u64 {return u64(fl2_le32(b, o)) | u64(fl2_le32(b, o + 4)) << 32}
@(private = "file")
fl2_put64 :: proc(b: []u8, o: int, v: u64) {fl2_put32(b, o, u32(v)); fl2_put32(b, o + 4, u32(v >> 32))}

@(private = "file")
fl2_table :: proc(h: []u8) -> (t: [264]u8) {
	// (the header's bytes as one int, sign-extended to 64 bits as the tools do)
	s := u64(i64(i32(u32(h[9]) << 24 | u32(h[12]) << 16 | u32(h[2]) << 8 | u32(h[0]))))
	bswap :: proc(v: u32) -> u32 {return v >> 24 | (v >> 8) & 0xff00 | (v << 8) & 0xff0000 | v << 24}
	a := bswap(u32(s >> 32)); a = a << 8 | a >> 24
	b := bswap(u32(s)); b = b >> 16 | b << 16
	fl2_put32(t[:], 0, b)
	fl2_put32(t[:], 4, a)
	t[0] += 0x45
	for i in 1 ..< 8 {t[i] = u8((int(t[i]) + 0xd4 + int(t[i - 1])) ~ (int(t[i - 1]) << 2) ~ 0x45)}
	for i in 1 ..< 33 {fl2_put64(t[:], i * 8, fl2_le64(t[:], (i - 1) * 8) * 5)}
	return
}

@(private = "file")
fl2_crypt :: proc(t: ^[264]u8, body: []u8, encrypt: bool) {
	for n in 0 ..< len(body) / 8 {
		c := u64(n) * 8
		off := int(c & 0xf8)
		sum: u8
		for k in 0 ..< 8 {sum += t[off + k]}
		x := fl2_le64(t[:], off)
		sp := (c | c << 10 | c << 20 | c << 30) + 0xa1652347
		blk := body[n * 8:][:8]
		if !encrypt {
			d: [8]u8
			prev := u8(n) ~ 0x45
			for k in 0 ..< 8 {d[k] = (blk[k] ~ prev) + 0xc0 - sum; prev = blk[k]}
			w := ((fl2_le64(d[:], 0) - x) ~ sp) ~ x
			fl2_put64(blk, 0, w >> 32 | w << 32)
		} else {
			w := fl2_le64(blk, 0)
			w = w >> 32 | w << 32
			v := ((w ~ x) ~ sp) + x
			d: [8]u8
			fl2_put64(d[:], 0, v)
			prev := u8(n) ~ 0x45
			for k in 0 ..< 8 {blk[k] = (d[k] - 0xc0 + sum) ~ prev; prev = blk[k]}
		}
	}
}

// the list of an encrypted file (a new buffer: the header and all, decrypted), or "" and what was wrong
fl2_decrypt :: proc(file: []u8) -> ([]u8, string) {
	if len(file) < 40 || fl2_le32(file, 0x14) != 0x1de03478 {return nil, "not an encrypted file list"}
	d := int(u32(file[0x10]) << 24 | u32(file[0x11]) << 16 | u32(file[0x12]) << 8 | u32(file[0x13]))
	if d % 8 != 0 || 0x20 + d + 8 > len(file) {return nil, "a damaged file list (its size)"}
	out := make([]u8, len(file))
	copy(out, file)
	t := fl2_table(file)
	fl2_crypt(&t, out[0x20:][:d + 8], false)
	sum: u32
	for i := 0; i < d; i += 4 {sum += u32(out[0x20 + i])}
	// (the trailer's size proves the key; its checksum is 0 in lists ffxiiicrypt -e encrypted -- the HD Project's white_img
	// list, 2026-12-04 issue #16: the Console DLC was refused with HD Textures on -- and the game does not check it)
	stored := fl2_le32(out, 0x20 + d + 4)
	if int(fl2_le32(out, 0x20 + d)) != d || (stored != sum && stored != 0) {delete(out); return nil, "a file list that does not decrypt (another game version?)"}
	return out, ""
}

// an encrypted file of a list (dec: a header of the game's, then the list; its size field, trailer and checksum set here)
fl2_encrypt :: proc(dec: []u8) -> []u8 {
	d := len(dec) - 0x20
	out := make([]u8, 0x20 + d + 16) // (and 8 zero bytes after the trailer, as the game's lists end)
	copy(out, dec[:0x20])
	copy(out[0x20:], dec[0x20:])
	out[0x10] = u8(d >> 24); out[0x11] = u8(d >> 16); out[0x12] = u8(d >> 8); out[0x13] = u8(d)
	{ // (the header's first 16 bytes: the list's MD5 -- the key comes from them)
		ctx: md5.Context
		md5.init(&ctx)
		md5.update(&ctx, out[0x20:][:d])
		md5.final(&ctx, out[:16])
	}
	sum: u32
	for i := 0; i < d; i += 4 {sum += u32(out[0x20 + i])}
	fl2_put32(out, 0x20 + d, u32(d))
	fl2_put32(out, 0x20 + d + 4, sum)
	t := fl2_table(out)
	fl2_crypt(&t, out[0x20:][:d + 8], true)
	return out
}

Fl2_Entry :: struct {
	code:      u32,
	type:      u8,
	pos:       u64, // (sectors of 2048 bytes)
	size:      u64,
	csize:     u64,
	path:      string,
	chunk:     int, // (where its text is: chunk, offset in it -- the original list's)
	info:      int,
}

Fl2_List :: struct {
	header:  [0x20]u8,
	entries: []Fl2_Entry,
	chunks:  [][]u8, // (each decompressed)
}

// the list's entries (dec: fl2_decrypt's result); "" or what was wrong
fl2_parse :: proc(dec: []u8, l: ^Fl2_List) -> string {
	if len(dec) < 0x2c {return "a damaged file list"}
	copy(l.header[:], dec[:0x20])
	body := dec[0x20:]
	d := int(u32(dec[0x10]) << 24 | u32(dec[0x11]) << 16 | u32(dec[0x12]) << 8 | u32(dec[0x13]))
	if d <= 12 || d > len(body) {return "a damaged file list"}
	body = body[:d]
	ct, cd, n := int(fl2_le32(body, 0)), int(fl2_le32(body, 4)), int(fl2_le32(body, 8))
	if n <= 0 || 12 + n * 8 > d || ct > d || cd > d {return "a damaged file list (its header)"}
	l.entries = make([]Fl2_Entry, n)
	nch := 0
	for i in 0 ..< n {
		e := body[12 + i * 8:]
		ip := int(u32(e[4]) | u32(e[5]) << 8)
		l.entries[i] = {code = fl2_le32(e, 0), chunk = int(e[6]) << 1 | ip >> 15, info = ip & 0x7fff, type = e[7]}
		nch = max(nch, l.entries[i].chunk + 1)
	}
	if ct + nch * 12 > d {return "a damaged file list (its chunk table)"}
	l.chunks = make([][]u8, nch)
	for c in 0 ..< nch {
		size, csize, at := int(fl2_le32(body, ct + c * 12)), int(fl2_le32(body, ct + c * 12 + 4)), cd + int(fl2_le32(body, ct + c * 12 + 8))
		if at + csize > d || size > 1 << 24 {return "a damaged file list (a chunk)"}
		buf: [dynamic]u8
		if deflate.inflate_zlib_from_bytes(&buf, body[at:][:csize], size) != nil || len(buf) != size {return "a damaged file list (a chunk does not decompress)"}
		l.chunks[c] = buf[:]
	}
	for &e in l.entries {
		ch := l.chunks[e.chunk]
		if e.info >= len(ch) {return "a damaged file list (an entry)"}
		end := e.info
		for end < len(ch) && ch[end] != 0 {end += 1}
		parts := strings.split(string(ch[e.info:end]), ":", context.temp_allocator)
		if len(parts) < 4 {return fmt.tprintf("a damaged file list (entry '%s')", string(ch[e.info:end]))}
		ok1, ok2, ok3: bool
		e.pos, ok1 = strconv.parse_u64_of_base(parts[0], 16)
		e.size, ok2 = strconv.parse_u64_of_base(parts[1], 16)
		e.csize, ok3 = strconv.parse_u64_of_base(parts[2], 16)
		if !ok1 || !ok2 || !ok3 {return fmt.tprintf("a damaged file list (entry '%s')", string(ch[e.info:end]))}
		e.path = strings.join(parts[3:], ":") // (a path with ':' in it: none known)
	}
	return ""
}

// zlib's stored blocks (no compressor in Odin's core: the game's inflate takes them)
@(private = "file")
fl2_zstore :: proc(b: []u8) -> []u8 {
	out := make([dynamic]u8, 0, len(b) + len(b) / 65535 * 5 + 16)
	append(&out, 0x78, 0x01)
	i := 0
	for {
		n := min(len(b) - i, 65535)
		last := i + n == len(b)
		append(&out, last ? 1 : 0, u8(n), u8(n >> 8), u8(~u16(n)), u8(~u16(n) >> 8))
		append(&out, ..b[i:][:n])
		i += n
		if last {break}
	}
	a, s: u32 = 1, 0
	for c in b {a = (a + u32(c)) % 65521; s = (s + a) % 65521}
	v := s << 16 | a
	append(&out, u8(v >> 24), u8(v >> 16), u8(v >> 8), u8(v))
	return out[:]
}

// the list written again (decrypted; fl2_encrypt then): the entries in their order, each chunk's texts as the entries
// have them (the original chunk boundaries kept, at most 32 KB each: the info position's 15 bits). The chunks are
// stored, not compressed. "" or what was wrong.
fl2_build :: proc(l: ^Fl2_List) -> ([]u8, string) {
	nch := len(l.chunks)
	texts := make([][dynamic]u8, nch, context.temp_allocator)
	infos := make([]int, len(l.entries), context.temp_allocator)
	for &e, i in l.entries {
		t := &texts[e.chunk]
		infos[i] = len(t)
		s := fmt.tprintf("%x:%x:%x:%s", e.pos, e.size, e.csize, e.path)
		append(t, ..transmute([]u8)s)
		append(t, 0)
	}
	if len(texts) > 0 {append(&texts[nch - 1], ..transmute([]u8)string("end\x00"))}
	for i in 0 ..< len(l.entries) {if infos[i] > 0x7fff {return nil, "a file list chunk would be too big"}}
	out := make([dynamic]u8, 0x20 + 12 + len(l.entries) * 8 + nch * 12)
	copy(out[:], l.header[:])
	n := len(l.entries)
	ct := 12 + n * 8
	cd := ct + nch * 12
	fl2_put32(out[0x20:], 0, u32(ct)); fl2_put32(out[0x20:], 4, u32(cd)); fl2_put32(out[0x20:], 8, u32(n))
	for &e, i in l.entries {
		o := 0x20 + 12 + i * 8
		fl2_put32(out[:], o, e.code)
		ip := u16(infos[i]) | u16(e.chunk & 1) << 15
		out[o + 4] = u8(ip); out[o + 5] = u8(ip >> 8); out[o + 6] = u8(e.chunk >> 1); out[o + 7] = e.type
	}
	at := 0
	for t, c in texts {
		z := fl2_zstore(t[:])
		o := 0x20 + ct + c * 12
		fl2_put32(out[:], o, u32(len(t))); fl2_put32(out[:], o + 4, u32(len(z))); fl2_put32(out[:], o + 8, u32(at))
		append(&out, ..z)
		at += len(z)
	}
	for (len(out) - 0x20) % 8 != 0 {append(&out, 0)}
	return out[:], ""
}

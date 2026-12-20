// The Android build's output (the Cross-Compile tab's Android ARM64, cross.odin): AlbaRecomp.apk, written here --
// no Android SDK, no Java -- and a README.txt.
//
// The APK is a zip of
//   AndroidManifest.xml, resources.arsc, res/   compiled once with Android's own tool (tools/android_sysroot.sh) and carried
//                                         in the bundle (cross/android_arm64/apk/)
//   assets/AlbaRecomp.cfg                the Options tab's game options (the app reads it: src/runtime/xrc_android.c)
//   lib/arm64-v8a/libmain.so              the game
// every entry stored (not compressed: the game is mostly code and data that compress little), 4-byte aligned and the
// library on a 16 KB boundary (an extra field of zipalign's kind), then signed with APK Signature Scheme v2 (what
// Android 7 and later check; the app needs Android 10): ECDSA P-256 with SHA-256 over the zip's 1 MB chunks.
// The key is the player's own, made at their first Android build and kept in the data dir (android_key.bin) with its
// self-signed certificate (android_cert.der): Android installs an update of an app only when it is signed by the same
// one, so the same pair signs every build. (Lose them, and the next build installs only after the old app is removed.)
package launcher

import "core:crypto"
import "core:crypto/ecdsa"
import "core:crypto/sha2"
import "core:encoding/asn1"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import dt "core:time"

@(private = "file")
APK_ALGO_ECDSA_SHA256 :: u32(0x0201)
@(private = "file")
APK_V2_ID :: u32(0x7109871a)

@(private = "file")
put_u16 :: proc(b: ^[dynamic]u8, v: u16) {append(b, u8(v), u8(v >> 8))}
@(private = "file")
put_u32 :: proc(b: ^[dynamic]u8, v: u32) {append(b, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))}
@(private = "file")
put_u64 :: proc(b: ^[dynamic]u8, v: u64) {put_u32(b, u32(v)); put_u32(b, u32(v >> 32))}
// a length-prefixed (u32) block
@(private = "file")
put_lp :: proc(b: ^[dynamic]u8, data: []u8) {put_u32(b, u32(len(data))); append(b, ..data)}

// the signing key and its certificate: the data dir's, or a new pair (written there)
@(private = "file")
apk_key :: proc(t: ^Task, priv: ^ecdsa.Private_Key) -> (cert: []u8, ok: bool) {
	key_path, cert_path := data_path("android_key.bin"), data_path("android_cert.der")
	kb, kerr := os.read_entire_file(key_path, context.temp_allocator)
	cb, cerr := os.read_entire_file(cert_path, context.temp_allocator)
	if kerr == nil && cerr == nil && len(kb) == 32 && len(cb) > 0 && ecdsa.private_key_set_bytes(priv, .SECP256R1, kb) {
		return cb, true
	}
	// none here: an earlier data folder's (the old place, or the one beside the launcher) -- the same key, so this build
	// still installs over the app that one signed. (A new key: Android refuses the update until the app is uninstalled
	// -- some phones only say the APK is damaged, Alba #28)
	{
		home := launcher_home()
		for d in ([]string{data_dir_old(), home != "" ? pjoin({home, DATA_FOLDER_NAME}, context.temp_allocator) : ""}) {
			if d == "" || path_same(d, data_dir) {continue}
			k2, e1 := os.read_entire_file(pjoin({d, "android_key.bin"}, context.temp_allocator), context.temp_allocator)
			c2, e2 := os.read_entire_file(pjoin({d, "android_cert.der"}, context.temp_allocator), context.temp_allocator)
			if e1 == nil && e2 == nil && len(k2) == 32 && len(c2) > 0 && ecdsa.private_key_set_bytes(priv, .SECP256R1, k2) {
				_ = os.write_entire_file(key_path, k2)
				_ = os.write_entire_file(cert_path, c2)
				logf(t, "The APK signing key of %s is used (copied here): the APK installs over the app that folder's builds signed.", d)
				return c2, true
			}
		}
	}
	if !crypto.HAS_RAND_BYTES || !ecdsa.private_key_generate(priv, .SECP256R1) {
		log_line(t, "Cannot make the APK's signing key (no random numbers from the system).")
		return nil, false
	}
	pub: ecdsa.Public_Key
	ecdsa.public_key_set_priv(&pub, priv)
	pk: [65]u8
	ecdsa.public_key_bytes(&pub, pk[:])
	// the self-signed X.509 certificate: CN=AlbaRecomp, valid 2026-2049, its serial from the public key
	OID_ECDSA_SHA256 := []u8{0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02}
	OID_EC_PUBKEY := []u8{0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01}
	OID_P256 := []u8{0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07}
	OID_CN := []u8{0x55, 0x04, 0x03}
	serial: [8]u8
	{
		h: [32]u8
		c: sha2.Context_256
		sha2.init_256(&c)
		sha2.update(&c, pk[:])
		sha2.final(&c, h[:])
		copy(serial[:], h[:8])
		serial[0] &= 0x7f
		serial[0] |= 0x01
	}
	cn_attr := [2]asn1.Value{asn1.object_identifier(OID_CN), asn1.primitive(asn1.universal(.UTF8_String), transmute([]u8)string("AlbaRecomp"))}
	cn_seq := [1]asn1.Value{asn1.sequence(cn_attr[:])}
	rdn := [1]asn1.Value{asn1.set(cn_seq[:])}
	name := asn1.sequence(rdn[:])
	algo_kids := [1]asn1.Value{asn1.object_identifier(OID_ECDSA_SHA256)}
	algo := asn1.sequence(algo_kids[:])
	nb, _ := dt.components_to_time(2026, 1, 1, 0, 0, 0)
	na, _ := dt.components_to_time(2049, 12, 31, 23, 59, 59)
	validity_kids := [2]asn1.Value{asn1.time(nb), asn1.time(na)}
	spki_algo_kids := [2]asn1.Value{asn1.object_identifier(OID_EC_PUBKEY), asn1.object_identifier(OID_P256)}
	spki_kids := [2]asn1.Value{asn1.sequence(spki_algo_kids[:]), asn1.bit_string_octets(pk[:])}
	spki := asn1.sequence(spki_kids[:])
	version := [1]asn1.Value{asn1.integer_unsigned([]u8{2})}
	tbs_kids := [7]asn1.Value {
		asn1.context_explicit(0, version[:]),
		asn1.integer_unsigned(serial[:]),
		algo,
		name,
		asn1.sequence(validity_kids[:]),
		name,
		spki,
	}
	tbs, terr := asn1.marshal(asn1.sequence(tbs_kids[:]), context.temp_allocator)
	if terr != .None {log_line(t, "Cannot make the APK's certificate."); return nil, false}
	sig, sok := ecdsa.sign_asn1(priv, .SHA256, tbs, context.temp_allocator)
	if !sok {log_line(t, "Cannot sign the APK's certificate."); return nil, false}
	cert_kids := [3]asn1.Value{asn1.raw(tbs), algo, asn1.bit_string_octets(sig)}
	der, derr := asn1.marshal(asn1.sequence(cert_kids[:]), context.temp_allocator)
	if derr != .None {log_line(t, "Cannot make the APK's certificate."); return nil, false}
	kb2: [32]u8
	ecdsa.private_key_bytes(priv, kb2[:])
	if os.write_entire_file(key_path, kb2[:]) != nil || os.write_entire_file(cert_path, der) != nil {
		logf(t, "Cannot keep the APK's signing key in %s.", key_path)
		return nil, false
	}
	logf(t, "A new signing key for your APKs: %s (keep it: an update installs over the app only when signed by the same key)", key_path)
	logf(t, "(If %s is already on the device from an APK signed with another key -- another data folder or computer, or RecompLauncher -- Android refuses this one, and some phones only say the APK is damaged. Then uninstall the app first: the saves stay in the \"%s Saves\" folder on the phone, but the game files in its own folder go with it.)", GAME_NAME, GAME_NAME)
	return der, true
}

@(private = "file")
Zip_Entry :: struct {
	name:  string,
	data:  []u8,
	align: int,
}

// the APK Signing Block (APK Signature Scheme v2) of a content digest: the signer (the digest, the certificate, no
// attributes), its ECDSA signature, the public key
@(private = "file")
apk_sig_block :: proc(t: ^Task, digest: [32]u8) -> (block: []u8, ok: bool) {
	priv: ecdsa.Private_Key
	cert, kok := apk_key(t, &priv)
	if !kok {return}
	pub: ecdsa.Public_Key
	ecdsa.public_key_set_priv(&pub, &priv)
	pk: [65]u8
	ecdsa.public_key_bytes(&pub, pk[:])
	OID_EC_PUBKEY := []u8{0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01}
	OID_P256 := []u8{0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07}
	spki_algo_kids := [2]asn1.Value{asn1.object_identifier(OID_EC_PUBKEY), asn1.object_identifier(OID_P256)}
	spki_kids := [2]asn1.Value{asn1.sequence(spki_algo_kids[:]), asn1.bit_string_octets(pk[:])}
	spki, serr := asn1.marshal(asn1.sequence(spki_kids[:]), context.temp_allocator)
	if serr != .None {return}
	digest := digest
	signed := make([dynamic]u8, context.temp_allocator)
	{
		one := make([dynamic]u8, context.temp_allocator)
		put_u32(&one, APK_ALGO_ECDSA_SHA256)
		put_lp(&one, digest[:])
		ds := make([dynamic]u8, context.temp_allocator)
		put_lp(&ds, one[:])
		put_lp(&signed, ds[:])
		cs := make([dynamic]u8, context.temp_allocator)
		put_lp(&cs, cert)
		put_lp(&signed, cs[:])
		put_u32(&signed, 0) // (no additional attributes)
	}
	sig, sok := ecdsa.sign_asn1(&priv, .SHA256, signed[:], context.temp_allocator)
	if !sok {log_line(t, "Cannot sign the APK."); return}
	signer := make([dynamic]u8, context.temp_allocator)
	put_lp(&signer, signed[:])
	{
		one := make([dynamic]u8, context.temp_allocator)
		put_u32(&one, APK_ALGO_ECDSA_SHA256)
		put_lp(&one, sig)
		sigs := make([dynamic]u8, context.temp_allocator)
		put_lp(&sigs, one[:])
		put_lp(&signer, sigs[:])
	}
	put_lp(&signer, spki)
	signers := make([dynamic]u8, context.temp_allocator)
	put_lp(&signers, signer[:])
	value := make([dynamic]u8, context.temp_allocator)
	put_lp(&value, signers[:])
	b := make([dynamic]u8, context.temp_allocator)
	pair_len := u64(4 + len(value))
	size := u64(8 + pair_len + 8 + 16) // (the block's size, its first size field left out)
	put_u64(&b, size)
	put_u64(&b, pair_len)
	put_u32(&b, APK_V2_ID)
	append(&b, ..value[:])
	put_u64(&b, size)
	append(&b, ..transmute([]u8)string("APK Sig Block 42"))
	return b[:], true
}

// the zip at path (written by Zip_Out, its central directory at cd_off) signed: APK Signature Scheme v2's content
// digest -- SHA-256 over 1 MB chunks of the entries, the central directory and the end record (its central directory
// offset the signing block's: where the central directory starts now) -- read back from the file, the signing block
// put in before the central directory
@(private = "file")
apk_sign_file :: proc(t: ^Task, path: string, cd_off: i64) -> bool {
	f, err := os.open(path, {.Read, .Write})
	if err != nil {logf(t, "Cannot open %s.", path); return false}
	defer os.close(f)
	st, serr := os.stat(path, context.temp_allocator)
	if serr != nil || st.size < cd_off + 22 {return false}
	tail := make([]u8, st.size - cd_off, context.temp_allocator)
	if n, _ := os.read_at(f, tail, cd_off); n != len(tail) {return false}
	eocd := len(tail) - 22 // (no comment: Zip_Out writes none)
	if tail[eocd] != 0x50 || tail[eocd + 1] != 0x4b || tail[eocd + 2] != 5 || tail[eocd + 3] != 6 {return false}
	digests := make([dynamic]u8, context.temp_allocator)
	nchunks := 0
	chunk_digest :: proc(digests: ^[dynamic]u8, chunk: []u8) {
		c: sha2.Context_256
		sha2.init_256(&c)
		hdr := [5]u8{0xa5, u8(len(chunk)), u8(len(chunk) >> 8), u8(len(chunk) >> 16), u8(len(chunk) >> 24)}
		sha2.update(&c, hdr[:])
		sha2.update(&c, chunk)
		h: [32]u8
		sha2.final(&c, h[:])
		append(digests, ..h[:])
	}
	buf := make([]u8, 1 << 20)
	defer delete(buf)
	for at: i64 = 0; at < cd_off; at += 1 << 20 {
		n := int(min(i64(1 << 20), cd_off - at))
		if got, _ := os.read_at(f, buf[:n], at); got != n {logf(t, "Cannot read %s back.", path); return false}
		chunk_digest(&digests, buf[:n])
		nchunks += 1
		if cancelled(t) {return false}
	}
	for at := 0; at < eocd; at += 1 << 20 {
		chunk_digest(&digests, tail[at:min(at + (1 << 20), eocd)])
		nchunks += 1
	}
	chunk_digest(&digests, tail[eocd:])
	nchunks += 1
	digest: [32]u8
	{
		c: sha2.Context_256
		sha2.init_256(&c)
		hdr := [5]u8{0x5a, u8(nchunks), u8(nchunks >> 8), u8(nchunks >> 16), u8(nchunks >> 24)}
		sha2.update(&c, hdr[:])
		sha2.update(&c, digests[:])
		sha2.final(&c, digest[:])
	}
	block, bok := apk_sig_block(t, digest)
	if !bok {return false}
	if cd_off + i64(len(block)) + i64(len(tail)) > 0xffffffff {logf(t, "%s would pass 4 GB.", path); return false}
	new_cd := u32(cd_off + i64(len(block)))
	tail[eocd + 16], tail[eocd + 17], tail[eocd + 18], tail[eocd + 19] = u8(new_cd), u8(new_cd >> 8), u8(new_cd >> 16), u8(new_cd >> 24)
	if n, e := os.write_at(f, block, cd_off); e != nil || n != len(block) {logf(t, "Cannot write %s.", path); return false}
	if n, e := os.write_at(f, tail, cd_off + i64(len(block))); e != nil || n != len(tail) {logf(t, "Cannot write %s.", path); return false}
	return true
}

// the progress of a long write (the game's files into the APKs / the .app): bytes done of total, the Build's status
Pack_Progress :: struct {
	t:           ^Task,
	done, total: i64,
	what:        string,
	last:        dt.Tick,
}
pack_progress :: proc(ud: rawptr, n: i64) -> bool {
	p := (^Pack_Progress)(ud)
	p.done += n
	if dt.tick_since(p.last) > 250 * dt.Millisecond {
		p.last = dt.tick_now()
		set_status(p.t, p.total > 0 ? f32(f64(p.done) / f64(p.total)) : 0, "%s: %.1f of %.1f GB", tr(p.what), f64(p.done) / 1e9, f64(p.total) / 1e9)
	}
	return !cancelled(p.t)
}

// the signed APK at path: the entries (in memory), then files (the game's: named prefix + their path, 4 KB aligned).
// Written to path.part first: a stopped Build leaves no half APK
@(private = "file")
apk_write :: proc(t: ^Task, path: string, entries: []Zip_Entry, files: []Pack_File = nil, prefix := "", prog: ^Pack_Progress = nil) -> bool {
	tmp := strings.concatenate({path, ".part"}, context.temp_allocator)
	z, zok := zip_out_open(tmp, false)
	if !zok {logf(t, "Cannot write %s.", tmp); return false}
	ok := true
	for e in entries {
		pf := Pack_File{data = e.data, size = i64(len(e.data))}
		if !zip_out_add(&z, e.name, &pf, e.align) {ok = false; break}
	}
	for &f in files {
		if !ok {break}
		if !zip_out_add(&z, strings.concatenate({prefix, f.rel}, context.temp_allocator), &f, 4096, 0, prog != nil ? pack_progress : nil, prog) {ok = false}
	}
	cd_off, cok := zip_out_close(&z)
	if !ok || !cok {
		_ = os.remove(tmp)
		if !cancelled(t) {logf(t, "Cannot write %s.", path)}
		return false
	}
	if !apk_sign_file(t, tmp, cd_off) {_ = os.remove(tmp); return false}
	_ = os.remove(path)
	if os.rename(tmp, path) != nil {logf(t, "Cannot write %s.", path); return false}
	return true
}

// ---- Android's binary XML: the manifest of a split APK -- <manifest package="..." split="data1"
// android:versionCode=".." android:versionName=".."><application android:hasCode="false"/></manifest> (a "config"
// split: only files, its assets the base app's; the same package and version as the base APK's manifest)
@(private = "file")
axml_split_manifest :: proc(pkg, split, vname: string, vcode, min_sdk, target_sdk: u32) -> []u8 {
	strs := [?]string{"versionCode", "versionName", "hasCode", "minSdkVersion", "targetSdkVersion", "android", "http://schemas.android.com/apk/res/android", "manifest", "package", "split", "application", "uses-sdk", pkg, split, vname}
	ids := [?]u32{0x0101021b, 0x0101021c, 0x0101000c, 0x0101020c, 0x01010270}
	// (string indexes: the attribute names first, as their resource ids)
	S_VCODE, S_VNAME, S_HASCODE, S_MIN, S_TARGET, S_ANDROID, S_NS, S_MANIFEST, S_PACKAGE, S_SPLIT, S_APP, S_USES, S_PKG, S_SPLITV, S_VNAMEV :: 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14
	NS :: u32(S_NS)
	NONE :: u32(0xffffffff)
	pool := make([dynamic]u8, context.temp_allocator)
	{
		data := make([dynamic]u8, context.temp_allocator)
		offs := make([dynamic]u32, context.temp_allocator)
		for s in strs {
			append(&offs, u32(len(data)))
			put_u16(&data, u16(len(s)))
			for c in transmute([]u8)s {put_u16(&data, u16(c))}
			put_u16(&data, 0)
		}
		for len(data) % 4 != 0 {append(&data, 0)}
		hsize := 28
		start := hsize + 4 * len(strs)
		put_u16(&pool, 0x0001); put_u16(&pool, u16(hsize)); put_u32(&pool, u32(start + len(data)))
		put_u32(&pool, u32(len(strs))); put_u32(&pool, 0); put_u32(&pool, 0); put_u32(&pool, u32(start)); put_u32(&pool, 0)
		for o in offs {put_u32(&pool, o)}
		append(&pool, ..data[:])
	}
	b := make([dynamic]u8, context.temp_allocator)
	put_u16(&b, 0x0003); put_u16(&b, 8); put_u32(&b, 0) // (its size: at the end)
	append(&b, ..pool[:])
	put_u16(&b, 0x0180); put_u16(&b, 8); put_u32(&b, u32(8 + 4 * len(ids)))
	for id in ids {put_u32(&b, id)}
	node :: proc(b: ^[dynamic]u8, kind: u16, size: int) {put_u16(b, kind); put_u16(b, 16); put_u32(b, u32(size)); put_u32(b, 1); put_u32(b, NONE)}
	attr :: proc(b: ^[dynamic]u8, ns, name, raw: u32, kind: u8, data: u32) {put_u32(b, ns); put_u32(b, name); put_u32(b, raw); put_u16(b, 8); append(b, 0, kind); put_u32(b, data)}
	start :: proc(b: ^[dynamic]u8, name: u32, nattr: int) {
		node(b, 0x0102, 16 + 20 + 20 * nattr)
		put_u32(b, NONE); put_u32(b, name); put_u16(b, 20); put_u16(b, 20); put_u16(b, u16(nattr)); put_u16(b, 0); put_u16(b, 0); put_u16(b, 0)
	}
	end :: proc(b: ^[dynamic]u8, name: u32) {node(b, 0x0103, 24); put_u32(b, NONE); put_u32(b, name)}
	node(&b, 0x0100, 24); put_u32(&b, S_ANDROID); put_u32(&b, NS) // (xmlns:android)
	start(&b, S_MANIFEST, 4)
	attr(&b, NS, S_VCODE, NONE, 0x10, vcode) // (android:versionCode: an int)
	attr(&b, NS, S_VNAME, S_VNAMEV, 0x03, S_VNAMEV) // (android:versionName: a string)
	attr(&b, NONE, S_PACKAGE, S_PKG, 0x03, S_PKG) // (package)
	attr(&b, NONE, S_SPLIT, S_SPLITV, 0x03, S_SPLITV) // (split)
	start(&b, S_USES, 2) // (<uses-sdk>: the base APK's -- tools such as apksigner judge the signing by it)
	attr(&b, NS, S_MIN, NONE, 0x10, min_sdk)
	attr(&b, NS, S_TARGET, NONE, 0x10, target_sdk)
	end(&b, S_USES)
	start(&b, S_APP, 1)
	attr(&b, NS, S_HASCODE, NONE, 0x12, 0) // (android:hasCode="false")
	end(&b, S_APP)
	end(&b, S_MANIFEST)
	node(&b, 0x0101, 24); put_u32(&b, S_ANDROID); put_u32(&b, NS)
	n := len(b)
	b[4], b[5], b[6], b[7] = u8(n), u8(n >> 8), u8(n >> 16), u8(n >> 24)
	return b[:]
}

// the base APK's manifest (binary XML): its package, android:versionCode and android:versionName
@(private = "file")
axml_manifest_info :: proc(x: []u8) -> (pkg: string, vcode: u32, vname: string, min_sdk, target_sdk: u32, ok: bool) {
	r16 :: proc(b: []u8, o: int) -> int {return int(b[o]) | int(b[o + 1]) << 8}
	r32 :: proc(b: []u8, o: int) -> u32 {return u32(b[o]) | u32(b[o + 1]) << 8 | u32(b[o + 2]) << 16 | u32(b[o + 3]) << 24}
	if len(x) < 16 || r16(x, 0) != 3 {return}
	strs := make([dynamic]string, context.temp_allocator)
	at := r16(x, 2)
	for at + 8 <= len(x) {
		kind, hs, size := r16(x, at), r16(x, at + 2), int(r32(x, at + 4))
		if size < 8 || at + size > len(x) {return}
		if kind == 0x0001 && len(strs) == 0 { 	// (the string pool: UTF-8 or UTF-16)
			n, flags, sstart := int(r32(x, at + 8)), r32(x, at + 16), int(r32(x, at + 20))
			for i in 0 ..< n {
				o := at + sstart + int(r32(x, at + hs + 4 * i))
				if o >= at + size {return}
				if flags & 0x100 != 0 {
					o += (x[o] & 0x80) != 0 ? 2 : 1 // (its length in characters)
					l := int(x[o])
					if l & 0x80 != 0 {l = (l & 0x7f) << 8 | int(x[o + 1]); o += 2} else {o += 1}
					append(&strs, string(x[o:o + l]))
				} else {
					l := r16(x, o)
					o += 2
					sb := strings.builder_make(context.temp_allocator)
					for k in 0 ..< l {strings.write_byte(&sb, u8(r16(x, o + 2 * k)))}
					append(&strs, strings.to_string(sb))
				}
			}
		} else if kind == 0x0102 { 	// (an element: <manifest>'s attributes, <uses-sdk>'s)
			ename := r32(x, at + 16 + 4)
			el := int(ename) < len(strs) ? strs[ename] : ""
			ast, asz, n := r16(x, at + 16 + 8), r16(x, at + 16 + 10), r16(x, at + 16 + 12)
			for i in 0 ..< n {
				a := at + 16 + ast + asz * i
				name := r32(x, a + 4)
				if int(name) >= len(strs) {continue}
				raw, dtype, data := r32(x, a + 8), x[a + 15], r32(x, a + 16)
				sval := int(raw) < len(strs) ? strs[raw] : ""
				num := data
				if !(dtype >= 0x10 && dtype <= 0x11) {v, _ := strconv.parse_int(sval); num = u32(v)}
				switch {
				case el == "manifest" && strs[name] == "package": pkg = sval
				case el == "manifest" && strs[name] == "versionCode": vcode = num
				case el == "manifest" && strs[name] == "versionName": vname = sval
				case el == "uses-sdk" && strs[name] == "minSdkVersion": min_sdk = num
				case el == "uses-sdk" && strs[name] == "targetSdkVersion": target_sdk = num
				}
			}
		}
		at += size
	}
	if target_sdk == 0 {target_sdk = min_sdk}
	return pkg, vcode, vname, min_sdk, target_sdk, pkg != "" && min_sdk > 0
}

mobile_data_dir: string // (--mobile-data's folder: main.odin)
// --mobile-data: the data APKs alone, into dir (the Android target's manifest)
android_data_only :: proc(t: ^Task, dir: string) {
	manifest, merr := os.read_entire_file(data_path("cross", "android_arm64", "apk", "AndroidManifest.xml"), context.temp_allocator)
	if merr != nil {log_line(t, "No APK files for Android in the data folder."); t.failed = true; return}
	if !make_dirs(dir) {logf(t, "Cannot make %s.", dir); t.failed = true; return}
	names, ok := android_write_data(t, dir, manifest)
	if !ok {t.failed = true; return}
	for n in names {logf(t, "  %s", n)}
}

// the game's files into data split APKs beside the app's: <App>-data1.apk ... (each under 4 GB; Android installs
// them with the base APK, adb install-multiple). Kept when nothing changed since the last Build (<App>-data.key: the
// files' names, sizes and times, the options, the signing key). names: the APKs' file names
@(private = "file")
android_write_data :: proc(t: ^Task, dir: string, manifest: []u8) -> (names: [dynamic]string, ok: bool) {
	names = make([dynamic]string, context.temp_allocator)
	pkg, vcode, vname, min_sdk, target_sdk, mok := axml_manifest_info(manifest)
	if !mok {log_line(t, "This launcher's APK manifest cannot be read (its package and version): no data APKs."); return}
	files, total, nmov, fok := mobile_pack_files(t, Pack_Opts{ios = false, movies = settings.mobile_movies})
	if !fok {return}
	if settings.mobile_movies && nmov == 0 {log_line(t, "No converted cutscenes (Convert Movies, Home tab) in the game folder: the app has none.")}
	priv: ecdsa.Private_Key
	cert, kok := apk_key(t, &priv)
	if !kok {return}
	ch: [32]u8
	{
		c: sha2.Context_256
		sha2.init_256(&c)
		sha2.update(&c, cert)
		sha2.final(&c, ch[:])
	}
	key := pack_key(files[:], fmt.tprintf("apk-data 2 %s %d %s %x", pkg, vcode, vname, ch[:8]))
	// the splits: files in order, each APK up to APK_DATA_MAX
	APK_DATA_MAX :: i64(3_900_000_000)
	groups := make([dynamic][2]int, context.temp_allocator) // (files [a, b))
	{
		a, cur := 0, i64(4096)
		for f, i in files {
			cost := f.size + 30 + 2 * i64(len(f.rel) + 12) + 46 + 4096
			if cur + cost > APK_DATA_MAX && i > a {append(&groups, [2]int{a, i}); a, cur = i, 4096}
			cur += cost
		}
		if len(files) > a {append(&groups, [2]int{a, len(files)})}
	}
	for _, i in groups {append(&names, fmt.tprintf("%s-data%d.apk", GAME_NAME, i + 1))}
	key_path := pjoin({dir, GAME_NAME + "-data.key"}, context.temp_allocator)
	same := false
	if old, err := os.read_entire_file(key_path, context.temp_allocator); err == nil && string(old) == key {
		same = true
		for n in names {if !file_exists(pjoin({dir, n}, context.temp_allocator)) {same = false}}
	}
	// (an earlier Build's splits past these: gone)
	for k := len(names) + 1; k < 64; k += 1 {_ = os.remove(pjoin({dir, fmt.tprintf("%s-data%d.apk", GAME_NAME, k)}, context.temp_allocator))}
	if same {
		logf(t, "The game's files are as at the last Build: its %d data APK(s) kept.", len(names))
		return names, true
	}
	_ = os.remove(key_path)
	logf(t, "Writing the game's files into %d data APK(s): %.1f GB", len(names), f64(total) / 1e9)
	prog := Pack_Progress{t = t, total = total, what = "Writing the game into the APKs"}
	for g, i in groups {
		m := axml_split_manifest(pkg, fmt.tprintf("data%d", i + 1), vname, vcode, min_sdk, target_sdk)
		ents := []Zip_Entry{{name = "AndroidManifest.xml", data = m, align = 4}}
		if !apk_write(t, pjoin({dir, names[i]}, context.temp_allocator), ents, files[g[0]:g[1]], "assets/game/", &prog) {return}
	}
	_ = os.write_entire_file(key_path, transmute([]u8)key)
	return names, true
}
// every file under dir, as zip entries named prefix/... (the APK's res/: the files its resource table names)
@(private = "file")
apk_add_dir :: proc(list: ^[dynamic]Zip_Entry, dir, prefix: string) {
	ents, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil {return}
	for e in ents {
		name := strings.concatenate({prefix, "/", e.name}, context.temp_allocator)
		if e.type == .Directory {apk_add_dir(list, e.fullpath, name); continue}
		if data, rerr := os.read_entire_file(e.fullpath, context.temp_allocator); rerr == nil {append(list, Zip_Entry{name = name, data = data, align = 4})}
	}
}

// the Android Build's output: dir/AlbaRecomp.apk (from lib, the linked libmain.so) and dir/README.txt
android_write_output :: proc(t: ^Task, x: ^Cross_Target, dir, lib: string) -> bool {
	src := data_path("cross", x.key, "apk")
	manifest, merr := os.read_entire_file(pjoin({src, "AndroidManifest.xml"}, context.temp_allocator), context.temp_allocator)
	arsc, aerr := os.read_entire_file(pjoin({src, "resources.arsc"}, context.temp_allocator), context.temp_allocator)
	so, lerr := os.read_entire_file(lib, context.allocator)
	defer delete(so)
	if merr != nil || aerr != nil {logf(t, "This launcher carries no APK files for %s (%s).", x.name, src); return false}
	// (the manifest compiled -- Android's binary XML, chunk type 3 -- never the text one: 12-13, AlbaRecomp v18 packed a text
	// manifest and every phone called the APK damaged, issue #28)
	if len(manifest) < 8 || manifest[0] != 3 || manifest[1] != 0 {logf(t, "This launcher's APK files for %s are damaged (%s: AndroidManifest.xml is not compiled). Please report it: an APK made from them would not install.", x.name, src); return false}
	if lerr != nil {logf(t, "Cannot read %s.", lib); return false}
	cfg := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&cfg, "# AlbaRecomp's settings for %s, written by the launcher's Cross-Compile Build.\n", x.name)
	fmt.sbprintf(&cfg, "# (An ff13.cfg in the app's own folder on the device, Android/data/com.albarecomp.ff13/files, overrides it.)\n")
	cfg_game_lines(&cfg, Build_Spec{cross = x})
	if settings.android_turnip {fmt.sbprintf(&cfg, "XRC_VK_DRIVER=turnip\n")} // (the Turnip Driver: below)
	list := make([dynamic]Zip_Entry, context.temp_allocator)
	append(&list, Zip_Entry{name = "AndroidManifest.xml", data = manifest, align = 4}, Zip_Entry{name = "resources.arsc", data = arsc, align = 4})
	apk_add_dir(&list, pjoin({src, "res"}, context.temp_allocator), "res") // (the launcher icon: compiled with the table)
	if mp_wanted() { 	// (Features & Mods > Console DLC and Translation: the files made from the install's archives, as assets/mods/ -- the app copies them out, xrc_android.c mods_from_apk)
		md := data_path("mods_android")
		mlog := strings.builder_make(context.temp_allocator)
		if mp_make(md, false, &mlog) {
			apk_add_dir(&list, md, "assets/mods")
			logf(t, "Game-data mods (Console DLC, Translation): in the APK.")
		} else if strings.builder_len(mlog) > 0 {logf(t, "%s", strings.trim_space(strings.to_string(mlog)))}
	}
	append(&list, Zip_Entry{name = "assets/AlbaRecomp.cfg", data = cfg.buf[:], align = 4}, Zip_Entry{name = "lib/arm64-v8a/libmain.so", data = so, align = 16384})
	// (the Cross-Compile tab's Turnip Driver: Mesa's Turnip and libadrenotools' loader in assets/turnip/ -- the app copies them
	// into its own folder and opens the system's Vulkan loader on that driver: src/runtime/xrc_android.c xrc_android_vulkan_lib.
	// Not an Adreno 6xx or newer: the phone's own driver, as without it)
	if settings.android_turnip {
		tdir := data_path("cross", x.key, "turnip")
		for n in ([]string{"libadrenotools.so", "libhook_impl.so", "libmain_hook.so", "libvulkan_freedreno.so", "MESA-LICENSE.txt", "adrenotools-LICENSE.txt", "linkernsbypass-LICENSE.txt"}) {
			d, terr := os.read_entire_file(pjoin({tdir, n}, context.temp_allocator), context.temp_allocator)
			if terr != nil {logf(t, "This launcher carries no Turnip driver (%s): turn Turnip Driver off, or use a launcher that has it.", pjoin({tdir, n}, context.temp_allocator)); return false}
			append(&list, Zip_Entry{name = strings.concatenate({"assets/turnip/", n}, context.temp_allocator), data = d, align = 4})
		}
		logf(t, "Turnip Driver: Mesa's Turnip goes into the APK (used on Adreno 6xx and newer).")
	}
	entries := list[:]
	set_status(t, 0.96, "Writing the APK")
	apk := pjoin({dir, cross_out_file(x)}, context.temp_allocator)
	if !apk_write(t, apk, entries) {return false}
	// the game's own files: data APKs beside it (Game Data in App, the Cross-Compile tab: pack.odin)
	data_apks: [dynamic]string
	if settings.mobile_game {
		dok: bool
		if data_apks, dok = android_write_data(t, dir, manifest); !dok {return false}
	} else {
		for k in 1 ..< 64 {_ = os.remove(pjoin({dir, fmt.tprintf("%s-data%d.apk", GAME_NAME, k)}, context.temp_allocator))}
		_ = os.remove(pjoin({dir, GAME_NAME + "-data.key"}, context.temp_allocator))
	}

	r := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&r, "AlbaRecomp for Android (ARM64)\n")
	fmt.sbprintf(&r, "===============================\n\n")
	fmt.sbprintf(&r, "Built by the AlbaRecomp launcher's Cross-Compile tab (CPU: %s). Needs Android 10 or newer on a 64-bit ARM\n", cross_cpu(x))
	fmt.sbprintf(&r, "device with Vulkan graphics. It has on-screen touch controls (A, B, 0 = pause, 1 = select / skip, and an\n")
	fmt.sbprintf(&r, "analog stick wherever a finger goes down: left half to move, right half for the camera); a game controller,\n")
	fmt.sbprintf(&r, "or a keyboard and mouse, work too. Cutscenes play from the game's own movie files (Bink 2): nothing to convert.\n\n")
	if len(data_apks) > 0 {
		all := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&all, "%s", cross_out_file(x))
		for n in data_apks {fmt.sbprintf(&all, " %s", n)}
		fmt.sbprintf(&r, "The game itself is in the app: your FINAL FANTASY XIII-2 folder's files are in the data APKs beside %s\n", cross_out_file(x))
		fmt.sbprintf(&r, "(%s ... %s: each under 4 GB, the most one APK may hold). Nothing to copy to the phone.\n\n", data_apks[0], data_apks[len(data_apks) - 1])
		fmt.sbprintf(&r, "1. Install them ALL TOGETHER, as one app (they are its \"split APKs\"):\n")
		fmt.sbprintf(&r, "   - from a computer with adb (USB debugging on):\n")
		fmt.sbprintf(&r, "       adb install-multiple -r %s\n", strings.to_string(all))
		fmt.sbprintf(&r, "   - or on the phone with a split-APK installer (SAI, App Manager, ...): copy every one of these APK files to\n")
		fmt.sbprintf(&r, "     the phone, open the installer and pick them all at once.\n")
		fmt.sbprintf(&r, "   (Opening %s alone installs the program without the game.) The phone needs room for them (and\n", cross_out_file(x))
		fmt.sbprintf(&r, "   about as much again while it installs). A new build installs over the old one (the same key signs it:\n")
		fmt.sbprintf(&r, "   the launcher keeps it); after a Build that only changed the program, the data APKs are the same files.\n\n")
		fmt.sbprintf(&r, "2. Start %s. (A game folder on the phone's storage is not needed: the one in the app comes first.)\n\n", GAME_NAME)
	} else {
	fmt.sbprintf(&r, "1. Install %s on the device: copy it there and open it (allow installing apps from that source when\n", cross_out_file(x))
	fmt.sbprintf(&r, "   Android asks), or from a computer with adb:   adb install -r %s\n", cross_out_file(x))
	fmt.sbprintf(&r, "   A new build installs over the old one (it is signed with the same key: the launcher keeps it).\n\n")
	fmt.sbprintf(&r, "2. Copy your FINAL FANTASY XIII-2 folder (the one with alba_data in it) to the device's internal storage,\n")
	fmt.sbprintf(&r, "   named \"FINAL FANTASY XIII-2\" (so: Internal storage/FINAL FANTASY XIII-2/alba_data/...), or to the top of a\n")
	fmt.sbprintf(&r, "   microSD card (SD card/FINAL FANTASY XIII-2/alba_data/...): the game looks on every card and USB drive too.\n")
	fmt.sbprintf(&r, "   It is about 28 GB. Somewhere else: write the folder's\n")
	fmt.sbprintf(&r, "   full path into Android/data/com.albarecomp.ff13/files/game_dir.txt (e.g. /storage/1234-ABCD/Games/FINAL FANTASY XIII-2).\n\n")
	fmt.sbprintf(&r, "3. Start AlbaRecomp. The first time it asks for access to your files (on Android 11 and later: \"Allow access to\n")
	fmt.sbprintf(&r, "   manage all files\" -- turn it on, then go back to the app). It then finds the game and starts.\n")
	fmt.sbprintf(&r, "   (Or, without that permission: put the game folder in Android/data/com.albarecomp.ff13/files/ instead,\n")
	fmt.sbprintf(&r, "   e.g. adb push \"FINAL FANTASY XIII-2\" /sdcard/Android/data/com.albarecomp.ff13/files/ after starting it once.)\n\n")
	}
	fmt.sbprintf(&r, "Saves: the game keeps a copy of every save in the folder \"AlbaRecomp Saves\" at the top of the phone's internal\n")
	fmt.sbprintf(&r, "storage (%s), for copying off the phone. To bring saves from a PC (ff13_2-00.dat,\n", len(data_apks) > 0 ? fmt.tprintf("once it may reach your files: the game in the app does not ask, so allow it in Android's Settings > Apps > %s > Permissions > Files", GAME_NAME) : "with the access to your files from step 3")
	fmt.sbprintf(&r, "ff13_2-01.dat ... from the launcher's save folder or Steam's), put them in that folder, at the top of the internal\n")
	fmt.sbprintf(&r, "storage or in Download: the next time the game starts it takes in each one newer than its own (the one it replaces\n")
	fmt.sbprintf(&r, "is kept in Android/data/com.albarecomp.ff13/files/cdrive/.../save_cloud_backup).\n")
	fmt.sbprintf(&r, "The game's log (ff13.log), its own save folder and its shader cache are in Android/data/com.albarecomp.ff13/files/.\n")
	fmt.sbprintf(&r, "If it does not start, that log says why: adb pull /sdcard/Android/data/com.albarecomp.ff13/files/ff13.log\n")
	return os.write_entire_file(pjoin({dir, "README.txt"}, context.temp_allocator), r.buf[:]) == nil
}

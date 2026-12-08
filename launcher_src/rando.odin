// Randomizer (Features & Mods > Randomizer): FINAL FANTASY XIII-2's tables shuffled or varied from a seed, at each write
// of the .cfg, never the install -- the tables go through the same overlay as the Console DLC's (megapatch.odin mp_make:
// changed entries appended to the archive as <data>/mods/sys/white_scr*.win32.bin.xrcext, the filelist swapped in). The
// same seed and options always give the same game. Every table is changed from the original each time (the Mega Patch's
// wdbpack.bin when the Console DLC is on), so a feature switched off -- or the whole Randomizer -- is the game's own
// table again, byte for byte.
//
// The tables (white_scr's db/resident): big-endian "WPD" files of records; each table names its fields itself
// (!structitem, NUL-separated: a name's first letter its kind -- s string, u / i number, f float --, the digits after it
// its width in bits when packed, none: a word of its own) and gives each record word's kind (!!strtypelistb, a byte a
// word: 0 bit fields packed from the low bit up, a field never across words; 1 float; 2 an offset into !!string; 3 a
// 32-bit number). A packed string field is an index into its own list of string offsets: !!strArrayList gives each
// packed string field's list in !!strArray (in field order), !!strArrayInfo's bytes 2 and 3 how many offsets a word
// holds and their width. db/resident/wdbpack.bin is itself a WPD of tables (r_treasurebox, r_grow_*, r_crys_pt, ...).
//
// The features (settings.rando_feat / rando_mode, RANDO_FEATS), and what each changes:
//   Crystarium Stats      wdbpack r_grow_pc008 (Serah) / r_grow_pc010 (Noel): a record a role level (u4Role, u7Lv,
//                         u3Kind 1 HP, 2 Strength, 3 Magic, 6 ability; u16Value): the stat bonuses traded among a role's
//                         levels, within bands of 20 levels
//   Crystarium Abilities  the abilities (sAbilityId) traded among a role's ability levels (its first one stays)
//   CP Costs              r_crys_pt cp000..cp005 (iP1..iP99: each level's CP), by a factor within the range
//   Monster Abilities     r_grow_st (each monster's growth): the abilities learned by level (sAbiN with u7LvN > 0)
//                         traded among the monsters of a role (u5RoleStyle); the ones a monster starts with stay
//   Monster HP / Strength r_grow_st iHpMin/Max, iPhyMin/Max, iMgkMin/Max, each pair by one factor, each stat by its own
//   / Magic Growth        range (12-07; before, one Monster Growth choice -- an old settings line's "mongrowth" sets all 3)
//   Enemy HP / Strength / bt_chara_spec.wdb (m...): u24MaxHp, u16StatusStr, u16StatusMgk, each by its own range (12-07;
//   Magic                 before one Enemy Stats choice, "enemy"). Records of 100 HP or less,
//                         and the 1000 HP / 20 / 20 placeholders -- parts, scripted targets -- stay)
//   Stagger & Chain       u12BrChainBonus (stagger point, percent 101..999) and u12KeepVal (chain resistance 1..99)
//   Elemental Resistances u4ElemDefEx2..7 (fire, ice, lightning, water, wind, earth; 0 normal, 1 weak, 2 halved,
//                         3 resistant, 4 immune, 5 absorbs): Shuffle among an enemy's own, Random drawn anew -- one
//                         element at least that hurts; enemies immune to all six stay
//   Physical & Magic      u4ElemDefEx0 / 1: Shuffle swaps them, Random draws them anew (never both immune)
//   Debuff Resistances    u8StatusDef0..15 (percent): Shuffle among an enemy's own, Random drawn anew; 99 and 100
//                         (immunities) stay
//   Enemy Drops           s10DropItem0 (with its count and chance) traded among the enemies, the same for
//                         s10DropItem1; monster crystals (s10DropItem2) stay
//   Treasures             treasurebox.wdb and r_treasurebox (s11ItemResourceId, iItemCount -- no item: gil): contents
//                         traded among the boxes; & Amounts varies them too. Artefacts (opt_*), key items, fragments,
//                         treasure maps, monster crystals and chained boxes stay
//   Hidden Items          searchitem.wdb (Mog's finds: sItemName0..7): traded among the finds (monster crystals,
//                         key items stay)
//   Shop Items            shop.wdb sItemLabel1..32: each item sold mapped to another sold item, the same in all
//                         versions of a shop (key items stay)
//   Prices                item.wdb uPurchasePrice / uSellPrice, each item's by one factor
//   Equipment Stats       item_weapon.wdb: weapons' i16AttackModVal / i16MagicModVal, accessories' i16StatusModVal
//   Weapon Passives       weapons' sAbility (and its help, sOtherItemId), traded among each character's weapons
//   Accessory Effects     what an accessory does (sAbility, sAbility2, sAbility3, sAbilityName, sOtherItemId,
//                         u8StatusModKind0 / 1, u4StatusModType, i16StatusModVal): traded between accessory families
//                         (acc_NNN_X*) of as many tiers, tier for tier
//   Music                 sound/pack/8000/usa/music_*.scd (one stream each): the tracks traded -- filelist entries
//                         pointed at another track's data -- among tracks of the same kind (stereo / the four-channel
//                         area tracks); fanfares, game over, credits and the demo loop stay
package launcher

import "core:compress/deflate"
import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"

// (the results' version: part of mp_make's key -- a changed algorithm makes the tables again)
RANDO_VERSION :: 1

Rando_Feat :: struct {
	key:   string, // (the settings line's)
	name:  string,
	modes: []string, // (none: on or off)
	tip:   string,
}
RF_CRYS_STATS :: 0
RF_CRYS_ABIL :: 1
RF_CP :: 2
RF_MON_ABIL :: 3
RF_MON_HP :: 4
RF_MON_STR :: 5
RF_MON_MAG :: 6
RF_EN_HP :: 7
RF_EN_STR :: 8
RF_EN_MAG :: 9
RF_STAGGER :: 10
RF_ELEM :: 11
RF_PHYS :: 12
RF_DEBUFF :: 13
RF_DROPS :: 14
RF_TREASURE :: 15
RF_HIDDEN :: 16
RF_SHOP_ITEMS :: 17
RF_PRICES :: 18
RF_EQUIP :: 19
RF_WPASSIVE :: 20
RF_ACC :: 21
RF_MUSIC :: 22
RF_N :: 23
RANDO_FEATS := [RF_N]Rando_Feat {
	{"stats", "Crystarium Stats:", nil, "Serah's and Noel's HP, Strength and Magic bonuses trade places within each role, 20 levels apart at most"},
	{"abilities", "Crystarium Abilities:", nil, "The abilities each role learns move to other levels of that role (its first ability stays)"},
	{"cp", "CP Costs:", {"±25%", "±50%"}, "The CP each Crystarium level costs, changed by up to this much"},
	{"monabilities", "Monster Abilities:", nil, "The abilities monsters learn by leveling, traded among the monsters of each role"},
	{"monhp", "Monster HP Growth:", {"±10%", "±25%", "±50%"}, "Each monster's HP growth changed by up to this much"},
	{"monstr", "Monster Strength Growth:", {"±10%", "±25%", "±50%"}, "Each monster's Strength growth changed by up to this much"},
	{"monmag", "Monster Magic Growth:", {"±10%", "±25%", "±50%"}, "Each monster's Magic growth changed by up to this much"},
	{"enemyhp", "Enemy HP:", {"±10%", "±25%", "±50%"}, "Each enemy's HP changed by up to this much"},
	{"enemystr", "Enemy Strength:", {"±10%", "±25%", "±50%"}, "Each enemy's Strength changed by up to this much"},
	{"enemymag", "Enemy Magic:", {"±10%", "±25%", "±50%"}, "Each enemy's Magic changed by up to this much"},
	{"stagger", "Stagger & Chain:", {"±10%", "±25%", "±50%"}, "How far each enemy's chain gauge must go to stagger, and how much its chain resists"},
	{"elements", "Elemental Resistances:", {"Shuffle", "Random"}, "Shuffle: an enemy's own weaknesses and resistances move to other elements; Random: drawn anew (one element always hurts)"},
	{"physmag", "Physical & Magic Resistance:", {"Shuffle", "Random"}, "Shuffle: an enemy's physical and magic resistances trade places; Random: drawn anew (never immune to both)"},
	{"debuffs", "Debuff Resistances:", {"Shuffle", "Random"}, "Each enemy's resistances to debuffs, moved among the debuffs or drawn anew (immunities stay)"},
	{"drops", "Enemy Drops:", nil, "The common and rare items enemies drop, traded among the enemies (monster crystals stay)"},
	{"treasures", "Treasures:", {"Contents", "Contents & Amounts"}, "What the treasure spheres give, traded among them (artefacts, fragments and key items stay); & Amounts: how many too"},
	{"hidden", "Hidden Items:", nil, "What Mog finds hidden in each area, traded among the finds"},
	{"shopitems", "Shop Items:", nil, "What Chocolina sells: every item she sells becomes another shop item"},
	{"prices", "Prices:", {"±25%", "±50%"}, "Buying and selling prices changed by up to this much"},
	{"equipment", "Equipment Stats:", {"±10%", "±25%", "±50%"}, "Weapons' Strength and Magic and accessories' bonuses changed by up to this much"},
	{"wpassives", "Weapon Passives:", nil, "The weapons' special abilities, traded among each character's weapons"},
	{"accessories", "Accessory Effects:", nil, "What each accessory does, traded between accessory families (upgrades keep the effect)"},
	{"music", "Music:", nil, "The game's music tracks traded among the scenes (the fanfares and jingles stay)"},
}
// (the mode dropdowns' ids: lasting strings -- widgets keep the open one's from frame to frame)
RANDO_DD_IDS := [RF_N]string {
	"rando_m0",
	"rando_m1",
	"rando_m2",
	"rando_m3",
	"rando_m4",
	"rando_m5",
	"rando_m6",
	"rando_m7",
	"rando_m8",
	"rando_m9",
	"rando_m10",
	"rando_m11",
	"rando_m12",
	"rando_m13",
	"rando_m14",
	"rando_m15",
	"rando_m16",
	"rando_m17",
	"rando_m18",
	"rando_m19",
	"rando_m20",
	"rando_m21",
	"rando_m22",
}
// presets: per feature 0 off, else on with mode - 1
RANDO_PRESET_NAMES :: [4]string{"Custom", "Light", "Standard", "Chaos"}
RANDO_PRESETS := [4][RF_N]u8 {
	{},
	//stats abil cp mabil mhp mstr mmag enhp enstr enmag stag elem phys debuf drops treas hidden shopi price equip wpas acc music
	{1, 0, 1, 0, 1, 1, 1, 1, 1, 1, 0, 1, 0, 0, 1, 1, 1, 0, 1, 1, 0, 0, 1},
	{1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 2, 1, 1, 1},
	{1, 1, 2, 1, 3, 3, 3, 3, 3, 3, 3, 2, 2, 2, 1, 2, 1, 1, 2, 3, 1, 1, 1},
}
rando_on_f :: proc(s: Settings, f: int) -> bool {return s.rando_on && s.rando_feat[f]}
rando_mode_of :: proc(s: Settings, f: int) -> int {return clamp(int(s.rando_mode[f]), 0, max(0, len(RANDO_FEATS[f].modes) - 1))}
rando_preset :: proc(s: Settings) -> int {
	for p, k in RANDO_PRESETS {
		if k == 0 {continue}
		same := true
		for f in 0 ..< RF_N {
			on := p[f] != 0
			if s.rando_feat[f] != on || (on && len(RANDO_FEATS[f].modes) > 0 && rando_mode_of(s, f) != int(p[f]) - 1) {same = false; break}
		}
		if same {return k}
	}
	return 0
}
rando_apply_preset :: proc(k: int) {
	if k <= 0 || k >= len(RANDO_PRESETS) {return}
	for f in 0 ..< RF_N {
		v := RANDO_PRESETS[k][f]
		settings.rando_feat[f] = v != 0
		if v != 0 {settings.rando_mode[f] = v - 1}
	}
}
rando_any :: proc(s: Settings) -> bool {
	if !s.rando_on {return false}
	for v in s.rando_feat {if v {return true}}
	return false
}
// the variance of a "±N%" mode (0: none)
rando_range :: proc(s: Settings, f: int) -> f64 {
	if !rando_on_f(s, f) || len(RANDO_FEATS[f].modes) == 0 {return 0}
	c := RANDO_FEATS[f].modes[rando_mode_of(s, f)]
	c = strings.trim_suffix(strings.trim_prefix(c, "±"), "%")
	n, ok := strconv.parse_int(c)
	return ok ? f64(n) / 100 : 0
}
// the settings line's value: "ON SEED key=v,..." -- v the mode + 1, negative while off (its mode kept)
rando_text :: proc(s: Settings) -> string {
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "%d %08X ", s.rando_on ? 1 : 0, s.rando_seed)
	for f, i in RANDO_FEATS {
		m := int(s.rando_mode[i]) + 1
		fmt.sbprintf(&b, "%s%s=%d", i > 0 ? "," : "", f.key, s.rando_feat[i] ? m : -m)
	}
	return strings.to_string(b)
}
rando_parse :: proc(v: string) {
	settings.rando_feat, settings.rando_mode, settings.rando_on, settings.rando_seed = {}, {}, false, 0
	parts := strings.fields(v, context.temp_allocator)
	if len(parts) != 3 {return}
	settings.rando_on = parts[0] == "1"
	if n, ok := strconv.parse_u64(parts[1], 16); ok {settings.rando_seed = u32(n)}
	for p in strings.split(parts[2], ",", context.temp_allocator) {
		k, _, val := strings.partition(p, "=")
		n, ok := strconv.parse_int(val)
		if !ok || n == 0 {continue}
		// (before 12-07: one choice each for HP, Strength and Magic -- Monster Growth, Enemy Stats: now all three)
		if k == "mongrowth" || k == "enemy" {
			for f in (k == "enemy" ? [3]int{RF_EN_HP, RF_EN_STR, RF_EN_MAG} : [3]int{RF_MON_HP, RF_MON_STR, RF_MON_MAG}) {
				settings.rando_feat[f] = n > 0
				settings.rando_mode[f] = u8(clamp(abs(n) - 1, 0, len(RANDO_FEATS[f].modes) - 1))
			}
			continue
		}
		for f, i in RANDO_FEATS {
			if f.key != k {continue}
			settings.rando_feat[i] = n > 0
			settings.rando_mode[i] = u8(clamp(abs(n) - 1, 0, max(0, len(f.modes) - 1)))
		}
	}
}
// a seed from the clock (any one is fine: it is only shown and shared)
rando_new_seed :: proc() -> u32 {
	r := Rng{u64(time.to_unix_nanoseconds(time.now())) ~ 0x9e3779b97f4a7c15}
	for {if s := u32(rng_next(&r)); s != 0 {return s}}
}
// a seed as typed or pasted: 1 to 8 hex digits (spaces and a leading # or 0x ignored)
rando_seed_parse :: proc(s: string) -> (seed: u32, ok: bool) {
	t := strings.trim_space(s)
	t = strings.trim_prefix(t, "#")
	t = strings.trim_prefix(strings.trim_prefix(t, "0x"), "0X")
	if len(t) == 0 || len(t) > 8 {return}
	n, nok := strconv.parse_u64(t, 16)
	if !nok || n == 0 {return}
	return u32(n), true
}

// ---- random numbers: splitmix64, a stream per (seed, what) so each feature's result stands on its own
Rng :: struct {s: u64}
rng_next :: proc(r: ^Rng) -> u64 {
	r.s += 0x9e3779b97f4a7c15
	z := r.s
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}
rng_for :: proc(seed: u32, what: string) -> Rng {
	h: u64 = 0xcbf29ce484222325 // (FNV-1a of what, with the seed)
	for c in transmute([]u8)what {h = (h ~ u64(c)) * 0x100000001b3}
	r := Rng{h ~ u64(seed) * 0xd1b54a32d192ed03}
	_ = rng_next(&r)
	return r
}
rng_below :: proc(r: ^Rng, n: int) -> int {return n <= 1 ? 0 : int(rng_next(r) % u64(n))}
rng_unit :: proc(r: ^Rng) -> f64 {return f64(rng_next(r) >> 11) / f64(u64(1) << 53)} // [0, 1)
rng_factor :: proc(r: ^Rng, v: f64) -> f64 {return 1 + (2 * rng_unit(r) - 1) * v} // [1 - v, 1 + v)
factor_of :: proc(u, v: f64) -> f64 {return 1 + (2 * u - 1) * v} // (rng_factor's, from a drawn rng_unit)
rng_shuffle :: proc(r: ^Rng, a: []$T) {for i := len(a) - 1; i > 0; i -= 1 {j := rng_below(r, i + 1); a[i], a[j] = a[j], a[i]}}
rng_weighted :: proc(r: ^Rng, w: []int) -> int {
	t := 0
	for x in w {t += x}
	x := rng_below(r, t)
	for v, j in w {if x < v {return j}; x -= v}
	return 0
}
// v scaled by f (0 stays 0), within lo..hi
scale_in :: proc(v: u32, f: f64, lo, hi: u32) -> u32 {
	if v == 0 {return 0}
	return u32(clamp(math.round(f64(v) * f), f64(lo), f64(hi)))
}

// ---- the tables
rd_be32 :: proc(d: []u8, o: int) -> u32 {return u32(d[o]) << 24 | u32(d[o + 1]) << 16 | u32(d[o + 2]) << 8 | u32(d[o + 3])}
wr_be32 :: proc(d: []u8, o: int, v: u32) {d[o] = u8(v >> 24); d[o + 1] = u8(v >> 16); d[o + 2] = u8(v >> 8); d[o + 3] = u8(v)}

Wpd :: struct {
	d:      []u8,
	recs:   [dynamic]Wpd_Rec, // (the records: not the "!" ones)
	subs:   map[string]Wpd_Rec, // (every record by name, "!" ones too)
	str:    []u8, // (!!string)
	flds:   map[string]Fld, // (each field's place)
	arrays: map[string]Str_Array, // (a packed string field's offsets)
}
Wpd_Rec :: struct {
	name:      string,
	off, size: int,
}
Fld :: struct {word, bit, width: int, kind: u8, ok: bool}
Str_Array :: struct {off, per, bits: int}

// the records of a WPD (also wdbpack.bin's tables); ok false: not one
wpd_records :: proc(d: []u8) -> (recs: [dynamic]Wpd_Rec, ok: bool) {
	if len(d) < 16 || string(d[:3]) != "WPD" {return}
	n := int(rd_be32(d, 4))
	if n > (len(d) - 16) / 32 {return}
	recs = make([dynamic]Wpd_Rec, context.temp_allocator)
	for i in 0 ..< n {
		e := d[16 + 32 * i:][:32]
		l := 0
		for l < 16 && e[l] != 0 {l += 1}
		off, size := int(rd_be32(e, 16)), int(rd_be32(e, 20))
		if off > len(d) || size > len(d) - off {return}
		append(&recs, Wpd_Rec{string(e[:l]), off, size})
	}
	return recs, true
}
// a table: its records, fields and strings (d changed in place by the setters)
wpd_open :: proc(d: []u8) -> (w: Wpd, ok: bool) {
	all := wpd_records(d) or_return
	w.d = d
	w.recs = make([dynamic]Wpd_Rec, context.temp_allocator)
	w.subs = make(map[string]Wpd_Rec, allocator = context.temp_allocator)
	w.flds = make(map[string]Fld, allocator = context.temp_allocator)
	w.arrays = make(map[string]Str_Array, allocator = context.temp_allocator)
	for r in all {
		w.subs[r.name] = r
		if !strings.has_prefix(r.name, "!") {append(&w.recs, r)}
	}
	if s, has := w.subs["!!string"]; has {w.str = d[s.off:][:s.size]}
	// each word's kind
	kinds: []u8
	if t, has := w.subs["!!strtypelistb"]; has {
		kinds = d[t.off:][:t.size]
	} else if t2, has2 := w.subs["!!strtypelist"]; has2 {
		kinds = make([]u8, t2.size / 4, context.temp_allocator)
		for k in 0 ..< len(kinds) {kinds[k] = u8(rd_be32(d, t2.off + 4 * k))}
	} else {return}
	si, has_si := w.subs["!structitem"]
	if !has_si {return}
	names := strings.split(strings.trim_right(string(d[si.off:][:si.size]), "\x00"), "\x00", context.temp_allocator)
	width :: proc(n: string) -> int {
		k := 1
		for k < len(n) && n[k] >= '0' && n[k] <= '9' {k += 1}
		if k == 1 {return 32}
		v, _ := strconv.parse_int(n[1:k])
		return clamp(v, 1, 32)
	}
	fi := 0
	packed_s := make([dynamic]string, context.temp_allocator)
	for kind, word in kinds {
		if fi >= len(names) {break}
		if kind != 0 {
			w.flds[names[fi]] = {word, 0, 32, kind, true}
			fi += 1
			continue
		}
		bit := 0
		for fi < len(names) {
			n := width(names[fi])
			if bit + n > 32 {break}
			w.flds[names[fi]] = {word, bit, n, 0, true}
			if len(names[fi]) > 0 && names[fi][0] == 's' {append(&packed_s, names[fi])}
			bit += n
			fi += 1
			if bit == 32 {break}
		}
	}
	// the packed string fields' offset lists
	if a, has_a := w.subs["!!strArray"]; has_a {
		inf, has_i := w.subs["!!strArrayInfo"]
		lst, has_l := w.subs["!!strArrayList"]
		if has_i && has_l && inf.size >= 4 {
			per, bits := int(d[inf.off + 2]), int(d[inf.off + 3])
			for n, k in packed_s {
				if 4 * k + 4 > lst.size || per == 0 || bits == 0 {break}
				w.arrays[n] = {a.off + int(rd_be32(d, lst.off + 4 * k)), per, bits}
			}
		}
	}
	return w, true
}
// a record's field (0: none)
fld_get :: proc(w: ^Wpd, r: Wpd_Rec, name: string) -> u32 {
	f, has := w.flds[name]
	if !has || 4 * f.word + 4 > r.size {return 0}
	v := rd_be32(w.d, r.off + 4 * f.word) >> uint(f.bit)
	return f.width >= 32 ? v : v & (u32(1) << uint(f.width) - 1)
}
fld_get_signed :: proc(w: ^Wpd, r: Wpd_Rec, name: string) -> i32 {
	f := w.flds[name]
	v := fld_get(w, r, name)
	if f.width < 32 && f.width > 0 && v >> uint(f.width - 1) != 0 {return i32(v) - i32(u32(1) << uint(f.width))}
	return i32(v)
}
fld_set :: proc(w: ^Wpd, r: Wpd_Rec, name: string, v: u32) {
	f, has := w.flds[name]
	if !has || 4 * f.word + 4 > r.size {return}
	at := r.off + 4 * f.word
	mask: u32 = f.width >= 32 ? 0xffffffff : (u32(1) << uint(f.width) - 1) << uint(f.bit)
	wr_be32(w.d, at, (rd_be32(w.d, at) &~ mask) | (v << uint(f.bit) & mask))
}
fld_max :: proc(w: ^Wpd, name: string) -> u32 {f := w.flds[name]; return f.width >= 32 ? 0xffffffff : u32(1) << uint(f.width) - 1}
fld_has :: proc(w: ^Wpd, names: ..string) -> bool {for n in names {if n not_in w.flds {return false}}; return true}
// a string at an offset of !!string
wpd_cstr :: proc(w: ^Wpd, off: u32) -> string {
	if int(off) >= len(w.str) {return ""}
	s := w.str[off:]
	l := 0
	for l < len(s) && s[l] != 0 {l += 1}
	return string(s[:l])
}
// a string field's text (packed: through its offset list)
fld_str :: proc(w: ^Wpd, r: Wpd_Rec, name: string) -> string {
	v := fld_get(w, r, name)
	if a, has := w.arrays[name]; has {
		at := a.off + 4 * (int(v) / a.per)
		if at + 4 > len(w.d) {return ""}
		sh := uint((int(v) % a.per) * a.bits)
		v = (rd_be32(w.d, at) >> sh) & (u32(1) << uint(a.bits) - 1)
	}
	return wpd_cstr(w, v)
}
rec_by_name :: proc(w: ^Wpd, name: string) -> (Wpd_Rec, bool) {
	for r in w.recs {if r.name == name {return r, true}}
	return {}, false
}

// ---- the archive side (white_scr*'s list and entries)
@(private = "file")
r_list :: proc(list_rel: string, hd: bool) -> (l: Fl2_List, why: string) {
	lp := mp_game_file(list_rel, hd)
	raw, rerr := os.read_entire_file(lp, context.temp_allocator)
	if rerr != nil {return {}, fmt.tprintf("cannot read %s", lp)}
	dec, derr := fl2_decrypt(raw)
	if derr == "" {derr = fl2_parse(dec, &l)}
	if derr != "" {return {}, fmt.tprintf("%s: %s", lp, derr)}
	return l, ""
}
@(private = "file")
r_entry :: proc(f: ^os.File, e: Fl2_Entry) -> (data: []u8, ok: bool) {
	if e.csize > 64 << 20 || e.size > 64 << 20 {return}
	buf := make([]u8, int(e.csize), context.temp_allocator)
	n, err := os.read_at(f, buf, i64(e.pos) * 0x800)
	if err != nil || n != len(buf) {return}
	if e.size == e.csize {return buf, true}
	out := make([dynamic]u8, context.temp_allocator)
	if deflate.inflate_zlib_from_bytes(&out, buf, int(e.size)) != nil || len(out) != int(e.size) {return}
	return out[:], true
}

RANDO_TABLES :: [?]string {
	"db/resident/bt_chara_spec.wdb",
	"db/resident/treasurebox.wdb",
	"db/resident/searchitem.wdb",
	"db/resident/shop.wdb",
	"db/resident/item.wdb",
	"db/resident/item_weapon.wdb",
	MP_WDB,
}
rando_spoil: strings.Builder
rando_spoiled: bool

// the Randomizer's changes to one archive (white_scr<r>: its tables, as the changes so far have them -- the Mega
// Patch's wdbpack.bin -- or the archive's; the music remapped); spoil: the spoiler log wanted (the first region)
rando_mp_changes :: proc(log: ^strings.Builder, list_rel, arc_rel: string, hd: bool, changes: ^[dynamic]Mp_Change) -> bool {
	s := settings
	if !rando_any(s) || !strings.contains(arc_rel, "white_scr") {return true}
	l, why := r_list(list_rel, hd)
	if why != "" {fmt.sbprintf(log, "Randomizer: %s\n", why); return false}
	f, ferr := os.open(mp_game_file(arc_rel, hd))
	if ferr != nil {fmt.sbprintf(log, "Randomizer: cannot open %s\n", mp_game_file(arc_rel, hd)); return false}
	defer os.close(f)
	junk := strings.builder_make(context.temp_allocator)
	first := !rando_spoiled
	rando_spoiled = true
	rlog, spoil := first ? log : &junk, first ? &rando_spoil : &junk
	tables := RANDO_TABLES
	for path in tables {
		if !rando_wants(s, path) {continue}
		// (the change already made to it -- the Console DLC's -- else the archive's)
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
				if !ok {fmt.sbprintf(log, "Randomizer: cannot read %s from %s\n", path, arc_rel); return false}
				data, found = d, true
				break
			}
			if !found {continue} // (not in this archive)
		}
		if !rando_table(s, path, data, rlog, spoil) {fmt.sbprintf(rlog, "Randomizer: %s is not a table it reads: left as it is\n", path); continue}
		ch := Mp_Change{path = path, size = u64(len(data)), csize = u64(len(data)), data = data}
		if at >= 0 {changes[at] = ch} else {append(changes, ch)}
	}
	if rando_on_f(s, RF_MUSIC) {rando_music(s, l.entries, f, changes, rlog, spoil)}
	return true
}

// the tables the randomizer changes, for these settings (filelist paths)
rando_wants :: proc(s: Settings, path: string) -> bool {
	if !rando_any(s) {return false}
	on :: proc(s: Settings, fs: ..int) -> bool {for f in fs {if rando_on_f(s, f) {return true}}; return false}
	switch path {
	case "db/resident/bt_chara_spec.wdb": return on(s, RF_EN_HP, RF_EN_STR, RF_EN_MAG, RF_STAGGER, RF_ELEM, RF_PHYS, RF_DEBUFF, RF_DROPS)
	case "db/resident/treasurebox.wdb": return on(s, RF_TREASURE)
	case "db/resident/searchitem.wdb": return on(s, RF_HIDDEN)
	case "db/resident/shop.wdb": return on(s, RF_SHOP_ITEMS)
	case "db/resident/item.wdb": return on(s, RF_PRICES)
	case "db/resident/item_weapon.wdb": return on(s, RF_EQUIP, RF_WPASSIVE, RF_ACC)
	case MP_WDB: return on(s, RF_CRYS_STATS, RF_CRYS_ABIL, RF_CP, RF_MON_ABIL, RF_MON_HP, RF_MON_STR, RF_MON_MAG, RF_TREASURE)
	}
	return false
}

// one table changed in place (d: unpacked); log: what was done, spoil: the spoiler log. false: not a table it reads
rando_table :: proc(s: Settings, path: string, d: []u8, log, spoil: ^strings.Builder) -> bool {
	if path == MP_WDB {
		pack, ok := wpd_records(d)
		if !ok {return false}
		for r in pack {
			sub := d[r.off:][:r.size]
			switch r.name {
			case "r_grow_pc008", "r_grow_pc010":
				if rando_on_f(s, RF_CRYS_STATS) || rando_on_f(s, RF_CRYS_ABIL) {
					if w, wok := wpd_open(sub); wok {rando_crystal(&w, s, r.name == "r_grow_pc008" ? "Serah" : "Noel", log, spoil)}
				}
			case "r_crys_pt": if rando_on_f(s, RF_CP) {if w, wok := wpd_open(sub); wok {rando_cp(&w, s, log)}}
			case "r_grow_st": if rando_on_f(s, RF_MON_ABIL) || rando_on_f(s, RF_MON_HP) || rando_on_f(s, RF_MON_STR) || rando_on_f(s, RF_MON_MAG) {if w, wok := wpd_open(sub); wok {rando_monsters(&w, s, log, spoil)}}
			case "r_treasurebox": if rando_on_f(s, RF_TREASURE) {if w, wok := wpd_open(sub); wok {rando_treasures(&w, s, log, spoil)}}
			}
		}
		return true
	}
	w, ok := wpd_open(d)
	if !ok {return false}
	switch path {
	case "db/resident/bt_chara_spec.wdb": rando_enemies(&w, s, log, spoil)
	case "db/resident/treasurebox.wdb":
		junk := strings.builder_make(context.temp_allocator) // (the same boxes as r_treasurebox: its spoiler stands)
		rando_treasures(&w, s, &junk, &junk)
	case "db/resident/searchitem.wdb": rando_hidden(&w, s, log, spoil)
	case "db/resident/shop.wdb": rando_shops(&w, s, log, spoil)
	case "db/resident/item.wdb": rando_items(&w, s, log)
	case "db/resident/item_weapon.wdb": rando_equipment(&w, s, log, spoil)
	}
	return true
}

// Serah's / Noel's Crystarium: stats within a role's 20-level bands, abilities among a role's levels
rando_crystal :: proc(w: ^Wpd, s: Settings, who: string, log, spoil: ^strings.Builder) {
	if !fld_has(w, "sAbilityId", "u4Role", "u7Lv", "u3Kind", "u16Value") {fmt.sbprintf(log, "Randomizer: %s's Crystarium: fields not found, left as it is\n", who); return}
	Node :: struct {kind, value, ability: u32}
	n_stats, n_abil := 0, 0
	for role in u32(0) ..< 16 {
		if rando_on_f(s, RF_CRYS_STATS) {
			for band in 0 ..< 5 {
				idx := make([dynamic]int, context.temp_allocator)
				for r, i in w.recs {
					k, lv := fld_get(w, r, "u3Kind"), int(fld_get(w, r, "u7Lv"))
					if fld_get(w, r, "u4Role") == role && k >= 1 && k <= 3 && (lv - 1) / 20 == band {append(&idx, i)}
				}
				vals := make([]Node, len(idx), context.temp_allocator)
				for i, k in idx {vals[k] = {fld_get(w, w.recs[i], "u3Kind"), fld_get(w, w.recs[i], "u16Value"), 0}}
				rng := rng_for(s.rando_seed, fmt.tprintf("crystarium stats %s %d %d", who, role, band))
				rng_shuffle(&rng, vals)
				for i, k in idx {fld_set(w, w.recs[i], "u3Kind", vals[k].kind); fld_set(w, w.recs[i], "u16Value", vals[k].value)}
				n_stats += len(idx)
			}
		}
		if rando_on_f(s, RF_CRYS_ABIL) {
			idx := make([dynamic]int, context.temp_allocator)
			lowest, low_lv := -1, u32(1000)
			for r, i in w.recs {
				if fld_get(w, r, "u4Role") != role || fld_get(w, r, "u3Kind") != 6 {continue}
				append(&idx, i)
				if lv := fld_get(w, r, "u7Lv"); lv < low_lv {lowest, low_lv = i, lv}
			}
			// (the role's first ability stays: its basic command)
			for k := 0; k < len(idx); k += 1 {if idx[k] == lowest {ordered_remove(&idx, k); break}}
			vals := make([]Node, len(idx), context.temp_allocator)
			for i, k in idx {vals[k] = {6, fld_get(w, w.recs[i], "u16Value"), fld_get(w, w.recs[i], "sAbilityId")}}
			rng := rng_for(s.rando_seed, fmt.tprintf("crystarium abilities %s %d", who, role))
			rng_shuffle(&rng, vals)
			for i, k in idx {fld_set(w, w.recs[i], "sAbilityId", vals[k].ability); fld_set(w, w.recs[i], "u16Value", vals[k].value)}
			n_abil += len(idx)
		}
	}
	// (the records' names: gr_<chara><role><level>, roles at Commando, bl Ravager, df Sentinel, ja Saboteur, eh Synergist, hl Medic)
	kinds := [4]string{"", "HP", "Strength", "Magic"}
	fmt.sbprintf(spoil, "\n== %s's Crystarium (role level: bonus)\n", who)
	for r in w.recs {
		k := fld_get(w, r, "u3Kind")
		if k == 6 {
			fmt.sbprintf(spoil, "%s: %s\n", r.name, wpd_cstr(w, fld_get(w, r, "sAbilityId")))
		} else if k >= 1 && k <= 3 {
			fmt.sbprintf(spoil, "%s: %s +%d\n", r.name, kinds[k], fld_get(w, r, "u16Value"))
		}
	}
	fmt.sbprintf(log, "Randomizer: %s's Crystarium: %d stat bonuses, %d abilities moved\n", who, n_stats, n_abil)
}

// the CP each Crystarium level costs (cp000..cp005: the characters'; the rest the monsters' materials)
rando_cp :: proc(w: ^Wpd, s: Settings, log: ^strings.Builder) {
	v := rando_range(s, RF_CP)
	n := 0
	for r in w.recs {
		if len(r.name) != 5 || !strings.has_prefix(r.name, "cp00") || r.name[4] > '5' {continue}
		rng := rng_for(s.rando_seed, fmt.tprintf("cp %s", r.name))
		for k in 1 ..= 99 {
			name := fmt.tprintf("iP%d", k)
			if name not_in w.flds {continue}
			c := fld_get(w, r, name)
			// (whole tens past 100: as the game's)
			nc := scale_in(c, rng_factor(&rng, v), 1, 9999999)
			if c >= 100 {nc = max(10, (nc + 5) / 10 * 10)}
			fld_set(w, r, name, nc)
			n += 1
		}
	}
	fmt.sbprintf(log, "Randomizer: %d Crystarium CP costs changed\n", n)
}

// the monsters' growth (r_grow_st): abilities learned by level traded within a role, stats varied
rando_monsters :: proc(w: ^Wpd, s: Settings, log, spoil: ^strings.Builder) {
	if !fld_has(w, "u5RoleStyle", "sAbi0", "u7Lv0", "iHpMin", "iHpMax") {fmt.sbprintf(log, "Randomizer: monster growth: fields not found, left as it is\n"); return}
	n_ab, n_st := 0, 0
	if rando_on_f(s, RF_MON_ABIL) {
		Slot :: struct {rec, k: int}
		roles := make(map[u32]bool, allocator = context.temp_allocator)
		for r in w.recs {roles[fld_get(w, r, "u5RoleStyle")] = true}
		keys, _ := slice.map_keys(roles, context.temp_allocator)
		slice.sort(keys)
		for role in keys {
			slots := make([dynamic]Slot, context.temp_allocator)
			for r, i in w.recs {
				if fld_get(w, r, "u5RoleStyle") != role {continue}
				for k in 0 ..< 32 {
					an, ln := fmt.tprintf("sAbi%d", k), fmt.tprintf("u7Lv%d", k)
					if an not_in w.flds || ln not_in w.flds {break}
					// (learned by leveling: its level past 0 -- the ones it starts with stay)
					if wpd_cstr(w, fld_get(w, r, an)) != "" && fld_get(w, r, ln) > 0 {append(&slots, Slot{i, k})}
				}
			}
			vals := make([]u32, len(slots), context.temp_allocator)
			for sl, j in slots {vals[j] = fld_get(w, w.recs[sl.rec], fmt.tprintf("sAbi%d", sl.k))}
			rng := rng_for(s.rando_seed, fmt.tprintf("monster abilities %d", role))
			rng_shuffle(&rng, vals)
			// (an ability twice in one monster: swapped with another slot, a few tries)
			has :: proc(w: ^Wpd, slots: []Slot, vals: []u32, j: int) -> bool {
				for o, k in slots {if k != j && o.rec == slots[j].rec && vals[k] == vals[j] {return true}}
				r := w.recs[slots[j].rec]
				for k in 0 ..< 32 {
					an, ln := fmt.tprintf("sAbi%d", k), fmt.tprintf("u7Lv%d", k)
					if an not_in w.flds || ln not_in w.flds {break}
					if fld_get(w, r, ln) == 0 && fld_get(w, r, an) == vals[j] {return true}
				}
				return false
			}
			for j in 0 ..< len(slots) {
				for t := 0; t < 20 && has(w, slots[:], vals, j); t += 1 {
					o := rng_below(&rng, len(slots))
					vals[j], vals[o] = vals[o], vals[j]
				}
			}
			for sl, j in slots {fld_set(w, w.recs[sl.rec], fmt.tprintf("sAbi%d", sl.k), vals[j])}
			n_ab += len(slots)
		}
	}
	// (each stat its own range; the three draws always made, in this order, so one stat's result never depends on the
	// others' choices -- and all three alike give the single Monster Growth choice's old results)
	if vs := ([3]f64{rando_range(s, RF_MON_HP), rando_range(s, RF_MON_STR), rando_range(s, RF_MON_MAG)}); vs[0] > 0 || vs[1] > 0 || vs[2] > 0 {
		for r in w.recs {
			rng := rng_for(s.rando_seed, fmt.tprintf("monster growth %s", r.name))
			for st, k in ([3]string{"Hp", "Phy", "Mgk"}) {
				lo, hi := fmt.tprintf("i%sMin", st), fmt.tprintf("i%sMax", st)
				f := factor_of(rng_unit(&rng), vs[k])
				a, b := fld_get_signed(w, r, lo), fld_get_signed(w, r, hi)
				if vs[k] <= 0 || (a <= 0 && b <= 0) {continue}
				fld_set(w, r, lo, u32(max(1, i32(math.round(f64(a) * f)))))
				fld_set(w, r, hi, u32(max(1, i32(math.round(f64(b) * f)))))
				n_st += 1
			}
		}
	}
	if n_ab > 0 {
		fmt.sbprintf(spoil, "\n== Monster abilities (monster: level ability, ...)\n")
		for r in w.recs {
			fmt.sbprintf(spoil, "%s (%s):", r.name, wpd_cstr(w, fld_get(w, r, "sBtCharaSpecId")))
			for k in 0 ..< 32 {
				an, ln := fmt.tprintf("sAbi%d", k), fmt.tprintf("u7Lv%d", k)
				if an not_in w.flds || ln not_in w.flds {break}
				if a := wpd_cstr(w, fld_get(w, r, an)); a != "" {fmt.sbprintf(spoil, " %d %s", fld_get(w, r, ln), a)}
			}
			fmt.sbprintf(spoil, "\n")
		}
	}
	fmt.sbprintf(log, "Randomizer: monsters: %d abilities traded, %d growth stats changed\n", n_ab, n_st)
}

rando_enemies :: proc(w: ^Wpd, s: Settings, log, spoil: ^strings.Builder) {
	if !fld_has(w, "u24MaxHp", "u16StatusStr", "u16StatusMgk", "u4ElemDefEx7", "u8StatusDef15", "s10DropItem0") {fmt.sbprintf(log, "Randomizer: bt_chara_spec: fields not found, left as it is\n"); return}
	// (an enemy: m..., past 100 HP -- not 1000 HP with 20 Strength and 20 Magic, the placeholder of parts and of records
	// given their stats elsewhere)
	enemy :: proc(w: ^Wpd, r: Wpd_Rec) -> bool {
		hp := fld_get(w, r, "u24MaxHp")
		return strings.has_prefix(r.name, "m") && hp > 100 && !(hp == 1000 && fld_get(w, r, "u16StatusStr") == 20 && fld_get(w, r, "u16StatusMgk") == 20)
	}
	n := 0
	if vs := ([3]f64{rando_range(s, RF_EN_HP), rando_range(s, RF_EN_STR), rando_range(s, RF_EN_MAG)}); vs[0] > 0 || vs[1] > 0 || vs[2] > 0 {
		for r in w.recs {
			if !enemy(w, r) {continue}
			rng := rng_for(s.rando_seed, fmt.tprintf("enemy %s", r.name))
			for name, k in ([3]string{"u24MaxHp", "u16StatusStr", "u16StatusMgk"}) {
				f := factor_of(rng_unit(&rng), vs[k]) // (drawn always, as for monster growth)
				if vs[k] > 0 {fld_set(w, r, name, scale_in(fld_get(w, r, name), f, 1, fld_max(w, name)))}
			}
			n += 1
		}
	}
	if v := rando_range(s, RF_STAGGER); v > 0 {
		for r in w.recs {
			if !enemy(w, r) {continue}
			rng := rng_for(s.rando_seed, fmt.tprintf("stagger %s", r.name))
			if b := fld_get(w, r, "u12BrChainBonus"); b > 100 && b < 1000 {fld_set(w, r, "u12BrChainBonus", scale_in(b, rng_factor(&rng, v), 101, 999))}
			if c := fld_get(w, r, "u12KeepVal"); c >= 1 && c <= 99 {fld_set(w, r, "u12KeepVal", scale_in(c, rng_factor(&rng, v), 1, 99))}
		}
	}
	if rando_on_f(s, RF_ELEM) {
		random := rando_mode_of(s, RF_ELEM) == 1
		for r in w.recs {
			if !enemy(w, r) {continue}
			e: [6]u32
			all_immune := true
			for k in 0 ..< 6 {e[k] = fld_get(w, r, fmt.tprintf("u4ElemDefEx%d", k + 2)); if e[k] != 4 {all_immune = false}}
			if all_immune {continue}
			rng := rng_for(s.rando_seed, fmt.tprintf("elements %s", r.name))
			if random {
				W :: [6]int{50, 20, 14, 6, 5, 5} // (normal, weak, halved, resistant, immune, absorbs)
				wts := W
				for k in 0 ..< 6 {e[k] = u32(rng_weighted(&rng, wts[:]))}
				hurts := false
				for x in e {if x <= 1 {hurts = true}}
				if !hurts {e[rng_below(&rng, 6)] = 0}
			} else {rng_shuffle(&rng, e[:])}
			for k in 0 ..< 6 {fld_set(w, r, fmt.tprintf("u4ElemDefEx%d", k + 2), e[k])}
		}
	}
	if rando_on_f(s, RF_PHYS) {
		random := rando_mode_of(s, RF_PHYS) == 1
		for r in w.recs {
			if !enemy(w, r) {continue}
			p, m := fld_get(w, r, "u4ElemDefEx0"), fld_get(w, r, "u4ElemDefEx1")
			if p == 4 && m == 4 {continue}
			rng := rng_for(s.rando_seed, fmt.tprintf("physmag %s", r.name))
			if random {
				W :: [5]int{60, 5, 20, 10, 5} // (normal, weak, halved, resistant, immune)
				wts := W
				p, m = u32(rng_weighted(&rng, wts[:])), u32(rng_weighted(&rng, wts[:]))
				if p == 4 && m == 4 {m = 0}
			} else {p, m = m, p}
			fld_set(w, r, "u4ElemDefEx0", p)
			fld_set(w, r, "u4ElemDefEx1", m)
		}
	}
	if rando_on_f(s, RF_DEBUFF) {
		random := rando_mode_of(s, RF_DEBUFF) == 1
		for r in w.recs {
			if !enemy(w, r) {continue}
			idx := make([dynamic]int, context.temp_allocator)
			vals := make([dynamic]u32, context.temp_allocator)
			for k in 0 ..< 16 {
				v := fld_get(w, r, fmt.tprintf("u8StatusDef%d", k))
				if v >= 99 {continue} // (immunities stay)
				append(&idx, k)
				append(&vals, v)
			}
			rng := rng_for(s.rando_seed, fmt.tprintf("debuffs %s", r.name))
			if random {
				LV :: [6]u32{0, 10, 30, 50, 70, 90}
				W :: [6]int{15, 10, 35, 15, 15, 10}
				lv, wts := LV, W
				for &v in vals {v = lv[rng_weighted(&rng, wts[:])]}
			} else {rng_shuffle(&rng, vals[:])}
			for k, j in idx {fld_set(w, r, fmt.tprintf("u8StatusDef%d", k), vals[j])}
		}
	}
	if rando_on_f(s, RF_DROPS) {
		fmt.sbprintf(spoil, "\n== Enemy drops (enemy: common / rare)\n")
		for d in 0 ..< 2 {
			item, num, prob := fmt.tprintf("s10DropItem%d", d), fmt.tprintf("u8NumDrop%d", d), fmt.tprintf("u14DropProb%d", d)
			Drop :: struct {item, num, prob: u32}
			idx := make([dynamic]int, context.temp_allocator)
			for r, i in w.recs {
				it := fld_str(w, r, item)
				if !strings.has_prefix(r.name, "m") || it == "" || strings.has_prefix(it, "$") || strings.has_prefix(it, "key_") || strings.has_prefix(it, "mcr_") || fld_get(w, r, prob) == 0 {continue}
				append(&idx, i)
			}
			vals := make([]Drop, len(idx), context.temp_allocator)
			for i, k in idx {r := w.recs[i]; vals[k] = {fld_get(w, r, item), fld_get(w, r, num), fld_get(w, r, prob)}}
			rng := rng_for(s.rando_seed, fmt.tprintf("drops %d", d))
			rng_shuffle(&rng, vals)
			for i, k in idx {r := w.recs[i]; fld_set(w, r, item, vals[k].item); fld_set(w, r, num, vals[k].num); fld_set(w, r, prob, vals[k].prob)}
		}
		for r in w.recs {
			if !strings.has_prefix(r.name, "m") {continue}
			a, b := fld_str(w, r, "s10DropItem0"), fld_str(w, r, "s10DropItem1")
			if (a == "" || a[0] == '$') && (b == "" || b[0] == '$') {continue}
			fmt.sbprintf(spoil, "%s: %s / %s\n", r.name, a, b)
		}
	}
	fmt.sbprintf(log, "Randomizer: enemies: %d stat sets changed\n", n)
}

TREASURE_KEEP :: [?]string{"key_", "opt", "frg", "tmap", "mcr_", "phoenix", "oparts"}
rando_treasures :: proc(w: ^Wpd, s: Settings, log, spoil: ^strings.Builder) {
	if !fld_has(w, "s11ItemResourceId", "iItemCount", "s8NextTreasureBoxResourceId") {fmt.sbprintf(log, "Randomizer: treasurebox: fields not found, left as it is\n"); return}
	// (a box another one leads to, or that leads to one, stays: chained boxes are the story's)
	led := make(map[string]bool, allocator = context.temp_allocator)
	for r in w.recs {if n := fld_str(w, r, "s8NextTreasureBoxResourceId"); n != "" {led[n] = true}}
	idx := make([dynamic]int, context.temp_allocator)
	keep := TREASURE_KEEP
	outer: for r, i in w.recs {
		item := fld_str(w, r, "s11ItemResourceId")
		for k in keep {if strings.has_prefix(item, k) {continue outer}}
		if fld_str(w, r, "s8NextTreasureBoxResourceId") != "" || led[r.name] || strings.contains(r.name, "frgm") {continue}
		if item == "" && fld_get(w, r, "iItemCount") == 0 {continue}
		append(&idx, i)
	}
	Content :: struct {item, count: u32}
	vals := make([]Content, len(idx), context.temp_allocator)
	for i, k in idx {vals[k] = {fld_get(w, w.recs[i], "s11ItemResourceId"), fld_get(w, w.recs[i], "iItemCount")}}
	rng := rng_for(s.rando_seed, "treasures")
	rng_shuffle(&rng, vals)
	// (the empty string's index: gil)
	str_of :: proc(w: ^Wpd, v: u32) -> string {
		a := w.arrays["s11ItemResourceId"]
		at := a.off + 4 * (int(v) / a.per)
		if at + 4 > len(w.d) || a.per == 0 {return ""}
		return wpd_cstr(w, (rd_be32(w.d, at) >> uint((int(v) % a.per) * a.bits)) & (u32(1) << uint(a.bits) - 1))
	}
	if rando_mode_of(s, RF_TREASURE) == 1 { 	// & Amounts: gil by up to ±50% (whole tens), items 1..about twice
		ra := rng_for(s.rando_seed, "treasure amounts")
		for &v in vals {
			c := i32(v.count)
			if c <= 0 {continue}
			it := str_of(w, v.item)
			if it == "" {
				v.count = u32(max(10, i32(math.round(f64(c) * rng_factor(&ra, 0.5) / 10)) * 10))
			} else if strings.has_prefix(it, "it_") || strings.has_prefix(it, "material_") || strings.has_prefix(it, "cs_") || strings.has_prefix(it, "cc_") {
				v.count = u32(max(1, i32(math.round(f64(c) * (0.5 + rng_unit(&ra) * 1.5)))))
			}
		}
	}
	fmt.sbprintf(spoil, "\n== Treasures (box: item x count; no item: gil)\n")
	for i, k in idx {
		fld_set(w, w.recs[i], "s11ItemResourceId", vals[k].item)
		fld_set(w, w.recs[i], "iItemCount", vals[k].count)
		it := str_of(w, vals[k].item)
		fmt.sbprintf(spoil, "%s: %s x %d\n", w.recs[i].name, it == "" ? "gil" : it, vals[k].count)
	}
	fmt.sbprintf(log, "Randomizer: %d treasures shuffled\n", len(idx))
}

// Mog's finds (searchitem): the item names traded among the finds' slots (string offsets of one table)
rando_hidden :: proc(w: ^Wpd, s: Settings, log, spoil: ^strings.Builder) {
	if !fld_has(w, "sItemName0", "sItemName7") {fmt.sbprintf(log, "Randomizer: searchitem: fields not found, left as it is\n"); return}
	Slot :: struct {rec, k: int}
	slots := make([dynamic]Slot, context.temp_allocator)
	for r, i in w.recs {
		for k in 0 ..< 8 {
			it := fld_str(w, r, fmt.tprintf("sItemName%d", k))
			if it == "" || strings.has_prefix(it, "mcr_") || strings.has_prefix(it, "key_") || strings.has_prefix(it, "opt") || strings.has_prefix(it, "frg") {continue}
			append(&slots, Slot{i, k})
		}
	}
	vals := make([]u32, len(slots), context.temp_allocator)
	for sl, j in slots {vals[j] = fld_get(w, w.recs[sl.rec], fmt.tprintf("sItemName%d", sl.k))}
	rng := rng_for(s.rando_seed, "hidden items")
	rng_shuffle(&rng, vals)
	for sl, j in slots {fld_set(w, w.recs[sl.rec], fmt.tprintf("sItemName%d", sl.k), vals[j])}
	fmt.sbprintf(spoil, "\n== Hidden items (find: items)\n")
	for r in w.recs {
		line := strings.builder_make(context.temp_allocator)
		for k in 0 ..< 8 {if it := fld_str(w, r, fmt.tprintf("sItemName%d", k)); it != "" {fmt.sbprintf(&line, " %s", it)}}
		if strings.builder_len(line) > 0 {fmt.sbprintf(spoil, "%s:%s\n", r.name, strings.to_string(line))}
	}
	fmt.sbprintf(log, "Randomizer: %d hidden items traded\n", len(slots))
}

SHOP_ITEMS :: 32
rando_shops :: proc(w: ^Wpd, s: Settings, log, spoil: ^strings.Builder) {
	if !fld_has(w, "sItemLabel1", "sItemLabel32") {fmt.sbprintf(log, "Randomizer: shop: fields not found, left as it is\n"); return}
	names: [SHOP_ITEMS]string
	for k in 0 ..< SHOP_ITEMS {names[k] = fmt.tprintf("sItemLabel%d", k + 1)}
	// one mapping of string offsets onto themselves (a permutation of the items sold), applied to every record
	vals := make([dynamic]u32, context.temp_allocator)
	seen := make(map[u32]bool, allocator = context.temp_allocator)
	for r in w.recs {
		for n in names {
			v := fld_get(w, r, n)
			it := wpd_cstr(w, v)
			if it == "" || seen[v] || strings.has_prefix(it, "key_") || strings.has_prefix(it, "opt") {continue}
			seen[v] = true
			append(&vals, v)
		}
	}
	to := slice.clone(vals[:], context.temp_allocator)
	rng := rng_for(s.rando_seed, "shop items")
	rng_shuffle(&rng, to)
	m := make(map[u32]u32, allocator = context.temp_allocator)
	for v, k in vals {m[v] = to[k]}
	for r in w.recs {for n in names {if v, has := m[fld_get(w, r, n)]; has {fld_set(w, r, n, v)}}}
	fmt.sbprintf(spoil, "\n== Shops (shop version: items)\n")
	for r in w.recs {
		fmt.sbprintf(spoil, "%s:", r.name)
		for n in names {if it := fld_str(w, r, n); it != "" {fmt.sbprintf(spoil, " %s", it)}}
		fmt.sbprintf(spoil, "\n")
	}
	fmt.sbprintf(log, "Randomizer: shops: %d items mapped\n", len(vals))
}

rando_items :: proc(w: ^Wpd, s: Settings, log: ^strings.Builder) {
	if !fld_has(w, "uPurchasePrice", "uSellPrice") {fmt.sbprintf(log, "Randomizer: item: fields not found, left as it is\n"); return}
	n := 0
	if v := rando_range(s, RF_PRICES); v > 0 {
		for r in w.recs {
			buy, sell := fld_get(w, r, "uPurchasePrice"), fld_get(w, r, "uSellPrice")
			if buy == 0 && sell == 0 {continue}
			rng := rng_for(s.rando_seed, fmt.tprintf("price %s", r.name))
			f := rng_factor(&rng, v)
			fld_set(w, r, "uPurchasePrice", scale_in(buy, f, 1, 9999999))
			fld_set(w, r, "uSellPrice", scale_in(sell, f, 1, 9999999))
			n += 1
		}
	}
	fmt.sbprintf(log, "Randomizer: %d prices changed\n", n)
}

rando_equipment :: proc(w: ^Wpd, s: Settings, log, spoil: ^strings.Builder) {
	if !fld_has(w, "sAbility", "sAbility2", "sAbility3", "sAbilityName", "sOtherItemId", "u8StatusModKind0", "u8StatusModKind1", "u4StatusModType", "i16StatusModVal", "i16AttackModVal", "i16MagicModVal") {
		fmt.sbprintf(log, "Randomizer: item_weapon: fields not found, left as it is\n")
		return
	}
	weapon :: proc(n: string) -> bool {return strings.has_prefix(n, "wea_")}
	n_eq, n_wp, n_acc := 0, 0, 0
	if v := rando_range(s, RF_EQUIP); v > 0 {
		for r in w.recs {
			rng := rng_for(s.rando_seed, fmt.tprintf("equipment %s", r.name))
			names := weapon(r.name) ? []string{"i16AttackModVal", "i16MagicModVal"} : strings.has_prefix(r.name, "acc_") ? []string{"i16StatusModVal"} : nil
			for name in names {
				x := fld_get_signed(w, r, name)
				if x <= 0 {continue}
				fld_set(w, r, name, u32(clamp(i32(math.round(f64(x) * rng_factor(&rng, v))), 1, 32767)))
				n_eq += 1
			}
		}
	}
	if rando_on_f(s, RF_WPASSIVE) { 	// each character's weapons (wea_ser_*, wea_noe_*): sAbility with its help
		for who in ([2]string{"wea_ser_", "wea_noe_"}) {
			Pas :: struct {ab, help: u32}
			idx := make([dynamic]int, context.temp_allocator)
			for r, i in w.recs {if strings.has_prefix(r.name, who) && wpd_cstr(w, fld_get(w, r, "sAbility")) != "" {append(&idx, i)}}
			vals := make([]Pas, len(idx), context.temp_allocator)
			for i, k in idx {vals[k] = {fld_get(w, w.recs[i], "sAbility"), fld_get(w, w.recs[i], "sOtherItemId")}}
			rng := rng_for(s.rando_seed, fmt.tprintf("weapon passives %s", who))
			rng_shuffle(&rng, vals)
			for i, k in idx {fld_set(w, w.recs[i], "sAbility", vals[k].ab); fld_set(w, w.recs[i], "sOtherItemId", vals[k].help)}
			n_wp += len(idx)
		}
		fmt.sbprintf(spoil, "\n== Weapon passives (weapon: ability)\n")
		for r in w.recs {if weapon(r.name) {fmt.sbprintf(spoil, "%s: %s\n", r.name, wpd_cstr(w, fld_get(w, r, "sAbility")))}}
	}
	if rando_on_f(s, RF_ACC) { 	// accessory families (acc_NNN_X*, tiers by name) traded with families of as many tiers
		EFFECT :: [?]string{"sAbility", "sAbility2", "sAbility3", "sAbilityName", "sOtherItemId", "u8StatusModKind0", "u8StatusModKind1", "u4StatusModType", "i16StatusModVal"}
		fams := make(map[string][dynamic]int, allocator = context.temp_allocator)
		for r, i in w.recs {
			if !strings.has_prefix(r.name, "acc_") || len(r.name) != 11 || wpd_cstr(w, fld_get(w, r, "sAbility")) == "" {continue}
			key := r.name[:9]
			if key not_in fams {fams[key] = make([dynamic]int, context.temp_allocator)}
			append(&fams[key], i)
		}
		keys, _ := slice.map_keys(fams, context.temp_allocator)
		slice.sort(keys)
		by_n := make(map[int][dynamic]string, allocator = context.temp_allocator)
		for k in keys {
			n := len(fams[k])
			if n not_in by_n {by_n[n] = make([dynamic]string, context.temp_allocator)}
			append(&by_n[n], k)
		}
		sizes, _ := slice.map_keys(by_n, context.temp_allocator)
		slice.sort(sizes)
		effect := EFFECT
		for n in sizes {
			group := by_n[n][:]
			if len(group) < 2 {continue}
			// (each family's effects, tier for tier, read before any is written)
			saved := make([][]u32, len(group) * n, context.temp_allocator)
			for fk, gi in group {
				for t in 0 ..< n {
					r := w.recs[fams[fk][t]]
					e := make([]u32, len(effect), context.temp_allocator)
					for name, j in effect {e[j] = fld_get(w, r, name)}
					saved[gi * n + t] = e
				}
			}
			order := make([]int, len(group), context.temp_allocator)
			for k in 0 ..< len(order) {order[k] = k}
			rng := rng_for(s.rando_seed, fmt.tprintf("accessories %d", n))
			rng_shuffle(&rng, order)
			for fk, gi in group {
				for t in 0 ..< n {
					r := w.recs[fams[fk][t]]
					for name, j in effect {fld_set(w, r, name, saved[order[gi] * n + t][j])}
				}
			}
			n_acc += len(group)
		}
		fmt.sbprintf(spoil, "\n== Accessory effects (accessory: ability)\n")
		for r in w.recs {if strings.has_prefix(r.name, "acc_") {fmt.sbprintf(spoil, "%s: %s\n", r.name, wpd_cstr(w, fld_get(w, r, "sAbility")))}}
	}
	fmt.sbprintf(log, "Randomizer: equipment: %d stats changed, %d weapon passives and %d accessory families traded\n", n_eq, n_wp, n_acc)
}

// the music: each track's entry pointed at another track's data, among tracks of one kind (the SCD's channel count and
// rate: stereo, or the areas' four-channel tracks)
MUSIC_KEEP :: [?]string{"music_6gameover", "music_A_gameov", "music_Fanfa_G", "music_Fanfa_VG", "music_EndRoll", "music_LoopDemo", "music_bat_short"}
rando_music :: proc(s: Settings, entries: []Fl2_Entry, f: ^os.File, changes: ^[dynamic]Mp_Change, log, spoil: ^strings.Builder) {
	kinds := make(map[u64][dynamic]string, allocator = context.temp_allocator)
	keep := MUSIC_KEEP
	outer: for e in entries {
		if !strings.has_prefix(e.path, "sound/pack/8000/") || !strings.has_suffix(e.path, ".win32.scd") || e.size != e.csize {continue}
		base := e.path[strings.last_index_byte(e.path, '/') + 1:]
		base = base[:len(base) - len(".win32.scd")]
		if !strings.has_prefix(base, "music_") {continue}
		for k in keep {if base == k {continue outer}}
		// (the SCD's first sound: its channels and rate)
		h: [0x800]u8
		if n, err := os.read_at(f, h[:], i64(e.pos) * 0x800); err != nil || n != len(h) || string(h[:8]) != "SEDBSSCF" {continue}
		le :: proc(b: []u8, o: int) -> u32 {return o + 4 <= len(b) ? u32(b[o]) | u32(b[o + 1]) << 8 | u32(b[o + 2]) << 16 | u32(b[o + 3]) << 24 : 0}
		hs := int(le(h[:], 0x0c) >> 16)
		t3 := int(le(h[:], hs + 0x0c))
		so := t3 < len(h) - 4 ? int(le(h[:], t3)) : 0
		if so <= 0 || so + 16 > len(h) {continue}
		kind := u64(le(h[:], so + 4)) << 32 | u64(le(h[:], so + 8))
		if kind not_in kinds {kinds[kind] = make([dynamic]string, context.temp_allocator)}
		append(&kinds[kind], e.path)
	}
	keys, _ := slice.map_keys(kinds, context.temp_allocator)
	slice.sort(keys)
	n := 0
	fmt.sbprintf(spoil, "\n== Music (track: plays)\n")
	for k in keys {
		tracks := kinds[k][:]
		if len(tracks) < 2 {continue}
		to := slice.clone(tracks, context.temp_allocator)
		rng := rng_for(s.rando_seed, fmt.tprintf("music %x", k))
		rng_shuffle(&rng, to)
		for t, i in tracks {
			if to[i] == t {continue}
			append(changes, Mp_Change{path = t, alias = to[i]})
			fmt.sbprintf(spoil, "%s: %s\n", t, to[i])
			n += 1
		}
	}
	fmt.sbprintf(log, "Randomizer: %d music tracks traded\n", n)
}

// the spoiler log beside the tables (<data>/mods/randomizer_spoiler.txt): the seed, the features and what moved where
rando_spoiler_write :: proc(dir: string, spoil: string) {
	p := pjoin({dir, "randomizer_spoiler.txt"}, context.temp_allocator)
	if !rando_any(settings) {_ = os.remove(p); return}
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "AlbaRecomp randomizer %d: seed %08X\n", RANDO_VERSION, settings.rando_seed)
	for f, k in RANDO_FEATS {
		if !settings.rando_feat[k] {continue}
		fmt.sbprintf(&b, "%s %s\n", f.name, len(f.modes) > 0 ? f.modes[rando_mode_of(settings, k)] : "On")
	}
	strings.write_string(&b, spoil)
	_ = make_dirs(dir)
	_ = os.write_entire_file(p, transmute([]u8)strings.to_string(b))
}

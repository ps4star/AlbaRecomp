// The Features & Mods tab: options that change what the game plays rather than how it is built. Each one goes into
// the built game's AlbaRecomp.cfg (build_game.odin cfg_game_lines), so a change applies the next time the game starts,
// no Build needed (a built game's .cfg is rewritten at once, as on the Options tab).
//   Language
//     Voice       English, or Japanese: the game's own -VoiceJPMode argument (XRC_GAME_ARGS), as the retail launcher
//                 passes it (its setup.xml voice_mode). Both voice sets come with the game (sys/white_*u: English,
//                 white_*c; the cutscenes zNNN_us.win32.wmp English, zNNN.win32.wmp Japanese: Convert Movies does both).
//     Subtitles & UI  the game's text language (SUBTITLE_IDS: every one its files hold -- tested: the title menu translated;
//                 XIII-2's NA/EU data holds Japanese, Korean and Traditional Chinese too, text and fonts), the string the runtime gives it (XRC_LANGUAGE;
//                 src/runtime/hle_system.c steam_language -- else Steam's language for the game)
//   Cutscenes
//     Cutscene Colors  Corrected (default): the movies converted from YUV as the full-range videos they are; Original: the
//                 retail PC port's limited-range conversion (crushed darks, blown-out brights). XRC_MOVIE_COLORS=original
//     Brightness, Contrast, Saturation  sliders, percent (100 = as is): XRC_MOVIE_BRIGHTNESS / _CONTRAST / _SATURATION, folded
//                 into the movie shader's rows when the game starts (hle_d3d9.c movie_shader_colors)
//   Boosters    one switch: XRC_BOOST=1 (overrides/Final Fantasy XIII/ovr_game.c). In the game, F1-F4 and F8 then turn
//               each booster on and off (all off at the start; the keys are not the game's then): F1 game speed 1x..8x by 0.25x (an F1 menu slider);
//               F2 max stats (the party's battle HP, Strength and Magic); F3 max gil (999,999,999, the real gil put
//               back when off); F4 one-hit kills; F8 max CP (every character at 999,999; the real CP, still
//               earned, put back when off). Each change shows the boosters' states at the top left for a moment.
package launcher

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "shared:iv_system/platform"
import "shared:iv_system/ren"
import ui "shared:iv_ui"

// the Boosters' keys in the game (ovr_game.c bst_keys), shown under the switch while it is on
FF13_BOOST_KEYS := [7][2]string {
	{"F1", "Game speed: 1x to 8x in steps of 0.25x (F1 opens the menu, F1 again picks the slider, Left / Right change it)"},
	{"F2", "Max stats on / off: in battle 99,999 HP and 9,999 Strength and Magic"},
	{"F3", "Max gil on / off: 999,999,999 gil; your own gil comes back when off"},
	{"F4", "One-hit kills on / off"},
	{"F8", "Max CP on / off: every character at 999,999 CP; your own CP (still earned) comes back when off"},
	{"F9", "CP multiplier: the CP battles give 1x, 2x, 4x, 8x, then back to 1x"},
	{"F10", "Item drops: default, 100% common, 100% rare (an enemy with no rare item gives its common one)"},
}

LANGUAGES :: [2]string{"English", "Japanese"}
// the text languages: names shown, and Steam's names the game takes (hle_system.c steam_language)
// (from SUBTITLE_ASIA on: XIII only with the Asian ("JP") edition -- its region keeps the game's codes 8 "kr" and 10 "ch",
// and only its data has their text and fonts; XIII-2 with any edition. The runtime presets the game's language global for
// them, hle_system.c)
SUBTITLE_NAMES :: [8]string{"English", "Japanese", "French", "German", "Italian", "Spanish", "Korean", "Traditional Chinese"}
SUBTITLE_IDS :: [8]string{"english", "japanese", "french", "german", "italian", "spanish", "koreana", "tchinese"}
SUBTITLE_ASIA :: 6
subtitle_id :: proc(k: int) -> string {ids := SUBTITLE_IDS; return ids[k] if k >= 0 && k < len(ids) else "english"}
// the choices this game offers (XIII: Korean and Traditional Chinese with the Asian edition only)
subtitle_count :: proc() -> int {return get_game().edition == "JP" ? len(SUBTITLE_IDS) : SUBTITLE_ASIA}
// the text languages this game offers, as indices of SUBTITLE_IDS: XIII-2 NA/EU all eight -- its data has the Japanese,
// Korean and Traditional Chinese text and fonts besides the western five (2026-12-03, verified in the game: menus, field,
// battle, a Japanese new game; the runtime presets the language global past the region's filter, hle_system.c)
// The Asian ("JP") edition: English, Japanese, Korean, Traditional Chinese -- what its region keeps (the game's 00407b00:
// any other becomes English there; its data never tested)
subtitle_choices :: proc() -> []int {
	@(static) alba := [8]int{0, 1, 2, 3, 4, 5, 6, 7}
	@(static) alba_asia := [4]int{0, 1, 6, 7}
	when ALBA {if get_game().edition == "JP" {return alba_asia[:]}}
	@(static) all := [8]int{0, 1, 2, 3, 4, 5, 6, 7}
	when ALBA {return alba[:]} else {return all[:subtitle_count()]}
}
// the language the game is given (XRC_LANGUAGE): one this game does not offer (XIII: an Asian-only one with another
// edition; XIII-2 Asian edition: a western one): English (its text is not there)
subtitle_for_game :: proc(k: int) -> string {
	for c in subtitle_choices() {if c == k {return subtitle_id(k)}}
	return "english"
}

// the tab's scroll position, and its scroll bar's drag (grab: the mouse's offset in the thumb)
feat_scroll: int
feat_scroll_req: int // (--scroll PX: to scroll to once the rows' height is known)
feat_scroll_n: int
feat_h: int // (the rows' height as drawn last frame: the card's height and its scroll range -- 0: not drawn yet)
feat_drag: bool
feat_grab: int
serah_outfit: int // (Serah Sculpting: the outfit whose shapes show)

draw_features :: proc(g: ^Gui, w: ^platform.Window, r: ui.Rect) {
	running := sync.atomic_load(&task.running)
	active := !running
	head, rest := ui.cut_top(r, px(g, 24))
	label(g, g.font, running ? "These can be changed once the current task has finished." : "These apply the next time the game starts; no Build needed.", head, DIM)
	_, rest = ui.cut_top(rest, px(g, 8))
	row_h := px(g, 50)
	label_w := clamp(feat_label_need + px(g, 16), px(g, 230), max(px(g, 230), r.w * 2 / 5)) // (the widest label drawn last frame, 12-14: long translations were cut with "…")
	ctrl_w := px(g, 270)
	label_seen = 0
	boost_keys := boost_key_list()
	// the card as tall as its rows; taller than the tab, it fills the tab and scrolls (the wheel over it, or its scroll
	// bar), as the Options tab does
	// (measured: the height the rows took last frame -- a count kept by hand fell behind the sections added since; the count
	// only for the first frame)
	total := feat_h > 0 ? feat_h + px(g, 16) : rest.h + 1 // (the first frame: the whole tab, scrolling -- the next has the rows measured; the window redraws every frame)
	oc := rest
	if total <= rest.h {oc, _ = ui.cut_top(rest, total)}
	card(g, oc)
	view := ui.inset_xy(oc, px(g, 20), px(g, 8))
	max_scroll := max(0, total - oc.h)
	if feat_scroll_req > 0 && max_scroll > 0 && feat_scroll_n < 60 {feat_scroll = feat_scroll_req; feat_scroll_n += 1} // (main.odin --scroll: its first frames, while the rows are measured)
	oi := view
	if max_scroll > 0 {
		sb_w := px(g, 8)
		track := ui.Rect{view.x + view.w - sb_w + px(g, 12), view.y, sb_w, view.h}
		oi.w -= px(g, 12)
		ch := view.h + max_scroll
		if live(g) && g.drag_id == "" {
			min_th := px(g, 28)
			th := ui.thumb(track, ch, view.h, feat_scroll, true, min_th)
			if inside(oc, g.mouse) {feat_scroll -= frame_wheel * px(g, 16)}
			if g.clicked && inside(ui.outset(track, px(g, 4)), g.mouse) {
				if inside(th, g.mouse) {feat_drag = true; feat_grab = g.mouse.y - th.y} else {feat_scroll += g.mouse.y < th.y ? -view.h : view.h}
				g.clicked = false
			}
			if feat_drag {
				if g.down {feat_scroll = ui.thumb_offset(track, ch, view.h, g.mouse.y, feat_grab, true, min_th)} else {feat_drag = false}
			}
		}
		feat_scroll = clamp(feat_scroll, 0, max_scroll)
		th := ui.thumb(track, ch, view.h, feat_scroll, true, px(g, 28))
		fill_round(g, track, sb_w / 2, ren.Color{0, 0, 0, 12})
		fill_round(g, th, sb_w / 2, feat_drag || inside(ui.outset(track, px(g, 4)), g.mouse) ? ren.Color{0, 0, 0, 110} : ren.Color{0, 0, 0, 70})
	} else {feat_scroll = 0}
	// (the rows scrolled out of the view are clipped; the mouse outside the view reaches none of them -- except a slider
	// being dragged, which follows it anywhere)
	saved_mouse := g.mouse
	if !inside(view, g.mouse) && g.drag_id == "" {g.mouse = {-1 << 20, -1 << 20}}
	defer g.mouse = saved_mouse
	ren.push_clip(g.dl, {view.x - px(g, 6), view.y, oi.w + px(g, 12), view.h})
	defer ren.pop_clip(g.dl)
	oi.y -= feat_scroll
	row := 0
	first := true
	changed := false
	section :: proc(g: ^Gui, oi: ui.Rect, row: ^int, first: ^bool, name: string) {
		top := row^ > 0 ? px(g, 18) : px(g, 4)
		y := oi.y + row^ + top
		section_head(g, oi.x, y, oi.w, name)
		row^ += top + px(g, 34)
		first^ = true
	}
	next_row :: proc(g: ^Gui, oi: ui.Rect, row: ^int, first: ^bool, row_h, label_w, ctrl_w: int, name: string) -> (ctrl, note: ui.Rect) {
		y := oi.y + row^
		if !first^ {separator(g, {oi.x, y, oi.w, 1})}
		first^ = false
		label_seen = max(label_seen, text_w(g.font, tr(name)))
		label(g, g.font, name, {oi.x, y, label_w, row_h}, TEXT)
		ctrl = {oi.x + label_w, y + (row_h - px(g, 32)) / 2, ctrl_w, px(g, 32)}
		note = {ctrl.x + ctrl_w + px(g, 16), y, oi.w - label_w - ctrl_w - px(g, 16), row_h}
		row^ += row_h
		return
	}
	when ALBA {
		// (XIII-2: its languages -- since 2026-12-01: the voices (the game's own -VoiceJPMode: the "c" archives) and the text --,
		// the 4K GUI mod and the HD switch; FF13's save folders, HD Project and button icons are not this game's)
		section(g, oi, &row, &first, "Language")
		{
			names := LANGUAGES
			ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Voice:")
			// (the Asian edition ignores -VoiceJPMode: its voices are its data's -- the game's 00c07c9e)
			asia := get_game().edition == "JP"
			if n, ch := dropdown(g, "voice", ctrl, names[:], settings.voice_jp ? 1 : 0, active = active && !asia); ch {settings.voice_jp = n == 1; changed = true}
			note_text(g, asia ? "The Asian edition chooses its voices itself" : "The spoken language, cutscenes included", note, DIM)
		}
		{
			ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Subtitles & UI:")
			all := SUBTITLE_NAMES
			ch_ix := subtitle_choices()
			subs := make([]string, len(ch_ix), context.temp_allocator)
			sel := 0
			for c, k in ch_ix {subs[k] = all[c]; if c == settings.subs {sel = k}}
			if n, ch := dropdown(g, "subtitles", ctrl, subs, sel, active = active && settings.translation == ""); ch {settings.subs = ch_ix[n]; changed = true}
			note_text(g, settings.translation != "" ? "The Translation's below" : "The language of subtitles, menus and all other text", note, DIM)
		}
		{ // (Translation: an imported pack -- translation.odin)
			ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Translation:")
			if tl_draw_row(g, w, ctrl, note, active) {changed = true}
		}
		section(g, oi, &row, &first, "HD Textures")
		{
			gui := hd_gui_ready()
			proj := hd_project_ready()
			importing := running && task.name == "HD Textures"
			// (the FF XIII-2 HD mod's ZIP: hd2.odin replays its install on copies)
			ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "FF XIII-2 HD:")
			left := hd_project_installed() // (an import's files: finished, or a stopped one's kept to go on from)
			{
				bs := button_strip(g, ctrl, &note, []string{proj ? "Import ZIP Again…" : "Import ZIP…", "Uninstall", "Get"})
				if button(g, bs[0], proj ? "Import ZIP Again…" : "Import ZIP…", active) {browse_for_hd_zip(w)}
				if button(g, bs[1], "Uninstall", active && left) {hd_uninstall_open()}
				if button(g, bs[2], "Get") {hd_open_page()}
			}
			pmsg := "Get downloads the mod's ZIP (Nexus Mods: FF XIII-2 HD); Import ZIP… puts its textures and models beside the game's (about 30 GB free needed while it runs)"
			if importing {
				sync.mutex_lock(&task.mutex)
				pmsg = fmt.tprintf("Importing: %s", task.status)
				sync.mutex_unlock(&task.mutex)
			} else if proj {pmsg = fmt.tprintf("Imported from %s (%s textures); the game's own files are unchanged", hd_info("zip"), hd_info("textures"))} else if left {pmsg = "A stopped import's files are kept: Import ZIP… goes on from them, Uninstall deletes them"}
			// (made for the other voices: the game reads another set of archives -- hd2.odin -- and shows none of it)
			hd_other := !importing && proj && !strings.contains(hd_info("region"), hd_voice_region())
			if hd_other {pmsg = settings.voice_jp ? "Made for the English voices: with Japanese voices the game reads other archives. Import ZIP Again… adds them" : "Made for the Japanese voices: with English voices the game reads other archives. Import ZIP Again… adds them"}
			note_text(g, pmsg, note, importing ? ACCENT : hd_other ? WARN : DIM)
			ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "4K GUI:")
			{
				bs := button_strip(g, ctrl, &note, []string{gui ? "Import ZIP Again…" : "Import ZIP…", "Get"})
				if button(g, bs[0], gui ? "Import ZIP Again…" : "Import ZIP…", active) {browse_for_hd_zip(w)}
				if button(g, bs[1], "Get") {hd_gui_open_page()}
			}
			gmsg := "Get downloads the mod's ZIP (Nexus Mods: HD Fonts and GUI, standalone version); Import ZIP… unpacks its textures (about 0.6 GB) beside the game's"
			if gui {gmsg = fmt.tprintf("Imported from %s (%s files): 4K fonts, menus, maps and portraits", hd_info("archive", gui = true), hd_info("files", gui = true))}
			note_text(g, gmsg, note, DIM)
			ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "HD Textures:")
			ready := gui || proj
			if on, ch := toggle(g, ctrl, ready && settings.hd_on, active && ready); ch && ready {settings.hd_on = on; changed = true}
			packs := proj && gui ? "the FF XIII-2 HD and the 4K GUI textures" : proj ? "the FF XIII-2 HD textures and models" : "the 4K GUI textures"
			note_text(g, !ready ? "Import an HD mod first" : settings.hd_on ? fmt.tprintf("The game uses %s", packs) : "The game's own textures", note, DIM)
			// (the check: the HD archives are the import's and not the game's own, the GUI textures there, the .cfg pointing
			// at them -- hdcheck.odin; Verify reads every archive again)
			ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Status:")
			hd_busy := running && (task.name == "HD Textures" || task.name == "Verify HD")
			if button(g, ctrl, "Verify", active && ready) {task_start("Verify HD", hd_verify_task); tab = .Home}
			if hd_busy {
				sync.mutex_lock(&task.mutex)
				msg := fmt.tprintf("%s: %s", task.name == "Verify HD" ? "Checking" : "Importing", task.status)
				sync.mutex_unlock(&task.mutex)
				note_text(g, msg, note, ACCENT)
			} else {
				st, col := hd_status()
				note_text(g, st, note, col)
			}
		}
		// (the Mega Patch's ZIP: only its Console Content Patch -- the console versions' DLC -- is taken; megapatch.odin)
		section(g, oi, &row, &first, "Console DLC")
		{
			ready := mp_ready()
			importing := running && sync.atomic_load(&mp_running)
			ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Mega Patch (DLC):")
			if button(g, ctrl, ready ? "Import ZIP Again…" : "Import ZIP…", active) {browse_for_megapatch(w)}
			msg := "Import ZIP… takes the console versions' DLC (costumes and weapons) from the Final Fantasy XIII-2 Mega Patch's ZIP -- nothing else of it"
			failed := !importing ? mp_import_failed() : ""
			if importing {
				sync.mutex_lock(&task.mutex)
				msg = fmt.tprintf("Importing: %s", task.status)
				sync.mutex_unlock(&task.mutex)
			} else if failed != "" { // (why the last import failed: all of it in the tooltip, on Home in the log)
				msg = fmt.tprintf("%s %s", tr("Import failed:"), failed)
				tooltip_zone(g, "mp_failed", note, failed)
			} else if ready {msg = fmt.tprintf("Imported from %s; the game's own files are unchanged", mp_info("zip"))}
			note_text(g, msg, note, importing ? ACCENT : failed != "" ? WARN : DIM)
			ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Console DLC:")
			if on, ch := toggle(g, ctrl, ready && settings.megapatch, active && ready); ch && ready {settings.megapatch = on; changed = true}
			if ready && settings.megapatch && mp_error != "" { // (mp_cfg_line could not apply it: the reason, from its log)
				note_text(g, fmt.tprintf("%s %s", tr("Not applied:"), mp_error), note, WARN)
			} else {note_text(g, !ready ? "Import the Mega Patch first" : settings.megapatch ? "The console versions' DLC costumes and weapons are in the game" : "The PC version's content only", note, DIM)}
		}
		section(g, oi, &row, &first, "Serah Sculpting")
		{ // (the Serah Sculpting mod: Serah's default outfit and beachwear reshaped by its models tool -- serah.odin)
			ready := serah_ready()
			ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Serah Sculpting Files:")
			if button(g, ctrl, ready ? "Import ZIP Again…" : "Import ZIP…", active) {browse_for_hd_zip(w)}
			note_text(g, ready ? "Imported. Pick the shapes below, then Apply Sculpting; the game's own files are unchanged" : "Import ZIP… takes the Serah Sculpting mod's files (its ZIP as downloaded)", note, DIM)
			if ready {
				applied := serah_any_applied()
				ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Serah Sculpting:")
				if on, ch := toggle(g, ctrl, settings.serah_on, active && applied); ch {settings.serah_on = on; changed = true}
				if settings.serah_on && mp_error != "" {
					note_text(g, fmt.tprintf("%s %s", tr("Not applied:"), mp_error), note, WARN)
				} else {note_text(g, !applied ? "Apply Sculpting below first" : settings.serah_on ? "The game uses Serah's sculpted models" : "The game's models", note, DIM)}
				ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Outfit:")
				on_: [len(SERAH_OUTFITS)]string
				for o, k in SERAH_OUTFITS {on_[k] = o.name}
				if n, ch := dropdown(g, "serah_outfit", ctrl, on_[:], serah_outfit, active = active); ch {serah_outfit = n}
				sw := serah_want(settings, serah_outfit)
				note_text(g, sw == "" ? "Not sculpted: this outfit keeps the game's model" : serah_applied(serah_outfit) == sw ? "Its sculpted model matches these choices" : "Changed: Apply Sculpting below makes its model", note, DIM)
				ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Sculpt This Outfit:")
				if on, ch := toggle(g, ctrl, settings.serah_use[serah_outfit], active); ch {settings.serah_use[serah_outfit] = on; changed = true}
				note_text(g, settings.serah_use[serah_outfit] ? "Apply Sculpting makes this outfit's model with the shapes below" : "Off: the game's model", note, DIM)
				if settings.serah_use[serah_outfit] {
					for o, p in SERAH_OUTFITS[serah_outfit].opts {
						ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, fmt.tprintf("%s:", tr(o.name)))
						vals := make([]string, len(o.vals), context.temp_allocator)
						for v, k in o.vals {vals[k] = tr(v)}
						if n, ch := dropdown(g, fmt.tprintf("serah_%d_%d", serah_outfit, p), ctrl, vals, serah_value(settings, serah_outfit, p) - 1, active = active); ch {settings.serah[serah_outfit][p] = u8(n + 1); changed = true}
					}
				}
				ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "")
				stale := serah_stale(settings)
				if button(g, ctrl, "Apply Sculpting", active && stale) {serah_apply_start()}
				note_text(g, stale ? "Changed: Apply runs the mod's models tool for the chosen outfits (a minute or two)" : "Applied: the models match these shapes", note, stale ? TEXT : DIM)
			}
		}
		section(g, oi, &row, &first, "Randomizer")
		{ // (the game's tables shuffled from a seed at each write of the .cfg, never the install -- rando.odin)
			ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Randomizer:")
			if on, ch := toggle(g, ctrl, settings.rando_on, active); ch {
				settings.rando_on = on
				if on && settings.rando_seed == 0 {settings.rando_seed = rando_new_seed()}
				if on && settings.rando_feat == {} {rando_apply_preset(2)} // (the first time: Standard)
				changed = true
			}
			note_text(g, settings.rando_on ? "Start a New Game with it on: the changes apply the next time the game starts" : "Shuffles the Crystarium, monsters, enemies, treasures, shops, equipment and music from a seed; off: the game as it ships", note, DIM)
			if settings.rando_on {
				ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Seed:")
				gap := px(g, 6)
				seed := fmt.tprintf("%08X", settings.rando_seed)
				lw := text_w(g.font, seed) + px(g, 16)
				bw := (ctrl.w - lw - 3 * gap) / 3
				label(g, g.font, seed, {ctrl.x, ctrl.y, lw, ctrl.h}, TEXT, raw = true)
				bx := ctrl.x + lw + gap
				if button(g, {bx, ctrl.y, bw, ctrl.h}, "New", active) {settings.rando_seed = rando_new_seed(); changed = true}
				if button(g, {bx + bw + gap, ctrl.y, bw, ctrl.h}, "Copy", active) {_ = platform.set_clipboard_text(w, seed)}
				if button(g, {bx + 2 * (bw + gap), ctrl.y, bw, ctrl.h}, "Paste", active) {
					if t, ok := platform.clipboard_text(w, context.temp_allocator); ok {
						if sd, sok := rando_seed_parse(t); sok {settings.rando_seed = sd; changed = true}
					}
				}
				note_text(g, "The same seed and options always make the same game (share both)", note, DIM)
				ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Preset:")
				pn := RANDO_PRESET_NAMES
				if n, ch := dropdown(g, "rando_preset", ctrl, pn[:], rando_preset(settings), active = active); ch && n > 0 {rando_apply_preset(n); changed = true}
				note_text(g, "Light: small changes; Standard: most things; Chaos: everything at its widest; Custom: your own choice below", note, DIM)
				// each feature: its switch, and beside it (on) its choice -- the switch alone where there is none
				for f, i in RANDO_FEATS {
					ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, f.name)
					on := settings.rando_feat[i]
					tw := len(f.modes) > 0 ? px(g, 64) : ctrl.w
					if v, ch := toggle(g, {ctrl.x, ctrl.y, tw, ctrl.h}, on, active); ch {settings.rando_feat[i] = v; changed = true}
					if len(f.modes) > 0 {
						gap := px(g, 8)
						sel := rando_mode_of(settings, i)
						if n, ch := dropdown(g, RANDO_DD_IDS[i], {ctrl.x + tw + gap, ctrl.y, ctrl.w - tw - gap, ctrl.h}, f.modes, sel, active = active && on); ch {settings.rando_mode[i] = u8(n); changed = true}
					}
					note_text(g, f.tip, note, DIM)
				}
				ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Spoiler Log:")
				if button(g, ctrl, "Open Folder", active) {_ = make_dirs(mp_out_dir()); open_url(mp_out_dir())}
				note_text(g, "randomizer_spoiler.txt: the seed, the features on, and what moved where (made when the game's settings are written)", note, DIM)
			}
		}
		// (XIII-2 movies: its own Bink 2 videos, the same movie shader as FF13's -- corrected by default: hle_d3d9.c movie_shader_colors)
		section(g, oi, &row, &first, "Cutscenes")
		{ // (the movies' YUV -> RGB: hle_d3d9.c movie_shader_colors -- the retail port reads FF13's full-range Bink videos as limited range)
			ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Cutscene Colors:")
			colors := [2]string{"Corrected", "Original"}
			if n, ch := dropdown(g, "movie_colors", ctrl, colors[:], settings.movie_colors_orig ? 1 : 0, active = active); ch {settings.movie_colors_orig = n == 1; changed = true}
			note_text(g, settings.movie_colors_orig ? "As the PC release shows them: dark scenes crushed to black, bright ones blown out" : "The cutscenes' full color range, as encoded: detail kept in dark and bright scenes", note, DIM)
			// the picture: percent, 100 = as is (XRC_MOVIE_BRIGHTNESS / _CONTRAST / _SATURATION, read when the game starts); saved when
			// the slider is let go
			Adj :: struct {name, id, tip: string, v: ^int, lo, hi: int}
			adjs := [3]Adj{
				{"Brightness:", "movie_brightness", "Cutscene brightness (a gain: black stays black)", &settings.movie_brightness, 50, 150},
				{"Contrast:", "movie_contrast", "Cutscene contrast, about mid-gray", &settings.movie_contrast, 50, 150},
				{"Saturation:", "movie_saturation", "Cutscene color strength (0%: black and white)", &settings.movie_saturation, 0, 200},
			}
			for a in adjs {
				c2, n2 := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, a.name)
				v, _, done := slider(g, a.id, c2, a.v^, a.lo, a.hi, active)
				a.v^ = v
				if done {changed = true}
				label(g, g.font, fmt.tprintf("%d%%", v), {n2.x, n2.y, px(g, 56), n2.h}, TEXT)
				bx := n2.x + px(g, 60)
				if v != 100 {
					if button(g, {bx, n2.y + (n2.h - px(g, 28)) / 2, px(g, 80), px(g, 28)}, "Reset", active) {a.v^ = 100; changed = true}
					bx += px(g, 92)
				}
				note_text(g, a.tip, {bx, n2.y, n2.x + n2.w - bx, n2.h}, DIM)
			}
		}
		{ // (the PS3 version's cutscene sound in the converted MP4s, from the Better Quality audio mod's track files -- cutaudio.odin)
			ready := ca_ready()
			ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Cutscene Audio:")
			{
				labels := ready ? []string{"Import ZIP Again…", "Restore", "Get"} : []string{"Import ZIP…", "Get"}
				bs := button_strip(g, ctrl, &note, labels)
				if button(g, bs[0], labels[0], active) {browse_for_hd_zip(w)}
				if ready && button(g, bs[1], "Restore", active) {task_start("Cutscene Audio", cutaudio_restore_task)}
				if button(g, bs[len(labels) - 1], "Get") {ca_open_page()}
			}
			note_text(g, ready ? "The PS3 version's sound in the converted cutscenes (Restore: the PC sound back)" : "The PS3 sound for 28 cutscenes (needs Cutscene Files: MP4). Get: the audio mod's page; Import ZIP…: its sound tracks", note, DIM)
		}
		section(g, oi, &row, &first, "Button Icons")
		{ // (XIII-2's Console Button Prompts mod, a .7z: its button and Cinematic Action textures cut from it -- buttons.odin bb_import_7z;
			// the runtime picks by the controllers plugged in, and sets the game's own button explanations to match -- hle_d3d9.c bbi_*)
			ready := bb_ready()
			ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Better Button Icons:")
			{
				bs := button_strip(g, ctrl, &note, []string{ready ? "Import 7z Again…" : "Import 7z…", "Get"})
				if button(g, bs[0], ready ? "Import 7z Again…" : "Import 7z…", active) {browse_for_hd_zip(w)}
				if button(g, bs[1], "Get") {bb_open_page()}
			}
			note_text(g, ready ? "Imported: PlayStation and Xbox 360 icons" : "Get opens the mod's page (PCGamingWiki: Console Button Prompts v2.1); Import 7z… takes its button icons", note, DIM)
			ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Button Icons:")
			if on, ch := toggle(g, ctrl, ready && settings.button_icons, active && ready); ch && ready {settings.button_icons = on; changed = true}
			note_text(g, !ready ? "Import the mod first" : settings.button_icons ? "No controller: keyboard keys; a PlayStation controller: its buttons; any other: Xbox 360 buttons" : "The game's own prompts (as its settings say)", note, DIM)
			ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Force Console Buttons:")
			names := FORCE_BUTTON_NAMES
			fsel := clamp(settings.force_buttons, 0, len(names) - 1)
			if n, ch := dropdown(g, "force_buttons", ctrl, names[:], fsel, active = active); ch {settings.force_buttons = n; changed = true; fsel = n}
			fnote := "By the controllers plugged in"
			switch fsel {
			case 1: fnote = "Always the keyboard's keys"
			case 2: fnote = "Always the game's own controller buttons"
			case 3, 4: fnote = ready ? "Always these, whatever is plugged in" : "Import the mod above for these icons (else the game's own)"
			}
			note_text(g, fnote, note, DIM)
		}
	} else {
	names := LANGUAGES
	section(g, oi, &row, &first, "Language")
	{
		ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Voice:")
		if n, ch := dropdown(g, "voice", ctrl, names[:], settings.voice_jp ? 1 : 0, active = active); ch {settings.voice_jp = n == 1; changed = true}
		note_text(g, "The spoken language, cutscenes included", note, DIM)
	}
	{
		ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Subtitles & UI:")
		subs := SUBTITLE_NAMES
		sel := settings.subs if settings.subs < subtitle_count() else 0 // (Korean / Chinese chosen with the Asian edition, now another: English)
		if n, ch := dropdown(g, "subtitles", ctrl, subs[:subtitle_count()], sel, active = active); ch {settings.subs = n; changed = true}
		note_text(g, "The language of subtitles, menus and all other text", note, DIM)
	}
	section(g, oi, &row, &first, "Cutscenes")
	{ // (the movies' YUV -> RGB: hle_d3d9.c movie_shader_colors -- the retail port reads FF13's full-range Bink videos as limited range)
		ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Cutscene Colors:")
		colors := [2]string{"Corrected", "Original"}
		if n, ch := dropdown(g, "movie_colors", ctrl, colors[:], settings.movie_colors_orig ? 1 : 0, active = active); ch {settings.movie_colors_orig = n == 1; changed = true}
		note_text(g, settings.movie_colors_orig ? "As the PC release shows them: dark scenes crushed to black, bright ones blown out" : "The cutscenes' full color range, as encoded: detail kept in dark and bright scenes", note, DIM)
		// the picture: percent, 100 = as is (XRC_MOVIE_BRIGHTNESS / _CONTRAST / _SATURATION, read when the game starts); saved when
		// the slider is let go
		Adj :: struct {name, id, tip: string, v: ^int, lo, hi: int}
		adjs := [3]Adj{
			{"Brightness:", "movie_brightness", "Cutscene brightness (a gain: black stays black)", &settings.movie_brightness, 50, 150},
			{"Contrast:", "movie_contrast", "Cutscene contrast, about mid-gray", &settings.movie_contrast, 50, 150},
			{"Saturation:", "movie_saturation", "Cutscene color strength (0%: black and white)", &settings.movie_saturation, 0, 200},
		}
		for a in adjs {
			c2, n2 := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, a.name)
			v, _, done := slider(g, a.id, c2, a.v^, a.lo, a.hi, active)
			a.v^ = v
			if done {changed = true}
			label(g, g.font, fmt.tprintf("%d%%", v), {n2.x, n2.y, px(g, 56), n2.h}, TEXT)
			bx := n2.x + px(g, 60)
			if v != 100 {
				if button(g, {bx, n2.y + (n2.h - px(g, 28)) / 2, px(g, 80), px(g, 28)}, "Reset", active) {a.v^ = 100; changed = true}
				bx += px(g, 92)
			}
			note_text(g, a.tip, {bx, n2.y, n2.x + n2.w - bx, n2.h}, DIM)
		}
	}
	section(g, oi, &row, &first, "Save Folders")
	{ // (each: its own .dat files, not its subfolders' -- taken in when newer than the game's, as Steam's cloud copies are)
		remove := -1
		for d, k in settings.save_dirs {
			y := oi.y + row
			if !first {separator(g, {oi.x, y, oi.w, 1})}
			first = false
			n := count_dat(d)
			// (widths from the translated texts: Remove and the note as wide as they want, the folder the rest)
			bw := max(px(g, 100), text_w(g.font, tr("Remove")) + px(g, 22))
			nt := !dir_exists(d) ? tr("Not found") : n == 1 ? tr("1 .dat file") : trf("%d .dat files", n)
			nw := clamp(text_w(g.small, nt) + px(g, 10), px(g, 120), max(px(g, 120), oi.w / 3))
			label(g, g.font, d, {oi.x, y, oi.w - bw - nw - px(g, 20), row_h}, TEXT)
			note_text(g, nt, {oi.x + oi.w - bw - nw - px(g, 10), y, nw, row_h}, !dir_exists(d) ? BAD : DIM)
			if button(g, {oi.x + oi.w - bw, y + (row_h - px(g, 32)) / 2, bw, px(g, 32)}, "Remove", active) {remove = k}
			row += row_h
		}
		if remove >= 0 {delete(settings.save_dirs[remove]); ordered_remove(&settings.save_dirs, remove); changed = true}
		ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, len(settings.save_dirs) == 0 ? "No folders added" : "")
		if button(g, {ctrl.x, ctrl.y, px(g, 160), ctrl.h}, "Add Folder…", active) {browse_for_saves(w)}
		note_text(g, "Folders with save files (.dat) for the game to take in too; the newest copy of each save wins", note, DIM)
	}
	section(g, oi, &row, &first, "HD Textures")
	{ // (the FF XIII HD Project's ZIP and the HD Fonts and GUI mod's archive, imported into alba_data_hd/ beside the game's alba_data; one switch for both -- hd.odin)
		ready := hd_ready()
		proj := hd_project_ready()
		gui := hd_gui_ready()
		importing := running && task.name == "HD Textures"
		ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "FF XIII HD Project:")
		{
			bs := button_strip(g, ctrl, &note, []string{proj ? "Import ZIP Again…" : "Import ZIP…", "Get"})
			if button(g, bs[0], proj ? "Import ZIP Again…" : "Import ZIP…", active) {browse_for_hd_zip(w)}
			if button(g, bs[1], "Get") {hd_open_page()}
		}
		msg := "Get downloads the mod's ZIP (Nexus Mods); Import ZIP… puts its textures beside the game's (about 25 GB free needed while it runs)"
		if importing {
			sync.mutex_lock(&task.mutex)
			msg = fmt.tprintf("Importing: %s", task.status)
			sync.mutex_unlock(&task.mutex)
		} else if proj {
			msg = fmt.tprintf("Imported from %s (%s voices); the game's own files are unchanged", hd_info("zip"), hd_info("region") == "c" ? "Japanese" : "English")
		}
		note_text(g, msg, note, importing ? ACCENT : DIM)

		// the HD Fonts and GUI mod (its .rar, or a .zip of it: the same picker -- the import tells the mods apart)
		ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "HD Fonts & GUI:")
		{
			bs := button_strip(g, ctrl, &note, []string{gui ? "Import Archive Again…" : "Import Archive…", "Get"})
			if button(g, bs[0], gui ? "Import Archive Again…" : "Import Archive…", active) {browse_for_hd_zip(w)}
			if button(g, bs[1], "Get") {hd_gui_open_page()}
		}
		gmsg := "Get downloads the mod (Nexus Mods: the standalone version); Import Archive… unpacks its textures (about 3.5 GB) beside the game's"
		if gui {gmsg = fmt.tprintf("Imported from %s (%s files): sharper fonts, menus and maps", hd_info("archive", gui = true), hd_info("files", gui = true))}
		note_text(g, gmsg, note, DIM)

		ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "HD Textures:")
		if on, ch := toggle(g, ctrl, ready && (settings.hd_on || hd_discarded()), active && ready && !hd_discarded()); ch && ready && !hd_discarded() {settings.hd_on = on; changed = true}
		hint := "Import an HD mod first"
		if ready {
			packs := proj && gui ? "the HD Project's and the HD Fonts & GUI textures" : proj ? "the HD Project's textures" : "the HD Fonts & GUI textures"
			hint = settings.hd_on ? fmt.tprintf("The game uses %s", packs) : "The game's own textures"
			if hd_discarded() {hint = "The game's original archives were discarded: the HD textures are always used"}
			if proj && settings.hd_on && !strings.contains(hd_info("region"), voice_region()) {hint = fmt.tprintf("Imported for %s voices: with these voices the game's own textures are used (Import again)", hd_info("region") == "c" ? "Japanese" : "English")}
		}
		note_text(g, hint, note, DIM)

		ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Old Assets:")
		can_discard := active && proj && !hd_discarded()
		if button(g, ctrl, "Discard Old Assets", can_discard) {confirm_hd_discard = true}
		dnote := "After an import: deletes the mod's ZIP and the game's archives the HD copies replace"
		if hd_discarded() {dnote = "Discarded (Steam's Verify integrity of game files restores them)"} else if proj {
			_, total := hd_old_assets()
			dnote = fmt.tprintf("Frees about %.1f GB (the mod's ZIP and the game's replaced archives)", f64(total) / 1e9)
		}
		note_text(g, dnote, note, DIM)
	}
	section(g, oi, &row, &first, "Button Icons")
	{ // (the Console Button Prompts mod: its two button textures cut from its ZIP -- buttons.odin; the runtime picks by the controllers plugged in)
		ready := bb_ready()
		ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Better Button Icons:")
		{
			bs := button_strip(g, ctrl, &note, []string{ready ? "Import ZIP Again…" : "Import ZIP…", "Get"})
			if button(g, bs[0], ready ? "Import ZIP Again…" : "Import ZIP…", active) {browse_for_hd_zip(w)}
			if button(g, bs[1], "Get") {bb_open_page()}
		}
		note_text(g, ready ? "Imported: PlayStation and Xbox 360 icons" : "Get downloads the mod's ZIP (Nexus Mods: Console Button Prompts); Import ZIP… takes its button icons", note, DIM)
		ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Button Icons:")
		if on, ch := toggle(g, ctrl, ready && settings.button_icons, active && ready); ch && ready {settings.button_icons = on; changed = true}
		note_text(g, !ready ? "Import the mod first" : settings.button_icons ? "No controller: keyboard keys; a PlayStation controller: its buttons; any other: Xbox 360 buttons" : "The game's own prompts (as its settings say)", note, DIM)
		ctrl, note = next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Force Console Buttons:")
		names := FORCE_BUTTON_NAMES
		fsel := clamp(settings.force_buttons, 0, len(names) - 1)
		if n, ch := dropdown(g, "force_buttons", ctrl, names[:], fsel, active = active); ch {settings.force_buttons = n; changed = true}
		fnote := "By the controllers plugged in"
		switch fsel {
		case 1: fnote = "Always the keyboard's keys"
		case 2: fnote = "Always the game's own controller buttons"
		case 3, 4: fnote = ready ? "Always these, whatever is plugged in" : "Import the mod above for these icons (else the game's own)"
		}
		note_text(g, fnote, note, DIM)
	}
	} // (when ALBA)
	section(g, oi, &row, &first, "Boosters")
	{ // (for a quicker or easier playthrough: XRC_BOOST=1 in the .cfg; in the game F1-F4 turn each booster on and off -- ovr_game.c)
		ctrl, note := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, "Boosters:")
		if on, ch := toggle(g, ctrl, settings.boost, active); ch {settings.boost = on; changed = true}
		note_text(g, settings.boost ? "In the game these keys (Input Map > Booster Hotkeys) turn each one on and off (all start off; the state shows at the top left):" : "Off: the hotkeys (Input Map > Booster Hotkeys) do what the game makes them do", note, DIM)
		if settings.boost {
			for k, i in boost_keys {
				kc, kn := next_row(g, oi, &row, &first, row_h, label_w, ctrl_w, boost_row_hot(i) >= 0 ? boost_row_key(boost_row_hot(i)) : k[0]) // (the Input Map's hotkey)
				label(g, g.font, k[1], {kc.x, kc.y, kc.w + kn.w + px(g, 16), kc.h}, TEXT)
			}
		}
	}
	feat_h = row
	feat_label_need = label_seen
	if changed {
		save_settings()
		gdir := game_out_dir()
		if file_exists(pjoin({gdir, GAME_NAME + ".cfg"}, context.temp_allocator)) {_ = write_cfg(gdir)}
	}
}

// Save Folders: one more (Add Folder…), each once
add_save_dir :: proc(p: string) {
	for d in settings.save_dirs {if d == p {return}}
	append(&settings.save_dirs, strings.clone(p))
	save_settings()
	gdir := game_out_dir()
	if file_exists(pjoin({gdir, GAME_NAME + ".cfg"}, context.temp_allocator)) {_ = write_cfg(gdir)}
}
// the .dat files in a folder (its own, not its subfolders': what the game looks at)
count_dat :: proc(dir: string) -> int {
	n := 0
	if list, err := os.read_all_directory_by_path(dir, context.temp_allocator); err == nil {
		for e in list {if e.type != .Directory && strings.has_suffix(strings.to_lower(e.name, context.temp_allocator), ".dat") {n += 1}}
	}
	return n
}

feat_label_need: int // (the widest row label drawn last frame: the label column)
label_seen: int // (Features & Mods / Cross-Compile: the widest label this frame)

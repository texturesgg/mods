--!strict
-- Asset Hot-Reload (presentation-only Luau mod for tgg-melee).
-- Watches <tgg_data_dir>/mod-data/tgg.asset-hotreload/trigger.txt, calls
-- tgg.files.hotload() offline, and swaps active fighter costumes in-place
-- (or reloads the preview match for stages) using the shared tgg-melee UI system.

local tgg = require("@tgg")
local ui = require("./ui")

-- SDL scancode F5 = F1 (58) + 4
local KEY_F5 = tgg.key.F1 + 4
local POLL_EVERY = 12 -- displayed frames (~5 Hz at 60fps)

local ACTION_COUNT = 4
local ACTION_LABELS = {
	"Launch Preview",
	"Choose Fighter & Stage",
	"Reload Latest Push",
	"Clear Overrides",
}

local FOOTER_HINTS: { ui.Hint } = {
	{ btn = "A", label = "Select" },
	{ btn = "X", label = "Choose" },
	{ btn = "Y", label = "Reload" },
	{ btn = "Z", label = "Clear" },
	{ btn = "B", label = "Back" },
}

local frame_counter = 0
local last_seq = ""
local last_disc_path = ""
local reload_count = 0
local cursor = 1

local active_overrides: { [string]: { looks_only: boolean, note: string } } = {}
local override_order: { string } = {}
local custom_match: tgg.Match? = nil
local active_match: tgg.Match? = nil
local in_preview_match = false
local pending_relaunch = false
local on_preview_screen = false

local toast_title = ""
local toast_detail = ""
local toast_tone = "good" -- "good" | "warn" | "bad" | "info"
local toast_frames = 0

local cached_icon_key = ""
local cached_icon: tgg.Image? = nil
local cached_stage_key = ""
local cached_stage_img: tgg.Image? = nil

local function get_cached_icon(char_id: string, costume: number): tgg.Image?
	local key = `{char_id}:{costume}`
	if key ~= cached_icon_key then
		cached_icon_key = key
		cached_icon = tgg.image.stock_icon(char_id, costume)
	end
	return cached_icon
end

local function get_cached_stage(stage_id: string): tgg.Image?
	if stage_id ~= cached_stage_key then
		cached_stage_key = stage_id
		cached_stage_img = tgg.image.stage(stage_id)
	end
	return cached_stage_img
end

local function show_toast(title: string, detail: string, tone: string)
	toast_title = title
	toast_detail = detail
	toast_tone = tone
	toast_frames = 210 -- 3.5 seconds at 60fps
end

local function trim(s: string): string
	return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

local function split_lines(text: string): { string }
	local out: { string } = {}
	for line in string.gmatch(text .. "\n", "([^\r\n]*)\r?\n") do
		table.insert(out, trim(line))
	end
	return out
end

local function pretty_id(id: string?): string
	if id == nil or id == "" then
		return "Fox"
	end
	local slash = string.find(id, "/")
	local raw = if slash ~= nil then string.sub(id, slash + 1) else id
	local spaced = string.gsub(raw, "-", " ")
	local titled = string.gsub(spaced, "%S+", function(word: string): string
		return string.upper(string.sub(word, 1, 1)) .. string.sub(word, 2)
	end)
	return titled
end

local function infer_preview_match(disc_path: string): tgg.Match
	local m = tgg.match.new()
	-- Time match with no time limit allows 1 solo human fighter without instant GAME!
	m.stocks = 0
	m.time = 0
	m.items = -1
	m.pause = true
	m.stage = "melee/battlefield"

	local char_id = "melee/fox"
	local costume = 0

	if disc_path ~= "" then
		local kind, id, slot = tgg.content.resolve_file(disc_path)
		if kind == "stage" and id ~= nil then
			m.stage = id
		elseif kind == "costume" and id ~= nil then
			char_id = id
			costume = slot or 0
		end
	end

	m.players = {
		{
			kind = tgg.player.HUMAN,
			character = char_id,
			costume = costume,
			team = 0,
			cpu_level = 1,
		},
	}
	return m
end

local function ensure_match(): tgg.Match
	if custom_match ~= nil then
		return custom_match
	end
	if last_disc_path ~= "" then
		return infer_preview_match(last_disc_path)
	end
	return infer_preview_match("PlFxNr.dat")
end

local function launch_preview_match(m: tgg.Match)
	active_match = m
	tgg.control.pause(false)
	local ok, why = tgg.match.play(m)
	if ok then
		in_preview_match = true
	else
		in_preview_match = false
		show_toast("Can't start preview match", why or "unknown error", "bad")
		tgg.log(`asset-hotreload: match.play failed: {why or "unknown"}`)
	end
end

local function record_override(disc_path: string, looks_only: boolean, note: string)
	if active_overrides[disc_path] == nil then
		table.insert(override_order, 1, disc_path)
	else
		-- Move most recently updated override to top
		for i, k in override_order do
			if k == disc_path then
				table.remove(override_order, i)
				table.insert(override_order, 1, disc_path)
				break
			end
		end
	end
	active_overrides[disc_path] = { looks_only = looks_only, note = note }
end

local function clear_all_overrides()
	local had_any = #override_order > 0
	tgg.files.hotload_clear(nil)
	active_overrides = {}
	override_order = {}
	last_seq = ""
	-- Also scrub staged inbox files so stale pushes don't re-apply on next launch
	for _, name in tgg.data.list() do
		if name == "trigger.txt" or string.sub(name, 1, 7) == "staged_" then
			if tgg.data.remove(name) then
				had_any = true
			end
		end
	end
	if not had_any then
		show_toast("No active overrides", "Already using vanilla assets", "info")
		return
	end
	if not tgg.in_match() then
		tgg.sound.menu(tgg.sound.BACK)
	end
	show_toast("Cleared overrides", "Restored vanilla assets", "info")
end

local function apply_hotload(disc_path: string, staged_file: string, allow_relaunch: boolean)
	last_disc_path = disc_path

	if tgg.session.players() > 1 then
		show_toast("Hot-reload paused online", "Offline preview only", "warn")
		return
	end

	local ok, looks_only, info, swapped_live = tgg.files.hotload(disc_path, staged_file)
	if not ok then
		local err = info or "conversion failed"
		show_toast(`Hot-reload failed: {disc_path}`, err, "bad")
		tgg.log(`asset-hotreload: FAILED {disc_path} <- {staged_file}: {err}`)
		if not tgg.in_match() then
			tgg.sound.menu(tgg.sound.ERROR)
		end
		return
	end

	reload_count += 1
	local note = if looks_only then "looks only" else (info or "gameplay change")
	record_override(disc_path, looks_only, note)

	local verb = if swapped_live then "Swapped live" else "Loaded"
	if looks_only then
		show_toast(`{verb}: {disc_path}`, `Push #{reload_count} - Cosmetic safe`, "good")
	else
		show_toast(`{verb}: {disc_path}`, `Gameplay: {note}`, "warn")
	end
	tgg.log(`asset-hotreload: OK #{reload_count} {disc_path} <- {staged_file} ({note}, live={swapped_live})`)

	if not tgg.in_match() then
		tgg.sound.menu(tgg.sound.ACCEPT)
	elseif swapped_live then
		-- Fighter model was swapped in-place: keep camera, pose, and pause untouched!
		return
	elseif allow_relaunch and in_preview_match then
		-- Stages or skeleton changes still reload cleanly by bouncing the match.
		pending_relaunch = true
		tgg.control.pause(false)
		tgg.match.finish()
	end
end

local function poll_trigger(force: boolean)
	local raw = tgg.data.read("trigger.txt")
	if raw == nil or raw == "" then
		if force then
			show_toast("No asset pushed yet", "Click 'Push to tgg-melee' in Blender", "info")
		end
		return
	end
	local lines = split_lines(raw)
	local seq = lines[1] or ""
	local disc_path = lines[2] or ""
	local staged_file = lines[3] or ""
	local auto_flag = lines[4] or "1"

	if seq == "" or disc_path == "" or staged_file == "" then
		return
	end
	if not force and seq == last_seq then
		return
	end
	last_seq = seq
	apply_hotload(disc_path, staged_file, auto_flag ~= "0")
end

local function choose_match()
	tgg.sound.menu(tgg.sound.ACCEPT)
	tgg.match.choose(nil, function(chosen)
		if chosen ~= nil then
			chosen.stocks = 0
			chosen.time = 0
			chosen.items = -1
			chosen.pause = true
			custom_match = chosen
			launch_preview_match(chosen)
		end
	end)
end

local function run_action(idx: number)
	if idx == 1 then
		tgg.sound.menu(tgg.sound.ACCEPT)
		launch_preview_match(ensure_match())
	elseif idx == 2 then
		choose_match()
	elseif idx == 3 then
		poll_trigger(true)
	elseif idx == 4 then
		clear_all_overrides()
	end
end

-- Optional automated startup hook for headless/CLI smoke runs:
-- boot_preview.txt lines: disc_path, staged_file, character, costume, stage
tgg.on.init(function()
	local boot = tgg.data.read("boot_preview.txt")
	if boot == nil or boot == "" then
		return
	end
	local lines = split_lines(boot)
	local disc_path = lines[1] or ""
	local staged_file = lines[2] or ""
	if disc_path ~= "" and staged_file ~= "" then
		apply_hotload(disc_path, staged_file, false)
	end
	local m = ensure_match()
	if lines[3] ~= nil and lines[3] ~= "" then
		m.players[1].character = lines[3]
	end
	if lines[4] ~= nil and lines[4] ~= "" then
		local c = tonumber(lines[4])
		if c ~= nil then
			m.players[1].costume = math.floor(c)
		end
	end
	if lines[5] ~= nil and lines[5] ~= "" then
		m.stage = lines[5]
	end
	local ok, why = tgg.control.boot_match(m)
	tgg.log(`asset-hotreload: boot_match ok={ok} why={why or "none"}`)
end)

local preview_screen = tgg.screen.add("preview", {
	title = "Asset Hot-Reload",
	enter = function(from_match: boolean)
		on_preview_screen = true
		in_preview_match = false
		if from_match and pending_relaunch then
			pending_relaunch = false
			local m = active_match or ensure_match()
			launch_preview_match(m)
			return
		end
		pending_relaunch = false
		poll_trigger(false)
	end,
	leave = function()
		on_preview_screen = false
	end,
	frame = function()
		local pressed = tgg.input.menu()
		if bit32.btest(pressed, tgg.menu.UP) then
			cursor = if cursor > 1 then cursor - 1 else ACTION_COUNT
			tgg.sound.menu(tgg.sound.MOVE)
		elseif bit32.btest(pressed, tgg.menu.DOWN) then
			cursor = if cursor < ACTION_COUNT then cursor + 1 else 1
			tgg.sound.menu(tgg.sound.MOVE)
		elseif bit32.btest(pressed, tgg.menu.ACCEPT) or bit32.btest(pressed, tgg.menu.START) then
			run_action(cursor)
		elseif bit32.btest(pressed, tgg.menu.X) then
			choose_match()
		elseif bit32.btest(pressed, tgg.menu.Y) then
			poll_trigger(true)
		elseif bit32.btest(pressed, tgg.menu.Z) or tgg.input.key_pressed(tgg.key.DELETE) then
			clear_all_overrides()
		elseif bit32.btest(pressed, tgg.menu.BACK) then
			tgg.sound.menu(tgg.sound.BACK)
			tgg.screen.close()
		end
	end,
	draw = function()
		local count = #override_order
		local sub = if count == 0
			then "Waiting for Blender"
			elseif count == 1 then "1 active override"
			else `{count} active overrides`
		ui.header("Asset Preview", sub)

		-- Two-column card layout matching Mods page & Replay Browser (y = 74..426)
		local left_x, left_w = 36, 284
		local right_x, right_w = 334, 270
		local top_y = 74

		-- Left top: Target Preview Card (with stock icon & stage thumbnail)
		local target_h = 126
		ui.panel(left_x, top_y, left_w, target_h)
		tgg.draw.text(left_x + 16, top_y + 12, 13, ui.TEXT_MUTED, tgg.align.LEFT, "PREVIEW SETUP")
		tgg.draw.rect(left_x + 14, top_y + 32, left_w - 28, 1, ui.DIVIDER)

		local m = ensure_match()
		local p1 = m.players[1]
		local char_id = if p1 ~= nil and p1.character ~= nil then p1.character else "melee/fox"
		local costume = if p1 ~= nil then p1.costume else 0
		local stage_id = m.stage or "melee/battlefield"
		local stage_label = tgg.content.stage_name(stage_id) or pretty_id(stage_id)

		-- Fighter line
		local f_y = top_y + 44
		local icon = get_cached_icon(char_id, costume)
		if icon ~= nil then
			tgg.draw.image(icon, left_x + 16, f_y, 24, 24, nil)
		end
		local f_text = `{pretty_id(char_id)}  (Slot {costume})`
		tgg.draw.text(left_x + 48, f_y + 3, 18, ui.TEXT_PRIMARY, tgg.align.LEFT, tgg.draw.text_fit(18, left_w - 64, f_text))

		-- Stage line
		local s_y = top_y + 82
		local stage_img = get_cached_stage(stage_id)
		if stage_img ~= nil then
			tgg.draw.image(stage_img, left_x + 16, s_y, 32, 28, nil)
		end
		tgg.draw.text(left_x + 56, s_y + 5, 17, ui.TEXT_MUTED, tgg.align.LEFT, tgg.draw.text_fit(17, left_w - 72, stage_label))

		-- Left bottom: Focusable Action List (gold row focus)
		local list_y = top_y + target_h + 14
		local list_h = 426 - list_y
		ui.panel(left_x, list_y, left_w, list_h)
		for i = 1, ACTION_COUNT do
			local ry = list_y + 12 + (i - 1) * 48
			local focused = (cursor == i)
			ui.row(left_x + 12, ry, left_w - 24, 40, focused)
			local label_col = if focused
				then ui.TEXT_INK
				elseif i == 4 and count == 0 then ui.TEXT_MUTED
				else ui.TEXT_PRIMARY
			tgg.draw.text(left_x + 26, ry + 11, 18, label_col, tgg.align.LEFT, ACTION_LABELS[i])
		end

		-- Right column: Active Overrides Panel
		local right_h = 426 - top_y
		ui.panel(right_x, top_y, right_w, right_h)
		tgg.draw.text(right_x + 16, top_y + 12, 13, ui.TEXT_MUTED, tgg.align.LEFT, "ACTIVE OVERRIDES")
		tgg.draw.rect(right_x + 14, top_y + 32, right_w - 28, 1, ui.DIVIDER)

		if count == 0 then
			tgg.draw.text(right_x + right_w * 0.5, top_y + 120, 18, ui.TEXT_PRIMARY, tgg.align.CENTER, "No overrides yet")
			tgg.draw.text(right_x + right_w * 0.5, top_y + 148, 14, ui.TEXT_MUTED, tgg.align.CENTER, "Push from Blender or save")
			tgg.draw.text(right_x + right_w * 0.5, top_y + 168, 14, ui.TEXT_MUTED, tgg.align.CENTER, "with Auto on Save enabled.")
		else
			local max_rows = 5
			for i = 1, math.min(count, max_rows) do
				local disc_path = override_order[i]
				local st = active_overrides[disc_path]
				local ry = top_y + 44 + (i - 1) * 46
				ui.row(right_x + 12, ry, right_w - 24, 38, false)
				tgg.draw.text(
					right_x + 24,
					ry + 10,
					17,
					ui.TEXT_PRIMARY,
					tgg.align.LEFT,
					tgg.draw.text_fit(17, 132, disc_path)
				)
				local chip_w = 88
				local chip_x = right_x + right_w - 22 - chip_w
				local chip_y = ry + 8
				if st.looks_only then
					ui.chip(chip_x, chip_y, chip_w, 22, ui.BG_CHIP_GOOD, ui.BORDER_GOOD)
					tgg.draw.text(chip_x + chip_w * 0.5, chip_y + 4, 13, ui.TEXT_GOOD, tgg.align.CENTER, "COSMETIC")
				else
					ui.chip(chip_x, chip_y, chip_w, 22, ui.BG_CHIP_WARN, ui.BORDER_WARN)
					tgg.draw.text(chip_x + chip_w * 0.5, chip_y + 4, 13, ui.TEXT_GOLD, tgg.align.CENTER, "GAMEPLAY")
				end
			end
		end

		-- Bottom info strip inside right panel
		local info_y = top_y + right_h - 68
		tgg.draw.rect(right_x + 14, info_y, right_w - 28, 1, ui.DIVIDER)
		tgg.draw.text(right_x + 16, info_y + 12, 14, ui.TEXT_PRIMARY, tgg.align.LEFT, "Fighters swap live in-match")
		tgg.draw.text(right_x + 16, info_y + 34, 14, ui.TEXT_MUTED, tgg.align.LEFT, "Space: Pause   Right: +1f   F5: Reload")

		ui.footer_hints(FOOTER_HINTS)
	end,
})

tgg.menu.add("main/asset-hotreload", {
	label = "Asset Preview",
	description = "Live-reload character & stage .dat files from Blender.",
	after = "main/vs",
	screen = preview_screen,
})

tgg.on.frame(function()
	frame_counter += 1
	if toast_frames > 0 then
		toast_frames -= 1
	end

	-- F5 force-reloads from anywhere offline
	if tgg.input.key_pressed(KEY_F5) then
		poll_trigger(true)
	elseif frame_counter % POLL_EVERY == 0 then
		poll_trigger(false)
	end

	-- Creator frame-step & reset helpers inside our preview match
	if in_preview_match and tgg.in_match() then
		if tgg.input.key_pressed(tgg.key.SPACE) then
			tgg.control.pause(not tgg.control.paused())
		elseif tgg.control.paused() and tgg.input.key_pressed(tgg.key.RIGHT) then
			tgg.control.step(1)
		elseif tgg.input.key_pressed(tgg.key.DELETE) then
			clear_all_overrides()
		end
	end
end)

tgg.on.hud_draw(function()
	if in_preview_match and tgg.in_match() and tgg.control.paused() then
		ui.rounded_rect(14, 14, 342, 30, 6, ui.BG_PANEL_DEEP, ui.BORDER_BRIGHT, 1.25)
		tgg.draw.text(26, 21, 14, ui.TEXT_GOLD, tgg.align.LEFT, "PAUSED")
		tgg.draw.text(90, 21, 14, ui.TEXT_MUTED, tgg.align.LEFT, "Space: Resume   Right: +1f   F5: Reload")
	end

	if toast_frames > 0 and toast_title ~= "" then
		local scale = if toast_frames < 24 then toast_frames / 24 else 1
		local border_base = if toast_tone == "good"
			then ui.BORDER_GOOD
			elseif toast_tone == "warn" then ui.BORDER_WARN
			elseif toast_tone == "bad" then ui.BORDER_BAD
			else ui.BORDER_BRIGHT
		local title_base = if toast_tone == "good"
			then ui.TEXT_GOOD
			elseif toast_tone == "warn" then ui.TEXT_GOLD
			elseif toast_tone == "bad" then ui.TEXT_BAD
			else ui.TEXT_PRIMARY

		local bg = ui.with_alpha(ui.BG_PANEL_DEEP, 236 * scale)
		local border = ui.with_alpha(border_base, (border_base.a or 220) * scale)
		local fg = ui.with_alpha(title_base, 255 * scale)
		local sub = ui.with_alpha(ui.TEXT_MUTED, 255 * scale)
		local shadow = ui.with_alpha(ui.SHADOW, 120 * scale)

		local box_w = 380
		local box_h = if toast_detail ~= "" then 48 else 32
		local box_x = 320 - box_w * 0.5
		local box_y = if on_preview_screen then 382 else 14

		ui.rounded_rect(box_x + 2, box_y + 3, box_w, box_h, 7, shadow, ui.TRANSPARENT, 0)
		ui.rounded_rect(box_x, box_y, box_w, box_h, 7, bg, border, 1.25)
		tgg.draw.text(320, box_y + 7, 16, fg, tgg.align.CENTER, tgg.draw.text_fit(16, box_w - 24, toast_title))
		if toast_detail ~= "" then
			tgg.draw.text(320, box_y + 27, 13, sub, tgg.align.CENTER, tgg.draw.text_fit(13, box_w - 24, toast_detail))
		end
	end
end)

--!strict
-- Friendlies presentation: main menu entry, shared lobby screen, and subtle in-match spectator pill.
local tgg = require("@tgg")
local state = tgg.state(require("./defaults"))

local MODE_NAMES = { "King of the Hill", "Rotation", "Manual" }

local BG_PANEL = { r = 10, g = 14, b = 34, a = 212 }
local BG_ROW = { r = 20, g = 28, b = 58, a = 190 }
local BG_FOCUS = { r = 42, g = 64, b = 128, a = 225 }
local BORDER = { r = 106, g = 134, b = 226, a = 110 }
local BORDER_HI = { r = 154, g = 186, b = 255, a = 220 }
local WHITE = { r = 245, g = 248, b = 255, a = 255 }
local MUTED = { r = 172, g = 184, b = 214, a = 255 }
local GOLD = { r = 255, g = 208, b = 72, a = 255 }
local P1_COL = { r = 255, g = 110, b = 110, a = 255 }
local P2_COL = { r = 104, g = 166, b = 255, a = 255 }

local function player_name(side: number): string
	return tgg.session.name(side) or ("P" .. tostring(side + 1))
end

local function short_char(id: string?): string
	if not id then
		return ""
	end
	local slash = string.find(id, "/")
	local raw = if slash then string.sub(id, slash + 1) else id
	local spaced = string.gsub(raw, "-", " ")
	local out = string.gsub(spaced, "%S+", function(word: string): string
		return string.upper(string.sub(word, 1, 1)) .. string.sub(word, 2)
	end)
	return out
end

local function char_for_side(side: number): string
	if not state.last_css or not state.last_css.players then
		return ""
	end
	local slot = state.last_css.players[side + 1]
	if slot and slot.character then
		return short_char(slot.character)
	end
	return ""
end

local function wins_for(side: number): number
	return state.wins[side + 1] or 0
end

local function can_quick_rematch(): boolean
	if state.last_css == nil or state.last_css.players == nil then
		return false
	end
	if tgg.session.players() < 2 then
		return true
	end
	local s1 = state.last_css.players[state.seats[1] + 1]
	local s2 = state.last_css.players[state.seats[2] + 1]
	return s1 ~= nil and s1.character ~= nil and s2 ~= nil and s2.character ~= nil
end

local function draw_box(x: number, y: number, w: number, h: number, fill: tgg.Color, border: tgg.Color)
	tgg.draw.rect(x, y, w, h, fill)
	tgg.draw.rect(x, y, w, 1.5, border)
	tgg.draw.rect(x, y + h - 1.5, w, 1.5, border)
	tgg.draw.rect(x, y, 1.5, h, border)
	tgg.draw.rect(x + w - 1.5, y, 1.5, h, border)
end

local screen = tgg.screen.add("friendlies", {
	draw = function()
		local n = tgg.session.players()
		local me = tgg.session.me()
		local is_host = me == 0
		local is_manual = state.mode == 3

		-- Main panel
		local px, py, pw, ph = 64, 44, 512, 392
		draw_box(px, py, pw, ph, BG_PANEL, BORDER)

		-- Title + room count
		tgg.draw.text(px + 20, py + 16, 26, WHITE, tgg.align.LEFT, "Friendlies")
		local count_txt = if n > 1 then (tostring(n) .. " players in room") else "Offline preview"
		tgg.draw.text(px + pw - 20, py + 22, 15, MUTED, tgg.align.RIGHT, count_txt)

		-- Mode row (cursor == 1)
		local mode_focus = is_host and state.cursor == 1
		draw_box(px + 20, py + 58, pw - 40, 34, if mode_focus then BG_FOCUS else BG_ROW, if mode_focus then BORDER_HI else BORDER)
		tgg.draw.text(px + 34, py + 66, 16, MUTED, tgg.align.LEFT, "Mode")
		local mode_label = MODE_NAMES[state.mode] or MODE_NAMES[1]
		local mode_val = if is_host then ("<  " .. mode_label .. "  >") else mode_label
		tgg.draw.text(px + pw - 34, py + 66, 16, WHITE, tgg.align.RIGHT, mode_val)

		-- Active seats (P1 vs P2)
		tgg.draw.text(px + 20, py + 106, 14, MUTED, tgg.align.LEFT, "PLAYING NEXT")
		for idx = 1, 2 do
			local side = state.seats[idx]
			local row_y = py + 126 + (idx - 1) * 44
			local seat_focus = is_host and is_manual and state.cursor == idx + 1
			draw_box(px + 20, row_y, pw - 40, 38, if seat_focus then BG_FOCUS else BG_ROW, if seat_focus then BORDER_HI else BORDER)

			local tag_col = if idx == 1 then P1_COL else P2_COL
			tgg.draw.text(px + 34, row_y + 10, 17, tag_col, tgg.align.LEFT, "P" .. tostring(idx))

			local label = player_name(side)
			if side == me and n > 1 then
				label ..= " (You)"
			end
			if is_host and is_manual then
				label = "< " .. label .. " >"
			end
			tgg.draw.text(px + 74, row_y + 10, 17, WHITE, tgg.align.LEFT, label)

			local ch = char_for_side(side)
			local right = tostring(wins_for(side)) .. "W"
			if ch ~= "" then
				right = ch .. "   " .. right
			end
			tgg.draw.text(px + pw - 34, row_y + 11, 15, MUTED, tgg.align.RIGHT, right)
		end

		-- Bench / Spectators
		if #state.queue > 0 then
			tgg.draw.text(px + 20, py + 222, 14, MUTED, tgg.align.LEFT, "SPECTATING LIVE")
			for i, side in ipairs(state.queue) do
				local row_y = py + 242 + (i - 1) * 34
				draw_box(px + 20, row_y, pw - 40, 30, BG_ROW, BORDER)
				local role = if i == 1 then "Next" else "Wait"
				tgg.draw.text(px + 34, row_y + 7, 14, GOLD, tgg.align.LEFT, role)
				local label = player_name(side)
				if side == me then
					label ..= " (You)"
				end
				tgg.draw.text(px + 86, row_y + 7, 15, WHITE, tgg.align.LEFT, label)
				local ch = char_for_side(side)
				local right = tostring(wins_for(side)) .. "W"
				if ch ~= "" then
					right = ch .. "   " .. right
				end
				tgg.draw.text(px + pw - 34, row_y + 7, 14, MUTED, tgg.align.RIGHT, right)
			end
		end

		-- Last match result
		if state.games > 0 then
			local res = if state.last_winner >= 0
				then (player_name(state.last_winner) .. " won  |  Streak: " .. tostring(state.streak))
				else "Last game: Draw"
			tgg.draw.text(px + pw * 0.5, py + 322, 15, GOLD, tgg.align.CENTER, res)
		end

		-- Controls footer
		local can_start = is_host or me == state.seats[1] or me == state.seats[2]
		local line1 = if can_start
			then (if can_quick_rematch() then "A / Start: Character & Stage Select   |   X: Quick Rematch" else "A / Start: Character & Stage Select")
			else "Waiting for active players to start..."
		tgg.draw.text(px + pw * 0.5, py + 348, 14, WHITE, tgg.align.CENTER, line1)
		if is_host then
			local line2 = if is_manual
				then "Up/Down: Row   Left/Right: Mode or Seat   B: Back"
				else "Left/Right: Mode   B: Back"
			tgg.draw.text(px + pw * 0.5, py + 368, 13, MUTED, tgg.align.CENTER, line2)
		end
	end,
})

tgg.menu.add("main/friendlies", {
	label = "Friendlies",
	description = "2 play, 1-2 watch live (KOTH, Rotation, Manual).",
	after = "main/vs",
	screen = screen,
})

-- Subtle in-match indicator for spectators
tgg.on.hud_draw(function()
	if not state.active_match or tgg.session.players() <= 1 then
		return
	end
	local me = tgg.session.me()
	if me == state.seats[1] or me == state.seats[2] then
		return
	end
	local b = tgg.draw.bounds()
	local txt = "SPECTATING  " .. player_name(state.seats[1]) .. " vs " .. player_name(state.seats[2])
	local font = 13
	local tw = tgg.draw.text_width(font, txt)
	local w = tw + 20
	local h = 22
	local x = b.x + 10
	local y = b.y + 8
	draw_box(x, y, w, h, BG_PANEL, BORDER)
	tgg.draw.text(x + 10, y + 4, font, WHITE, tgg.align.LEFT, txt)
end)

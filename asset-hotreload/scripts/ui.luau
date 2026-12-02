--!strict
-- Shared UI tokens, rounded surfaces, and drawn GameCube button pills built
-- purely on tgg.draw. Mirrors tgg-melee's host/ui.h 1:1 so Asset Preview shares
-- one cohesive look with the port's Mods page and official mods.

local tgg = require("@tgg")

export type Hint = {
	btn: string,
	label: string,
}

local ui = {}

-- ---- Design tokens (mirrors host/ui.h) -------------------------------------

-- Surfaces (deep Melee space-navy dark mode)
ui.BG_BAND = { r = 7, g = 10, b = 26, a = 218 }
ui.BG_PANEL = { r = 12, g = 17, b = 42, a = 218 }
ui.BG_PANEL_DEEP = { r = 9, g = 13, b = 32, a = 240 }
ui.BG_ROW = { r = 20, g = 28, b = 66, a = 204 }
ui.BG_ROW_FOCUS = { r = 246, g = 200, b = 56, a = 255 }
ui.BG_CHIP = { r = 26, g = 36, b = 84, a = 224 }
ui.BG_CHIP_GOOD = { r = 22, g = 64, b = 44, a = 228 }
ui.BG_CHIP_WARN = { r = 78, g = 58, b = 18, a = 228 }
ui.BG_CHIP_BAD = { r = 78, g = 24, b = 28, a = 228 }
ui.SHADOW = { r = 0, g = 0, b = 0, a = 130 }
ui.TRANSPARENT = { r = 0, g = 0, b = 0, a = 0 }

-- Perimeter borders and dividers
ui.BORDER_SUBTLE = { r = 106, g = 134, b = 226, a = 105 }
ui.BORDER_ROW = { r = 96, g = 124, b = 214, a = 78 }
ui.BORDER_BRIGHT = { r = 154, g = 182, b = 255, a = 190 }
ui.BORDER_FOCUS = { r = 255, g = 242, b = 182, a = 240 }
ui.BORDER_GOOD = { r = 116, g = 234, b = 144, a = 170 }
ui.BORDER_WARN = { r = 255, g = 210, b = 68, a = 170 }
ui.BORDER_BAD = { r = 255, g = 114, b = 102, a = 170 }
ui.DIVIDER = { r = 128, g = 152, b = 230, a = 68 }

-- Typography
ui.TEXT_PRIMARY = { r = 244, g = 247, b = 255, a = 255 }
ui.TEXT_TITLE = { r = 232, g = 237, b = 252, a = 255 }
ui.TEXT_MUTED = { r = 168, g = 180, b = 214, a = 255 }
ui.TEXT_GOLD = { r = 255, g = 210, b = 68, a = 255 }
ui.TEXT_INK = { r = 16, g = 19, b = 34, a = 255 }
ui.TEXT_GOOD = { r = 116, g = 234, b = 144, a = 255 }
ui.TEXT_BAD = { r = 255, g = 114, b = 102, a = 255 }

-- GameCube button palette
local GC_A_FILL = { r = 44, g = 206, b = 158, a = 255 }
local GC_A_RIM = { r = 126, g = 240, b = 204, a = 255 }
local GC_A_INK = { r = 10, g = 42, b = 34, a = 255 }
local GC_B_FILL = { r = 224, g = 62, b = 68, a = 255 }
local GC_B_RIM = { r = 252, g = 136, b = 140, a = 255 }
local GC_GREY_FILL = { r = 186, g = 194, b = 214, a = 255 }
local GC_GREY_RIM = { r = 228, g = 234, b = 248, a = 255 }
local GC_Z_FILL = { r = 110, g = 92, b = 224, a = 255 }
local GC_Z_RIM = { r = 170, g = 158, b = 250, a = 255 }

-- Layout constants
ui.HEADER_H = 60
ui.FOOTER_Y = 440
ui.FOOTER_H = 40
ui.RADIUS_PANEL = 8
ui.RADIUS_ROW = 6
ui.RADIUS_CHIP = 5
ui.HINT_GAP = 18
ui.HINT_ICON_GAP = 7

-- Pre-allocated 16-vertex (32-float) polygon scratch buffer: zero allocations & zero loops per rect
local PTS: { number } = table.create(32, 0)
local C30 = 0.8660254
local S30 = 0.5

function ui.with_alpha(c: tgg.Color, a: number): tgg.Color
	return { r = c.r, g = c.g, b = c.b, a = math.clamp(math.floor(a), 0, 255) }
end

function ui.rounded_rect(
	x: number,
	y: number,
	w: number,
	h: number,
	r: number,
	fill: tgg.Color,
	border: tgg.Color?,
	border_w: number
)
	if w <= 0 or h <= 0 then
		return
	end
	local rr = math.clamp(r, 0, math.min(w, h) * 0.5)
	if rr < 0.75 then
		if (fill.a or 255) > 0 then
			tgg.draw.rect(x, y, w, h, fill)
		end
		if border ~= nil and (border.a or 255) > 0 and border_w > 0 then
			tgg.draw.rect_outline(x, y, w, h, border_w, border)
		end
		return
	end
	local xL, xR = x + rr, x + w - rr
	local yT, yB = y + rr, y + h - rr
	local rC, rS = rr * C30, rr * S30

	-- Top-right arc
	PTS[1], PTS[2] = xR, y
	PTS[3], PTS[4] = xR + rS, yT - rC
	PTS[5], PTS[6] = xR + rC, yT - rS
	PTS[7], PTS[8] = x + w, yT
	-- Bottom-right arc
	PTS[9], PTS[10] = x + w, yB
	PTS[11], PTS[12] = xR + rC, yB + rS
	PTS[13], PTS[14] = xR + rS, yB + rC
	PTS[15], PTS[16] = xR, y + h
	-- Bottom-left arc
	PTS[17], PTS[18] = xL, y + h
	PTS[19], PTS[20] = xL - rS, yB + rC
	PTS[21], PTS[22] = xL - rC, yB + rS
	PTS[23], PTS[24] = x, yB
	-- Top-left arc
	PTS[25], PTS[26] = x, yT
	PTS[27], PTS[28] = xL - rC, yT - rS
	PTS[29], PTS[30] = xL - rS, yT - rC
	PTS[31], PTS[32] = xL, y

	if (fill.a or 255) > 0 then
		tgg.draw.polygon(PTS, fill)
	end
	if border ~= nil and (border.a or 255) > 0 and border_w > 0 then
		tgg.draw.polygon_outline(PTS, border_w, border)
	end
end

function ui.header(title: string, subtitle: string?)
	local b = tgg.draw.bounds()
	tgg.draw.rect(b.x, 0, b.w, ui.HEADER_H, ui.BG_BAND)
	tgg.draw.rect(b.x, ui.HEADER_H - 1, b.w, 1, ui.DIVIDER)
	tgg.draw.text(36, 14, 34, ui.TEXT_TITLE, tgg.align.LEFT, title)
	if subtitle ~= nil and subtitle ~= "" then
		tgg.draw.text(604, 22, 16, ui.TEXT_MUTED, tgg.align.RIGHT, subtitle)
	end
end

function ui.footer_band()
	local b = tgg.draw.bounds()
	tgg.draw.rect(b.x, ui.FOOTER_Y, b.w, ui.FOOTER_H, ui.BG_BAND)
	tgg.draw.rect(b.x, ui.FOOTER_Y, b.w, 1, ui.DIVIDER)
end

function ui.panel(x: number, y: number, w: number, h: number)
	ui.rounded_rect(x, y, w, h, ui.RADIUS_PANEL, ui.BG_PANEL, ui.BORDER_SUBTLE, 1.25)
end

function ui.row(x: number, y: number, w: number, h: number, focused: boolean)
	ui.rounded_rect(
		x,
		y,
		w,
		h,
		ui.RADIUS_ROW,
		if focused then ui.BG_ROW_FOCUS else ui.BG_ROW,
		if focused then ui.BORDER_FOCUS else ui.BORDER_ROW,
		if focused then 1.5 else 1.0
	)
end

function ui.chip(x: number, y: number, w: number, h: number, fill: tgg.Color, border: tgg.Color)
	ui.rounded_rect(x, y, w, h, ui.RADIUS_CHIP, fill, border, 1.0)
end

function ui.btn_width(btn: string, h: number): number
	if btn == "A" or btn == "B" then
		return h
	elseif btn == "X" then
		return h * 0.92
	elseif btn == "Y" or btn == "Z" or btn == "L" or btn == "R" then
		return h * 1.28
	end
	return tgg.draw.text_width(h * 0.62, btn) + 12
end

function ui.draw_btn(btn: string, x: number, cy: number, h: number): number
	local w = ui.btn_width(btn, h)
	local y = cy - h * 0.5
	local r = h * 0.5
	local cx = x + w * 0.5
	local ch = h * 0.72
	local ty = cy - ch * 0.52

	if btn == "A" then
		tgg.draw.circle(cx, cy, r, GC_A_FILL)
		tgg.draw.circle_outline(cx, cy, r - 0.5, 1.1, GC_A_RIM)
		tgg.draw.text(cx, ty, ch, GC_A_INK, tgg.align.CENTER, "A")
	elseif btn == "B" then
		tgg.draw.circle(cx, cy, r * 0.94, GC_B_FILL)
		tgg.draw.circle_outline(cx, cy, r * 0.94 - 0.5, 1.1, GC_B_RIM)
		tgg.draw.text(cx, ty, ch, ui.TEXT_PRIMARY, tgg.align.CENTER, "B")
	elseif btn == "X" then
		ui.rounded_rect(x, y, w, h, w * 0.48, GC_GREY_FILL, GC_GREY_RIM, 1.1)
		tgg.draw.text(cx, ty, ch, ui.TEXT_INK, tgg.align.CENTER, "X")
	elseif btn == "Y" then
		ui.rounded_rect(x, y + h * 0.08, w, h * 0.84, h * 0.42, GC_GREY_FILL, GC_GREY_RIM, 1.1)
		tgg.draw.text(cx, ty, ch, ui.TEXT_INK, tgg.align.CENTER, "Y")
	elseif btn == "Z" then
		ui.rounded_rect(x, y + h * 0.08, w, h * 0.84, h * 0.42, GC_Z_FILL, GC_Z_RIM, 1.1)
		tgg.draw.text(cx, ty, ch, ui.TEXT_PRIMARY, tgg.align.CENTER, "Z")
	elseif btn == "L" or btn == "R" then
		ui.rounded_rect(x, y + h * 0.08, w, h * 0.84, h * 0.36, GC_GREY_FILL, GC_GREY_RIM, 1.1)
		tgg.draw.text(cx, ty, ch, ui.TEXT_INK, tgg.align.CENTER, btn)
	else
		local sh = h * 0.62
		ui.rounded_rect(x, y + h * 0.06, w, h * 0.88, h * 0.44, ui.BG_CHIP, ui.BORDER_BRIGHT, 1.1)
		tgg.draw.text(cx, cy - sh * 0.52, sh, ui.TEXT_PRIMARY, tgg.align.CENTER, btn)
	end
	return w
end

function ui.footer_hints(hints: { Hint })
	ui.footer_band()
	local text_size = 16
	local pill_h = text_size + 2
	local total = 0
	for i, h in hints do
		if i > 1 then
			total += ui.HINT_GAP
		end
		total += ui.btn_width(h.btn, pill_h)
		if h.label ~= "" then
			total += ui.HINT_ICON_GAP + tgg.draw.text_width(text_size, h.label)
		end
	end
	local x = 320 - total * 0.5
	local cy = ui.FOOTER_Y + ui.FOOTER_H * 0.5
	for i, h in hints do
		if i > 1 then
			x += ui.HINT_GAP
		end
		x += ui.draw_btn(h.btn, x, cy, pill_h)
		if h.label ~= "" then
			x += ui.HINT_ICON_GAP
			x += tgg.draw.text(x, cy - text_size * 0.52, text_size, ui.TEXT_MUTED, tgg.align.LEFT, h.label)
		end
	end
end

return ui

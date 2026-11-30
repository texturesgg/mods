--!strict
-- Combo Counter presentation side: listens for confirmed posts from sim.luau, renders an
-- escalating combo callout above each attacker's HUD, and tints the victim during big strings.
local tgg = require("@tgg")
local combo = require("./combo")

local HOLD_AFTER_END = 95
local FADE_FRAMES = 22
local FLASH_FRAMES = 10
local HUD_ABOVE = 92

type DisplaySlot = {
	hits: number,
	damage: number,
	victim: number,
	active: boolean,
	ko: boolean,
	age: number,
	flash: number,
}

local function empty_display(): DisplaySlot
	return { hits = 0, damage = 0, victim = -1, active = false, ko = false, age = HOLD_AFTER_END, flash = 0 }
end

local function fresh(): { DisplaySlot }
	return { empty_display(), empty_display(), empty_display(), empty_display() }
end

local in_match = false
local slots = fresh()

local function alpha(scale: number, a: number): number
	return math.floor(tgg.f32(scale * a))
end

local function accent_for(hits: number, ko: boolean): (number, number, number)
	if ko then
		return 255, 198, 72 -- gold KO finisher
	elseif hits >= 7 then
		return 255, 92, 118 -- hot crimson
	elseif hits >= 4 then
		return 255, 168, 64 -- amber
	else
		return 118, 224, 255 -- crisp cyan
	end
end

tgg.on.advance(function()
	if not tgg.in_match() then
		in_match = false
	elseif not in_match then
		in_match = true
		slots = fresh()
	end
end)

tgg.on.posted(function(value)
	local p: combo.ComboPost = value
	local idx = p.attacker + 1
	if idx < 1 or idx > 4 then
		return
	end
	local s = slots[idx]
	s.hits = p.hits
	s.damage = p.damage
	s.victim = p.victim
	s.active = not p.ended
	s.ko = p.ko
	s.age = 0
	if not p.ended then
		s.flash = FLASH_FRAMES
	end
end)

tgg.on.frame(function()
	for i = 1, 4 do
		local s = slots[i]
		if not s.active and s.age < HOLD_AFTER_END then
			s.age += 1
		end
		if s.flash > 0 then
			s.flash -= 1
		end
	end
end)

tgg.on.hud_draw(function()
	if not tgg.in_match() then
		return
	end
	local min_hits = (tgg.settings.min_hits :: number) or 2
	local want_flash = tgg.settings.flash :: boolean

	for i = 1, 4 do
		local s = slots[i]
		if s.hits < min_hits then
			continue
		end
		if not s.active and s.age >= HOLD_AFTER_END then
			continue
		end

		local r, g, b = accent_for(s.hits, s.ko)

		if want_flash and s.flash > 0 and s.victim >= 0 then
			local victim = tgg.fighter.at(s.victim, false)
			if victim ~= nil and not victim.out_of_play then
				local strength = tgg.f32(s.flash / FLASH_FRAMES)
				tgg.draw.fighter_tint(victim, { r = r, g = g, b = b, a = alpha(160, strength) })
			end
		end

		local player = tgg.player.at(i - 1)
		if player == nil or player.hud_x < 0 then
			continue
		end

		local a = 1
		if not s.active then
			local left = HOLD_AFTER_END - s.age
			if left < FADE_FRAMES then
				a = tgg.f32(left / FADE_FRAMES)
			end
		end

		local headline = if s.hits == 1 then "1 HIT" else `{s.hits} HITS`
		local sub = if s.ko then `{s.damage}%  KO!` else `{s.damage}%`
		local w = tgg.f32(24 + math.max(tgg.draw.text_width(20, headline), tgg.draw.text_width(14, sub)))
		local h = 48
		local top = tgg.f32(player.hud_y - HUD_ABOVE - h)
		local left_x = tgg.f32(player.hud_x - w / 2)

		tgg.draw.rect(left_x, top, w, h, { r = 10, g = 14, b = 30, a = alpha(215, a) })
		tgg.draw.rect_outline(left_x, top, w, h, 1.5, { r = r, g = g, b = b, a = alpha(210, a) })
		tgg.draw.text(player.hud_x, tgg.f32(top + 5), 20, { r = r, g = g, b = b, a = alpha(255, a) }, tgg.align.CENTER, headline)
		tgg.draw.text(player.hud_x, tgg.f32(top + 27), 14, { r = 230, g = 236, b = 248, a = alpha(255, a) }, tgg.align.CENTER, sub)
	end
end)

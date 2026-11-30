--!strict
-- Brief white-gold flash whenever a fighter triggers a Turbo cancel.
local tgg = require("@tgg")

type CancelPost = { port: number }

local FLASH_FRAMES = 9

local in_match = false
local flash = { 0, 0, 0, 0 }

local function alpha(scale: number, a: number): number
	return math.floor(tgg.f32(scale * a))
end

tgg.on.advance(function()
	if not tgg.in_match() then
		in_match = false
		flash = { 0, 0, 0, 0 }
	elseif not in_match then
		in_match = true
		flash = { 0, 0, 0, 0 }
	end
end)

tgg.on.posted(function(value)
	local p: CancelPost = value
	if p.port >= 0 and p.port < 4 then
		flash[p.port + 1] = FLASH_FRAMES
	end
end)

tgg.on.frame(function()
	for i = 1, 4 do
		if flash[i] > 0 then
			flash[i] -= 1
		end
	end
end)

tgg.on.hud_draw(function()
	if not tgg.in_match() or not tgg.settings.flash then
		return
	end
	for i = 1, 4 do
		if flash[i] > 0 then
			local fighter = tgg.fighter.at(i - 1, false)
			if fighter ~= nil and not fighter.out_of_play then
				local s = tgg.f32(flash[i] / FLASH_FRAMES)
				tgg.draw.fighter_tint(fighter, { r = 255, g = 242, b = 158, a = alpha(205, s) })
			end
		end
	end
end)

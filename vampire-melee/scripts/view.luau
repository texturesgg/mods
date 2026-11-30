--!strict
-- Rising green heal popups and brief emerald flash on the healing fighter.
local tgg = require("@tgg")

type HealPost = { port: number, x: number, y: number, amount: number }
type Popup = { x: number, y: number, text: string, age: number }

local MAX_AGE = 42
local FLASH_FRAMES = 10

local in_match = false
local popups: { Popup } = {}
local flash = { 0, 0, 0, 0 }

local function alpha(scale: number, a: number): number
	return math.floor(tgg.f32(scale * a))
end

tgg.on.advance(function()
	if not tgg.in_match() then
		in_match = false
		table.clear(popups)
		flash = { 0, 0, 0, 0 }
	elseif not in_match then
		in_match = true
		table.clear(popups)
		flash = { 0, 0, 0, 0 }
	end
end)

tgg.on.posted(function(value)
	local p: HealPost = value
	table.insert(popups, { x = p.x, y = p.y + 14, text = `-{p.amount}%`, age = 0 })
	if p.port >= 0 and p.port < 4 then
		flash[p.port + 1] = FLASH_FRAMES
	end
end)

tgg.on.frame(function()
	local write = 1
	for i = 1, #popups do
		local pop = popups[i]
		pop.age += 1
		if pop.age < MAX_AGE then
			popups[write] = pop
			write += 1
		end
	end
	for i = write, #popups do
		popups[i] = nil
	end
	for i = 1, 4 do
		if flash[i] > 0 then
			flash[i] -= 1
		end
	end
end)

tgg.on.hud_draw(function()
	if not tgg.in_match() then
		return
	end
	for i = 1, 4 do
		if flash[i] > 0 then
			local fighter = tgg.fighter.at(i - 1, false)
			if fighter ~= nil and not fighter.out_of_play then
				local s = tgg.f32(flash[i] / FLASH_FRAMES)
				tgg.draw.fighter_tint(fighter, { r = 82, g = 245, b = 152, a = alpha(165, s) })
			end
		end
	end
	for i = 1, #popups do
		local pop = popups[i]
		local sx, sy, visible = tgg.draw.world_to_screen(pop.x, pop.y)
		if visible then
			local life = 1 - pop.age / MAX_AGE
			local rise = tgg.f32(pop.age * 0.75)
			local a = alpha(255, math.min(1, life * 1.6))
			tgg.draw.text(sx + 1, tgg.f32(sy - rise + 1), 17, { r = 0, g = 0, b = 0, a = alpha(190, life) }, tgg.align.CENTER, pop.text)
			tgg.draw.text(sx, tgg.f32(sy - rise), 17, { r = 104, g = 245, b = 156, a = a }, tgg.align.CENTER, pop.text)
		end
	end
end)

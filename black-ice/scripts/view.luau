--!strict
-- Icy speed trail drawn behind sliding fighters. Presentation-only; does not affect rollback.
local tgg = require("@tgg")

type Puff = { x: number, y: number, age: number }

local MAX_AGE = 18
local SPEED_MIN = 0.75

local in_match = false
local puffs: { Puff } = {}

tgg.on.advance(function()
	if not tgg.in_match() then
		in_match = false
		table.clear(puffs)
	elseif not in_match then
		in_match = true
		table.clear(puffs)
	end
end)

tgg.on.frame(function()
	if not tgg.in_match() then
		return
	end
	local write = 1
	for i = 1, #puffs do
		local p = puffs[i]
		p.age += 1
		if p.age < MAX_AGE then
			puffs[write] = p
			write += 1
		end
	end
	for i = write, #puffs do
		puffs[i] = nil
	end

	for port = 0, 3 do
		local fighter = tgg.fighter.at(port, false)
		if fighter == nil or fighter.out_of_play or not fighter.grounded then
			continue
		end
		if math.abs(fighter.ground_speed) >= SPEED_MIN then
			table.insert(puffs, { x = fighter.x, y = fighter.y + 1.5, age = 0 })
		end
	end
end)

tgg.on.hud_draw(function()
	if not tgg.in_match() then
		return
	end
	for i = 1, #puffs do
		local p = puffs[i]
		local sx, sy, visible = tgg.draw.world_to_screen(p.x, p.y)
		if visible then
			local life = 1 - p.age / MAX_AGE
			local a = math.floor(tgg.f32(life * 145))
			local r = tgg.f32(2 + life * 4.5)
			tgg.draw.circle(sx, sy, r, { r = 175, g = 235, b = 255, a = a })
		end
	end
end)

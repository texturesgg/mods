--!strict
-- Black Ice: cuts traction and air friction on every fighter's first spawn, with a small dash
-- boost so every character slides and wavedashes across the stage.
local tgg = require("@tgg")

-- Attributes persist across stocks in a match, so scale each fighter once.
local state = tgg.state({ done = {} :: { [tgg.Fighter]: boolean } })

-- match_setup runs before the match's first fighter_spawn (match_start comes after).
tgg.on.match_setup(function()
	state.done = {}
end)

tgg.on.fighter_spawn(function(fighter)
	if state.done[fighter] then
		return
	end
	state.done[fighter] = true

	local traction_scale = (tgg.settings.traction :: number) / 100
	fighter:set_attribute(tgg.attribute.TRACTION, fighter:attribute(tgg.attribute.TRACTION) * traction_scale)
	fighter:set_attribute(tgg.attribute.AIR_FRICTION, fighter:attribute(tgg.attribute.AIR_FRICTION) * 0.2)
	fighter:set_attribute(tgg.attribute.DASH_SPEED, fighter:attribute(tgg.attribute.DASH_SPEED) * 1.15)
end)

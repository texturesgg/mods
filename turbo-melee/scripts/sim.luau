--!strict
-- Turbo Melee: landing any normal, aerial, or hitting special cancels the attacker into
-- WAIT (grounded) or FALL (airborne) on the frame hitlag finishes, so the next input fires
-- immediately on frame 1 with zero eaten buttons.
local tgg = require("@tgg")

-- Maps each fighter handle to the attack action waiting to cancel once hitlag ends.
local state = tgg.state({ pending = {} :: { [tgg.Fighter]: number } })

local function is_cancelable_attack(action: number, hitlag: number): boolean
	if action >= tgg.action.ATTACK11 and action <= tgg.action.ATTACK_AIR_LW then
		return true
	end
	return action >= tgg.action.FIGHTER_FIRST and hitlag > 0
end

tgg.on.match_setup(function()
	state.pending = {}
end)

tgg.on.fighter_damaged(function(victim, dmg)
	if dmg.source_kind ~= tgg.source.FIGHTER or dmg.source == nil then
		return
	end
	local attacker = dmg.source
	if attacker == victim or attacker.out_of_play then
		return
	end
	if is_cancelable_attack(attacker.action, attacker.hitlag) then
		state.pending[attacker] = attacker.action
	end
end)

tgg.on.fighter_update(function(fighter)
	local expected = state.pending[fighter]
	if expected == nil then
		return
	end
	if fighter.out_of_play or fighter.action ~= expected then
		state.pending[fighter] = nil
		return
	end
	if fighter.hitlag == 0 then
		state.pending[fighter] = nil
		local target = if fighter.grounded then tgg.action.WAIT else tgg.action.FALL
		if fighter:enter_action(target) then
			tgg.post({ port = fighter.port })
		end
	end
end)

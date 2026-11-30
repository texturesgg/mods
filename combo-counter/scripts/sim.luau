--!strict
-- Combo Counter simulation side: reads hits and vulnerable states, posts confirmed combo updates
-- via tgg.post. Reads only, so the mod is display-only and never splits matchmaking queues.
local tgg = require("@tgg")
local combo = require("./combo")

local GRACE_FRAMES = 45

local state = tgg.state(combo.defaults())

local function is_vulnerable(action: number): boolean
	if action == tgg.action.DAMAGE_FALL then
		return true
	end
	if action >= tgg.action.DAMAGE_HI1 and action <= tgg.action.DAMAGE_FLY_ROLL then
		return true
	end
	if action >= tgg.action.DOWN_BOUND_U and action <= tgg.action.FURAFURA then
		return true
	end
	if action >= tgg.action.CAPTURE_PULLED_HI and action <= tgg.action.CAPTURE_FOOT then
		return true
	end
	if action >= tgg.action.THROWN_F and action <= tgg.action.THROWNLW_WOMEN then
		return true
	end
	if action >= tgg.action.FLY_REFLECT_WALL and action <= tgg.action.STOP_CEIL then
		return true
	end
	return false
end

local function end_combo(victim_port: number, ko: boolean)
	local slot = state.victims[victim_port + 1]
	if slot.attacker < 0 then
		return
	end
	local post: combo.ComboPost = {
		attacker = slot.attacker,
		victim = victim_port,
		hits = slot.hits,
		damage = math.floor(slot.damage + 0.5),
		ended = true,
		ko = ko,
	}
	tgg.post(post)
	state.victims[victim_port + 1] = combo.empty_slot()
end

tgg.on.match_setup(function()
	state.victims = combo.defaults().victims
end)

tgg.on.fighter_damaged(function(victim, dmg)
	if dmg.source_kind ~= tgg.source.FIGHTER or dmg.source == nil then
		return
	end
	local vp = victim.port
	local ap = dmg.source.port
	if vp < 0 or vp >= 4 or ap < 0 or ap >= 4 or vp == ap or victim.follower then
		return
	end

	-- Reversal: if the victim was the one getting combo'd and just hit back, end the old combo.
	local reverse = state.victims[ap + 1]
	if reverse.attacker == vp then
		end_combo(ap, false)
	end

	local slot = state.victims[vp + 1]
	if slot.attacker ~= ap then
		if slot.attacker >= 0 then
			end_combo(vp, false)
		end
		slot = state.victims[vp + 1]
		slot.attacker = ap
		slot.hits = 0
		slot.damage = 0
	end

	slot.hits += 1
	slot.damage += dmg.amount
	slot.grace = GRACE_FRAMES

	local post: combo.ComboPost = {
		attacker = ap,
		victim = vp,
		hits = slot.hits,
		damage = math.floor(slot.damage + 0.5),
		ended = false,
		ko = false,
	}
	tgg.post(post)
end)

tgg.on.fighter_update(function(fighter)
	local vp = fighter.port
	if vp < 0 or vp >= 4 or fighter.follower then
		return
	end
	local slot = state.victims[vp + 1]
	if slot.attacker < 0 then
		return
	end
	if fighter.out_of_play then
		return
	end
	if is_vulnerable(fighter.action) or fighter.hitlag > 0 then
		slot.grace = GRACE_FRAMES
	elseif slot.grace > 0 then
		slot.grace -= 1
		if slot.grace == 0 then
			end_combo(vp, false)
		end
	end
end)

tgg.on.fighter_ko(function(fighter, _ko)
	local vp = fighter.port
	if vp < 0 or vp >= 4 or fighter.follower then
		return
	end
	end_combo(vp, true)
end)

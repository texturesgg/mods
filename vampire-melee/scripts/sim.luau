--!strict
-- Vampire Melee: every fighter hit heals the attacker by a share of the damage dealt.
local tgg = require("@tgg")

tgg.on.fighter_damaged(function(victim, dmg)
	if dmg.source_kind ~= tgg.source.FIGHTER or dmg.source == nil then
		return
	end
	local attacker = dmg.source
	if attacker == victim or dmg.amount <= 0 or attacker.out_of_play then
		return
	end

	local ratio = (tgg.settings.heal_percent :: number) / 100
	local healed = math.min(attacker.percent, dmg.amount * ratio)
	if healed <= 0 then
		return
	end

	attacker:set_percent(math.max(0, attacker.percent - healed))
	local shown = math.floor(healed + 0.5)
	if shown > 0 then
		tgg.post({ port = attacker.port, x = attacker.x, y = attacker.y, amount = shown })
	end
end)

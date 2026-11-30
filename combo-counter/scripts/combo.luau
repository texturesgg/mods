--!strict
-- Shared types and defaults for Combo Counter (read by both sim.luau and view.luau).

export type ComboSlot = {
	attacker: number, -- 0..3, or -1 when idle
	hits: number,
	damage: number,
	grace: number, -- frames left after victim leaves vulnerable states
}

export type ComboPost = {
	attacker: number,
	victim: number,
	hits: number,
	damage: number,
	ended: boolean,
	ko: boolean,
}

local function empty_slot(): ComboSlot
	return { attacker = -1, hits = 0, damage = 0, grace = 0 }
end

local function defaults()
	return {
		victims = { empty_slot(), empty_slot(), empty_slot(), empty_slot() },
	}
end

return {
	empty_slot = empty_slot,
	defaults = defaults,
}

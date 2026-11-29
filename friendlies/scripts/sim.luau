--!strict
-- Friendlies: 2-to-4 player online rotation mode using Melee's native CSS and SSS.
-- Two players play live while the remaining 1-2 watch live with zero rollback delay.
local tgg = require("@tgg")

local MODE_KOTH = 1
local MODE_ROTATION = 2
local MODE_MANUAL = 3

local state = tgg.state(require("./defaults"))

local function rebuild_queue(n: number)
	local q: { number } = {}
	for s = 0, n - 1 do
		if s ~= state.seats[1] and s ~= state.seats[2] then
			table.insert(q, s)
		end
	end
	state.queue = q
end

local function reset_session()
	local n = tgg.session.players()
	state.mode = MODE_KOTH
	state.cursor = 1
	state.seats = { 0, 1 }
	state.wins = table.create(math.max(n, 2), 0)
	state.streak = 0
	state.streak_holder = -1
	state.games = 0
	state.last_winner = -1
	state.last_css = nil
	state.active_match = false
	state.choosing = false
	rebuild_queue(n)
end

local function empty_slot(): tgg.MatchPlayer
	return {
		kind = tgg.player.NONE,
		character = nil,
		costume = 0,
		team = 0,
		cpu_level = 0,
	}
end

local function clone_slot(src: tgg.MatchPlayer?, side: number): tgg.MatchPlayer
	local ch = if src and src.character then src.character else "melee/fox"
	local costume = if src then src.costume else 0
	local team = if src then src.team else 0
	return {
		kind = tgg.player.HUMAN,
		character = ch,
		costume = costume,
		team = team,
		cpu_level = 0,
		side = side,
	}
end

local function play_from_css(css_match: tgg.Match)
	local n = tgg.session.players()
	local match: tgg.Match = {
		stage = css_match.stage,
		stocks = css_match.stocks,
		time = css_match.time,
		teams = css_match.teams,
		items = css_match.items,
		damage_ratio = css_match.damage_ratio,
		friendly_fire = css_match.friendly_fire,
		self_destruct = css_match.self_destruct,
		pause = css_match.pause,
		players = {},
		rest = css_match.rest,
	}
	if n >= 2 then
		local s1 = state.seats[1]
		local s2 = state.seats[2]
		match.players = {
			clone_slot(css_match.players[s1 + 1], s1),
			clone_slot(css_match.players[s2 + 1], s2),
			empty_slot(),
			empty_slot(),
			empty_slot(),
			empty_slot(),
		}
	else
		match.players = css_match.players
	end
	state.active_match = true
	local ok = tgg.match.play(match)
	if not ok then
		state.active_match = false
	end
end

local function open_choose()
	if state.choosing then
		return
	end
	state.choosing = true
	local how: tgg.ChooseHow = {
		start = state.last_css,
	}
	local ok = tgg.match.choose(how, function(chosen: tgg.Match?)
		state.choosing = false
		if chosen == nil then
			return
		end
		state.last_css = chosen
		play_from_css(chosen)
	end)
	if not ok then
		state.choosing = false
	end
end

local function cycle_seat(slot_idx: number, delta: number)
	local n = tgg.session.players()
	if n < 2 then
		return
	end
	local other_idx = if slot_idx == 1 then 2 else 1
	local cur = state.seats[slot_idx]
	local next_side = (cur + delta + n) % n
	if next_side == state.seats[other_idx] then
		-- Swap seats cleanly when stepping onto the other active player
		state.seats[other_idx] = cur
	end
	state.seats[slot_idx] = next_side
	rebuild_queue(n)
end

local function is_active_or_host(p: number): boolean
	return p == 0 or p == state.seats[1] or p == state.seats[2]
end

local function can_quick_rematch(): boolean
	if state.last_css == nil or state.last_css.players == nil then
		return false
	end
	if tgg.session.players() < 2 then
		return true
	end
	local s1 = state.last_css.players[state.seats[1] + 1]
	local s2 = state.last_css.players[state.seats[2] + 1]
	return s1 ~= nil and s1.character ~= nil and s2 ~= nil and s2.character ~= nil
end

tgg.screen.add("friendlies", {
	title = "Friendlies",
	enter = function(from_match: boolean)
		if not from_match then
			reset_session()
		end
	end,
	frame = function()
		if state.choosing then
			return
		end
		local n = tgg.session.players()
		local host_in = tgg.session.menu_input(0)

		-- Host controls: mode, manual seats, and leaving to main menu
		if bit32.btest(host_in, tgg.menu.BACK) then
			tgg.screen.close()
			return
		end

		local max_row = if state.mode == MODE_MANUAL and n >= 2 then 3 else 1
		if state.cursor > max_row then
			state.cursor = max_row
		end

		if bit32.btest(host_in, tgg.menu.UP) then
			state.cursor = if state.cursor > 1 then state.cursor - 1 else max_row
		elseif bit32.btest(host_in, tgg.menu.DOWN) then
			state.cursor = if state.cursor < max_row then state.cursor + 1 else 1
		end

		local lr = 0
		if bit32.btest(host_in, tgg.menu.LEFT) then
			lr = -1
		elseif bit32.btest(host_in, tgg.menu.RIGHT) then
			lr = 1
		end
		if lr ~= 0 then
			if state.cursor == 1 then
				state.mode = ((state.mode - 1 + lr + 3) % 3) + 1
				if state.mode ~= MODE_MANUAL then
					state.cursor = 1
				end
			elseif state.mode == MODE_MANUAL and (state.cursor == 2 or state.cursor == 3) then
				cycle_seat(state.cursor - 1, lr)
			end
		end

		-- Host or active players can launch native CSS/SSS (A/Start) or quick rematch (X)
		for p = 0, n - 1 do
			if is_active_or_host(p) then
				local inp = tgg.session.menu_input(p)
				if bit32.btest(inp, bit32.bor(tgg.menu.ACCEPT, tgg.menu.START)) then
					open_choose()
					return
				end
				if can_quick_rematch() and bit32.btest(inp, tgg.menu.X) then
					play_from_css(state.last_css :: tgg.Match)
					return
				end
			end
		end
	end,
})

tgg.on.match_end(function()
	if not state.active_match then
		return
	end
	state.active_match = false
	state.last_winner = -1

	local f0 = tgg.fighter.at(0, false)
	local f1 = tgg.fighter.at(1, false)
	if not f0 or not f1 then
		return
	end

	local win_port = -1
	if f0.stocks > f1.stocks then
		win_port = 0
	elseif f1.stocks > f0.stocks then
		win_port = 1
	elseif f0.percent < f1.percent then
		win_port = 0
	elseif f1.percent < f0.percent then
		win_port = 1
	end

	if win_port < 0 then
		return
	end

	local win_side = state.seats[win_port + 1]
	local lose_port = 1 - win_port
	local lose_side = state.seats[lose_port + 1]

	state.last_winner = win_side
	state.games += 1
	while #state.wins < math.max(win_side + 1, lose_side + 1) do
		table.insert(state.wins, 0)
	end
	state.wins[win_side + 1] += 1

	if win_side == state.streak_holder then
		state.streak += 1
	else
		state.streak_holder = win_side
		state.streak = 1
	end

	if #state.queue == 0 then
		return
	end

	if state.mode == MODE_KOTH then
		-- Winner stays; loser goes to back of queue; next queued player takes loser's seat
		local next_up = table.remove(state.queue, 1)
		if next_up ~= nil then
			table.insert(state.queue, lose_side)
			state.seats[lose_port + 1] = next_up
		end
	elseif state.mode == MODE_ROTATION then
		-- Oldest active player (seat 1) rotates to back of queue; seat 2 shifts to seat 1
		local next_up = table.remove(state.queue, 1)
		if next_up ~= nil then
			table.insert(state.queue, state.seats[1])
			state.seats[1] = state.seats[2]
			state.seats[2] = next_up
		end
	end
end)

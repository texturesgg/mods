--!strict
-- Shared state kept between matches. Both sim.luau and view.luau require this file.
return {
	mode = 1, -- 1 = King of the Hill, 2 = Rotation, 3 = Manual
	cursor = 1, -- host focus row: 1 = Mode, 2 = P1 seat (Manual), 3 = P2 seat (Manual)
	seats = { 0, 1 } :: { number }, -- 0-based session sides playing P1 and P2
	queue = {} :: { number }, -- 0-based session sides waiting on the bench (index 1 is next up)
	wins = {} :: { number }, -- total wins indexed by (session side + 1)
	streak = 0,
	streak_holder = -1,
	games = 0,
	last_winner = -1,
	last_css = nil :: any, -- last Match returned from native CSS/SSS
	active_match = false,
	choosing = false,
}

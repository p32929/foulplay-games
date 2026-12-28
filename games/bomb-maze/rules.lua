-- Bomb Maze, a live game on the clock for 2 to 4 players.
--
-- Everybody starts in a corner of a small maze. Drop bombs, blow the crates away,
-- grab what falls out, and catch the others in a blast. The last one left wins the
-- round and a cup. Three cups win the match; after five rounds the most cups win.
--
--   Steering   an arrow = run that way until something is in the way. An arrow for a
--              corner still to come (or just missed) is remembered. A tap on the maze
--              = run to that spot. The BOMB button drops a bomb where you are.
--   Two hearts a round (three when only two play): a blast takes one, and you blink for 2 seconds and are safe.
--   Out        a ghost: it floats through everything, drops a small bomb every few
--              seconds, and can still cheat.
--
-- Everything that can happen at once, decided:
--   Two on one power-up          both get it.
--   A blast reaches a bomb       that one goes off in the same moment.
--   The last ones out together   the cup goes to who had more hearts left; the same: to nobody.
--   Running into fire            nobody does: a runner waits until it is out.
--   Under a falling wall         out at once. Halfway: pushed back to where there is floor.
--   Walls end the sneaking       pushed out to the nearest floor.
--   Nobody does anything         the walls close in from second 22 on: every round ends.
--   Same number of cups          more knock-outs, then fewer hearts lost, then alive longer.
--
-- All that decides is in whole numbers: a cell is 10 long, a runner is on cell `c`, `q`
-- tenths of the way to the next one in direction `d`.

local TICK = 150
manifest = {
  -- For `foulplay check --full`: everybody sees the gift, but it looks like a real one.
  check = { shown = { gift = true } },
  tick = TICK,
  rewards = { move_coins = 4, move_gap = 2000, max_coins = 160, payback = 18, meter_cheat = 25, meter_hit = 8 },
  cheats = {
    gift  = { secret = true, cost = 15, cooldown = 20, target = "none", icon = "redeem_rounded",
              description = "Leave a power-up that blows up in their face. The fake one never wiggles" },
    dizzy = { cost = 20, cooldown = 24, target = "none", icon = "cached_rounded",
              description = "Turn everybody else's controls around for 4 seconds" },
    sneak = { cost = 20, cooldown = 20, target = "none", icon = "blur_on_rounded",
              description = "Run through walls, crates and bombs for 3 seconds" },
    throw = { cost = 25, cooldown = 20, target = "cell", icon = "sports_baseball_rounded",
              description = "Throw a bomb over the walls. Tap a spot, or an arrow" },
    swap  = { cost = 25, cooldown = 24, target = "none", icon = "swap_horiz_rounded",
              description = "Trade places with whoever is farthest away" },
    boom  = { cost = 30, cooldown = 24, target = "none", icon = "flash_on_rounded",
              description = "All bombs in the maze go off right now" },
    rain  = { super = true, target = "none", icon = "thunderstorm_rounded",
              description = "It rains bombs all over the maze, and only you have a shield" },
  },
}

local W, H = 11, 11
local ALL = W * H
local CELL = 10
local WIN, ROUNDS = 3, 5                    -- cups that win at once; most rounds
local FIRST, READY, OVER = 20, 11, 17       -- ticks: before round 1, before the others, after one
local FUSE, SHORT, FLY, FAR = 16, 10, 4, 4  -- a bomb; a thrown one; in the air; cells it flies with an arrow
local FLAME = 3                             -- ticks a flame burns
local SPEED, FLOAT = 5, 6                   -- tenths of a cell in a tick: a runner, a ghost
local REACH, BOMBS = 2, 2                   -- at the start of a round
local MOST_REACH, MOST_BOMBS, MOST_BOOTS = 5, 4, 2
local CLOSE, EVERY, LAST, STEP = 150, 40, 300, 4   -- the walls: ring 1, between rings, the inner ring cell by cell
local WARN = 17                             -- ticks a cell is marked before its wall falls
local HAUNT = 34                            -- ticks between two bombs of a ghost
local SNEAK, DIZZY, SHIELD = 20, 26, 40
local HEARTS = { 0, 3, 2, 2 }               -- a round, by number of players: two alone meet less trouble, but end sooner
local BLINK = 14                            -- ticks nothing can hurt somebody after a blast
local DX, DY = { 0, 1, 0, -1 }, { -1, 0, 1, 0 }    -- up, right, down, left
-- The maze is text, a letter a cell. Crates carry what is in them.
local FLOOR, STONE, WALL = 46, 35, 88       -- "." floor, "#" a block, "X" a wall that fell
local LOOT = { [102] = 1, [98] = 2, [115] = 3 }    -- "f" longer blast, "b" one more bomb, "s" faster; "c" nothing
local CORNER = { 1, ALL, W, ALL - W + 1 }

local function xy(c) return (c - 1) % W + 1, (c - 1) // W + 1 end
local function at(x, y) return (y - 1) * W + x end
local function inside(x, y) return x >= 1 and y >= 1 and x <= W and y <= H end
local function least(a, b) return a < b and a or b end
local function clamp(v, lo, hi) return v < lo and lo or v > hi and hi or v end
local function back(d) return (d + 1) % 4 + 1 end
local function far(c, d)
  local x, y = xy(c)
  local u, v = xy(d)
  return math.abs(x - u) + math.abs(y - v)
end

local function seat_of(s, uid)
  for i = 1, #s.players do
    if s.players[i] == uid then return i end
  end
  return nil
end

-- The next cell in a direction, or nil at the edge.
local function next_to(c, d)
  local x, y = xy(c)
  x, y = x + DX[d], y + DY[d]
  if inside(x, y) then return at(x, y) end
  return nil
end

-- The cell somebody counts as being in: from halfway on, the next one.
local function place(p)
  if p.q >= CELL // 2 then return next_to(p.c, p.d) end
  return p.c
end

-- Remembers what just happened, for the screen: everything of the last four ticks.
local function event(s, kind, e)
  s.n = s.n + 1
  e = e or {}
  e.kind, e.id, e.k = kind, s.n, s.k
  s.log[#s.log + 1] = e
  if #s.log > 24 then table.remove(s.log, 1) end
end

local function alive(s, but)
  local list = {}
  for i = 1, #s.p do
    if not s.p[i].out and i ~= but then list[#list + 1] = i end
  end
  return list
end

local function bomb_at(s, c)
  for _, b in ipairs(s.bombs) do
    if b.c == c and b.fly == 0 then return b end
  end
  return nil
end

-- ── a round ─────────────────────────────────────────────────────────────────

-- A new maze. All four quarters are the same, turned over, also what is in the
-- crates: no corner is better than another.
local function new_maze()
  local m, free = {}, {}
  for y = 1, 6 do
    for x = 1, 6 do
      local kind = "."
      if x % 2 == 0 and y % 2 == 0 then
        kind = "#"
      elseif x + y > 3 and (x + y == 4 or math.random(100) <= 66) then
        kind = "c"
        if x < 6 and y < 6 then free[#free + 1] = at(x, y) end
      end
      m[at(x, y)] = kind
    end
  end
  for _, kind in ipairs({ "f", "b", "s", "f", "b", "f" }) do
    if #free > 0 then m[table.remove(free, math.random(#free))] = kind end
  end
  local all = {}
  for y = 1, H do
    for x = 1, W do all[#all + 1] = m[at(least(x, W + 1 - x), least(y, H + 1 - y))] end
  end
  return table.concat(all)
end

local function start_round(s, ticks)
  s.phase, s.t, s.age = "ready", ticks, 0
  s.maze = new_maze()
  s.bombs, s.fire, s.items, s.fakes, s.bits, s.fell = {}, {}, {}, {}, {}, {}
  s.first = math.random(0, 7)                -- where the last ring starts to fall
  s.warp = s.warp + 1
  s.p = {}
  for i = 1, #s.players do
    -- Everybody moves on one corner a round.
    local c = CORNER[(i + s.round - 2) % 4 + 1]
    s.p[i] = { c = c, d = 0, q = 0, want = 0, goal = 0, look = c % W == 1 and 2 or 4, reach = REACH, bombs = BOMBS, boots = 0,
               out = s.gone[i], ko = -99, how = "", sneak = 0, dizzy = 0, safe = 0, wait = 0,
               hearts = HEARTS[#s.players], had = HEARTS[#s.players], blink = 0 }
  end
end

--   k      ticks so far                   t      ticks left in this phase
--   age    ticks this round is played     n      the last number used for an id
--   warp   goes up when everybody jumps to a new place
--   fire   { c, by, by2, k = burns until, ax } a cell
--   lived  ticks each player was alive in all rounds
function init(players)
  local s = { players = players, k = 0, n = 0, round = 1, warp = 0, log = {}, done = false,
              cups = {}, kos = {}, lost = {}, lived = {}, gone = {}, won = 0 }
  for i = 1, #players do s.cups[i], s.kos[i], s.lost[i], s.lived[i], s.gone[i] = 0, 0, 0, 0, false end
  start_round(s, FIRST)
  return s
end

-- When the wall falls on a cell, in ticks of the round. The block in the middle stays.
local RING5 = { at(5, 5), at(6, 5), at(7, 5), at(7, 6), at(7, 7), at(6, 7), at(5, 7), at(5, 6) }
local function falls_at(s, c)
  local x, y = xy(c)
  local ring = least(least(x, W + 1 - x), least(y, H + 1 - y))
  if ring <= 4 then return CLOSE + EVERY * (ring - 1) end
  for i = 1, 8 do
    if RING5[i] == c then return LAST + STEP * ((i - 1 + s.first) % 8) end
  end
  return 99999
end

-- ── running ─────────────────────────────────────────────────────────────────

-- Can this runner go from cell `c` in direction `d`? true, false, or "fire": not yet.
local function way(s, p, c, d)
  local to = next_to(c, d)
  if not to then return false end
  if p.out then return true end
  local m = string.byte(s.maze, to)
  if m == WALL or (p.sneak == 0 and (m ~= FLOOR or bomb_at(s, to))) then return false end
  if p.safe == 0 and p.blink == 0 then
    for _, f in ipairs(s.fire) do
      if f.c == to then return "fire" end
    end
  end
  return true
end

-- Turns round between two cells.
local function flip(p)
  if p.q > 0 then p.c, p.q, p.d = next_to(p.c, p.d), CELL - p.q, back(p.d) end
end

-- How far every cell is from `from`, for this runner. Two cells of one bomb are fine.
local function flood(s, p, from)
  local dist, todo, i = { [from] = 0 }, { from }, 1
  local shut = {}
  if p.sneak == 0 and not p.out then
    for _, b in ipairs(s.bombs) do
      if b.fly == 0 then shut[b.c] = true end
    end
  end
  while todo[i] do
    local c = todo[i]
    i = i + 1
    local x = (c - 1) % W
    local n = dist[c] + 1
    for d = 1, 4 do
      local to = d == 1 and c - W or d == 2 and (x < W - 1 and c + 1 or 0) or d == 3 and c + W or (x > 0 and c - 1 or 0)
      if to >= 1 and to <= ALL and not dist[to] then
        local m = string.byte(s.maze, to)
        if p.out or (m ~= WALL and (p.sneak > 0 or (m == FLOOR and not shut[to]))) then
          dist[to] = n
          todo[#todo + 1] = to
        end
      end
    end
  end
  return dist
end

local function walk(s, p)
  local left = p.out and FLOAT or SPEED + p.boots
  while left > 0 do
    if p.q == 0 then
      local go = 0
      if p.goal > 0 then
        if p.goal ~= p.c then
          local dist, best = flood(s, p, p.goal), nil
          for k = 0, 3 do
            -- Straight on first, so the way has few corners.
            local d = ((p.d > 0 and p.d or p.look) + k - 1) % 4 + 1
            local to = next_to(p.c, d)
            if to and dist[to] and way(s, p, p.c, d) and (not best or dist[to] < best) then best, go = dist[to], d end
          end
        end
        if go == 0 then p.goal = 0 end
      elseif p.want > 0 then
        if way(s, p, p.c, p.want) then go = p.want
        elseif p.d > 0 and way(s, p, p.c, p.d) then go = p.d
        else p.want = 0 end
      end
      p.d = go
      if go == 0 then return end
      p.look = go
      if way(s, p, p.c, go) == "fire" then
        p.d = 0
        return
      end
    end
    local m = least(left, CELL - p.q)
    p.q, left = p.q + m, left - m
    if p.q == CELL then p.c, p.q = next_to(p.c, p.d), 0 end
  end
end

-- Nobody stays in a wall: to the nearest floor, halfway steps end.
local function settle(s, p)
  local here = place(p)
  local ahead = p.q > 0 and next_to(p.c, p.d) or p.c
  if string.byte(s.maze, p.c) == FLOOR and string.byte(s.maze, ahead) == FLOOR then return end
  if string.byte(s.maze, here) ~= FLOOR then
    local best, near
    for c = 1, ALL do
      if string.byte(s.maze, c) == FLOOR then
        local n = far(c, here) * 2 + (bomb_at(s, c) and 5 or 0)
        if not near or n < near then best, near = c, n end
      end
    end
    here = best or here
  end
  p.c, p.q, p.d, p.want, p.goal = here, 0, 0, 0, 0
end

-- The floor nearest to a cell, for a bomb to land on.
local function landing(s, c)
  local best, near
  for i = 1, ALL do
    if string.byte(s.maze, i) == FLOOR and not bomb_at(s, i) then
      local n = far(i, c)
      if not near or n < near then best, near = i, n end
    end
  end
  return best
end

-- Taps: { d = 1..4 }, { stop = true }, { bomb = true }, or { x =, y = } on the maze.
function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if not seat then return nil, "not a player" end
  if s.phase == "over" then return s end          -- too late, no harm done
  local p = s.p[seat]
  if a.bomb == true then
    if s.phase ~= "play" then return s end
    -- A ghost over a block: its bomb rolls to the nearest floor.
    local c = p.out and landing(s, place(p)) or place(p)
    if bomb_at(s, c) then return s end            -- tapped twice, no harm done
    if string.byte(s.maze, c) ~= FLOOR then return nil, "no room for a bomb here" end
    if p.out then
      if p.wait > 0 then return nil, "your next bomb is not ready" end
      p.wait = HAUNT
    else
      local used = 0
      for _, b in ipairs(s.bombs) do
        if b.by == seat and not b.extra then used = used + 1 end
      end
      if used >= p.bombs then return nil, "no bombs left, wait for a bang" end
    end
    s.n = s.n + 1
    s.bombs[#s.bombs + 1] = { id = s.n, c = c, by = seat, r = p.out and 1 or p.reach, t = FUSE, fly = 0, extra = p.out }
    event(s, "drop", { seat = seat, c = c })
    return s
  end
  if a.stop == true then
    p.want, p.goal = 0, 0
    if p.q < CELL // 2 then flip(p) end
    return s
  end
  if type(a.x) == "number" and type(a.y) == "number" then
    local x, y = clamp(a.x // 1, 1, W), clamp(a.y // 1, 1, H)
    if p.dizzy > 0 then
      local u, v = xy(place(p))
      x, y = clamp(2 * u - x, 1, W), clamp(2 * v - y, 1, H)
    end
    -- The spot they can reach that is nearest to the finger.
    local to, dist = at(x, y), flood(s, p, place(p))
    local best, near = place(p), nil
    for c = 1, ALL do
      if dist[c] then
        local n = far(c, to) * 100 + dist[c]
        if not near or n < near then best, near = c, n end
      end
    end
    p.want, p.goal = 0, best
    if p.q > 0 then
      local from = flood(s, p, best)
      if (from[p.c] or 999) < (from[next_to(p.c, p.d)] or 999) then flip(p) end
    end
    return s
  end
  local d = a.d
  if d ~= 1 and d ~= 2 and d ~= 3 and d ~= 4 then return nil, "tap an arrow" end
  p.goal, p.want = 0, d
  if p.q > 0 then
    if d == back(p.d) then
      flip(p)
    elseif d ~= p.d and p.q <= CELL // 2 and way(s, p, p.c, d) and not way(s, p, next_to(p.c, p.d), d) then
      flip(p)                                     -- just past the corner: back into it
    end
  end
  return s
end

-- ── bangs ───────────────────────────────────────────────────────────────────

-- Every cell a bomb reaches: list of { cell, steps from the bomb, direction }.
local function reach_of(maze, c, r)
  local list = { { c, 0, 0 } }
  local x, y = xy(c)
  for d = 1, 4 do
    for n = 1, r do
      local u, v = x + DX[d] * n, y + DY[d] * n
      if not inside(u, v) then break end
      local to = at(u, v)
      local m = string.byte(maze, to)
      if m == STONE or m == WALL then break end
      list[#list + 1] = { to, n, d }
      if m ~= FLOOR then break end
    end
  end
  return list
end

-- All bombs that are due, and all they set off, in one moment.
local function explode(s)
  local on, todo = {}, {}                         -- on[cell] = bombs lying there
  for _, b in ipairs(s.bombs) do
    if b.fly == 0 then
      if b.t <= 0 then todo[#todo + 1] = b else on[b.c] = b end
    end
  end
  if #todo == 0 then return end
  local flame, crates, centres, i = {}, {}, {}, 1
  while todo[i] do
    local b = todo[i]
    i = i + 1
    b.t, b.dead = 0, true
    centres[#centres + 1] = { b.c, b.by, b.r }
    for _, r in ipairs(reach_of(s.maze, b.c, b.r)) do
      local c, ax = r[1], r[3] == 0 and 0 or r[3] % 2 == 0 and 2 or 1      -- ax: 1 up and down, 2 across, 0 both
      local f = flame[c]
      if not f then
        f = { c = c, by = b.by, by2 = b.by, k = s.k + FLAME, ax = ax, n = r[2], tip = r[2] == b.r }
        flame[c] = f
      else
        if f.ax ~= ax then f.ax = 0 end
        if b.by ~= f.by then f.by2 = b.by end
        f.tip = false
      end
      if string.byte(s.maze, c) ~= FLOOR then crates[c] = true end
      if on[c] and not on[c].dead then
        on[c].dead = true
        todo[#todo + 1] = on[c]
      end
    end
  end
  local function clear(list, gone)
    for k = #list, 1, -1 do
      if gone(list[k]) then table.remove(list, k) end
    end
  end
  clear(s.bombs, function(b) return b.dead end)
  clear(s.items, function(t) return flame[t.c] end)
  clear(s.fakes, function(t) return flame[t.c] end)
  clear(s.fire, function(f) return flame[f.c] end)
  local m, broke = nil, 0
  for c = 1, ALL do
    if flame[c] then s.fire[#s.fire + 1] = flame[c] end
    if crates[c] then
      m = m or { string.byte(s.maze, 1, -1) }
      local kind = LOOT[m[c]]
      m[c], broke = FLOOR, broke + 1
      s.n = s.n + 1
      s.bits[#s.bits + 1] = { id = s.n, c = c, k = s.k }
      if kind then s.items[#s.items + 1] = { id = s.n, c = c, kind = kind } end
    end
  end
  if m then
    for c = 1, ALL do m[c] = string.char(m[c]) end
    s.maze = table.concat(m)
  end
  event(s, "bang", { at = centres, broke = broke })
end

-- Out: the one who did it gets a knock-out for it.
local function knock(s, seat, how, by)
  local p = s.p[seat]
  p.out, p.ko, p.how, p.wait = true, s.k, how, HAUNT // 2
  s.lost[seat] = s.lost[seat] + p.hearts
  p.want, p.goal, p.sneak, p.dizzy, p.safe, p.blink, p.hearts = 0, 0, 0, 0, 0, 0, 0
  if by and by ~= seat then s.kos[by] = s.kos[by] + 1 end
  event(s, "out", { seat = seat, c = place(p), by = by or 0, how = how })
end

-- Caught in a blast: a heart is gone, and with the last one you are out.
local function burn(s, seat, by)
  local p = s.p[seat]
  if p.hearts <= 1 then return knock(s, seat, "fire", by) end
  p.hearts, p.blink = p.hearts - 1, BLINK
  s.lost[seat] = s.lost[seat] + 1
  event(s, "ouch", { seat = seat, c = place(p), by = by or 0, left = p.hearts })
end

local function close_walls(s)
  local m, some = nil, false
  for c = 1, ALL do
    if falls_at(s, c) == s.age then
      m = m or { string.byte(s.maze, 1, -1) }
      m[c], some = WALL, true
      s.fell[#s.fell + 1] = c
    end
  end
  if not some then
    if (s.age + WARN - CLOSE) % EVERY == 0 and s.age >= CLOSE - WARN and s.age < LAST - WARN then event(s, "warn") end
    return
  end
  for c = 1, ALL do m[c] = string.char(m[c]) end
  s.maze = table.concat(m)
  for _, list in ipairs({ s.bombs, s.items, s.fakes, s.fire }) do
    for i = #list, 1, -1 do
      if string.byte(s.maze, list[i].c) == WALL then table.remove(list, i) end
    end
  end
  event(s, "wall", { big = s.age < LAST })
  for seat, p in ipairs(s.p) do
    if not p.out then
      if string.byte(s.maze, place(p)) == WALL then
        knock(s, seat, "wall")
      elseif p.sneak == 0 then
        settle(s, p)
      end
    end
  end
end

local function end_round(s)
  local left = alive(s)
  s.won = left[1] or 0
  if s.won == 0 then
    local most, two = 0, false
    for seat, p in ipairs(s.p) do
      if p.ko == s.k and p.had > most then s.won, most, two = seat, p.had, false
      elseif p.ko == s.k and p.had == most then two = true end
    end
    if two then s.won = 0 end
  end
  if s.won > 0 then s.cups[s.won] = s.cups[s.won] + 1 end
  s.phase, s.t = "over", OVER
  s.bombs, s.fakes = {}, {}
  event(s, "round", { seat = s.won })
end

function tick(s)
  if s.done then return nil end
  s.k = s.k + 1
  for _, list in ipairs({ s.log, s.bits }) do
    for i = #list, 1, -1 do
      if list[i].k < s.k - 3 then table.remove(list, i) end
    end
  end
  for i = #s.fire, 1, -1 do
    if s.fire[i].k <= s.k then table.remove(s.fire, i) end
  end
  if s.phase ~= "play" then
    s.t = s.t - 1
    if s.t > 0 then return s end
    if s.phase == "ready" then
      s.phase = "play"
      event(s, "go")
    elseif s.round >= ROUNDS or (s.won > 0 and s.cups[s.won] >= WIN) then
      s.done = true
    else
      s.round = s.round + 1
      start_round(s, READY)
    end
    return s
  end

  s.age = s.age + 1
  for seat, p in ipairs(s.p) do
    if not s.gone[seat] and s.k - p.ko > 8 then walk(s, p) end
    if p.sneak == 1 and not p.out then
      p.sneak = 0
      settle(s, p)
    end
    for _, k in ipairs({ "sneak", "dizzy", "safe", "wait", "blink" }) do p[k] = math.max(0, p[k] - 1) end
    p.had = p.hearts                              -- before this tick
    if not p.out then s.lived[seat] = s.lived[seat] + 1 end
  end

  -- Power-ups, and those that are none.
  local taken = {}
  for seat, p in ipairs(s.p) do
    if not p.out then
      local c = place(p)
      for i, t in ipairs(s.items) do
        if t.c == c then
          taken[i] = true
          if t.kind == 1 then p.reach = least(MOST_REACH, p.reach + 1)
          elseif t.kind == 2 then p.bombs = least(MOST_BOMBS, p.bombs + 1)
          else p.boots = least(MOST_BOOTS, p.boots + 1) end
          event(s, "take", { seat = seat, c = c, what = t.kind })
        end
      end
      for i = #s.fakes, 1, -1 do
        local t = s.fakes[i]
        if t.c == c and t.by ~= seat then
          table.remove(s.fakes, i)
          s.bombs[#s.bombs + 1] = { id = t.id, c = c, by = t.by, r = 1, t = 0, fly = 0, extra = true }
          event(s, "fooled", { seat = seat, c = c })
        end
      end
    end
  end
  for i = #s.items, 1, -1 do
    if taken[i] then table.remove(s.items, i) end
  end

  for _, b in ipairs(s.bombs) do
    if b.fly > 0 then
      b.fly = b.fly - 1
    else
      b.t = b.t - 1
    end
  end
  explode(s)
  for seat, p in ipairs(s.p) do
    if not p.out and p.safe == 0 and p.blink == 0 then
      local c = place(p)
      for _, f in ipairs(s.fire) do
        if f.c == c then
          burn(s, seat, f.by ~= seat and f.by or f.by2)
          break
        end
      end
    end
  end
  close_walls(s)
  if #alive(s) < 2 then end_round(s) end
  return s
end

-- Gone for good. Their bombs stay in the maze.
function leave(s, uid)
  local seat = seat_of(s, uid)
  if not seat then return s end
  s.gone[seat] = true
  local p = s.p[seat]
  if not p.out then
    p.out, p.ko, p.how = true, s.k - 50, "left"
    event(s, "left", { seat = seat, c = place(p) })
    if s.phase == "play" and #alive(s) < 2 then end_round(s) end
  end
  return s
end

function outcome(s, ctx)
  if not s.done then return nil end
  local list = {}
  for i = 1, #s.players do
    if not s.gone[i] then list[#list + 1] = i end
  end
  local function better(a, b)
    if s.cups[a] ~= s.cups[b] then return s.cups[a] > s.cups[b] end
    if s.kos[a] ~= s.kos[b] then return s.kos[a] > s.kos[b] end
    if s.lost[a] ~= s.lost[b] then return s.lost[a] < s.lost[b] end
    return s.lived[a] > s.lived[b]
  end
  -- A full order, so every engine sorts the same way.
  table.sort(list, function(a, b) return better(a, b) or (not better(b, a) and a < b) end)
  local ranking, group = {}, {}
  for i, seat in ipairs(list) do
    if i > 1 and better(list[i - 1], seat) then
      ranking[#ranking + 1] = group
      group = {}
    end
    group[#group + 1] = s.players[seat]
  end
  ranking[#ranking + 1] = group
  for i, g in ipairs(ranking) do
    if #g == 1 then ranking[i] = g[1] end
  end
  if type(ranking[1]) == "table" then return { draw = true, message = "Nobody was better" } end
  local top, second = list[1], list[2]
  local cups = s.cups[top]
  local why = "The winner got " .. cups .. (cups == 1 and " cup" or " cups")
  if second and s.cups[second] == cups then
    if s.kos[second] ~= s.kos[top] then why = "Same cups, more knock-outs"
    elseif s.lost[second] ~= s.lost[top] then why = "Same cups, fewer hearts lost" else why = "Same cups, alive longer" end
  end
  return { winner = s.players[top], ranking = ranking, message = why }
end

-- ── cheats ──────────────────────────────────────────────────────────────────

-- Who cheats, or nil and why not now. Ghosts may.
local function cheater(s, ctx)
  local seat = seat_of(s, ctx.uid)
  if not seat then return nil, "not a player" end
  if s.phase == "ready" then return nil, "wait for go" end
  if s.phase ~= "play" then return nil, "wait for the next round" end
  return seat, s.p[seat]
end

local function uids(s, seats)
  local list = {}
  for i, seat in ipairs(seats) do list[i] = s.players[seat] end
  return list
end

function cheat_gift(s, a, ctx)
  local seat, p = cheater(s, ctx)
  if not seat then return nil, p end
  local c = place(p)
  if string.byte(s.maze, c) ~= FLOOR or bomb_at(s, c) then return nil, "not here, stand on free floor" end
  for _, list in ipairs({ s.items, s.fakes }) do
    for _, t in ipairs(list) do
      if t.c == c then return nil, "something is lying here already" end
    end
  end
  s.n = s.n + 1
  s.fakes[#s.fakes + 1] = { id = s.n, c = c, by = seat, kind = math.random(3) }
  event(s, "gift", { seat = seat, c = c })
  return s, { hit = {} }
end

function cheat_dizzy(s, a, ctx)
  local seat, p = cheater(s, ctx)
  if not seat then return nil, p end
  local hit = alive(s, seat)
  for _, i in ipairs(hit) do
    s.p[i].dizzy = DIZZY
  end
  event(s, "dizzy", { seat = seat, hit = hit })
  return s, { hit = uids(s, hit) }
end

function cheat_sneak(s, a, ctx)
  local seat, p = cheater(s, ctx)
  if not seat then return nil, p end
  if p.out then return nil, "ghosts can do that anyway" end
  p.sneak = SNEAK
  event(s, "sneak", { seat = seat })
  return s, { hit = {} }
end

function cheat_throw(s, a, ctx)
  local seat, p = cheater(s, ctx)
  if not seat then return nil, p end
  -- An arrow throws it that way, the BOMB button straight ahead.
  local d, x, y = a.bomb == true and p.look or a.d, a.x, a.y
  if d == 1 or d == 2 or d == 3 or d == 4 then
    x, y = xy(place(p))
    x, y = x + DX[d] * FAR, y + DY[d] * FAR
  end
  if type(x) ~= "number" or type(y) ~= "number" then return nil, "tap where it should land" end
  local c = landing(s, at(clamp(x // 1, 1, W), clamp(y // 1, 1, H)))
  if not c then return nil, "no room for a bomb" end
  s.n = s.n + 1
  s.bombs[#s.bombs + 1] = { id = s.n, c = c, by = seat, r = REACH, t = SHORT, fly = FLY, extra = true, from = place(p) }
  local hit = {}
  for _, i in ipairs(alive(s, seat)) do
    if far(place(s.p[i]), c) <= 2 then hit[#hit + 1] = i end
  end
  event(s, "throw", { seat = seat, c = c, bomb = s.n })
  return s, { hit = uids(s, hit) }
end

-- With whoever is farthest away. A ghost swaps the two that are farthest apart.
function cheat_swap(s, a, ctx)
  local seat, p = cheater(s, ctx)
  if not seat then return nil, p end
  local one, two, most = nil, nil, -1
  local all = alive(s)
  for _, i in ipairs(p.out and all or { seat }) do
    for _, j in ipairs(all) do
      local n = far(place(s.p[i]), place(s.p[j]))
      if i ~= j and n > most then one, two, most = i, j, n end
    end
  end
  if not one then return nil, "nobody to trade with" end
  local x, y = s.p[one], s.p[two]
  x.c, y.c, x.q, y.q, x.d, y.d = y.c, x.c, y.q, x.q, y.d, x.d
  x.want, y.want, x.goal, y.goal = 0, 0, 0, 0
  -- Somebody without the sneaking cheat may land in a wall.
  if x.sneak == 0 then settle(s, x) end
  if y.sneak == 0 then settle(s, y) end
  s.warp = s.warp + 1
  event(s, "swap", { seat = seat, one = one, two = two, c = place(x), c2 = place(y) })
  return s, { hit = uids(s, one == seat and { two } or { one, two }) }
end

function cheat_boom(s, a, ctx)
  local seat, p = cheater(s, ctx)
  if not seat then return nil, p end
  local near, some = {}, false
  for _, b in ipairs(s.bombs) do
    if b.fly == 0 then
      some = true
      b.t = least(b.t, 2)
      for _, r in ipairs(reach_of(s.maze, b.c, b.r)) do near[r[1]] = true end
    end
  end
  if not some then return nil, "no bombs in the maze" end
  local hit = {}
  for _, i in ipairs(alive(s, seat)) do
    if near[place(s.p[i])] then hit[#hit + 1] = i end
  end
  event(s, "boom", { seat = seat })
  return s, { hit = uids(s, hit) }
end

function cheat_rain(s, a, ctx)
  local seat, p = cheater(s, ctx)
  if not seat then return nil, p end
  local rivals, spots = alive(s, seat), {}
  for c = 1, ALL do
    if string.byte(s.maze, c) == FLOOR and not bomb_at(s, c) and falls_at(s, c) > s.age + FUSE then
      local near = false
      for _, i in ipairs(rivals) do near = near or far(place(s.p[i]), c) <= 1 end
      if not near then spots[#spots + 1] = c end
    end
  end
  if #spots == 0 then return nil, "no room for the rain" end
  for i = 1, least(9, 2 + #spots // 5) do
    local c = table.remove(spots, math.random(#spots))
    s.n = s.n + 1
    s.bombs[#s.bombs + 1] = { id = s.n, c = c, by = seat, r = REACH, t = FUSE - 2 + i % 4 * 2, fly = 3 + i % 3, extra = true, from = 0 }
  end
  if not p.out then p.safe = SHIELD end
  event(s, "rain", { seat = seat })
  return s, { hit = uids(s, rivals) }
end

-- ═══ the screen ═════════════════════════════════════════════════════════════

local C = { mint = "#98D8C8", dark = "#121212", coral = "#FF6B6B", sky = "#4FC3F7", yellow = "#FFD93D", white = "#FFFFFF",
            purple = "#B388FF", fire = "#FF7A2A", stone = "#A34A80", back = "#C77BA8",
            crate = "#FFA07A", plank = "#996049" }      -- crates are orange with a plank, walls are plain: nobody mixes them up
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E" }
local DEEP = { "#009399", "#99005C", "#998225", "#64881C" }     -- the same, darker: feet and hats
local LOOK = { { "local_fire_department_rounded", "#FFD93D", "LONGER BLAST!" }, { "add_circle_rounded", "#98D8C8", "ONE MORE BOMB!" },
               { "bolt_rounded", "#4FC3F7", "FASTER!" } }

local function text(data, size, weight, color, opts)
  opts = opts or {}
  return { type = "text", data = data, textAlign = opts.align, maxLines = 1, overflow = "ellipsis", style = "bodyMedium",
           copyWithStyle = { fontSize = size, fontWeight = weight, color = color, fontFamily = opts.family } }
end
local function box(child, color, radius, border, padding)
  return { type = "container", padding = padding, decoration = { color = color, borderRadius = radius, border = border }, child = child }
end
local function sized(w, h, child) return { type = "sizedBox", width = w, height = h, child = child } end
local function icon(name, size, color) return { type = "icon", icon = name, size = size, color = color } end
local function expanded(child, flex) return { type = "expanded", flex = flex, child = child } end

local function name_of(s, ctx, seat)
  if s.players[seat] == ctx.me then return "You" end
  return ctx.names[s.players[seat]] or "Player " .. seat
end

-- What a player is under right now, as an icon.
local function state_of(p)
  if p.out then return nil end
  return p.safe > 0 and "shield_rounded" or p.dizzy > 0 and "cached_rounded" or p.sneak > 0 and "blur_on_rounded" or nil
end

-- Everybody with their cups.
local function players_bar(s, ctx, me)
  local row = {}
  for seat, p in ipairs(s.p) do
    local gone = s.gone[seat]
    row[seat] = { seat = seat, name = name_of(s, ctx, seat), icon = state_of(p) or "emoji_events_rounded", value = gone and "left" or tostring(s.cups[seat]),
                  hearts = (p.out or gone) and 0 or p.hearts, of = HEARTS[#s.p], out = p.out or gone or false }
  end
  return { type = "seats", me = me, items = row }
end

-- ── the pad ─────────────────────────────────────────────────────────────────

local ARROW = { "keyboard_arrow_up_rounded", "keyboard_arrow_right_rounded", "keyboard_arrow_down_rounded", "keyboard_arrow_left_rounded" }
local PAD = 112

local function pad(s, me, live, aim)
  local p = s.p[me]
  local flip = p.dizzy > 0
  local plain = aim and C.coral or flip and C.purple or C.white
  local function arrow(spot, h)
    -- Dizzy: the arrows themselves turn round, so each still does what it shows.
    local d = flip and back(spot) or spot
    local on = live and p.want == d
    return { type = "padding", padding = 2, child = { type = "key", height = h, color = on and (p.out and C.back or SEAT[me]) or plain, onTap = live and { actionType = "move", data = { d = d } } or nil,
             child = { type = "motion", rotate = flip and 0.5 or 0, ms = 260, child = icon(ARROW[spot], 40, not live and "#FFFFFF@50" or on and me == 2 and not p.out and C.white or C.dark) } } }
  end
  -- Between up and down: stop.
  local stop = { type = "gestureDetector", onTap = live and not aim and { actionType = "move", data = { stop = true } } or nil, child = box(sized(nil, 14), "#5E1C48@0", 6) }

  -- The big button: how many bombs are left, or how long a ghost has to wait.
  local used = 0
  for _, b in ipairs(s.bombs) do
    if b.by == me and not b.extra then used = used + 1 end
  end
  local left = p.out and (p.wait == 0 and 1 or 0) or p.bombs - used
  local can = live and ((left > 0 or aim) and s.phase == "play" or s.phase == "ready")
  if can and s.phase == "play" and not aim and not p.out and string.byte(s.maze, place(p)) ~= FLOOR then can = false end
  local ready = can or not live and left > 0
  local words = can and C.dark or C.white
  local dots = {}
  for i = 1, p.out and 1 or p.bombs do
    dots[#dots + 1] = { type = "padding", padding = { left = 2, right = 2 }, child = box(sized(13, 13), i <= left and words or can and "#5B8278" or C.stone, 7) }
  end
  local power = {}
  for i, v in ipairs({ p.reach, p.bombs, p.boots + 1 }) do
    power[#power + 1] = { type = "row", mainAxisSize = "min", children = {
      icon(LOOK[i][1], 17, words), text(tostring(v), 17, "w800", words), sized(i < 3 and 8 or 0) } }
  end
  local face = { type = "column", mainAxisAlignment = "center", mainAxisSize = "min", children = {
    text(aim and "THROW" or p.out and "BOO!" or "BOMB", 26, "w800", words, { family = "Orbitron", align = "center" }),
    sized(nil, 5),
    aim and text("straight ahead", 17, "w700", words) or p.out and p.wait > 0 and text("ready in " .. math.ceil(p.wait * TICK / 1000), 17, "w700", words)
      or { type = "row", mainAxisSize = "min", mainAxisAlignment = "center", children = dots },
    (p.out or aim) and sized() or { type = "padding", padding = { top = 7 }, child = { type = "row", mainAxisSize = "min", children = power } },
  } }
  local button = { type = "key", height = PAD, color = aim and C.coral or C.mint, onTap = can and { actionType = "move", data = { bomb = true } } or nil, child = face }

  local function third(child) return expanded(child, 1) end
  return { type = "row", children = {
    expanded({ type = "row", children = {
      third(arrow(4, PAD)),
      third({ type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch", children = { arrow(1, 45), stop, arrow(3, 45) } }),
      third(arrow(2, PAD)),
    } }, 6),
    sized(6),
    expanded({ type = "padding", padding = 2, child = button }, 4),
  } }
end

-- ── the maze on screen ──────────────────────────────────────────────────────

-- One player, drawn from simple shapes. o: mood ("ok", "scared", "ko", "ghost"),
-- look = 1..4, step = -1, 0, 1, z, turn, k = scale, flat, opacity, edge, warp.
local function draw_player(add, id, seat, x, y, o)
  local a = (o.turn or 0) * 2 * math.pi
  local c, n = math.cos(a), math.sin(a)
  local k = o.k or 1
  local ghost, ko = o.mood == "ghost", o.mood == "ko"
  local wide, high = o.flat and 1.5 or 1, o.flat and 0.35 or 1
  local function put(name, px, py, w, h, color, shape, z, more)
    local p = more or {}
    px, py = px * wide * k, py * high * k
    p.id, p.x, p.y, p.w, p.h = id .. name, x + px * c - py * n, y + px * n + py * c, w * k * wide, h * k * high
    p.color, p.shape, p.z, p.opacity, p.warp = color, shape, o.z + z, o.opacity, o.warp
    p.rotate = (p.rotate or 0) + (o.turn or 0)
    p.enter, p.leave = "none", "none"
    add(p)
  end
  local body, deep = ghost and C.back or ko and "#33102A" or SEAT[seat], ghost and SEAT[seat] or ko and C.dark or DEEP[seat]
  if ghost then o.edge = SEAT[seat] end          -- a pale shade, its edge and hat still say who
  local step = o.step or 0
  if not ghost then
    put("f1", -0.21, 0.42 - math.max(0, step) * 0.13, 0.34, 0.24, deep, "circle", 0)
    put("f2", 0.21, 0.42 - math.max(0, -step) * 0.13, 0.34, 0.24, deep, "circle", 0)
  end
  -- A hat for everybody, so nobody has to tell colours apart.
  if seat == 1 then
    put("h1", 0, -0.55, 0.09, 0.3, deep, "box", 1)
    put("h2", 0, -0.72, 0.24, 0.24, C.white, "circle", 4)
  elseif seat == 2 then
    put("h1", -0.32, -0.42, 0.36, 0.4, deep, "triangle", 1, { rotate = -0.08 })
    put("h2", 0.32, -0.42, 0.36, 0.4, deep, "triangle", 1, { rotate = 0.08 })
  elseif seat == 3 then
    put("h1", 0, -0.62, 0.5, 0.56, "#FF6B6B", "triangle", 4)
    put("h2", 0, -0.86, 0.18, 0.18, C.white, "circle", 5)
  else
    put("h1", -0.16, -0.58, 0.34, 0.18, deep, "circle", 1, { rotate = 0.1 })
    put("h2", 0.16, -0.62, 0.34, 0.18, deep, "circle", 1, { rotate = -0.12 })
  end
  put("b", 0, 0, 1, 0.96, body, "circle", 2, { edge = o.edge or ko and SEAT[seat], border = 0.08, bump = o.bump })
  local dx, dy = 0, 0.02
  if o.look and not ko then dx, dy = DX[o.look] * 0.1, DY[o.look] * 0.1 end
  if ko then
    put("e1", -0.2, -0.06, 0.5, 0.5, C.white, "none", 5, { text = "X", ink = C.white })
    put("e2", 0.2, -0.06, 0.5, 0.5, C.white, "none", 5, { text = "X", ink = C.white })
    return
  end
  local big = o.mood == "scared" and 1.25 or 1
  for i = -1, 1, 2 do
    local e = i < 0 and "1" or "2"
    if o.look ~= 1 or ghost then
      put("e" .. e, i * 0.19 + dx, -0.08 + dy, 0.3 * big, (o.blink and 0.06 or 0.36) * big, C.white, "circle", 5)
      put("p" .. e, i * 0.19 + dx * 1.7, -0.08 + dy * 1.8, 0.15, o.blink and 0.02 or 0.18, C.dark, "circle", 6)
    else
      -- Seen from behind: only the edges of the eyes.
      put("e" .. e, i * 0.24, -0.3, 0.24, 0.16, C.white, "circle", 5)
      put("p" .. e, i * 0.24, -0.34, 0.12, 0.08, C.dark, "circle", 6)
    end
  end
end

local function power_up(add, id, x, y, kind, wiggle, from_crate)
  add({ id = id, x = x, y = y, size = 0.88, z = 6, radius = 0.24, color = LOOK[kind][2], icon = LOOK[kind][1], ink = C.dark, pulse = wiggle, edge = C.dark, border = 0.07 })
end

local function draw_bomb(s, add, b)
  local x, y = xy(b.c)
  local id = "b" .. b.id
  local small = b.r == 1 and 0.78 or 1
  local late = b.fly == 0 and b.t <= 6
  -- It breathes, faster and bigger towards the end.
  local swell = b.fly > 0 and 1 or late and (b.t % 2 == 0 and 1.2 or 0.98) + (6 - b.t) * 0.03 or b.t % 4 < 2 and 1.07 or 0.95
  local k = small * swell
  local from, style, ms, arc
  if b.fly > 0 then
    if b.from == 0 then
      from, style, ms = { x = x, y = y - 9 }, "drop", b.fly * TICK
    elseif b.from then
      local u, v = xy(b.from)
      from, style, ms, arc = { x = u, y = v }, "hop", b.fly * TICK, 2.2
    end
  end
  local function put(name, px, py, w, h, color, shape, z, more)
    local p = more or {}
    p.id, p.x, p.y, p.w, p.h, p.color, p.shape, p.z = id .. name, x + px * small, y + py * small, w * k, h * k, color, shape, (b.fly > 0 and 60 or 12) + z
    p.style, p.ms, p.arc = style, ms, arc
    if from then p.from = { x = from.x + px * small, y = from.y + py * small } end
    p.leave = "none"
    if not from then p.enter = name == "" and "pop" or "none" end
    add(p)
  end
  if b.fly > 0 then
    add({ id = id .. "t", x = x, y = y, size = 1.1, z = 3, shape = "ring", color = C.coral, pulse = true, enter = "grow" })
  end
  local hot = late and b.t % 2 == 0
  put("n", 0.22, -0.34, 0.24, 0.22, C.back, "box", 0, { rotate = 0.1, edge = C.dark, border = 0.14 })
  put("", 0, 0.04, 0.9, 0.9, hot and C.fire or C.dark, "circle", 1, { edge = SEAT[b.by], border = 0.1 })
  put("l", -0.16, -0.02, 0.22, 0.11, hot and C.dark or "#FFBC94", "box", 2, { rotate = 0.07, radius = 0.4 })
  put("r", 0.16, -0.02, 0.22, 0.11, hot and C.dark or "#FFBC94", "box", 2, { rotate = -0.07, radius = 0.4 })
  put("m", 0, 0.2, 0.26, 0.08, hot and C.dark or "#FFBC94", "box", 2, { radius = 0.4 })
  put("s", 0.34, -0.46, late and 0.6 or 0.46, late and 0.6 or 0.46, C.yellow, "star", 3, { spin = 1 })
end

-- The words, sounds and sparks of what just happened. Every id plays once.
local function effects_of(s, ctx, e, me, list)
  local n = 0
  local function fx(t)
    n = n + 1
    t.id = "e" .. e.id .. "." .. n
    if t.text then
      local half = clamp(string.len(t.text) * (t.size or 1) * 0.36, 0, W / 2)
      t.at.x, t.at.y = clamp(t.at.x, 0.5 + half, W + 0.5 - half), clamp(t.at.y, 1.6, H)
    end
    list[#list + 1] = t
  end
  local function spot(c, up)
    local x, y = xy(c)
    return { x = x, y = y - (up or 0) }
  end
  local k, mine = e.kind, e.seat == me
  local who = e.seat and "u" .. e.seat .. "b"
  local middle = { x = 6, y = 6 }
  if k == "go" then
    fx({ fx = "text", at = middle, text = "GO!", color = C.mint, size = 3, ms = 500, sound = "go", buzz = "medium" })
  elseif k == "drop" then
    fx({ fx = "smoke", at = spot(e.c, -0.3), size = 0.8, sound = mine and "place" or false, buzz = mine and "light" or false })
  elseif k == "bang" then
    local close = false
    local x, y = xy(place(s.p[me]))
    for i, b in ipairs(e.at) do
      local u, v = xy(b[1])
      close = close or math.abs(u - x) + math.abs(v - y) <= 4
      if i <= 6 then
        fx({ fx = "explode", at = { x = u, y = v }, size = 1.7, power = i == 1 and 0.7 or 0.25, count = i <= 2 and 24 or 10, delay = (i - 1) * 45,
             sound = i <= 3 and "explode" or false, buzz = i == 1 and (close and "heavy" or "light") or false })
      end
      if i <= 2 then fx({ fx = "shockwave", at = { x = u, y = v }, size = 2.5 + b[3], color = C.fire }) end
    end
    if #e.at >= 3 then
      fx({ fx = "flash", color = C.fire, power = 0.5 })
      fx({ fx = "shake", power = 1.2 })
      fx({ fx = "text", at = spot(e.at[1][1], 1.2), text = #e.at .. " IN A CHAIN!", color = C.yellow, size = 1.1, ms = 900, delay = 90 })
    elseif close then
      fx({ fx = "shake", power = 0.6 })
    end
  elseif k == "take" then
    fx({ fx = "sparks", at = spot(e.c), color = LOOK[e.what][2], size = 1.2, count = 14, sound = mine and "coin" or false, buzz = mine and "light" or false })
    if mine then fx({ fx = "text", at = spot(e.c, 1), text = LOOK[e.what][3], color = C.white, size = 0.85, ms = 700 }) end
  elseif k == "fooled" then
    fx({ fx = "confetti", at = spot(e.c), count = 24 })
    fx({ fx = "text", at = spot(e.c, 1.1), text = mine and "IT WAS A FAKE!" or "FAKE!", color = C.purple, size = 1.2, ms = 1200, sound = "steal" })
  elseif k == "out" then
    fx({ fx = "stop", ms = 130 })
    fx({ fx = "hit", at = spot(e.c), size = 2.4, power = 1.3, color = SEAT[e.seat], buzz = mine and "heavy" or "medium" })
    fx({ fx = "burst", at = spot(e.c), size = 2.4, count = 36, color = SEAT[e.seat], sound = "slash" })
    if mine then
      fx({ fx = "flash", color = C.coral, power = 0.9 })
      fx({ fx = "shake", power = 1.6 })
    end
    local name = string.upper(string.sub(ctx.names[s.players[e.seat]] or "PLAYER", 1, 10))
    fx({ fx = "text", at = spot(e.c, 1.3), text = mine and (e.how == "wall" and "SQUASHED!" or "YOU ARE OUT!") or name .. (e.how == "wall" and " IS FLAT!" or " IS OUT!"),
         color = mine and C.coral or C.white, size = mine and 1.4 or 0.9, ms = mine and 1200 or 700, delay = 120, low = not mine })
    if e.by == me and not mine then fx({ fx = "text", at = spot(e.c, 2.7), text = "GOT THEM!", color = C.yellow, size = 1.2, ms = 1200, delay = 260, sound = "coin" }) end
  elseif k == "ouch" then
    fx({ fx = "stop", ms = 90 })
    fx({ fx = "hit", at = spot(e.c), size = 2, power = 1, color = SEAT[e.seat], buzz = mine and "heavy" or false })
    fx({ fx = "smoke", at = { sprite = who }, size = 1.5, delay = 150 })
    if mine then
      fx({ fx = "flash", color = C.coral, power = 0.7 })
      fx({ fx = "shake", power = 1.2 })
    end
    fx({ fx = "text", at = spot(e.c, 1.2), text = mine and "OUCH! " .. e.left .. (e.left == 1 and " HEART LEFT" or " HEARTS LEFT") or e.by == me and "GOT THEM!" or "OUCH!", color = mine and C.coral or e.by == me and C.yellow or C.white,
         size = mine and 1 or 0.9, ms = mine and 1000 or 700, delay = 60, low = not mine and e.by ~= me })
  elseif k == "warn" then
    fx({ fx = "text", at = middle, text = "WALLS CLOSE IN!", color = C.coral, size = 1.2, ms = 1000, sound = "zap", buzz = "medium" })
  elseif k == "wall" then
    fx({ fx = "shake", power = e.big and 1.3 or 0.5, delay = 230, sound = "hit", buzz = e.big and "heavy" or "medium" })
    for i, c in ipairs(s.fell) do
      if i > #s.fell - 40 and i % (e.big and 7 or 1) == 0 and (e.big or i == #s.fell) then fx({ fx = "smoke", at = spot(c), size = 1.3, delay = 230 }) end
    end
  elseif k == "gift" and mine then
    fx({ fx = "sparks", at = spot(e.c), color = C.purple, size = 1.4, count = 16, sound = "whoosh" })
    fx({ fx = "text", at = spot(e.c, 1), text = "NOW WALK AWAY...", color = C.purple, size = 0.85, ms = 1200 })
  elseif k == "dizzy" then
    for _, i in ipairs(e.hit) do
      fx({ fx = "shockwave", at = { sprite = "u" .. i .. "b" }, color = C.purple, size = 2.4, sound = i == me and "zap" or false, buzz = i == me and "heavy" or false })
      if i == me then fx({ fx = "text", at = spot(place(s.p[me]), 1), text = "WRONG WAY ROUND!", color = C.purple, size = 0.95, ms = 1300 }) end
    end
    if mine then fx({ sound = "zap" }) end
  elseif k == "sneak" then
    fx({ fx = "shockwave", at = { sprite = who }, color = C.white, size = 2.2, sound = "whoosh", buzz = mine and "medium" or false })
    fx({ fx = "smoke", at = { sprite = who }, size = 1.4 })
  elseif k == "throw" then
    fx({ sound = "whoosh", buzz = mine and "medium" or false })
    fx({ fx = "shockwave", land = "b" .. e.bomb, at = spot(e.c), color = C.coral, size = 1.8, sound = "place" })
  elseif k == "swap" then
    fx({ fx = "lightning", at = spot(e.c), to = spot(e.c2), color = C.sky, ms = 350, size = 1.3, sound = "zap", buzz = "medium" })
    for i, c in ipairs({ e.c, e.c2 }) do
      local seat = i == 1 and e.one or e.two
      fx({ fx = "shockwave", at = spot(c), color = SEAT[seat], size = 2.8 })
      if seat == me then fx({ fx = "text", at = spot(c, 1.1), text = "YOU ARE HERE!", color = C.sky, size = 1, ms = 1100 }) end
    end
  elseif k == "boom" then
    fx({ fx = "flash", color = C.yellow, power = 0.6, sound = "fire", buzz = "heavy" })
    fx({ fx = "text", at = middle, text = "ALL AT ONCE!", color = C.yellow, size = 1.4, ms = 800 })
  elseif k == "rain" then
    fx({ fx = "text", at = middle, text = "BOMB RAIN!", color = C.purple, size = 1.8, ms = 1300, sound = "fire", buzz = "heavy" })
    fx({ fx = "shake", power = 1, delay = 480, sound = "hit" })
  elseif k == "left" then
    fx({ fx = "smoke", at = spot(e.c), size = 2, sound = "whoosh" })
  elseif k == "round" then
    if e.seat == 0 then
      fx({ fx = "text", at = middle, text = "NOBODY LEFT!", color = C.white, size = 1.5, ms = 1500, delay = 700 })
    else
      fx({ fx = "confetti", at = spot(place(s.p[e.seat]), 0.5), count = 60, delay = 650 })
      fx({ fx = "text", at = middle, text = mine and "YOU GET THE CUP!" or string.upper(string.sub(ctx.names[s.players[e.seat]] or "PLAYER", 1, 10)) .. " WINS!",
           color = C.yellow, size = 1.25, ms = 1500, delay = 750, sound = "go" })
      fx({ fx = "coins", at = { sprite = who }, to = { anchor = "seat" .. e.seat }, count = 5, delay = 900 })
    end
  end
end

local function banner(add, title, line)
  add({ id = "banner", x = 6, y = 6, w = 9.6, h = 2.9, z = 200, shape = "none", style = "snap", leave = "fade",
    child = { type = "fittedBox", child = sized(300, 90, box({ type = "column", mainAxisAlignment = "center", children = {
      text(title, 20, "w800", C.dark, { family = "Orbitron", align = "center" }), sized(nil, 4),
      text(line, 18, "w700", C.dark, { align = "center" }) } }, C.white, 14, { color = C.dark, width = 3 }, { left = 6, right = 6 })) } })
end

local function maze(s, ctx, me, live)
  local items, list = {}, {}
  local function add(t) items[#items + 1] = t end
  local playing = s.phase == "play"

  -- Blocks and crates.
  for c = 1, ALL do
    local m = string.byte(s.maze, c)
    if m ~= FLOOR and m ~= WALL then
      local x, y = xy(c)
      if m == STONE then
        add({ id = "K" .. c, x = x, y = y, size = 0.96, z = 8, color = C.stone, radius = 0.18, edge = C.dark, border = 0.06 })
      else
        local id = "c" .. s.round .. "." .. c
        add({ id = id, x = x, y = y, size = 0.96, z = 8, color = C.crate, radius = 0.18, edge = C.dark, border = 0.06 })
        add({ id = id .. "p", x = x, y = y, w = 0.66, h = 0.12, z = 9, color = C.plank, rotate = (c % 2 == 0) and 0.125 or -0.125, radius = 0.5 })
      end
    end
  end
  for i, c in ipairs(s.fell) do
    local x, y = xy(c)
    local wait = (x + y) % 4 * 30
    local z = s.age - falls_at(s, c) < 3 and 44 or 6      -- over everybody while it falls, then part of the maze
    add({ id = "X" .. c, x = x, y = y, size = 1, z = z + 1, color = C.stone, edge = C.dark, border = 0.06, radius = 0.12, from = { x = x, y = y - 8 }, style = "drop", ms = 210, delay = wait })
  end

  -- Where it gets dangerous: walls about to fall, and what bombs will reach.
  local danger = {}
  if playing then
    for c = 1, ALL do
      local n = falls_at(s, c) - s.age
      if n > 0 and n <= WARN and string.byte(s.maze, c) ~= WALL then
        local x, y = xy(c)
        add({ id = "w" .. c, x = x, y = y, size = 1, z = 10, radius = 0, color = (n % 4 < 2 or n < 5) and "#FF6B6B@50" or "#FF6B6B@20", edge = C.coral, border = 0.07, enter = "none", leave = "none" })
      end
    end
  end
  -- A bomb goes off with the first one that reaches it.
  local due, reach = {}, {}
  for i, b in ipairs(s.bombs) do due[i], reach[i] = b.fly + b.t, reach_of(s.maze, b.c, b.r) end
  for _ = 1, 3 do
    local on = {}
    for i, b in ipairs(s.bombs) do on[b.c] = i end
    for i = 1, #s.bombs do
      for _, r in ipairs(reach[i]) do
        local j = on[r[1]]
        if j and s.bombs[j].fly == 0 and due[i] < due[j] then due[j] = due[i] end
      end
    end
  end
  for i = 1, #s.bombs do
    for _, r in ipairs(reach[i]) do
      if not danger[r[1]] or due[i] < danger[r[1]] then danger[r[1]] = due[i] end
    end
  end
  for c, n in pairs(danger) do
    if string.byte(s.maze, c) == FLOOR then
      local x, y = xy(c)
      local soon = n <= 7
      add({ id = "d" .. c, x = x, y = y, size = 0.94, z = 2, radius = 0.16, color = soon and (n % 2 == 0 and C.fire or "#994919") or "#4B3020", enter = "fade", leave = "none" })
    end
  end

  for _, t in ipairs(s.items) do
    local x, y = xy(t.c)
    power_up(add, "i" .. t.id, x, y, t.kind, true)
  end
  for _, t in ipairs(s.fakes) do
    local x, y = xy(t.c)
    power_up(add, "i" .. t.id, x, y, t.kind, false)
    if t.by == me then add({ id = "i" .. t.id .. "m", x = x + 0.32, y = y - 0.34, size = 0.5, z = 7, shape = "circle", color = C.purple, icon = "dangerous_rounded", ink = C.white }) end
  end
  for _, b in ipairs(s.bombs) do draw_bomb(s, add, b) end

  -- Fire runs out from the bomb.
  for _, f in ipairs(s.fire) do
    local x, y = xy(f.c)
    local id, wait = "f" .. f.k .. "." .. f.c, f.n * 28
    local old = f.k - s.k
    local thick = old >= 3 and 0.92 or old == 2 and 0.8 or 0.55
    local function layer(name, size, color, z)
      local w, h = f.ax == 1 and size or 1.06, f.ax == 2 and size or 1.06
      if f.ax == 0 then w, h = 1.06, 1.06 end
      if f.ax == 0 and name ~= "o" then w, h = size * 1.25, size * 1.25 end
      add({ id = id .. name, x = x, y = y, w = w, h = h, z = 16 + z, shape = (f.tip or f.ax == 0 and name ~= "o") and "circle" or "box", radius = f.ax == 0 and 0.3 or 0, color = color,
            enter = "grow", leave = "fade", delay = wait })
    end
    layer("o", thick, C.fire, 0)
    layer("y", thick * 0.5, C.yellow, 1)
  end
  -- A crate in pieces.
  for _, b in ipairs(s.bits) do
    local x, y = xy(b.c)
    for i = 1, 4 do
      local u, v = x + (i % 2 == 0 and 0.95 or -0.95) + (b.id + i) % 3 * 0.12, y + (i <= 2 and -0.75 or 0.6)
      add({ id = "q" .. b.id .. "." .. i, x = u, y = v, w = 0.44, h = 0.22, z = 19, color = i % 2 == 0 and C.crate or C.plank, edge = C.dark, border = 0.12, radius = 0.15, from = { x = x, y = y },
            arc = 0.7, ms = 430, spin = i % 2 == 0 and 1.6 or -1.6, leave = "fade" })
    end
  end

  -- Where I am going.
  local my = s.p[me]
  if live and my.goal > 0 and my.goal ~= my.c then
    local x, y = xy(my.goal)
    add({ id = "goal" .. my.goal, x = x, y = y, size = 0.8, z = 11, shape = "ring", color = C.white, pulse = true })
  end

  for seat, p in ipairs(s.p) do
    local x, y = xy(p.c)
    if p.q > 0 then x, y = x + DX[p.d] * p.q / CELL, y + DY[p.d] * p.q / CELL end
    local mine, since = seat == me, s.k - p.ko
    local walks = playing and p.d > 0
    local z = 20 + y * 1.5
    if ctx.arming and not mine and not p.out then add({ id = "aim" .. seat, x = x, y = y, size = 1.7, z = 47, shape = "ring", color = C.coral, pulse = true, warp = s.warp }) end
    local id = "u" .. seat
    if s.gone[seat] then
      -- Nothing: they are not coming back.
    elseif p.out and since < 9 and p.how == "fire" then
      -- Thrown up by the blast, head over heels, big in front of the maze, and down again.
      local side = x < 6 and 1 or -1
      local up = since * 0.95 - since * since * 0.12
      draw_player(add, id, seat, x + side * since * 0.28, math.max(1.3, y - up * 1.1), { mood = "ko", z = 70 + seat * 8, turn = side * since * 0.17, k = 1 + 1.1 * math.sin(math.min(since, 8) / 8 * math.pi),
        opacity = since >= 8 and 0 or 1, warp = s.warp })
    elseif p.out and since < 9 and p.how == "wall" then
      draw_player(add, id, seat, x, y + (since > 1 and 0.2 or 0), { mood = "ko", z = 70 + seat * 8, flat = since > 1, k = since > 1 and 1.25 or 1, opacity = since >= 8 and 0 or 1, warp = s.warp })
    elseif p.out then
      draw_player(add, id, seat, x, y + math.sin(s.k * 0.45 + seat) * 0.12, { mood = "ghost", z = 50 + seat * 8, look = p.look, k = 0.9, opacity = mine and 0.95 or 0.85, warp = s.warp, blink = (s.k + seat * 7) % 23 == 0 })
      if mine then add({ id = "me", x = x, y = y, size = 1.35, z = 49, shape = "ring", color = "#FFFFFF@60", warp = s.warp }) end
    else
      local won = s.phase == "over" and s.won == seat
      local step = walks and (s.k % 2 == 0 and 1 or -1) or 0
      local lift = won and s.k % 4 < 2 and 0.35 or walks and s.k % 2 == 0 and 0.05 or 0
      add({ id = id .. "z", x = x, y = y + 0.42, w = 0.86, h = 0.3, z = 17, shape = "circle", color = "#000000@38", warp = s.warp, enter = "none", leave = "none" })
      if mine then
        add({ id = "me", x = x, y = y + 0.1, size = playing and 1.42 or 1.7, z = 17, shape = "circle", color = "#FFFFFF@26", edge = C.white, border = 0.07, pulse = true, warp = s.warp })
        local up = y < 1.5 and -1 or 1           -- no room above the top row
        add({ id = "mark", x = x, y = y - up * (1.12 + (s.k % 6 < 3 and 0.1 or 0)), w = 0.46, h = 0.4, z = 48, shape = "triangle", rotate = up > 0 and 0.5 or 0, color = C.white, edge = C.dark, border = 0.1, warp = s.warp })
      end
      local d = danger[place(p)]
      draw_player(add, id, seat, x, y - lift, { mood = p.blink >= 9 and "ko" or d and d <= 7 and "scared" or "ok", look = won and 3 or p.look, step = step, z = z, turn = walks and step * 0.022 or 0,
        edge = C.dark, opacity = p.sneak > 0 and (p.sneak <= 6 and s.k % 2 == 0 and 0.85 or 0.45) or p.blink > 0 and p.blink < 9 and s.k % 2 == 0 and 0.35 or 1, warp = s.warp, k = 1.06,
        blink = (s.k + seat * 7) % 23 == 0 })
      if p.safe > 0 then add({ id = id .. "S", x = x, y = y, size = 1.6, z = z + 8, shape = "circle", color = "#4FC3F7@35", edge = C.sky, border = 0.06, pulse = true, warp = s.warp, enter = "grow" }) end
      if p.dizzy > 0 then
        for i = 1, 3 do
          local a = (s.k * 0.13 + i / 3) * 2 * math.pi
          add({ id = id .. "D" .. i, x = x + 0.55 * math.cos(a), y = y - 0.62 + 0.16 * math.sin(a), size = 0.32, z = z + 8, shape = "star", color = C.purple, warp = s.warp })
        end
      end
    end
  end

  if s.phase == "over" and s.won > 0 and not s.gone[s.won] then
    local x, y = xy(place(s.p[s.won]))
    add({ id = "cup", x = x, y = y - (s.k % 4 < 2 and 1.5 or 1.15), size = 1.4, z = 99, shape = "none", icon = "emoji_events_rounded", color = C.yellow, pulse = true, leave = "fade" })
  end

  if s.phase == "ready" and s.t > 4 then
    if s.round == 1 then banner(add, "LAST ONE LEFT WINS", "Arrows or a tap: run. Button: bomb.")
    else banner(add, "ROUND " .. s.round, "First to " .. WIN .. " cups") end
  end

  for _, e in ipairs(s.log) do effects_of(s, ctx, e, me, list) end
  -- Two words at a time, one under the other, never on top.
  local words, i = {}, 1
  while list[i] do
    local t = list[i]
    if t.text and (#words >= 3 or (t.low and #words >= 1)) then
      table.remove(list, i)
    else
      if t.text then
        for _ = 1, #words do
          for _, w in ipairs(words) do
            if math.abs(w.at.y - t.at.y) < 1.2 then t.at.y = w.at.y + (w.at.y > H - 1.5 and -1.3 or 1.3) end
          end
        end
        words[#words + 1] = t
      end
      t.low = nil
      i = i + 1
    end
  end
  -- Bombs tick, the late ones for everybody to hear.
  if playing then
    local late = false
    for i = 1, #s.bombs do late = late or due[i] <= 6 end
    if late and s.k % 2 == 0 then list[#list + 1] = { id = "t" .. s.k, sound = "tick" } end
  end

  local taps = live and { actionType = "move", data = { go = true } } or nil
  return { type = "sprites", cols = W, rows = H, flow = TICK,
    grid = { color = "#33102A", color2 = "#3B1430", gap = 0, radius = 0 },
    each = { shape = "box", enter = "none", leave = "none" },
    items = items, effects = list, onTap = taps, label = ctx.arming and "Tap where the bomb should land" or "Bomb Maze" }
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s, ctx)
  local me = seat_of(s, ctx.me) or 1
  local live = not result and s.players[me] == ctx.me and not s.gone[me]
  -- Between the rounds nothing can be thrown: no tap, so the app ends the aim.
  if ctx.arming and s.phase ~= "play" then live = false end
  local mark = ctx.arming and C.coral
  if s.phase == "play" and s.age > CLOSE - WARN then mark = mark or C.coral end
  local frame = box(maze(s, ctx, me, live), "#5E1C48", 14, mark and { color = mark, width = 4 } or nil, 8)
  return { type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch", children = {
    players_bar(s, ctx, me), frame, pad(s, me, live, ctx.arming == "throw"),
  } }
end

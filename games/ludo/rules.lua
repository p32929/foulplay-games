-- Ludo for 2 to 4, made short for a phone: two pieces each, one already on its
-- first star, and a 6 on the second try at the latest when nothing can move.
--
-- DOUBLE TIME: after a fixed number of rolls (see DOUBLE) every roll counts
-- double, and later three times (TRIPLE), until somebody has both pieces home.
-- After LAST_SECONDS everybody rolls once more and the furthest wins: rivals who
-- cheat all the time could throw each other back for ever.
-- (`limit` is only there so that no match can go on for ever; if everybody is
-- asleep, the server ends a match with a clock after 10 minutes.)
--
-- Once a second the clock looks whether somebody is asleep: after 20 seconds
-- their turn goes on to the next one, after two of those in a row they get only
-- 5. They do not move, so nobody wins in their sleep.
--
-- Where a piece is: 0 = in its yard, 1 to 51 = on the road (1 is its own start
-- cell), 52 to 56 = its home lane, 57 = home. The road has 52 cells, 0 to 51,
-- and corner c starts at cell (c - 1) * 13. Corners go clockwise; everybody sees
-- their own corner at the bottom left, so `view` turns the board.
--
-- A move is { roll = true } or { piece = 1..2 }.

manifest = {
  -- For `foulplay check --full`: in my own turn both loaded dice roll at once, on the table.
  check = { shown = { load = "turn" } },
  tick = 1000,
  -- Fewer coins than usual: every cheat makes a match longer, and longer matches
  -- would pay for more cheats.
  rewards = { meter_cheat = 34, meter_hit = 6, max_coins = 40 },
  cheats = {
    load   = { secret = true, cost = 25, cooldown = 7, target = "number",
               icon = "casino_rounded", description = "Pick the number you roll" },
    sneak  = { cost = 20, cooldown = 6, target = "cell",
               icon = "directions_run_rounded", description = "Move your piece 1 or 2 cells, even on their turn. Land on a rival to knock it out" },
    shove  = { cost = 25, cooldown = 7, target = "piece",
               icon = "back_hand_rounded", description = "Push a rival's piece back 6 cells" },
    steal  = { cost = 30, cooldown = 8, target = "none",
               icon = "front_hand_rounded", description = "Grab the die. It is your turn now, not theirs" },
    trap   = { secret = true, cost = 20, cooldown = 6, target = "cell",
               icon = "crisis_alert_rounded", description = "Hide a trap on the road. The next rival who reaches it flies back 6 cells" },
    swap   = { cost = 40, cooldown = 9, target = "piece",
               icon = "swap_horiz_rounded", description = "Trade places with a rival's piece that is further on" },
    flip   = { super = true, target = "none",
               icon = "table_restaurant_rounded", description = "Flip the table! Every rival piece on the road falls half way back" },
  },
}

-- ═══ RULES ══════════════════════════════════════════════════════════════════

local PIECES, ROAD, GOAL = 2, 51, 57
local FIRST = 9                             -- where the first piece starts: a star
local LIMIT_EACH = 60                       -- rolls for each player before the furthest wins
-- Rolls before DOUBLE and TRIPLE TIME, for 2, 3 and 4 players ...
local DOUBLE, TRIPLE = { 28, 28, 40, 44 }, { 48, 48, 64, 72 }
local DOUBLE_SECONDS, TRIPLE_SECONDS = 210, 330   -- ... or this long, for a slow table
local LAST_SECONDS = 370                    -- the last round
local SLEEPY, ASLEEP = 20, 5                -- seconds
local SHOVE, TRAP = 6, 6
-- Milliseconds: the die tumbles, one hop, a flight back to the yard.
local ROLL, HOP, QUICK, FLY = 700, 130, 80, 620   -- QUICK: a hop of a long walk

local function whole(n, lo, hi)
  return type(n) == "number" and n == math.floor(n) and n >= lo and n <= hi
end

local function seat_of(s, uid)
  for i = 1, #s.players do
    if s.players[i] == uid then return i end
  end
  return nil
end

local function next_seat(s, seat)
  for _ = 1, #s.players do
    seat = seat % #s.players + 1
    if not s.out[seat] then return seat end
  end
  return seat
end

-- The last three events, newest first: two can arrive between two frames.
-- `go` lists the pieces that travel, `arrive` and `settle` say when the runner
-- stands and when everything lies still (ms).
local function event(s, kind, seat, t)
  t = t or {}
  s.n = s.n + 1
  t.id, t.kind, t.seat, t.go, t.arrive, t.settle = s.n, kind, seat, {}, 0, t.settle or 0
  -- A secret cheat may not push out what the others still see.
  -- So the last three of those count, and the last three secret ones of each player.
  local function whose(e) return (e.kind == "loaded" or e.kind == "trap") and e.seat or 0 end
  local log, count = { t }, { [whose(t)] = 1 }
  for _, e in ipairs(s.log) do
    local k = whose(e)
    count[k] = (count[k] or 0) + 1
    if count[0] == 4 then break end
    if count[k] <= 3 then log[#log + 1] = e end
  end
  s.log = log
  return t
end

local function travels(f, seat, k, path, ms, delay, arc)
  f.go[#f.go + 1] = { seat = seat, k = k, path = path, ms = ms, delay = delay, arc = arc }
end

local function on_road(p) return p >= 1 and p <= ROAD end
local function cell_of(s, seat, p) return ((s.corner[seat] - 1) * 13 + p - 1) % 52 end
local function pos_at(s, seat, cell) return (cell - (s.corner[seat] - 1) * 13) % 52 + 1 end
local function is_safe(cell) return cell % 13 == 0 or cell % 13 == 8 end

local function progress(s, seat)
  local n = 0
  for k = 1, PIECES do n = n + s.pos[seat][k] end
  return n
end

-- The pieces of a seat that stand on a road cell.
local function standing(s, seat, cell)
  local list = {}
  for k = 1, PIECES do
    local p = s.pos[seat][k]
    if on_road(p) and cell_of(s, seat, p) == cell then list[#list + 1] = k end
  end
  return list
end

-- Which pieces can use this number. Any number big enough gets a piece home.
local function movable(s, seat, die)
  local list = {}
  for k = 1, PIECES do
    local p = s.pos[seat][k]
    if p < GOAL and (p > 0 or die == 6) then list[#list + 1] = k end
  end
  return list
end

function init(players)
  local s = { players = players, corner = {}, out = {}, pos = {}, loaded = {}, tries = {}, traps = {},
              turn = 1, turns = 1, phase = "roll", die = 0, rolls = 0, roller = 1, sixes = 0, resume = 0, again = false, n = 0, log = {},
              step = 0, times = 1, last = false, limit = LIMIT_EACH * #players, time = 0, quiet = 0, idle = {} }
  for i = 1, #players do
    s.corner[i] = #players == 2 and i * 2 - 1 or i
    s.out[i], s.loaded[i], s.tries[i], s.idle[i] = false, 0, 0, 0
    s.pos[i] = {}
    for k = 1, PIECES do s.pos[i][k] = k == 1 and FIRST or 0 end
  end
  s.turn = math.random(#players)
  s.roller = s.turn
  return s
end

-- The rolls left until the next number of times a roll counts.
local function rolls_to(s, at) return at[#s.players] - s.rolls end

local function wait_for(s, seat, again)
  if not again then s.sixes = 0 end
  s.quiet = 0
  local times = (rolls_to(s, TRIPLE) <= 0 or s.time >= TRIPLE_SECONDS) and 3
    or (rolls_to(s, DOUBLE) <= 0 or s.time >= DOUBLE_SECONDS) and 2 or 1
  if times > s.times then
    s.times, s.log[1].times = times, times
  end
  if not s.last and s.time >= LAST_SECONDS then
    local n = 0
    for i = 1, #s.players do if not s.out[i] then n = n + 1 end end
    s.last, s.limit, s.log[1].last = true, math.min(s.limit, s.rolls + n), true
  end
  s.turn, s.phase, s.again, s.turns = seat, "roll", again or false, s.turns + 1
end

-- After a stolen turn it goes on from the player who lost it.
local function pass(s)
  local from = s.resume > 0 and s.resume or s.turn
  s.resume = 0
  wait_for(s, next_seat(s, from))
end

-- Walks a piece up to `steps` cells (minus = back), starting at `t0` ms, sets off
-- a trap on the way and knocks out who stands alone where it stops.
-- Returns the uids of who was knocked out.
local function walk(s, f, seat, k, steps, t0)
  local p, path, knocked = s.pos[seat][k], {}, {}
  local dir = steps > 0 and 1 or -1
  local HOP = math.abs(steps) > 6 and QUICK or HOP
  local last = math.max(1, math.min(GOAL, p + steps))
  while p ~= last do
    p = p + dir
    path[#path + 1] = p
    if on_road(p) then
      local cell = cell_of(s, seat, p)
      for i = 1, #s.traps do
        if s.traps[i].seat ~= seat and s.traps[i].cell == cell then
          f.boom = { cell = cell, at = t0 + #path * HOP, seat = s.traps[i].seat }
          table.remove(s.traps, i)
          break
        end
      end
      if f.boom then break end
    end
  end
  f.arrive, f.k = t0 + #path * HOP, k
  f.settle = f.arrive + 120
  if f.boom then
    -- Back along its own way, two cells a hop, not behind the start.
    local to = math.max(1, p - TRAP)
    for q = p - 2, to, -2 do path[#path + 1] = q end
    if p > to and path[#path] ~= to then path[#path + 1] = to end
    p = to
    f.arrive = t0 + #path * HOP
    f.settle = f.arrive + 120
  end
  travels(f, seat, k, path, #path * HOP, t0)
  s.pos[seat][k] = p
  if p == GOAL then
    f.home, f.all = true, progress(s, seat) == GOAL * PIECES
    f.settle = f.arrive + 750
  elseif on_road(p) and not f.boom and not is_safe(cell_of(s, seat, p)) then
    local cell = cell_of(s, seat, p)
    for j = 1, #s.players do
      local there = j ~= seat and not s.out[j] and standing(s, j, cell) or {}
      if #there == 1 then            -- a pair is safe
        s.pos[j][there[1]] = 0
        travels(f, j, there[1], { 0 }, FLY, f.arrive, 3.5)
        f.knock = { cell = cell, seat = j, k = there[1] }
        f.settle = f.arrive + FLY + 100
        knocked[#knocked + 1] = s.players[j]
      end
    end
  end
  return knocked
end

local function play(s, f, seat, k, t0)
  local start = s.pos[seat][k]
  walk(s, f, seat, k, start == 0 and 1 or s.step, t0)
  if start == 0 then f.came_out = true end
  local six = s.die == 6 and s.sixes < 3
  if six or f.knock or f.home then
    f.again = true
    wait_for(s, seat, true)
  else
    pass(s)
  end
end

local function roll(s, seat, n, cheated)
  local stuck = #movable(s, seat, 1) == 0
  if n == nil and s.loaded[seat] > 0 then n, cheated = s.loaded[seat], true end
  if n == nil then n = stuck and s.tries[seat] > 0 and 6 or math.random(6) end
  s.loaded[seat], s.tries[seat], s.idle[seat] = 0, 0, 0
  s.die, s.step, s.roller, s.rolls = n, n * s.times, seat, s.rolls + 1
  s.sixes = n == 6 and s.sixes + 1 or 0
  local f = event(s, "roll", seat, { die = n, cheated = cheated })
  f.arrive, f.settle = ROLL, ROLL + 650
  local can = movable(s, seat, n)
  if #can == 0 then
    s.tries[seat], f.stuck = 1, true
    pass(s)
  elseif #can == 1 or s.pos[seat][can[1]] == s.pos[seat][can[2]] then
    play(s, f, seat, can[1], ROLL + 60)
  else
    s.phase, s.quiet, f.settle = "pick", 0, ROLL
  end
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil or s.out[seat] then return nil, "not a player" end
  if seat ~= s.turn then return nil, "not your turn" end
  if a.roll == true then
    if s.phase ~= "roll" then return nil, "pick a piece first" end
    roll(s, seat)
    return s
  end
  if s.phase ~= "pick" then return nil, "roll the die first" end
  if not whole(a.piece, 1, PIECES) then return nil, "pick a piece" end
  local p = s.pos[seat][a.piece]
  if p == GOAL then return nil, "that one is home" end
  if p == 0 and s.die ~= 6 then return nil, "it needs a 6 to come out" end
  s.idle[seat] = 0
  play(s, event(s, "step", seat), seat, a.piece, 0)
  return s
end

local function patience(s) return s.idle[s.turn] >= 2 and ASLEEP or SLEEPY end

function tick(s, ctx)
  s.time, s.quiet = s.time + 1, s.quiet + 1
  if s.quiet > patience(s) then
    local seat = s.turn
    s.idle[seat] = s.idle[seat] + 1
    event(s, "sleep", seat)
    pass(s)
    -- Everybody sleeps: the match ends as when the time is up.
    local awake = false
    for i = 1, #s.players do
      if not s.out[i] and s.idle[i] < 3 then awake = true end
    end
    s.asleep = not awake or nil
  end
  return s
end

function leave(s, uid, ctx)
  local seat = seat_of(s, uid)
  if seat == nil or s.out[seat] then return s end
  s.out[seat] = true
  for i = #s.traps, 1, -1 do
    if s.traps[i].seat == seat then table.remove(s.traps, i) end
  end
  event(s, "leave", seat)
  if s.turn == seat then pass(s) end
  return s
end

-- The first with every piece home wins; the others are placed by how far they got.
-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.turns end

function outcome(s)
  local list, done = {}, s.asleep or s.rolls >= s.limit and s.phase == "roll"
  for i = 1, #s.players do
    if not s.out[i] then
      list[#list + 1] = i
      if progress(s, i) == GOAL * PIECES then done = true end
    end
  end
  if not done then return nil end
  table.sort(list, function(a, b)
    local p, q = progress(s, a), progress(s, b)
    if p ~= q then return p > q end
    return a < b
  end)
  local ranking, before = {}, nil
  for i = 1, #list do
    local p, uid = progress(s, list[i]), s.players[list[i]]
    if p == before then
      local tie = ranking[#ranking]
      tie[#tie + 1] = uid
    else
      ranking[#ranking + 1] = { uid }
    end
    before = p
  end
  local why = progress(s, list[1]) < GOAL * PIECES and "Time was up. Who got furthest wins" or nil
  if #ranking[1] > 1 then return { draw = true, ranking = ranking, message = why and "Time was up. Nobody was ahead" } end
  return { winner = ranking[1][1], ranking = ranking, message = why }
end

-- ═══ CHEATS ═════════════════════════════════════════════════════════════════

-- A cheat can take away the last piece somebody could move after rolling.
local function unstick(s)
  if s.phase == "pick" and #movable(s, s.turn, s.die) == 0 then pass(s) end
end

-- The rival piece a tap points at: seat, piece, position; or nil and why not.
local function rival(s, a, seat)
  if not whole(a.seat, 1, #s.players) or not whole(a.piece, 1, PIECES) then return nil, "pick a piece" end
  if a.seat == seat then return nil, "that one is yours" end
  if s.out[a.seat] then return nil, "they left" end
  return a.seat, a.piece, s.pos[a.seat][a.piece]
end

function cheat_load(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if not whole(a.number, 1, 6) then return nil, "pick a number" end
  if s.turn == seat then
    roll(s, seat, a.number, true)
  else
    s.loaded[seat] = a.number
    event(s, "loaded", seat)
  end
  return s, { hit = {} }
end

local function can_sneak(s, seat, k, step)
  local p = s.pos[seat][k]
  return p > 0 and p < GOAL and p + step >= 1 and p + step <= GOAL
end

function cheat_sneak(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if not whole(a.piece, 1, PIECES) or not whole(a.step, -2, 2) or a.step == 0 then return nil, "pick a cell" end
  if not can_sneak(s, seat, a.piece, a.step) then return nil, "it cannot go there" end
  local knocked = walk(s, event(s, "sneak", seat), seat, a.piece, a.step, 0)
  unstick(s)
  return s, { hit = knocked }
end

function cheat_shove(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  local to, k, p = rival(s, a, seat)
  if to == nil then return nil, k end
  if p < 2 or p >= GOAL then return nil, "that one cannot go back" end
  local f, path = event(s, "shove", seat, { to = to, k = k, was = p }), {}
  for q = p - 1, math.max(1, p - SHOVE), -1 do path[#path + 1] = q end
  s.pos[to][k] = path[#path]
  travels(f, to, k, path, #path * 80, 120)
  f.arrive = 120 + #path * 80
  f.settle = f.arrive
  return s, { hit = { s.players[to] } }
end

function cheat_steal(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if s.turn == seat then return nil, "it is your turn already" end
  local victim = s.turn
  if s.resume == 0 then s.resume = victim end
  wait_for(s, seat)
  event(s, "steal", seat, { to = victim })
  return s, { hit = { s.players[victim] } }
end

local function can_trap(s, seat, cell)
  for i = 1, #s.players do
    if not s.out[i] and #standing(s, i, cell) > 0 then return false end
  end
  for i = 1, #s.traps do
    if s.traps[i].seat == seat and s.traps[i].cell == cell then return false end
  end
  return true
end

function cheat_trap(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if not whole(a.cell, 0, 51) then return nil, "pick a cell on the road" end
  if not can_trap(s, seat, a.cell) then return nil, "that cell is taken" end
  s.traps[#s.traps + 1] = { cell = a.cell, seat = seat }
  event(s, "trap", seat, { cell = a.cell })
  return s, { hit = {} }
end

-- Which of my pieces gains the most by trading with this one: piece, gain, my
-- new position, theirs. Nil when none gains, or when the rival would gain too
-- (behind their own start cell they would be nearly home).
local function best_swap(s, seat, to, p)
  if not on_road(p) then return nil end
  local best, gain, mine, theirs = nil, 0, 0, 0
  for k = 1, PIECES do
    local q = s.pos[seat][k]
    if on_road(q) then
      local a, b = pos_at(s, seat, cell_of(s, to, p)), pos_at(s, to, cell_of(s, seat, q))
      if a <= ROAD and b < p and a - q > gain then best, gain, mine, theirs = k, a - q, a, b end
    end
  end
  return best, gain, mine, theirs
end

function cheat_swap(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  local to, k, p = rival(s, a, seat)
  if to == nil then return nil, k end
  local mine, _, new_mine, new_theirs = best_swap(s, seat, to, p)
  if mine == nil then return nil, "you would not gain from that one" end
  s.pos[seat][mine], s.pos[to][k] = new_mine, new_theirs
  local f = event(s, "swap", seat, { to = to, settle = 750 })
  f.arrive = 700
  travels(f, seat, mine, { new_mine }, 700, 0, 2.5)
  travels(f, to, k, { new_theirs }, 700, 0, -2.5)
  return s, { hit = { s.players[to] } }
end

-- The super. The home lanes are out of its reach.
function cheat_flip(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  local hit, f = {}, event(s, "flip", seat)
  for j = 1, #s.players do
    local fell = false
    for k = 1, PIECES do
      local p = s.pos[j][k]
      if j ~= seat and not s.out[j] and on_road(p) then
        s.pos[j][k], fell = p // 2, true
        travels(f, j, k, { p // 2 }, 750, 400 + #f.go * 110, 5)
      end
    end
    if fell then hit[#hit + 1] = s.players[j] end
  end
  if #hit == 0 then return nil, "no rival is on the road" end
  f.settle = f.go[#f.go].delay + 850
  unstick(s)
  return s, { hit = hit }
end

-- ═══ SCREEN ═════════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { board = "#5E1C48", quiet = "#3B1430", card = "#33102A", mint = "#98D8C8", dark = "#121212", coral = "#FF6B6B",
            gold = "#FFD93D", white = "#FFFFFF", target = "#994040", back = "#C77BA8", dim = "#4A1A3C", none = "#00000000" }
-- By corner, clockwise: every player in the colour the app gives their seat. With
-- two they sit opposite, so seat 2 has corner 3.
local FOUR = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E" }
local TWO = { "#00F5FF", "#FFD93D", "#FF0099", "#A6E22E" }
local COLOR = FOUR                                     -- `view` picks

-- The board is drawn on 15 x 15 cells and then stretched to 15 x TALL, so that it
-- fills a phone held upright. Only what is marked `tall` gets taller with it.
local TALL = 19
local function lower(y) return (y - 0.5) * TALL / 15 + 0.5 end
local function stretch(items, taps, effects)
  for _, it in ipairs(items) do
    it.y = lower(it.y)
    if it.tall then
      it.w, it.h, it.size, it.tall = it.w or it.size, (it.h or it.size) * TALL / 15, nil, nil
    end
    if it.from and it.from.y then it.from = { x = it.from.x, y = lower(it.from.y) } end
    if it.path then
      for i, q in ipairs(it.path) do it.path[i] = { x = q.x, y = lower(q.y) } end
    end
  end
  for _, t in ipairs(taps) do t.y, t.h = lower(t.y), t.h * TALL / 15 end
  for _, e in ipairs(effects) do
    if type(e.at) == "table" and e.at.y then e.at = { x = e.at.x, y = lower(e.at.y) } end
  end
end

-- The road seen by the player whose corner is at the bottom left, from their
-- own start cell on. A quarter turn clockwise is (x, y) -> (16 - y, x).
local function turned(x, y, times)
  for _ = 1, times do x, y = 16 - y, x end
  return x, y
end

local RING = {}
for q = 0, 3 do
  local leg = { { 7, 14 }, { 7, 13 }, { 7, 12 }, { 7, 11 }, { 7, 10 }, { 6, 9 }, { 5, 9 }, { 4, 9 }, { 3, 9 }, { 2, 9 }, { 1, 9 }, { 1, 8 }, { 1, 7 } }
  for i = 1, 13 do
    local x, y = turned(leg[i][1], leg[i][2], q)
    RING[#RING + 1] = { x, y }
  end
end

local YARD = { { 3.5, 12.5 }, { 3.5, 3.5 }, { 12.5, 3.5 }, { 12.5, 12.5 } }

-- Everything below that takes a corner `v` means the corner as it is seen:
-- 1 bottom left (me), 2 top left, 3 top right, 4 bottom right.
local function seen(s, me, seat) return (s.corner[seat] - s.corner[me]) % 4 + 1 end
local function cell_xy(s, me, cell)
  local c = RING[(cell - (s.corner[me] - 1) * 13) % 52 + 1]
  return c[1], c[2]
end

local function slot_xy(v, k) return YARD[v][1] - 1.5, YARD[v][2] + (k - 1.5) * 2.1 end
local function die_xy(v) return YARD[v][1] + 1.2, YARD[v][2] end

-- Where position p of a seat's piece k is.
local function place(s, me, seat, k, p)
  local v = seen(s, me, seat)
  if p == 0 then return slot_xy(v, k) end
  if p <= ROAD then return cell_xy(s, me, cell_of(s, seat, p)) end
  if p < GOAL then return turned(8, 66 - p, v - 1) end
  return turned(k == 1 and 7.5 or 8.5, 9.1, v - 1)
end

local function text(data, size, color, opts)
  opts = opts or {}
  return { type = "text", data = data, textAlign = "center", maxLines = 1, overflow = "ellipsis", style = "bodyMedium",
           copyWithStyle = { fontSize = size, fontWeight = opts.weight or "w800", color = color,
                             fontFamily = opts.family, letterSpacing = opts.spacing } }
end

-- ── the die ──

local PIPS = { { 5 }, { 1, 9 }, { 1, 5, 9 }, { 1, 3, 7, 9 }, { 1, 3, 5, 7, 9 }, { 1, 3, 4, 6, 7, 9 } }

-- White with dark dots; gold when it is loaded.
local function face(n, color)
  local dots = {}
  for i, at in ipairs(PIPS[n]) do
    dots[i] = { type = "positioned", left = 7 + (at - 1) % 3 * 16.5, top = 7 + (at - 1) // 3 * 16.5,
                child = { type = "container", width = 13, height = 13, animate = false,
                          decoration = { color = C.dark, borderRadius = 6.5 } } }
  end
  return { type = "fittedBox", child = { type = "container", width = 68, height = 68, animate = false,
    decoration = { color = color or C.white, borderRadius = 13, border = { color = C.dark, width = 4 } },
    child = { type = "stack", children = dots } } }
end

-- It turns over five times, over one edge and then the other, and ends on `n`.
-- Each turn lies inside the one before; the app starts them all together, so the
-- delays count from the start.
local function tumbling(id, n)
  local w = face(n)
  for i = 5, 1, -1 do
    local other = (n + (i * 2 + id) % 5) % 6 + 1     -- never the one it ends on
    w = { type = "flip", initial = false, flipped = true, ms = 230, delay = (i - 1) * 115, axis = i % 2 == 0 and "x" or "y",
          front = face(other), back = w }
  end
  return { type = "motion", from = { rotate = -1.25, scale = 1.35 }, ms = ROLL - 40, curve = "out", child = w }
end

-- ── effects ──

local function adder(f, list)
  local n = 0
  return function(e)
    n = n + 1
    e.id = "e" .. f.id .. "." .. n
    list[#list + 1] = e
  end
end

local OUCH = { "BONK!", "GET OUT!", "BYE BYE!", "GO HOME!" }

-- What a walk sounds and looks like: a tick for every hop, then what it met.
local function walk_effects(s, me, f, add)
  local g = f.go[1]
  local color = COLOR[s.corner[f.seat]]
  local x, y = place(s, me, f.seat, f.k, g.path[#g.path])
  for i = 1, math.min(#g.path - 1, 8) do add({ sound = "tick", buzz = "tick", delay = g.delay + i * g.ms // #g.path }) end
  if f.boom then
    local bx, by = cell_xy(s, me, f.boom.cell)
    add({ fx = "explode", at = { x = bx, y = by }, size = 2, color = "#FF7A2A", delay = f.boom.at })
    add({ fx = "text", at = { x = bx, y = by }, text = "TRAP!", size = 2, color = C.coral, delay = f.boom.at + 60, ms = 900 })
    add({ fx = "smoke", at = { x = x, y = y }, size = 1.5, delay = f.arrive })
  elseif f.knock then
    local v = seen(s, me, f.knock.seat)
    local sx, sy = slot_xy(v, f.knock.k)
    add({ fx = "explode", at = { x = x, y = y }, size = 1.8, color = COLOR[s.corner[f.knock.seat]], delay = f.arrive })
    add({ fx = "stop", ms = 90, delay = f.arrive })
    add({ fx = "text", at = { x = x, y = y }, text = OUCH[f.id % #OUCH + 1], size = 2, color = C.coral, delay = f.arrive + 80, ms = 900 })
    add({ fx = "smoke", at = { x = sx, y = sy }, size = 1.6, delay = f.arrive + FLY, sound = "place", buzz = "medium" })
  elseif f.home then
    add({ fx = "confetti", at = { x = 8, y = 8 }, size = 3, count = 60, delay = f.arrive, sound = "coin", buzz = "heavy" })
    add({ fx = "shockwave", at = { x = 8, y = 8 }, size = 5, color = color, delay = f.arrive })
    add({ fx = "text", at = { x = 8, y = 7.4 }, text = f.all and "ALL HOME!" or "HOME!", size = 2.4, color = f.all and C.gold or C.mint, delay = f.arrive + 60, ms = 900 })
    for i = 1, 4 do
      local bx, by = turned(8, 5.6, i - 1)
      add({ fx = "burst", at = { x = bx, y = by }, size = 1.4, color = COLOR[s.corner[f.seat]], delay = f.arrive + 90 + i * 80, sound = "pop" })
    end
  else
    add({ fx = "shockwave", at = { x = x, y = y }, size = f.came_out and 2 or 1.1, color = color, delay = f.arrive, sound = "place", buzz = "light" })
    if f.came_out then add({ fx = "text", at = { x = x, y = y }, text = "OUT!", size = 1.6, color = C.mint, delay = f.arrive }) end
  end
end

local function effects_of(s, me, f, list)
  local add = adder(f, list)
  local v = seen(s, me, f.seat)
  local color = COLOR[s.corner[f.seat]]
  local dx, dy = die_xy(v)
  local die, name = { x = dx, y = dy }, { anchor = "seat" .. f.seat }
  if f.kind == "roll" then
    for i = 0, 3 do add({ sound = "tick", delay = 40 + i * 130 }) end
    add({ fx = "kick", power = 0.3, angle = 0.25, delay = ROLL - 60, sound = "place", buzz = "light" })
    if f.cheated and f.seat == me then
      add({ fx = "sparks", at = die, size = 2, count = 20, color = C.gold, delay = ROLL })
      add({ fx = "text", at = die, text = "LOADED!", size = 1.7, color = C.gold, delay = ROLL })
    elseif f.die == 6 then
      add({ fx = "shockwave", at = die, size = 2.6, color = C.gold, delay = ROLL, sound = "coin" })
      add({ fx = "text", at = die, text = "SIX!", size = 2, color = C.gold, delay = ROLL })
    elseif f.stuck then
      add({ fx = "text", at = die, text = "NEEDS A 6", size = 1.3, color = C.white, delay = ROLL, ms = 700 })
    end
    if #f.go > 0 then walk_effects(s, me, f, add) end
  elseif f.kind == "step" then
    walk_effects(s, me, f, add)
  elseif f.kind == "sneak" then
    local g = f.go[1]
    add({ sound = "whoosh" })
    add({ fx = "smoke", at = { sprite = "p" .. g.seat .. "." .. g.k }, size = 1.2 })
    walk_effects(s, me, f, add)
  elseif f.kind == "shove" then
    local x, y = place(s, me, f.to, f.k, f.was)
    add({ fx = "hit", at = { x = x, y = y }, size = 2, color = color })
    add({ fx = "text", at = { x = x, y = y }, text = "SHOVED!", size = 1.8, color = C.coral, delay = 100, ms = 800 })
    add({ fx = "smoke", land = "p" .. f.to .. "." .. f.k, size = 1.2, sound = "place" })
  elseif f.kind == "steal" then
    add({ fx = "lightning", at = name, to = { anchor = "seat" .. f.to }, color = color, sound = "steal", size = 1.5 })
    add({ fx = "text", at = die, text = "MY TURN!", size = 1.8, color = color, delay = 420, ms = 800 })
    add({ fx = "shockwave", at = die, size = 2.6, color = color, delay = 420, sound = "place", buzz = "medium" })
  elseif f.kind == "loaded" and f.seat == me then
    add({ fx = "sparks", at = die, size = 2, count = 20, color = C.gold, sound = "whoosh" })
  elseif f.kind == "trap" and f.seat == me then
    add({ sound = "place", buzz = "light" })
    local x, y = cell_xy(s, me, f.cell)
    add({ fx = "smoke", at = { x = x, y = y }, size = 1.4 })
  elseif f.kind == "swap" then
    local a, b = "p" .. f.go[1].seat .. "." .. f.go[1].k, "p" .. f.go[2].seat .. "." .. f.go[2].k
    add({ fx = "beam", at = { sprite = a }, to = { sprite = b }, color = color, sound = "whoosh", ms = 400 })
    for i = 1, 2 do
      local g = f.go[i]
      local x, y = place(s, me, g.seat, g.k, g.path[1])
      add({ fx = "shockwave", at = { x = x, y = y }, size = 2, color = COLOR[s.corner[g.seat]], delay = 700, sound = "place", buzz = "medium" })
      if i == 1 then add({ fx = "text", at = { x = x, y = y }, text = "SWAPPED!", size = 1.8, color = color, delay = 700, ms = 800 }) end
    end
  elseif f.kind == "flip" then
    add({ fx = "shake", power = 1.6, sound = "whoosh", buzz = "heavy" })
    add({ fx = "flash", color = color, power = 0.6 })
    add({ fx = "explode", at = "center", size = 5, color = color, delay = 380 })
    add({ fx = "shockwave", at = "center", size = 11, color = C.white, delay = 380 })
    add({ fx = "text", at = "center", text = "TABLE FLIP!", size = 3.2, color = C.gold, delay = 500, ms = 1300 })
    for i = 1, #f.go do
      local g = f.go[i]
      local x, y = place(s, me, g.seat, g.k, g.path[1])
      add({ fx = "smoke", at = { x = x, y = y }, size = 1.6, delay = g.delay + 750, sound = "place", buzz = "medium" })
    end
    add({ fx = "shake", power = 1.2, delay = 380 })
  elseif f.kind == "leave" then
    add({ fx = "smoke", at = name, size = 3 })
  elseif f.kind == "sleep" then
    add({ fx = "text", at = die, text = "TOO SLOW!", size = 1.5, color = C.gold, ms = 900, sound = "lose" })
  end
  -- From here on a roll counts more: said once everything lies still.
  if f.last then
    add({ fx = "text", at = { x = 8, y = -0.7 }, text = "LAST ROUND!", size = 2.6, color = C.gold, delay = f.settle + 150, ms = 1500, sound = "go", buzz = "heavy" })
    add({ fx = "shockwave", at = "center", size = 14, color = C.gold, delay = f.settle + 150 })
  elseif f.times then
    -- Above the board, over no piece.
    add({ fx = "text", at = { x = 8, y = -0.7 }, text = f.times == 2 and "DOUBLE TIME!" or "TRIPLE TIME!", size = 2.6, color = C.gold, delay = f.settle + 150, ms = 1500, sound = "go", buzz = "heavy" })
    add({ fx = "shockwave", at = "center", size = 14, color = C.gold, delay = f.settle + 150 })
    add({ fx = "sparks", at = "center", size = 4, count = 50, color = C.gold, delay = f.settle + 150, sound = "coin" })
    add({ fx = "shake", power = 0.7, delay = f.settle + 150 })
  end
end

-- ── the board ──

-- The cells that never change. `paint`: the colour of each corner as it is seen,
-- or nil where nobody plays: those lanes stay plain cells.
local function add_ground(items, paint)
  local function cell(id, x, y, z, color, edge)
    items[#items + 1] = { id = id, x = x, y = y, z = z, size = 0.96, tall = true, shape = "box", radius = 0.18, enter = "none",
                          color = color, edge = edge, border = 0.07 }
  end
  local function plain(x, y) return (x + y) % 2 == 0 and C.card or C.quiet end
  for i, c in ipairs(RING) do cell("road" .. i, c[1], c[2], 0, plain(c[1], c[2])) end
  for v = 1, 4 do
    local edge = paint[v] and C.dark or nil
    for p = 52, 56 do
      local x, y = turned(8, 66 - p, v - 1)
      cell("lane" .. v .. p, x, y, 1, paint[v] or plain(x, y), edge)
    end
    local start = RING[(v - 1) * 13 + 1]
    if paint[v] then cell("start" .. v, start[1], start[2], 1, paint[v], C.dark) end
    local star = RING[(v - 1) * 13 + 9]
    items[#items + 1] = { id = "star" .. v, x = star[1], y = star[2], z = 1, size = 0.8, shape = "star", color = C.back, enter = "none" }
    local tx, ty = turned(8, 9, v - 1)
    items[#items + 1] = { id = "tri" .. v, x = tx, y = ty, z = 2, w = v % 2 == 1 and 3.2 or 3.2 * TALL / 15, h = v % 2 == 1 and 1.8 * TALL / 15 or 1.8,
                          shape = "triangle", rotate = (v - 1) * 0.25, enter = "none", color = paint[v] or C.quiet }
  end
  -- The goal: a dark edge and a gold cup.
  items[#items + 1] = { id = "mid", x = 8, y = 8, z = 1.5, size = 2.92, tall = true, shape = "box", radius = 0.1, color = C.card, enter = "none" }
  items[#items + 1] = { id = "rim", x = 8, y = 8, z = 2.2, size = 2.92, tall = true, shape = "box", radius = 0.1, color = C.none, edge = C.dark, border = 0.035, enter = "none" }
  items[#items + 1] = { id = "cup", x = 8, y = 8, z = 2.3, size = 1.7, shape = "circle", color = C.gold, edge = C.dark, border = 0.07,
                        icon = "emoji_events_rounded", ink = C.dark, enter = "none" }
end

-- Pieces that share a cell stand apart: offsets for n of them, and their size.
local APART = {
  { { 0, 0 } },
  { { -0.24, 0.2 }, { 0.24, -0.14 } },
  { { -0.27, 0.26 }, { 0.27, 0.26 }, { 0, -0.2 } },
  { { -0.27, 0.28 }, { 0.27, 0.28 }, { -0.27, -0.2 }, { 0.27, -0.2 } },
}
local SIZE = { 1.36, 1, 0.8, 0.76 }

-- The line under the banner while somebody else plays.
local function cheat_line(ctx)
  for _, c in pairs(ctx.cheats or {}) do
    if c.used then return "You cheated this turn" end
  end
  return "Good time for a cheat"
end

function view(s, ctx)
  COLOR = #s.players == 2 and TWO or FOUR
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s, ctx.me) or 1
  local aim = not result and not s.out[me] and ctx.arming or nil
  if aim and (not manifest.cheats[aim] or manifest.cheats[aim].target == "none") then aim = nil end
  local mine = not result and s.turn == me and not s.out[me]
  local items, taps, list = {}, {}, {}
  -- A secret cheat of somebody else changes nothing here, not even when things show.
  local last = nil
  for i = #s.log, 1, -1 do
    local e = s.log[i]
    if e.seat == me or e.kind ~= "loaded" and e.kind ~= "trap" then last = e end
  end
  local settle, arrive = last and last.settle or 0, last and last.arrive or 0
  local function tap(x, y, w, h, data)
    taps[#taps + 1] = { x = x, y = y, w = w, h = h, onTap = { actionType = "move", data = data } }
  end

  -- Whose corner is whose, and the colours of the ground.
  local owner, paint, plates = {}, {}, {}
  for seat = 1, #s.players do
    local v = seen(s, me, seat)
    owner[v], paint[v] = seat, COLOR[s.corner[seat]]
  end
  add_ground(items, paint)

  -- The yards: the colour of their player, with a white edge on their turn.
  local winner = result and result.winner and seat_of(s, result.winner)
  for v = 1, 4 do
    local seat, x, y = owner[v], YARD[v][1], YARD[v][2]
    local on = seat and not s.out[seat] and (not result and s.turn == seat or winner == seat)
    local here = paint[v]
    items[#items + 1] = { id = "yard" .. v, x = x, y = y, z = 3, size = 5.84, tall = true, shape = "box", radius = 0.1, enter = "none",
                          color = seat and (s.out[seat] and C.dim or here) or C.card, delay = settle, edge = seat and C.dark or nil, border = 0.02 }
    -- The frame of whose turn it is moves on once everything lies still.
    items[#items + 1] = { id = "frame" .. v, x = x, y = y, z = 34, size = 5.84, tall = true, shape = "box", radius = 0.1, color = C.none,
                          edge = here and C.white or C.none, border = 0.05, opacity = on and 1 or 0, delay = settle, enter = "none" }
    if seat then
      for k = 1, PIECES do
        local sx, sy = slot_xy(v, k)
        items[#items + 1] = { id = "slot" .. v .. k, x = sx, y = sy, z = 5, size = 2.2, shape = "circle", enter = "none",
                              color = C.card, edge = C.dark, border = 0.06 }
      end
      local share = s.out[seat] and "left" or progress(s, seat) * 100 // (GOAL * PIECES) .. "%"
      local name = seat == me and "You" or ctx.names[s.players[seat]] or "Player " .. seat
      plates[seat] = { seat = seat, name = name, value = share, out = s.out[seat] and true or false }
      -- A number waiting in my loaded die: only I see it.
      if seat == me and s.loaded[me] > 0 then
        items[#items + 1] = { id = "load", x = x + 1.1, y = y, z = 30, size = 2.2, child = face(s.loaded[me], C.gold) }
      end
    end
  end

  -- The die: what was rolled last lies in that yard, and a new one waits for
  -- whoever is next once everything lies still.
  if s.rolls > 0 and not s.out[s.roller] then
    local v = seen(s, me, s.roller)
    local x, y = die_xy(v)
    local fx, fy = turned(6.4, 9.6, v - 1)
    items[#items + 1] = { id = "r" .. s.rolls, x = x, y = y, z = 31, size = 2.7, from = { x = fx, y = fy }, path = { { x = x + 0.5, y = y - 0.9 } },
                          style = "hop", ms = ROLL - 120, leave = "none",
                          child = tumbling(s.rolls, s.die) }
  end
  if not result and s.phase == "roll" then
    local v = seen(s, me, s.turn)
    local x, y = die_xy(v)
    local w = { id = "w" .. s.turns, x = x, y = y, z = 32, size = 2.7, delay = settle, pulse = true, leave = "none", child = face(s.die > 0 and s.die or 6) }
    if last and last.kind == "steal" then
      -- It is thrown across the table.
      local fx, fy = die_xy(seen(s, me, last.to))
      w.from, w.arc, w.ms, w.delay = { x = fx, y = fy }, 3, 420, 0
    end
    items[#items + 1] = w
    if mine and not aim then tap(YARD[v][1], YARD[v][2], 6, 6, { roll = true }) end
  end

  -- What a roll counts, under the die: x2 before it, and what it came to after.
  if s.times > 1 and not result then
    local function badge(id, seat, words, w, delay)
      local v = seen(s, me, seat)
      items[#items + 1] = { id = id, x = YARD[v][1] + 1, y = YARD[v][2] + 2, z = 33, w = w * 1.25, h = 1.15, shape = "box", radius = 0.3,
                            color = C.gold, edge = C.dark, border = 0.08, text = words, ink = C.dark, delay = delay, enter = "pop", leave = "none" }
    end
    if s.phase == "roll" then badge("times" .. s.turn, s.turn, "×" .. s.times, 1.6, settle) end
    if s.step > s.die and not s.out[s.roller] and (s.phase == "pick" or s.roller ~= s.turn) then
      badge("sum" .. s.rolls, s.roller, "= " .. s.step, 2.2, ROLL)
    end
  end

  -- The pieces. `go`: how each one travels, from the last events.
  local go, spots, order = {}, {}, {}
  for i = #s.log, 1, -1 do
    local f = s.log[i]
    for j = 1, #f.go do go[f.go[j].seat * 10 + f.go[j].k] = f.go[j] end
  end
  for seat = 1, #s.players do
    for k = 1, PIECES do
      if not s.out[seat] then
        local x, y = place(s, me, seat, k, s.pos[seat][k])
        local key = x * 100 + y
        if not spots[key] then
          spots[key] = {}
          order[#order + 1] = key
        end
        local at = spots[key]
        at[#at + 1] = { seat = seat, k = k, x = x, y = y, p = s.pos[seat][k] }
      end
    end
  end
  local can = {}
  if mine and s.phase == "pick" and not aim then
    for _, k in ipairs(movable(s, me, s.die)) do can[k] = true end
  end
  for _, key in ipairs(order) do
    local at = spots[key]
    local n = math.min(#at, 4)
    -- While somebody has to hit one of them, they step further apart.
    local wide = #at > 1 and (aim == "shove" or aim == "swap") and 1.9 or 1
    for i = 1, #at do
      local o = at[i]
      local off = APART[n][(i - 1) % 4 + 1]
      local x, y = o.x + off[1] * wide, o.y + off[2] * wide
      local size = o.p == 0 and 1.8 or SIZE[n] * (wide > 1 and 1.15 or 1)
      local id = "p" .. o.seat .. "." .. o.k
      local target, label = false, nil
      if aim == "shove" then
        target = o.seat ~= me and o.p > 1 and o.p < GOAL
      elseif aim == "swap" and o.seat ~= me then
        local _, gain = best_swap(s, me, o.seat, o.p)
        if gain and gain > 0 then target, label = true, "+" .. gain end
      end
      local lit = o.seat == me and can[o.k]
      local base = { id = id, x = x, y = y, z = 40 + y * 0.1 + i * 0.01, size = size, shape = "circle", color = COLOR[s.corner[o.seat]],
                     edge = C.dark, border = 0.09, delay = arrive, pulse = (lit or target) or nil }
      local head = { id = id .. "h", x = x, y = y - size * 0.24, size = size * 0.6, shape = "circle", color = COLOR[s.corner[o.seat]],
                     edge = C.dark, border = 0.13 }
      local g = go[o.seat * 10 + o.k]
      if g then
        local path = {}
        for j = 1, #g.path - 1 do
          local px, py = place(s, me, o.seat, o.k, g.path[j])
          path[j] = { x = px, y = py }
        end
        base.path, base.ms, base.delay, base.arc = path, g.ms, g.delay, g.arc
        base.style, base.z = "hop", base.z + 10
      end
      for _, f in ipairs({ "delay", "pulse", "ms", "arc", "style" }) do head[f] = base[f] end
      head.z = base.z + 0.005
      if base.path then
        head.path = {}
        for j = 1, #base.path do head.path[j] = { x = base.path[j].x, y = base.path[j].y - size * 0.24 } end
      end
      items[#items + 1] = base
      items[#items + 1] = head
      if lit then
        items[#items + 1] = { id = "lit" .. o.k, x = x, y = y, z = base.z - 0.1, size = size + 0.7, shape = "circle", color = C.white, edge = C.dark, border = 0.06,
                              pulse = true, delay = ROLL }
        local to = o.p == 0 and 1 or math.min(GOAL, o.p + s.step)
        local gx, gy = place(s, me, me, o.k, to)
        items[#items + 1] = { id = "to" .. o.k, x = gx, y = gy, z = 39, size = 0.96, shape = "circle", color = C.white,
                              edge = C.dark, border = 0.12, pulse = true, delay = ROLL }
        tap(gx, gy, 1.2, 1.2, { piece = o.k })
        tap(x, y, 1.9, 1.9, { piece = o.k })
      elseif target then
        items[#items + 1] = { id = "aim" .. id, x = x, y = y, z = base.z + 0.02, size = size + 0.35, shape = "circle", color = C.none,
                              edge = C.coral, border = 0.16, pulse = true }
        if label then
          items[#items + 1] = { id = "gain" .. id, x = x, y = y - 1, z = 60, w = 1.8, h = 1.1, shape = "box", radius = 0.3,
                                color = C.white, edge = C.dark, border = 0.09, text = label, ink = C.dark }
        end
        local w = #at > 1 and 0.95 or 1.7
        tap(x, y, w, w, { seat = o.seat, piece = o.k })
      end
    end
  end

  -- What only I can see: my traps.
  for i = 1, #s.traps do
    if s.traps[i].seat == me then
      local x, y = cell_xy(s, me, s.traps[i].cell)
      items[#items + 1] = { id = "trap" .. s.traps[i].cell, x = x, y = y, z = 38, size = 1, shape = "circle", color = C.coral, edge = C.dark, border = 0.08,
                            icon = "crisis_alert_rounded", ink = C.dark, leave = "none" }
    end
  end

  if aim == "sneak" then
    for k = 1, PIECES do
      for step = -2, 2 do
        if step ~= 0 and can_sneak(s, me, k, step) then
          local x, y = place(s, me, me, k, s.pos[me][k] + step)
          items[#items + 1] = { id = "go" .. k .. step, x = x, y = y, z = 60, size = 1.24, shape = "circle", color = C.coral,
                                edge = C.dark, border = 0.08, text = step > 0 and "+" .. step or tostring(step), ink = C.dark, pulse = true }
          tap(x, y, 1.05, 1.05, { piece = k, step = step })
        end
      end
    end
  elseif aim == "trap" then
    for cell = 0, 51 do
      if can_trap(s, me, cell) then
        local x, y = cell_xy(s, me, cell)
        items[#items + 1] = { id = "t" .. cell, x = x, y = y, z = 37, size = 0.96, tall = true, shape = "box", radius = 0.18, color = C.target,
                              edge = C.coral, border = 0.1, enter = "fade", leave = "none" }
        tap(x, y, 1, 1, { cell = cell })
      end
    end
  elseif aim == "load" then
    items[#items + 1] = { id = "shade", x = 8, y = 8, z = 70, w = 10.6, h = 8.2, shape = "box", radius = 0.06, color = C.card,
                          edge = C.coral, border = 0.02, enter = "fade" }
    for n = 1, 6 do
      local x, y = 8 + ((n - 1) % 3 - 1) * 3.3, 6.35 + (n - 1) // 3 * 3.3
      items[#items + 1] = { id = "n" .. n, x = x, y = y, z = 71, size = 2.7, delay = n * 25, child = face(n) }
      tap(x, y, 3.2, 3.2, { number = n })
    end
  end

  for i = #s.log, 1, -1 do effects_of(s, me, s.log[i], list) end
  -- The next step up comes into sight: the banner counts it down.
  local ahead = s.times == 1 and rolls_to(s, DOUBLE) or s.times == 2 and rolls_to(s, TRIPLE) or 99
  local soon = s.times == 1 and DOUBLE_SECONDS - s.time or s.times == 2 and TRIPLE_SECONDS - s.time or 99
  local up = "×" .. s.times + 1
  local rolls = s.limit - s.rolls
  local heat = s.last and rolls .. (rolls == 1 and " ROLL LEFT" or " ROLLS LEFT") or ahead <= 0 and up .. " NEXT" or ahead <= 6 and up .. " IN " .. ahead .. (ahead == 1 and " ROLL" or " ROLLS")
    or soon <= 15 and up .. " SOON" or s.times > 1 and "ROLLS ×" .. s.times or nil

  local label
  if result then label = "GAME OVER"
  elseif s.out[me] then label = "YOU LEFT"
  elseif aim then label = aim == "load" and "PICK A NUMBER" or "PICK A TARGET"
  elseif mine then label = s.phase == "pick" and "PICK A PIECE" or s.again and "ROLL AGAIN!" or "TAP THE DIE"
  else label = string.upper(ctx.names[s.players[s.turn]] or "Player") .. (s.again and " AGAIN!" or "'S TURN") end
  -- A sleepy player sees the seconds run out in the same place, and so does everybody else.
  local rest = patience(s) - s.quiet + 1
  local late = rest <= 8 and rest .. " SEC" or nil
  local flipped = 0
  for i = 1, #s.log do
    if s.log[i].kind == "flip" then flipped = s.log[i].id end
  end
  local lit = mine and not aim
  local waits = false   -- a piece in my yard
  for k = 1, PIECES do waits = waits or s.pos[me][k] == 0 end
  local hint = result and (result.message or result.forfeit and "Everybody else left" or "Every piece is home") or s.out[me] and "You can still watch" or aim and "Tap the red ones"
    or s.last and "The furthest wins"
    or mine and (s.phase == "pick" and "Tap the piece that should move" or (heat or not waits) and "A 6 rolls again" or "A 6 brings a piece out and rolls again") or cheat_line(ctx)
  if aim == "load" then hint = "That is what you roll next" end
  if heat and not result and not aim and not s.out[me] then hint = heat .. ": " .. hint end
  if late and not result then label = label .. " " .. late end
  local hot = s.times > 1 and not result
  stretch(items, taps, list)
  -- The table stays as it is: only an edge says that something is hot or aimed at.
  items[#items + 1] = { id = "board", x = 8, y = (TALL + 1) / 2, w = 15.5, h = TALL + 0.5, z = -1, shape = "box", radius = 0.04, enter = "none",
                        color = C.board, edge = aim and C.coral or hot and C.gold or C.board, border = s.times > 2 and 0.014 or 0.01 }
  -- What a roll came to shows once everything lies still, not to give it away.
  local after = { id = last and last.id or 0, ms = settle }
  return { type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch", children = {
    { type = "seats", me = me, turn = winner or not result and s.turn or nil, items = plates, stack = true, after = after },
    -- The super turns the whole table over, just after the app said whose it is.
    { type = "motion", from = { scale = 1, sy = 1 }, sy = -1, scale = 0.8, curve = "bump", ms = 900, delay = 350, replay = flipped, child =
      { type = "sprites", cols = 15, rows = TALL, touch = false, label = "Ludo board",
        items = items, taps = taps, effects = list } },
    { type = "banner", icon = result and "flag_rounded" or (lit or aim) and "touch_app_rounded" or "hourglass_top_rounded", mine = (lit or aim) and true or false, text = label, hint = hint,
      hidden = result and true or false, after = after },
  } }
end

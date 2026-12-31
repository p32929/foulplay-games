-- Snakes and Ladders for 2 to 6 players, with cheats.
--
--  1. The board has 49 cells. On your turn you roll two dice and walk ONE of
--     them: you choose. Who is alone in last place rolls three.
--  2. The foot of a ladder takes you up, the mouth of a snake takes you down.
--  3. Two dice the same, or a star: roll again (at most twice in a row).
--  4. An apple feeds the next snake that wants to eat you: you stay.
--  5. The top needs the exact number. Too much, and you walk back down.
--  6. DOUBLE TIME: after DOUBLE rolls or DOUBLE_MS a die walks twice as far, and
--     too much is fine: it stops at the top.
--  7. The match ends at the top, or after LIMIT rolls, or one roll each after
--     LAST_MS: then who is furthest wins. So it always ends, whatever the cheats do.
--  8. There is no clock. A sleepy player can be hurried by the others after
--     HURRY ms: then the game plays that whole turn for them.
--
-- Moves: { roll = true }, { d = 4 } walk that die, { hurry = true }.
--
-- Nobody can be trapped: every snake ends lower than it starts, no snake ends
-- on the foot of a ladder, ladders never move, and a landing has at most 8 parts.

manifest = {
  -- For `foulplay check --full`: HURRY is always there and says how long they still have;
  -- in my own turn the loaded die changes at once, on the table.
  check = { refuses = { "Give them 1 more second", "Give them 15 more seconds" }, shown = { load = "turn" } },
  rewards = { meter_cheat = 28 },         -- a super for about every fourth cheat
  cheats = {
    banana = { cost = 15, cooldown = 8, target = "cell", icon = "fmd_bad_rounded",
               description = "Drop a banana on a cell. The next one there, or going past, slips back 4" },
    saw = { secret = true, cost = 20, cooldown = 10, target = "ladder", icon = "carpenter_rounded",
            description = "Saw a ladder in secret. It breaks under the next climber" },
    load = { secret = true, cost = 20, cooldown = 10, target = "number", icon = "casino_rounded",
             description = "Choose the number on one of your dice" },
    shrink = { cost = 25, cooldown = 10, target = "player", icon = "compress_rounded",
               description = "One player's dice shrink to 1 and 2" },
    bite = { cost = 35, cooldown = 12, target = "player", icon = "pest_control_rounded",
             description = "Move a snake's mouth right under a player" },
    swap = { cost = 40, cooldown = 12, target = "player", icon = "swap_horiz_rounded",
             description = "Swap places with somebody up to 12 cells away" },
    feast = { super = true, target = "none", icon = "restaurant_rounded",
              description = "Every snake wakes up and bites everybody else" },
  },
}

-- ═══ rules ══════════════════════════════════════════════════════════════════

local W, TOP = 7, 49
local LIMIT = { 0, 44, 54, 62, 68, 74 }  -- rolls in a match, by number of players
local DOUBLE = { 0, 28, 36, 42, 47, 52 } -- rolls before double time
local DOUBLE_MS, LAST_MS = 255000, 360000 -- the same by time, for a slow table; and the last round
local HURRY, NAP = 15000, 4000           -- ms; NAP for who was hurried before
local SLIP, REACH, PEELS = 4, 12, 5

-- Boards without ladders or snakes that cross: { ladders foot, top }, { snakes mouth, tail }.
local BOARDS = {
  { { 3, 12, 9, 25, 21, 35, 26, 40, 32, 38 }, { 48, 34, 43, 29, 33, 20, 30, 14, 17, 5 } },
  { { 3, 12, 9, 23, 17, 31, 22, 34, 32, 39 }, { 48, 24, 45, 30, 38, 18, 27, 13, 21, 7 } },
  { { 7, 22, 10, 23, 18, 25, 30, 42, 32, 37 }, { 46, 31, 44, 26, 36, 24, 29, 14, 17, 5 } },
  { { 5, 19, 11, 25, 16, 28, 27, 41, 31, 40 }, { 47, 32, 43, 29, 36, 23, 24, 6, 20, 7 } },
  { { 4, 17, 9, 22, 15, 29, 24, 33, 31, 39 }, { 47, 25, 45, 30, 37, 23, 27, 10, 16, 2 } },
  { { 6, 20, 8, 21, 18, 30, 22, 35, 32, 39 }, { 46, 28, 44, 29, 37, 23, 24, 10, 17, 3 } },
  { { 4, 13, 14, 29, 16, 26, 23, 33, 32, 41 }, { 47, 24, 43, 27, 37, 21, 25, 11, 20, 6 } },
  { { 4, 15, 8, 24, 17, 25, 29, 43, 32, 39 }, { 47, 33, 41, 26, 37, 21, 28, 14, 18, 5 } },
}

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

-- The last three things that happened, newest first (see the effects).
local function event(s, kind, seat, t)
  t = t or {}
  s.n = s.n + 1
  t.id, t.kind, t.seat = s.n, kind, seat
  -- A secret cheat may not push out what the others still see.
  -- So the last three of those count, and the last three secret ones of each player.
  local function whose(e) return (e.kind == "saw" or e.kind == "load") and e.seat or 0 end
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

-- Which ladder or snake starts (1) or ends (2) on a cell.
local function which(list, cell, part)
  for i, l in ipairs(list) do
    if l[part] == cell then return i end
  end
  return nil
end
local function peel_at(s, cell)
  for i, c in ipairs(s.peels) do if c == cell then return i end end
  return nil
end
local function gift_at(s, cell)
  for i, g in ipairs(s.gifts) do if g.c == cell then return i end end
  return nil
end
local function somebody(s, cell)
  for i = 1, #s.players do if not s.out[i] and s.pos[i] == cell then return true end end
  return false
end

-- A cell with nothing on it that would move or feed somebody.
local function plain(s, c)
  return c > 1 and c < TOP and not which(s.ladders, c, 1) and not which(s.snakes, c, 1) and not peel_at(s, c) and not gift_at(s, c)
end

local function new_gift(s, kind)
  for _ = 1, 40 do
    local c = math.random(6, 46)
    if plain(s, c) and not somebody(s, c) and not which(s.ladders, c, 2) and not which(s.snakes, c, 2) then
      s.gifts[#s.gifts + 1] = { c = c, k = kind, id = s.n * 10 + #s.gifts }
      return
    end
  end
end

-- What happens on arriving at `p`. `t` collects the way: t.legs (for the picture), and what it
-- uses up. Changes nothing itself, so the screen can ask it too.
local function add_leg(t, k, a, b, more)
  local leg = more or {}
  leg.k, leg.a, leg.b = k, a, b
  t.legs[#t.legs + 1] = leg
end
local function land(s, p, t, blind)
  for _ = 1, 8 do
    local g = gift_at(s, p)
    if g and not t.took[g] then
      t.took[g] = true
      if s.gifts[g].k == "apple" then t.apple = true else t.again = true end
      t.got = s.gifts[g].k
    end
    local peel, l, sn = peel_at(s, p), which(s.ladders, p, 1), which(s.snakes, p, 1)
    if peel and not t.peel[peel] then
      t.peel[peel] = true
      local b = math.max(1, p - SLIP)
      add_leg(t, "slip", p, b)
      p = b
    elseif l then
      local b = s.ladders[l][2]
      if s.cut[l] > 0 and not blind then
        t.cut = l
        add_leg(t, "crack", p, b, { l = l })
        repeat p = p - 1 until p == 1 or plain(s, p)      -- past the foot, so nobody ever rests on one
        add_leg(t, "fall", b, p, { l = l })
        break
      end
      add_leg(t, "climb", p, b, { l = l })
      p = b
    elseif sn then
      if t.apple then
        t.apple, t.fed = false, sn
        add_leg(t, "fed", p, p, { s = sn })
        break
      end
      add_leg(t, "gulp", p, s.snakes[sn][2], { s = sn })
      p = s.snakes[sn][2]
    else
      break
    end
  end
  t.p = p
  return t
end

local function new_trip(s, seat) return { legs = {}, took = {}, peel = {}, apple = s.apple[seat], again = false } end

-- Walks `d` cells (twice as many in double time) from where `seat` is, up to a banana.
-- Past the top it turns round, but not in double time.
local function walk(s, seat, d, blind)
  local t, a = new_trip(s, seat), s.pos[seat]
  local p, up, n = a, 1, 0
  for _ = 1, s.double and d * 2 or d do
    if p == TOP then
      if s.double then break end
      up = -1
    end
    p, n = p + up, n + 1
    if peel_at(s, p) then break end
  end
  add_leg(t, "walk", a, p, { n = n })
  return land(s, p, t, blind)
end

-- Makes a trip true.
local function commit(s, seat, t, id)
  s.pos[seat], s.apple[seat] = t.p, t.apple
  s.trip[seat] = { id = id, legs = t.legs, got = t.got }
  if t.cut then s.cut[t.cut], s.broke[t.cut] = 0, s.broke[t.cut] + 1 end
  local peels, gifts, lost = {}, {}, {}
  for i, c in ipairs(s.peels) do if not t.peel[i] then peels[#peels + 1] = c end end
  for i, g in ipairs(s.gifts) do
    if t.took[i] then lost[#lost + 1] = g.k else gifts[#gifts + 1] = g end
  end
  s.peels, s.gifts = peels, gifts
  for _, k in ipairs(lost) do new_gift(s, k) end
  s.came[seat] = s.n
end

local function last_alone(s, seat)
  if s.rolls < #s.players then return false end
  for i = 1, #s.players do
    if i ~= seat and not s.out[i] and s.pos[i] <= s.pos[seat] then return false end
  end
  return true
end

-- Looks at the time after every walk: double time, then the last round.
local function hasten(s, ts)
  if s.start == 0 then s.start = ts end
  if not s.double and (s.rolls >= DOUBLE[#s.players] or ts - s.start >= DOUBLE_MS) then
    s.double, s.log[1].double = true, true
  end
  if not s.last and ts - s.start >= LAST_MS then
    local n = 0
    for i = 1, #s.players do if not s.out[i] then n = n + 1 end end
    s.last, s.limit = true, math.min(s.limit, s.rolls + n)
  end
end

local function pass(s, ts)
  if s.rolls >= s.limit then s.phase = "over" return end
  s.turns = s.turns + 1
  s.phase, s.turn, s.again, s.since = "roll", next_seat(s, s.turn), 0, ts
end

function init(players)
  local b = BOARDS[math.random(#BOARDS)]
  local s = { players = players, out = {}, pos = {}, came = {}, apple = {}, load = {}, small = {}, nap = {}, trip = {},
              ladders = {}, snakes = {}, cut = {}, broke = {}, peels = {}, gifts = {},
              turn = math.random(#players), phase = "roll", turns = 0, dice = { 6, 5 }, shown = { 6, 5 }, by = 0, start = 0, double = false, last = false, limit = LIMIT[#players], rolls = 0, again = 0, tiny = false, since = 0, n = 0, log = {} }
  for i = 1, #players do
    s.out[i], s.pos[i], s.came[i], s.apple[i], s.load[i], s.small[i], s.nap[i] = false, 1, 0, false, 0, false, false
    s.trip[i] = { id = 0, legs = {} }
  end
  for i = 1, 5 do
    s.ladders[i] = { b[1][i * 2 - 1], b[1][i * 2] }
    s.snakes[i] = { b[2][i * 2 - 1], b[2][i * 2] }
    s.cut[i], s.broke[i] = 0, 0
  end
  for _, k in ipairs({ "apple", "star", "apple" }) do new_gift(s, k) end
  return s
end

local function same_dice(s)
  local d = s.dice
  return d[1] == d[2] or (d[3] ~= nil and (d[3] == d[1] or d[3] == d[2]))
end

local function roll(s, seat, ts, hurried)
  local d = {}
  for i = 1, last_alone(s, seat) and 3 or 2 do d[i] = math.random(6) end
  if s.small[seat] then d = { 1, 2 } end
  if s.load[seat] > 0 then d[1] = s.load[seat] end
  s.rolls = s.rolls + 1
  if s.start == 0 then s.start = ts end
  s.dice, s.by, s.phase = d, seat, "pick"
  s.shown = { d[1], d[2], d[3] }                     -- what the others see: a die loaded later stays a secret
  event(s, "roll", seat, { small = s.small[seat], hurried = hurried, loaded = s.load[seat] > 0 })
  s.tiny, s.small[seat], s.load[seat] = s.small[seat], false, 0
end

local function go(s, seat, d, ts)
  local t = walk(s, seat, d)
  local more = (same_dice(s) or t.again) and s.again < 2 and s.rolls < s.limit
  local e = event(s, "go", seat, { d = d, more = more })
  commit(s, seat, t, e.id)
  if t.p < TOP then hasten(s, ts) end
  if t.p == TOP then s.phase = "over"
  elseif more then s.phase, s.again, s.since, s.turns = "roll", s.again + 1, ts, s.turns + 1
  else pass(s, ts) end
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if s.phase == "over" then return nil, "the match is over" end
  if a.hurry == true then
    if seat == s.turn then return nil, "It is your turn" end
    if s.since == 0 then s.since = ctx.ts return s end      -- the first turn: the clock starts now
    local left = s.since + (s.nap[s.turn] and NAP or HURRY) - ctx.ts
    if left > 0 then return nil, "Give them " .. math.ceil(left / 1000) .. (left > 1000 and " more seconds" or " more second") end
    local who = s.turn
    s.nap[who] = true
    if s.phase == "roll" then roll(s, who, ctx.ts, true) end
    local best, far
    for _, d in ipairs(s.dice) do
      local p = walk(s, who, d, true).p                   -- blind: does not know about a cut ladder
      if far == nil or p > far then best, far = d, p end
    end
    go(s, who, best, ctx.ts)
    return s
  end
  if seat ~= s.turn then return nil, "Not your turn" end
  s.nap[seat] = false
  if a.roll == true then
    if s.phase ~= "roll" then return nil, "Pick a die" end
    roll(s, seat, ctx.ts)
    s.since = ctx.ts
    return s
  end
  if s.phase ~= "pick" then return nil, "Roll first" end
  for _, d in ipairs(s.dice) do
    if a.d == d then
      go(s, seat, d, ctx.ts)
      return s
    end
  end
  return nil, "You did not roll that"
end

-- Gone for good: their piece goes too, and the turn passes on.
function leave(s, uid, ctx)
  local seat = seat_of(s, uid)
  if seat == nil or s.out[seat] then return s end
  s.out[seat] = true
  event(s, "leave", seat, { cell = s.pos[seat] })
  if s.phase ~= "over" and s.turn == seat then pass(s, ctx.ts) end
  return s
end

-- Furthest first; on the same cell, who got there first. Who left is not named
-- and shares the last place.
-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.turns end

function outcome(s)
  if s.phase ~= "over" then return nil end
  local list = {}
  for i = 1, #s.players do if not s.out[i] then list[#list + 1] = i end end
  if #list == 0 then return { draw = true } end
  table.sort(list, function(a, b)
    if s.pos[a] ~= s.pos[b] then return s.pos[a] > s.pos[b] end
    if s.came[a] ~= s.came[b] then return s.came[a] < s.came[b] end
    return a < b
  end)
  for i, seat in ipairs(list) do list[i] = s.players[seat] end
  local top = false
  for i = 1, #s.players do top = top or not s.out[i] and s.pos[i] == TOP end
  return { winner = list[1], ranking = list, message = not top and "Last roll played. The highest wins" or nil }
end

-- ── cheats: also when it is not your turn, one a turn ──

local OVER = "the match is over"

-- Why a cheat cannot hit this player now, or nil.
local function why_not(s, name, seat, to)
  if to == seat then return "Not yourself" end
  if s.out[to] then return "They left" end
  if name == "swap" then
    if s.pos[to] == s.pos[seat] then return "You are on the same cell" end
    if math.abs(s.pos[to] - s.pos[seat]) > REACH then return "Too far away" end
  elseif name == "shrink" then
    if s.small[to] then return "Their dice are tiny already" end
  elseif name == "bite" then
    if s.pos[to] < 7 then return "Too low, nothing to lose" end
  end
  return nil
end

local function victim(s, a, ctx, name)
  local seat = seat_of(s, ctx.uid)
  if s.phase == "over" then return nil, OVER end
  if not whole(a.seat, 1, #s.players) then return nil, "Pick a player" end
  local why = why_not(s, name, seat, a.seat)
  if why then return nil, why end
  return seat, a.seat
end

-- Puts the mouth of a snake on the cell of `to`. The snake whose tail already
-- fits best comes; its tail moves only when none does. `busy`: snakes taken.
local function sic(s, to, busy)
  local p = s.pos[to]
  local best = which(s.snakes, p, 1)
  if best and busy[best] then return nil end
  if not best then
    local score = 99
    for i, sn in ipairs(s.snakes) do
      local d = p - sn[2]
      if not busy[i] and d >= 4 and d <= 11 and math.abs(d - 7) < score then best, score = i, math.abs(d - 7) end
    end
  end
  if not best then
    for i, sn in ipairs(s.snakes) do
      if not busy[i] and (best == nil or math.abs(sn[1] - p) < math.abs(s.snakes[best][1] - p)) then best = i end
    end
    if best == nil then return nil end
    local tail
    for k = 0, 5 do
      local c = p - 5 - (math.random(6) + k) % 6
      if c >= 1 and c < TOP and (c == 1 or plain(s, c)) and not which(s.snakes, c, 2) then tail = c break end
    end
    if tail == nil then
      for c = p - 2, 1, -1 do
        if not which(s.ladders, c, 1) and not which(s.snakes, c, 1) then tail = c break end
      end
    end
    s.snakes[best][2] = tail
  end
  s.snakes[best][1] = p
  busy[best] = true
  return best
end

-- The bite itself: `wait` jumps until the snake is there.
local function bitten(s, to, wait, id)
  local t = new_trip(s, to)
  add_leg(t, "wait", s.pos[to], s.pos[to], { n = wait })
  commit(s, to, land(s, s.pos[to], t), id)
end

function cheat_bite(s, a, ctx)
  local seat, to = victim(s, a, ctx, "bite")
  if seat == nil then return nil, to end
  local sn = sic(s, to, {})
  local e = event(s, "bite", seat, { to = to, s = sn })
  bitten(s, to, 4, e.id)
  return s, { hit = { s.players[to] } }
end

function cheat_feast(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if s.phase == "over" then return nil, OVER end
  local list, busy, hit, eaten = {}, {}, {}, {}
  for i = 1, #s.players do
    if i ~= seat and not s.out[i] and s.pos[i] >= 7 then list[#list + 1] = i end
  end
  if #list == 0 then return nil, "Everybody is too low to bite" end
  table.sort(list, function(x, y) return s.pos[x] > s.pos[y] or (s.pos[x] == s.pos[y] and x < y) end)
  local e = event(s, "feast", seat, { eaten = eaten })
  -- First all snakes go, then all bite. Players on one cell share a snake.
  for _, to in ipairs(list) do
    local there = which(s.snakes, s.pos[to], 1)
    if (there and busy[there]) or sic(s, to, busy) then eaten[#eaten + 1] = to end
  end
  for k, to in ipairs(eaten) do
    bitten(s, to, 3 + k * 2, e.id)
    hit[k] = s.players[to]
  end
  return s, { hit = hit }
end

function cheat_swap(s, a, ctx)
  local seat, to = victim(s, a, ctx, "swap")
  if seat == nil then return nil, to end
  local x, y = s.pos[seat], s.pos[to]
  local e = event(s, "swap", seat, { to = to })
  s.pos[seat], s.pos[to], s.came[seat], s.came[to] = y, x, s.n, s.n
  s.trip[seat] = { id = e.id, legs = { { k = "fly", a = x, b = y } } }
  s.trip[to] = { id = e.id, legs = { { k = "fly", a = y, b = x } } }
  return s, { hit = { s.players[to] } }
end

function cheat_shrink(s, a, ctx)
  local seat, to = victim(s, a, ctx, "shrink")
  if seat == nil then return nil, to end
  local now = s.phase == "pick" and s.turn == to
  if now then s.dice, s.shown, s.tiny = { 1, 2 }, { 1, 2 }, true else s.small[to] = true end
  event(s, "shrink", seat, { to = to, now = now })
  return s, { hit = { s.players[to] } }
end

function cheat_load(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if s.phase == "over" then return nil, OVER end
  if not whole(a.n, 1, 6) then return nil, "Pick a number" end
  local now = s.phase == "pick" and s.turn == seat
  if now then
    for _, d in ipairs(s.dice) do if d == a.n then return nil, "You have that one" end end
    s.dice[1] = a.n
  else
    s.load[seat] = a.n
  end
  event(s, "load", seat, { now = now, d = a.n })
  return s, { hit = {} }
end

function cheat_saw(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if s.phase == "over" then return nil, OVER end
  if not whole(a.ladder, 1, #s.ladders) then return nil, "Pick a ladder" end
  if s.cut[a.ladder] == seat then return nil, "You sawed that one" end
  if s.cut[a.ladder] > 0 then return nil, "Somebody was here before you" end
  s.cut[a.ladder] = seat
  event(s, "saw", seat, { l = a.ladder })
  return s, { hit = {} }
end

local function peel_fits(s, c) return plain(s, c) and not somebody(s, c) end

function cheat_banana(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if s.phase == "over" then return nil, OVER end
  if not whole(a.cell, 1, TOP) then return nil, "Pick a cell" end
  if #s.peels >= PEELS then return nil, "Enough bananas for now" end
  if not peel_fits(s, a.cell) then return nil, "Pick an empty cell" end
  s.peels[#s.peels + 1] = a.cell
  event(s, "banana", seat, { cell = a.cell })
  return s, { hit = {} }
end

-- ═══ the screen ═════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { board = "#5E1C48", quiet = "#3B1430", card = "#33102A", mint = "#98D8C8", dark = "#121212", coral = "#FF6B6B",
            gold = "#FFD93D", white = "#FFFFFF", target = "#994040", dim = "#4A1A3C", back = "#C77BA8", none = "#00000000" }
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E", "#FFA07A", "#B388FF" }
local SHADE = { "#009399", "#99005C", "#998225", "#64881C", "#996049", "#6B5299" }
-- Snakes: bright with dark stripes, and one ink edge around them.
local SKIN = { { "#A6E22E", "#64881C" }, { "#FF6B6B", "#994040" }, { "#B388FF", "#6B5299" }, { "#FFD93D", "#998225" }, { "#4FC3F7", "#2F7594" } }

-- One board of 7 x 8 cells: 7 x 7 to play on, the dice below.
local ROWS, UP = 8, 0
local STEP = 170                        -- ms for one hop; a whole trip is made of such steps
local COVER = 850                       -- the app's curtain at a super

-- The cells are a little closer than 1, so that the board has a rim around them.
local CELL = 0.965
local function xy(c)
  local r, k = (c - 1) // W, (c - 1) % W
  return 4 + ((r % 2 == 0 and k or W - 1 - k) - 3) * CELL, UP + 4 + (3 - r) * CELL
end

local function text(data, size, color, family, weight)
  return { type = "text", data = data, textAlign = "center", maxLines = 1, overflow = "ellipsis", style = "bodyMedium",
           copyWithStyle = { fontSize = size, fontWeight = weight or family and "w800" or "w700", color = color, fontFamily = family, height = 1.1 } }
end
local function icon(name, size, color) return { type = "icon", icon = name, size = size, color = color } end
local function gap(w, h) return { type = "sizedBox", width = w, height = h } end
local function fit(child) return { type = "fittedBox", fit = "scaleDown", child = child } end
local function row(children) return { type = "row", mainAxisSize = "min", mainAxisAlignment = "center", children = children } end
local function middle(child) return { type = "center", child = child } end
local function part(w, h, at, child) return { type = "fractionallySizedBox", widthFactor = w, heightFactor = h, alignment = at, child = child } end
local function round(color, child) return { type = "container", animate = false, decoration = { shape = "circle", color = color }, child = child } end
local function pile(children) return { type = "stack", fit = "expand", children = children } end

-- A die with real dots that fills the room it gets.
local DOTS = {
  { "center" }, { "topRight", "bottomLeft" }, { "topRight", "center", "bottomLeft" },
  { "topLeft", "topRight", "bottomLeft", "bottomRight" }, { "topLeft", "topRight", "center", "bottomLeft", "bottomRight" },
  { "topLeft", "topRight", "centerLeft", "centerRight", "bottomLeft", "bottomRight" },
}
local function die(v, thin, off)
  local dots = {}
  for i, at in ipairs(DOTS[v]) do dots[i] = part(0.29, 0.29, at, round(off and C.back or C.dark)) end
  return { type = "container", animate = false, decoration = { color = off and C.dim or C.white, borderRadius = thin and 5 or 10, border = { color = C.dark, width = thin and 1.5 or 2.5 } },
    child = middle(part(0.66, 0.66, "center", pile(dots))) }
end

-- A thrown die: comes in turning and shows two other sides on the way.
local function thrown(v, k, key)
  local a, b, late = (v + 1) % 6 + 1, (v + 3) % 6 + 1, (k - 1) * 90
  return { type = "motion", key = "m" .. key, from = { rotate = k % 2 == 0 and 1.1 or -0.9, scale = 0.5 }, ms = 620, delay = late, curve = "pop", child =
    { type = "flip", key = "f" .. key, axis = "x", initial = false, flipped = true, ms = 420, delay = late + 40, front = die(a), back =
      { type = "flip", key = "g" .. key, initial = false, flipped = true, ms = 380, delay = late + 230, front = die(b), back = die(v) } } }
end

-- A player: a ball with a face. `mood`: nil, "hurt" or "glad".
local function face(seat, mine, mood, apple)
  local function eye(at) return part(0.44, 1, at, round("#FFFFFF", middle(part(0.46, 0.46, "center", round(C.dark))))) end
  local mouth = mood == "hurt" and part(0.24, 0.24, "bottomCenter", round(C.dark))
    or part(mood == "glad" and 0.5 or 0.32, mood == "glad" and 0.2 or 0.1, "bottomCenter",
      { type = "container", animate = false, decoration = { color = C.dark, borderRadius = mood == "glad" and { bottomLeft = 9, bottomRight = 9 } or 3 } })
  local kids = {
    round(mine and "#FFFFFF" or C.dark),
    middle(part(0.88, 0.88, "center", round(SHADE[seat]))),
    { type = "align", alignment = "center", child = part(0.88, 0.88, "center", { type = "padding", padding = { bottom = 2 }, child = round(SEAT[seat]) }) },
    middle(part(0.66, 0.6, "center", pile({ part(1, 0.56, "topCenter", pile({ eye("centerLeft"), eye("centerRight") })), mouth }))),
  }
  if apple then kids[#kids + 1] = part(0.42, 0.42, "bottomRight", round("#FFFFFF", middle(part(0.8, 0.8, "center", round(C.coral))))) end
  return pile(kids)
end

-- Where a piece stands inside its cell: always the same corner, so nobody
-- jumps aside when somebody comes.
local SPOTS = {
  [2] = { { -0.17, 0.08 }, { 0.17, 0.14 } },
  [3] = { { -0.2, -0.02 }, { 0.2, -0.02 }, { 0, 0.2 } },
  [4] = { { -0.2, -0.08 }, { 0.2, -0.08 }, { -0.2, 0.22 }, { 0.2, 0.22 } },
  [6] = { { -0.25, -0.08 }, { 0.02, -0.14 }, { 0.27, -0.08 }, { -0.25, 0.23 }, { 0.02, 0.19 }, { 0.27, 0.23 } },
}
local function spot(s, seat)
  local o = (SPOTS[#s.players] or SPOTS[6])[seat]
  return o[1], o[2], #s.players <= 3 and 0.62 or #s.players == 4 and 0.56 or 0.5
end

-- The line of a snake that lies from cell a to cell b: gives the point at t, from 0 (mouth) to 1 (tail).
local function curve(a, b)
  local x1, y1 = xy(a)
  local x2, y2 = xy(b)
  local dx, dy = x2 - x1, y2 - y1
  local len = math.max(0.01, math.sqrt(dx * dx + dy * dy))
  local turns, wide = math.pi * (len > 3.4 and 4 or 2), math.min(0.26, len * 0.08)
  local ux, uy, sin = dx / len * wide, dy / len * wide, math.sin
  return function(t)
    local sway = sin(t * turns)
    return x1 + dx * t - uy * sway, y1 + dy * t + ux * sway
  end
end

-- A trip as steps of STEP ms. Gives the stops, and when each leg begins (in ms).
local function walked(trip)
  local stops, from = {}, {}
  local function stop(x, y) stops[#stops + 1] = { x = x, y = y } end
  for i, g in ipairs(trip.legs) do
    from[i] = #stops * STEP
    local x1, y1 = xy(g.a)
    local x2, y2 = xy(g.b)
    if g.k == "walk" then
      local p, up = g.a, 1
      for _ = 1, g.n do
        if p == TOP then up = -1 end
        p = p + up
        stop(xy(p))
      end
    elseif g.k == "climb" then
      for k = 1, 5 do stop(x1 + (x2 - x1) * k / 5, y1 + (y2 - y1) * k / 5) end
    elseif g.k == "crack" then
      for k = 1, 3 do stop(x1 + (x2 - x1) * k / 4, y1 + (y2 - y1) * k / 4) end
      stop(x1 + (x2 - x1) * 0.74, y1 + (y2 - y1) * 0.74)
    elseif g.k == "fall" then
      stop(x2, y2)
      stop(x2, y2 + 0.01)
    elseif g.k == "gulp" then
      local at = curve(g.a, g.b)
      for k = 1, 6 do stop(at(k / 6)) end
    elseif g.k == "slip" then
      for c = g.a - 1, g.b, -1 do stop(xy(c)) end
    else                                -- "wait" and "fed": jumps on the spot
      for k = 1, g.n or 2 do stop(x1, y1 + 0.01 * (k % 2)) end
    end
  end
  return { stops, from, #stops * STEP }
end
local seen = {}                         -- worked out once in each view
local function steps_of(s, trip)
  local w = seen[trip] or walked(trip)
  seen[trip] = w
  return w[1], w[2], w[3]
end

local function name_of(s, ctx, seat) return ctx.names[s.players[seat]] or "Player " .. seat end

-- What just happened, as effects. Each has an id made of the event's number,
-- so it plays once.
local function effects_of(s, ctx, e, me, list)
  local n = 0
  local function add(f)
    n = n + 1
    f.id = "e" .. e.id .. "." .. n
    list[#list + 1] = f
  end
  local function at(cell) local x, y = xy(cell) return { x = x, y = y } end
  local function say(words, cell, wait, color, size)
    local x, y = xy(cell)
    -- Words rise: near the top they start under the cell, or they would cover the players.
    add({ fx = "text", text = words, at = { x = math.max(2, math.min(6, x)), y = y < 3 and y + 1.2 or y - 0.55 }, delay = wait, color = color, size = size or 0.85, ms = 900 })
  end
  -- The way of one piece: every hop is heard, every misfortune is shouted.
  local function tell(seat)
    local trip = s.trip[seat]
    if trip.id ~= e.id then return end
    local _, from, done = steps_of(s, trip)
    local mine = seat == me
    for i, g in ipairs(trip.legs) do
      local t = from[i]
      if g.k == "walk" then
        for k = 1, g.n do add({ sound = "place", buzz = mine and "tick" or false, delay = k * STEP - 30 }) end
        if g.b == TOP then add({ fx = "shockwave", at = at(TOP), delay = g.n * STEP, color = C.gold, size = 2, sound = false }) end
      elseif g.k == "climb" then
        add({ sound = "whoosh", delay = t })
        for k = 1, 5 do add({ sound = "coin", delay = t + k * STEP - 40 }) end
        add({ fx = "confetti", at = at(g.b), delay = t + 5 * STEP, count = 26 })
        say("+" .. g.b - g.a, g.b, t + 5 * STEP, C.mint, 1.2)
      elseif g.k == "gulp" then
        add({ fx = "shake", power = mine and 1 or 0.5, delay = t, sound = "hit", buzz = mine and "heavy" or "light" })
        say("GULP!", g.a, t, C.coral, 1.2)
        add({ fx = "smoke", at = at(g.b), delay = t + 6 * STEP, size = 1.4 })
        add({ sound = "pop", delay = t + 6 * STEP })
        say("-" .. g.a - g.b, g.b, t + 6 * STEP, C.coral, 1.2)
      elseif g.k == "slip" then
        add({ fx = "burst", at = at(g.a), delay = t, color = C.gold, size = 1.2, sound = "steal", buzz = mine and "heavy" or "light" })
        say("SLIP!", g.a, t, C.coral, 1.2)
      elseif g.k == "crack" then
        add({ sound = "coin", delay = t + STEP })
        add({ fx = "hit", at = at(g.a), to = at(g.a), delay = t + 3 * STEP, size = 1.5, sound = "explode", buzz = mine and "heavy" or "medium" })
        say("SNAP!", g.b, t + 3 * STEP, C.coral, 1.2)
      elseif g.k == "fall" then
        add({ fx = "smoke", at = at(g.b), delay = t + STEP, size = 1.4 })
        add({ fx = "shake", power = 0.6, delay = t + STEP, sound = "hit" })
      elseif g.k == "fed" then
        add({ fx = "burst", at = at(g.a), delay = t, color = C.coral, size = 1.2, sound = "coin" })
        say("YUM!", g.a, t, C.mint, 1.2)
      end
    end
    if trip.got then
      say(trip.got == "apple" and "SNAKE FOOD!" or "ROLL AGAIN!", trip.legs[1].b, from[2] or done, C.gold, 0.85)
      add({ sound = "coin", delay = from[2] or done })
    end
    if s.pos[seat] == TOP and s.phase == "over" then
      add({ fx = "confetti", at = at(TOP), delay = done, count = 90 })
      add({ fx = "text", text = seat == me and "YOU MADE IT!" or "TO THE TOP!", at = { x = 4, y = 3.4 }, delay = done, color = C.gold, size = 1.3, ms = 1000, sound = "go" })
    end
    return done
  end

  if e.kind == "go" then
    local done = tell(e.seat) or 0
    if e.double then
      add({ fx = "text", text = "DOUBLE TIME!", at = { x = 4, y = 4 }, delay = done + 150, color = C.gold, size = 1.35, ms = 1500, sound = "go", buzz = "heavy" })
      add({ fx = "text", text = "EVERY DIE x2", at = { x = 4, y = 5.3 }, delay = done + 300, color = C.white, size = 0.8, ms = 1500, sound = false })
      add({ fx = "shockwave", at = { x = 4, y = 4 }, delay = done + 150, color = C.gold, size = 7 })
      add({ fx = "shake", power = 0.7, delay = done + 150 })
    end
    if e.more and s.trip[e.seat].got ~= "star" then
      add({ fx = "text", text = "A PAIR! AGAIN!", at = { x = 4, y = 7.4 }, delay = done, color = SEAT[e.seat], size = 0.8, ms = 900, sound = "coin" })
    end
  elseif e.kind == "roll" then
    for i = 0, 3 do add({ sound = "tick", delay = i * 90 }) end
    add({ fx = "shockwave", at = { x = 4, y = 8 }, delay = 420, color = SEAT[e.seat], size = 1.4, sound = "place", buzz = e.seat == me and "medium" or false })
    if e.hurried then add({ fx = "text", text = "TOO SLOW!", at = { x = 4, y = 7.1 }, color = C.gold, size = 0.8 }) end
    if e.small then add({ fx = "text", text = "TINY DICE!", at = { x = 4, y = 7.1 }, color = C.coral, size = 0.9, delay = 450, ms = 900, sound = "lose" }) end
  elseif e.kind == "leave" then
    add({ fx = "smoke", at = at(e.cell), size = 1.8, sound = "whoosh" })
  elseif e.kind == "bite" then
    add({ sound = "whoosh", buzz = e.to == me and "heavy" or false })
    tell(e.to)
  elseif e.kind == "feast" then
    add({ fx = "text", text = "FEAST!", at = { x = 4, y = 2 }, color = C.coral, size = 1.7, ms = 800, sound = "fire", buzz = "heavy" })
    add({ fx = "shake", power = 1.4 })
    for _, seat in ipairs(e.eaten) do tell(seat) end
  elseif e.kind == "swap" then
    add({ sound = "whoosh" })
    add({ fx = "lightning", at = at(s.pos[e.seat]), to = at(s.pos[e.to]), color = SEAT[e.seat], sound = "zap" })
    add({ fx = "burst", at = at(s.pos[e.seat]), delay = 700, color = SEAT[e.seat], size = 1.4 })
    add({ fx = "burst", at = at(s.pos[e.to]), delay = 700, color = SEAT[e.to], size = 1.4 })
  elseif e.kind == "shrink" then
    add({ fx = "shockwave", at = { anchor = "seat" .. e.to }, color = C.coral, size = 1.6, sound = "whoosh" })
    add({ fx = "text", text = "TINY!", at = e.now and { x = 4, y = 7.4 } or { anchor = "seat" .. e.to }, color = C.coral, size = 0.8, delay = 120, ms = 900 })
  elseif e.kind == "load" then
    if e.seat ~= me then return end                  -- a secret
    if e.now then add({ fx = "sparks", at = { x = 4, y = 8 }, color = C.gold, size = 1.4, count = 20, sound = "zap" })
    else add({ fx = "text", text = "NEXT ROLL: " .. e.d, at = { x = 4, y = 7.4 }, color = C.gold, size = 0.8, ms = 900, sound = "tick" }) end
  elseif e.kind == "saw" and e.seat == me then
    local l = s.ladders[e.l]
    add({ fx = "sparks", at = at(l[1]), color = C.gold, size = 1.2, count = 24, sound = "slash" })
  elseif e.kind == "banana" then
    add({ fx = "burst", at = at(e.cell), color = C.gold, size = 1.2, delay = 380, sound = "place" })
  end
end

local PIECES = 15                       -- round parts of a snake's body, each with its dark edge below

-- The line under the banner while somebody else plays.
local function cheat_line(ctx)
  for _, c in pairs(ctx.cheats or {}) do
    if c.used then return "You cheated this turn" end
  end
  return "Good time for a cheat"
end

function view(s, ctx)
  seen = {}
  local result = ctx.outcome or outcome(s)
  local eyes = seat_of(s, ctx.me)
  local me = eyes or 1
  local on = s.phase ~= "over" and not result
  local arming = on and ctx.arming or nil
  local my_turn = on and s.turn == eyes and not s.out[me]
  local items, taps, list = {}, {}, {}
  local function put(it) items[#items + 1] = it end
  local function tap(x, y, w, h, data) taps[#taps + 1] = { x = x, y = y, w = w, h = h, onTap = { actionType = "move", data = data } } end

  -- After a super the app holds the pieces, but not the widgets on them, and
  -- only for those it hits or who did it.
  local last = nil
  for i = #s.log, 1, -1 do
    local e = s.log[i]
    -- A secret cheat changes nothing for the others, not even when things show.
    if e.seat == me or e.kind ~= "saw" and e.kind ~= "load" then last = e end
  end
  local held = {}
  for _, e in ipairs(s.log) do
    if e.kind == "feast" then
      held[e.id] = e.seat == me and COVER or 0
      for _, seat in ipairs(e.eaten) do if seat == me then held[e.id] = COVER end end
    end
  end
  -- How long the last trip still takes: whose turn it is shows after it.
  local busy = 0
  if last and last.kind == "go" then local _, _, t = steps_of(s, s.trip[last.seat]) busy = math.max(t, 520) end

  -- ── the board ──
  -- The table stays as it is: double time and aiming show on an edge.
  put({ id = "board", x = 4, y = UP + 4, w = 7.06, h = 7.06, z = -60, shape = "box", radius = 0.04, color = C.board, enter = "none",
        edge = arming and C.coral or s.double and on and C.gold or C.board, border = 0.01 })
  for c = 1, TOP do
    local x, y = xy(c)
    local goal = c == TOP
    put({ id = "cell" .. c, x = x, y = y, size = 0.92, z = goal and -40 or -45, shape = "box", radius = 0.16, color = goal and C.gold or c % 2 == 0 and C.quiet or C.card,
          edge = goal and C.dark or nil, border = goal and 0.05 or nil, enter = "none" })
    -- The number sits on a tab, so it can be read over a snake or a ladder too.
    put({ id = "tab" .. c, x = x - 0.225, y = y - 0.28, w = 0.47, h = 0.32, z = 19, shape = "box", radius = 0.3, color = goal and C.gold or c % 2 == 0 and C.quiet or C.card, enter = "none" })
    put({ id = "n" .. c, x = x - 0.225, y = y - 0.26, size = 0.6, z = 20, shape = "none", text = tostring(c), ink = goal and C.dark or C.white, enter = "none" })
  end
  local gx, gy = xy(TOP)
  put({ id = "cup", x = gx + 0.03, y = gy + 0.12, size = 0.6, z = -39, shape = "none", icon = "emoji_events_rounded", ink = C.dark, enter = "none" })

  local dice = me == s.by and s.dice or s.shown

  -- Ladders. A sawn one falls apart when the piece is on it, and a new one
  -- stands there after that.
  local snap = {}
  for _, e in ipairs(s.log) do
    for seat = 1, #s.players do
      local trip = s.trip[seat]
      if trip.id == e.id then
        local _, from = steps_of(s, trip)
        for i, g in ipairs(trip.legs) do if g.k == "crack" then snap[g.l] = from[i] + 3 * STEP end end
      end
    end
  end
  for i, l in ipairs(s.ladders) do
    local x1, y1 = xy(l[1])
    local x2, y2 = xy(l[2])
    local dx, dy = x2 - x1, y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    local ux, uy = dx / len, dy / len
    local turn = math.atan(dy, dx) / (2 * math.pi)
    local aim = arming == "saw" and s.cut[i] == 0
    local mark = eyes and s.cut[i] == eyes
    local function draw(age, wait, falls)
      local function bar(k, x, y, w, h, color, z, r, line)
        put({ id = "l" .. i .. "." .. age .. "." .. k, x = falls and x + (k % 3 - 1) * 0.7 or x, y = falls and y + 3 + k % 4 * 0.5 or y, w = w, h = h, z = z, shape = "box", radius = 0.3,
              edge = line and C.dark, border = line, color = color, rotate = falls and r + (k % 2 == 0 and 0.4 or -0.5) or r, opacity = falls and 0 or 1, delay = wait, ms = falls and 650 or nil,
              enter = wait > 0 and "fade" or "none", leave = "none" })
      end
      local rungs = math.max(3, math.floor(len / 0.36))
      for k = 1, rungs do
        local t = (k - 0.5) / rungs
        bar(k + 2, x1 + dx * t, y1 + dy * t, 0.34, 0.13, aim and "#FFB5B5" or C.mint, 1, turn + 0.25, 0.2)
      end
      for k = 1, 2 do
        local o = k == 1 and 0.17 or -0.17
        bar(k, x1 + dx / 2 - uy * o, y1 + dy / 2 + ux * o, len + 0.3, 0.15, aim and C.coral or C.white, 2, turn, 0.2)
      end
    end
    if snap[i] then
      draw(s.broke[i] - 1, snap[i], true)
      draw(s.broke[i], snap[i] + 700)
    else
      draw(s.broke[i], 0)
    end
    if mark then
      put({ id = "cut" .. i .. "." .. s.broke[i], x = x1 + dx * 0.74, y = y1 + dy * 0.74, size = 0.56, z = 21, shape = "circle", color = C.coral, edge = C.dark, border = 0.08, icon = "carpenter_rounded", ink = C.dark })
    end
    if aim then
      for k = 1, 2 do
        local x, y = xy(l[k])
        put({ id = "aim" .. i .. "." .. k, x = x, y = y, size = 0.91, z = -5, shape = "box", radius = 0.2, color = C.target, edge = C.coral, border = 0.06, pulse = true, enter = "fade", leave = "fade" })
      end
      for k = 0, 4 do tap(x1 + dx * k / 4, y1 + dy * k / 4, 0.95, 0.95, { ladder = i }) end
    end
  end

  -- Snakes: a body of round parts, thinner to the tail, and a head that looks
  -- at who is nearest.
  for i, sn in ipairs(s.snakes) do
    local hx, hy = xy(sn[1])
    local skin, along = SKIN[i], curve(sn[1], sn[2])
    for k = 1, PIECES do
      local t = k / PIECES
      local x, y = along(t)
      local wide = 0.44 - 0.18 * t * t
      put({ id = "s" .. i .. "o" .. k, x = x, y = y, size = wide + 0.1, z = 8, shape = "circle", color = C.dark, pulse = true, ms = 520, delay = k * 10, enter = "none" })
      put({ id = "s" .. i .. "." .. k, x = x, y = y, size = wide, z = 10 - t, shape = "circle", color = skin[k % 3 > 0 and 1 or 2],
            pulse = true, ms = 520, delay = k * 10, enter = "none" })
    end
    local nx, ny = along(0.08)
    local fx, fy = hx - nx, hy - ny
    local fl = math.max(0.01, math.sqrt(fx * fx + fy * fy))
    fx, fy = fx / fl, fy / fl
    local near, look = 99, { 0, 1 }
    for seat = 1, #s.players do
      if not s.out[seat] then
        local px, py = xy(s.pos[seat])
        local dx, dy = px - hx, py - hy
        local d = math.sqrt(dx * dx + dy * dy)
        if d < near and d > 0 then near, look = d, { dx / d, dy / d } end
      end
    end
    local function head(name, x, y, w, h, z, shape, color, r)
      put({ id = "s" .. i .. name, x = x, y = y, w = w, h = h, z = z, shape = shape, color = color, rotate = r, ms = 520, enter = "none" })
    end
    local r = math.atan(fy, fx) / (2 * math.pi)
    head("t", hx + fx * 0.42, hy + fy * 0.42, 0.3, 0.06, 10.5, "box", C.coral, r)
    put({ id = "s" .. i .. "h", x = hx, y = hy, size = near < 2.2 and 0.72 or 0.64, z = 11, shape = "circle", color = skin[1], edge = C.dark, border = 0.08, pulse = true, ms = 520, enter = "none" })
    for k = -1, 1, 2 do
      local ex, ey = hx + fx * 0.08 - fy * 0.16 * k, hy + fy * 0.08 + fx * 0.16 * k
      head("e" .. k, ex, ey, 0.24, 0.24, 12, "circle", C.white)
      head("p" .. k, ex + look[1] * 0.05, ey + look[2] * 0.05, 0.13, 0.13, 13, "circle", C.dark)
    end
  end

  -- Apples, stars, bananas.
  for _, g in ipairs(s.gifts) do
    local x, y = xy(g.c)
    if g.k == "apple" then
      put({ id = "g" .. g.id, x = x + 0.08, y = y + 0.12, size = 0.52, z = 14, shape = "circle", color = C.coral, edge = C.dark, border = 0.1, delay = busy, leave = "burst" })
      put({ id = "g" .. g.id .. "l", x = x + 0.15, y = y - 0.16, w = 0.26, h = 0.14, z = 15, shape = "circle", color = "#A6E22E", edge = C.dark, border = 0.18, rotate = -0.1, delay = busy })
    else
      put({ id = "g" .. g.id, x = x + 0.06, y = y + 0.1, size = 0.68, z = 14, shape = "star", color = C.gold, edge = C.dark, border = 0.05, delay = busy, leave = "burst" })
    end
  end
  for _, c in ipairs(s.peels) do
    local x, y = xy(c)
    y = y + 0.1
    for k = -1, 1 do
      put({ id = "b" .. c .. "." .. k, x = x + k * 0.15, y = y + 0.06 + math.abs(k) * 0.03, w = 0.2, h = 0.46, z = 14 - math.abs(k), shape = "box", radius = 0.5, color = C.gold, edge = C.dark, border = 0.14,
            rotate = -k * 0.14, from = { x = x + k * 0.15, y = y - 3 }, style = "drop" })
    end
    put({ id = "b" .. c .. ".t", x = x, y = y - 0.16, w = 0.14, h = 0.14, z = 15, shape = "box", color = C.dark, from = { x = x, y = y - 3.2 }, style = "drop" })
  end

  -- ── the pieces ──
  local lead = 0
  for seat = 1, #s.players do if not s.out[seat] then lead = math.max(lead, s.pos[seat]) end end
  for n = 1, #s.players do
    local seat = (me + n - 1) % #s.players + 1       -- mine last, on top
    if not s.out[seat] then
      local ox, oy, size = spot(s, seat)
      local trip = s.trip[seat]
      local stops, from, total = steps_of(s, trip)
      local late = held[trip.id] or 0
      local x, y = xy(s.pos[seat])
      local mood
      -- The face goes into a snake at `hide` and comes out at the next `show`.
      local copies, show, spin = {}, 0, nil
      local function copy(hide)
        local f = face(seat, seat == eyes, mood, s.apple[seat])
        local k = #copies + 1
        f = { type = "motion", key = "in" .. trip.id .. "." .. k, from = show > 0 and { scale = 0.1, opacity = 0 } or nil, delay = show, ms = 300, curve = "pop", child = f }
        if hide then f = { type = "motion", key = "out" .. trip.id .. "." .. k, from = { scale = 1, opacity = 1 }, scale = 0.3, opacity = 0, delay = hide, ms = 130, child = f } end
        copies[k] = f
      end
      for i, g in ipairs(trip.legs) do
        if g.k == "gulp" then
          copy(late + from[i] + 60)
          mood, show = "hurt", late + (from[i + 1] or total) - 40
        elseif g.k == "slip" then spin, mood = from[i] + late, "hurt"
        elseif g.k == "fall" then mood = "hurt"
        elseif g.k == "climb" then mood = "glad" end
      end
      copy()
      local child = #copies == 1 and copies[1] or pile(copies)
      if spin then child = { type = "motion", key = "spin" .. trip.id, from = { rotate = 0 }, rotate = 2, delay = spin, ms = 640, child = child } end
      local fly = trip.legs[1] and trip.legs[1].k == "fly"
      local path = {}
      for k = 1, #stops - 1 do path[k] = { x = stops[k].x + ox, y = stops[k].y + oy } end
      put({ id = "p" .. seat, x = x + ox + trip.id % 2 * 0.004, y = y + oy, size = size, z = 30 + n, style = fly and "glide" or "hop", arc = fly and (seat % 2 == 0 and 1.6 or -1.6) or nil,
            path = path, ms = fly and 700 or math.max(STEP, total), leave = "burst", enter = "none", child = child })
      -- Being eaten: the mouth over the piece, then a lump on its way down.
      if last and trip.id >= last.id - 2 then
        for i, g in ipairs(trip.legs) do
          if g.k == "gulp" then
            local t, mx, my = from[i], xy(g.a)
            put({ id = "maw" .. seat .. "." .. trip.id .. "." .. i, x = mx, y = my, size = 1.25, z = 60, enter = "none", leave = "none", child =
              { type = "motion", from = { opacity = 1, scale = 1 }, opacity = 0, scale = 0.6, delay = late + t + 330, ms = 160, child =
                { type = "motion", from = { opacity = 0, scale = 0.2 }, delay = math.max(0, late + t - 60), ms = 170, curve = "pop", child =
                  round(SKIN[g.s][1], middle(part(0.7, 0.7, "center", round(C.target, pile({
                    part(0.14, 0.3, "topLeft", gap()),
                    { type = "align", alignment = "topCenter", child = part(0.62, 0.3, "topCenter", { type = "row", mainAxisAlignment = "spaceBetween", children = {
                      { type = "container", width = 5, height = 11, decoration = { color = "#FFFFFF", borderRadius = 3 } }, { type = "container", width = 5, height = 11, decoration = { color = "#FFFFFF", borderRadius = 3 } } } }) },
                    part(0.4, 0.34, "bottomCenter", round(C.coral)) }))))) } } })
            local way, along = {}, curve(g.a, g.b)
            for k = 1, 7 do local lx, ly = along(k / 8) way[k] = { x = lx, y = ly } end
            local ex, ey = xy(g.b)
            put({ id = "lump" .. seat .. "." .. trip.id .. "." .. i, x = ex + ox, y = ey + oy, from = { x = mx, y = my }, path = way, size = 0.46, z = 10.8, shape = "none",
                  delay = t + 150, ms = 6 * STEP - 150, style = "glide", leave = "none", child =
              { type = "motion", from = { opacity = 1 }, opacity = 0, delay = late + from[i] + 6 * STEP - 60, ms = 80, child =
                { type = "motion", from = { opacity = 0 }, delay = late + from[i] + 120, ms = 60, child = round(SHADE[seat], middle(part(0.84, 0.84, "center", round(SEAT[seat])))) } } })
          end
        end
      end
      if arming and why_not(s, arming, me, seat) == nil and (arming == "bite" or arming == "swap" or arming == "shrink") then
        put({ id = "aimp" .. seat, x = x, y = y, size = 0.92, z = -5, shape = "box", radius = 0.2, color = C.target, edge = C.coral, border = 0.06, pulse = true, enter = "fade", leave = "fade" })
        tap(x, y, 1, 1, { seat = seat })
      end
      if on and not arming and s.turn == seat then
        put({ id = "ring" .. seat .. "." .. s.rolls .. s.phase .. trip.id, x = x + ox, y = y + oy, size = size * 1.5, z = 24, shape = "ring", color = SEAT[seat], pulse = true,
              delay = last and trip.id >= last.id - 2 and s.phase == "roll" and math.max(busy, total) or 0, enter = "fade", leave = "none" })
      end
    end
  end

  -- ── the players, above the board ──
  -- `still`: how long until everything lies still. Then the numbers and the turn change.
  local count, plates, still = #s.players, {}, busy
  for seat = 1, count do
    local trip = s.trip[seat]
    if last and trip.legs[1] and trip.id == last.id then
      local _, _, total = steps_of(s, trip)
      still = math.max(still, (held[trip.id] or 0) + total)
    end
    -- An apple in hand, tiny dice to come, and the number I loaded.
    local signs = {}
    local function sign(child, color)
      signs[#signs + 1] = { type = "container", width = 22, height = 22, alignment = "center", decoration = { color = color, borderRadius = 7 }, child = child }
    end
    if s.apple[seat] then sign(icon("restaurant_rounded", 16, C.dark), C.coral) end
    if s.small[seat] then sign(icon("compress_rounded", 16, C.dark), C.coral) end
    if seat == eyes and s.load[seat] > 0 then sign(text(tostring(s.load[seat]), 15, C.dark, "Orbitron"), C.gold) end
    -- The signs stand beside the number, so a plate never grows and the board never moves.
    local value, badges = s.out[seat] and "left" or tostring(s.pos[seat]), nil
    if #signs > 0 then
      local lit = on and s.turn == seat
      table.insert(signs, 1, text(value, 26, lit and C.dark or C.white, "Orbitron"))
      table.insert(signs, 2, { type = "sizedBox", width = 4 })
      value, badges = nil, { type = "sizedBox", height = 33, child = fit(row(signs)) }
    end
    local aim = arming and why_not(s, arming, me, seat) == nil and (arming == "bite" or arming == "swap" or arming == "shrink")
    plates[seat] = { seat = seat, name = seat == eyes and "You" or name_of(s, ctx, seat), value = value, out = s.out[seat] and true or false,
                     child = badges, onTap = aim and { actionType = "move", data = { seat = seat } } or nil }
  end

  -- ── the dice, in a tray below the board ──
  local mid = 8.02
  put({ id = "tray", x = 4, y = mid, w = 6.94, h = 0.98, z = -50, shape = "box", radius = 0.2, color = C.card, enter = "none" })
  local function roll_button(id, words, wait)
    put({ id = "roll" .. id, x = 4, y = mid, w = 4.6, h = 0.86, z = 50, shape = "box", radius = 0.2, delay = wait, enter = "fade", leave = "none", color = C.gold, pulse = true })
    put({ id = "rollt" .. id, x = 4, y = mid, w = 4.3, h = 0.8, z = 51, delay = wait, enter = "fade", leave = "none", child =
      middle(fit(row({ icon("casino_rounded", 24, C.dark), gap(8), text(words, 18, C.dark, "Orbitron") }))) })
  end
  -- What the banner says.
  local say, line, sign, mine = "GAME OVER", "", "hourglass_top_rounded", false
  local who = name_of(s, ctx, s.turn)
  if arming == "load" then
    for v = 1, 6 do
      local have = false                  -- on my dice already
      if my_turn and s.phase == "pick" then
        for _, d in ipairs(s.dice) do have = have or d == v end
      end
      put({ id = "want" .. v, x = v * 1.12 + 0.08, y = mid, size = 0.98, z = 50, pulse = not have, child = die(v, false, have) })
      if not have then
        tap(v * 1.12 + 0.08, mid, 1.12, 1.4, { n = v })
      end
    end
    say, line, sign = "WHICH NUMBER?", "That is what you roll", "casino_rounded"
  elseif arming then
    local some = arming == "saw" or arming == "banana"
    for seat = 1, count do some = some or why_not(s, arming, me, seat) == nil end
    some = some and not (arming == "banana" and #s.peels >= PEELS)
    say = arming == "saw" and "PICK A LADDER" or arming == "banana" and (#s.peels < PEELS and "PICK A CELL" or "NO MORE BANANAS") or some and "PICK A PLAYER"
      or arming == "swap" and "NOBODY WITHIN 12 CELLS" or arming == "bite" and "ALL ARE TOO LOW" or "ALL ARE TINY ALREADY"
    line, sign, mine = some and "Tap the red ones" or "Try another cheat", some and "touch_app_rounded" or "block_rounded", some
    if arming == "banana" and #s.peels < PEELS then
      for c = 2, TOP - 1 do
        if peel_fits(s, c) then
          local x, y = xy(c)
          put({ id = "ac" .. c, x = x, y = y, size = 0.92, z = -5, shape = "box", radius = 0.16, color = C.target, edge = C.coral, border = 0.06, enter = "fade", leave = "fade" })
          tap(x, y, 1, 1, { cell = c })
        end
      end
    end
  elseif on and s.phase == "pick" then
    local n = #dice
    local big = s.tiny and 0.7 or 1.04
    for k, d in ipairs(dice) do
      local x = 4 + (k - (n + 1) / 2) * 1.75
      local key = s.rolls .. "." .. k .. "." .. d .. (s.tiny and "t" or "")
      put({ id = "die" .. key, x = x, y = mid, size = big, z = 52, from = { x = my_turn and 8.6 or -0.6, y = mid - 0.3 }, arc = 0.7, ms = 520, delay = (k - 1) * 90, leave = "none", child = thrown(d, k, key) })
      if s.double then
        put({ id = "x2" .. key, x = x + big * 0.52, y = mid - big * 0.42, size = 0.62, z = 56, shape = "circle", color = C.gold, edge = C.dark, border = 0.08, text = "x2", ink = C.dark, delay = 620, enter = "pop", leave = "none" })
      end
      if my_turn then
        put({ id = "dl" .. key, x = x, y = mid, size = big + 0.18, z = 49, shape = "box", radius = 0.26, color = SEAT[me], pulse = true, delay = 620, enter = "fade", leave = "none" })
        tap(x, mid, 1.7, 1.7, { d = d })
      end
    end
    if my_turn then
      -- Where each die leads: a light on the cell, and what waits there.
      local seen = {}
      for _, d in ipairs(s.dice) do
        if not seen[d] then
          seen[d] = true
          local t = walk(s, me, d, true)
          local c = t.legs[1].b
          local x, y = xy(c)
          local color = t.p > c and C.mint or t.p < c and C.coral or C.white
          put({ id = "to" .. s.rolls .. "." .. d, x = x, y = y, size = 0.96, z = 16, shape = "box", radius = 0.2, color = color .. "@35", edge = color, border = 0.09, pulse = true, delay = 620, enter = "fade", leave = "fade" })
          put({ id = "td" .. s.rolls .. "." .. d, x = x + 0.27, y = y - 0.27, size = 0.48, z = 70, delay = 620, enter = "fade", leave = "none", child = die(d, true) })
          tap(x, y, 1, 1, { d = d })
        end
      end
      say, mine, sign = "PICK A DIE", true, "touch_app_rounded"
      line = n == 3 and "Last place gets 3 dice" or s.double and "It counts double" or "Tap the one you want to walk"
    else
      say, line = string.upper(who) .. " IS CHOOSING", cheat_line(ctx)
    end
  elseif on or busy > 0 then
    local id = s.turn .. "." .. s.rolls
    -- The chosen die stays until the piece is there.
    if last and last.kind == "go" then
      for k, d in ipairs(s.dice) do
        if d == last.d then
          d = dice[k]
          local key = s.rolls .. "." .. k .. "." .. d .. (s.tiny and "t" or "")
          put({ id = "die" .. key, x = 4 + (k - (#s.dice + 1) / 2) * 1.75, y = mid, size = s.tiny and 0.7 or 1.04, z = 52, opacity = 0, delay = busy - 260, leave = "none", child = thrown(d, k, key) })
          break
        end
      end
    end
    if on and my_turn then
      roll_button(id, s.again > 0 and "ROLL AGAIN" or "ROLL THE DICE", busy)
      say, line, sign, mine = s.again > 0 and "ROLL AGAIN!" or "YOUR TURN", "Then pick the die you want to walk", "touch_app_rounded", true
      tap(4, mid, 7, 1.2, { roll = true })
    elseif on then
      say, line = string.upper(who) .. "'S TURN", cheat_line(ctx)
    end
  end
  if on and not arming and not my_turn and eyes and not s.out[me] then
    put({ id = "hurryb", x = 6.72, y = mid, w = 1.42, h = 0.86, z = 49, shape = "box", radius = 0.2, color = C.white, enter = "none" })
    put({ id = "hurry", x = 6.72, y = mid, w = 1.3, h = 0.8, z = 50, enter = "none", child =
      middle(fit({ type = "column", mainAxisSize = "min", children = { icon("hourglass_bottom_rounded", 18, C.dark), text("HURRY", 16, C.dark) } })) })
    tap(6.7, mid, 1.5, 1.2, { hurry = true })
  end
  local left, ahead = s.limit - s.rolls, DOUBLE[count] - s.rolls
  if on and not arming and (not s.double and ahead <= 6 or left <= 12 or s.double and s.phase == "roll") then
    put({ id = "leftb", x = 1.1, y = mid, w = 1.1, h = 0.86, z = 49, shape = "box", radius = 0.2, color = C.gold })
  end
  if on and not s.double and ahead <= 6 and not arming then
    put({ id = "left", x = 1.1, y = mid, w = 1, h = 0.82, z = 50, child = middle(fit({ type = "column", mainAxisSize = "min", children = {
      text("x2", 18, C.dark, "Orbitron"), text(ahead <= 1 and "next" or "in " .. ahead, 16, C.dark) } })) })
  elseif on and (left <= 12 or s.double and s.phase == "roll") and not arming then
    put({ id = "left", x = 1.1, y = mid, w = 1, h = 0.82, z = 50, child = middle(fit({ type = "column", mainAxisSize = "min", children = {
      text(left > 12 and "x2" or left == 0 and "LAST" or tostring(left), 18, C.dark, "Orbitron"), text(left > 12 and "dice" or left == 0 and "roll" or left == 1 and "roll left" or "rolls left", 15, C.dark) } })) })
  end

  for i = #s.log, 1, -1 do effects_of(s, ctx, s.log[i], me, list) end
  local after = { id = last and last.id or 0, ms = still }
  return { type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch", children = {
    { type = "seats", me = me, turn = on and s.turn or nil, items = plates, stack = true, after = after },
    { type = "sprites", cols = W, rows = ROWS, touch = false,
      items = items, taps = taps, effects = list, label = "Snakes and Ladders board" },
    { type = "banner", text = say, hint = line, icon = sign, mine = mine, hidden = not on, after = after },
  } }
end

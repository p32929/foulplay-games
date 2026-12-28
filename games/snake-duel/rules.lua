-- Snake Duel, a live game on the clock for two players.
--
-- Two snakes share one box and never stop. Eat to grow, make the other one
-- crash. First to 3 rounds wins. A round starts still (nobody dies before they
-- look), and after 20 seconds the walls close in, so every round ends.
--
-- Every clash, decided:
--   Head to head       the longer snake wins. Same length: a dead heat.
--   Both crash at once the longer snake takes the round. Same length: a dead heat.
--   Dead heat          nobody scores. The third one ends the match.
--   About to crash     a snake holds still for one step first (the grace step).
--                      A turn that was late because of the network still counts.
--   Tapping backwards  does nothing: a snake cannot turn into its own neck.
--   Two quick turns    are queued and made one after the other.
--   Nobody steers      the snake runs into the wall in about three seconds.
--
-- A move is { dir = 1..4 } (up, right, down, left) from the pad, or
-- { x =, y = } from a tap on the board: the snake turns to that side.

local TICK = 200
manifest = {
  tick = TICK,
  cheats = {
    snatch    = { cost = 20, cooldown = 10, target = "none",
                  icon = "content_cut_rounded", description = "Rip off up to half of their snake and wear it yourself" },
    bombs     = { cost = 20, cooldown = 12, target = "none",
                  icon = "dangerous_rounded", description = "Drop 3 bombs that look like food. Real food never blinks" },
    ghost     = { cost = 20, cooldown = 12, target = "none",
                  icon = "blur_on_rounded", description = "3 seconds: go through snakes and out of the other wall" },
    reverse   = { cost = 25, cooldown = 14, target = "none",
                  icon = "swap_horiz_rounded", description = "3 seconds: their controls are the wrong way round" },
    swap      = { cost = 30, cooldown = 16, target = "none",
                  icon = "cached_rounded", description = "Trade snakes: you get theirs, they get yours" },
    giant     = { super = true, target = "none",
                  icon = "whatshot_rounded", description = "4 seconds as a giant that bites through any snake" },
  },
}

-- ── the box ─────────────────────────────────────────────────────────────────

local W, H = 15, 13
local WIN = 3            -- rounds to win
local HEATS = 3          -- this many dead heats end the match
local FIRST, READY, OVER = 20, 8, 10   -- ticks: before round 1, before the others, after a crash
local SHRINK, EVERY, WARN = 100, 18, 10 -- the walls: first step in, between steps, warning before
local GROW = 2           -- a bite of food
local GHOST, REVERSE, GIANT, STUN, HOLD, BOMB = 15, 15, 20, 5, 4, 50
local DX, DY = { 0, 1, 0, -1 }, { -1, 0, 1, 0 }   -- up, right, down, left

local function xy(c) return (c - 1) % W + 1, (c - 1) // W + 1 end
local function at(x, y) return (y - 1) * W + x end
local function back(d) return (d + 1) % 4 + 1 end
-- The smaller of two numbers.
local function least(a, b) return a < b and a or b end

local function seat_of(players, uid)
  for i = 1, #players do
    if players[i] == uid then return i end
  end
  return nil
end

-- How long a snake is, with what it has eaten but not grown yet.
local function long(s, seat) return #s.body[seat] + s.grow[seat] end

-- 1 for a turn to the right, -1 for one to the left, 0 for straight on.
local function quarter(from, to) return (to - from + 5) % 4 - 1 end

-- Remembers what just happened, for the screen: the last three events, each
-- with a number that never comes back.
local function event(s, kind, t)
  s.n = s.n + 1
  t = t or {}
  t.kind, t.id = kind, s.n
  s.log = { t, s.log[1], s.log[2] }
end

-- Is this cell out of the box, with `ring` rows of it closed?
local function outside(x, y, ring)
  return x <= ring or y <= ring or x > W - ring or y > H - ring
end

local function taken(s, c)
  for seat = 1, 2 do
    local b = s.body[seat]
    for i = 1, #b do
      if b[i] == c then return true end
    end
  end
  for i = 1, #s.food do
    if s.food[i].c == c then return true end
  end
  for i = 1, #s.bombs do
    if s.bombs[i].c == c then return true end
  end
  return false
end

local function far(c, d)
  local x, y = xy(c)
  local u, v = xy(d)
  return math.abs(x - u) + math.abs(y - v)
end

-- The best of a few random free cells; `cost` says how bad one is. Cells the
-- walls are about to take are never used. nil when there is no room.
local function pick(s, tries, cost)
  local best, worst
  local ring = s.ring + 1
  if ring * 2 >= H - 2 then return nil end
  for _ = 1, tries do
    local c = at(math.random(ring + 1, W - ring), math.random(ring + 1, H - ring))
    if not taken(s, c) then
      local k = cost(c)
      if k and (not worst or k < worst) then best, worst = c, k end
    end
  end
  return best
end

-- New food lands about as far from one head as from the other, so nobody is
-- simply lucky.
local function add_food(s)
  local a, b = s.body[1][1], s.body[2][1]
  local c = pick(s, 8, function(c) return math.abs(far(c, a) - far(c, b)) end)
  if c then
    s.n = s.n + 1
    s.food[#s.food + 1] = { c = c, id = s.n }
  end
end

-- Both snakes and the food start as mirror images: a round is never decided
-- by where things happen to be.
local function start_round(s, ticks)
  s.phase, s.t, s.age, s.ring, s.hold = "ready", ticks, 0, 0, 0
  s.body = { { at(5, 4), at(4, 4), at(3, 4), at(2, 4) }, { at(11, 10), at(12, 10), at(13, 10), at(14, 10) } }
  s.dir, s.q, s.grow, s.turn = { 2, 4 }, { {}, {} }, { 0, 0 }, { 0, 2 }
  s.held, s.dead = { false, false }, { false, false }
  s.ghost, s.reverse, s.giant, s.stun = { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 }
  s.bombs, s.food = {}, {}
  s.warp = s.warp + 1
  for _, c in ipairs({ at(8, 7), at(8, 3), at(8, 11) }) do
    s.n = s.n + 1
    s.food[#s.food + 1] = { c = c, id = s.n }
  end
end

-- The lists with one place per seat are always { seat 1, seat 2 }.
--   body     cells, head first        held   used the grace step
--   turn     the way the head points, in quarter turns that keep counting, so
--            it never spins the long way round
--   q        turns still to make      ghost, reverse, giant, stun: ticks left
--   won      0 = still playing, a seat, or 3 for a draw
function init(players)
  local s = { players = players, score = { 0, 0 }, round = 1, heats = 0, won = 0, n = 0, warp = 0, log = {},
              last = { seat = 0, why = "" } }
  start_round(s, FIRST)
  return s
end

-- ── steering ────────────────────────────────────────────────────────────────

function move(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not seat then return nil, "not a player" end
  if s.phase == "over" then return s end   -- too late, no harm done
  local q = s.q[seat]
  local now = q[#q] or s.dir[seat]
  local d = a.dir
  if d == nil and type(a.x) == "number" and type(a.y) == "number" then
    -- A tap on the board: a snake going sideways can only turn up or down, so
    -- only the side of the snake counts, never the exact spot.
    local x, y = xy(s.body[seat][1])
    if now % 2 == 0 then
      d = a.y < y and 1 or a.y > y and 3 or now
    else
      d = a.x < x and 4 or a.x > x and 2 or now
    end
    if a.flip and d ~= now then d = back(d) end
  end
  if d ~= 1 and d ~= 2 and d ~= 3 and d ~= 4 then return nil, "tap an arrow" end
  if d == now or d == back(now) then return s end
  if #q >= 2 then q[2] = d else q[#q + 1] = d end
  return s
end

-- ── the clock ───────────────────────────────────────────────────────────────

local function find(b, c, from, to)
  for i = from, to do
    if b[i] == c then return i end
  end
  return nil
end

-- The cell in front of a snake, 0 for a wall. A ghost comes out of the other side.
local function ahead(s, seat)
  local x, y = xy(s.body[seat][1])
  x, y = x + DX[s.dir[seat]], y + DY[s.dir[seat]]
  if outside(x, y, s.ring) then
    if s.ghost[seat] == 0 or s.ring * 2 >= H then return 0 end
    local r = s.ring
    if x <= r then x = W - r elseif x > W - r then x = r + 1 end
    if y <= r then y = H - r elseif y > H - r then y = r + 1 end
  end
  return at(x, y)
end

-- What happens to `me` on the way to its next cell: nil = fine, "win" = a head
-- to head it wins, "bite" = a giant eats through, else why it crashes.
local function clash(s, me, to, going)
  if not going[me] then return nil end
  local c, it = to[me], 3 - me
  if c == 0 then return "wall" end
  if s.ghost[me] > 0 then return nil end
  local mine, theirs = s.body[me], s.body[it]
  -- A tail that moves on this tick is out of the way.
  if s.giant[me] == 0 and find(mine, c, 2, s.grow[me] > 0 and #mine or #mine - 1) then return "self" end
  if s.ghost[it] > 0 then return nil end
  if (going[it] and to[it] == c) or (theirs[1] == c and (not going[it] or to[it] == mine[1])) then
    local a, b = long(s, me) + (s.giant[me] > 0 and 1000 or 0), long(s, it) + (s.giant[it] > 0 and 1000 or 0)
    return a > b and "win" or a < b and "head" or "tie"
  end
  if find(theirs, c, 1, going[it] and s.grow[it] == 0 and #theirs - 1 or #theirs) then
    return s.giant[me] > 0 and "bite" or "snake"
  end
  return nil
end

local CRASH = { wall = true, self = true, snake = true, head = true, tie = true }

local function end_round(s, why)
  local seat = 0
  if s.dead[1] and s.dead[2] then
    local a, b = long(s, 1), long(s, 2)
    seat = a > b and 1 or b > a and 2 or 0
  else
    seat = s.dead[1] and 2 or 1
  end
  if seat > 0 then s.score[seat] = s.score[seat] + 1 else s.heats = s.heats + 1 end
  -- both = they crashed on the same tick
  s.last = { seat = seat, why = why, both = s.dead[1] and s.dead[2] }
  s.phase, s.t = "over", OVER
  if seat > 0 and s.score[seat] >= WIN then
    s.won = seat
  elseif s.heats >= HEATS then
    local a, b = s.score[1], s.score[2]
    s.won = a > b and 1 or b > a and 2 or 3
  end
end

-- A bomb: half the snake is gone and the rest needs a second to recover.
local function boom(s, seat, c)
  local b = s.body[seat]
  local keep = math.max(3, (#b + 1) // 2)
  local lost = #b - keep
  for i = #b, keep + 1, -1 do b[i] = nil end
  s.grow[seat], s.stun[seat] = 0, STUN
  event(s, "boom", { seat = seat, c = c, lost = lost })
end

local function close_walls(s)
  local step = s.age - SHRINK
  if step < 0 or step % EVERY ~= 0 or s.ring * 2 >= H then return end
  s.ring = s.ring + 1
  for i = #s.food, 1, -1 do
    local x, y = xy(s.food[i].c)
    if outside(x, y, s.ring) then
      table.remove(s.food, i)
      add_food(s)
    end
  end
  for i = #s.bombs, 1, -1 do
    local x, y = xy(s.bombs[i].c)
    if outside(x, y, s.ring) then table.remove(s.bombs, i) end
  end
  event(s, "close")
end

local function step(s)
  local to, going, why = {}, {}, {}
  for seat = 1, 2 do
    going[seat] = s.stun[seat] == 0
    if going[seat] and #s.q[seat] > 0 then
      local d = table.remove(s.q[seat], 1)
      s.turn[seat] = s.turn[seat] + quarter(s.dir[seat], d)
      s.dir[seat] = d
    end
    to[seat] = ahead(s, seat)
  end
  -- The grace step. One snake holding still can put its tail in the way of the
  -- other, so look again after each one.
  local again = true
  while again do
    again = false
    for seat = 1, 2 do why[seat] = clash(s, seat, to, going) end
    for seat = 1, 2 do
      if CRASH[why[seat]] and not s.held[seat] then
        s.held[seat], going[seat], again = true, false, true
      end
    end
  end
  for seat = 1, 2 do
    if CRASH[why[seat]] then s.dead[seat] = true end
    if why[seat] == "win" then s.dead[3 - seat], why[3 - seat] = true, "head" end
  end
  -- Everybody still alive moves at the same moment.
  for seat = 1, 2 do
    if going[seat] and not s.dead[seat] then
      local b = s.body[seat]
      table.insert(b, 1, to[seat])
      if s.grow[seat] > 0 then s.grow[seat] = s.grow[seat] - 1 else b[#b] = nil end
      s.held[seat] = false
    end
  end
  for seat = 1, 2 do
    local it = 3 - seat
    if why[seat] == "bite" and not s.dead[seat] and not s.dead[it] then
      local b, c = s.body[it], s.body[seat][1]
      local i = find(b, c, 1, #b)
      if i and i <= 2 then
        s.dead[it], why[it] = true, "eaten"
      elseif i then
        local lost = #b - i + 1
        for k = #b, i, -1 do b[k] = nil end
        s.grow[it] = 0
        s.grow[seat] = s.grow[seat] + lost
        event(s, "bite", { seat = seat, c = c, lost = lost })
      end
    end
  end

  if s.dead[1] or s.dead[2] then
    local seat = s.dead[1] and 1 or 2
    event(s, "crash", { seat = s.dead[1] and s.dead[2] and 3 or seat, c = { s.body[1][1], s.body[2][1] } })
    return end_round(s, why[seat])
  end

  for i = #s.food, 1, -1 do
    local f = s.food[i]
    for seat = 1, 2 do
      if s.body[seat][1] == f.c then
        s.grow[seat] = s.grow[seat] + GROW
        event(s, "eat", { seat = seat, c = f.c })
        if s.food[i] == f then table.remove(s.food, i) end
      end
    end
  end
  for _ = #s.food + 1, 3 do add_food(s) end

  for i = #s.bombs, 1, -1 do
    local m = s.bombs[i]
    m.t = m.t - 1
    local hit = 0
    for seat = 1, 2 do
      if s.body[seat][1] == m.c and s.ghost[seat] == 0 then hit = seat end
    end
    if hit > 0 or m.t <= 0 then table.remove(s.bombs, i) end
    if hit > 0 then
      if s.giant[hit] > 0 then event(s, "crunch", { c = m.c }) else boom(s, hit, m.c) end
    end
  end
end

function tick(s)
  if s.won ~= 0 then return nil end
  if s.phase == "ready" then
    s.t = s.t - 1
    if s.t <= 0 then
      s.phase = "play"
      event(s, "go")
    end
    return s
  end
  if s.phase == "over" then
    s.t = s.t - 1
    if s.t <= 0 then
      s.round = s.round + 1
      start_round(s, READY)
    end
    return s
  end
  if s.hold > 0 then   -- everybody stands still after a swap
    s.hold = s.hold - 1
    return s
  end
  s.age = s.age + 1
  close_walls(s)
  local was = { s.stun[1], s.stun[2] }
  step(s)
  for seat = 1, 2 do
    for _, k in ipairs({ "ghost", "reverse", "giant" }) do
      if s[k][seat] > 0 then s[k][seat] = s[k][seat] - 1 end
    end
    if was[seat] > 0 then s.stun[seat] = was[seat] - 1 end
  end
  return s
end

function outcome(s)
  if s.won == 0 then return nil end
  local a, b = s.score[1], s.score[2]
  if s.won == 3 then return { draw = true, message = "Rounds " .. a .. " : " .. b } end
  return { winner = s.players[s.won], message = "Rounds " .. math.max(a, b) .. " : " .. least(a, b) }
end

-- ── cheats ──────────────────────────────────────────────────────────────────

-- Who cheats, or nil and why not now.
local function cheater(s, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not seat then return nil, "not a player" end
  if s.phase ~= "play" then return nil, "wait for go" end
  return seat
end

-- Half of what they have over the shortest snake there is, at least one piece.
function cheat_snatch(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  local it = 3 - seat
  local b = s.body[it]
  if #b <= 3 then return nil, "they have no tail left to take" end
  local lost = (#b - 2) // 2
  local c = b[#b]
  for i = #b, #b - lost + 1, -1 do b[i] = nil end
  s.grow[seat] = s.grow[seat] + lost
  event(s, "snatch", { seat = seat, c = c, lost = lost })
  return s
end

-- Bombs land around the other snake, but never right in front of anybody.
function cheat_bombs(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  if #s.bombs >= 6 then return nil, "enough bombs on the board" end
  local mine, theirs = s.body[seat][1], s.body[3 - seat][1]
  local put = 0
  for _ = 1, 3 do
    local c = pick(s, 10, function(c)
      if far(c, mine) < 4 or far(c, theirs) < 4 then return nil end
      return far(c, theirs) - far(c, mine) / 2
    end)
    if c then
      s.n = s.n + 1
      s.bombs[#s.bombs + 1] = { c = c, id = s.n, by = seat, t = BOMB }
      put = put + 1
    end
  end
  if put == 0 then return nil, "no room for a bomb" end
  event(s, "fake", { seat = seat })
  return s
end

function cheat_ghost(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  s.ghost[seat] = GHOST
  event(s, "ghost", { seat = seat })
  return s
end

-- Their arrows really turn around on their screen, so what they read is still
-- true: only their thumb is wrong.
function cheat_reverse(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  s.reverse[3 - seat] = REVERSE
  event(s, "reverse", { seat = seat })
  return s
end

-- Everything about the snakes changes hands. Then both stand still for a
-- moment and are ghosts for one more second, so nobody dies of the surprise.
function cheat_swap(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  for _, k in ipairs({ "body", "dir", "grow", "turn" }) do s[k] = { s[k][2], s[k][1] } end
  s.q, s.held, s.stun = { {}, {} }, { false, false }, { 0, 0 }
  s.ghost = { math.max(s.ghost[1], 5), math.max(s.ghost[2], 5) }
  s.hold = HOLD
  s.warp = s.warp + 1
  event(s, "swap", { seat = seat })
  return s
end

function cheat_giant(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  s.giant[seat] = GIANT
  event(s, "giant", { seat = seat })
  return s
end

-- ── screen ──────────────────────────────────────────────────────────────────

local C = { mint = "#98D8C8", dark = "#121212", coral = "#FF6B6B", stone = "#A34A80", back = "#C77BA8",
            sky = "#4FC3F7", yellow = "#FFD93D", purple = "#B388FF", white = "#FFFFFF" }
local SEAT = { "#00F5FF", "#FF0099" }   -- seat 1, seat 2
local SCALE = { "#009399", "#99005C" }  -- every other piece of the body, a little darker

local function text(data, size, weight, color, opts)
  opts = opts or {}
  return {
    type = "text", data = data, textAlign = opts.align, maxLines = opts.lines or 1, overflow = "ellipsis",
    style = "bodyMedium",
    copyWithStyle = { fontSize = size, fontWeight = weight, color = color,
                      fontFamily = opts.family, letterSpacing = opts.spacing },
  }
end

local function box(child, color, radius, border, padding)
  return { type = "container", padding = padding,
           decoration = { color = color, borderRadius = radius, border = border }, child = child }
end

local function motion(child, to, from, opts)
  local m = { type = "motion", child = child, from = from }
  for k, v in pairs(to or {}) do m[k] = v end
  for k, v in pairs(opts or {}) do m[k] = v end
  return m
end

local function sized(w, h, child) return { type = "sizedBox", width = w, height = h, child = child } end
local function icon(name, size, color) return { type = "icon", icon = name, size = size, color = color } end

local function name_of(s, ctx, seat)
  if s.players[seat] == ctx.me then return "You" end
  return ctx.names[s.players[seat]] or "Opponent"
end

local function secs(t) return math.ceil(t * TICK / 1000) end

-- What a snake is under right now: icon, word, colour, ticks left. The most
-- urgent first; the same on both screens.
local function state_of(s, seat)
  if s.phase ~= "play" then return nil end
  if s.giant[seat] > 0 then return "whatshot_rounded", "GIANT", C.yellow, s.giant[seat] end
  if s.stun[seat] > 0 then return "flash_on_rounded", "STUNNED", C.coral, s.stun[seat] end
  if s.ghost[seat] > 0 then return "blur_on_rounded", "GHOST", C.white, s.ghost[seat] end
  if s.reverse[seat] > 0 then return "swap_horiz_rounded", "REVERSED", C.purple, s.reverse[seat] end
  return nil
end

-- Both players: rounds won, how long the snake is, and what is wrong with it.
local function players_bar(s, ctx, me)
  local function plate(seat)
    local _, word, _, left = state_of(s, seat)
    local pips = {}
    for i = 1, WIN do
      pips[i] = { type = "padding", padding = { right = 4 },
                  child = box(sized(9, 9), i <= s.score[seat] and SEAT[seat] or seat == me and "#FFFFFF" or "#5E1C48", 7, { color = seat == me and C.dark or C.back, width = 2 }) }
    end
    return { seat = seat, name = word and word .. " " .. secs(left) or name_of(s, ctx, seat), value = tostring(long(s, seat)), child = { type = "row", children = pips } }
  end
  return { type = "seats", me = me, stack = true, items = { plate(1), plate(2) } }
end

-- The pad: four big arrows in a block, side by side under one thumb. When the
-- controls are reversed the arrows themselves turn around and turn purple:
-- every arrow always does what it shows.
local PAD = 58
local ARROW = { "keyboard_arrow_up_rounded", "keyboard_arrow_right_rounded", "keyboard_arrow_down_rounded",
                "keyboard_arrow_left_rounded" }

local function pad(s, me, live)
  local flip = s.reverse[me] > 0 and s.phase == "play"
  local now = s.q[me][#s.q[me]] or s.dir[me]
  local function arrow(place, h)
    local d = flip and back(place) or place
    local on = d == now and live
    return { type = "padding", padding = 3, child = { type = "key", height = h - 6, color = on and SEAT[me] or flip and C.purple or C.white,
      onTap = live and { actionType = "move", data = { dir = d } } or nil,
      child = motion(icon(ARROW[place], 46, not live and "#FFFFFF@50" or on and me == 2 and C.white or C.dark), { rotate = flip and 0.5 or 0 }, nil, { ms = 260 }) } }
  end
  local function third(child) return { type = "expanded", child = child } end
  return { type = "row", children = {
    third(arrow(4, PAD * 2)),
    third({ type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch", children = { arrow(1, PAD), arrow(3, PAD) } }),
    third(arrow(2, PAD * 2)),
  } }
end

-- ── the board ───────────────────────────────────────────────────────────────

-- Two white eyes with a pupil each, looking right.
local function dot(left, top, size, color)
  return { type = "positioned", left = left, top = top, child = sized(size, size, box(sized(size, size), color, size / 2)) }
end
local EYES = { type = "fittedBox", child = sized(40, 40, { type = "stack", children = {
  dot(20, 3, 15, C.white), dot(20, 22, 15, C.white), dot(26, 7, 8, C.dark), dot(26, 25, 8, C.dark) } }) }

local function snake(s, seat, me, items)
  local b = s.body[seat]
  local function add(t) items[#items + 1] = t end
  local p = "s" .. seat .. "."
  local ghost, giant = s.ghost[seat] > 0, s.giant[seat] > 0
  local dead = s.phase == "over" and (s.dead[seat] and true or false)
  local seen = dead and 0.6 or ghost and 0.5 or 1
  local fat = giant and 1.5 or 1
  local z = giant and 60 or 20 * seat
  for i = 2, #b do
    local x, y = xy(b[i])
    -- Thinner towards the tail. The dark pieces all lie below the bright ones:
    -- one ink edge around the whole snake.
    local w = fat * (i <= 2 and 1 or 1 - 0.2 * (i - 2) / #b)
    add({ id = p .. "j" .. i, x = x, y = y, z = z, size = w + 0.2, color = C.dark, opacity = seen, warp = s.warp })
    add({ id = p .. i, x = x, y = y, z = z + 1, size = w, color = i % 2 == 0 and SCALE[seat] or SEAT[seat], opacity = seen, warp = s.warp })
  end
  local x, y = xy(b[1])
  -- The head looks where it will go next, so a tap shows at once.
  local look = s.turn[seat] + quarter(s.dir[seat], s.q[seat][1] or s.dir[seat])
  local head = giant and 2.2 or 1.4
  local _, _, mark = state_of(s, seat)
  if mark and not dead then
    add({ id = p .. "ring", x = x, y = y, z = z + 2, shape = "circle", size = head * 1.5, color = "#00000000", edge = mark, border = 0.09, pulse = true, warp = s.warp, enter = "grow" })
  elseif s.phase == "ready" and seat == me then
    add({ id = p .. "you", x = x, y = y, z = z + 2, shape = "circle", size = 2.2, color = "#00000000", edge = C.white, border = 0.08, pulse = true, warp = s.warp })
  end
  add({ id = p .. "1", x = x, y = y, z = z + 3, size = head, color = SEAT[seat], opacity = seen, warp = s.warp,
        edge = C.dark, border = 0.07 })
  -- The eyes ride on the head.
  add({ id = p .. "eyes", x = x, y = y, z = z + 4, size = head * 0.94, shape = "none", rotate = look / 4, opacity = dead and 0.6 or 1,
        warp = s.warp, child = EYES })
end

-- `n` closed rows on every side as four boxes, whatever the size.
local function walls(items, id, from, to, color, pulse)
  local t = to - from
  local w, h = W - 2 * from, H - 2 * from
  if t <= 0 or h <= 0 then return end
  local mid_x, mid_y = (W + 1) / 2, (H + 1) / 2
  local sides = { { mid_x, from + (t + 1) / 2, w, t }, { mid_x, H - from - (t - 1) / 2, w, t },
                  { from + (t + 1) / 2, mid_y, t, h - 2 * t }, { W - from - (t - 1) / 2, mid_y, t, h - 2 * t } }
  for i = 1, 4 do
    local a = sides[i]
    if a[4] > 0 and a[3] > 0 then
      items[#items + 1] = { id = id .. i, x = a[1], y = a[2], w = a[3], h = a[4], z = pulse and -2 or -1, shape = "box", radius = 0,
                            color = color, style = "snap", enter = "fade", leave = "fade" }
    end
  end
end

local function banner(items, id, title, line)
  items[#items + 1] = { id = id, x = (W + 1) / 2, y = (H + 1) / 2, w = 13, h = 4, z = 200, shape = "none", style = "snap", leave = "fade",
    child = { type = "fittedBox", child = sized(330, 92, box({ type = "column", mainAxisAlignment = "center", children = {
      text(title, 19, "w800", C.dark, { family = "Orbitron", align = "center" }), sized(nil, 4),
      text(line, 17, "w700", C.dark, { align = "center" }),
    } }, C.white, 14, { color = C.dark, width = 3 }, { left = 8, right = 8 })) } }
end

-- Why the round ended, in words.
local function reason(s, ctx)
  local l = s.last
  if l.seat == 0 then return l.why == "tie" and "Head to head, same length" or "Both crashed, same length" end
  if l.both then return "Both crashed: the longer snake wins" end
  local loser = name_of(s, ctx, 3 - l.seat)
  if l.why == "wall" then return loser .. " hit the wall" end
  if l.why == "self" then return loser .. " bit " .. (loser == "You" and "your" or "their") .. " own tail" end
  if l.why == "snake" then
    return loser .. " ran into " .. (loser == "You" and name_of(s, ctx, l.seat) or l.seat == seat_of(s.players, ctx.me) and "you" or "a snake")
  end
  if l.why == "eaten" then return loser .. " got swallowed by the giant" end
  return "Head to head: the longer snake wins"
end

-- What the last events look, sound and feel like. Every effect has the number
-- of its event in its id, so it plays once.
local function effects_of(s, f, me, list)
  local n = 0
  local function add(e)
    n = n + 1
    e.id = "e" .. f.id .. "." .. n
    list[#list + 1] = e
  end
  local function p(c)
    local x, y = xy(c)
    return { x = x, y = y }
  end
  -- Where a word fits on the board: near a cell, but not on top of it.
  local function near(c)
    local x, y = xy(c)
    return { x = math.max(4, least(W - 3, x)), y = y > 3 and y - 1.4 or y + 2 }
  end
  local k, mine = f.kind, f.seat == me
  local color = SEAT[f.seat]
  local head = f.seat and { sprite = "s" .. f.seat .. ".1" }
  local rival = f.seat and { sprite = "s" .. (3 - f.seat) .. ".1" }
  if k == "eat" then
    add({ fx = "burst", at = p(f.c), color = C.yellow, size = 1.8, sound = mine and "coin" or "pop", power = mine and 1 or 0.4,
          buzz = mine and "light" or false })
    add({ fx = "text", at = p(f.c), text = "+" .. GROW, color = color, size = 1.6, ms = 600 })
  elseif k == "crash" then
    for seat = 1, 2 do
      if f.seat == seat or f.seat == 3 then
        add({ fx = "explode", at = p(f.c[seat]), color = SEAT[seat], size = 2.6 })
        add({ fx = "sparks", at = p(f.c[seat]), color = SEAT[seat], size = 2.5, count = 24 })
      end
    end
    add({ fx = "slow", ms = 400 })
  elseif k == "close" then
    add({ fx = "shake", power = 0.5, sound = "hit", buzz = "medium" })
  elseif k == "boom" then
    add({ fx = "explode", at = p(f.c), color = "#FF7A2A", size = 2.4 })
    add({ fx = "text", at = near(f.c), text = f.lost > 0 and "BOOM! -" .. f.lost or "BOOM!", color = C.yellow, size = 2, delay = 90 })
  elseif k == "crunch" then
    add({ fx = "burst", at = p(f.c), color = C.coral, size = 2 })
    add({ fx = "text", at = near(f.c), text = "CRUNCH!", color = C.yellow, size = 1.8 })
  elseif k == "bite" then
    add({ fx = "slash", at = p(f.c), color = C.yellow, size = 3 })
    add({ fx = "hit", at = p(f.c), color = SEAT[3 - f.seat], size = 2.4 })
    add({ fx = "text", at = near(f.c), text = "BITE! +" .. f.lost, color = C.yellow, size = 2 })
  elseif k == "snatch" then
    add({ fx = "slash", at = p(f.c), color = color, size = 2.5 })
    add({ fx = "lightning", at = p(f.c), to = head, color = color, size = 1.5, delay = 80, sound = "steal" })
    add({ fx = "coins", at = p(f.c), to = head, color = color, count = least(12, 3 + f.lost), size = 1.2, delay = 80, sound = false })
    add({ fx = "text", at = near(f.c), text = "SNIP! -" .. f.lost, color = C.white, size = 1.8 })
    add({ fx = "text", at = head, text = "+" .. f.lost, color = color, size = 2, delay = 420 })
  elseif k == "fake" then
    -- No sign of where they fell for the other one: the red blink is the sign.
    add({ sound = "place", buzz = "light" })
  elseif k == "ghost" then
    add({ fx = "smoke", at = head, size = 3, color = C.white, sound = "whoosh" })
    add({ fx = "shockwave", at = head, size = 2.5, color = C.white })
  elseif k == "reverse" then
    add({ fx = "beam", at = head, to = rival, color = C.purple, size = 1.5 })
    add({ fx = "shockwave", at = rival, size = 3, color = C.purple, delay = 120, sound = "freeze" })
    add({ fx = "text", at = near(s.body[3 - f.seat][1]), text = mine and "REVERSED!" or "ARROWS TURNED!", color = C.purple, size = 1.8, delay = 120, ms = 1000 })
  elseif k == "swap" then
    for seat = 1, 2 do
      local h = { sprite = "s" .. seat .. ".1" }
      add({ fx = "shockwave", at = h, size = 3.5, color = SEAT[seat], sound = seat == 1 and "steal" or false, buzz = "medium" })
      add({ fx = "sparks", at = h, size = 2.5, count = 20, color = SEAT[seat] })
      if seat == me then add({ fx = "text", at = near(s.body[me][1]), text = "THIS IS YOU", color = SEAT[me], size = 1.8, ms = 1000 }) end
    end
    add({ fx = "flash", color = C.white, power = 0.35 })
  elseif k == "giant" then
    add({ fx = "fire", at = head, size = 2.5, ms = 1200, color = C.yellow })
    add({ fx = "shockwave", at = head, size = 5, color = C.yellow, sound = "explode", buzz = "heavy" })
    add({ fx = "shake", power = 0.9 })
    add({ fx = "text", at = { x = 8, y = mine and 5 or 9 }, text = mine and "EAT THEM!" or "RUN!", color = C.yellow, size = 3, ms = 750 })
  end
end

local function board(s, ctx, me, live)
  local items = {}
  local function add(t) items[#items + 1] = t end

  walls(items, "w" .. s.ring, 0, s.ring, C.stone)
  local next_step = EVERY - (s.age - SHRINK) % EVERY
  if s.phase == "play" and s.age >= SHRINK - WARN and next_step <= WARN and s.ring * 2 < H then
    walls(items, "x" .. s.ring, s.ring, s.ring + 1, next_step % 2 == 0 and C.coral or "#994040", true)
  end

  -- A golden apple: food, or a bomb that looks like food.
  local function apple(f, color, mark)
    local x, y = xy(f.c)
    add({ id = "f" .. f.id .. "l", x = x + 0.2, y = y - 0.56, z = 2, w = 0.5, h = 0.26, shape = "circle", rotate = -0.08, color = "#A6E22E", edge = C.dark, border = 0.2, style = "snap" })
    add({ id = "f" .. f.id, x = x, y = y, z = 3, size = 1.12, shape = "disc", color = color, edge = C.dark, border = 0.08, style = "snap", leave = "burst", icon = mark, ink = mark and C.dark })
  end
  for i = 1, #s.food do apple(s.food[i], C.yellow) end
  for i = 1, #s.bombs do
    local m = s.bombs[i]
    -- Whoever dropped it sees a bomb. The other one sees food that blinks red.
    local own = m.by == me
    apple(m, (own or m.t % 6 == 0) and C.coral or C.yellow, own and "close_rounded" or nil)
  end

  snake(s, 1, me, items)
  snake(s, 2, me, items)

  if s.phase == "ready" then
    if s.round == 1 and s.t > 5 then
      banner(items, "rules", "EAT. GROW. DON'T CRASH.", "Arrows steer. Or tap where to turn.")
    elseif s.t <= 5 then
      add({ id = "ready", x = 8, y = 5.9, z = 200, size = 6, text = "READY", ink = C.white, style = "snap", leave = "fade" })
    else
      banner(items, "round" .. s.round, "ROUND " .. s.round, "First to " .. WIN .. ". You are " .. (me == 1 and "blue" or "pink"))
    end
  elseif s.phase == "over" and s.t < OVER - 3 and s.won == 0 then
    local l = s.last
    local title = l.seat == 0 and "DEAD HEAT" or l.seat == me and "YOU WIN THE ROUND" or "THEY WIN THE ROUND"
    banner(items, "over" .. s.round, title, reason(s, ctx))
  end

  local fx = {}
  for i = #s.log, 1, -1 do
    local f = s.log[i]
    if f.kind == "go" then
      fx[#fx + 1] = { id = "e" .. f.id, fx = "text", at = { x = 8, y = 5.9 }, text = "GO!", color = C.mint, size = 4, ms = 500,
                      sound = s.round > 1 and "go" or nil }
    else
      effects_of(s, f, me, fx)
    end
  end
  if s.phase == "play" and s.age >= SHRINK - WARN then
    fx[#fx + 1] = { id = "warn" .. s.round, fx = "text", at = "center", text = "WALLS CLOSING IN", color = C.coral, size = 1.8, ms = 1200,
                    sound = "tick", buzz = "medium" }
  end

  local flip = s.reverse[me] > 0 and s.phase == "play"
  return {
    type = "sprites", cols = W, rows = H, flow = TICK, clip = true,
    grid = { color = "#33102A", color2 = "#3B1430", gap = 0, radius = 0 },
    items = items, effects = fx,
    onTap = live and { actionType = "move", data = { flip = flip or nil } } or nil,
    label = "Snake Duel board",
  }
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s.players, ctx.me) or 1
  local live = not result and s.players[me] == ctx.me
  local _, _, mark = state_of(s, me)
  local frame = box(board(s, ctx, me, live), "#5E1C48", 14, mark and { color = mark, width = 4 } or nil, 8)
  return { type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch", children = {
    players_bar(s, ctx, me), sized(nil, 10), frame, sized(nil, 10), pad(s, me, live),
  } }
end

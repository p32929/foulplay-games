-- Sumo, a live shoving match on a ring that breaks away, for 2 to 6 players.
--
-- Tap a place and your fighter dashes there. A rested dash (0.7 s) is a hard one,
-- quick taps are weak ones. Whoever is pushed off the ring is out for the round,
-- but their cheats still work. The edge cracks and falls, piece by piece, so every
-- round ends. A round gives a point for everybody you outlast, one more for the
-- last one standing, and one for everybody you pushed off. The last round counts
-- double. Leaders with the same points fight one more round, only them.
--
-- Everything that decides is in whole numbers, so all phones agree:
--   places: 1000 = one cell        speeds: per step of 25 ms, 4 steps in a tick
--   directions: 32 around, 0 = right, 8 = down
--
-- Who wins a close one:
--   Two fall in the same tick     they share the place, nobody outlasted the other.
--   Pushed off                    by whoever hit you in the last 4 seconds.
--   Over the edge, but slowly     you teeter for half a second: a tap back saves you.
--   Swap while you teeter         they teeter, not you.
--   Still tied at the end         the extra round, then rounds won, then push-offs.

local TICK, STEPS = 100, 4
manifest = {
  tick = TICK,
  rewards = { payback = 30, meter_cheat = 34, meter_hit = 12 },
  cheats = {
    banana = { cost = 15, cooldown = 14, target = "place", icon = "nightlight_round",
               description = "Drop a banana peel. Whoever steps on it goes flying" },
    dizzy  = { cost = 20, cooldown = 18, target = "player", icon = "cyclone_rounded",
               description = "For 4 seconds they run the wrong way" },
    anvil  = { cost = 25, cooldown = 20, target = "player", icon = "fitness_center_rounded",
               description = "Drop an anvil on somebody. Flat fighters cannot run" },
    swap   = { cost = 25, cooldown = 20, target = "player", icon = "swap_horiz_rounded",
               description = "Trade places with somebody. Best when you are about to fall" },
    giant  = { cost = 30, cooldown = 26, target = "none", icon = "open_in_full_rounded",
               description = "Be huge and heavy for 4 seconds" },
    halo   = { cost = 35, cooldown = 30, target = "none", icon = "favorite_rounded",
               description = "A second life. With 3 or more players it works after you fell, too" },
    belly_flop = { super = true, target = "none", icon = "south_rounded",
               description = "Jump into the sky and crash down. Everybody flies" },
  },
}

-- ── the ring ────────────────────────────────────────────────────────────────

local COLS, ROWS = 36, 37
local MID = 18500                                          -- the middle, both ways
local RING = { 15800, 13500, 11200, 8900, 6500, 4000, 0 }  -- how far it reaches, level by level
local SIZE = { 3200, 3200, 2900, 2700, 2500, 2300 }        -- a fighter, by number of players
local ROUNDS = { 9, 9, 8, 8, 8, 8 }
local FIRST, EACH, WARN = 64, 42, 18                       -- ticks: first piece falls, the next ones, cracks before
local FIRST2, EACH2 = 40, 36                               -- the same with two players: they find each other sooner
local READY1, READY, AFTER = 34, 18, 26
local TEETER, FALL, BACK, FLY = 5, 10, 8, 11
local EDGE = 1300                                          -- this far over the edge nothing helps

-- ── fighters ────────────────────────────────────────────────────────────────

local DASH, REST, WEAK = 560, 7, 35      -- a full dash; ticks to rest; per cent of a dash without
local SLIDE, ICE = 945, 966              -- speed kept per step; and while slipping or flat
local TOP = 850                          -- nobody is faster
local HARD, KNOCK = 130, 170              -- from here it is a hit, not only a push; and what a hit adds
local BIG, BIGGER, HEAVY = 40, 160, 45   -- giant: ticks, size in per cent, weight (others 10)
local DIZZY, FLAT, SLIP = 40, 16, 8
local PEEL, PEELS = 900, 8               -- its size; the most at once
local CREDIT = 40

local DX = { [0] = 1000, 981, 924, 831, 707, 556, 383, 195, 0, -195, -383, -556, -707, -831, -924, -981,
             -1000, -981, -924, -831, -707, -556, -383, -195, 0, 195, 383, 556, 707, 831, 924, 981 }
local function DY(k) return DX[(k + 24) % 32] end

local function least(a, b) return a < b and a or b end
local function most(a, b) return a > b and a or b end
local function root(n) return math.floor(math.sqrt(n)) end
-- Divides towards zero, so left and right (up and down) are the same.
local function div(a, b) return a >= 0 and a // b or -(-a // b) end

local function seat_of(s, uid)
  for i = 1, #s.players do
    if s.players[i] == uid then return i end
  end
  return nil
end

local function event(s, kind, e)
  s.n = s.n + 1
  e = e or {}
  e.kind, e.id, e.k = kind, s.n, s.k
  s.log[#s.log + 1] = e
  if #s.log > 14 then table.remove(s.log, 1) end
end

local function on_ring(f) return f.st == "in" or f.st == "teeter" end
-- Still in this round, also in the air or on the way back.
local function alive(f) return on_ring(f) or f.st == "fly" or f.st == "back" or f.saved end

local function radius(s, f) return f.big > 0 and s.size * BIGGER // 100 or s.size end
local function weight(f) return f.big > 0 and HEAVY or 10 end

local function face(f, dx, dy)
  local best, k = nil, 0
  for i = 0, 31 do
    local c = dx * DX[i] + dy * DY(i)
    if not best or c > best then best, k = c, i end
  end
  f.d = f.d + (k - f.d % 32 + 48) % 32 - 16     -- the short way round
end

local function cap(f)
  local v = f.vx * f.vx + f.vy * f.vy
  if v > TOP * TOP then
    v = root(v)
    f.vx, f.vy = div(f.vx * TOP, v), div(f.vy * TOP, v)
  end
end

-- Somebody did something to f: if it falls soon, they get the point.
local function blame(s, f, seat)
  if s.f[seat] ~= f then f.by, f.byt = seat, CREDIT end
end

local function start_round(s, who)
  local n = 0
  for i = 1, #s.f do n = n + (who[i] and 1 or 0) end
  s.phase, s.level, s.left = "ready", 1, s.duel and 30 or #s.f == 2 and FIRST2 or FIRST
  s.t = s.round == 1 and READY1 or READY
  s.peels, s.anvils, s.dropped, s.winner = {}, {}, 0, 0
  s.size = SIZE[n]
  local turn, k = n == 2 and 0 or math.random(0, 31), 0
  for i = 1, #s.f do
    local old = s.f[i]
    local f = { x = MID, y = MID, vx = 0, vy = 0, d = 0, st = "rest", t = 0, rest = REST, stun = 0, big = 0, dizzy = 0,
                flat = 0, slip = 0, halo = false, saved = false, by = 0, byt = 0, warp = old.warp + 1, out = 0,
                dash = old.dash, dk = -9, sx = 0, sy = 0, tx = 0, ty = 0, want = false }
    if who[i] then
      local at = (turn + 16 + k * 32 // n) % 32
      k = k + 1
      f.st, f.x, f.y, f.d = "in", MID + DX[at] * 10, MID + DY(at) * 10, (at + 16) % 32
    end
    s.f[i] = f
  end
end

function init(players)
  local n = #players
  local s = { players = players, n = 0, k = 0, log = {}, round = 1, rounds = ROUNDS[n], duel = false, champ = 0,
              f = {}, pts = {}, wins = {}, kos = {}, gain = {}, gone = {}, over = false }
  local who = {}
  for i = 1, n do
    s.f[i] = { warp = 0, dash = 0 }
    s.pts[i], s.wins[i], s.kos[i], s.gain[i], s.gone[i], who[i] = 0, 0, 0, 0, false, true
  end
  start_round(s, who)
  return s
end

local function worth(s) return s.duel and 0 or (s.round == s.rounds and 2 or 1) end

-- ── moving ──────────────────────────────────────────────────────────────────

-- Dashes to a place, or as far as the strength goes.
local function dash(s, f, x, y)
  local dx, dy = x - f.x, y - f.y
  f.tx, f.ty = x, y
  if f.dizzy > 0 then
    dx, dy = -dx, -dy
    f.tx, f.ty = f.x + dx, f.y + dy
  end
  f.dash, f.dk, f.sx, f.sy = f.dash + 1, s.k, f.x, f.y
  local far = root(dx * dx + dy * dy)
  if far < 500 then                              -- a tap on yourself: stop
    f.vx, f.vy = div(f.vx * 3, 10), div(f.vy * 3, 10)
    return
  end
  local power = DASH * (WEAK + (100 - WEAK) * f.rest // REST) // 100
  if f.big > 0 then power = power * 85 // 100 end
  local v = least(far * (1000 - SLIDE) // 1000 + 20, power)
  f.vx, f.vy = div(f.vx * 35, 100) + div(dx * v, far), div(f.vy * 35, 100) + div(dy * v, far)
  f.rest = 0
  face(f, dx, dy)
  cap(f)
end

local function tapped(a)
  local x, y = a.x, a.y
  if type(x) ~= "number" or type(y) ~= "number" or x < 1 or y < 1 or x > COLS or y > ROWS then return nil end
  return math.floor(x) * 1000, math.floor(y) * 1000
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if not seat then return nil, "not a player" end
  local x, y = tapped(a)
  if not x then return nil, "tap the ring" end
  local f = s.f[seat]
  if s.phase == "after" then return s end         -- a moment too late, no harm done
  if not on_ring(f) then return nil, "wait for the next round. Your cheats still work" end
  -- Before the start, or still dazed from a hit: done as soon as possible.
  if s.phase == "ready" or f.stun > 0 then
    f.want = { x, y }
  else
    dash(s, f, x, y)
  end
  return s
end

local function fall(s, i)
  local f = s.f[i]
  f.st, f.t, f.want, f.big, f.flat, f.dizzy, f.slip, f.stun = "fall", FALL, false, 0, 0, 0, 0, 0
  f.saved, f.halo = f.halo, false
  f.vx, f.vy = div(f.vx, 6), div(f.vy, 6)       -- down, not away: the fall stays on the screen
  if not f.saved then f.out = s.k end
  local by = f.byt > 0 and not f.saved and f.by or 0
  if by > 0 then
    s.kos[by] = s.kos[by] + 1
    s.pts[by] = s.pts[by] + worth(s)
  end
  event(s, "fall", { seat = i, by = by, x = f.x, y = f.y, saved = f.saved })
end

-- Two fighters touch. True when it was a real hit.
local function touch(s, i, j)
  local a, b = s.f[i], s.f[j]
  local dx, dy, reach = b.x - a.x, b.y - a.y, radius(s, a) + radius(s, b)
  if dx >= reach or dx <= -reach or dy >= reach or dy <= -reach then return end
  local d = dx * dx + dy * dy
  if d >= reach * reach then return end
  d = root(d)
  if d < 10 then dx, dy, d = 1000, 0, 1000 end
  local ma, mb = weight(a), weight(b)
  -- Apart again: the lighter one gives way.
  local over = reach - least(d, reach)
  local pa, pb = over * mb // (ma + mb) + 1, over * ma // (ma + mb) + 1
  a.x, a.y = a.x - div(dx * pa, d), a.y - div(dy * pa, d)
  b.x, b.y = b.x + div(dx * pb, d), b.y + div(dy * pb, d)
  -- How fast each runs at the other.
  local va, vb = div(a.vx * dx + a.vy * dy, d), -div(b.vx * dx + b.vy * dy, d)
  local rel = va + vb
  if rel <= 0 then return end
  local ja, jb = rel * 2 * mb // (ma + mb), rel * 2 * ma // (ma + mb)
  if rel > HARD then
    -- The one who was hit flies further than billiard balls would.
    ja = ja + (vb >= va and KNOCK or KNOCK // 3) * 2 * mb // (ma + mb)
    jb = jb + (va >= vb and KNOCK or KNOCK // 3) * 2 * ma // (ma + mb)
  end
  a.vx, a.vy = a.vx - div(dx * ja, d), a.vy - div(dy * ja, d)
  b.vx, b.vy = b.vx + div(dx * jb, d), b.vy + div(dy * jb, d)
  cap(a)
  cap(b)
  if va > 60 then blame(s, b, i) end
  if vb > 60 then blame(s, a, j) end
  if rel <= HARD then return end
  local daze = least(4, 1 + rel // 220)
  if a.big == 0 then a.stun = most(a.stun, va >= vb and 1 or daze) end
  if b.big == 0 then b.stun = most(b.stun, vb >= va and 1 or daze) end
  event(s, "bump", { a = i, b = j, p = rel, x = a.x + div(dx * radius(s, a), d), y = a.y + div(dy * radius(s, a), d) })
  return true
end

-- One step of 25 ms. After a hard hit both stand still for the rest of the tick:
-- a short stop, and on the screen they part exactly where they met.
local function step(s, held)
  local reach = RING[s.level]
  local far = reach + EDGE
  for i = 1, #s.f do
    local f = s.f[i]
    if on_ring(f) and not held[i] and (f.vx ~= 0 or f.vy ~= 0) then
      f.x, f.y = f.x + f.vx, f.y + f.vy
      local keep = (f.slip > 0 or f.flat > 0) and ICE or SLIDE
      if f.st == "teeter" then keep = 900 end
      f.vx, f.vy = div(f.vx * keep, 1000), div(f.vy * keep, 1000)
    end
  end
  for i = 1, #s.f - 1 do
    if on_ring(s.f[i]) then
      for j = i + 1, #s.f do
        if on_ring(s.f[j]) and touch(s, i, j) then held[i], held[j] = true, true end
      end
    end
  end
  for i = 1, #s.f do
    local f = s.f[i]
    if on_ring(f) then
      local dx, dy = f.x - MID, f.y - MID
      local d = dx * dx + dy * dy
      if d <= reach * reach then
        f.st = "in"
      elseif d > far * far then
        fall(s, i)
      else
        if f.st == "in" then
          f.st, f.t = "teeter", TEETER
          if f.vx * f.vx + f.vy * f.vy < 40000 then event(s, "teeter", { seat = i }) end
        end
        d = root(d)
        f.vx, f.vy = f.vx + div(dx * 9, d), f.vy + div(dy * 9, d)
      end
    end
  end
end

local function push(s, f, x, y, power, seat)
  local dx, dy = f.x - x, f.y - y
  local d = root(dx * dx + dy * dy)
  if d < 10 then dx, dy, d = DX[f.d % 32], DY(f.d % 32), 1000 end
  if f.big > 0 then power = power // 2 end
  f.vx, f.vy = f.vx + div(dx * power, d), f.vy + div(dy * power, d)
  cap(f)
  if seat then blame(s, f, seat) end
  return d
end

-- Comes down from the sky, onto the middle of the ring.
local function come_back(s, i)
  local f = s.f[i]
  local at = (s.k * 7 + i * 5) % 32
  local off = most(0, RING[s.level] - 4000) // 3000
  f.st, f.t, f.out, f.saved, f.halo, f.byt = "back", BACK, 0, false, false, 0
  f.x, f.y, f.vx, f.vy, f.warp = MID + DX[at] * off, MID + DY(at) * off, 0, 0, f.warp + 1
end

local function things(s)
  local reach = RING[s.level]
  for n = #s.peels, 1, -1 do
    local p = s.peels[n]
    p.t = most(0, p.t - 1)
    local dx, dy = p.x - MID, p.y - MID
    local used = dx * dx + dy * dy > reach * reach
    for i = 1, #s.f do
      local f = s.f[i]
      if p.t == 0 and not used and on_ring(f) and f.slip == 0 then
        local u, v, r = f.x - p.x, f.y - p.y, radius(s, f) + PEEL
        if u * u + v * v < r * r then
          used = true
          local speed = root(f.vx * f.vx + f.vy * f.vy)
          if speed > 90 then face(f, f.vx, f.vy) end
          f.vx, f.vy = div(DX[f.d % 32] * 440, 1000), div(DY(f.d % 32) * 440, 1000)
          f.slip, f.stun, f.d, f.want, f.dizzy = SLIP, SLIP, f.d + 64, false, 0
          blame(s, f, p.by)
          event(s, "slip", { seat = i, x = p.x, y = p.y })
        end
      end
    end
    if used then table.remove(s.peels, n) end
  end
  for n = #s.anvils, 1, -1 do
    local a = s.anvils[n]
    a.t = a.t - 1
    if a.t <= 0 then
      table.remove(s.anvils, n)
      local got = 0
      for i = 1, #s.f do
        local f = s.f[i]
        if on_ring(f) then
          local u, v = f.x - a.x, f.y - a.y
          local d = root(u * u + v * v)
          if d < 1800 + radius(s, f) then
            f.flat, f.stun, f.big, f.vx, f.vy, f.want, f.slip = FLAT, FLAT, 0, 0, 0, false, 0
            blame(s, f, a.by)
            got = got + 1
          elseif d < 8000 then
            push(s, f, a.x, a.y, (8000 - d) // 20, a.by)
          end
        end
      end
      event(s, "clang", { x = a.x, y = a.y, got = got })
    end
  end
end

local function land(s, i)
  local me = s.f[i]
  me.st, me.big, me.stun, me.rest = "in", 14, 2, REST
  for j = 1, #s.f do
    local f = s.f[j]
    if j ~= i and on_ring(f) then
      local dx, dy = f.x - me.x, f.y - me.y
      local d = root(dx * dx + dy * dy)
      push(s, f, me.x, me.y, 640 - d * 16 // 1000, i)
      f.stun, f.slip = most(f.stun, 2), 0
    end
  end
  event(s, "flop", { seat = i, x = me.x, y = me.y })
end

local function end_round(s, last)
  s.phase, s.t, s.winner = "after", AFTER, last
  for i = 1, #s.f do
    s.gain[i] = 0
    if s.f[i].st ~= "rest" and not s.duel then
      local n = i == last and 1 or 0
      for j = 1, #s.f do
        if j ~= i and s.f[j].st ~= "rest" and s.f[j].out > 0 and (i == last or s.f[j].out < s.f[i].out) then n = n + 1 end
      end
      s.gain[i] = n * worth(s)
      s.pts[i] = s.pts[i] + s.gain[i]
    end
  end
  if last > 0 then
    s.wins[last] = s.wins[last] + 1
    if s.duel then s.champ = last end
  end
  event(s, "won", { seat = last })
end

local function timers(s)
  for i = 1, #s.f do
    local f = s.f[i]
    f.rest = least(REST, f.rest + 1)
    f.byt = most(0, f.byt - 1)
    f.dizzy, f.big = most(0, f.dizzy - 1), most(0, f.big - 1)
    f.flat, f.slip, f.stun = most(0, f.flat - 1), most(0, f.slip - 1), most(0, f.stun - 1)
    if f.st == "teeter" then
      f.t = f.t - 1
      if f.t <= 0 then fall(s, i) end
    elseif f.st == "fall" then
      f.t = f.t - 1
      f.x, f.y = f.x + f.vx * 2, f.y + f.vy * 2
      f.vx, f.vy = div(f.vx * 7, 10), div(f.vy * 7, 10)
      if f.t <= 0 then
        if f.saved then come_back(s, i) else f.st = "out" end
      end
    elseif f.st == "back" or f.st == "fly" then
      f.t = f.t - 1
      if f.t <= 0 then
        if f.st == "fly" then
          land(s, i)
        else
          f.st = "in"
          for j = 1, #s.f do
            if j ~= i and on_ring(s.f[j]) then
              local u, v = s.f[j].x - f.x, s.f[j].y - f.y
              if u * u + v * v < 49000000 then push(s, s.f[j], f.x, f.y, 260, i) end
            end
          end
          event(s, "landed", { seat = i, x = f.x, y = f.y })
        end
      end
    end
    if f.want and f.stun == 0 and on_ring(f) then
      local w = f.want
      f.want = false
      dash(s, f, w[1], w[2])
    end
  end
end

-- Better, worse or the same (0) at the end of the match.
local function compare(s, a, b)
  if a == s.champ then return 1 elseif b == s.champ then return -1 end
  for _, what in ipairs({ s.pts, s.wins, s.kos }) do
    if what[a] ~= what[b] then return what[a] > what[b] and 1 or -1 end
  end
  return 0
end

local function next_round(s)
  local top, who, n = -1, {}, 0
  for i = 1, #s.f do
    if not s.gone[i] then top = most(top, s.pts[i]) end
  end
  for i = 1, #s.f do
    who[i] = not s.gone[i] and s.pts[i] == top
    if who[i] then n = n + 1 end
  end
  if s.round < s.rounds then
    for i = 1, #s.f do who[i] = not s.gone[i] end
  elseif n > 1 and not s.duel then
    s.duel = true
  else
    s.over = true
    return
  end
  s.round = s.round + 1
  start_round(s, who)
  event(s, "round")
end

function tick(s, ctx)
  if s.over then return nil end
  s.k = s.k + 1
  while #s.log > 0 and s.k - s.log[1].k > 4 do table.remove(s.log, 1) end
  if s.phase == "ready" then
    s.t = s.t - 1
    if s.t > 0 then return s end
    s.phase = "play"
    event(s, "go")
  end
  timers(s)
  if s.phase == "after" then
    -- Whoever still stands slides to a stop, and never off the ring now.
    for i = 1, #s.f do
      local f = s.f[i]
      if on_ring(f) then
        f.x, f.y, f.vx, f.vy, f.st = f.x + f.vx * 2, f.y + f.vy * 2, div(f.vx, 2), div(f.vy, 2), "in"
        local dx, dy = f.x - MID, f.y - MID
        local d, most_far = root(dx * dx + dy * dy), most(0, RING[s.level] - 1500)
        if d > most_far then f.x, f.y = MID + div(dx * most_far, d), MID + div(dy * most_far, d) end
      end
    end
    s.t = s.t - 1
    if s.t <= 0 then next_round(s) end
    return s
  end
  s.left = s.left - 1
  if s.level < #RING then
    if s.left == WARN then event(s, "crack") end
    if s.left <= 0 then
      s.level, s.left, s.dropped = s.level + 1, s.duel and 28 or #s.f == 2 and EACH2 or EACH, s.k
      event(s, "drop")
    end
  end
  things(s)
  local held = {}
  for _ = 1, STEPS do step(s, held) end
  local n, last = 0, 0
  for i = 1, #s.f do
    if alive(s.f[i]) then n, last = n + 1, i end
  end
  if n <= 1 then end_round(s, last) end
  return s
end

function leave(s, uid, ctx)
  local i = seat_of(s, uid)
  if not i then return nil end
  local f = s.f[i]
  s.gone[i] = true
  if alive(f) or f.st == "fall" then
    event(s, "left", { x = f.x, y = f.y })
    f.st, f.saved, f.halo, f.out = "out", false, false, s.k
  end
  return s
end

function outcome(s, ctx)
  if not s.over then return nil end
  local order = {}
  for i = 1, #s.f do
    if not s.gone[i] then
      local at = #order + 1
      while at > 1 and compare(s, i, order[at - 1]) > 0 do at = at - 1 end
      table.insert(order, at, i)
    end
  end
  local places = {}
  for n, i in ipairs(order) do
    if n > 1 and compare(s, i, order[n - 1]) == 0 then
      local p = places[#places]
      p[#p + 1] = s.players[i]
    else
      places[#places + 1] = { s.players[i] }
    end
  end
  if #places[1] > 1 then return { draw = true, ranking = places, message = "Nobody could be pushed off first" } end
  local best = order[1]
  local why
  if s.champ == best then why = "The winner won the extra round"
  elseif s.duel then why = "Same points. More rounds won, then more push-offs" end
  return { winner = s.players[best], ranking = places, score = s.pts[best], message = why }
end

-- ── cheats ──────────────────────────────────────────────────────────────────

local function cheater(s, ctx)
  local seat = seat_of(s, ctx.uid)
  if not seat then return nil, "not a player" end
  if s.phase ~= "play" then return nil, "wait until the round starts" end
  return seat
end

-- The other fighter closest to the tap: they move, so nobody has to aim well.
local function victim(s, seat, x, y, dizzy)
  local best, near
  for i = 1, #s.f do
    local f = s.f[i]
    if i ~= seat and on_ring(f) and not (dizzy and f.dizzy > 0) then
      local dx, dy = f.x - x, f.y - y
      local d = dx * dx + dy * dy
      if not near or d < near then best, near = i, d end
    end
  end
  return best, near
end

local function aimed(s, a, ctx, dizzy)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  local x, y = tapped(a)
  if not x then return nil, "tap somebody" end
  local v = victim(s, seat, x, y, dizzy)
  if not v then return nil, dizzy and "they are dizzy already" or "nobody is there" end
  return seat, v
end

function cheat_banana(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  local x, y = tapped(a)
  if not x then return nil, "tap the ring" end
  -- Beside the ring: onto its edge.
  local dx, dy, reach = x - MID, y - MID, RING[s.level]
  local far = root(dx * dx + dy * dy)
  if far > reach then x, y = MID + div(dx * reach, far + 1), MID + div(dy * reach, far + 1) end
  if #s.peels >= PEELS then return nil, "there are bananas everywhere" end
  event(s, "peel", { seat = seat, x = x, y = y })
  s.peels[#s.peels + 1] = { id = s.n, x = x, y = y, t = 4, by = seat }
  local v, d = victim(s, seat, x, y)
  return s, { hit = v and d < 64000000 and { s.players[v] } or {} }
end

function cheat_dizzy(s, a, ctx)
  local seat, v = aimed(s, a, ctx, true)
  if not seat then return nil, v end
  s.f[v].dizzy = DIZZY
  blame(s, s.f[v], seat)
  event(s, "dizzy", { seat = v })
  return s, { hit = { s.players[v] } }
end

function cheat_anvil(s, a, ctx)
  local seat, v = aimed(s, a, ctx)
  if not seat then return nil, v end
  local f = s.f[v]
  event(s, "anvil", { seat = v })
  s.anvils[#s.anvils + 1] = { id = s.n, x = f.x + f.vx * 3, y = f.y + f.vy * 3, t = 7, by = seat }
  return s, { hit = { s.players[v] } }
end

function cheat_swap(s, a, ctx)
  local seat, v = aimed(s, a, ctx)
  if not seat then return nil, v end
  local m, f = s.f[seat], s.f[v]
  if not on_ring(m) then return nil, "you are not on the ring" end
  for _, w in ipairs({ "x", "y", "vx", "vy", "st", "t" }) do m[w], f[w] = f[w], m[w] end
  m.warp, f.warp, m.want, f.want = m.warp + 1, f.warp + 1, false, false
  m.byt = 0
  blame(s, f, seat)
  event(s, "swap", { seat = seat, on = v, x = m.x, y = m.y, u = f.x, v = f.y })
  return s, { hit = { s.players[v] } }
end

-- Whether an aimed cheat can hit anything now. If not the screen offers no tap,
-- and the app ends the aim and says so.
local function can_aim(s, seat, name)
  if s.phase ~= "play" or not s.f[seat] then return false end
  if name == "banana" then return #s.peels < PEELS and s.level < #RING end
  if name == "swap" and not on_ring(s.f[seat]) then return false end
  return victim(s, seat, MID, MID, name == "dizzy") ~= nil
end

function cheat_giant(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  local f = s.f[seat]
  if not on_ring(f) then return nil, "you are not on the ring" end
  if f.big > 0 then return nil, "you are huge already" end
  f.big, f.flat, f.slip, f.stun, f.rest = BIG, 0, 0, 0, REST
  event(s, "giant", { seat = seat })
  return s, { hit = {} }
end

function cheat_halo(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  local f = s.f[seat]
  if f.st == "rest" then return nil, "this round is only for the leaders" end
  if f.halo or f.saved or f.st == "back" then return nil, "you have a second life already" end
  if f.st == "fall" then
    f.saved, f.out = true, 0
  elseif f.st == "out" then
    come_back(s, seat)
  else
    f.halo = true
  end
  event(s, "halo", { seat = seat })
  return s, { hit = {} }
end

function cheat_belly_flop(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  local f = s.f[seat]
  if f.st == "rest" then return nil, "this round is only for the leaders" end
  if f.st == "fly" or f.st == "back" then return nil, "you are in the air already" end
  event(s, "jump", { seat = seat, x = f.x, y = f.y, up = on_ring(f) })
  f.sx, f.sy = f.x, f.y
  f.st, f.t, f.out, f.saved, f.byt, f.want = "fly", FLY, 0, false, 0, false
  f.big, f.flat, f.slip, f.dizzy, f.stun = 0, 0, 0, 0, 0
  f.x, f.y, f.vx, f.vy, f.warp = MID, MID, 0, 0, f.warp + 1
  return s
end

-- ── screen ──────────────────────────────────────────────────────────────────

local C = { white = "#FFFFFF", dark = "#121212", coral = "#FF6B6B", yellow = "#FFD93D", back = "#C77BA8", stone = "#A34A80", dust = "#FFFFFF@40" }
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E", "#FFA07A", "#B388FF" }
local FLOOR = { "#33102A", "#3B1430" }              -- the ring: two dark shades, a rope around it, the side below
local ROPE, WALL = "#FFA07A", "#996049"

local function text(data, size, weight, color, opts)
  opts = opts or {}
  return {
    type = "text", data = data, textAlign = opts.align, maxLines = 1, overflow = "ellipsis", style = "bodyMedium",
    copyWithStyle = { fontSize = size, fontWeight = weight, color = color, fontFamily = opts.family, letterSpacing = opts.spacing },
  }
end
local function box(child, color, radius, border, padding)
  return { type = "container", padding = padding, decoration = { color = color, borderRadius = radius, border = border }, child = child }
end
local function sized(w, h, child) return { type = "sizedBox", width = w, height = h, child = child } end
local function icon(name, size, color) return { type = "icon", icon = name, size = size, color = color } end

-- A fighter's head and hands, looking right, on a 60 x 60 drawing around the
-- body, which is a circle of 40 in the middle of it.
local SKIN, HAIR = "#FFD0BC", C.dark
local function dot(x, y, w, h, color, border, round)
  local it = box(sized(w, h), color, round or least(w, h) / 2, border)
  it.animate = false                             -- a new face is there at once, it does not melt into place
  return { type = "positioned", left = x - w / 2, top = y - h / 2, child = sized(w, h, it) }
end
local LINE = { color = HAIR, width = 1.4 }
local function figure(kids) return { type = "fittedBox", child = sized(60, 60, { type = "stack", children = kids }) } end
local function head(eyes, reach)
  local kids = {
    dot(46 + reach, 13, 13, 10, SKIN, LINE), dot(46 + reach, 47, 13, 10, SKIN, LINE),
    dot(18, 30, 9, 9, HAIR), dot(31, 30, 25, 25, HAIR), dot(34, 30, 23, 23, SKIN, LINE), dot(26, 30, 12, 19, HAIR),
  }
  for _, e in ipairs(eyes) do kids[#kids + 1] = e end
  return figure(kids)
end
local EYES = { dot(39, 25, 4, 5, HAIR), dot(39, 35, 4, 5, HAIR), dot(42, 30, 2, 4, "#FFA07A") }
local WIDE = { dot(38, 24, 8, 8, C.white, LINE), dot(38, 36, 8, 8, C.white, LINE), dot(39, 24, 3, 3, HAIR), dot(39, 36, 3, 3, HAIR), dot(44, 30, 3, 5, "#994040") }
local FACES = {
  calm = head(EYES, 0), push = head(EYES, 6), scared = head(WIDE, -3),
  flat = figure({ dot(50, 8, 15, 11, SKIN, LINE), dot(50, 52, 15, 11, SKIN, LINE), dot(33, 30, 30, 30, HAIR), dot(36, 30, 27, 27, SKIN, LINE),
                  dot(40, 24, 9, 2, HAIR), dot(40, 24, 2, 9, HAIR), dot(40, 36, 9, 2, HAIR), dot(40, 36, 2, 9, HAIR) }),
}
local STEEL, SHINE = C.back, C.white
local RIM = { color = C.dark, width = 1.8 }
local ANVIL = figure({ dot(30, 48, 40, 12, STEEL, RIM, 3), dot(30, 35, 20, 18, STEEL, RIM, 2), dot(12, 18, 20, 12, STEEL, RIM, 6),
                       dot(35, 20, 44, 17, STEEL, RIM, 3), dot(35, 15, 38, 4, SHINE, nil, 2) })

local function name_of(s, ctx, i)
  if s.players[i] == ctx.me then return "You" end
  return ctx.names[s.players[i]] or "Player " .. i
end

-- Everybody's points, always in the same places.
local function scores(s, ctx, me)
  local items, n, best = {}, #s.f, 0
  for i = 1, n do best = most(best, s.pts[i]) end
  for i = 1, n do
    local f = s.f[i]
    local here = not s.gone[i] and (alive(f) or s.phase == "after" and s.winner == i)
    local lead = best > 0 and s.pts[i] == best and not s.gone[i]
    -- With two, a cup for who leads.
    items[i] = { seat = i, name = name_of(s, ctx, i), value = tostring(s.pts[i]), icon = lead and "emoji_events_rounded" or nil, out = not here }
  end
  return { type = "seats", me = me, items = items }
end

-- ── the ring on screen ──────────────────────────────────────────────────────

local SLABS = 22
local COS, SIN = {}, {}
for i = 1, SLABS do
  COS[i], SIN[i] = math.cos(i * 2 * math.pi / SLABS), math.sin(i * 2 * math.pi / SLABS)
end
local M = MID / 1000

-- One level as loose slabs. q[i] = how long a slab has been falling, in ticks.
local function slabs(level, add, look)
  local out, inn = RING[level] / 1000, RING[level + 1] / 1000
  if inn < 1 then inn = 0.2 end
  local mid, thick = (out + inn) / 2, out - inn
  local wide = 2 * mid * math.tan(math.pi / SLABS) * 1.05
  for i = 1, SLABS do
    local it = look(i, level)
    if it then
      local r = mid + (it.off or 0)
      local k = it.k or 1
      add({ id = "b" .. level .. "." .. i, x = M + COS[i] * r + (it.dx or 0), y = M + SIN[i] * r + (it.dy or 0), w = thick * k, h = wide * k,
            shape = "tile", radius = 0.12, rotate = i / SLABS + (it.turn or 0), color = it.color, opacity = it.a, z = it.z })
    end
  end
end

local function ring(s, add)
  local L = s.level
  local crack = s.phase == "play" and s.left <= WARN and L < #RING
  local first = crack and L + 1 or L
  local reach = RING[first] / 1000
  if reach > 0 then
    add({ id = "w" .. first, x = M, y = M + 1.1, size = reach * 2, color = WALL, z = 1 })
    for l = first, #RING - 1 do
      add({ id = "l" .. l, x = M, y = M, size = RING[l] / 500, color = FLOOR[l % 2 + 1], edge = l == first and ROPE or "#5E1C48",
            border = l == first and 0.9 / (2 * reach) or 0.006, z = 2 + l })
    end
    -- The two starting lines in the middle.
    if reach > 4 then
      for n = -1, 1, 2 do add({ id = "line" .. n, x = M + n * 1.3, y = M, w = 0.4, h = 3.4, shape = "box", color = ROPE, z = 12 }) end
    end
  end
  if crack then
    local late = WARN - s.left
    slabs(L, add, function(i)
      local j = (i * 7 + s.k * 5) % 5 - 2
      local by = 0.03 + late * 0.008
      return { dx = j * by, dy = ((i * 3 + s.k * 7) % 5 - 2) * by, k = 0.97 - late * 0.004, turn = j * by * 0.02,
               color = (late + i % 3) % 4 < 2 and C.coral or ROPE, z = 9 }
    end)
  end
  local gone = s.k - s.dropped
  if s.dropped > 0 and gone < 12 and L > 1 then
    slabs(L - 1, add, function(i)
      local q = gone - i * 7 % 4
      local k = q < 0 and 0.9 or 0.9 - q * 0.115
      if k < 0.1 then return nil end
      return { k = k, off = q > 0 and q * 0.22 or 0, dy = q > 0 and q * q * 0.02 or 0, turn = q > 0 and q * (i % 2 == 0 and 0.018 or -0.018) or 0,
               a = k, color = q > 2 and "#4B3830" or WALL, z = -5 }
    end)
  end
end

local function fighter(s, ctx, i, me, add, live)
  local f = s.f[i]
  if f.st == "rest" or f.st == "out" then return end
  local id, x, y, r = "f" .. i, f.x / 1000, f.y / 1000, radius(s, f) / 1000
  local mine, color = i == me, SEAT[i]
  local k, a, z, turn, look = 1, 1, 60 + i, f.d / 32, "calm"
  local speed = root(f.vx * f.vx + f.vy * f.vy)
  if speed > 200 then look = "push" end
  if f.slip > 0 then turn, look = (f.d - f.slip * 64 / SLIP) / 32, "scared" end
  if f.dizzy > 0 or f.stun > 1 then look = "scared" end
  local flat = f.flat > 0
  if flat then look = "flat" end
  if f.st == "teeter" then
    turn, look, k = turn + (f.t % 2 == 0 and 0.07 or -0.07), "scared", 1.08
  elseif f.st == "fall" then
    local q = FALL - f.t
    k, a, z, turn, look = 1.05 - q * 0.1, least(1, 1.5 - q * 0.13), -3, turn + q * 0.09, "scared"
  elseif f.st == "fly" then
    -- Up from where they stood, then down on the middle, bigger and bigger.
    if f.t > 7 then
      local q = FLY - f.t
      x, y, k, a = f.sx / 1000, f.sy / 1000 - q * 2, 1 + q * 0.5, 1 - q * 0.22
      id = "u" .. i
    else
      k, a = 1.6 + (f.t - 1) * 0.28, f.t > 5 and 0.35 or 1
    end
    z, look = 90 + i, "scared"
    add({ id = id .. "t", x = M, y = M, size = 5 + (FLY - f.t) * 1.1, color = "#000000@45", z = 58, enter = "grow" })
    add({ id = id .. "o", x = M, y = M, size = 5 + (FLY - f.t) * 1.1, shape = "ring", color = color, z = 59, enter = "grow" })
  elseif f.st == "back" then
    k, a, z = 1 + f.t * 0.2, f.t > 6 and 0.4 or 1, 90 + i
    add({ id = id .. "t", x = x, y = y, size = r * 2.2 - f.t * 0.2, color = "#000000@40", z = 58 })
  end
  local ground = on_ring(f)
  if ground then add({ id = id .. "s", x = x + 0.25, y = y + 0.5, size = r * 2.05, color = "#000000@35", z = 40, warp = f.warp }) end
  -- Me: a white ring around the feet; it is wide and bright when the dash is rested.
  if mine and ground and s.phase ~= "after" then
    local ready = f.rest >= REST and f.stun == 0
    add({ id = id .. "m", x = x, y = y, size = r * 2 * (1.08 + 0.3 * f.rest / REST), color = "#FFFFFF@16", edge = ready and C.white or C.back, border = 0.06,
          z = 41, warp = f.warp })
  end
  local fast = least(speed, 700) / 700
  local w, h = r * 2 * k * (1 + 0.16 * fast), r * 2 * k * (1 - 0.1 * fast)
  if flat then w, h = r * 2.7, r * 2.7 end
  add({ id = id, x = x, y = y, w = w, h = h, rotate = turn, color = color, edge = C.dark, border = 0.07, opacity = a, z = z,
        warp = f.warp, bump = s.phase == "after" and s.winner == i and s.t // 4 or f.big > 0 and "big" or "small",
        trail = ground and speed > 260 and color .. "@70" or nil, enter = "pop", leave = "none" })
  local full = r * 3 * k * (flat and 1.35 or 1)
  add({ id = id .. "h", x = x, y = y, size = full, rotate = turn, child = FACES[look], opacity = a, z = z, warp = f.warp, leave = "none" })
  if f.halo or f.saved or f.st == "back" then
    add({ id = id .. "a", x = x, y = y - r * 1.25 * k, w = r * 1.5 * k, h = r * 0.62 * k, color = "#00000000", edge = C.yellow, border = 0.3, z = 95, warp = f.warp })
  end
  if f.dizzy > 0 then
    for n = 0, 2 do
      local t = (s.k * 0.11 + n / 3) * 2 * math.pi
      add({ id = id .. "d" .. n, x = x + math.cos(t) * r * 1.1, y = y - r * 0.5 + math.sin(t) * r * 0.55, size = 1.7, shape = "star", color = C.yellow, z = 96, warp = f.warp })
    end
  end
  -- Names before the start, and always a small arrow over me.
  if s.phase == "ready" then
    add({ id = id .. "n", x = x, y = y - r - 1.5, size = 6.4, text = mine and "YOU" or string.sub(name_of(s, ctx, i), 1, 10), ink = C.white, z = 97 })
  elseif mine and ground and s.phase == "play" then
    add({ id = id .. "v", x = x, y = y - r - 1.4, size = 2, shape = "triangle", rotate = 0.5, color = C.white, edge = C.dark, border = 0.1, z = 97, warp = f.warp })
  end
  -- Somebody an armed cheat can hit.
  if ctx.arming and live and not mine and ground and (ctx.arming == "swap" or ctx.arming == "dizzy" and f.dizzy == 0 or ctx.arming == "anvil") then
    add({ id = id .. "c", x = x, y = y, size = r * 2 + 1.8, color = "#00000000", edge = C.coral, border = 0.09, z = 98, pulse = true, warp = f.warp })
  end
end

-- Where a word about a fighter stands: above them, or below when they are near the top; never cut off.
local function beside(x, y, size)
  return { x = least(most(x, 9), COLS - 8), y = y - size - 1.8 < 4 and y + size + 2.2 or y - size - 1.8 }
end

-- What happened, as effects. The number of the event is in every id: they play once.
local function effects_of(s, e, me, list)
  local n = 0
  local function add(x)
    n = n + 1
    x.id = e.id .. "." .. n
    list[#list + 1] = x
  end
  local at = e.x and { x = e.x / 1000, y = e.y / 1000 } or nil
  local kind, seat, mine = e.kind, e.seat, e.seat == me
  local who = seat and seat > 0 and { sprite = "f" .. seat } or nil
  local color = seat and SEAT[seat]
  -- Words stand beside a fighter, not on them: above, and for a fall towards the middle.
  local f = who and s.f[seat]
  local over = f and beside(f.x / 1000, f.y / 1000, s.size / 1000)
  if kind == "fall" then over = { x = at.x + (M - at.x) * 0.36, y = at.y + (M - at.y) * 0.36 } end
  if kind == "go" then
    add({ fx = "text", at = { x = M, y = M }, text = "GO!", color = C.yellow, size = 8, ms = 450, sound = "go", buzz = "medium" })
  elseif kind == "bump" then
    -- Drawn when they touch on the screen: at the end of this tick.
    local p, ours = e.p / 600, e.a == me or e.b == me
    add({ fx = "hit", at = at, color = p > 0.9 and C.yellow or C.white, size = 2.2 + 2.6 * p, power = p * (ours and 1 or 0.5), delay = 85, buzz = ours and (p > 0.8 and "heavy" or "medium") or false })
    if p > 0.6 then add({ fx = "sparks", at = at, color = C.yellow, size = 3 + p, count = math.floor(14 * p), delay = 85 }) end
    if p > 0.95 then
      add({ fx = "shockwave", at = at, color = C.white, size = 4 + 2 * p, delay = 85 })
      add({ fx = "text", at = beside(at.x, at.y, s.size / 1000 + 1), text = e.id % 2 == 0 and "BAM!" or "BONK!", color = C.white, size = 3.4 + p, delay = 90 })
    end
  elseif kind == "teeter" then
    add({ fx = "text", at = over, text = mine and "TAP BACK!" or "WHOA!", color = mine and C.coral or C.white, size = mine and 4.5 or 3, sound = mine and "tick" or false, buzz = mine and "medium" or false })
  elseif kind == "fall" then
    add({ fx = "smoke", at = at, color = C.dust, size = 4, count = 12, sound = "whoosh", buzz = mine and "heavy" or false })
    add({ fx = "shake", power = mine and 0.9 or 0.45 })
    add({ fx = "text", at = over, text = e.saved and "NOT YET!" or "OUT!", color = color, size = 5, delay = 160, ms = 900 })
    if not e.saved then add({ fx = "burst", at = who, color = color, size = 2.5, count = 22, delay = 820, sound = mine and "lose" or "pop", buzz = false }) end
    if e.by > 0 and not s.duel then
      add({ fx = "text", at = { anchor = "seat" .. e.by }, text = "+" .. worth(s), color = SEAT[e.by], size = 4, delay = 250, ms = 900, sound = e.by == me and "coin" or false })
    end
  elseif kind == "crack" then
    add({ fx = "shake", power = 0.35, sound = "tick", buzz = "light" })
    local r = RING[s.level] / 1000
    for i = 0, 3 do add({ fx = "smoke", at = { x = M + COS[i * 5 + 2] * r, y = M + SIN[i * 5 + 2] * r }, color = C.dust, size = 2.4, count = 5, delay = i * 60 }) end
  elseif kind == "drop" then
    add({ fx = "shake", power = 0.8, sound = "explode", buzz = "medium" })
    local r = RING[s.level] / 1000 + 1.2
    for i = 0, 6 do add({ fx = "smoke", at = { x = M + COS[i * 3 + 1] * r, y = M + SIN[i * 3 + 1] * r }, color = C.dust, size = 3.2, count = 6, delay = i * 25 }) end
  elseif kind == "won" then
    if who then
      add({ fx = "slow", ms = 350 })
      add({ fx = "confetti", at = who, color = color, count = 60, delay = 350, sound = mine and "coin" or false })
      add({ fx = "shockwave", at = who, color = color, size = 7, delay = 350 })
    end
    for i = 1, #s.f do
      if s.gain[i] > 0 then add({ fx = "text", at = { anchor = "seat" .. i }, text = "+" .. s.gain[i], color = C.yellow, size = 4.5, delay = 700, ms = 1100 }) end
    end
  elseif kind == "peel" then
    add({ fx = "shockwave", at = at, color = C.yellow, size = 2.5, delay = 350, sound = "place" })
  elseif kind == "slip" then
    add({ fx = "burst", at = at, color = C.yellow, size = 3, sound = "slash", buzz = mine and "heavy" or false })
    add({ fx = "text", at = over, text = "WHOOPS!", color = C.yellow, size = 4 })
  elseif kind == "dizzy" then
    add({ fx = "shockwave", at = who, color = C.yellow, size = 4, sound = "zap", buzz = mine and "heavy" or false })
    add({ fx = "text", at = over, text = mine and "WRONG WAY!" or "DIZZY!", color = C.yellow, size = 3.4 })
  elseif kind == "anvil" then
    add({ sound = "whoosh", buzz = mine and "medium" or false })
    if mine then add({ fx = "text", at = over, text = "LOOK UP!", color = C.coral, size = 4.5 }) end
  elseif kind == "clang" then
    add({ fx = "hit", at = at, color = C.white, size = 6, power = 1.3, sound = "explode", buzz = "heavy" })
    add({ fx = "smoke", at = at, color = C.dust, size = 5, count = 16 })
    add({ fx = "shockwave", at = at, color = ROPE, size = 8 })
    add({ fx = "text", at = beside(at.x, at.y, 2), text = e.got > 0 and "SPLAT!" or "MISSED!", color = C.white, size = 5, delay = 60 })
  elseif kind == "swap" then
    local to = { x = e.u / 1000, y = e.v / 1000 }
    add({ fx = "lightning", at = at, to = to, color = SEAT[seat], size = 2, ms = 300, sound = "steal" })
    add({ fx = "burst", at = at, color = SEAT[seat], size = 4, sound = false })
    add({ fx = "burst", at = to, color = SEAT[e.on], size = 4, sound = false })
    if e.on == me then add({ fx = "text", at = beside(to.x, to.y, 2), text = "SWAPPED!", color = C.coral, size = 4.5, buzz = "heavy" }) end
  elseif kind == "giant" then
    add({ fx = "shockwave", at = who, color = color, size = 8, sound = "go", buzz = "heavy" })
    add({ fx = "shake", power = 0.6 })
  elseif kind == "halo" then
    add({ fx = "glow", at = who, color = C.yellow, size = 5, ms = 700, sound = "coin" })
  elseif kind == "landed" then
    add({ fx = "shockwave", at = at, color = C.yellow, size = 7, sound = "hit", buzz = "medium" })
    add({ fx = "smoke", at = at, color = C.dust, size = 4, count = 12 })
    add({ fx = "text", at = over, text = "I'M BACK!", color = color, size = 4.5, ms = 800 })
  elseif kind == "jump" then
    if e.up then add({ fx = "smoke", at = at, color = C.dust, size = 5, count = 16 }) end
    add({ fx = "shockwave", at = at, color = color, size = 6, sound = "whoosh", buzz = "medium" })
    if not mine then add({ fx = "text", at = { x = M, y = 27 }, text = "RUN TO THE MIDDLE!", color = C.white, size = 3.4, ms = 1000 }) end
  elseif kind == "flop" then
    add({ fx = "explode", at = at, color = color, size = 6, power = 1.6 })
    add({ fx = "stop", ms = 110 })
    add({ fx = "shockwave", at = at, color = C.white, size = 12 })
    add({ fx = "shockwave", at = at, color = color, size = 12, delay = 110 })
    add({ fx = "text", at = { x = M + 1.5, y = 5 }, text = "BELLY FLOP!", color = color, size = 5, ms = 1100 })
  elseif kind == "left" then
    add({ fx = "smoke", at = at, size = 5, count = 14, sound = "pop" })
  end
end

local function board(s, ctx, me, live)
  local items = {}
  local function add(t) items[#items + 1] = t end
  -- The deep: a few stars far below.
  for i = 1, 14 do
    add({ id = "s" .. i, x = i * 23 % 37, y = i * 13 % 38, size = 0.3 + i % 3 * 0.14, color = C.stone, z = -9 })
  end
  ring(s, add)
  for _, p in ipairs(s.peels) do
    local x, y, k = p.x / 1000, p.y / 1000, 1 + p.t * 0.35
    for n = 0, 1 do
      add({ id = "p" .. p.id .. "." .. n, x = x, y = y - p.t * 1.5, w = 3 * k, h = 1.05 * k, shape = "box", radius = 0.5, rotate = 0.09 + n * 0.25, color = C.yellow, edge = C.dark, border = 0.14, z = 30 + n })
    end
    add({ id = "p" .. p.id .. "c", x = x, y = y - p.t * 1.5, size = 1 * k, color = C.dark, z = 32 })
  end
  for i = 1, #s.f do
    if i ~= me then fighter(s, ctx, i, me, add, live) end
  end
  if s.f[me] then fighter(s, ctx, me, me, add, live) end
  for _, a in ipairs(s.anvils) do
    local x, y = a.x / 1000, a.y / 1000
    add({ id = "a" .. a.id .. "s", x = x, y = y, size = 5.6 - a.t * 0.35, color = "#000000@50", z = 80 })
    add({ id = "a" .. a.id .. "r", x = x, y = y, size = 6, shape = "ring", color = C.coral, z = 81, pulse = true })
    add({ id = "a" .. a.id, x = x, y = y - (a.t - 1) * 3, size = 7, child = ANVIL, z = 99, from = { x = x, y = y - 24 }, leave = "burst" })
  end
  if s.phase == "ready" then
    if s.round == 1 and live then
      -- Shown, not told: a finger, and the way you go.
      local f = s.f[me]
      local x, y = f.x / 1000, f.y / 1000
      local u, v = M - x, M - y
      for n = 1, 3 do add({ id = "go" .. n, x = x + u * (0.32 + n * 0.13), y = y + v * (0.32 + n * 0.13), size = 0.8, color = C.white, z = 98 }) end
      add({ id = "finger", x = x + u * 0.95 + 0.6, y = y + v * 0.95 + 1.6, size = 5, icon = "touch_app_rounded", ink = C.white, z = 99, pulse = true })
    end
  elseif s.phase == "after" then
    local w = s.winner
    local words = w == 0 and "NOBODY WINS" or w == me and "YOU WIN THE ROUND!" or string.upper(string.sub(name_of(s, ctx, w), 1, 12)) .. " WINS"
    if s.t <= AFTER - 8 then
      add({ id = "banner", x = M, y = 7.8, w = 28, h = 5, z = 200, style = "snap", leave = "fade", child = { type = "fittedBox", child =
        box(text(words, 22, "w800", C.dark, { family = "Orbitron" }), C.white, 14, { color = C.dark, width = 3 },
          { left = 18, right = 18, top = 8, bottom = 8 }) } })
    end
  end
  -- The corners the round ring leaves free.
  local last = s.round == s.rounds and not s.duel
  add({ id = "r1", x = 4, y = 1.6, size = 7, text = "ROUND", ink = C.white, z = 100 })
  add({ id = "r2", x = 4, y = 4.6, size = 7, text = s.duel and "EXTRA" or s.round .. "/" .. s.rounds, ink = C.white, z = 100 })
  if last then add({ id = "x2", x = COLS - 3, y = 3.4, size = 8, text = "x2", ink = C.yellow, z = 100, pulse = true }) end
  if ctx.arming == "banana" and live and RING[s.level] > 0 then
    add({ id = "aim", x = M, y = M, size = RING[s.level] / 500, color = "#00000000", edge = C.coral, border = 0.02, z = 39, pulse = true })
  end

  local fx = {}
  for _, e in ipairs(s.log) do effects_of(s, e, me, fx) end
  for i = 1, #s.f do
    local f = s.f[i]
    if s.k - f.dk < 4 then
      fx[#fx + 1] = { id = "d" .. i .. "." .. f.dash, fx = "smoke", at = { x = f.sx / 1000, y = f.sy / 1000 }, color = C.dust, size = 2.2, count = 5, sound = i == me and "whoosh" or false }
      if i == me then fx[#fx + 1] = { id = "g" .. f.dash, fx = "shockwave", at = { x = f.tx / 1000, y = f.ty / 1000 }, color = C.white, size = 1.5 } end
    end
  end
  if s.phase == "ready" and s.t == (s.round == 1 and READY1 or READY) and s.round > 1 then
    -- Two stand left and right, so the words go over them; more stand all around.
    local high = (#s.f == 2 or s.duel) and M - 9 or M
    fx[#fx + 1] = { id = "round" .. s.round, fx = "text", at = { x = M, y = last and high - 2 or high }, text = s.duel and "EXTRA ROUND" or last and "LAST ROUND" or "ROUND " .. s.round, color = last and C.yellow or C.white, size = not (last or s.duel) and 4 or high < M and 3 or 2.4, ms = 1100 }
    if last then fx[#fx + 1] = { id = "double" .. s.round, fx = "text", at = { x = M, y = high + 2.5 }, text = "x2", color = C.yellow, size = 7, ms = 1100, sound = false } end
  end
  local f = s.f[me]
  local can = live and s.phase ~= "after" and (f and on_ring(f))
  if live and ctx.arming then can = can_aim(s, me, ctx.arming) end
  return {
    type = "sprites", cols = COLS, rows = ROWS, flow = TICK, clip = true, label = "Sumo ring",
    each = { enter = "none", leave = "none" },
    items = items, effects = fx,
    onTap = can and { actionType = "move", data = { ring = true } } or nil,
  }
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s, ctx)
  local me = seat_of(s, ctx.me) or 0
  local live = not result and me > 0 and not s.gone[me]
  local f, aim = s.f[me], ctx.arming and live
  local hint = "Tap where to dash. Push them off!"
  if result then hint = "Game over"
  elseif aim then hint = ctx.arming == "banana" and "Tap where the banana goes" or "Tap your victim"
  elseif f and live and s.phase == "play" then
    if f.st == "rest" then hint = "The leaders play on. You can still cheat!"
    elseif f.st == "out" or f.st == "fall" and not f.saved then hint = "You are out. Your cheats are not!"
    elseif f.dizzy > 0 then hint = "Dizzy! You run the wrong way"
    elseif f.flat > 0 then hint = "Flat as a pancake" end
  end
  return { type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch", children = {
    scores(s, ctx, me),
    box(board(s, ctx, me, live), "#5E1C48", 14, aim and { color = C.coral, width = 4 } or nil, 8),
    { type = "banner", icon = "bolt_rounded", mine = true, text = "LIVE: ALL AT ONCE", hint = hint, hidden = (result or aim) and true or false },
  } }
end

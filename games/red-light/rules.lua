-- Red Light, Green Light, a live race on the clock for 2 to 6 players.
--
-- Green: every tap is a step. Then the owl gets restless (CAREFUL!), turns round, and
-- it is red: whoever taps now is sent back 10 steps. First over the line has the round.
-- Two rounds win the match; nobody has two, then the third round decides it all.
--
-- Fair for a slow connection. Three things together, all in ticks of 0.15 s:
--   WARN 6    "CAREFUL!" is always 0.9 s long. A person needs about 0.3 s to react and
--             a slow phone 0.3 s to hear of it, so there is time to stop.
--   GRACE 3   the first 0.45 s of red nobody is caught: a tap then does nothing.
--   data.k    every tap says which tick was on the screen. A tap made on a picture from
--             before the red light does nothing either, up to STALE ticks (1.2 s) late.
--
-- Everybody who can be decided about, decided:
--   Two cross the line in one tick     the server's order; for steps kept from the tick
--                                      before, chance.
--   Many taps on one red light         caught once, not again until the next one.
--   Tapping while you tumble           does nothing.
--   Nobody gets there in a minute      whoever is in front has the round.
--   Somebody leaves                    their lane is empty, the race goes on.
--
-- When the light changes next (`left`) is on every phone, but never in a view. Neither is
-- a fake green light, but for who made it, and the one who sees it cannot tell.

local TICK = 150
manifest = {
  tick = TICK,
  rewards = { payback = 40, meter_cheat = 25, meter_hit = 10 },
  cheats = {
    push   = { cost = 25, cooldown = 50, target = "player", icon = "back_hand_rounded",
               description = "Push somebody over. On a red light the owl thinks they moved" },
    fake   = { secret = true, cost = 25, cooldown = 50, target = "player", icon = "theater_comedy_rounded",
               description = "One player sees a green light while it is still red" },
    banana = { cost = 20, cooldown = 50, target = "player", icon = "nightlight_round",
               description = "A banana peel in front of somebody. They slip and slide 8 steps back" },
    dummy  = { cost = 30, cooldown = 50, target = "none", icon = "portrait_rounded",
               description = "Hide behind a cardboard you, and run on the next red light" },
    wake   = { cost = 20, cooldown = 50, target = "none", icon = "campaign_rounded",
               description = "Shout at the owl: it turns round right now" },
    rocket = { cost = 30, cooldown = 50, target = "none", icon = "rocket_launch_rounded",
               description = "Fly 10 steps ahead, on any light" },
    sneeze = { super = true, target = "none", icon = "air_rounded",
               description = "The owl sneezes and blows everybody else 20 steps back" },
  },
}

local LEN = { 0, 96, 94, 92, 90, 90 }  -- steps to the line, by how many play
local ROUNDS, CUPS = 3, 2
local READY1, READY, AFTER, SHOW = 26, 18, 24, 9
local WARN, GRACE, STALE, RUDE = 6, 3, 8, 3
local GREEN, GREENS = 7, 10            -- a green light is 7 to 17 ticks, and CAREFUL after it
local RED, REDS = 11, 7                -- a red one 11 to 18
local BACK, SLIDE, BLOWN, FLY = 10, 8, 20, 10
local LIMIT = 400
local FAKE_AT, FAKE = 6, 10            -- a fake green starts this long after red, and lasts
local BUSY = { caught = 8, slip = 7, trip = 6, rocket = 6, blown = 9 }   -- ticks of each tumble

-- ── who is who ──────────────────────────────────────────────────────────────

local function whole(n, lo, hi)
  return type(n) == "number" and n == math.floor(n) and n >= lo and n <= hi
end

local function seat_of(s, uid)
  for i = 1, #s.players do
    if s.players[i] == uid then return i end
  end
  return nil
end

local function is_in(s, seat) return s.players[seat] ~= nil and not s.gone[seat] end

-- What just happened, for the screen to play once. The last eight, newest first.
local function event(s, kind, seat, e)
  e = e or {}
  s.n = s.n + 1
  e.id, e.kind, e.seat = s.n, kind, seat
  table.insert(s.log, 1, e)
  s.log[9] = nil
end

-- ── the light ───────────────────────────────────────────────────────────────

local function light(s, to)
  s.light, s.since = to, s.t
  if to == "green" then
    s.left = GREEN + math.random(0, GREENS)
    for i = 1, #s.players do s.tagged[i] = false end
  elseif to == "warn" then
    s.left = WARN
  else
    s.left = RED + math.random(0, REDS)
    for i = 1, #s.players do
      s.bank[i] = 0
      if s.fake[i] then s.left = math.max(s.left, FAKE_AT + FAKE + 3) end
      if s.dummy[i] then s.dummy[i] = "red" end
    end
  end
  event(s, "light", 0, { to = to })
end

local function start_round(s)
  s.round, s.phase, s.left, s.clock = s.round + 1, "ready", s.round == 0 and READY1 or READY, 0
  s.light, s.since, s.winner = "ready", s.t, 0
  for i = 1, #s.players do
    s.pos[i], s.bank[i], s.act[i], s.tagged[i] = 0, 0, false, false
    s.fake[i], s.dummy[i], s.peel[i] = false, false, false
  end
end

local function end_round(s, seat)
  s.phase, s.left, s.winner = "after", AFTER, seat
  for i = 1, #s.players do s.bank[i], s.fake[i], s.dummy[i], s.peel[i] = 0, false, false, false end
  if seat > 0 then s.cups[seat] = s.cups[seat] + 1 end
  s.last = s.round >= ROUNDS or seat > 0 and s.cups[seat] >= CUPS
  event(s, "finish", seat)
end

-- ── runners ─────────────────────────────────────────────────────────────────

-- A tumble (or a flight): from where they are to `to`, with nothing else to do meanwhile.
local function tumble(s, seat, kind, to)
  local was = s.pos[seat]
  s.act[seat] = { kind = kind, at = s.t, was = was }
  s.pos[seat], s.bank[seat] = math.max(0, math.min(s.len - 1, to)), 0
end

local function catch(s, seat, why)
  s.tagged[seat], s.dummy[seat], s.fake[seat] = true, false, false
  tumble(s, seat, "caught", s.pos[seat] - BACK)
  event(s, "caught", seat, { why = why })
end

local function step(s, seat)
  s.pos[seat], s.moved[seat] = s.pos[seat] + 1, s.t
  if s.pos[seat] >= s.len then
    end_round(s, seat)
  elseif s.peel[seat] and s.pos[seat] >= s.peel[seat] then
    s.peel[seat] = false
    tumble(s, seat, "slip", s.pos[seat] - SLIDE)
    event(s, "slip", seat)
  end
end

-- ── the rules ───────────────────────────────────────────────────────────────

function init(players)
  local s = { players = players, t = 0, n = 0, log = {}, round = 0, len = LEN[#players], last = false,
              pos = {}, bank = {}, moved = {}, act = {}, tagged = {}, fake = {}, dummy = {}, peel = {}, cups = {}, gone = {},
              blow = -99, sneezer = 0 }
  for i = 1, #players do s.cups[i], s.gone[i], s.moved[i] = 0, false, 0 end
  start_round(s)
  return s
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil or s.gone[seat] then return nil, "not a player" end
  if a.run ~= true or not whole(a.k, 0, s.t) then return nil, "tap to run" end
  -- A tap that means nothing now is fine, and changes nothing.
  if s.phase ~= "play" or s.act[seat] then return s end
  if s.light == "red" and not s.dummy[seat] then
    local old = a.k < s.since and s.t - a.k <= STALE
    if old or s.t - s.since < GRACE or s.tagged[seat] then return s end
    catch(s, seat, s.fake[seat] and s.fake[seat].at > 0 and "fake" or "tap")
    return s
  end
  if s.moved[seat] < s.t then step(s, seat) else s.bank[seat] = 1 end
  return s
end

function tick(s, ctx)
  if s.phase == "over" then return nil end
  s.t, s.left = s.t + 1, s.left - 1
  for i = 1, #s.players do
    local a = s.act[i]
    if a and s.t - a.at >= BUSY[a.kind] then s.act[i] = false end
  end
  if s.phase == "ready" then
    if s.left <= 0 then
      s.phase = "play"
      light(s, "green")
    end
    return s
  end
  if s.phase == "after" then
    if s.left <= SHOW and s.last then s.phase = "over"
    elseif s.left <= 0 then start_round(s) end
    return s
  end

  s.clock = s.clock + 1
  if s.clock >= LIMIT then
    local best, who = 0, 0
    for i = 1, #s.players do
      if not s.gone[i] and s.pos[i] >= best and s.pos[i] > 0 then
        best, who = s.pos[i], s.pos[i] > best and i or 0
      end
    end
    end_round(s, who)
    return s
  end
  -- A step kept from the tick before. Who is first in line changes every time.
  if s.light ~= "red" then
    local first = math.random(#s.players)
    for k = 0, #s.players - 1 do
      local i = (first + k - 1) % #s.players + 1
      if s.bank[i] > 0 and not s.act[i] and not s.gone[i] then
        s.bank[i] = 0
        step(s, i)
        if s.phase ~= "play" then return s end
      end
    end
  else
    for i = 1, #s.players do
      local f = s.fake[i]
      if f and f.at == 0 and s.t - s.since >= FAKE_AT and not s.act[i] then
        f.at, s.tagged[i] = s.t, false
        s.left = math.max(s.left, FAKE + 3)
      elseif f and f.at > 0 and s.t - f.at >= FAKE then
        s.fake[i] = false
      end
    end
  end
  if s.left <= 0 then
    if s.light == "red" then
      for i = 1, #s.players do
        if s.dummy[i] == "red" then s.dummy[i] = false end
      end
    end
    light(s, s.light == "green" and "warn" or s.light == "warn" and "red" or "green")
  end
  return s
end

function leave(s, uid, ctx)
  local seat = seat_of(s, uid)
  if seat == nil or s.gone[seat] then return s end
  s.gone[seat], s.act[seat], s.fake[seat], s.dummy[seat], s.peel[seat], s.bank[seat] = true, false, false, false, false, 0
  event(s, "leave", seat, { x = s.pos[seat] })
  return s
end

-- Better, worse or the same: the last round when it decided, then cups, then who was in front.
local function compare(s, a, b)
  if a == s.winner then return 1 elseif b == s.winner then return -1 end
  for _, what in ipairs({ s.cups, s.pos }) do
    if what[a] ~= what[b] then return what[a] > what[b] and 1 or -1 end
  end
  return 0
end

function outcome(s, ctx)
  if s.phase ~= "over" then return nil end
  local order, places = {}, {}
  for i = 1, #s.players do
    if not s.gone[i] then
      local at = #order + 1
      while at > 1 and compare(s, i, order[at - 1]) > 0 do at = at - 1 end
      table.insert(order, at, i)
    end
  end
  for n, i in ipairs(order) do
    if n > 1 and compare(s, i, order[n - 1]) == 0 then
      local p = places[#places]
      p[#p + 1] = s.players[i]
    else
      places[#places + 1] = { s.players[i] }
    end
  end
  if #places == 0 then return { draw = true } end
  if #places[1] > 1 then return { draw = true, ranking = places, message = "Nobody was in front" } end
  local best = order[1]
  return { winner = s.players[best], ranking = places,
           message = s.cups[best] >= CUPS and "The winner won 2 rounds" or best == s.winner and "The winner won the last round" or nil }
end

-- ── cheats ──────────────────────────────────────────────────────────────────

local function cheater(s, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil or s.gone[seat] then return nil, "not a player" end
  if s.phase ~= "play" then return nil, "wait for the green light" end
  return seat
end

local function can_hit(s, name, by, seat)
  if s.phase ~= "play" or not is_in(s, seat) or seat == by then return false end
  if name == "push" then return not s.act[seat] end
  if name == "banana" then return not s.peel[seat] and not s.act[seat] end
  return true
end

local function victim(s, a, ctx, name)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if not whole(a.seat, 1, #s.players) or not is_in(s, a.seat) or a.seat == seat then return nil, "pick another runner" end
  if not can_hit(s, name, seat, a.seat) then return nil, "they are down already" end
  return seat, a.seat
end

function cheat_push(s, a, ctx)
  local seat, to = victim(s, a, ctx, "push")
  if seat == nil then return nil, to end
  event(s, "push", seat, { to = to })
  if s.light == "red" then catch(s, to, "push") else tumble(s, to, "trip", s.pos[to]) end
  return s, { hit = { s.players[to] } }
end

function cheat_fake(s, a, ctx)
  local seat, to = victim(s, a, ctx, "fake")
  if seat == nil then return nil, to end
  -- Two fakes on one player: the newer one counts, unless the older one is being seen right
  -- now. Nobody is told: who made the older one still sees that it is there.
  local old = s.fake[to]
  if not (old and old.at > 0) then
    local by = { seat }
    for _, o in ipairs(old and old.by or {}) do if o ~= seat then by[#by + 1] = o end end
    s.fake[to] = { by = by, at = 0 }
  end
  if s.light == "red" then s.left = math.max(s.left, FAKE_AT + FAKE + 3) end
  event(s, "faked", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_banana(s, a, ctx)
  local seat, to = victim(s, a, ctx, "banana")
  if seat == nil then return nil, to end
  s.peel[to] = math.min(s.len, s.pos[to] + 10)
  if s.peel[to] == s.len then s.peel[to] = math.min(s.len - 1, s.pos[to] + 1) end
  event(s, "peel", seat, { to = to })
  if s.pos[to] >= s.peel[to] then
    s.peel[to] = false
    tumble(s, to, "slip", s.pos[to] - SLIDE)
    event(s, "slip", to)
  end
  return s, { hit = { s.players[to] } }
end

function cheat_dummy(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if s.dummy[seat] then return nil, "you are behind one already" end
  s.dummy[seat] = s.light == "red" and "red" or "wait"
  event(s, "dummy", seat)
  return s, { hit = {} }
end

function cheat_wake(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if s.light ~= "green" then return nil, "the owl is awake already" end
  light(s, "warn")
  s.left = RUDE
  event(s, "wake", seat)
  return s
end

function cheat_rocket(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if s.act[seat] then return nil, "get up first" end
  if s.pos[seat] >= s.len - 1 then return nil, "one more step and you are there" end
  tumble(s, seat, "rocket", s.pos[seat] + FLY)
  if s.peel[seat] and s.peel[seat] <= s.pos[seat] then s.peel[seat] = false end
  event(s, "rocket", seat)
  return s, { hit = {} }
end

function cheat_sneeze(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  for i = 1, #s.players do
    if i ~= seat and not s.gone[i] then
      tumble(s, i, "blown", s.pos[i] - BLOWN)
      s.dummy[i], s.peel[i] = false, false
    end
  end
  s.blow, s.sneezer = s.t, seat
  event(s, "sneeze", seat)
  return s
end

-- ═══ the screen ═════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { ink = "#121212", cell = "#33102A", cell2 = "#3B1430", dim = "#4A1A3C", back = "#C77BA8", stone = "#A34A80", page = "#1C0A17",
            none = "#00000000", mint = "#98D8C8", coral = "#FF6B6B", sky = "#4FC3F7", yellow = "#FFD93D", white = "#FFFFFF",
            fire = "#FF7A2A", violet = "#B388FF", wood = "#FFD0BC" }
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E", "#FFA07A", "#B388FF" }
local COLS, ROWS = 12, 13
local FROM, LINE = 9.25, 4.55          -- the runners' middle, at the start and on the line
local BAND, PAD = 10.62, 11.98         -- where the dark strip starts, and the button on it
local OWL_X, OWL_Y = 2.55, 2.05
local SIZE = { 1, 1.02, 0.98, 0.92, 0.84, 0.76 }

local LIGHT = {
  ready = { word = "READY?", sign = "flag_rounded", shape = "circle", color = "#C77BA8" },
  green = { word = "RUN!", sign = "directions_run_rounded", shape = "circle", color = "#98D8C8" },
  warn  = { word = "CAREFUL!", sign = "warning_rounded", shape = "diamond", color = "#FFD93D" },
  red   = { word = "STOP!", sign = "front_hand_rounded", shape = "hex", color = "#FF6B6B" },
}

local function lane_x(s, seat) return 0.5 + 12 / #s.players * (seat - 0.5) end

-- What a player sees: a fake green light is a green light, to the letter.
local function light_for(s, me)
  if s.phase == "ready" then return "ready" end
  if s.light == "red" and s.fake[me] and s.fake[me].at > 0 then return "green" end
  return s.light
end

-- Where a runner is right now: steps, height above the lane, turns.
local function pose(s, seat)
  local a = s.act[seat]
  if not a then return s.pos[seat], 0, 0, nil end
  local q = math.min(1, (s.t - a.at + 1) / (BUSY[a.kind] - 1))
  local p, up = a.was + (s.pos[seat] - a.was) * q, math.sin(q * math.pi)
  if a.kind == "rocket" then return p, up * 1.1, 0, "rocket" end
  if a.kind == "trip" then return p, 0, q < 1 and 0.25 or 0, "trip" end
  return p, up * (a.kind == "slip" and 0.7 or 1.3), a.kind == "slip" and -q or q * 2, a.kind
end

-- One runner, drawn from circles. `o`: mood ("run", "stop", "ko", "happy", "sad"), turn, lift, foot, z.
local function draw_runner(items, id, x, y, k, color, o)
  local c, n = math.cos(o.turn * 2 * math.pi), math.sin(o.turn * 2 * math.pi)
  y = y - o.lift
  local function put(name, px, py, w, h, col, shape, more)
    local p = more or {}
    p.id, p.x, p.y = id .. name, x + (px * c - py * n) * k, y + (px * n + py * c) * k
    p.w, p.h, p.color, p.shape = w * k, h * k, col, shape
    p.rotate, p.warp = (p.rotate or 0) + o.turn, o.warp
    p.z = o.z + (p.z or 0)
    items[#items + 1] = p
  end
  local mood = o.mood
  -- Feet: one in front, then the other. On red they stand.
  local step = mood == "run" and (o.foot and 0.26 or -0.26) or 0
  put("f", -0.46, 1.0 - math.max(0, step), 0.72, 0.46, C.ink, "circle", { z = -1 })
  put("g", 0.46, 1.0 - math.max(0, -step), 0.72, 0.46, C.ink, "circle", { z = -1 })
  put("b", 0, 0, 2, 2, color, "circle", { edge = C.ink, border = 0.045, bump = o.bump })
  local wide = mood == "stop" and 1.22 or 1
  for i = -1, 1, 2 do
    local e = i < 0 and "l" or "r"
    if mood == "ko" then
      put("e" .. e, i * 0.42, -0.2, 1.15, 1.15, C.ink, "none", { text = "X", z = 1 })
    else
      put("e" .. e, i * 0.42, -0.24, 0.66 * wide, 0.74 * wide, C.white, "circle", { z = 1, edge = C.ink, border = 0.05 })
      put("p" .. e, i * 0.42 + (o.look or 0) * 0.12, -0.24 + (mood == "sad" and 0.14 or -0.12), 0.3, 0.32, C.ink, "circle", { z = 2 })
    end
  end
  if mood == "happy" or mood == "run" then put("m", 0, 0.42, 0.62, 0.34, C.ink, "circle", { z = 1 })
  elseif mood == "ko" then put("m", 0, 0.48, 0.42, 0.42, C.ink, "circle", { z = 1 })
  else put("m", 0, 0.46, mood == "stop" and 0.8 or 0.4, 0.13, C.ink, "box", { z = 1, radius = 0.5 }) end
  -- Hands: swinging, stiff at the sides, or up in the air.
  local ly, ry = 0.25, 0.25
  if mood == "run" then ly, ry = 0.1 - step * 1.3, 0.1 + step * 1.3
  elseif mood == "happy" or mood == "ko" then ly, ry = -0.75, -0.75 end
  put("h", -1.08, ly, 0.52, 0.52, color, "circle", { z = 3, edge = C.ink, border = 0.09 })
  put("j", 1.08, ry, 0.52, 0.52, color, "circle", { z = 3, edge = C.ink, border = 0.09 })
end

-- The guard: an owl in a cap. It sees everything, when it looks.
local function draw_owl(s, items, look)
  local x, y, t = OWL_X, OWL_Y, s.t
  local sneeze = t - s.blow
  local big = 1
  if sneeze < 9 then
    look = "sneeze"
    big = sneeze < 4 and 1.04 + sneeze * 0.05 or 0.94
  end
  local tilt = look == "warn" and (t % 2 == 0 and 0.035 or -0.035) or look == "green" and math.sin(t * 0.5) * 0.012 or 0
  local c, n = math.cos(tilt * 2 * math.pi), math.sin(tilt * 2 * math.pi)
  local function put(name, px, py, w, h, col, shape, more)
    local p = more or {}
    p.id, p.x, p.y, p.w, p.h, p.color, p.shape = "owl" .. name, x + (px * c - py * n) * big, y + (px * n + py * c) * big, w * big, h * big, col, shape
    p.rotate, p.z = (p.rotate or 0) + tilt, 60 + (p.z or 0)
    p.enter, p.leave = "none", "none"
    items[#items + 1] = p
  end
  local wing = (look == "red" or look == "sneeze") and 0.3 or 0
  put("wl", -1.62 - wing * 0.4, 0.45 - wing, 0.9, 1.7, C.stone, "circle", { rotate = 0.04 + wing * 0.35, edge = C.ink, border = 0.07, z = -1 })
  put("wr", 1.62 + wing * 0.4, 0.45 - wing, 0.9, 1.7, C.stone, "circle", { rotate = -0.04 - wing * 0.35, edge = C.ink, border = 0.07, z = -1 })
  put("tl", -1.05, -1.0, 0.8, 0.9, C.stone, "triangle", { rotate = -0.06, edge = C.ink, border = 0.07, z = -1 })
  put("tr", 1.05, -1.0, 0.8, 0.9, C.stone, "triangle", { rotate = 0.06, edge = C.ink, border = 0.07, z = -1 })
  put("b", 0, 0.12, 3.2, 2.9, C.back, "circle", { edge = C.ink, border = 0.035 })
  -- The cap turns with the head: the shade is in front or behind.
  put("c", 0, -1.18, 1.9, 0.72, C.sky, "box", { radius = 0.4, edge = C.ink, border = 0.09, z = 6 })
  if look == "green" or look == "ready" then
    -- Its back: feathers and a tail, and it hums a song.
    for i = 0, 4 do
      put("q" .. i, (i % 3 - 1) * 0.72 + (i > 2 and 0.36 or 0), -0.1 + (i > 2 and 0.62 or 0), 0.5, 0.3, C.stone, "circle", { z = 1 })
    end
    put("n", 0, 1.3, 0.9, 0.6, C.stone, "triangle", { rotate = 0.5, edge = C.ink, border = 0.08, z = 2 })
    return
  end
  local side = look == "warn" and 0.42 or 0
  put("v", side, -0.86, 2.1, 0.32, C.ink, "box", { radius = 0.5, z = 7 })
  put("o", side * 0.6, 0.85, 1.5, 1.0, C.wood, "circle", { z = 1 })
  local shut = look == "sneeze" and sneeze < 4
  for i = -1, 1, 2 do
    local e = i < 0 and "l" or "r"
    local size = look == "warn" and (i < 0 and 0.75 or 1.05) or 1.35
    put("e" .. e, i * 0.68 + side, -0.08, size, shut and 0.2 or size, C.white, "circle", { edge = C.ink, border = shut and 0.3 or 0.07, z = 3 })
    if not shut then
      -- On red its eyes go from left to right, over everybody.
      local at = look == "red" and math.sin((t - s.since) * 0.55) * 0.28 or 0.18
      put("p" .. e, i * 0.68 + side + at, look == "red" and 0.06 or -0.04, 0.5, 0.56, C.ink, "circle", { z = 4 })
    end
  end
  if look == "sneeze" and not shut then
    put("k", 0, 0.72, 1.0, 0.95, C.ink, "circle", { z = 5, edge = C.yellow, border = 0.14 })
  else
    put("k", side, 0.55, 0.62, 0.55, C.yellow, "triangle", { rotate = 0.5, edge = C.ink, border = 0.1, z = 5 })
  end
end

local function name_of(s, ctx, i)
  return s.players[i] == ctx.me and "You" or ctx.names[s.players[i]] or "Player " .. i
end

-- What happened, as effects. `me` is the seat that looks.
local function effects(s, ctx, me)
  local list = {}
  local function at_of(seat)
    local p, up = pose(s, seat)
    return { x = lane_x(s, seat), y = FROM - (FROM - LINE) * p / s.len - up }
  end
  -- A word over a lane at the edge would be cut off.
  local function word(seat, dy)
    local at = at_of(seat)
    return { x = math.max(3, math.min(10, at.x)), y = at.y + (dy or -0.6) }
  end
  for i = #s.log, 1, -1 do
    local e, n = s.log[i], 0
    local function fx(t)
      n = n + 1
      t.id = e.id .. "." .. n
      list[#list + 1] = t
    end
    local mine, k = e.seat == me, e.kind
    if k == "light" then
      if e.to == "green" then fx({ fx = "shockwave", at = { x = 8.5, y = 2 }, color = C.mint, size = 4, sound = "go", buzz = "light" })
      elseif e.to == "warn" then
        fx({ sound = "tick", buzz = "tick" })
        fx({ sound = "tick", delay = 220 })
        fx({ sound = "tick", delay = 440 })
      else
        fx({ fx = "kick", angle = 0.25, power = 0.8, sound = "freeze", buzz = "heavy" })
        fx({ fx = "shockwave", at = { x = OWL_X, y = OWL_Y }, color = C.coral, size = 5 })
      end
    elseif k == "caught" then
      local at = at_of(e.seat)
      fx({ fx = "beam", at = { x = OWL_X, y = OWL_Y }, to = at, color = C.coral, size = 2, sound = "zap", buzz = mine and "heavy" or false })
      fx({ fx = "hit", at = at, color = C.yellow, size = 2.6, power = mine and 1.4 or 0.6, delay = 80, sound = "hit", buzz = false })
      fx({ fx = "text", at = word(e.seat, 1.4), text = "CAUGHT!", color = C.coral, size = mine and 1.5 or 1.05, delay = 120, ms = 900 })
      if mine and e.why ~= "tap" then
        fx({ fx = "text", at = { x = 6.5, y = 7.2 }, text = e.why == "fake" and "THE GREEN WAS A FAKE!" or "YOU WERE PUSHED!", color = C.violet, size = 0.95, delay = 650, ms = 1300 })
      end
    elseif k == "slip" then
      fx({ fx = "burst", at = at_of(e.seat), color = C.yellow, size = 2, sound = "whoosh", buzz = mine and "heavy" or false })
      fx({ fx = "text", at = word(e.seat, 1.2), text = "WHOOPS!", color = C.yellow, size = mine and 1.4 or 1 })
    elseif k == "push" then
      fx({ fx = "hit", at = at_of(e.to), color = SEAT[e.seat], size = 2.4, power = e.to == me and 1.2 or 0.5, sound = "hit", buzz = e.to == me and "heavy" or false })
      if s.light ~= "red" then fx({ fx = "text", at = word(e.to, 1.2), text = "OOF!", color = C.white, size = 1.2 }) end
    elseif k == "peel" then
      fx({ sound = "place", buzz = e.to == me and "medium" or false })
    elseif k == "faked" and mine then
      fx({ fx = "shockwave", at = at_of(e.to), color = C.violet, size = 2.5, sound = "pop" })
    elseif k == "dummy" then
      fx({ fx = "shockwave", at = at_of(e.seat), color = SEAT[e.seat], size = 2.6, sound = "place" })
    elseif k == "wake" then
      fx({ fx = "beam", at = at_of(e.seat), to = { x = OWL_X, y = OWL_Y }, color = SEAT[e.seat], sound = false })
      fx({ fx = "text", at = { x = 6.5, y = 5.4 }, text = "HEY, OWL!", color = SEAT[e.seat], size = 1.8, sound = "zap", buzz = "medium" })
    elseif k == "rocket" then
      fx({ fx = "fire", at = { sprite = "r" .. e.seat .. "b" }, size = 1.8, ms = 800, sound = "fire", buzz = mine and "medium" or false })
      fx({ fx = "smoke", at = at_of(e.seat), size = 2 })
    elseif k == "sneeze" then
      fx({ fx = "text", at = { x = 6.5, y = 5.6 }, text = "AAA...", color = C.white, size = 1.5, ms = 350 })
      fx({ fx = "text", at = { x = 6.5, y = 5.6 }, text = "CHOOO!", color = C.yellow, size = 2.6, delay = 480, ms = 1000, sound = "explode", buzz = "heavy" })
      fx({ fx = "shake", power = 1.3, delay = 480 })
      for d = 0, 4 do
        fx({ fx = "smoke", at = { x = 2 + d * 2.2, y = 4.4 + d % 2 }, size = 2.4, delay = 480 + d * 60 })
      end
    elseif k == "finish" then
      if e.seat > 0 then
        local at = { x = lane_x(s, e.seat), y = LINE }
        fx({ fx = "confetti", at = at, count = 80, sound = "coin", buzz = mine and "heavy" or "light" })
        fx({ fx = "shockwave", at = at, color = SEAT[e.seat], size = 4 })
        fx({ fx = "text", at = { x = 6.5, y = 6.4 }, text = mine and "YOU GOT IT!" or string.upper(string.sub(name_of(s, ctx, e.seat), 1, 12)) .. "!", color = C.yellow, size = 1.9, ms = 1300 })
      else
        fx({ fx = "text", at = { x = 6.5, y = 6.4 }, text = "NOBODY!", color = C.white, size = 2, ms = 1300, sound = "lose" })
      end
    elseif k == "leave" then
      fx({ fx = "smoke", at = { x = lane_x(s, e.seat), y = FROM - (FROM - LINE) * e.x / s.len }, size = 2.5, sound = "whoosh" })
    end
  end
  -- Another light for one player: it sounds and looks like the real one.
  local f = s.fake[me]
  if f and f.at > 0 and s.light == "red" then
    list[#list + 1] = { id = "g" .. f.at .. ".1", fx = "shockwave", at = { x = 8.5, y = 2 }, color = C.mint, size = 4, sound = "go", buzz = "light" }
  end
  if s.phase == "ready" and s.left <= 12 and s.left % 4 == 0 and s.left > 0 then
    list[#list + 1] = { id = "c" .. s.t, sound = "tick", buzz = "tick" }
  end
  return list
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s, ctx)
  local me = seat_of(s, ctx.me) or 1
  local light = light_for(s, me)
  local done = result or s.phase == "after" or s.phase == "over"
  local arming = not result and s.phase == "play" and ctx.arming or nil
  local items, taps, plates = {}, {}, {}
  local n, k = #s.players, SIZE[#s.players]
  local wide = 12 / n
  local function add(t) items[#items + 1] = t end

  -- Lanes, the start, the finish.
  for i = 1, n do
    add({ id = "lane" .. i, x = lane_x(s, i), y = (3.95 + BAND) / 2 - 0.06, w = wide - 0.08, h = BAND - 4.15, shape = "box", radius = 0.03, z = 1, enter = "none",
          color = i % 2 == 1 and C.cell or C.cell2, edge = i == me and SEAT[i] or nil, border = i == me and 0.022 or 0 })
  end
  add({ id = "line", x = 6.5, y = 3.98, w = 12, h = 0.6, shape = "box", radius = 0, color = C.white, z = 2, enter = "none" })
  for i = 0, 19 do
    add({ id = "sq" .. i, x = 0.8 + i * 0.6, y = 3.83 + i % 2 * 0.3, w = 0.6, h = 0.3, shape = "box", radius = 0, color = C.ink, z = 3, enter = "none" })
  end

  -- The owl and its sign: a shape, a word and a colour for each light.
  local L = LIGHT[light]
  local sign, word, color = L.sign, L.word, L.color
  if done then
    sign, color = "emoji_events_rounded", C.yellow
    word = s.winner == 0 and "NOBODY" or s.winner == me and "YOU!" or string.sub(name_of(s, ctx, s.winner), 1, 9)
  elseif s.phase == "ready" then
    word = s.left > 12 and "ROUND " .. s.round or tostring((s.left + 3) // 4)
  end
  draw_owl(s, items, done and "ready" or light)
  add({ id = "sign", x = 8.45, y = 2.0, w = 7.7, h = 2.75, shape = "box", radius = 0.14, color = color, edge = C.ink, border = 0.03, z = 40, enter = "none", bump = light .. s.round, ms = 60 })
  add({ id = "mark" .. sign, x = 6.05, y = 2.0, size = light == "red" and 2.4 or 2.2, shape = done and "circle" or L.shape, color = C.white, edge = C.ink, border = 0.05,
        icon = sign, ink = C.ink, z = 41, leave = "none", pulse = light == "warn" and not done })
  add({ id = "word" .. word, x = 9.75, y = 2.0, size = 4.7, text = word, ink = C.ink, z = 41, leave = "none" })

  for i = 1, n do
    local x = lane_x(s, i)
    local aim = arming and can_hit(s, arming, me, i)
    if aim then taps[#taps + 1] = { x = x, y = 7.2, w = wide, h = 6.6, onTap = { actionType = "move", data = { seat = i } } } end
    plates[i] = { seat = i, name = name_of(s, ctx, i), out = s.gone[i], icon = "emoji_events_rounded", value = tostring(s.cups[i]), aim = aim and true or nil,
                  onTap = aim and { actionType = "move", data = { seat = i } } or nil }
    if s.peel[i] then
      local y = FROM - (FROM - LINE) * s.peel[i] / s.len - 1.2 * k      -- ahead of their head
      for d = 0, 2 do
        add({ id = "peel" .. i .. d, x = x + (d - 1) * 0.3, y = y + (d == 1 and -0.12 or 0.08), w = 0.95, h = 0.36, shape = "box", radius = 0.5, rotate = (d - 1) * 0.12 + (d == 1 and 0.25 or 0),
              color = C.yellow, edge = C.ink, border = 0.12, z = 36 + d, from = { x = x, y = 2 }, style = "drop", ms = 300 })
      end
    end
    if not s.gone[i] then
      local p, up, turn, kind = pose(s, i)
      local y = FROM - (FROM - LINE) * math.min(p, s.len) / s.len
      local o = { turn = turn, lift = up, z = i == me and 30 or 14, warp = s.round, mood = "run", foot = s.pos[i] % 2 == 0, look = 0 }
      if kind == "rocket" then o.mood = "happy"
      elseif kind then o.mood = "ko"
      elseif done then
        o.mood = s.winner == i and "happy" or "sad"
        if s.winner == i then o.lift, o.z = s.t % 4 < 2 and 0.35 or 0, 72 end      -- in front of the owl
      elseif light == "red" and not s.dummy[i] then
        o.mood, o.look = "stop", x > 6.5 and -1 or 1
      elseif s.t - s.moved[i] < 3 and s.phase == "play" then
        o.turn = o.foot and 0.02 or -0.02
        o.lift = 0.08
      end
      if s.phase == "ready" then o.mood = "stop" end
      add({ id = "sh" .. i, x = x, y = y + 1.08 * k, w = 1.9 * k * (1 - up * 0.25), h = 0.45 * k, color = "#000000@35", z = 6, warp = s.round })
      if aim then add({ id = "ring" .. i, x = x, y = y, size = 2.9 * k, shape = "circle", color = C.dim, edge = C.coral, border = 0.09, z = 7, pulse = true }) end
      draw_runner(items, "r" .. i, x, y, k, SEAT[i], o)
      if kind == "rocket" then
        for d = -1, 1, 2 do add({ id = "jet" .. i .. d, x = x + d * 0.75 * k, y = y - up + 1.35 * k, w = 0.5 * k, h = (s.t % 2 == 0 and 1.0 or 0.7) * k, shape = "triangle", rotate = 0.5, color = C.fire, edge = C.yellow, border = 0.16, z = 13, enter = "none", leave = "none" }) end
      end
      if s.dummy[i] and not done then
        -- A flat copy on a stick. It smiles, whatever happens.
        local h = y - 0.12 * k
        add({ id = "st" .. i, x = x, y = h + 1.0 * k, w = 0.22 * k, h = 0.9 * k, shape = "box", color = C.wood, edge = C.ink, border = 0.12, z = 44 })
        add({ id = "cb" .. i, x = x, y = h, w = 2.05 * k, h = 2.0 * k, shape = "box", radius = 0.16, color = C.wood, edge = C.ink, border = 0.05, z = 45 })
        add({ id = "cc" .. i, x = x, y = h, size = 1.6 * k, shape = "circle", color = SEAT[i], edge = C.ink, border = 0.04, z = 46 })
        for d = -1, 1, 2 do add({ id = "ce" .. i .. d, x = x + d * 0.32 * k, y = h - 0.14 * k, w = 0.17 * k, h = 0.34 * k, shape = "circle", color = C.ink, z = 47 }) end
        add({ id = "cm" .. i, x = x, y = h + 0.36 * k, w = 0.6 * k, h = 0.13 * k, shape = "box", radius = 0.5, color = C.ink, z = 47 })
      end
      -- At their feet, on the dark lane: above them it would lie on the yellow sign.
      if done and s.winner == i then add({ id = "cup", x = x, y = y + 1.95 * k, size = 1.5, icon = "emoji_events_rounded", color = C.yellow, edge = C.ink, z = 78 }) end
      if i == me and not done and not kind then
        add({ id = "me", x = x, y = y - 1.62 * k, size = 0.62, shape = "triangle", rotate = 0.5, color = C.white, edge = C.ink, border = 0.12, z = 57, warp = s.round })
        if s.phase == "ready" then add({ id = "you", x = x, y = y - 2.35 * k, size = 1.9, text = "YOU", ink = C.white, z = 57 }) end
      end
      -- Only who made it knows that this one will see a fake.
      local mine = false
      for _, o in ipairs(s.fake[i] and s.fake[i].by or {}) do mine = mine or o == me end
      if mine then
        add({ id = "tag" .. i, x = x, y = y + 0.1, w = 1.9, h = 0.72, shape = "box", radius = 0.4, color = C.violet, edge = C.ink, border = 0.07, z = 58 })
        add({ id = "tagw" .. i, x = x, y = y + 0.1, size = 1.5, text = "FAKE", ink = C.ink, z = 59 })
      end
    end
  end
  -- The wind of a sneeze.
  local blow = s.t - s.blow
  if blow >= 3 and blow < 9 then
    for i = 1, 9 do
      add({ id = "wind" .. s.blow .. "." .. i, x = i * 1.3, y = 3.6 + (blow - 3) * 1.3 + i * 5 % 4 * 0.5, w = 0.14, h = 1.7, shape = "box", radius = 0.5, color = "#FFFFFF@70", z = 50, enter = "fade", leave = "fade" })
    end
  end

  -- One button. It says what the sign says; the whole track is the same button.
  local act = s.act[me]
  local sneak = s.dummy[me] == "red"
  local label, pic, fill, ink, edge = "TAP TO RUN!", "directions_run_rounded", C.mint, C.ink, C.ink
  if arming then label, pic, fill, ink, edge = "PICK ONE!", "touch_app_rounded", C.dim, C.white, C.coral
  elseif done then label, pic, fill, ink = s.last and "THE END" or "NEXT ROUND!", "flag_rounded", C.dim, C.white
  elseif s.phase == "ready" then label, pic, fill, ink = "GET READY", "directions_run_rounded", C.dim, C.white
  elseif act then label, pic, fill, ink = act.kind == "rocket" and "WHEEE!" or "GET UP...", "hourglass_top_rounded", C.dim, C.white
  elseif light == "red" and sneak then label = "SNEAK! TAP!"
  elseif light == "red" then label, pic, fill, ink, edge = "DO NOT TAP!", "front_hand_rounded", C.dim, C.white, C.coral
  elseif light == "warn" then label, pic, fill = "STOP SOON!", "warning_rounded", C.yellow end
  add({ id = "btn", x = 6.5, y = PAD, w = 11.7, h = 2.4, shape = "box", radius = 0.14, color = fill, edge = edge, border = edge == C.coral and 0.06 or 0.03, z = 50, ms = 60, enter = "none", bump = s.pos[me] })
  add({ id = "bi" .. pic, x = 2.0, y = PAD, size = 1.6, icon = pic, color = ink, z = 51, leave = "none", enter = "none" })
  add({ id = "bw" .. label, x = 7.35, y = PAD, size = 8.4, text = label, ink = ink, z = 51, leave = "none", enter = "none" })
  if s.phase == "play" and not arming and not result then
    taps[#taps + 1] = { x = 6.5, y = 7, w = 12, h = 13, onTap = { actionType = "move", data = { run = true, k = s.t } } }
  end

  local line, note, icon, lit
  local round = s.round == ROUNDS and "Last round: the winner takes it all" or "Round " .. s.round .. ". Win 2 rounds to win"
  if result then
    local best = result.winner and seat_of(s, result.winner)
    line, note, icon, lit = best == nil and "A DRAW!" or best == me and "YOU WIN!" or string.upper(name_of(s, ctx, best)) .. " WINS!", result.forfeit and "Everybody else left" or "The owl is not amused", "flag_rounded", best == me
  elseif arming then line, note, icon, lit = "PICK A RUNNER", "Tap a red one", "touch_app_rounded", true
  elseif done then line, note, icon = s.winner == me and "ROUND WON!" or "ROUND OVER", "Back to the start", "emoji_events_rounded"
  elseif s.phase == "ready" then line, note, icon = "FIRST OVER THE LINE", round, "flag_rounded"
  elseif act and act.kind ~= "rocket" then line, note, icon = act.kind == "caught" and "THE OWL SAW YOU!" or "OUCH!", act.kind == "caught" and "10 steps back" or "Up again in a moment", "warning_rounded"
  elseif light == "red" and sneak then line, note, icon, lit = "THE OWL SEES CARDBOARD", "Run! It has no idea", "portrait_rounded", true
  elseif light == "red" then line, note, icon = "STAND STILL!", "Tap now and you go 10 steps back", "front_hand_rounded"
  elseif light == "warn" then line, note, icon, lit = "IT IS TURNING ROUND!", "Stop tapping", "warning_rounded", true
  else line, note, icon, lit = "RUN!", "Tap, tap, tap: every tap is a step", "directions_run_rounded", true end
  if s.phase == "play" and not arming and s.clock > LIMIT - 67 then note = (LIMIT - s.clock + 6) * 3 // 20 .. " seconds: who is in front wins" end

  return { type = "column", children = {
    { type = "seats", items = plates, me = me },
    { type = "sprites", cols = COLS, rows = ROWS, flow = TICK, items = items, taps = taps, effects = effects(s, ctx, me),
      bands = { { y = (BAND + ROWS + 0.5) / 2, h = ROWS + 0.5 - BAND, color = C.page } }, label = "The race" },
    { type = "banner", text = line, hint = note, icon = icon, mine = lit == true },
  } }
end

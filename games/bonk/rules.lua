-- Bonk, a live whack-a-mole race for two players.
--
-- Moles pop out of twelve holes on one shared board. Whoever bonks a mole first
-- gets its points. A match is a minute, gets faster, and the last ten seconds
-- count double. A tie goes on until somebody bonks one last golden mole.
--
--   mole 1, golden mole 5, helmet: knocking it off 1, then the mole 2 (anyone's!)
--   kitten -2; a bomb the rival left for you -3 and you are dizzy for a second,
--   but every bomb you leave alone until it is gone gives you 1
--   five bonks in a row without a mistake: 2 extra
--
-- Races, and who gets the mole:
--   1. A tap names the mole it was aimed at (its id), never the hole. A tap that
--      comes second does nothing and says nothing (see `late`), and one that arrives after the mole
--      was replaced never hits the new one (it could be a kitten).
--   2. A mole on its way down can still be bonked for LATE ticks: a tap that was
--      right on the player's screen is right here too.
--   3. A helmet tap says it saw the helmet. If the rival knocked it off a moment
--      earlier, that tap does not count as the second hit.
--   4. Ice and dizziness never eat a tap made before they could be seen.

manifest = {
  tick = 200,
  rewards = { payback = 12, meter_cheat = 34, meter_hit = 12 },
  cheats = {
    bombs = { cost = 35, cooldown = 12, target = "none", icon = "crisis_alert_rounded",
              description = "Their next 3 moles are bombs. You can still bonk them" },
    freeze = { cost = 30, cooldown = 12, target = "none", icon = "ac_unit_rounded",
               description = "Ice over half of their holes. Two taps break one" },
    shrink = { cost = 20, cooldown = 12, target = "none", icon = "close_fullscreen_rounded",
             description = "Their moles shrink for 4 seconds" },
    rob = { cost = 20, cooldown = 12, target = "none", icon = "back_hand_rounded",
            description = "Your next 5 bonks also steal a point each" },
    hammer_storm = { super = true, target = "none", icon = "thunderstorm_rounded",
              description = "Hammers rain from the sky and bonk the moles for you" },
  },
}

local HOLES, COLS = 12, 3
local START, LENGTH, HURRY = 10, 300, 50        -- ticks: get ready, a minute, the last ten seconds
local OVERTIME = 100                            -- ticks a tie may go on
local LATE = 2                                  -- ticks a tap may be behind the board
local PEEK, UP, DOWN, HIT = 1, 2, 3, 4          -- what a mole is doing
local HIT_TICKS, DIZZY = 5, 6
local BOMBS, ROBS, ROB, ICE_TICKS, TINY_TICKS, STORM_TICKS = 3, 5, 1, 20, 20, 12
local COMBO, COMBO_IDLE = 5, 15

local function seat_of(players, uid)
  for i = 1, #players do
    if players[i] == uid then return i end
  end
  return nil
end

-- The smaller of two numbers.
local function least(a, b) return a < b and a or b end

-- What just happened, for the screen to play once. The last eight are kept:
-- several things can happen between two frames.
local function event(s, e)
  s.n = s.n + 1
  e.id = s.n
  table.insert(s.log, 1, e)
  s.log[9] = nil
end

-- Lists with one place per seat are always { seat 1, seat 2 }.
function init(players)
  local s = {
    players = players, t = 0, n = 0, log = {}, moles = {}, wait = START, made = 0, last = 0,
    score = { 0, 0 }, streak = { 0, 0 }, hit_at = { 0, 0 }, hurt = { 0, 0 },
    dizzy = { 0, 0 },              -- ticks this seat cannot bonk
    bombs = { 0, 0 },              -- how many of the next moles are bombs for this seat
    tiny = { 0, 0 },               -- ticks this seat sees small moles
    ice_t = { 0, 0 }, ice_at = { -9, -9 }, ice = { {}, {} },   -- taps left to break the ice on each hole
    rob = { 0, 0 },                -- bonks of this seat that also steal
    storm = { 0, 0 },              -- ticks hammers work for this seat
  }
  for h = 1, HOLES do s.ice[1][h], s.ice[2][h] = 0, 0 end
  return s
end

local function running(s) return s.t - START end          -- ticks since the first mole could come
local function left(s) return LENGTH - running(s) end
local function double(s) return left(s) <= HURRY and 2 or 1 end

-- Never below zero. Returns what really changed.
local function add(s, seat, pts)
  local was = s.score[seat]
  s.score[seat] = math.max(0, was + pts)
  if pts < 0 then s.hurt[seat] = s.n + 1 end      -- their chip shakes
  return s.score[seat] - was
end

local function hide(m) m.st, m.k = DOWN, LATE end

-- `seat` bonks mole `m`; `how` is "tap" or "storm".
local function bonk(s, m, seat, how)
  local x2 = double(s)
  if m.kind == "kitten" then
    m.st, m.k, m.by = HIT, HIT_TICKS, seat
    s.streak[seat] = 0
    event(s, { e = "kitten", hole = m.hole, seat = seat, pts = add(s, seat, -2) })
    return
  end
  if m.bomb == seat then
    m.st, m.k, m.by = HIT, 1, seat
    s.dizzy[seat], s.streak[seat] = DIZZY, 0
    event(s, { e = "boom", hole = m.hole, seat = seat, pts = add(s, seat, -3) })
    return
  end
  local pts = m.kind == "gold" and 5 or 1
  if m.kind == "helmet" then
    if m.hp == 2 then
      m.hp, m.by, m.off = 1, seat, s.t
      -- Never gone before both have had a fair go at it.
      if m.st == DOWN then m.st, m.k = UP, 3 else m.k = math.max(m.k, 4) end
    else
      m.st, pts = HIT, 2
    end
  else
    m.st = HIT
  end
  if m.st == HIT then m.k, m.by = HIT_TICKS, seat end
  s.streak[seat], s.hit_at[seat] = s.streak[seat] + 1, s.t
  local combo = s.streak[seat] % COMBO == 0
  pts = pts * x2
  add(s, seat, pts + (combo and 2 or 0))
  event(s, { e = m.st == HIT and "bonk" or "clang", hole = m.hole, seat = seat, pts = pts, gold = m.kind == "gold",
             how = how, combo = combo and s.streak[seat] or 0 })
  if s.rob[seat] > 0 and m.st == HIT then
    s.rob[seat] = s.rob[seat] - 1
    local got = -add(s, 3 - seat, -ROB)
    s.score[seat] = s.score[seat] + got
    event(s, { e = "robbed", seat = seat, pts = got })
  end
end

-- A tap that lost a race is taken and changes nothing. Refusing it would show
-- a red message whenever the board moved on in the instant between the last
-- picture and the finger.
local function late(s) return s end

function move(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if s.dizzy[seat] > 0 then return late(s) end
  local ice = s.ice[seat]
  local hole = a.ice
  local m
  if a.id ~= nil then
    for i = 1, #s.moles do
      if s.moles[i].id == a.id then m = s.moles[i] end
    end
    if not m and not (type(a.id) == "number" and a.id >= 1 and a.id <= s.made) then return nil, "tap a mole" end
    if not m or m.st == HIT then return late(s) end
    hole = m.hole
  end
  if type(hole) ~= "number" or ice[hole] == nil then return nil, "tap a mole" end
  if ice[hole] > 0 and (m == nil or s.t - s.ice_at[seat] > LATE) then
    ice[hole] = ice[hole] - 1
    event(s, { e = "crack", hole = hole, seat = seat, broke = ice[hole] == 0 })
    return s
  end
  if m == nil then return late(s) end
  if m.kind == "helmet" and a.hp == 2 and m.hp == 1 and m.by ~= seat and s.t - m.off <= LATE then
    return late(s)
  end
  bonk(s, m, seat, "tap")
  return s
end

-- ── the clock ───────────────────────────────────────────────────────────────

local function spawn(s, stay)
  local free, used = {}, {}
  local kittens = 0
  for _, m in ipairs(s.moles) do
    used[m.hole] = true
    if m.kind == "kitten" then kittens = kittens + 1 end
  end
  for h = 1, HOLES do
    if not used[h] and h ~= s.last then free[#free + 1] = h end
  end
  if #free == 0 then return end
  s.made = s.made + 1
  local kind, r = "mole", math.random(100)
  if left(s) <= 0 then kind = "gold"
  elseif s.made <= 3 then kind = "mole"            -- the first ones teach the game
  elseif r <= 15 and kittens < 2 then kind = "kitten"
  elseif r <= 25 then kind = "gold"
  elseif r <= 41 then kind = "helmet" end
  local m = { id = s.made, hole = free[math.random(#free)], kind = kind, st = PEEK, k = 1, stay = stay, age = 0,
              hp = kind == "helmet" and 2 or 1, by = 0, off = -9, bomb = 0 }
  if kind ~= "kitten" then
    -- Both can have bombs waiting: they take turns, so no mole is one for both.
    local first = s.made % 2 + 1
    for _, seat in ipairs({ first, 3 - first }) do
      if m.bomb == 0 and s.bombs[seat] > 0 then
        s.bombs[seat], m.bomb = s.bombs[seat] - 1, seat
      end
    end
  end
  s.last = m.hole
  s.moles[#s.moles + 1] = m
end

local function storming(s) return s.storm[1] > 0 or s.storm[2] > 0 end

function tick(s, ctx)
  s.t = s.t + 1
  for seat = 1, 2 do
    s.dizzy[seat] = math.max(0, s.dizzy[seat] - 1)
    s.tiny[seat] = math.max(0, s.tiny[seat] - 1)
    if s.streak[seat] > 0 and s.t - s.hit_at[seat] > COMBO_IDLE then s.streak[seat] = 0 end
    if s.ice_t[seat] > 0 then
      s.ice_t[seat] = s.ice_t[seat] - 1
      if s.ice_t[seat] == 0 then
        for h = 1, HOLES do s.ice[seat][h] = 0 end
      end
    end
  end

  local keep = {}
  for _, m in ipairs(s.moles) do
    m.k, m.age = m.k - 1, m.age + 1
    if m.k <= 0 then
      if m.st == PEEK then m.st, m.k = UP, m.stay
      elseif m.st == UP then
        hide(m)
        if m.bomb ~= 0 then
          add(s, m.bomb, 1)
          event(s, { e = "dodged", hole = m.hole, seat = m.bomb, pts = 1 })
        end
      else m.st = 0 end
    end
    if m.st ~= 0 then keep[#keep + 1] = m end
  end
  s.moles = keep

  -- The storm bonks the mole that has been up longest; a fast rival is faster.
  for seat = 1, 2 do
    if s.storm[seat] > 0 then
      s.storm[seat] = s.storm[seat] - 1
      if s.storm[seat] % 2 == 0 then
        for _, m in ipairs(s.moles) do
          if (m.st == UP or m.st == DOWN) and m.age >= 3 and m.kind ~= "kitten" and m.bomb ~= seat then
            bonk(s, m, seat, "storm")
            break
          end
        end
      end
    end
  end

  local go, rest = running(s), left(s)
  if rest == HURRY then event(s, { e = "hurry" }) end
  if rest <= 0 then
    if rest == 0 then
      if s.score[1] == s.score[2] then event(s, { e = "overtime" }) end
      for _, m in ipairs(s.moles) do
        if m.st < DOWN then hide(m) end
      end
      s.wait = 7
    end
    s.wait = s.wait - 1
    if s.wait <= 0 and #s.moles == 0 then
      spawn(s, 12)
      s.wait = 4
    end
    return s
  end

  -- Faster and faster: 1.8 s up at first, 1.2 s at the end; 3 at a time, then 7.
  s.wait = s.wait - (storming(s) and 2 or 1)
  local out = 0
  for _, m in ipairs(s.moles) do
    if m.st < DOWN and m.kind ~= "kitten" then out = out + 1 end      -- kittens never take a mole's turn
  end
  local rush = rest <= HURRY
  local most = (rush and 7 or 3 + go // 90) + (storming(s) and 2 or 0)
  if s.wait <= 0 and out < most then
    spawn(s, rush and 6 or 9 - go // 100)
    s.wait = rush and 1 + math.random(0, 1) or math.max(2, 3 - go // 100) + math.random(0, 1)
  end
  return s
end

function outcome(s)
  if left(s) > 0 then return nil end
  local a, b = s.score[1], s.score[2]
  if a ~= b then
    return { winner = s.players[a > b and 1 or 2], score = math.max(a, b),
             message = math.max(a, b) .. " to " .. least(a, b) }
  end
  if left(s) <= -OVERTIME then return { draw = true, message = "Nobody bonked the last mole" } end
  return nil
end

-- ── cheats ──────────────────────────────────────────────────────────────────

local function them(s, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil end
  return 3 - seat, seat
end

local function cheated(s, seat, name) event(s, { e = "cheat", seat = seat, name = name }) end

function cheat_bombs(s, a, ctx)
  local you, seat = them(s, ctx)
  if not you then return nil, "not a player" end
  if s.bombs[you] >= BOMBS then return nil, "their bombs are still waiting" end
  s.bombs[you] = s.bombs[you] + BOMBS
  cheated(s, seat, "bombs")
  return s
end

function cheat_freeze(s, a, ctx)
  local you, seat = them(s, ctx)
  if not you then return nil, "not a player" end
  -- Half of the holes: always two of the four in a column.
  local ice = s.ice[you]
  for c = 1, COLS do
    local rows = { 0, 1, 2, 3 }
    for k = 1, 4 do
      local r = table.remove(rows, math.random(#rows))
      ice[r * COLS + c] = k <= 2 and 2 or 0
    end
  end
  s.ice_t[you], s.ice_at[you] = ICE_TICKS, s.t
  cheated(s, seat, "freeze")
  return s
end

function cheat_shrink(s, a, ctx)
  local you, seat = them(s, ctx)
  if not you then return nil, "not a player" end
  s.tiny[you] = TINY_TICKS
  cheated(s, seat, "shrink")
  return s
end

function cheat_rob(s, a, ctx)
  local you, seat = them(s, ctx)
  if not you then return nil, "not a player" end
  if s.rob[seat] >= ROBS then return nil, "your pockets are still open" end
  s.rob[seat] = s.rob[seat] + ROBS
  cheated(s, seat, "rob")
  return s
end

function cheat_hammer_storm(s, a, ctx)
  local you, seat = them(s, ctx)
  if not you then return nil, "not a player" end
  s.storm[seat] = STORM_TICKS
  -- The thunder wakes everybody up: plenty to hit, for a fast rival too.
  for _ = 1, 4 do spawn(s, 9) end
  cheated(s, seat, "storm")
  return s
end

-- ── look ────────────────────────────────────────────────────────────────────

local C = { mint = "#98D8C8", dark = "#121212", coral = "#FF6B6B",
            sky = "#4FC3F7", yellow = "#FFD93D", pink = "#FF80CC", white = "#FFFFFF" }
local SEAT = { "#00F5FF", "#FF0099" }
local GROUND = "#5E1C48"                 -- the table itself
local STONE = "#A34A80"

-- The board is 12 x 14 small units; a hole is 4 wide and 3.3 high.
local W, H = 12, 14
local function hole_xy(h) return (h - 1) % COLS * 4 + 2.5, (h - 1) // COLS * 3.3 + 3.1 end

-- What never changes: per row the dark holes, then (in front of the moles) the
-- earth they come out of. Built once.
local STILL = {}
for r = 0, 3 do
  local _, y = hole_xy(r * COLS + 1)
  STILL[#STILL + 1] = { id = "g" .. r, x = W / 2 + 0.5, y = y + 2, w = W + 2, h = 2.6, z = r * 10 + 7, shape = "box",
                        radius = 0, color = GROUND, enter = "none" }
  for c = 1, COLS do
    local h = r * COLS + c
    local x = hole_xy(h)
    STILL[#STILL + 1] = { id = "o" .. h, x = x, y = y, w = 3.5, h = 1.5, z = r * 10, shape = "circle", color = "#121212",
                          edge = STONE, border = 0.08, enter = "none" }
    STILL[#STILL + 1] = { id = "f" .. h, x = x, y = y + 0.62, w = 3.7, h = 1.15, z = r * 10 + 8, shape = "circle",
                          color = STONE, edge = "#121212", border = 0.05, enter = "none" }
  end
end

-- A mole as a picture: every part is { name, x, y, w, h, colour, shape, more }
-- around the middle of its body, which is 2.5 wide and 2.4 high.
local FUR = { mole = "#FFA07A", gold = "#FFD93D", helmet = "#FFA07A", kitten = "#FFFFFF" }
local SNOUT = { mole = "#FFD0BC", gold = "#FFEC9E", helmet = "#FFD0BC", kitten = "#FFB5B5" }
local BIG = 1.16                         -- moles fill their holes

local function parts_of(m, look, blink, x2)
  local list = {}
  local function put(name, x, y, w, h, color, shape, more)
    local p = more or {}
    p.id, p.x, p.y, p.w, p.h, p.color, p.shape = name, x, y, w, h, color, shape
    list[#list + 1] = p
    return p
  end
  if look == "bomb" then
    put("b", 0, 0.05, 2.45, 2.45, C.dark, "circle", { edge = C.coral, border = 0.08 })
    put("t", 0.35, -1.2, 0.26, 0.6, "#FFD0BC", "box", { rotate = 0.08 })
    put("s", 0.55, -1.5, 0.95, 0.95, C.yellow, "star", { spin = 0.8, pulse = true })
    put("l", -0.5, -0.1, 0.62, 0.34, C.coral, "box", { rotate = 0.07, radius = 0.4 })
    put("r", 0.5, -0.1, 0.62, 0.34, C.coral, "box", { rotate = -0.07, radius = 0.4 })
    put("n", 0, 0.55, 0.9, 0.16, C.coral, "box", { radius = 0.4 })
    return list
  end
  local flat = m.st == HIT
  local kind, fur = m.kind, FUR[m.kind]
  if flat then
    -- Squashed, cross-eyed, and seeing stars.
    put("b", 0, 0.62, 3.0, 1.4, fur, "box", { radius = 0.5, edge = C.dark, border = 0.08 })
    put("m", 0, 0.75, 1.3, 0.6, SNOUT[kind], "circle")
    put("l", -0.72, 0.5, 0.72, 0.72, C.dark, "none", { text = "X" })
    put("r", 0.72, 0.5, 0.72, 0.72, C.dark, "none", { text = "X" })
    put("n", 0, 0.62, 0.44, 0.3, C.coral, "circle")
    return list
  end
  local tall = m.st == UP and m.k == m.stay     -- shoots out, then settles
  put("b", 0, tall and -0.1 or 0, tall and 2.25 or 2.5, tall and 2.65 or 2.4, fur, "box",
    { radius = 0.48, edge = C.dark, border = 0.05 })
  put("m", 0, 0.42, 1.45, 0.95, SNOUT[kind], "circle")
  local eye = blink and 0.08 or 0.42
  put("l", -0.55, -0.25, 0.36, eye, C.dark, "circle")
  put("r", 0.55, -0.25, 0.36, eye, C.dark, "circle")
  put("n", 0, 0.15, 0.56, 0.4, kind == "kitten" and C.pink or C.coral, "circle")
  if kind == "kitten" then
    put("e", -0.82, -1.25, 0.95, 0.95, C.pink, "triangle", { rotate = -0.05 })
    put("a", 0.82, -1.25, 0.95, 0.95, C.pink, "triangle", { rotate = 0.05 })
    put("w", -1.05, 0.4, 0.8, 0.07, C.pink, "box", { rotate = 0.03 })
    put("v", 1.05, 0.4, 0.8, 0.07, C.pink, "box", { rotate = -0.03 })
  else
    put("t", 0, 0.72, 0.5, 0.38, C.white, "box", { radius = 0.15 })
    if kind == "gold" then
      put("s", 0, -1.2, 1.2, 1.2, C.white, "star", { pulse = true, edge = C.dark, border = 0.06 })
    elseif kind == "helmet" and m.hp == 2 then
      put("e", 0, -0.88, 2.5, 1.15, C.sky, "box", { radius = 0.5, edge = C.dark, border = 0.09, leave = "fall" })
      put("a", 0, -0.48, 2.9, 0.38, "#A7E1FB", "box", { radius = 0.5, edge = C.dark, border = 0.2, leave = "fall" })
      put("w", 0, -1.02, 0.5, 0.5, C.yellow, "star", { leave = "fall" })
    end
  end
  return list
end

-- Drops the hammer of `seat` on hole h. It is on its way for 90 ms.
local function hammer(items, id, h, seat, big)
  local x, y = hole_xy(h)
  local k = big and 1.3 or 1
  local far = { x = 2.2 * k, y = -3.4 * k }
  for i, p in ipairs({ { 1.15, -1.45, 0.42, 2.1, "#FFD0BC" }, { 0, -0.75, 2.3, 1.25, SEAT[seat] } }) do
    items[#items + 1] = { id = "h" .. id .. i, x = x + p[1] * k, y = y + p[2] * k, w = p[3] * k, h = p[4] * k, z = 60 + i,
      color = p[5], shape = i == 2 and "tile" or "box", rotate = i == 1 and 0.12 or -0.06, ms = 90, style = "glide",
      from = { x = x + p[1] * k + far.x, y = y + p[2] * k + far.y }, leave = "fade", edge = C.dark, border = 0.05 }
  end
end

local function draw_mole(s, m, seat, items, taps, playing)
  local x, y = hole_xy(m.hole)
  local z = (m.hole - 1) // COLS * 10
  local mine_bomb, their_bomb = m.bomb == seat, m.bomb == 3 - seat
  if mine_bomb and m.st == HIT and m.by == seat then return end     -- blown up
  local look = mine_bomb and m.st ~= HIT and "bomb" or m.kind
  local k = s.tiny[seat] > 0 and 0.6 or BIG
  local iced = s.ice[seat][m.hole] > 0

  -- How far out it is: just peeping, up, or gone below.
  local up = -0.72
  if m.st == PEEK then up = 0 elseif m.st == DOWN then up = 2.6
  elseif m.st == HIT then up = m.k <= 1 and 2.4 or -0.95 end
  if k < 1 then up = up + (up < 1 and 0.55 or 0) end
  local sway = m.st == UP and ((m.age + m.id) % 4 < 2 and 0.09 or -0.09) or 0
  -- Alive it flows: quick up and down, slow from side to side. Hit, it falls
  -- flat the moment the hammer lands.
  local squash = m.st == HIT and m.k > 1
  local ms = m.st == UP and m.k < m.stay and 200 or 130
  local blink = (m.age + m.id) % 7 == 0

  for i, p in ipairs(parts_of(m, look, blink)) do
    p.id = m.id .. p.id
    p.w, p.h = p.w * k, p.h * k
    p.x, p.y = x + p.x * k + sway, y + p.y * k + up
    p.from = { x = p.x, y = p.y + 2.4 }
    p.z = z + 1 + i * 0.1
    if squash then p.style, p.ms, p.delay = "drop", 70, 60 else p.style, p.ms = "flow", ms end
    items[#items + 1] = p
  end
  if m.st == HIT then
    if m.k > 1 then
      for i = 1, 3 do
        -- Dizzy stars go round above it.
        local a = (m.k + i * 4 / 3) * 1.6
        items[#items + 1] = { id = m.id .. "z" .. i, x = x + math.cos(a) * 1.25, y = y - 1.25 + math.sin(a) * 0.35, z = z + 9,
          size = 0.8, shape = "star", color = C.yellow, style = "flow", ms = 200, enter = "pop", delay = 90 }
      end
      if m.k == HIT_TICKS and m.by > 0 then hammer(items, m.id, m.hole, m.by, s.storm[m.by] > 0) end
    end
    return
  end
  if m.kind == "helmet" and m.hp == 1 and s.t - m.off < 1 then hammer(items, m.id .. "k", m.hole, m.by) end
  if their_bomb then
    -- Only the one who left it sees what it is for the other.
    items[#items + 1] = { id = m.id .. "q", x = x + 1.25, y = y + up - 1, z = z + 5, size = 1.4, shape = "circle",
      color = C.dark, icon = "local_fire_department_rounded", ink = C.coral, edge = SEAT[seat], border = 0.08,
      style = "flow", ms = ms, from = { x = x + 1.25, y = y + up + 1 } }
  end
  -- Tappable from the first peep until it is out of sight.
  if playing and not iced and s.dizzy[seat] == 0 and (m.st ~= DOWN or m.k == LATE) then
    local w, h = 3.9, 3.3
    if k < 1 then w, h = 2.2, 2.3 end
    taps[#taps + 1] = { x = x, y = y - 0.55 + (k < 1 and 0.35 or 0), w = w, h = h,
      onTap = { actionType = "move", data = { id = m.id, hp = m.hp } } }
  end
end

local function draw_ice(s, seat, items, taps, playing)
  for h = 1, HOLES do
    local x, y = hole_xy(h)
    local z = (h - 1) // COLS * 10 + 9
    local n = s.ice[seat][h]
    if n > 0 then
      items[#items + 1] = { id = "i" .. h, x = x, y = y - 0.4, w = 3.6, h = 3.1, z = z, shape = "box", radius = 0.16,
        color = n == 2 and "#4FC3F7@75" or "#4FC3F7@50", edge = "#A7E1FB", border = 0.08, leave = "burst",
        icon = "ac_unit_rounded", ink = C.white, bump = n }
      if n == 1 then
        for i, c in ipairs({ { -0.5, -0.9, 1.7, 0.1 }, { 0.45, -0.1, 1.9, -0.17 }, { -0.4, 0.5, 1.3, 0.2 } }) do
          items[#items + 1] = { id = "c" .. h .. i, x = x + c[1], y = y + c[2], w = c[3], h = 0.13, rotate = c[4], z = z + 0.5,
            shape = "box", color = C.white, leave = "fade" }
        end
      end
      if playing and s.dizzy[seat] == 0 then
        taps[#taps + 1] = { x = x, y = y - 0.4, w = 3.9, h = 3.3, onTap = { actionType = "move", data = { ice = h } } }
      end
    elseif s.ice[3 - seat][h] > 0 then
      -- Frozen for the rival: a flake on the earth.
      items[#items + 1] = { id = "j" .. h, x = x, y = y + 0.62, z = z, size = 1.3, icon = "ac_unit_rounded", shape = "circle",
        color = C.sky, ink = C.dark, edge = C.dark, border = 0.07 }
    end
  end
end

-- What the last events look, sound and feel like to `me`.
local function effects(s, me)
  local list = {}
  for i = #s.log, 1, -1 do
    local e, n = s.log[i], 0
    local function fx(t)
      n = n + 1
      t.id = e.id .. "." .. n
      list[#list + 1] = t
    end
    local mine, color = e.seat == me, SEAT[e.seat]
    local at, above, words          -- words are wide: they keep off the sides of the board
    if e.hole then
      local x, y = hole_xy(e.hole)
      -- Both can score on the same hole: seat 1's points a little left, seat 2's right.
      at, above = { x = x, y = y - 0.5 }, { x = x + (e.seat == 1 and -0.6 or 0.6), y = math.max(1.2, y - 2.1) }
      words = { x = math.max(3.6, least(9.4, x)), y = above.y }
    end
    if e.e == "bonk" or e.e == "clang" then
      local clang = e.e == "clang"
      if mine then
        fx({ fx = "hit", at = at, delay = 70, color = clang and "#A7E1FB" or color, size = e.gold and 3 or 2.2,
             power = e.gold and 1 or 0.45, sound = clang and "place" or "hit", buzz = "medium" })
      else
        fx({ fx = "burst", at = at, delay = 70, color = color, size = 1.6, sound = "pop", buzz = false })
      end
      fx({ fx = "text", at = above, delay = 80, text = "+" .. e.pts, color = color,
           size = (e.gold and 2 or clang and 1.2 or 1.5) * (mine and 1 or 0.8) })
      if e.gold then
        fx({ fx = "coins", at = at, to = { anchor = "seat" .. e.seat }, count = 6, delay = 120, sound = mine and "coin" or false })
      end
      if e.combo > 0 and mine then
        fx({ fx = "text", at = { anchor = "seat" .. e.seat }, delay = 200, text = "COMBO +2", color = C.yellow, size = 1.1 })
        fx({ fx = "confetti", at = at, delay = 200, count = 24 })
      end
    elseif e.e == "kitten" then
      fx({ fx = "text", at = words, delay = 80, text = mine and "MEOW! " .. (e.pts < 0 and e.pts or "") or "MEOW!", color = C.pink, size = mine and 1.5 or 1,
           sound = "steal", buzz = mine and "heavy" or false })
      fx({ fx = "burst", at = at, delay = 70, color = C.pink, size = 2, sound = false, buzz = false })
      if mine then fx({ fx = "shake", power = 0.5 }) end
    elseif e.e == "boom" then
      fx({ fx = "explode", at = at, size = mine and 3.4 or 2.6, power = mine and 1 or 0.3, buzz = mine and "heavy" or false })
      fx({ fx = "text", at = words, delay = 90, text = mine and "BOOM! " .. (e.pts < 0 and e.pts or "") or "HA HA!", color = C.yellow, size = mine and 1.7 or 1.4 })
      if mine then fx({ fx = "flash", color = "#FFBC94", power = 0.4 }) end
    elseif e.e == "dodged" then
      if mine then
        fx({ fx = "smoke", at = at, size = 2 })
        fx({ fx = "text", at = words, text = "DODGED +1", color = C.mint, size = 1.3, sound = "coin" })
      end
    elseif e.e == "robbed" then
      fx({ fx = "coins", at = { anchor = "seat" .. (3 - e.seat) }, to = { anchor = "seat" .. e.seat }, count = 2 + e.pts * 2,
           delay = 150, sound = "steal", buzz = mine and "light" or "medium" })
    elseif e.e == "crack" and mine then
      fx({ fx = "sparks", at = at, color = "#A7E1FB", size = 2, count = e.broke and 16 or 8, sound = e.broke and "slash" or "place",
           buzz = "light" })
      if e.broke then fx({ fx = "ice", at = at, size = 1.6, ms = 120, sound = false }) end
    elseif e.e == "hurry" then
      fx({ fx = "text", at = "center", text = "DOUBLE POINTS!", color = C.yellow, size = 2, ms = 1400, sound = "go", buzz = "heavy" })
      fx({ fx = "shockwave", at = "center", color = C.yellow, size = 6 })
    elseif e.e == "overtime" then
      fx({ fx = "text", at = "center", text = "TIE! LAST MOLE WINS", color = C.yellow, size = 1.5, ms = 1700, sound = "go", buzz = "heavy" })
    elseif e.e == "cheat" then
      local you = 3 - e.seat
      if e.name == "freeze" then
        local k = 0
        for h = 1, HOLES do
          if s.ice[you][h] > 0 and you == me and k < 6 then
            local x, y = hole_xy(h)
            fx({ fx = "ice", at = { x = x, y = y - 0.4 }, size = 1.8, ms = 300, delay = k * 45, sound = k == 0 and "freeze" or false,
                 buzz = k == 0 and "medium" or false })
            k = k + 1
          end
        end
        if mine then fx({ sound = "freeze" }) end
      elseif e.name == "bombs" then
        fx({ fx = "fire", at = { anchor = "seat" .. you }, size = 1.6, ms = 700, sound = "fire" })
      elseif e.name == "shrink" then
        fx({ fx = "shockwave", at = "center", color = C.sky, size = mine and 3 or 7, sound = "whoosh" })
      elseif e.name == "rob" then
        fx({ fx = "slash", at = { anchor = "seat" .. you }, color = color, size = 2.5, sound = "slash" })
      elseif e.name == "storm" then
        fx({ fx = "flash", color = color, power = 0.5 })
        for c = 1, 3 do
          fx({ fx = "lightning", at = { x = c * 4 - 1.5, y = -1 }, to = { x = c * 4 - 1.5, y = 13 }, color = color, size = 2,
               delay = c * 110, ms = 450, sound = c == 1 and "explode" or "zap", buzz = c == 1 and "heavy" or false })
        end
        fx({ fx = "shake", power = 0.8 })
      end
    end
  end
  -- The last three seconds tick.
  local rest = left(s)
  if rest > 0 and rest <= 25 and rest % 5 == 0 then list[#list + 1] = { id = "t" .. rest, sound = "tick", buzz = "tick" } end
  return list
end

-- ── widgets around the board ────────────────────────────────────────────────

local function box(child, color, radius, border, padding)
  return { type = "container", padding = padding, decoration = { color = color, borderRadius = radius, border = border }, child = child }
end

-- What is going on with each player, on their own chip.
local function trouble(s, seat)
  if s.dizzy[seat] > 0 then return "DIZZY" end
  if s.storm[seat] > 0 then return "STORM" end
  if s.ice_t[seat] > 0 then return "FROZEN" end
  if s.tiny[seat] > 0 then return "TINY" end
  if s.bombs[seat] > 0 then return "BOMBS " .. s.bombs[seat] end
  if s.rob[seat] > 0 then return "ROBS " .. s.rob[seat] end
  if s.streak[seat] >= 3 then return s.streak[seat] .. " in a row" end
  return nil
end

local function players_bar(s, ctx, me, result)
  local function plate(seat)
    return { seat = seat, name = trouble(s, seat) or (seat == me and "You" or (ctx.names[s.players[seat]] or "Opponent")), value = tostring(s.score[seat]) }
  end
  local rest = left(s)
  local secs = math.max(0, (least(rest, LENGTH) + 4) // 5)
  local hot = rest <= HURRY
  return { type = "motion", from = { rotate = 0 }, rotate = 0.01, curve = "shake", ms = 420, replay = s.hurt[1] + s.hurt[2],
    child = { type = "seats", me = me, items = { plate(1), plate(2) },
              clock = { text = rest > 0 and tostring(secs) or (result and "0" or "TIE"), hot = hot } } }
end

local function hint(s, me, result)
  local you = 3 - me
  if result then return "Game over" end
  if s.dizzy[me] > 0 then return "BOOM! You are seeing stars" end
  if s.storm[me] > 0 then return "HAMMER STORM! It bonks for you" end
  if s.storm[you] > 0 then return "HAMMER STORM! Bonk before it does" end
  local bombs = s.bombs[me]
  for _, m in ipairs(s.moles) do
    if m.bomb == me and m.st ~= HIT then bombs = bombs + 1 end
  end
  if bombs > 0 then return "BOMBS! Hands off the black ones" end
  if s.ice_t[me] > 0 then return "FROZEN! Tap ice twice to break it" end
  if s.tiny[me] > 0 then return "TINY MOLES! Aim well" end
  if s.rob[you] > 0 then return "PICKPOCKET! Their bonks rob you" end
  if s.rob[me] > 0 then return "Every bonk steals from them" end
  if left(s) <= 0 then return "NEXT GOLDEN MOLE WINS" end
  if left(s) <= HURRY then return "DOUBLE POINTS!" end
  if s.t < START then return "Get ready..." end
  return "Bonk moles first. Never the kitten!"
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s.players, ctx.me) or 1
  local items, taps = {}, {}
  for i = 1, #STILL do items[i] = STILL[i] end
  for _, m in ipairs(s.moles) do draw_mole(s, m, me, items, taps, not result) end
  if s.ice_t[1] > 0 or s.ice_t[2] > 0 then draw_ice(s, me, items, taps, not result) end
  local hot = left(s) <= HURRY and not result
  local edge
  if s.storm[1] > 0 then edge = SEAT[1] elseif s.storm[2] > 0 then edge = SEAT[2]
  elseif s.dizzy[me] > 0 then edge = C.coral elseif s.ice_t[me] > 0 then edge = C.sky elseif hot then edge = C.yellow end
  local board = box({ type = "sprites", cols = W, rows = H, clip = true, each = { ms = 180, enter = "none", leave = "none" },
    items = items, taps = taps, effects = effects(s, me), label = "Mole field" },
    GROUND, 14, edge and { color = edge, width = 4 } or nil, 8)
  local line = hint(s, me, result)
  return { type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch", children = {
    players_bar(s, ctx, me, result),
    board,
    { type = "banner", icon = "bolt_rounded", mine = true, text = "LIVE: BOTH PLAY AT ONCE", hint = line, hidden = result and true or false },
  } }
end

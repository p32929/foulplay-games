-- Musical Chairs, a live game on the clock for 2 to 6 players.
--
-- Everybody walks round the chairs, one chair too few. The music stops: tap a free chair,
-- first come, first served. When all are taken, whoever stands has two seconds to cheat
-- their way onto one. Still standing? A heart less. No hearts left = out, but the
-- cheats of who is out still work. The last one with a heart wins.
--
-- Fair for a slow connection, in ticks of 0.15 s:
--   data.k    every tap says which tick was on the screen. A tap on a picture of the round
--             before does nothing, and one made during the music does not count after it.
--   GRACE 3   in the first 0.45 s of the music no tap is punished.
--   Races for a chair go by the server's order.
--
-- Everybody who can be decided about, decided:
--   Two tap one chair              the first one has it; the other just taps another.
--   A chair with a jacket on       only its owner can sit there, for 2 seconds after the stop.
--   Nobody takes the last chairs   3 seconds after the last one sat down it is over.
--   All would be out at once       it does not count. Three times in a row, and nobody even
--                                  sat down (or 12 times, thanks to ghosts): a draw.
--   Swaps and yanks for ever       10 seconds after the stop it is over, whatever happens.
--   Somebody leaves                they are out, and at the next round a chair goes too.
--
-- When the music stops (`left`) is on every phone, but never in a view. The same for a fake
-- stop and a cushion: only who did it sees a mark, and who is fooled cannot tell.

local TICK = 150
manifest = {
  tick = TICK,
  rewards = { payback = 20, move_coins = 8, meter_cheat = 9, meter_hit = 4 },
  cheats = {
    swap    = { cost = 30, cooldown = 9, target = "player", icon = "swap_horiz_rounded",
                description = "They sit, you stand? Change places" },
    yank    = { cost = 20, cooldown = 9, target = "chair", icon = "chair_alt_rounded",
                description = "Pull a chair away from under somebody. It is free again" },
    jacket  = { cost = 30, cooldown = 9, target = "chair", icon = "checkroom_rounded",
                description = "Your jacket on a chair: at the next stop only you can sit there" },
    cushion = { secret = true, cost = 15, cooldown = 9, target = "chair", icon = "air_rounded",
                description = "Hide a whoopee cushion. PRRRT! Whoever sits on it jumps up again" },
    fake    = { secret = true, cost = 20, cooldown = 9, target = "player", icon = "theater_comedy_rounded",
                description = "One player sees STOP while the music still plays" },
    glue    = { cost = 15, cooldown = 9, target = "player", icon = "do_not_step_rounded",
                description = "Glue somebody's shoes: they need 3 taps to get to a chair" },
    tower   = { super = true, target = "none", icon = "stairs_rounded",
                description = "All chairs fly to you. Nobody else can sit this time" },
  },
}

local HEARTS = { 0, 8, 6, 5, 4, 3 }    -- by how many play, so every match takes 2 to 3 minutes
local READY = 24
local MUSIC, MUSICS = 22, 28           -- the music plays 22 to 50 ticks: 3.3 to 7.5 seconds
local GRACE, EARLY = 3, 10             -- not punished yet; how long you wait for a tap too early
local FIRST, NEXT, END = 34, 20, 67    -- it is over: nobody sat down at all, no more sat down, in any case
local CHANCE = 14                      -- all chairs taken: time to cheat
local COAT = 14                        -- a jacket slides off this long after the stop
local DOWN = 6                         -- on the floor
local STICKY = 2                       -- taps that glue costs
local TOWER = 16
local AFTER = 14                       -- between two rounds
local FAKE = 10                        -- how long a fake stop lasts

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

local function is_in(s, seat) return s.players[seat] ~= nil and not s.out[seat] end

local function alive(s)
  local list = {}
  for i = 1, #s.players do
    if not s.out[i] then list[#list + 1] = i end
  end
  return list
end

-- The chair a player sits on, or nil.
local function chair_of(s, seat)
  for c = 1, #s.who do
    if s.who[c] == seat then return c end
  end
  return nil
end

-- What just happened, for the screen to play once. The last eight, newest first.
local function event(s, kind, seat, e)
  e = e or {}
  s.n = s.n + 1
  e.id, e.kind, e.seat = s.n, kind, seat
  table.insert(s.log, 1, e)
  s.log[9] = nil
end

-- ── a round ─────────────────────────────────────────────────────────────────

local function start_music(s)
  s.round, s.phase, s.since, s.chance, s.tower, s.hurt = s.round + 1, "walk", s.t, 0, 0, {}
  s.left = MUSIC + math.random(0, MUSICS)
  s.ring = alive(s)
  s.who, s.coat, s.cushions, s.sat = {}, {}, {}, false
  for c = 1, #s.ring - 1 do s.who[c], s.coat[c] = 0, 0 end
  for i = 1, #s.players do s.wait[i], s.fell[i] = 0, 0 end
end

local function stop_music(s)
  s.phase, s.since, s.left, s.chance = "stop", s.t, FIRST, 0
  for i = 1, #s.players do
    if s.fake[i] and s.fake[i].at > 0 then s.fake[i] = false end
  end
  event(s, "stop", 0)
end

-- Whoever stands loses a heart.
local function judge(s)
  local hit, dead, sits = {}, {}, {}
  for _, i in ipairs(alive(s)) do
    if chair_of(s, i) == nil then hit[#hit + 1] = i else sits[#sits + 1] = i end
  end
  local all_out = #sits == 0
  for _, i in ipairs(hit) do all_out = all_out and s.hearts[i] == 1 end
  if not all_out then
    s.dull = 0
    for _, i in ipairs(hit) do
      s.hearts[i] = s.hearts[i] - 1
      if s.hearts[i] == 0 then
        s.out[i] = true
        dead[#dead + 1] = i
      end
    end
    if #dead > 0 then s.ko[#s.ko + 1] = dead end
  else
    s.dull = s.dull + (s.sat and 0.25 or 1)
  end
  s.phase, s.since, s.left, s.hurt, s.chance = "after", s.t, AFTER, hit, 0
  event(s, "judge", hit[1] or 0, { hit = hit, dead = dead, spared = all_out })
end

-- After somebody sat down, or a chair changed hands.
local function seated(s)
  s.sat = true
  local free = false
  for c = 1, #s.who do free = free or s.who[c] == 0 end
  s.left, s.chance = NEXT, free and 0 or CHANCE
end

-- ── the rules ───────────────────────────────────────────────────────────────

function init(players)
  local s = { players = players, t = 0, n = 0, log = {}, round = 0, phase = "ready", left = READY, since = 0, chance = 0, walked = 0, tower = 0, dull = 0,
              hearts = {}, out = {}, ko = {}, hurt = {}, ring = {}, who = {}, coat = {}, cushions = {}, wait = {}, fell = {}, glue = {}, fake = {} }
  for i = 1, #players do
    s.hearts[i], s.out[i], s.wait[i], s.fell[i], s.glue[i], s.fake[i], s.ring[i] = HEARTS[#players], false, 0, 0, 0, false, i
    if i > 1 then s.who[i - 1], s.coat[i - 1] = 0, 0 end
  end
  return s
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if not whole(a.k, 0, s.t) or not whole(a.chair, 1, 5) then return nil, "tap a chair" end
  -- A tap that means nothing now is fine, and changes nothing.
  if s.out[seat] or s.wait[seat] > s.t or a.k < s.since then return s end
  if s.phase == "walk" then
    if s.t - s.since < GRACE then return s end
    local fooled = s.fake[seat] and s.fake[seat].at > 0
    if fooled then s.fake[seat] = false end
    s.wait[seat] = s.t + EARLY
    event(s, "early", seat, { fake = fooled })
    return s
  end
  local c = a.chair
  if s.phase ~= "stop" or s.tower > 0 or s.who[c] ~= 0 or chair_of(s, seat) then return s end
  if s.coat[c] ~= 0 and s.coat[c] ~= seat then
    s.wait[seat] = s.t + 2
    event(s, "taken", seat, { chair = c })
    return s
  end
  if s.glue[seat] > 0 then
    s.glue[seat] = s.glue[seat] - 1
    event(s, "tug", seat, { free = s.glue[seat] == 0 })
    return s
  end
  for k, q in ipairs(s.cushions) do
    if q.chair == c and q.by ~= seat then
      table.remove(s.cushions, k)
      s.wait[seat], s.fell[seat] = s.t + DOWN, c
      event(s, "prrrt", seat, { chair = c })
      return s
    end
  end
  s.who[c] = seat
  event(s, "sit", seat, { chair = c })
  seated(s)
  return s
end

function tick(s, ctx)
  if s.phase == "over" then return nil end
  s.t, s.left = s.t + 1, s.left - 1
  if s.phase == "ready" then
    if s.left <= 0 then start_music(s) end
    return s
  end
  if s.phase == "after" then
    local over = #alive(s) < 2 or s.dull >= 3
    if over and s.left <= 0 then s.phase = "over"
    elseif over and s.left == AFTER - 8 then event(s, "won", alive(s)[1] or 0, { draw = #alive(s) ~= 1 })
    elseif s.left <= 0 then start_music(s) end
    return s
  end
  if s.phase == "walk" then
    s.walked = s.walked + 1
    if #alive(s) < 2 then return s end
    for i = 1, #s.players do
      local f = s.fake[i]
      if f and f.at == 0 and not s.out[i] then
        if s.t - s.since > 7 and s.wait[i] <= s.t then
          f.wait = f.wait - 1
          if f.wait <= 0 then
            f.at, f.turn = s.t, s.walked
            s.left = math.max(s.left, FAKE + 4)
          end
        end
      elseif f and f.at > 0 and s.t - f.at >= FAKE then
        s.fake[i] = false
      end
    end
    if s.left <= 0 then stop_music(s) end
    return s
  end
  -- The music has stopped.
  if s.t - s.since == COAT then
    for c = 1, #s.coat do s.coat[c] = 0 end
  end
  if s.chance > 0 then s.chance = s.chance - 1 end
  local full = s.tower == 0 and #s.who > 0
  for c = 1, #s.who do full = full and s.who[c] ~= 0 end
  if s.left <= 0 or s.t - s.since >= END or full and s.chance == 0 then judge(s) end
  return s
end

function leave(s, uid, ctx)
  local seat = seat_of(s, uid)
  if seat == nil or s.out[seat] then return s end
  s.out[seat], s.hearts[seat], s.fake[seat], s.glue[seat] = true, 0, false, 0
  local c = chair_of(s, seat)
  if c then
    s.who[c], s.chance = 0, 0
    s.left = math.max(s.left, NEXT)
  end
  for k = 1, #s.coat do
    if s.coat[k] == seat then s.coat[k] = 0 end
  end
  event(s, "leave", seat)
  return s
end

-- Places: the last one in, then who went out last. Who left is not named: last.
function outcome(s, ctx)
  if s.phase ~= "over" then return nil end
  local left, ranking = alive(s), {}
  local function place(seats)
    local p = {}
    for i, seat in ipairs(seats) do p[i] = s.players[seat] end
    if #p > 0 then ranking[#ranking + 1] = #p > 1 and p or p[1] end
  end
  place(left)
  for k = #s.ko, 1, -1 do place(s.ko[k]) end
  if #left ~= 1 then return { draw = true, ranking = #ranking > 0 and ranking or nil, message = "Nobody wanted to sit down" } end
  return { winner = ranking[1], ranking = ranking, message = "The last one with a heart wins" }
end

-- ── cheats ──────────────────────────────────────────────────────────────────

-- The seat of who cheats, or nil and why not. Ghosts may.
local function cheater(s, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if s.phase ~= "walk" and s.phase ~= "stop" or #alive(s) < 2 then return nil, "wait for the music" end
  if s.tower > 0 then return nil, "all chairs are gone" end
  return seat
end

local function can_hit(s, name, by, seat)
  if not is_in(s, seat) or seat == by or s.tower > 0 or s.phase ~= "walk" and s.phase ~= "stop" then return false end
  if name == "glue" then return s.glue[seat] == 0 end
  if name == "swap" then return s.phase == "stop" and chair_of(s, seat) ~= nil and is_in(s, by) and chair_of(s, by) == nil end
  return name == "fake"
end

local function can_use(s, name, by, c)
  if s.who[c] == nil or s.tower > 0 or s.phase ~= "walk" and s.phase ~= "stop" then return false end
  if name == "yank" then return s.who[c] ~= 0 and s.who[c] ~= by end
  if name == "jacket" then
    for k = 1, #s.coat do
      if s.coat[k] == by then return false end        -- one jacket each
    end
    return s.who[c] == 0 and s.coat[c] == 0 and is_in(s, by) and (s.phase == "walk" or s.t - s.since < COAT)
  end
  return name == "cushion" and s.who[c] == 0
end

local function victim(s, a, ctx, name, why)
  local seat, no = cheater(s, ctx)
  if seat == nil then return nil, no end
  if not whole(a.seat, 1, #s.players) or not can_hit(s, name, seat, a.seat) then return nil, why end
  return seat, a.seat
end

local function on_chair(s, a, ctx, name, why)
  local seat, no = cheater(s, ctx)
  if seat == nil then return nil, no end
  if not whole(a.chair, 1, #s.who) or not can_use(s, name, seat, a.chair) then return nil, why end
  return seat, a.chair
end

function cheat_swap(s, a, ctx)
  local seat, to = victim(s, a, ctx, "swap", "you must stand, and they must sit")
  if seat == nil then return nil, to end
  local c = chair_of(s, to)
  s.who[c], s.wait[seat], s.fell[seat] = seat, 0, 0
  event(s, "swap", seat, { to = to, chair = c })
  seated(s)
  return s, { hit = { s.players[to] } }
end

function cheat_yank(s, a, ctx)
  local seat, c = on_chair(s, a, ctx, "yank", "somebody must sit on it")
  if seat == nil then return nil, c end
  local to = s.who[c]
  s.who[c], s.wait[to], s.fell[to] = 0, s.t + DOWN, c
  event(s, "yank", seat, { to = to, chair = c })
  seated(s)
  return s, { hit = { s.players[to] } }
end

function cheat_jacket(s, a, ctx)
  local seat, c = on_chair(s, a, ctx, "jacket", "one jacket, and only on a free chair")
  if seat == nil then return nil, c end
  s.coat[c] = seat
  event(s, "jacket", seat, { chair = c })
  return s
end

function cheat_cushion(s, a, ctx)
  local seat, c = on_chair(s, a, ctx, "cushion", "pick a free chair")
  if seat == nil then return nil, c end
  if #s.cushions >= 12 then table.remove(s.cushions, 1) end   -- the oldest one makes room
  s.cushions[#s.cushions + 1] = { chair = c, by = seat }
  event(s, "hide", seat, { chair = c })
  return s, { hit = {} }
end

function cheat_fake(s, a, ctx)
  local seat, to = victim(s, a, ctx, "fake", "pick somebody who still plays")
  if seat == nil then return nil, to end
  -- Two fakes on one player: the newer one counts. Nobody is told: who made the older one still sees a tag.
  local old = s.fake[to]
  if not (old and old.at > 0) then
    local by = { seat }
    for _, o in ipairs(old and old.by or {}) do if o ~= seat then by[#by + 1] = o end end
    s.fake[to] = { by = by, at = 0, turn = 0, wait = math.random(1, 9) }
  end
  if s.phase == "walk" then s.left = math.max(s.left, FAKE + 13) end
  event(s, "faked", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_glue(s, a, ctx)
  local seat, to = victim(s, a, ctx, "glue", "they are stuck already")
  if seat == nil then return nil, to end
  s.glue[to] = STICKY
  event(s, "glue", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_tower(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if s.phase == "walk" then stop_music(s) end
  local hit = {}
  for _, i in ipairs(alive(s)) do
    if i ~= seat then
      hit[#hit + 1] = s.players[i]
      if chair_of(s, i) then s.wait[i], s.fell[i] = s.t + DOWN, chair_of(s, i) end
    end
  end
  for c = 1, #s.who do s.who[c], s.coat[c] = seat, 0 end
  s.sat, s.tower, s.left, s.chance, s.cushions, s.wait[seat], s.fell[seat] = true, seat, TOWER, 0, {}, 0, 0
  event(s, "tower", seat)
  return s, { hit = hit }
end

-- ═══ the screen ═════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { ink = "#121212", cell = "#33102A", cell2 = "#3B1430", dim = "#4A1A3C", back = "#C77BA8", stone = "#A34A80", none = "#00000000",
            mint = "#98D8C8", coral = "#FF6B6B", sky = "#4FC3F7", yellow = "#FFD93D", white = "#FFFFFF", violet = "#B388FF",
            lime = "#A6E22E", wood = "#FFD0BC", wood2 = "#996049" }
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E", "#FFA07A", "#B388FF" }
local COLS, ROWS = 12, 13
local CX, CY, RX, RY = 6.5, 7.95, 4.7, 3.75    -- the way round the chairs
local SIZE = 0.8
local NOTES = { { 1.0, 3.6, "#FFD93D" }, { 3.0, 4.3, "#98D8C8" }, { 10.1, 4.2, "#4FC3F7" }, { 12.0, 3.7, "#FF6B6B" }, { 0.9, 11.0, "#4FC3F7" }, { 12.1, 11.1, "#FFD93D" } }
local GHOSTS = { { 0.95, 12.1 }, { 12.05, 12.1 }, { 0.95, 4.2 }, { 12.05, 4.2 }, { 6.5, 12.3 } }
local BEAT = { [0] = "place", [2] = "tick", [4] = "pop", [6] = "tick", [7] = "tick" }

local function chair_at(s, c)
  if s.tower > 0 then return CX, CY + 1.6 - (c - 1) * 0.85 end
  local m = #s.who
  if m == 1 then return CX, CY end
  if m == 2 then return CX + (c == 1 and -1.45 or 1.45), CY end
  local a = 2 * math.pi * ((c - 1) / m - 0.25)
  return CX + 2.15 * math.cos(a), CY + 0.35 + 1.85 * math.sin(a)
end
local function chair_size(s) return s.tower == 0 and #s.who == 1 and 1.25 or 1 end

local function ring_at(s, seat, turn)
  local k = 1
  for i, other in ipairs(s.ring) do
    if other == seat then k = i end
  end
  local a = 2 * math.pi * ((k - 1) / math.max(1, #s.ring) + 0.25 + turn * 0.0135)
  return CX + RX * math.cos(a), CY + RY * math.sin(a)
end

-- One player, drawn from circles. `o`: mood ("walk", "stop", "sit", "ko", "happy", "sad", "ghost"), turn, foot, look, z, style, ms.
local function draw_player(items, id, x, y, k, color, o)
  local turn = o.turn or 0
  local c, n = math.cos(turn * 2 * math.pi), math.sin(turn * 2 * math.pi)
  local function put(name, px, py, w, h, col, shape, more)
    local p = more or {}
    p.id, p.x, p.y = id .. name, x + (px * c - py * n) * k, y + (px * n + py * c) * k
    p.w, p.h, p.color, p.shape = w * k, h * k, col, shape
    p.rotate, p.style, p.ms = (p.rotate or 0) + turn, o.style, o.ms
    p.z = o.z + (p.z or 0)
    items[#items + 1] = p
  end
  local mood, edge = o.mood, C.ink
  if mood == "ghost" then color, edge = C.back, color end
  local step = mood == "walk" and (o.foot and 0.28 or -0.28) or 0
  if mood == "sit" then
    put("f", -0.5, 0.98, 0.62, 0.5, C.ink, "circle", { z = 5 })
    put("g", 0.5, 0.98, 0.62, 0.5, C.ink, "circle", { z = 5 })
  elseif mood ~= "ghost" then
    put("f", -0.46, 1.0 - math.max(0, step), 0.72, 0.46, o.glued and C.lime or C.ink, "circle", { z = -1 })
    put("g", 0.46, 1.0 - math.max(0, -step), 0.72, 0.46, o.glued and C.lime or C.ink, "circle", { z = -1 })
  end
  put("b", 0, 0, 2, 2, color, "circle", { edge = edge, border = mood == "ghost" and 0.08 or 0.045, bump = o.bump })
  local wide = mood == "stop" and 1.22 or 1
  for i = -1, 1, 2 do
    local e = i < 0 and "l" or "r"
    if mood == "ko" then
      put("e" .. e, i * 0.42, -0.2, 1.15, 1.15, C.ink, "none", { text = "X", z = 1 })
    else
      put("e" .. e, i * 0.42, -0.24, 0.66 * wide, 0.74 * wide, C.white, "circle", { z = 1, edge = C.ink, border = 0.05 })
      put("p" .. e, i * 0.42 + (o.look or 0) * 0.13, -0.24 + (mood == "sad" and 0.16 or 0.02), 0.3, 0.32, C.ink, "circle", { z = 2 })
    end
  end
  if mood == "happy" or mood == "sit" or mood == "walk" then put("m", 0, 0.42, mood == "walk" and 0.4 or 0.66, 0.34, C.ink, "circle", { z = 1 })
  elseif mood == "ko" or mood == "ghost" then put("m", 0, 0.48, 0.42, 0.42, C.ink, "circle", { z = 1 })
  else put("m", 0, 0.46, mood == "stop" and 0.8 or 0.4, 0.13, C.ink, "box", { z = 1, radius = 0.5 }) end
  if mood == "ghost" then return end
  local ly, ry = 0.25, 0.25
  if mood == "walk" then ly, ry = 0.1 - step * 1.3, 0.1 + step * 1.3
  elseif mood == "happy" or mood == "ko" then ly, ry = -0.75, -0.75 end
  put("h", -1.05, ly, 0.52, 0.52, color, "circle", { z = 3, edge = C.ink, border = 0.09 })
  put("j", 1.05, ry, 0.52, 0.52, color, "circle", { z = 3, edge = C.ink, border = 0.09 })
end

local function name_of(s, ctx, i)
  return s.players[i] == ctx.me and "You" or ctx.names[s.players[i]] or "Player " .. i
end

local function shout(s, ctx, i) return string.upper(string.sub(name_of(s, ctx, i), 1, 12)) end

-- What happened, as effects. `ph` is what this player sees, `me` their seat.
local function effects(s, ctx, me, ph, place)
  local list = {}
  local function stopped(id)
    list[#list + 1] = { id = id .. ".1", fx = "kick", angle = 0.25, power = 1.2, sound = "freeze", buzz = "heavy" }
    list[#list + 1] = { id = id .. ".2", fx = "shockwave", at = { x = CX, y = CY }, color = C.coral, size = 7 }
  end
  local function word(x, y) return { x = math.max(3, math.min(10, x)), y = y } end
  for i = #s.log, 1, -1 do
    local e, n = s.log[i], 0
    local function fx(t)
      n = n + 1
      t.id = e.id .. "." .. n
      list[#list + 1] = t
    end
    local mine, k = e.seat == me, e.kind
    local x, y = CX, CY
    if e.chair and s.who[e.chair] then x, y = chair_at(s, e.chair) end
    local px, py = CX, CY
    if e.seat > 0 then px, py = place(e.seat) end
    if k == "stop" then stopped(e.id)
    elseif k == "sit" then
      fx({ fx = "burst", at = { x = x, y = y }, color = SEAT[e.seat], size = 1.8, sound = "place", buzz = mine and "heavy" or false })
      if mine then fx({ fx = "text", at = word(x, y - 0.8), text = "MINE!", color = C.mint, size = 1.5 }) end
    elseif k == "early" and mine then
      fx({ fx = "shake", power = 0.5, sound = "lose", buzz = "heavy" })
      fx({ fx = "text", at = { x = CX, y = CY }, text = e.fake and "THE STOP WAS A FAKE!" or "TOO EARLY!", color = e.fake and C.violet or C.coral, size = e.fake and 0.95 or 1.6, ms = 1100 })
    elseif k == "early" then
      fx({ fx = "text", at = word(px, py - 0.6), text = "OOPS!", color = C.white, size = 1 })
    elseif k == "taken" and mine then
      fx({ fx = "text", at = word(x, y - 0.6), text = "RESERVED!", color = C.coral, size = 1.2, sound = "hit", buzz = "medium" })
    elseif k == "tug" and mine then
      fx({ fx = "burst", at = { x = px, y = py + 0.7 }, color = C.lime, size = e.free and 2.4 or 1.4, sound = "pop", buzz = "light" })
      fx({ fx = "text", at = word(px, py - 0.6), text = e.free and "FREE!" or "TAP AGAIN!", color = C.lime, size = 1.2 })
    elseif k == "prrrt" then
      fx({ fx = "smoke", at = { x = x, y = y + 0.4 }, color = C.lime, size = 3.4, count = 16, sound = "explode", buzz = mine and "heavy" or "light" })
      fx({ fx = "text", at = word(x, y - 0.6), text = "PRRRT!", color = C.lime, size = 2, ms = 900 })
    elseif k == "hide" and mine then
      fx({ fx = "shockwave", at = { x = x, y = y }, color = C.violet, size = 2.4, sound = "pop" })
    elseif k == "faked" and mine then
      local u, v = place(e.to)
      fx({ fx = "shockwave", at = { x = u, y = v }, color = C.violet, size = 2.4, sound = "pop" })
    elseif k == "jacket" then
      fx({ fx = "shockwave", at = { x = x, y = y }, color = SEAT[e.seat], size = 2.6, sound = "whoosh" })
    elseif k == "glue" then
      local u, v = place(e.to)
      fx({ fx = "burst", at = { x = u, y = v + 0.6 }, color = C.lime, size = 2.4, count = 26, sound = "place", buzz = e.to == me and "heavy" or false })
    elseif k == "yank" then
      fx({ fx = "hit", at = { x = x, y = y }, color = SEAT[e.seat], size = 3, power = 1, sound = "hit", buzz = e.to == me and "heavy" or false })
      fx({ fx = "text", at = word(x, y - 0.8), text = "YOINK!", color = C.yellow, size = 1.9, ms = 800 })
    elseif k == "swap" then
      fx({ fx = "lightning", at = { x = x, y = y }, to = { sprite = "u" .. e.to .. "b" }, color = SEAT[e.seat], size = 1.4, sound = "steal", buzz = e.to == me and "heavy" or false })
      fx({ fx = "text", at = word(x, y - 0.8), text = "SWAP!", color = SEAT[e.seat], size = 1.8, ms = 800 })
    elseif k == "tower" then
      fx({ fx = "shake", power = 1.4, sound = "whoosh", buzz = "heavy" })
      fx({ fx = "text", at = { x = CX, y = 10.9 }, text = "ALL MINE!", color = SEAT[e.seat], size = 2.1, ms = 1300, delay = 250 })
      fx({ fx = "confetti", at = { x = CX, y = 5 }, count = 50, delay = 250 })
      fx({ sound = "explode", delay = 420 })
    elseif k == "judge" then
      for j, seat in ipairs(e.hit) do
        local u, v = place(seat)
        fx({ fx = "hit", at = { x = u, y = v }, color = C.coral, size = 2.4, power = seat == me and 1.4 or 0.4, sound = j == 1 and "hit" or false, buzz = seat == me and "heavy" or false })
        if not e.spared then fx({ fx = "text", at = word(u, v - 0.7), text = "-1", color = C.coral, size = 1.6, ms = 900 }) end
      end
      if e.spared then
        fx({ fx = "text", at = { x = CX, y = CY }, text = "ALL OUT? DOES NOT COUNT", color = C.white, size = 0.9, ms = 1300 })
      elseif #e.dead > 0 then
        local text = #e.dead > 1 and #e.dead .. " ARE OUT!" or e.dead[1] == me and "YOU ARE OUT!" or shout(s, ctx, e.dead[1]) .. " IS OUT!"
        fx({ fx = "text", at = { x = CX, y = CY }, text = text, color = C.coral, size = 1.4, ms = 1000, delay = 350, sound = "steal" })
      end
    elseif k == "won" and not e.draw then
      fx({ fx = "confetti", at = { x = px, y = py - 0.6 }, count = 90, sound = "go" })
      fx({ fx = "shockwave", at = { x = px, y = py }, color = C.yellow, size = 5 })
    elseif k == "leave" then
      fx({ fx = "smoke", at = { x = px, y = py }, size = 2.5, sound = "whoosh" })
    end
  end
  local f = s.fake[me]
  if ph == "stop" and s.phase == "walk" and f then stopped("f" .. f.at) end
  if ph == "walk" and BEAT[s.t % 8] then
    list[#list + 1] = { id = "m" .. s.t, sound = BEAT[s.t % 8], buzz = false }
  elseif s.phase == "stop" and s.chance > 0 and s.chance % 4 == 0 then
    list[#list + 1] = { id = "m" .. s.t, sound = "tick", buzz = "tick" }
  end
  return list
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s, ctx)
  local me = seat_of(s, ctx.me) or 1
  local items, taps, plates = {}, {}, {}
  local function add(t) items[#items + 1] = t end
  -- What this player sees. A fake stop is a stop, to the letter.
  local ph, since, turn = s.phase, s.since, s.walked
  if ph == "walk" and s.fake[me] and s.fake[me].at > 0 then ph, since, turn = "stop", s.fake[me].at, s.fake[me].turn end
  local live = not result and (ph == "walk" or ph == "stop")
  local arming = live and ctx.arming or nil
  local ghost, sits = s.out[me], chair_of(s, me) ~= nil
  local full = ph == "stop" and s.chance > 0
  local won = (s.phase == "after" and s.t - s.since >= 8 or s.phase == "over") and #alive(s) == 1 and alive(s)[1] or nil

  -- The floor.
  add({ id = "rug", x = CX, y = CY + 0.35, w = 11.4, h = 9.4, shape = "circle", color = C.cell2, z = 1, enter = "none" })
  add({ id = "rug2", x = CX, y = CY + 0.35, w = 7.6, h = 6.2, shape = "circle", color = C.cell, z = 2, enter = "none" })

  -- Notes dance while there is music, and fall down when it stops.
  for i, q in ipairs(NOTES) do
    local up = ph == "walk" or ph == "ready"
    add({ id = "note" .. i, x = q[1] + (up and math.sin(s.t * 0.4 + i) * 0.25 or 0), y = up and q[2] + math.cos(s.t * 0.55 + i * 2) * 0.35 or 12.6, size = 1.35, icon = "music_note_rounded",
          color = up and q[3] or C.stone, rotate = up and math.sin(s.t * 0.5 + i) * 0.04 or 0.2 + i * 0.06, z = 4, enter = "none",
          style = up and "flow" or "drop", ms = not up and 520 or nil })
  end

  -- The sign: a shape, a word and a colour.
  local word, pic, shape, color = "MUSIC...", "music_note_rounded", "circle", C.sky
  if won then word, pic, color = won == me and "YOU WIN!" or string.sub(name_of(s, ctx, won), 1, 7) .. " WINS", "emoji_events_rounded", C.yellow
  elseif ph == "ready" then word, pic, color = s.left > 12 and "READY?" or tostring((s.left + 3) // 4), "chair_rounded", C.back
  elseif ph == "after" or ph == "over" then
    local hit = false
    for _, i in ipairs(s.hurt) do hit = hit or i == me end
    word, pic, color = hit and "NO CHAIR!" or "PHEW!", hit and "heart_broken_rounded" or "chair_rounded", hit and C.coral or C.back
  elseif s.tower > 0 then word, pic, color = s.tower == me and "ALL MINE!" or "NO CHAIRS!", "stairs_rounded", C.violet
  elseif full then word, pic, color = (sits or ghost) and "HOLD ON! " .. (s.chance + 6) // 7 or "CHEAT! " .. (s.chance + 6) // 7, sits and "chair_rounded" or "bolt_rounded", C.violet
  elseif ph == "stop" then word, pic, shape, color = "STOP! SIT!", "front_hand_rounded", "hex", C.coral end
  add({ id = "sign", x = 6.5, y = 1.55, w = 11.6, h = 2.2, shape = "box", radius = 0.16, color = color, edge = C.ink, border = 0.035, z = 40, enter = "none", bump = ph .. (full and "f" or ""), ms = 60 })
  add({ id = "mark" .. pic, x = 2.1, y = 1.55, size = 1.85, shape = shape, color = C.white, edge = C.ink, border = 0.05, icon = pic, ink = C.ink, z = 41, leave = "none", rotate = ph == "walk" and math.sin(s.t * 0.8) * 0.03 or 0 })
  add({ id = "word" .. word, x = 7.7, y = 1.55, size = math.min(8.6, math.max(3, #word * 1.3)), text = word, ink = C.ink, z = 41, leave = "none", enter = ph == "stop" and "pop" or "none" })

  -- Chairs.
  local big = chair_size(s)
  local choose = live and ph == "stop" and s.tower == 0 and not full and not ghost and not sits and not arming
  local any = false                      -- a chair I may take
  for c = 1, #s.who do
    local x, y = chair_at(s, c)
    local z = 10 + (s.tower > 0 and c * 2 or 0)
    local free, aim = s.who[c] == 0, arming and can_use(s, arming, me, c)
    local open = choose and free and (s.coat[c] == 0 or s.coat[c] == me)
    any = any or open
    local style, ms = "glide", s.tower > 0 and 420 or 260
    if aim or open then
      add({ id = "spot" .. c, x = x, y = y + 0.1, size = 2.55 * big, shape = "circle", color = aim and C.dim or C.mint, edge = aim and C.coral or C.white, border = 0.08, z = 8, pulse = true })
    end
    local function part(name, dx, dy, w, h, col, more)
      local p = more or {}
      p.id, p.x, p.y, p.w, p.h, p.color, p.shape = "c" .. c .. name, x + dx * big, y + dy * big, w * big, h * big, col, "box"
      p.z, p.style, p.ms, p.edge, p.border, p.leave = z + (p.z or 0), style, ms, C.ink, p.border or 0.07, "fade"
      p.enter = "fade"
      add(p)
    end
    part("l", -0.6, 0.85, 0.26, 0.75, C.wood2, { border = 0.14 })
    part("r", 0.6, 0.85, 0.26, 0.75, C.wood2, { border = 0.14 })
    part("b", 0, -0.5, 1.6, 1.5, s.coat[c] > 0 and SEAT[s.coat[c]] or C.wood, { radius = 0.2 })
    part("s", 0, 0.45, 1.75, 0.6, C.wood, { radius = 0.3, z = 1, border = 0.1 })
    if s.coat[c] > 0 and free then
      -- A jacket over the back: sleeves, and whose it is.
      part("j", -0.88, -0.35, 0.36, 1.1, SEAT[s.coat[c]], { radius = 0.4, z = 2, border = 0.14 })
      part("k", 0.88, -0.35, 0.36, 1.1, SEAT[s.coat[c]], { radius = 0.4, z = 2, border = 0.14 })
      add({ id = "own" .. c, x = x, y = y - 0.5 * big, size = 1.05 * big, icon = "checkroom_rounded", color = C.ink, z = z + 3 })
    end
    for _, q in ipairs(s.cushions) do
      if q.chair == c and q.by == me then
        add({ id = "pfft" .. c, x = x, y = y + 0.18 * big, w = 1.25, h = 0.55, shape = "circle", color = C.violet, edge = C.ink, border = 0.09, z = z + 3 })
        break                            -- two of mine on one chair look like one
      end
    end
    if open then add({ id = "tap" .. c, x = x + 0.15, y = y - 0.35 * big, size = 1.15 * big, icon = "touch_app_rounded", color = C.ink, z = z + 4, pulse = true }) end
    if aim then
      taps[#taps + 1] = { x = x, y = y + 0.1, w = 2.6 * big, h = 2.8 * big, onTap = { actionType = "move", data = { chair = c } } }
    elseif live and not arming and not ghost then
      taps[#taps + 1] = { x = x, y = y + 0.1, w = 2.6 * big, h = 2.8 * big, onTap = { actionType = "move", data = { chair = c, k = s.t } } }
    end
  end

  -- Where everybody is.
  local spot, ghosts = {}, 0
  for i = 1, #s.players do
    local c, x, y = chair_of(s, i), nil, nil
    if s.tower == i then
      x, y = chair_at(s, #s.who)
      y = y - 0.75
    elseif c then
      x, y = chair_at(s, c)
      y = y - 0.12
    elseif s.fell[i] > 0 and s.wait[i] > s.t and s.who[s.fell[i]] then
      x, y = chair_at(s, s.fell[i])
      if s.tower == 0 then x, y = x + 1.3 * (x < CX and -1 or 1), y + 1.3 else x, y = x + 2.6 * (i % 2 == 0 and -1 or 1), y end
    else
      x, y = ring_at(s, i, turn)
    end
    local gone = s.out[i]
    if gone then
      ghosts = ghosts + 1
      local dying = false
      if s.phase == "after" and s.t - s.since < 7 then
        for _, h in ipairs(s.hurt) do dying = dying or h == i end
      end
      if s.tower == i then
        gone = false
      elseif not dying then
        x, y = GHOSTS[ghosts][1], GHOSTS[ghosts][2] + math.sin(s.t * 0.35 + i) * 0.15
      else
        gone = false
      end
    end
    spot[i] = { x, y, c, gone }
  end

  for i = 1, #s.players do
    local x, y, c, gone = spot[i][1], spot[i][2], spot[i][3], spot[i][4]
    local left = ctx.left and ctx.left[s.players[i]]
    local aim = arming and can_hit(s, arming, me, i)
    local flat = s.fell[i] > 0 and s.wait[i] > s.t and not c
    local hurt = false
    if s.phase == "after" or s.phase == "over" then
      for _, h in ipairs(s.hurt) do hurt = hurt or h == i end
    end
    local o = { mood = "walk", z = i == me and 34 or 22, foot = (s.t // 2 + i) % 2 == 0, look = x < CX and 1 or -1, glued = s.glue[i] > 0, bump = s.hearts[i] }
    -- Even steps on the way round; soft ones onto a chair and off it.
    if ph ~= "walk" or s.t - since < 4 then o.style, o.ms = "glide", ph == "walk" and 330 or 240 end
    if gone then o.mood, o.glued = "ghost", false
    elseif won == i then o.mood = "happy"
    elseif flat then o.mood, o.turn = "ko", 0.25
    elseif hurt then
      o.mood = s.out[i] and "ko" or "sad"
      if s.out[i] then o.turn = (s.t - s.since) * 0.2 end
    elseif c then o.mood = "sit"
    elseif ph == "walk" and s.wait[i] > s.t then o.mood = "ko"
    elseif ph == "stop" or ph == "ready" then o.mood = "stop"
    elseif ph ~= "walk" then o.mood = "happy" end
    local lift = 0
    if o.mood == "walk" then
      lift = (s.t + i) % 4 < 2 and 0.16 or 0
      o.turn = (s.t // 2 + i) % 2 == 0 and 0.025 or -0.025
    elseif won == i then lift = s.t % 4 < 2 and 0.4 or 0 end
    if not left then
      local k = gone and 0.55 or SIZE
      if not gone and not c then add({ id = "sh" .. i, x = x, y = y + 1.08 * k, w = 1.9 * k, h = 0.45 * k, color = "#000000@35", z = 6, style = o.style, ms = o.ms }) end
      if aim then
        add({ id = "ring" .. i, x = x, y = y, size = 2.8 * k, shape = "circle", color = C.dim, edge = C.coral, border = 0.09, z = 19, pulse = true, style = o.style, ms = o.ms })
        taps[#taps + 1] = { x = x, y = y, w = 2.8, h = 2.8, onTap = { actionType = "move", data = { seat = i } } }
      end
      draw_player(items, "u" .. i, x, y - lift, k, SEAT[i], o)
      if won == i then add({ id = "cup", x = x, y = y - 1.7 - lift, size = 1.6, icon = "emoji_events_rounded", color = C.yellow, z = 70 }) end
      if i == me and not gone and won == nil and (ph ~= "after" or not hurt) then
        add({ id = "me", x = x, y = y - 1.62 * k - lift, size = 0.62, shape = "triangle", rotate = 0.5, color = C.white, edge = C.ink, border = 0.12, z = 57, style = o.style, ms = o.ms })
        if ph == "ready" then
          -- Clear of the chairs and the big sign: beside whoever is at the top or bottom, else over or under them, towards the middle.
          local beside = math.abs(x - CX) < 1
          add({ id = "you", x = beside and x + 2 or x, y = beside and y or y + (y > CY and -2.7 or 2) * k, size = 1.8, text = "YOU", ink = C.white, z = 57 })
        end
      end
      local mine = false
      for _, o in ipairs(s.fake[i] and s.fake[i].by or {}) do mine = mine or o == me end
      if mine and not gone then
        add({ id = "tag" .. i, x = x, y = y + 0.15, w = 1.8, h = 0.7, shape = "box", radius = 0.4, color = C.violet, edge = C.ink, border = 0.07, z = 58, style = o.style, ms = o.ms })
        add({ id = "tagw" .. i, x = x, y = y + 0.15, size = 1.4, text = "FAKE", ink = C.ink, z = 59, style = o.style, ms = o.ms })
      end
    end
    plates[i] = { seat = i, name = name_of(s, ctx, i), out = s.out[i], hearts = s.hearts[i], of = HEARTS[#s.players], aim = aim and true or nil,
                  onTap = aim and { actionType = "move", data = { seat = i } } or nil }
  end

  local line, note, pic2, lit
  if result then
    local best = result.winner and seat_of(s, result.winner)
    line, note, pic2, lit = best == nil and "A DRAW!" or best == me and "YOU WIN!" or shout(s, ctx, best) .. " WINS!", result.forfeit and "Everybody else left" or "The last one with a heart", "emoji_events_rounded", best == me
  elseif arming then
    local at_chair = manifest.cheats[arming] and manifest.cheats[arming].target == "chair"
    line, note, pic2, lit = at_chair and "PICK A CHAIR" or "PICK A PLAYER", "Tap a red one", "touch_app_rounded", true
  elseif ph == "ready" then line, note, pic2 = "GET READY", "When the music stops, tap a chair", "chair_rounded"
  elseif ph == "after" or ph == "over" then line, note, pic2 = "ROUND OVER", "No chair costs a heart", "favorite_rounded"
  elseif ghost then line, note, pic2 = "GHOST! KEEP CHEATING", "You are out, your cheats are not", "bolt_rounded"
  elseif ph == "walk" and s.wait[me] > s.t then line, note, pic2 = "TOO EARLY!", "Wait a moment", "hourglass_top_rounded"
  elseif ph == "walk" then line, note, pic2 = "LISTEN...", "Do not tap before the music stops", "music_note_rounded"
  elseif s.tower > 0 then line, note, pic2 = s.tower == me and "KING OF THE CHAIRS!" or "WHERE ARE THE CHAIRS?", s.tower == me and "Nobody else can sit" or "Up there", "stairs_rounded"
  elseif sits then line, note, pic2 = "YOU HAVE A CHAIR!", "Hold on to it", "chair_rounded"
  elseif full then line, note, pic2, lit = "NO CHAIR? CHEAT!", "Swap or Yank gets you one, quick", "bolt_rounded", true
  elseif s.wait[me] > s.t then line, note, pic2 = "OUCH!", "Up again in a moment", "hourglass_top_rounded"
  elseif s.glue[me] > 0 then line, note, pic2, lit = "GLUED! TAP " .. s.glue[me] + 1 .. " TIMES!", "Keep tapping a chair", "touch_app_rounded", true
  elseif not any then line, note, pic2 = "RESERVED!", "The jacket slides off in a moment", "checkroom_rounded"
  else line, note, pic2, lit = "TAP A CHAIR!", "Quick, a free one", "touch_app_rounded", true end

  return { type = "column", children = {
    { type = "seats", items = plates, me = me },
    { type = "sprites", cols = COLS, rows = ROWS, flow = TICK, items = items, taps = taps, label = "The chairs",
      effects = effects(s, ctx, me, ph, function(i) return spot[i][1], spot[i][2] end) },
    { type = "banner", text = line, hint = note, icon = pic2, mine = lit == true },
  } }
end

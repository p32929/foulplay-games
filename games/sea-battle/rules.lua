-- Sea Battle, for 2 players, with turns on a clock.
--
-- Each sea is 7 x 7 squares and hides four ships (4, 3, 3 and 2 squares long).
-- They are hidden for you; move them if you like. Then bomb each other square
-- by square: a hit goes again, a splash passes the turn. All four sunk wins.
--
-- Every clash, decided:
--   Nobody presses READY   the battle starts by itself after 25 seconds.
--   Somebody is asleep     after 15 seconds a bomb falls by itself, and after
--                          two of those in a row they get only 5.
--   A late tap             (a square bombed already, not my turn any more) is
--                          taken and changes nothing.
--   It takes too long      after 6 minutes the most hits win; a tie goes on to
--                          the next hit, and is a draw after 8.
--
-- Two cheats lie about one bomb: a hit that shows a splash, a miss that shows a
-- fire. The truth is in `sea`; what the one who bombs is shown instead is in
-- `veil`, and it comes out a few turns later. Every phone has the whole state,
-- so `view` never draws a ship or a lie of the other player: see `face`.
--
-- Moves: { ship = 1..4 }, { to = square }, { shuffle = true }, { ready = true };
-- in battle { cell = square }. There is no `turn` while both hide their ships.

local TICK = 250
manifest = {
  -- For `foulplay check --full`: a ship does not fit where it was put, or cannot turn there.
  check = { refuses = { "no room there", "no room to turn here" } },
  tick = TICK,
  cheats = {
    spy    = { secret = true, cost = 15, cooldown = 4, target = "cell", icon = "visibility_rounded",
               description = "Look under 9 squares of their sea" },
    sneak  = { secret = true, cost = 20, cooldown = 5, target = "ship", icon = "directions_boat_rounded",
               description = "One of your ships that was not hit sails to another place" },
    splash = { secret = true, cost = 20, cooldown = 6, target = "none", icon = "water_drop_rounded",
               description = "Their next hit looks like a splash to them" },
    duck   = { secret = true, cost = 20, cooldown = 6, target = "none", icon = "bathtub_rounded",
               description = "Their next miss looks like a hit. It is a duck!" },
    wind   = { cost = 15, cooldown = 5, target = "none", icon = "air_rounded",
               description = "Blow their next bomb one square off" },
    boom   = { cost = 35, cooldown = 6, target = "cell", icon = "crisis_alert_rounded",
               description = "Bomb 4 squares at once, even on their turn" },
    kraken = { super = true, target = "none", icon = "pest_control_rounded",
               description = "A sea monster drags one of their ships under" },
  },
}

-- ═══ Numbers ════════════════════════════════════════════════════════════════

local N = 7                             -- a sea is N x N
local CELLS = N * N
local FLEET = { 4, 3, 3, 2 }
local PLACE, THINK, ASLEEP = 100, 60, 20 -- ticks: to hide the ships, for a bomb, for somebody who sleeps
local LIMIT, CAP = 1440, 1920           -- 6 minutes, 8 minutes
local OPEN, WATER, FIRE, DUCK = 0, 1, 2, 3  -- a square: not bombed, a miss, a hit, a miss on a rubber duck

-- ═══ Rules ══════════════════════════════════════════════════════════════════

local function whole(n, lo, hi)
  return type(n) == "number" and n == math.floor(n) and n >= lo and n <= hi
end

local function seat_of(s, uid)
  for i = 1, 2 do
    if s.players[i] == uid then return i end
  end
  return nil
end

local function at(r, c) return (r - 1) * N + c end
local function rc(cell) return (cell - 1) // N + 1, (cell - 1) % N + 1 end

-- The squares of a ship: { r, c } is its top left one, `n` its length, `down` its direction.
local function cells_of(ship)
  local list = {}
  for k = 0, ship.n - 1 do
    list[k + 1] = ship.down and at(ship.r + k, ship.c) or at(ship.r, ship.c + k)
  end
  return list
end

local function ship_at(s, seat, cell)
  for i, ship in ipairs(s.ships[seat]) do
    for _, c in ipairs(cells_of(ship)) do
      if c == cell then return i end
    end
  end
  return nil
end

-- May this ship lie here? Never outside, on another ship or on a bombed square.
local function fits(s, seat, ship, but, apart)
  local r2, c2 = ship.r + (ship.down and ship.n - 1 or 0), ship.c + (ship.down and 0 or ship.n - 1)
  if ship.r < 1 or ship.c < 1 or r2 > N or c2 > N then return false end
  for _, cell in ipairs(cells_of(ship)) do
    if s.sea[seat][cell] ~= OPEN then return false end
  end
  local room = apart and 1 or 0         -- squares of water around it
  for i, o in ipairs(s.ships[seat]) do
    if i ~= but then
      local a, b = o.r + (o.down and o.n - 1 or 0), o.c + (o.down and 0 or o.n - 1)
      if ship.r <= a + room and r2 >= o.r - room and ship.c <= b + room and c2 >= o.c - room then return false end
    end
  end
  return true
end

-- Every place for ship `i`, with water around it when there is such a place.
-- `old`: a place that does not count. `one`: the first one found is enough.
local function places(s, seat, i, old, one)
  for _, apart in ipairs({ true, false }) do
    local list = {}
    for cell = 1, CELLS do
      local r, c = rc(cell)
      for d = 1, 2 do
        local ship = { r = r, c = c, n = FLEET[i], down = d == 2 }
        local same = old and old.r == r and old.c == c and old.down == ship.down
        if not same and fits(s, seat, ship, i, apart) then
          list[#list + 1] = ship
          if one then return list end
        end
      end
    end
    if #list > 0 then return list end
  end
  return {}
end

local function hide_fleet(s, seat)
  s.ships[seat] = {}
  for i = 1, #FLEET do
    local list = places(s, seat, i)
    s.ships[seat][i] = list[math.random(#list)]
  end
end

local function is_sunk(s, seat, i)
  for _, c in ipairs(cells_of(s.ships[seat][i])) do
    if s.sea[seat][c] ~= FIRE then return false end
  end
  return true
end

local function afloat(s, seat)
  local list = {}
  for i = 1, #FLEET do
    if not is_sunk(s, seat, i) then list[#list + 1] = i end
  end
  return list
end

-- What happened, for the screen: the last four, each with its own number.
local function event(s, kind, seat, t)
  t = t or {}
  s.n = s.n + 1
  t.id, t.kind, t.seat, t.t = s.n, kind, seat, s.time
  s.log = { t, s.log[1], s.log[2], s.log[3] }
end

-- The same for a secret cheat: only the one who did it may see this one, and
-- the numbers of the others do not change.
local function secret(s, kind, seat, t)
  t = t or {}
  s.q = s.q + 1
  t.id, t.kind, t.seat, t.t = "q" .. s.q, kind, seat, s.time
  s.quiet[seat] = { t, s.quiet[seat][1], s.quiet[seat][2] }
end

function init(players)
  local s = { players = players, phase = "place", time = 0, clock = PLACE, n = 0, q = 0, log = {}, quiet = { {}, {} },
              first = math.random(2), turns = 0, ready = { false, false }, pick = { 0, 0 }, ships = { {}, {} }, sea = { {}, {} }, veil = { {}, {} },
              spy = { {}, {} }, splash = { false, false }, duck = { false, false }, wind = { false, false }, idle = { 0, 0 } }
  for seat = 1, 2 do
    for c = 1, CELLS do s.sea[seat][c], s.spy[seat][c] = OPEN, 0 end
    hide_fleet(s, seat)
  end
  return s
end

local function veil_on(s, seat, cell)
  for k, v in ipairs(s.veil[seat]) do
    if v.cell == cell then return v, k end
  end
  return nil
end

local function new_clock(s) s.clock = s.idle[s.turn] >= 2 and ASLEEP or THINK end

-- The other player's turn. Lies that were told to them come out in the end.
local function pass(s)
  s.turn, s.turns = 3 - s.turn, s.turns + 1
  new_clock(s)
  local owner, keep = 3 - s.turn, {}
  for _, v in ipairs(s.veil[owner]) do
    v.left = v.left - 1
    if v.left > 0 then keep[#keep + 1] = v
    else
      local i = ship_at(s, owner, v.cell)
      event(s, "truth", owner, { cell = v.cell, duck = s.sea[owner][v.cell] == DUCK, sunk = i and is_sunk(s, owner, i) and i or nil })
    end
  end
  s.veil[owner] = keep
end

-- One bomb of `seat` on one square. `shown` is what the one who threw it sees.
local function strike(s, seat, cell)
  local owner = 3 - seat
  local i, hit = ship_at(s, owner, cell), { cell = cell }
  if i then
    s.sea[owner][cell] = FIRE
    hit.shown = FIRE
    if #afloat(s, owner) > 0 and s.splash[owner] then
      s.splash[owner], hit.shown = false, WATER
      table.insert(s.veil[owner], { cell = cell, as = WATER, left = 2 })
    end
    if is_sunk(s, owner, i) then
      hit.sunk, hit.known = i, true     -- known: no lie about this ship is left
      for _, c in ipairs(cells_of(s.ships[owner][i])) do
        if veil_on(s, owner, c) then hit.known = false end
      end
    end
  elseif s.duck[owner] then
    s.duck[owner], s.sea[owner][cell], hit.shown = false, DUCK, FIRE
    table.insert(s.veil[owner], { cell = cell, as = FIRE, left = 3 })
  else
    s.sea[owner][cell], hit.shown = WATER, WATER
  end
  hit.real = s.sea[owner][cell]
  return hit
end

local function throw(s, seat, cell)
  local owner, aim = 3 - seat, nil
  if s.wind[seat] then
    s.wind[seat] = false
    local r, c = rc(cell)
    local near = {}
    for dr = -1, 1 do
      for dc = -1, 1 do
        local a, b = r + dr, c + dc
        if (dr ~= 0 or dc ~= 0) and a >= 1 and a <= N and b >= 1 and b <= N and s.sea[owner][at(a, b)] == OPEN then near[#near + 1] = at(a, b) end
      end
    end
    if #near > 0 then aim, cell = cell, near[math.random(#near)] end
  end
  local hit = strike(s, seat, cell)
  event(s, "shot", seat, { hits = { hit }, aim = aim })
  if hit.shown == FIRE then
    s.turns = s.turns + 1                              -- a hit goes again: one more turn
    new_clock(s)
  else pass(s) end
end

-- Puts a ship on `cell`, with its middle there or as near as there is room.
local function lay(s, seat, i, cell, down)
  local r, c = rc(cell)
  local n = FLEET[i]
  local order = { (n - 1) // 2 }
  for k = 0, n - 1 do order[#order + 1] = k end
  for _, k in ipairs(order) do
    local ship = { r = down and r - k or r, c = down and c or c - k, n = n, down = down }
    if fits(s, seat, ship, i) then
      s.ships[seat][i] = ship
      return true
    end
  end
  return false
end

local function start(s)
  s.phase, s.pick, s.turn = "war", { 0, 0 }, s.first
  s.began = s.time
  new_clock(s)
  event(s, "go", s.turn)
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if a.cell ~= nil then
    if not whole(a.cell, 1, CELLS) then return nil, "tap a square" end
    if s.phase ~= "war" or s.turn ~= seat or s.sea[3 - seat][a.cell] ~= OPEN then return s end
    s.idle[seat] = 0
    throw(s, seat, a.cell)
    return s
  end
  if a.ship == nil and a.to == nil and not a.shuffle and not a.ready then return nil, "unknown move" end
  if s.phase ~= "place" or s.ready[seat] then return s end
  if a.ship ~= nil then
    if not whole(a.ship, 1, #FLEET) then return nil, "tap a ship" end
    if s.pick[seat] ~= a.ship then s.pick[seat] = a.ship
    else
      local ship = s.ships[seat][a.ship]
      if not lay(s, seat, a.ship, cells_of(ship)[(ship.n - 1) // 2 + 1], not ship.down) then return nil, "no room to turn here" end
    end
  elseif a.to ~= nil then
    local i = s.pick[seat]
    if not whole(a.to, 1, CELLS) then return nil, "tap a square" end
    if i == 0 then return nil, "tap a ship first" end
    local down = s.ships[seat][i].down
    if not lay(s, seat, i, a.to, down) and not lay(s, seat, i, a.to, not down) then return nil, "no room there" end
  elseif a.shuffle then
    s.pick[seat] = 0
    hide_fleet(s, seat)
  else
    s.ready[seat], s.pick[seat] = true, 0
    if s.ready[3 - seat] then start(s) else event(s, "ready", seat) end
  end
  return s
end

local function hits(s, seat)
  local n = 0
  for c = 1, CELLS do
    if s.sea[3 - seat][c] == FIRE then n = n + 1 end
  end
  return n
end

-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.turns end

function outcome(s)
  if s.phase ~= "war" then return nil end
  for seat = 1, 2 do
    if #afloat(s, 3 - seat) == 0 then return { winner = s.players[seat] } end
  end
  local time = s.time - s.began
  if time < LIMIT then return nil end
  local a, b = hits(s, 1), hits(s, 2)
  if a ~= b then return { winner = s.players[a > b and 1 or 2], message = "Time is up: the most hits win" } end
  return time >= CAP and { draw = true, message = "Time is up" } or nil
end

function tick(s, ctx)
  s.time, s.clock = s.time + 1, s.clock - 1
  if s.clock > 0 or outcome(s) then return s end
  if s.phase == "place" then
    start(s)
    return s
  end
  -- Asleep: a bomb falls by itself.
  local free, seat = {}, s.turn
  for c = 1, CELLS do
    if s.sea[3 - seat][c] == OPEN then free[#free + 1] = c end
  end
  s.idle[seat] = s.idle[seat] + 1
  if #free > 0 then throw(s, seat, free[math.random(#free)]) else pass(s) end
  return s
end

-- ═══ Cheats ═════════════════════════════════════════════════════════════════

local function at_war(s, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if s.phase ~= "war" then return nil, "wait for the battle" end
  return seat
end

-- The nine squares around one, moved in from the edge.
local function nine(cell)
  local r, c = rc(cell)
  r, c = math.max(2, math.min(N - 1, r)), math.max(2, math.min(N - 1, c))
  local list = {}
  for dr = -1, 1 do
    for dc = -1, 1 do list[#list + 1] = at(r + dr, c + dc) end
  end
  return list, at(r, c)
end

-- Whether a spy sent to this square sees something new. The view asks too.
local function worth_spying(s, seat, cell)
  for _, c in ipairs(nine(cell)) do
    if s.sea[3 - seat][c] == OPEN and s.spy[seat][c] == 0 then return true end
  end
  return false
end

function cheat_spy(s, a, ctx)
  local seat, why = at_war(s, ctx)
  if not seat then return nil, why end
  if not whole(a.cell, 1, CELLS) then return nil, "tap their sea" end
  if not worth_spying(s, seat, a.cell) then return nil, "nothing new to see there" end
  local list, mid = nine(a.cell)
  for _, c in ipairs(list) do
    if s.sea[3 - seat][c] == OPEN then s.spy[seat][c] = ship_at(s, 3 - seat, c) and 2 or 1 end
  end
  secret(s, "spy", seat, { cell = mid })
  return s
end

function cheat_sneak(s, a, ctx)
  local seat, why = at_war(s, ctx)
  if not seat then return nil, why end
  if not whole(a.ship, 1, #FLEET) then return nil, "tap one of your ships" end
  local old = s.ships[seat][a.ship]
  for _, c in ipairs(cells_of(old)) do
    if s.sea[seat][c] ~= OPEN then return nil, "that ship was hit" end
  end
  local list = places(s, seat, a.ship, old)
  if #list == 0 then return nil, "there is no other place for it" end
  s.ships[seat][a.ship] = list[math.random(#list)]
  secret(s, "sneak", seat, { ship = a.ship })
  return s
end

function cheat_splash(s, a, ctx)
  local seat, why = at_war(s, ctx)
  if not seat then return nil, why end
  if s.splash[seat] then return nil, "it is waiting already" end
  s.splash[seat] = true
  secret(s, "arm", seat, { text = "HEE HEE!" })
  return s
end

function cheat_duck(s, a, ctx)
  local seat, why = at_war(s, ctx)
  if not seat then return nil, why end
  if s.duck[seat] then return nil, "the duck is waiting already" end
  s.duck[seat] = true
  secret(s, "arm", seat, { text = "QUACK!" })
  return s
end

function cheat_wind(s, a, ctx)
  local seat, why = at_war(s, ctx)
  if not seat then return nil, why end
  if s.wind[3 - seat] then return nil, "it is blowing already" end
  s.wind[3 - seat] = true
  event(s, "wind", seat)
  return s
end

function cheat_boom(s, a, ctx)
  local seat, why = at_war(s, ctx)
  if not seat then return nil, why end
  if not whole(a.cell, 1, CELLS) then return nil, "tap their sea" end
  local r, c = rc(a.cell)
  r, c = math.min(r, N - 1), math.min(c, N - 1)
  local list = {}
  for _, cell in ipairs({ at(r, c), at(r, c + 1), at(r + 1, c), at(r + 1, c + 1) }) do
    if s.sea[3 - seat][cell] == OPEN then list[#list + 1] = strike(s, seat, cell) end
  end
  if #list == 0 then return nil, "those are bombed already" end
  event(s, "shot", seat, { hits = list, big = { r = r, c = c } })
  return s
end

function cheat_kraken(s, a, ctx)
  local seat, why = at_war(s, ctx)
  if not seat then return nil, why end
  local owner = 3 - seat
  local left = afloat(s, owner)
  local i = left[math.random(#left)]
  local list = cells_of(s.ships[owner][i])
  for k, c in ipairs(list) do
    -- It leaves one square of the last ship: you finish that yourself.
    local spare = #left == 1 and s.sea[owner][c] == OPEN
    if spare then
      spare = true
      for j = k + 1, #list do
        if s.sea[owner][list[j]] == OPEN then spare = false end
      end
    end
    if not spare then
      s.sea[owner][c] = FIRE
      local v, n = veil_on(s, owner, c)
      if v then table.remove(s.veil[owner], n) end
    end
  end
  event(s, "kraken", seat, { ship = i, cells = list, sunk = is_sunk(s, owner, i) })
  return s
end

-- ═══ The screen ═════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { ink = "#121212", cell = "#33102A", dim = "#4A1A3C", page = "#1C0A17", none = "#00000000", white = "#FFFFFF",
            mint = "#98D8C8", coral = "#FF6B6B", gold = "#FFD93D", fire = "#FF7A2A", violet = "#B388FF",
            sky = "#4FC3F7", light = "#A7E1FB", sea = "#2F7594", deep = "#283F49" }
local SEAT, SHADE = { "#00F5FF", "#FF0099" }, { "#80FAFF", "#FF80CC" }

-- The board is COLS x ROWS small units: the big sea, and below it my own small
-- sea beside the ships I still have to sink.
local COLS, ROWS = 14, 18
local BIG = { x = 0.78, y = 0.75, u = 1.92 }
local SMALL = { x = 0.78, y = 14.5, u = 0.55 }
local FLY, DRIFT = 420, 700             -- ms a bomb falls, and with wind

local function text(data, size, color, opts)
  opts = opts or {}
  return { type = "text", data = data, textAlign = opts.align or "center", maxLines = 1, overflow = "ellipsis", style = "bodyMedium",
           copyWithStyle = { fontSize = size, fontWeight = opts.weight or "w700", color = color, fontFamily = opts.family, height = 1 } }
end
local function title(data, size, color, align) return text(data, size, color, { family = "Orbitron", weight = "w800", align = align }) end

local function spot(sea, cell)
  local r, c = rc(cell)
  return { x = sea.x + (c - 0.5) * sea.u, y = sea.y + (r - 0.5) * sea.u }
end

-- What `viewer` sees on a square of `owner`'s sea.
local function face(s, owner, cell, viewer, all)
  if viewer ~= owner and not all then
    local v = veil_on(s, owner, cell)
    if v then return v.as end
  end
  return s.sea[owner][cell]
end

-- Has ship i of `owner` gone down, as far as `viewer` knows?
local function known_sunk(s, owner, i, viewer, all)
  if not is_sunk(s, owner, i) then return false end
  for _, c in ipairs(cells_of(s.ships[owner][i])) do
    if face(s, owner, c, viewer, all) ~= FIRE then return false end
  end
  return true
end

local function adder(f, list)
  local n = 0
  return function(e)
    n = n + 1
    e.id = "e" .. f.id .. "." .. n
    list[#list + 1] = e
  end
end

-- What an event looks, sounds and feels like to `me`.
local function effects_of(f, list, me)
  local add = adder(f, list)
  local mid = { x = BIG.x + N / 2 * BIG.u, y = BIG.y + N / 2 * BIG.u }
  local small = { x = SMALL.x + N / 2 * SMALL.u, y = SMALL.y + N / 2 * SMALL.u }
  local k = f.kind
  if k == "go" then
    add({ sound = "go", buzz = "medium" })
    add({ fx = "shockwave", at = mid, size = 12, color = C.light })
  elseif k == "ready" then
    add({ fx = "burst", at = { anchor = "seat" .. f.seat }, size = 2, color = C.mint, sound = "place" })
  elseif k == "shot" then
    local mine = f.seat == me                             -- I threw it: it falls on the big sea
    local sea = mine and BIG or SMALL
    local z = mine and BIG.u or 1.9
    local land = f.aim and DRIFT or FLY
    add({ sound = "whoosh" })
    local fires, sunk = 0, false
    for n, h in ipairs(f.hits) do
      local p, seen = spot(sea, h.cell), mine and h.shown or h.real
      local wait = land + (n - 1) * 90
      if seen == FIRE then
        fires = fires + 1
        add({ fx = "explode", at = p, size = z * 0.7, color = C.fire, delay = wait, buzz = mine and "medium" or "heavy" })
        if h.sunk and (h.known or not mine) then sunk = true end
      else
        add({ fx = "burst", at = p, size = z * 0.7, color = C.light, delay = wait, sound = "pop" })
        add({ fx = "shockwave", at = p, size = z * 0.8, color = C.white, delay = wait + 60 })
      end
    end
    local p = spot(sea, f.hits[1].cell)
    if f.big then p = { x = p.x + sea.u / 2, y = p.y + sea.u / 2 } end
    p.x = math.max(3.4, math.min(11.6, p.x))
    if not mine then p = { x = 4.4, y = 14.3 } end        -- clear of the banner
    if fires > 0 then add({ fx = "shake", power = mine and 0.5 or 0.9, delay = land }) end
    if sunk then
      add({ fx = "flash", color = C.fire, power = 0.6, delay = land + 250 })
      add({ fx = "text", text = "SUNK!", at = p, size = mine and 4 or 3, color = C.gold, delay = land + 250, ms = 1000, sound = "coin", buzz = "heavy" })
    elseif mine or fires > 0 then
      add({ fx = "text", text = fires > 0 and "HIT!" or "MISS", at = p, size = fires > 0 and (mine and 3 or 2.4) or 2.2, color = fires > 0 and C.gold or C.white, delay = land + 90 })
    end
    if f.aim then
      add({ fx = "text", text = "WHOOSH!", at = { x = p.x, y = p.y - 1.5 }, size = 2, color = C.light, delay = 200 })
    end
    for _, h in ipairs(f.hits) do
      -- Only the owner of the sea knows that this one was a lie.
      if not mine and h.shown ~= h.real then
        add({ fx = "text", text = "HA HA!", at = { x = 9.5, y = 16.5 }, size = 2.4, color = C.violet, delay = land + 500, ms = 1000, sound = "coin" })
      end
    end
  elseif k == "truth" then
    local sea = f.seat == me and SMALL or BIG
    local p = spot(sea, f.cell)
    add({ fx = "burst", at = p, size = 2.4, color = f.duck and C.gold or C.fire, sound = f.duck and "pop" or "fire", buzz = "heavy" })
    p.x = math.max(4.4, math.min(10.8, p.x))
    add({ fx = "text", text = f.duck and "QUACK!" or f.sunk and "SUNK!" or "IT WAS A HIT!", at = p, size = f.duck and 4 or 2.4, color = C.gold, ms = 1300 })
    if f.duck then add({ fx = "sparks", at = p, size = 2.4, color = C.gold, count = 24 }) end
  elseif k == "spy" then
    local p = spot(BIG, f.cell)
    add({ fx = "shockwave", at = p, size = 6, color = C.violet, sound = "zap" })
    add({ fx = "sparks", at = p, size = 4, color = C.violet, count = 24 })
  elseif k == "sneak" then
    add({ sound = "whoosh", buzz = "medium" })
    add({ fx = "text", text = "TIPTOE!", at = { x = small.x + 1, y = small.y - 1 }, size = 2.2, color = C.violet, delay = 150, ms = 900 })
  elseif k == "arm" then
    add({ fx = "shockwave", at = small, size = 6, color = C.violet, sound = "steal" })
    add({ fx = "text", text = f.text, at = { x = small.x + 1, y = small.y }, size = 2.2, color = C.violet, ms = 900 })
  elseif k == "wind" then
    -- It blows over the sea of whoever has to throw through it.
    local sea = f.seat == me and small or mid
    local w = f.seat == me and 3 or 7
    for i = -1, 1 do
      add({ fx = "beam", at = { x = sea.x - w, y = sea.y + i * w * 0.5 }, to = { x = sea.x + w, y = sea.y + i * w * 0.5 - 0.6 }, color = C.light,
            delay = 120 + i * 120, ms = 500, sound = i == -1 and "whoosh" or false, buzz = i == -1 and "medium" or false })
    end
    add({ fx = "text", text = "WHOOSH!", at = sea, size = f.seat == me and 2 or 3.4, color = C.light, delay = 150, ms = 900 })
  elseif k == "kraken" then
    local sea = f.seat == me and BIG or SMALL
    local a, b = spot(sea, f.cells[1]), spot(sea, f.cells[#f.cells])
    local p = { x = (a.x + b.x) / 2, y = (a.y + b.y) / 2 }
    add({ fx = "shake", power = 1.4, sound = "whoosh", buzz = "heavy" })
    add({ fx = "shockwave", at = p, size = 8, color = C.violet })
    add({ fx = "flash", color = C.violet, power = 0.7 })
    for n, c in ipairs(f.cells) do
      add({ fx = "explode", at = spot(sea, c), size = 1.7, color = C.fire, delay = 750 + n * 130 })
    end
    p.x = math.max(4.4, math.min(10.8, p.x))
    add({ fx = "text", text = f.sunk and "GULP!" or "CRUNCH!", at = p, size = 4, color = C.gold, delay = 1250, ms = 1100, sound = "coin" })
    add({ fx = "shake", power = 1.2, delay = 1250 })
  end
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local seat = seat_of(s, ctx.me)
  local me = seat or 1
  local them = 3 - me
  local arming = not result and seat and s.phase == "war" and ctx.arming or nil
  local place = s.phase == "place"
  local my_turn = not place and not result and s.turn == me
  local items, taps, list = {}, {}, {}
  local function add(t) items[#items + 1] = t return t end
  local function name(k) return ctx.names[s.players[k]] or "Player " .. k end
  local all = result ~= nil and seat ~= nil

  -- What is still in the air: when each square of a sea changes, and the bombs.
  local wait, last = { {}, {} }, 0
  for _, f in ipairs(s.log) do
    local age = s.time - f.t
    if f.kind == "shot" and age < 3 then
      local owner = 3 - f.seat
      local sea = f.seat == me and BIG or SMALL
      local land = f.aim and DRIFT or FLY
      if f == s.log[1] then last = land + 260 end
      for n, h in ipairs(f.hits) do
        local p = spot(sea, h.cell)
        local ms = land + (n - 1) * 90
        wait[owner][h.cell] = ms
        local b = add({ id = "b" .. f.id .. "." .. n, x = p.x, y = p.y, z = 20, shape = "ball", color = C.ink, edge = C.white, border = 0.09,
                        size = sea.u * 0.62, ms = ms, leave = "none", style = "drop", from = { x = p.x, y = p.y - sea.u * 3.2 } })
        if f.aim then
          local a = spot(sea, f.aim)
          b.style, b.from, b.path = "glide", { x = a.x, y = a.y - sea.u * 3 }, { { x = a.x, y = a.y - sea.u } }
        end
      end
    end
  end

  -- The big sea is theirs; mine while I hide my ships or choose one to move.
  local mine_big = place or arming == "sneak"
  local big = mine_big and me or them
  local quiet = place or my_turn or arming or result       -- bright when there is something to tap
  local full = N * BIG.u
  add({ id = "frame", x = BIG.x + full / 2, y = BIG.y + full / 2, w = full + 0.42, h = full + 0.42, z = -5, shape = "box", radius = 0.03,
        color = arming and C.coral or SEAT[big], enter = "none" })
  add({ id = "deep", x = BIG.x + full / 2, y = BIG.y + full / 2, w = full, h = full, z = -4, shape = "box", radius = 0.015, color = C.ink, enter = "none" })

  local function hull(id, owner, ship, sea, z, t)
    local list = cells_of(ship)
    local a, b = spot(sea, list[1]), spot(sea, list[#list])
    local x, y, u = (a.x + b.x) / 2, (a.y + b.y) / 2, sea.u
    local long, wide = ship.n * u - 0.16 * u, 0.74 * u
    local function part(tag, w, h, color, dz, extra)
      local p = { id = id .. tag, x = x, y = y, w = ship.down and h or w, h = ship.down and w or h, z = z + dz, shape = "box", radius = 0.5, color = color,
                  delay = t.delay, leave = "fade", ms = 420 }
      for k, v in pairs(extra or {}) do p[k] = v end
      return add(p)
    end
    part("h", long, wide, t.color or SEAT[owner], 0, { edge = t.edge or C.ink, border = t.edge and 0.12 or 0.07, pulse = t.pulse })
    part("d", long - 0.42 * u, wide - 0.42 * u, t.deck or SHADE[owner], 0.1)
    for k, c in ipairs(list) do
      local p = spot(sea, c)
      add({ id = id .. "p" .. k, x = p.x, y = p.y, z = z + 0.2, size = 0.24 * u, shape = "circle", color = C.ink, delay = t.delay, leave = "fade", ms = 420 })
    end
  end

  -- A rubber duck: body, head, beak and eye.
  local function duck(id, p, u, z, delay)
    add({ id = id .. "b", x = p.x - 0.03 * u, y = p.y + 0.16 * u, w = 0.62 * u, h = 0.4 * u, z = z, shape = "circle", color = C.gold, edge = C.ink, border = 0.07, delay = delay })
    add({ id = id .. "k", x = p.x + 0.33 * u, y = p.y - 0.14 * u, w = 0.24 * u, h = 0.13 * u, z = z + 0.1, shape = "circle", color = C.fire, delay = delay })
    add({ id = id .. "h", x = p.x + 0.12 * u, y = p.y - 0.16 * u, size = 0.36 * u, z = z + 0.2, shape = "circle", color = C.gold, edge = C.ink, border = 0.07, delay = delay })
    add({ id = id .. "e", x = p.x + 0.17 * u, y = p.y - 0.2 * u, size = 0.09 * u, z = z + 0.3, shape = "circle", color = C.ink, delay = delay })
  end

  for c = 1, CELLS do
    local p, r, k = spot(BIG, c), rc(c)
    local seen = face(s, big, c, me, all)
    local tile = add({ id = "t" .. c, x = p.x, y = p.y, w = BIG.u - 0.12, h = BIG.u - 0.12, z = 0, radius = 0.12, color = quiet and C.sea or C.deep, enter = "none",
                       delay = last > 0 and last or nil })
    if not mine_big then
      if seen == OPEN then
        local spied = not result and s.spy[me][c] or 0
        if spied > 0 and seat then
          add({ id = "y" .. c, x = p.x, y = p.y, w = BIG.u - 0.2, h = BIG.u - 0.2, z = 2, radius = 0.12, color = C.cell, edge = C.violet, border = 0.08,
                icon = spied == 2 and "directions_boat_rounded" or "water_rounded", ink = spied == 2 and C.gold or "#6B5299", delay = (r + k) * 25 })
        end
        if arming == "spy" and worth_spying(s, me, c) or arming == "boom" then
          tile.edge, tile.border = C.coral, 0.08
          taps[#taps + 1] = { x = p.x, y = p.y, w = BIG.u, h = BIG.u, onTap = { actionType = "move", data = { cell = c } } }
        elseif my_turn and not arming and seat then
          taps[#taps + 1] = { x = p.x, y = p.y, w = BIG.u, h = BIG.u, onTap = { actionType = "move", data = { cell = c } } }
        end
      else
        local d = wait[them][c]
        local fire = seen == FIRE
        add({ id = "x" .. c, x = p.x, y = p.y, w = BIG.u - 0.12, h = BIG.u - 0.12, z = 21, radius = 0.12, delay = d, leave = "fade", change = "flip",
              color = fire and C.coral or seen == DUCK and C.light or C.page, icon = fire and "local_fire_department_rounded" or seen == WATER and "close_rounded" or nil,
              ink = fire and C.ink or C.light })
        if seen == DUCK then duck("u" .. c, p, BIG.u, 23, 200) end
      end
    end
  end

  -- Ships: mine wherever my sea is drawn now, theirs once they went down.
  local open_place = place and seat and not s.ready[me]
  for i = 1, #FLEET do
    if seat then
      local ship, hurt = s.ships[me][i], false
      for _, c in ipairs(cells_of(ship)) do
        if s.sea[me][c] ~= OPEN then hurt = true end
      end
      local picked = open_place and s.pick[me] == i
      local aim = arming == "sneak" and not hurt and #places(s, me, i, s.ships[me][i], true) > 0
      hull("s" .. i, me, ship, mine_big and BIG or SMALL, picked and 9 or 6, {
        color = picked and C.white or nil, deck = picked and C.gold or nil, edge = picked and C.gold or aim and C.coral or nil, pulse = (picked or aim) and true or nil })
      if aim then
        for _, c in ipairs(cells_of(ship)) do
          local p = spot(BIG, c)
          taps[#taps + 1] = { x = p.x, y = p.y, w = BIG.u, h = BIG.u, onTap = { actionType = "move", data = { ship = i } } }
        end
      end
    end
    if not mine_big then
      local down = known_sunk(s, them, i, me, all)
      if down or all then
        local cells = cells_of(s.ships[them][i])
        local d = 0
        for _, c in ipairs(cells) do d = math.max(d, wait[them][c] or 0) end
        local late = s.log[1] and s.log[1].kind == "kraken" and 1200 or d > 0 and d + 250 or all and 900 or nil
        hull("k" .. i, them, s.ships[them][i], BIG, 24, { delay = late })
        for _, c in ipairs(cells) do
          if s.sea[them][c] == FIRE then
            local p = spot(BIG, c)
            add({ id = "f" .. c, x = p.x, y = p.y, size = BIG.u * 0.62, z = 25, shape = "none", icon = "local_fire_department_rounded", ink = C.ink, delay = late })
          end
        end
      end
    end
  end

  local early = place and ctx.arming      -- cheats wait for the battle
  if open_place and not early then
    for c = 1, CELLS do
      local i, p = ship_at(s, me, c), spot(BIG, c)
      if i or s.pick[me] > 0 then
        taps[#taps + 1] = { x = p.x, y = p.y, w = BIG.u, h = BIG.u, onTap = { actionType = "move", data = i and { ship = i } or { to = c } } }
      end
    end
  end

  local W2 = N * SMALL.u
  if place then
    -- Two big buttons where my small sea will be.
    local function button(id, x, w, words, color, data)
      local on = open_place
      add({ id = id, x = x, y = 17, w = w, h = 2.8, z = 31, shape = "none", child = { type = "container", alignment = "center",
            decoration = { color = on and color or C.dim, borderRadius = 12 }, child = title(words, 19, on and C.ink or C.white) } })
      if on and not early then taps[#taps + 1] = { x = x, y = 17, w = w, h = 2.8, onTap = { actionType = "move", data = data } } end
    end
    add({ id = "tip", x = 7.5, y = 14.9, w = 13.6, h = 1.3, z = 31, shape = "none", child = { type = "center",
          child = text(not open_place and "Your ships are hidden" or s.pick[me] > 0 and "Tap a new place. Tap the ship to turn it" or "Tap a ship to move it", 17, C.white) } })
    button("shuffle", 4.05, 6.6, "SHUFFLE", C.white, { shuffle = true })
    button("ready", 10.95, 6.6, open_place and "READY" or "READY!", C.mint, { ready = true })
  else
    local mid = { x = SMALL.x + W2 / 2, y = SMALL.y + W2 / 2 }
    add({ id = "home", x = mid.x, y = mid.y, w = W2 + 0.4, h = W2 + 0.4, z = 1, shape = "box", radius = 0.06, color = SEAT[me], enter = "fade" })
    add({ id = "homesea", x = mid.x, y = mid.y, w = W2, h = W2, z = 2, shape = "box", radius = 0.03, color = my_turn and C.deep or C.sea, enter = "fade",
          delay = last > 0 and last or nil })
    for k = 1, N - 1 do
      add({ id = "v" .. k, x = SMALL.x + k * SMALL.u, y = mid.y, w = 0.05, h = W2, z = 3, shape = "box", radius = 0, color = C.ink, enter = "fade" })
      add({ id = "l" .. k, x = mid.x, y = SMALL.y + k * SMALL.u, w = W2, h = 0.05, z = 3, shape = "box", radius = 0, color = C.ink, enter = "fade" })
    end
    for c = 1, CELLS do
      -- While my sea is drawn big, its marks go there with it.
      local sea = mine_big and BIG or SMALL
      local p, seen, u = spot(sea, c), s.sea[me][c], sea.u
      if seen ~= OPEN and seat then
        local d = wait[me][c]
        if seen == DUCK then duck("n" .. c, p, u * 1.1, 21, d)
        else
          add({ id = "n" .. c, x = p.x, y = p.y, size = seen == FIRE and u * 0.8 or u * 0.4, z = 21, shape = "circle", color = seen == FIRE and C.fire or C.white,
                edge = seen == FIRE and C.ink or nil, border = 0.1, delay = d, ms = 420 })
        end
        local v = veil_on(s, me, c)
        -- A lie that still works: a violet ring, only for me.
        if v then add({ id = "w" .. c, x = p.x, y = p.y, size = u * 1.25, z = 22, shape = "ring", color = C.violet, pulse = true, delay = d and d + 300 }) end
      end
    end
    -- Beside it, whose sea is whose, the ships to sink, and what lies in wait.
    local function words(id, y, sign, color, say)
      add({ id = id, x = 9.7, y = y, w = 9.4, h = 1.2, z = 31, shape = "none", enter = "fade", child = { type = "row", children = {
        { type = "icon", icon = sign, size = 20, color = color }, { type = "sizedBox", width = 4 },
        { type = "expanded", child = title(say, 15, C.white, "left") } } } })
    end
    words("theirs", 14.95, "arrow_upward_rounded", SEAT[them], string.upper(name(them)) .. "'S SEA")
    words("mine", 17.9, "arrow_back_rounded", SEAT[me], "YOUR SEA")
    local n = 0
    for _, a in ipairs({ { s.splash[me], "water_drop_rounded" }, { s.duck[me], "bathtub_rounded" }, { s.wind[them], "air_rounded" } }) do
      if a[1] and seat and not result then
        add({ id = "a" .. a[2], x = 13.6 - n * 1.5, y = 17.85, size = 1.4, z = 32, shape = "circle", color = C.violet, edge = C.ink, border = 0.06, icon = a[2], ink = C.ink })
        n = n + 1
      end
    end
    local x, L = 5.1, 0.68
    for i, len in ipairs(FLEET) do
      local down = known_sunk(s, them, i, me, all)
      local late = last > 0 and last + 200 or nil
      add({ id = "g" .. i, x = x + len * L / 2, y = 16.42, w = len * L, h = 0.9, z = 31, shape = "box", radius = 0.5, color = down and C.dim or SEAT[them], edge = C.ink, border = 0.08, delay = late, enter = "fade" })
      for k = 1, len do
        add({ id = "g" .. i .. "." .. k, x = x + (k - 0.5) * L, y = 16.42, size = down and 0.75 or 0.26, z = 32, shape = down and "none" or "circle", color = C.ink,
              icon = down and "local_fire_department_rounded" or nil, ink = C.fire, delay = late, enter = "fade" })
      end
      x = x + len * L + 0.22
    end
  end

  -- The kraken, while it is up: a round head and four arms of balls.
  for _, f in ipairs(s.log) do
    if f.kind == "kraken" and s.time - f.t < 8 then
      local sea = f.seat == me and BIG or SMALL
      local a, b = spot(sea, f.cells[1]), spot(sea, f.cells[#f.cells])
      local x, y, u = (a.x + b.x) / 2, (a.y + b.y) / 2, sea == BIG and 2.05 or 1.1
      local under = y + u * 2
      local head = { x = x, y = y - u * 0.5 }
      for arm = 1, 4 do
        local side = arm <= 2 and -1 or 1
        local reach = (arm == 1 or arm == 4) and 1.7 or 0.95
        for k = 1, 5 do
          add({ id = "arm" .. f.id .. arm .. "." .. k, x = x + side * u * (reach + 0.28 * math.sin(k * 1.3)), y = y + u * (0.9 - k * 0.42), size = u * (0.72 - k * 0.09), z = 40 + k * 0.1,
                shape = "circle", color = k % 2 == 0 and "#D9C4FF" or C.violet, edge = C.ink, border = 0.07, from = { x = x + side * u * reach, y = under }, ms = 380, delay = arm * 60 + k * 30, leave = "fall" })
        end
      end
      add({ id = "head" .. f.id, x = head.x, y = head.y, size = u * 1.7, z = 42, shape = "circle", color = C.violet, edge = C.ink, border = 0.05, from = { x = x, y = under + u }, ms = 420, leave = "fall" })
      for side = -1, 1, 2 do
        add({ id = "eye" .. f.id .. side, x = head.x + side * u * 0.36, y = head.y - u * 0.1, size = u * 0.5, z = 43, shape = "circle", color = C.white, edge = C.ink, border = 0.08, from = { x = x + side * u * 0.36, y = under + u }, ms = 420, leave = "fall" })
        add({ id = "pup" .. f.id .. side, x = head.x + side * u * 0.3, y = head.y, size = u * 0.2, z = 44, shape = "circle", color = C.ink, from = { x = x + side * u * 0.3, y = under + u }, ms = 420, leave = "fall" })
      end
    end
  end

  -- The players, with the ships they have left, and the clock.
  local plates = {}
  for k = 1, 2 do
    local n = 0
    for i = 1, #FLEET do
      if not known_sunk(s, k, i, me, all) then n = n + 1 end
    end
    plates[k] = { seat = k, name = k == me and seat and "You" or name(k), value = place and "" or tostring(n),
                  child = text(place and (s.ready[k] and "READY" or "hiding...") or n == 1 and "ship" or "ships", 16, (not place and not result and s.turn or me) == k and C.ink or C.white, { align = "left" }) }
  end
  local sec = math.max(0, (s.clock + 3) // 4)
  local hot = sec <= 5
  local newest = s.log[1]
  local after = newest and newest.kind == "shot" and { id = newest.id, ms = last > 0 and last or 700 } or nil
  local seats = { type = "seats", items = plates, turn = not place and not result and s.turn or nil, me = me, after = after,
                  clock = { text = result and "0" or tostring(sec), hot = hot and not result } }
  if hot and not result and seat and s.clock % 4 == 0 and (my_turn or open_place) then list[#list + 1] = { id = "k" .. s.time, sound = "tick" } end

  local status, hint, lit = "", "", false
  if result then
    local won = result.winner == s.players[me]
    status, lit = result.winner and (won and "YOU WIN!" or string.upper(name(them)) .. " WINS!") or "A DRAW", won
    hint = result.message or result.forfeit and "The other captain left" or won and "Their whole fleet is gone" or "This is where their ships were"
  elseif place then
    lit = open_place
    status = open_place and "HIDE YOUR SHIPS" or "WAITING FOR " .. string.upper(name(them))
    hint = early and "Cheats work when the battle starts" or open_place and "Happy with it? Tap READY" or "The battle starts in a moment"
  elseif my_turn then
    lit = true
    local again = newest and newest.kind == "shot" and newest.seat == me and not newest.big
    status = again and "HIT! GO AGAIN" or "YOUR TURN"
    hint = s.wind[me] and "Windy! Your next bomb lands one square off" or "Tap a square of the big sea to bomb it"
  else
    status, hint = string.upper(name(them)) .. "'S TURN", "Watch your small sea"
  end

  for i = #s.log, 1, -1 do effects_of(s.log[i], list, me) end
  if seat then
    for i = #s.quiet[me], 1, -1 do effects_of(s.quiet[me][i], list, me) end
  end
  if result and result.winner == s.players[me] then
    list[#list + 1] = { id = "won", fx = "text", text = "ALL SUNK!", at = { x = 7.5, y = 8 }, size = 5, color = C.gold, delay = 1300, ms = 1200 }
  end

  return { type = "column", children = {
    seats,
    { type = "sprites", cols = COLS, rows = ROWS, label = "Sea Battle", touch = false,
      each = { shape = "tile", ms = 420 }, items = items, taps = taps, effects = list },
    { type = "banner", text = status, hint = hint, mine = lit, after = after },
  } }
end

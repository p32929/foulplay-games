-- Paint War, a live fight for the floor on the clock, for two players.
--
-- Two painters never stop running and paint every tile they cross, also over
-- the other one's colour. Tap a tile and your painter runs there: first
-- sideways, then up or down. So two taps (a far corner, then home) make a loop,
-- and a closed loop fills its inside. After 75 seconds the bigger floor wins.
--
-- Paint runs out: every new tile takes one of 24 drops, your own colour gives
-- two back. In the last 10 seconds everybody runs twice as fast, with endless paint,
-- and whoever is 20 tiles behind starts them with the big roller.
--
-- Every clash, decided:
--   Both on one tile       the fuller tank paints it. The same: it is wiped clean.
--   Passing each other     nothing happens, each paints what the other left.
--   Both close a loop      each gets its own; tiles inside both stay as they are.
--   You are in their loop  it does not fill while you are in there.
--   A loop at the wall     the wall does not close a loop, only paint does.
--   No tap                 the painter rolls on and turns back at the wall, over
--                          its own paint: whoever stops playing wins no ground.
--   Dry                    the painter still drips one tile in four.
--   Touching a bomb        it is yours now, it bursts in your colour.
--   Near a big roller      you take it.
--   In front of the wave   it breaks on you: your row and the ones beside it stay.
--
-- A move is { x =, y = } from a tap on the board.

local TICK = 200
manifest = {
  tick = TICK,
  cheats = {
    glue   = { cost = 15, cooldown = 10, target = "none",
               icon = "pan_tool_rounded", description = "Glue them to the floor until they tap themselves free" },
    leak   = { cost = 15, cooldown = 10, target = "none",
               icon = "invert_colors_rounded", description = "For 2 seconds they paint in YOUR colour" },
    slugs  = { cost = 15, cooldown = 10, target = "none",
               icon = "bug_report_rounded", description = "2 slugs eat their paint for almost 6 seconds, if nobody squashes them" },
    bomb   = { cost = 20, cooldown = 10, target = "cell",
               icon = "flare_rounded", description = "A huge splat where you tap. Whoever touches it first owns it" },
    roller = { cost = 25, cooldown = 12, target = "none",
               icon = "format_paint_rounded", description = "3 tiles wide, endless paint. They can catch you and take it" },
    wave   = { super = true, target = "none",
               icon = "waves_rounded", description = "A wave of your paint, 5 rows high, across the whole floor" },
  },
}

-- ── the floor ───────────────────────────────────────────────────────────────

local W, H = 15, 15
local ALL = W * H
local READY, PLAY, RUSH = 20, 375, 50      -- ticks: before go, the match, its fast end
local STOP, POUR, COUNT = 4, 10, 15        -- after time is up: stand still, count, and done
local TANK, DROP, BACK = 96, 4, 8          -- a full tank, a tile painted, a tile of your own
local GLUE, WIGGLE, LEAK, ROLL, LOCK = 10, 4, 10, 18, 5
local GAP, LAST = 20, 25                   -- this many tiles behind: the big roller for this long in the end
local FUSE, SLUG, HIGH = 12, 28, 2         -- HIGH = rows of the wave above and below you
local DX, DY = { 0, 1, 0, -1 }, { -1, 0, 1, 0 }   -- up, right, down, left
local NONE = 48                            -- the floor is text, a letter a tile: "0" bare, "1" and "2" painted

-- A splat: a circle five tiles wide with a drop on every side.
local SPLAT = {}
for y = -3, 3 do
  for x = -3, 3 do
    local d = x * x + y * y
    if d <= 5 or d == 9 then SPLAT[#SPLAT + 1] = { x, y } end
  end
end

local function xy(c) return (c - 1) % W + 1, (c - 1) // W + 1 end
local function at(x, y) return (y - 1) * W + x end
local function inside(x, y) return x >= 1 and y >= 1 and x <= W and y <= H end
-- The smaller of two numbers.
local function least(a, b) return a < b and a or b end
local function clamp(v, lo, hi) return v < lo and lo or v > hi and hi or v end
local function far(c, d)
  local x, y = xy(c)
  local u, v = xy(d)
  return math.abs(x - u) + math.abs(y - v)
end

local function seat_of(players, uid)
  for i = 1, #players do
    if players[i] == uid then return i end
  end
  return nil
end

-- Remembers what just happened, for the screen: everything of the last three ticks.
local function event(s, kind, t)
  s.n = s.n + 1
  t = t or {}
  t.kind, t.id, t.k = kind, s.n, s.k
  s.log[#s.log + 1] = t
end

-- ── paint ───────────────────────────────────────────────────────────────────
-- Fresh paint goes down in batches, so the screen can let it spread in and dry.
-- A batch: id, s = the colour, k = the tick it is dry, l = a number a tile:
-- tile * 1000 + colour before * 100 + wait before it shows, in steps of 25 ms.

local function batch(s, seat)
  s.n = s.n + 1
  return { id = s.n, s = seat, k = s.k + 4, l = {}, late = 0 }
end

local function paint(s, g, b, c, wait)
  local was, now = g[c] - NONE, b.s
  if was == now then return false end
  g[c] = now + NONE
  if was > 0 then s.count[was] = s.count[was] - 1 end
  if now > 0 then s.count[now] = s.count[now] + 1 end
  b.l[#b.l + 1] = c * 1000 + was * 100 + wait
  if wait > b.late then b.late = wait end
  return true
end

local function done(s, b)
  if #b.l == 0 then return end
  b.k = b.k + b.late // 8
  b.late = nil
  s.wet[#s.wet + 1] = b
end

-- Every tile that `seat` has walled in: what no path along the other tiles
-- connects to the edge of the floor. Diagonal paint holds. A part with the
-- other painter in it stays open: they can run in and save it. The second
-- result is how many tiles that saved.
local function walled(g, seat, it)
  local own = seat + NONE
  local out, todo, n, seen = {}, {}, 0, 0
  local function visit(c)
    if g[c] ~= own and not out[c] then
      n, seen = n + 1, seen + 1
      out[c], todo[n] = true, c
    end
  end
  for x = 1, W do
    visit(x)
    visit(ALL - W + x)
  end
  for y = 1, H do
    visit((y - 1) * W + 1)
    visit(y * W)
  end
  local function spread()
    while n > 0 do
      local c = todo[n]
      n = n - 1
      local x = c % W
      if c > W then visit(c - W) end
      if c <= ALL - W then visit(c + W) end
      if x ~= 1 then visit(c - 1) end
      if x ~= 0 then visit(c + 1) end
    end
  end
  spread()
  local open = seen
  visit(it)
  spread()
  local saved = seen - open
  local list = {}
  for c = 1, ALL do
    if g[c] ~= own and not out[c] then list[#list + 1] = c end
  end
  return list, saved
end

-- Can new paint on this tile have closed a loop? Only when it joins paint from
-- two sides. Saves looking at the whole floor on most steps.
local function joins(g, c, seat)
  local x, y = xy(c)
  local own, before, n = seat + NONE, nil, 0
  local function look(u, v)
    local is = inside(u, v) and g[at(u, v)] == own
    if before == false and is then n = n + 1 end
    before = is
  end
  look(x, y - 1) look(x + 1, y - 1) look(x + 1, y) look(x + 1, y + 1)
  look(x, y + 1) look(x - 1, y + 1) look(x - 1, y) look(x - 1, y - 1)
  look(x, y - 1)
  return n >= 2
end

-- Fills the loops that were just closed; from[seat] = the tile that closed one.
local function fill(s, g, from)
  local lists, both = {}, {}
  for seat = 1, 2 do
    lists[seat] = {}
    if from[seat] then
      local saved
      lists[seat], saved = walled(g, seat, s.pos[3 - seat])
      -- Said once in three seconds, and not for a few tiles.
      if saved >= 5 and s.k >= s.hush then
        s.hush = s.k + 15
        event(s, "saved", { seat = 3 - seat, c = s.pos[3 - seat] })
      end
    end
    for _, c in ipairs(lists[seat]) do both[c] = (both[c] or 0) + 1 end
  end
  for seat = 1, 2 do
    if #lists[seat] > 0 then
      local b = batch(s, seat)
      for _, c in ipairs(lists[seat]) do
        if both[c] == 1 then paint(s, g, b, c, least(60, 2 + far(c, from[seat]) * 2)) end
      end
      if #b.l > 0 then event(s, "fill", { seat = seat, c = from[seat], add = #b.l }) end
      done(s, b)
    end
  end
end

-- ── a match ─────────────────────────────────────────────────────────────────

-- The lists with one place per seat are always { seat 1, seat 2 }.
--   floor   225 letters                 pos, to   tiles; to = 0: roll on
--   turn    where the painter looks, in quarter turns that keep counting, so it
--           never spins the long way round
--   glue, leak, roll, lock             ticks left (lock: the roller is safe)
--   k       ticks so far                t   ticks left in this phase
--   hush    no word about a saved loop before this tick
--   won     0 = still playing, a seat, or 3 for a draw
-- Seat 2 starts as seat 1 turned by half a turn: nobody has the better place.
function init(players)
  local g = {}
  for c = 1, ALL do g[c] = "0" end
  for y = -1, 1 do
    for x = -1, 1 do
      g[at(3 + x, 5 + y)] = "1"
      g[at(13 + x, 11 + y)] = "2"
    end
  end
  return { players = players, phase = "ready", t = READY, k = 0, n = 0, won = 0, lead = 0, swings = 0, hush = 0,
           floor = table.concat(g), count = { 9, 9 }, pos = { at(3, 5), at(13, 11) }, dir = { 2, 4 }, turn = { 0, 2 },
           to = { 0, 0 }, tank = { TANK, TANK }, dry = { false, false },
           glue = { 0, 0 }, leak = { 0, 0 }, roll = { 0, 0 }, lock = { 0, 0 },
           bombs = {}, slugs = {}, waves = {}, wet = {}, log = {} }
end

-- The tile under a tap: the bar above the floor counts as the first row.
local BAR = 2
local function tapped(a)
  if type(a.x) ~= "number" or type(a.y) ~= "number" then return nil end
  return at(clamp(a.x // 1, 1, W), clamp(a.y // 1 - BAR, 1, H))
end

function move(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not seat then return nil, "not a player" end
  local c = tapped(a)
  if not c then return nil, "tap the floor" end
  if s.phase == "count" then return s end   -- too late, no harm done
  s.to[seat] = c ~= s.pos[seat] and c or 0
  if s.glue[seat] > 0 then
    s.glue[seat] = math.max(0, s.glue[seat] - WIGGLE)
    event(s, s.glue[seat] > 0 and "wiggle" or "free", { seat = seat })
  end
  return s
end

-- One step to the next tile.
local function walk(s, seat)
  local x, y = xy(s.pos[seat])
  local d = s.dir[seat]
  if s.to[seat] > 0 then
    local u, v = xy(s.to[seat])
    if u ~= x then d = u > x and 2 or 4 elseif v ~= y then d = v > y and 3 or 1 end
  end
  if not inside(x + DX[d], y + DY[d]) then d = (d + 1) % 4 + 1 end
  s.turn[seat] = s.turn[seat] + (d - s.dir[seat] + 5) % 4 - 1
  s.dir[seat] = d
  s.pos[seat] = at(x + DX[d], y + DY[d])
  if s.pos[seat] == s.to[seat] then s.to[seat] = 0 end
end

-- What the painter covers: its tile, and one on each side with the big roller.
local function covers(s, seat)
  local x, y = xy(s.pos[seat])
  local list = { s.pos[seat] }
  if s.roll[seat] > 0 then
    local d = s.dir[seat]
    for k = -1, 1, 2 do
      local u, v = x + k * DY[d], y + k * DX[d]
      if inside(u, v) then list[#list + 1] = at(u, v) end
    end
  end
  return list
end

-- Both painters move at the same moment, then everything they touch happens.
local function step(s, g, rush)
  local old, going = { s.pos[1], s.pos[2] }, {}
  for seat = 1, 2 do
    going[seat] = s.glue[seat] == 0
    if going[seat] then walk(s, seat) end
  end

  for seat = 1, 2 do
    local it, c = 3 - seat, s.pos[seat]
    for _, b in ipairs(s.bombs) do
      if b.c == c and b.s ~= seat and s.pos[it] ~= c then
        b.s = seat
        event(s, "mine", { seat = seat, c = c })
      end
    end
  end
  for seat = 1, 2 do
    local it = 3 - seat
    if s.roll[seat] > 3 and s.lock[seat] == 0 and s.roll[it] == 0 then
      local x, y = xy(s.pos[seat])
      local u, v = xy(s.pos[it])
      if math.abs(x - u) <= 1 and math.abs(y - v) <= 1 then
        s.roll[it], s.roll[seat] = s.roll[seat], 0
        s.lock[it] = LOCK
        event(s, "grab", { seat = it, c = s.pos[it] })
        break
      end
    end
  end

  -- Which colour goes on which tile. The fuller tank wins a tile both want.
  local want, by = {}, {}
  for seat = 1, 2 do
    local color = s.leak[seat] > 0 and 3 - seat or seat
    local free = rush or s.roll[seat] > 0
    if going[seat] then
      if not free and s.leak[seat] == 0 and g[s.pos[seat]] == seat + NONE then
        s.tank[seat] = least(TANK, s.tank[seat] + BACK)
      elseif not free and s.tank[seat] < DROP then
        s.tank[seat] = s.tank[seat] + 1
      end
      local full = free and 1000 or s.tank[seat]
      if full >= DROP then
        for i, c in ipairs(covers(s, seat)) do
          if not want[c] then
            want[c], by[c] = color, full
          elseif want[c] ~= color then
            want[c] = by[c] == full and 0 or by[c] > full and want[c] or color
          end
          -- Paying for it, also when the other one wins the tile.
          if i == 1 and not free and g[c] ~= color + NONE then s.tank[seat] = s.tank[seat] - DROP end
        end
      end
      local dry = s.tank[seat] < DROP and not free
      if dry and not s.dry[seat] then event(s, "dry", { seat = seat, c = s.pos[seat] }) end
      s.dry[seat] = dry or (s.dry[seat] and not free and s.tank[seat] < DROP * 3)
    end
  end
  -- Who may have closed a loop: each colour is tried on the floor as it was, so
  -- it makes no difference which one is looked at first.
  local from, mine = {}, { covers(s, 1), covers(s, 2) }
  for color = 1, 2 do
    local tried = {}
    for seat = 1, 2 do
      for _, c in ipairs(mine[seat]) do
        if want[c] == color and g[c] ~= color + NONE then
          tried[#tried + 1] = { c, g[c] }
          g[c] = color + NONE
          if joins(g, c, color) then from[color] = c end
        end
      end
    end
    for _, o in ipairs(tried) do g[o[1]] = o[2] end
  end
  for color = 0, 2 do
    local b = batch(s, color)
    for seat = 1, 2 do
      for _, c in ipairs(mine[seat]) do
        if want[c] == color then paint(s, g, b, c, 3) end
      end
    end
    done(s, b)
  end
  if from[1] or from[2] then fill(s, g, from) end
  return old
end

-- A splash of paint around a tile, in one batch. Marks the colour in `from`.
local function splash(s, g, seat, c, shape, from)
  local x, y = xy(c)
  local b = batch(s, seat)
  for _, o in ipairs(shape) do
    if inside(x + o[1], y + o[2]) then paint(s, g, b, at(x + o[1], y + o[2]), math.abs(o[1]) + math.abs(o[2])) end
  end
  local add = #b.l
  done(s, b)
  from[seat] = c
  return add
end

local SMALL = {}
for y = -1, 1 do
  for x = -1, 1 do SMALL[#SMALL + 1] = { x, y } end
end

-- The floor counted from the seat's own corner, so both get the same slugs.
local function seen(seat, i) return seat == 1 and i or ALL + 1 - i end

-- A slug goes for the nearest paint of the other one, straight on if it can.
local function crawl(s, g, m)
  local food = 3 - m.s + NONE
  local x, y = xy(m.c)
  local best, near
  for k = 0, 3 do
    local d = (m.d - 1 + k) % 4 + 1
    local u, v = x + DX[d], y + DY[d]
    if inside(u, v) and g[at(u, v)] == food then best = d break end
  end
  if not best then
    for i = 1, ALL do
      local c = seen(m.s, i)
      if g[c] == food then
        local n = far(c, m.c)
        if n > 0 and (not near or n < near) then best, near = c, n end
      end
    end
    if not best then return end
    local u, v = xy(best)
    best = u > x and 2 or u < x and 4 or v > y and 3 or 1
  end
  m.d = best
  m.c = at(x + DX[best], y + DY[best])
end

local function eat(s, g, m)
  if g[m.c] == 3 - m.s + NONE then
    local b = batch(s, 0)
    paint(s, g, b, m.c, 6)
    done(s, b)
  end
end

-- Everything on the floor that is not a painter.
local function things(s, g, old)
  local from = {}
  for i = #s.slugs, 1, -1 do
    local m = s.slugs[i]
    local it = 3 - m.s
    local was = m.c
    m.t = m.t - 1
    if m.t % 2 == 0 then
      crawl(s, g, m)
      eat(s, g, m)
    end
    if far(s.pos[it], m.c) <= 1 or far(s.pos[it], was) == 0 then
      table.remove(s.slugs, i)
      splash(s, g, it, m.c, SMALL, from)
      event(s, "squash", { seat = it, c = m.c })
    elseif m.t <= 0 then
      table.remove(s.slugs, i)
    end
  end
  for i = #s.bombs, 1, -1 do
    local m = s.bombs[i]
    m.t = m.t - 1
    if m.t <= 0 then
      table.remove(s.bombs, i)
      local add = splash(s, g, m.s, m.c, SPLAT, from)
      event(s, "splat", { seat = m.s, c = m.c, add = add })
    end
  end
  for i = #s.waves, 1, -1 do
    local m = s.waves[i]
    local it = 3 - m.s
    local x, y = xy(s.pos[it])
    local before = m.x - (old[it] - 1) % W - 1
    m.x = m.x + m.v
    if before * (m.x - x) <= 0 and inside(m.x, 1) then
      local hit = false
      for r = y - 1, y + 1 do
        if m.rows[r - m.y + 1] == 1 then m.rows[r - m.y + 1], hit = 0, true end
      end
      if hit and not m.met then
        m.met = true
        event(s, "broke", { seat = it, c = s.pos[it] })
      end
    end
    if inside(m.x, 1) then
      local b = batch(s, m.s)
      for r = 1, #m.rows do
        if m.rows[r] == 1 and paint(s, g, b, at(m.x, m.y + r - 1), 2) then from[m.s] = at(m.x, m.y + r - 1) end
      end
      done(s, b)
    else
      table.remove(s.waves, i)
    end
  end
  if from[1] or from[2] then fill(s, g, from) end
end

function tick(s)
  if s.won ~= 0 then return nil end
  s.k = s.k + 1
  for i = #s.log, 1, -1 do
    if s.log[i].k < s.k - 2 then table.remove(s.log, i) end
  end
  for i = #s.wet, 1, -1 do
    if s.wet[i].k <= s.k then table.remove(s.wet, i) end
  end
  s.t = s.t - 1
  if s.phase == "ready" then
    if s.t <= 0 then
      s.phase, s.t = "play", PLAY
      event(s, "go")
    end
    return s
  end
  if s.phase == "count" then
    if s.t <= 0 then
      local a, b = s.count[1], s.count[2]
      s.won = a > b and 1 or b > a and 2 or 3
      event(s, "end", { seat = s.won })
    end
    return s
  end

  local g = { string.byte(s.floor, 1, -1) }
  local rush = s.t < RUSH
  if s.t == RUSH - 1 then
    -- Whoever is behind starts the last ten seconds with the big roller.
    local gap = s.count[1] - s.count[2]
    local seat = gap <= -GAP and 1 or gap >= GAP and 2 or 0
    if seat > 0 then s.roll[seat], s.lock[seat], s.roll[3 - seat] = LAST, LOCK, 0 end
    event(s, "rush", { seat = seat > 0 and seat or nil })
  end
  local old = step(s, g, rush)
  if rush then step(s, g, rush) end
  things(s, g, old)
  for _, k in ipairs({ "glue", "leak", "roll", "lock" }) do
    for seat = 1, 2 do s[k][seat] = math.max(0, s[k][seat] - 1) end
  end
  for c = 1, ALL do g[c] = string.char(g[c]) end
  s.floor = table.concat(g)

  local gap = s.count[1] - s.count[2]
  local lead = gap > 0 and 1 or gap < 0 and 2 or s.lead
  if lead ~= s.lead then
    if s.lead > 0 then
      s.swings = s.swings + 1
      event(s, "lead", { seat = lead })
    end
    s.lead = lead
  end
  if s.t <= 0 then
    s.phase, s.t = "count", COUNT
    s.bombs, s.slugs, s.waves = {}, {}, {}
    event(s, "time")
  end
  return s
end


function outcome(s)
  if s.won == 0 then return nil end
  local a, b = s.count[1], s.count[2]
  if s.won == 3 then return { draw = true, message = a .. " : " .. b .. " tiles" } end
  return { winner = s.players[s.won], message = math.max(a, b) .. " : " .. least(a, b) .. " tiles" }
end

-- ── cheats ──────────────────────────────────────────────────────────────────

-- Who cheats, or nil and why not now.
local function cheater(s, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not seat then return nil, "not a player" end
  if s.phase == "ready" then return nil, "wait for go" end
  if s.phase ~= "play" then return nil, "time is up" end
  return seat
end

function cheat_glue(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  if s.glue[3 - seat] > 0 then return nil, "they are stuck already" end
  s.glue[3 - seat] = GLUE
  event(s, "glue", { seat = seat })
  return s
end

function cheat_leak(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  if s.leak[3 - seat] > 0 then return nil, "they are leaking already" end
  s.leak[3 - seat] = LEAK
  event(s, "leak", { seat = seat })
  return s
end

-- Two slugs where the other one has paint, as far from them as it can be.
function cheat_slugs(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  if #s.slugs >= 4 then return nil, "enough slugs on the floor" end
  local it = 3 - seat
  local put = {}
  for i = 1, 2 do
    local best, top
    for k = 1, ALL do
      local c = seen(seat, k)
      if string.byte(s.floor, c) == it + NONE and c ~= put[1] then
        local d = far(c, s.pos[it])
        if put[1] then d = least(d, far(c, put[1])) end
        if d >= 3 and (not top or d > top) then best, top = c, d end
      end
    end
    if best then
      put[#put + 1] = best
      s.n = s.n + 1
      s.slugs[#s.slugs + 1] = { id = s.n, s = seat, c = best, d = 2 * seat - 1, t = SLUG }
    end
  end
  if #put == 0 then return nil, "too little paint to eat" end
  event(s, "slugs", { seat = seat, c = put[1], c2 = put[2] })
  return s
end

function cheat_bomb(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  local c = tapped(a)
  if not c then return nil, "tap where it should land" end
  if s.t <= FUSE then return nil, "too late, it would not go off" end
  if #s.bombs >= 4 then return nil, "enough bombs on the floor" end
  for _, b in ipairs(s.bombs) do
    if b.c == c then return nil, "there is a bomb already" end
  end
  s.n = s.n + 1
  s.bombs[#s.bombs + 1] = { id = s.n, s = seat, c = c, t = FUSE }
  event(s, "bomb", { seat = seat, c = c })
  return s
end

function cheat_roller(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  if s.roll[seat] > 0 then return nil, "you have the roller" end
  s.roll[seat], s.lock[seat], s.tank[seat], s.dry[seat] = ROLL, LOCK, TANK, false
  event(s, "roller", { seat = seat })
  return s
end

function cheat_wave(s, a, ctx)
  local seat, err = cheater(s, ctx)
  if not seat then return nil, err end
  local _, y = xy(s.pos[seat])
  local top = clamp(y - HIGH, 1, H - 2 * HIGH)
  local rows = {}
  for i = 1, 2 * HIGH + 1 do rows[i] = 1 end
  s.n = s.n + 1
  s.waves[#s.waves + 1] = { id = s.n, s = seat, x = seat == 1 and 0 or W + 1, v = seat == 1 and 1 or -1, y = top, rows = rows }
  event(s, "wave", { seat = seat, y = top + HIGH })
  return s
end

-- ── screen ──────────────────────────────────────────────────────────────────

local C = { mint = "#98D8C8", dark = "#121212", coral = "#FF6B6B", cell = "#33102A",
            sky = "#4FC3F7", yellow = "#FFD93D", white = "#FFFFFF", slug = "#A6E22E" }
local SEAT = { "#00F5FF", "#FF0099" }   -- paint and painters of seat 1 and 2
local BARE, EMPTY = "#33102A", "#C77BA8"

local function text(data, size, weight, color, opts)
  opts = opts or {}
  return {
    type = "text", data = data, textAlign = opts.align, maxLines = opts.lines or 1, overflow = "ellipsis",
    style = "bodyMedium",
    copyWithStyle = { fontSize = size, fontWeight = weight, color = color, fontFamily = opts.family },
  }
end

local function box(child, color, radius, border, padding)
  return { type = "container", padding = padding,
           decoration = { color = color, borderRadius = radius, border = border }, child = child }
end

local function sized(w, h, child) return { type = "sizedBox", width = w, height = h, child = child } end

local function name_of(s, ctx, seat)
  if s.players[seat] == ctx.me then return "You" end
  return ctx.names[s.players[seat]] or "Opponent"
end

local function secs(t) return math.ceil(t * TICK / 1000) end

-- What a painter is under right now: icon, word, colour, ticks left. The most
-- urgent first; the same on both screens.
local function state_of(s, seat)
  if s.phase ~= "play" then return nil end
  if s.glue[seat] > 0 then return "pan_tool_rounded", "STUCK", C.yellow, s.glue[seat] end
  if s.leak[seat] > 0 then return "invert_colors_rounded", "LEAKING", C.coral, s.leak[seat] end
  if s.roll[seat] > 0 then return "format_paint_rounded", "ROLLER", C.white, s.roll[seat] end
  return nil
end

-- Both players with their tank below the name, and the clock between them.
local function players_bar(s, ctx, me)
  local endless = s.phase == "play" and s.t <= RUSH
  local function plate(seat)
    local _, word, _, left = state_of(s, seat)
    local dry = s.dry[seat] and not endless
    local n = (endless or s.roll[seat] > 0) and TANK or s.tank[seat]
    local tank = {}
    if n > 0 then tank[1] = { type = "expanded", flex = n, child = box(sized(nil, 9), dry and C.coral or SEAT[seat], 3) } end
    if n < TANK then tank[#tank + 1] = { type = "expanded", flex = TANK - n, child = sized(nil, 9) } end
    return { seat = seat, name = word and word .. " " .. secs(left) or dry and "NO PAINT" or name_of(s, ctx, seat),
             child = box({ type = "row", children = tank }, seat == me and EMPTY or "#5E1C48", 6, { color = C.dark, width = 2 }) }
  end
  local left = s.phase == "play" and s.t or s.phase == "ready" and PLAY or 0
  local hot = s.phase == "play" and s.t <= RUSH
  return { type = "seats", me = me, items = { plate(1), plate(2) }, clock = { text = tostring(secs(left)), hot = hot } }
end

-- ── the floor on screen ─────────────────────────────────────────────────────

-- Two white eyes with a pupil each, looking right.
local function dot(left, top, w, h, color, r)
  return { type = "positioned", left = left, top = top, child = sized(w, h, box(sized(w, h), color, r or w / 2)) }
end
local function drawing(children) return { type = "fittedBox", child = sized(40, 40, { type = "stack", children = children }) } end
local EYES = drawing({ dot(18, 3, 15, 15, C.white), dot(18, 22, 15, 15, C.white), dot(25, 7, 8, 8, C.dark), dot(25, 25, 8, 8, C.dark) })
local SLUG_EYES = drawing({ dot(24, 6, 11, 11, C.white), dot(24, 23, 11, 11, C.white), dot(29, 9, 6, 6, C.dark), dot(29, 26, 6, 6, C.dark) })

-- The roller a painter pushes: the bar has the colour that comes out of it.
local function bar(color, big)
  local long = big and 40 or 19
  return drawing({ dot(29, 18, 6, 4, C.white, 1), dot(big and 31 or 30, 20 - long / 2, 9, long, C.dark, 3),
                   dot(big and 33 or 32, 22 - long / 2, 5, long - 4, color, 1) })
end
local BARS = {}
for _, color in ipairs({ SEAT[1], SEAT[2], EMPTY }) do BARS[color] = { bar(color, false), bar(color, true) } end

local function painter(s, seat, me, add)
  local x, y = xy(s.pos[seat])
  y = y + BAR
  local p, z = "p" .. seat, 100 + 10 * seat
  local rush = s.phase == "play" and s.t <= RUSH
  local dry = s.dry[seat] and s.roll[seat] == 0 and not rush
  local color = s.leak[seat] > 0 and SEAT[3 - seat] or dry and EMPTY or SEAT[seat]
  local look, big = s.turn[seat] / 4, s.roll[seat] > 0
  local jolt = s.glue[seat]
  local _, _, mark = state_of(s, seat)
  if s.glue[seat] > 0 then
    add({ id = p .. "g", x = x, y = y, z = 90, shape = "circle", size = 2.5, color = C.yellow, edge = C.dark, border = 0.05, enter = "grow", bump = jolt })
    add({ id = p .. "h", x = x + 0.5, y = y + 0.7, z = 91, shape = "circle", size = 1.3, color = C.yellow, enter = "grow" })
  end
  if s.phase == "ready" and seat == me then
    add({ id = p .. "you", x = x, y = y, z = z, shape = "ring", size = 3, color = C.white, pulse = true })
    add({ id = p .. "word", x = x, y = y + 2.1, z = z, shape = "none", size = 2.6, text = "YOU", ink = C.white })
  elseif mark then
    add({ id = p .. "ring", x = x, y = y, z = z, shape = "ring", size = 2.6, color = mark, pulse = true, enter = "grow" })
  end
  add({ id = p .. "r", x = x, y = y, z = z + 1, shape = "none", size = 3.4, rotate = look, child = BARS[color][big and 2 or 1], bump = big and 1 or 0 })
  -- White around you, dark around the other one.
  add({ id = p .. "o", x = x, y = y, z = z + 1.5, shape = "circle", size = 2.1, color = seat == me and C.white or C.dark, bump = jolt })
  add({ id = p, x = x, y = y, z = z + 2, shape = "circle", size = 1.8, color = SEAT[seat], edge = C.dark, border = 0.09, bump = jolt })
  add({ id = p .. "e", x = x, y = y, z = z + 3, shape = "none", size = 1.5, rotate = look, child = EYES })
end

-- The paint. Dry paint is drawn as few big boxes: runs of a row, joined with
-- the same run in the rows below. Wet paint lies on top, a piece a tile.
local function floor(s, add)
  local g = { string.byte(s.floor, 1, -1) }
  -- What is under the wet paint: the floor as it was before.
  for i = #s.wet, 1, -1 do
    local b = s.wet[i]
    for j = 1, #b.l do
      local v = b.l[j]
      g[v // 1000] = v % 1000 // 100 + NONE
    end
  end
  local open = {}
  local function close(r, last)
    add({ id = "r" .. r.x .. "." .. r.y .. "." .. r.w .. "." .. last .. "." .. r.s, x = r.x + (r.w - 1) / 2, y = (r.y + last) / 2 + BAR,
          w = r.w + 0.04, h = last - r.y + 1.04, color = SEAT[r.s] })
  end
  for y = 1, H do
    local now, x = {}, 1
    local row = (y - 1) * W
    while x <= W do
      local v = g[row + x]
      if v == NONE then
        x = x + 1
      else
        local from = x
        repeat x = x + 1 until x > W or g[row + x] ~= v
        local w, o = x - from, open[from]
        if o and o.w == w and o.s == v - NONE then
          now[from], open[from] = o, nil
        else
          now[from] = { x = from, y = y, w = w, s = v - NONE }
        end
      end
    end
    for x0 = 1, W do
      if open[x0] then close(open[x0], y - 1) end
    end
    open = now
  end
  for x0 = 1, W do
    if open[x0] then close(open[x0], H) end
  end
  for i = 1, #s.wet do
    local b = s.wet[i]
    local color = b.s > 0 and SEAT[b.s] or BARE
    for j = 1, #b.l do
      local v = b.l[j]
      local x, y = xy(v // 1000)
      local wait = v % 100
      add({ id = "w" .. b.id .. "." .. v // 1000, x = x, y = y + BAR, z = 10 + i, size = 1.04, radius = 0.12, color = color,
            enter = "grow", leave = "fade", delay = wait * 25 })
    end
  end
end

-- Little dots along the way you are going to run, and a ring where it ends.
local function way(s, seat, add)
  if s.to[seat] == 0 then return end
  local x, y = xy(s.pos[seat])
  local u, v = xy(s.to[seat])
  local function pellet(a, b)
    if a ~= u or b ~= v then
      add({ id = "go" .. at(a, b), x = a, y = b + BAR, z = 60, shape = "circle", size = 0.38, color = C.white, edge = C.dark, border = 0.15, enter = "none", leave = "none" })
    end
  end
  while x ~= u do
    x = x + (u > x and 1 or -1)
    pellet(x, y)
  end
  while y ~= v do
    y = y + (v > y and 1 or -1)
    pellet(x, y)
  end
  add({ id = "goal" .. s.to[seat], x = u, y = v + BAR, z = 61, shape = "ring", size = 1.2, color = C.white, pulse = true, style = "snap" })
end

local function banner(items, id, title, lines)
  local rows = { text(title, 20, "w800", C.dark, { family = "Orbitron", align = "center" }), sized(nil, 4) }
  for _, l in ipairs(lines) do rows[#rows + 1] = text(l, 17, "w700", C.dark, { align = "center" }) end
  items[#items + 1] = { id = id, x = (W + 1) / 2, y = (H + 1) / 2 + BAR, w = 14, h = 4.8, z = 200, shape = "none", style = "snap", leave = "fade",
    child = { type = "fittedBox", child = sized(330, 113, box({ type = "column", mainAxisAlignment = "center", children = rows },
      C.white, 14, { color = C.dark, width = 3 }, { left = 8, right = 8 })) } }
end

-- What the last events look, sound and feel like. Every effect has the number
-- of its event in its id, so it plays once.
local function effects_of(s, f, me, list)
  local n = 0
  local function add(e)
    n = n + 1
    e.id = "e" .. f.id .. "." .. n
    if e.fx == "text" and e.at.x then
      -- A whole word stays on the board, also next to a wall.
      local half = clamp(string.len(e.text) * e.size * 0.24, 0, W / 2)
      e.at.x = clamp(e.at.x, 0.5 + half, W + 0.5 - half)
    end
    list[#list + 1] = e
  end
  local function p(c)
    local x, y = xy(c)
    return { x = x, y = y + BAR }
  end
  -- Where a word fits on the floor: near a tile, but not on top of it.
  local function near(c)
    local x, y = xy(c)
    return { x = x, y = (y > 3 and y - 1.6 or y + 2.2) + BAR }
  end
  local k, seat, mine = f.kind, f.seat, f.seat == me
  local color = SEAT[seat]
  local body = seat and { sprite = "p" .. seat }
  local rival = seat and { sprite = "p" .. (3 - seat) }
  local middle = { x = 8, y = 6 + BAR }
  if k == "go" then
    add({ fx = "text", at = middle, text = "GO!", color = C.mint, size = 4, ms = 500 })
  elseif k == "fill" then
    local big = f.add >= 12
    add({ fx = "shockwave", at = p(f.c), size = 3, color = color, sound = mine and "coin" or "pop", buzz = mine and "light" or false })
    if f.add >= 3 then add({ fx = "text", at = near(f.c), text = (big and "FILLED! +" or "+") .. f.add, color = color, size = big and 2.4 or 1.8, delay = 80 }) end
    if big then
      add({ fx = "sparks", at = p(f.c), size = 3, count = 24, color = color, sound = "whoosh" })
      add({ fx = "shake", power = 0.35 })
    end
  elseif k == "saved" then
    add({ fx = "shockwave", at = body, size = 3, color = color, sound = "hit" })
    add({ fx = "text", at = near(f.c), text = mine and "YOU SAVED IT!" or "THEY ARE INSIDE!", color = C.white, size = 1.7, ms = 1000 })
  elseif k == "dry" then
    if mine then add({ fx = "text", at = near(f.c), text = "OUT OF PAINT!", color = C.coral, size = 1.8, ms = 900, sound = "lose", buzz = "medium" }) end
    add({ fx = "smoke", at = body, size = 1.6, color = "#FFFFFF@50" })
  elseif k == "glue" then
    add({ fx = "beam", at = body, to = rival, color = "#FFD93D", size = 1.6, ms = 300, sound = false })
    add({ fx = "burst", at = rival, color = "#FFD93D", size = 3, delay = 90, sound = "place", buzz = "medium" })
    add({ fx = "text", at = near(s.pos[3 - seat]), text = mine and "GLUED!" or "TAP TAP TAP!", color = C.yellow, size = 2.2, delay = 90, ms = mine and 800 or 1500 })
  elseif k == "wiggle" then
    add({ fx = "burst", at = body, color = "#FFD93D", size = 1.6, power = 0.5, sound = mine and "pop" or false, buzz = mine and "light" or false })
  elseif k == "free" then
    add({ fx = "burst", at = body, color = "#FFD93D", size = 3, sound = "pop", buzz = mine and "medium" or false })
  elseif k == "leak" then
    add({ fx = "beam", at = body, to = rival, color = color, size = 1.6, ms = 350, sound = "zap" })
    add({ fx = "burst", at = rival, color = color, size = 3.2, delay = 100, sound = "steal", buzz = "medium" })
    add({ fx = "text", at = near(s.pos[3 - seat]), text = mine and "THEY LEAK!" or "YOU LEAK!", color = color, size = 1.9, delay = 100, ms = 1300 })
  elseif k == "slugs" then
    for i, c in ipairs({ f.c, f.c2 }) do
      add({ fx = "burst", at = p(c), color = C.slug, size = 3, sound = i == 1 and "place" or false })
      add({ fx = "shockwave", at = p(c), color = C.slug, size = 3 })
      if i == 1 then add({ fx = "text", at = near(c), text = mine and "MUNCH MUNCH" or "SQUASH THEM!", color = C.slug, size = 1.9, ms = 1200 }) end
    end
  elseif k == "squash" then
    add({ fx = "burst", at = p(f.c), color = C.slug, size = 3, count = 40, sound = "hit", buzz = mine and "medium" or false })
    add({ fx = "text", at = near(f.c), text = "SQUISH!", color = C.slug, size = 2 })
  elseif k == "bomb" then
    add({ fx = "shockwave", at = p(f.c), color = color, size = 4, sound = "whoosh" })
    if not mine then add({ fx = "text", at = near(f.c), text = "TOUCH IT!", color = C.white, size = 1.9, ms = 1000 }) end
  elseif k == "mine" then
    add({ fx = "shockwave", at = p(f.c), color = color, size = 4, sound = "steal", buzz = "medium" })
    add({ fx = "text", at = near(f.c), text = mine and "YOURS NOW!" or "STOLEN!", color = color, size = 2.2, ms = 900 })
  elseif k == "splat" then
    add({ fx = "explode", at = p(f.c), color = color, size = 3.4 })
    add({ fx = "burst", at = p(f.c), color = color, size = 6, count = 60, sound = false })
    add({ fx = "text", at = near(f.c), text = "SPLAT! +" .. f.add, color = C.white, size = 2.4, delay = 90 })
  elseif k == "roller" or k == "grab" then
    add({ fx = "shockwave", at = body, color = color, size = 5, sound = k == "grab" and "steal" or "go", buzz = "medium" })
    add({ fx = "sparks", at = body, color = color, size = 3, count = 24 })
    if k == "grab" then
      add({ fx = "slash", at = body, color = C.white, size = 3 })
      add({ fx = "text", at = near(f.c), text = mine and "GOT IT!" or "STOLEN!", color = color, size = 1.9, ms = 1000 })
    else
      add({ fx = "text", at = near(s.pos[seat]), text = mine and "BIG ROLLER!" or "CATCH THEM!", color = color, size = 2, ms = 1000 })
    end
  elseif k == "wave" then
    add({ fx = "text", at = { x = 8, y = f.y + BAR }, text = mine and "SURF!" or "BLOCK IT!", color = color, size = 2.8, ms = 900, sound = "whoosh", buzz = "heavy" })
    add({ fx = "shake", power = 0.8 })
  elseif k == "broke" then
    add({ fx = "hit", at = p(f.c), color = C.white, size = 4 })
    add({ fx = "shockwave", at = p(f.c), color = color, size = 5 })
    add({ fx = "text", at = near(f.c), text = "BLOCKED!", color = color, size = 2.4 })
  elseif k == "lead" then
    add({ fx = "burst", at = { x = seat == 1 and 4.1 or 11.9, y = 1.3 }, color = C.yellow, size = 2.5, sound = mine and "go" or false, buzz = mine and "light" or false })
    if mine then add({ fx = "text", at = { x = 8, y = 2.6 }, text = "YOU LEAD!", color = C.yellow, size = 1.6, ms = 900 }) end
  elseif k == "rush" then
    add({ fx = "flash", color = C.yellow, power = 0.8 })
    add({ fx = "shake", power = 0.7, sound = "zap", buzz = "heavy" })
    add({ fx = "text", at = middle, text = "DOUBLE SPEED!", color = C.yellow, size = 2.6, ms = 1100 })
    add({ fx = "text", at = { x = 8, y = 8 + BAR }, text = not seat and "ENDLESS PAINT!" or mine and "YOU GET THE ROLLER!" or "STOP THE ROLLER!",
          color = seat and color or C.white, size = 2, ms = 1500, delay = 150 })
  elseif k == "time" then
    add({ fx = "stop", ms = 140 })
    add({ fx = "flash", color = C.white, power = 1 })
    add({ fx = "text", at = { x = 8, y = 8 + BAR }, text = "TIME!", color = C.white, size = 4, ms = 800, sound = "hit", buzz = "heavy" })
  elseif k == "end" and seat < 3 then
    add({ fx = "confetti", at = { x = seat == 1 and 4 or 12, y = 9 + BAR }, color = color, count = 70 })
    add({ fx = "shockwave", at = { x = seat == 1 and 4 or 12, y = 9 + BAR }, color = color, size = 9, sound = "explode", buzz = "heavy" })
  end
end

-- The bar both players pull at: each side of it is their part of the floor. The
-- pieces are longer than the board and only slide, so they glide.
local function tug(s, add, a, b)
  add({ id = "bar", x = 8, y = 1.25, w = 16, h = 2.5, z = -9, color = "#5E1C48", style = "snap" })
  add({ id = "bar0", x = 8, y = 1.25, w = 15, h = 1.5, z = -8, color = BARE, style = "snap" })
  -- Between the two cards with the numbers.
  local wide = W - 6.2
  add({ id = "bar1", x = 3.6 + a * wide / ALL - 10, y = 1.25, w = 20, h = 1.5, z = -7, color = SEAT[1] })
  add({ id = "bar2", x = W - 2.6 - b * wide / ALL + 10, y = 1.25, w = 20, h = 1.5, z = -7, color = SEAT[2] })
  add({ id = "half", x = 8, y = 1.25, w = 0.16, h = 1.5, z = -6, color = C.white, style = "snap" })
  add({ id = "n1", x = 2.05, y = 1.25, z = 2, w = 3.1, h = 1.5, radius = 0.16, color = C.white, edge = C.dark, border = 0.06, text = (a * 100 + ALL // 2) // ALL .. "%", ink = C.dark, style = "snap" })
  add({ id = "n2", x = W - 1.05, y = 1.25, z = 2, w = 3.1, h = 1.5, radius = 0.16, color = C.white, edge = C.dark, border = 0.06, text = (b * 100 + ALL // 2) // ALL .. "%", ink = C.dark, style = "snap" })
end

-- Time is up: the paint runs to both sides of the floor and is counted. Both
-- sides rise as fast, so the one with less stops first.
local function counting(s, items, add)
  local gone = s.won ~= 0 and COUNT or COUNT - s.t
  local shown = { s.count[1], s.count[2] }
  if gone <= STOP then return nil end
  local most = math.max(s.count[1], s.count[2])
  local now = (most * least(POUR, gone - STOP) + POUR - 1) // POUR
  for seat = 1, 2 do
    local n = least(now, s.count[seat])
    shown[seat] = n
    local side = seat == 1 and 1 or -1
    local edge = seat == 1 and 0.5 or W + 0.5
    local full, rest = n // H, n % H
    add({ id = "sum" .. seat, x = edge + side * (full - 10), y = 8 + BAR, w = 20, h = H, z = 20, color = SEAT[seat], enter = "none" })
    add({ id = "top" .. seat, x = edge + side * (full + 0.5), y = H + BAR + 0.5 - rest + 10, w = 1.12, h = 20, z = 19, color = SEAT[seat], enter = "none", leave = "none" })
    local won = s.won == seat
    add({ id = "score" .. seat, x = seat == 1 and 4 or 12, y = 9 + BAR, z = 30, w = won and 7 or 5.4, h = won and 5.4 or 4, radius = 0.12, text = tostring(n), edge = C.dark, border = 0.04,
          color = s.won ~= 0 and not won and s.won < 3 and "#4A1A3C" or C.white, ink = s.won ~= 0 and not won and s.won < 3 and C.white or C.dark, style = "snap" })
  end
  return shown, now <= most and gone <= STOP + POUR
end

local function board(s, ctx, me, live)
  local items = {}
  local function add(t) items[#items + 1] = t end
  local aim = ctx.arming == "bomb" and live
  local shown, pouring
  if s.phase == "count" then shown, pouring = counting(s, items, add) end

  if shown then
    tug(s, add, shown[1], shown[2])
  else
    tug(s, add, s.count[1], s.count[2])
    floor(s, add)
    if live and s.phase ~= "count" then way(s, me, add) end

    for _, b in ipairs(s.bombs) do
      local x, y = xy(b.c)
      local id = "b" .. b.id
      add({ id = id .. "a", x = x, y = y + BAR, z = 70, shape = "circle", size = 5.2, color = SEAT[b.s] .. "@40", style = "snap" })
      add({ id = id .. "r", x = x, y = y + BAR, z = 71, shape = "ring", size = 2 + 3.4 * b.t / FUSE, color = SEAT[b.s], style = "snap" })
      add({ id = id, x = x, y = y + BAR, z = 72, shape = "circle", size = 1.9, color = C.dark, edge = SEAT[b.s], border = 0.12, text = tostring(b.t // 5 + 1),
            ink = C.white, from = { x = x, y = -1 }, style = "snap", bump = b.t // 5, leave = "burst" })
    end
    for _, m in ipairs(s.slugs) do
      local x, y = xy(m.c)
      local id = "s" .. m.id
      add({ id = id .. "o", x = x, y = y + BAR, z = 79, shape = "circle", size = 2.1, color = SEAT[m.s], edge = C.dark, border = 0.08, ms = 2 * TICK })
      add({ id = id, x = x, y = y + BAR, z = 80, shape = "circle", size = 1.4, color = C.slug, edge = C.dark, border = 0.06, ms = 2 * TICK, bump = m.t // 4 })
      add({ id = id .. "e", x = x, y = y + BAR, z = 81, shape = "none", size = 1.4, rotate = (m.d - 2) / 4, ms = 2 * TICK, child = SLUG_EYES })
    end
    painter(s, 3 - me, me, add)
    painter(s, me, me, add)
    for _, m in ipairs(s.waves) do
      for r = 1, #m.rows do
        if m.rows[r] == 1 then
          local y = m.y + r - 1 + BAR
          local curl = r % 2 * 0.35
          add({ id = "v" .. m.id .. "." .. r, x = m.x - m.v * curl, y = y, z = 90, shape = "circle", size = 1.9, color = SEAT[m.s], enter = "none", leave = "burst" })
          add({ id = "f" .. m.id .. "." .. r, x = m.x + m.v * (0.6 - curl), y = y, z = 91, shape = "circle", size = 0.9, color = C.white, enter = "none", leave = "burst" })
        end
      end
    end
  end

  if s.phase == "ready" then
    if s.t > 5 then
      banner(items, "rules", "PAINT THE MOST", { "Tap where to run. Close a loop to fill it.", "Refill your paint on your own colour." })
    else
      add({ id = "ready", x = 8, y = 8 + BAR, z = 200, shape = "none", size = 7, text = "READY", ink = C.white, style = "snap", leave = "fade" })
    end
  end

  local fx = {}
  for i = 1, #s.log do effects_of(s, s.log[i], me, fx) end
  -- Words of the same moment stand below each other, never on top; three at most.
  local words, low = {}, 0
  for i = #fx, 1, -1 do
    if fx[i].text then
      if #words == 3 then table.remove(fx, i) else words[#words + 1] = fx[i] end
    end
  end
  for i = #words, 1, -1 do
    local a = words[i].at
    if a.sprite then
      local x, y = xy(s.pos[a.sprite == "p1" and 1 or 2])
      a = { x = x, y = y + BAR - 1 }
      words[i].at = a
    end
    for j = #words, i + 1, -1 do
      if math.abs(a.y - words[j].at.y) < 2.3 then a.y = words[j].at.y + 2.4 end
    end
    if a.y > low then low = a.y end
  end
  if low > H + BAR - 0.5 then
    for i = 1, #words do words[i].at.y = words[i].at.y - (low - H - BAR + 0.5) end
  end
  if s.phase == "play" and s.t <= 25 and s.t > 0 then
    local sec = secs(s.t)
    fx[#fx + 1] = { id = "sec" .. sec, fx = "text", at = { x = 8, y = 6 + BAR }, text = tostring(sec), color = C.yellow, size = 3.5, ms = 600, sound = "tick", buzz = "tick" }
  end
  if pouring then fx[#fx + 1] = { id = "pour" .. s.t, sound = "tick", buzz = "tick" } end

  return {
    type = "sprites", cols = W, rows = H + BAR, flow = TICK, clip = true,
    grid = { color = BARE, color2 = "#3B1430", gap = 0, radius = 0 },
    each = { shape = "box", radius = 0, enter = "none", leave = "none" },
    items = items, effects = fx,
    -- Aiming, only while a bomb can be thrown.
    onTap = live and (not aim or s.phase == "play" and s.t > FUSE and #s.bombs < 4) and { actionType = "move", data = { floor = true } } or nil,
    label = aim and "Tap where the bomb should land" or "Paint War floor",
  }
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s.players, ctx.me) or 1
  local live = not result and s.players[me] == ctx.me
  local _, _, mark = state_of(s, me)
  if ctx.arming == "bomb" then mark = C.coral end
  if s.phase == "play" and s.t <= RUSH then mark = mark or C.yellow end
  local frame = box(board(s, ctx, me, live), "#5E1C48", 14, mark and { color = mark, width = 4 } or nil, 8)
  return { type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch", children = {
    players_bar(s, ctx, me), sized(nil, 10), frame,
    { type = "banner", icon = "bolt_rounded", mine = true, text = "LIVE: BOTH PLAY AT ONCE", hidden = not live,
      hint = s.phase ~= "play" and s.phase ~= "ready" and "Counting the paint" or "Tap where to run. Close a loop to fill it" },
  } }
end

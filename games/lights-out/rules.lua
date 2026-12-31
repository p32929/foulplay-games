-- Lights Out, for one player: put a street to sleep before the sun is up.
--
-- Three houses, 3x3, 4x4 and 5x5 windows. Tapping a window flips its light and
-- the ones above, below and beside it. When a house is dark the street moves
-- on. Every tap brings the sun closer; when it arrives, the night is over.
--
-- A house is made by pressing random windows of a dark one, so it can always
-- be solved. The cheats keep it that way: they never just switch a light off
-- (that can make the rest impossible), they break it for good. A broken lamp
-- (2) stays dark, but its window can still be tapped for the ones around it.
--
-- There is nobody to cheat here but yourself, so the game keeps a list: stars
-- for few taps, and how many of them were not earned.

manifest = {
  cheats = {
    stone    = { cost = 15, cooldown = 2, target = "cell",
                 icon = "sports_handball_rounded", description = "Smash a lit window. That lamp never comes back on" },
    cat      = { cost = 20, cooldown = 3, target = "none",
                 icon = "pets_rounded", description = "Let the cat in. It knocks over up to 3 lamps, purely by accident" },
    bribe    = { cost = 20, cooldown = 4, target = "none",
                 icon = "wb_sunny_rounded", description = "Slip the sun a coin: it stays in bed for 8 more taps" },
    bolt     = { cost = 35, cooldown = 4, target = "cell",
                 icon = "bolt_rounded", description = "Lightning fries a whole row and column of lamps" },
    blackout = { super = true, target = "none",
                 icon = "power_off_rounded", description = "Cut the power: one single tap is left in this house" },
  },
  rewards = { meter_cheat = 34 },
}

local SIZES, PRESSES, MIN_LIT = { 3, 4, 5 }, { 3, 4, 6 }, { 4, 6, 8 }
local HOUSES = #SIZES
local NIGHT = 60      -- taps until sunrise
local BRIBE = 8
local THREE, TWO = 26, 42   -- at most this many taps for 3 and for 2 stars

local function flip(s, c)
  if s.lights[c] ~= 2 then s.lights[c] = 1 - s.lights[c] end
end

local function press(s, c)
  local z = s.size
  local r, k = (c - 1) // z, (c - 1) % z
  flip(s, c)
  if r > 0 then flip(s, c - z) end
  if r < z - 1 then flip(s, c + z) end
  if k > 0 then flip(s, c - 1) end
  if k < z - 1 then flip(s, c + 1) end
end

local function lit(s)
  local list = {}
  for c = 1, #s.lights do
    if s.lights[c] == 1 then list[#list + 1] = c end
  end
  return list
end

-- A house with its lights on. math.random is seeded by the engine: the same
-- match gets the same street.
local function build(s, house)
  s.house, s.size, s.lights = house, SIZES[house], {}
  for c = 1, s.size * s.size do s.lights[c] = 0 end
  repeat
    -- Different windows, or two presses would undo each other.
    local open = {}
    for c = 1, #s.lights do open[c] = c end
    for _ = 1, PRESSES[house] do press(s, table.remove(open, math.random(#open))) end
  until #lit(s) >= MIN_LIT[house]
end

-- Remembers what just happened, for the screen: the last three things.
local function event(s, kind, t)
  s.n = s.n + 1
  t = t or {}
  t.kind, t.id, t.house = kind, s.n, s.house
  s.log = { t, s.log[1], s.log[2] }
  return t
end

-- used = taps so far, night = taps until sunrise, crimes = cheats by name
function init(players)
  local s = { player = players[1], used = 0, night = NIGHT, broken = 0, n = 0, log = {}, asleep = false,
              crimes = { stone = 0, cat = 0, bribe = 0, bolt = 0, blackout = 0 } }
  build(s, 1)
  return s
end

-- Is this house asleep? Then on to the next one. The screen still needs the
-- dark one for a moment: `dark` is how it was left, kept with what did it.
local function check(s, e)
  if #lit(s) > 0 then return end
  if s.house == HOUSES then
    s.asleep = true
    return
  end
  e.next = true
  e.dark = s.lights
  build(s, s.house + 1)
end

local function valid(s, c)
  return type(c) == "number" and c >= 1 and c <= #s.lights and c == math.floor(c)
end

function move(s, a, ctx)
  if ctx.uid ~= s.player then return nil, "not your game" end
  if not valid(s, a.cell) then return nil, "tap a window" end
  press(s, a.cell)
  s.used = s.used + 1
  check(s, event(s, "press", { cell = a.cell }))
  return s
end

local function crime_count(s)
  local n = 0
  for _, k in ipairs({ "stone", "cat", "bribe", "bolt", "blackout" }) do n = n + s.crimes[k] end
  return n
end

local function stars(s) return s.used <= THREE and 3 or s.used <= TWO and 2 or 1 end

local function rank(n)
  return n == 0 and "Good citizen" or n <= 2 and "Slippery fingers" or n <= 5 and "Wanted" or "Public enemy"
end

-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.used end

function outcome(s)
  local n = crime_count(s)
  if s.asleep then
    local k = stars(s)
    local got = k .. (k == 1 and " star" or " stars")
    local bill = n == 0 and "all earned. Good citizen!"
      or (n >= k and "all stolen" or n .. " stolen") .. ". Rank: " .. rank(n) .. (s.broken > 0 and ". Broken lamps: " .. s.broken or "")
    return { winner = s.player, score = k, message = got .. ", " .. bill }
  end
  if s.used >= s.night then
    return { loser = s.player, score = 0,
             message = n == 0 and "The sun is up. Honest, but too slow" or "The sun is up, and it saw everything" }
  end
  return nil
end

-- ── cheats ──────────────────────────────────────────────────────────────────

local function smash(s, c)
  if s.lights[c] == 2 then return false end
  s.lights[c] = 2
  s.broken = s.broken + 1
  return true
end

local function guilty(s, name, ctx)
  if ctx.uid ~= s.player then return "not your game" end
  s.crimes[name] = s.crimes[name] + 1
  return nil
end

-- Why this cheat cannot hit window `c`, or nil. The screen offers the others.
local function wrong_window(s, cheat, c)
  if not valid(s, c) then return "pick a window" end
  if cheat == "stone" then return s.lights[c] ~= 1 and "nobody is awake there" or nil end
  local z = s.size
  for i = 1, #s.lights do
    if s.lights[i] == 1 and ((i - 1) // z == (c - 1) // z or (i - 1) % z == (c - 1) % z) then return nil end
  end
  return "no light to hit there"
end

function cheat_stone(s, a, ctx)
  local why = wrong_window(s, "stone", a.cell) or guilty(s, "stone", ctx)
  if why then return nil, why end
  local e = event(s, "stone", { cell = a.cell })
  smash(s, a.cell)
  check(s, e)
  return s
end

function cheat_cat(s, a, ctx)
  local why = guilty(s, "cat", ctx)
  if why then return nil, why end
  local open, cells = lit(s), {}
  for i = 1, 3 do
    if #open == 0 then break end
    cells[i] = table.remove(open, math.random(#open))
    smash(s, cells[i])
  end
  -- The cat takes the shortest way: from the left to the right.
  table.sort(cells, function(x, y)
    local a1, b1 = (x - 1) % s.size, (y - 1) % s.size
    return a1 < b1 or (a1 == b1 and x < y)
  end)
  check(s, event(s, "cat", { cells = cells }))
  return s
end

function cheat_bribe(s, a, ctx)
  local why = guilty(s, "bribe", ctx)
  if why then return nil, why end
  s.night = s.night + BRIBE
  event(s, "bribe")
  return s
end

function cheat_bolt(s, a, ctx)
  local why = wrong_window(s, "bolt", a.cell) or guilty(s, "bolt", ctx)
  if why then return nil, why end
  local z, cells, was = s.size, {}, {}
  local e = event(s, "bolt", { cell = a.cell })
  for i = 1, #s.lights do
    if (i - 1) // z == (a.cell - 1) // z or (i - 1) % z == (a.cell - 1) % z then
      if s.lights[i] == 1 then was[#was + 1] = i end
      if smash(s, i) then cells[#cells + 1] = i end
    end
  end
  e.cells, e.was = cells, was
  check(s, e)
  return s
end

-- Everything off. Then one window is pressed, so one tap finishes the house.
function cheat_blackout(s, a, ctx)
  local why = guilty(s, "blackout", ctx)
  if why then return nil, why end
  for c = 1, #s.lights do
    if s.lights[c] == 1 then s.lights[c] = 0 end
  end
  local open = {}
  for c = 1, #s.lights do
    press(s, c)
    if #lit(s) > 0 then open[#open + 1] = c end
    press(s, c)
  end
  local e = event(s, "blackout")
  if #open > 0 then press(s, open[math.random(#open)]) end
  check(s, e)
  return s
end

-- ── screen ──────────────────────────────────────────────────────────────────

local C = {
  ink = "#121212", table = "#5E1C48", cell = "#33102A", dim = "#4A1A3C", stone = "#A34A80", back = "#C77BA8", white = "#FFFFFF",
  on = "#FFD93D", mint = "#98D8C8", coral = "#FF6B6B", sky = "#4FC3F7",
}

local function icon(name, size, color) return { type = "icon", icon = name, size = size, color = color } end

local COLS, ROWS = 12, 13
-- Who is still awake behind the window.
local AWAKE = { "person_rounded", "music_note_rounded", "pets_rounded", "tv_rounded", "menu_book_rounded", "local_cafe_rounded", "sports_esports_rounded" }

local function place(size, c)
  local p = 10.4 / size
  return 1.3 + ((c - 1) % size + 0.5) * p, 2.75 + ((c - 1) // size + 0.5) * p, p
end

-- When each lamp of a cheat goes out, in ms: { [cell] = ms }, and the last one.
local STEP = 300
local function hits(e)
  local at, land = {}, 0
  local function hit(c, ms)
    at[c] = ms
    if ms > land then land = ms end
  end
  if e.kind == "stone" then hit(e.cell, 300) end
  if e.kind == "cat" then for i, c in ipairs(e.cells) do hit(c, i * STEP) end end
  if e.kind == "bolt" then for i, c in ipairs(e.was or {}) do hit(c, 160 + i * 40) end end
  return at, land
end

-- What house `h` looks like, moved `dx` cells to the side.
local function house(s, h, lights, dx, more, items)
  local size = SIZES[h]
  local function add(t)
    t.x = t.x + dx
    t.ms, t.delay = more.ms, more.delay
    if t.fresh and dx ~= 0 then t.from = { x = t.x - dx, y = t.y } end
    t.fresh = nil
    if more.arrive then t.from = { x = t.x + 14, y = t.y } end
    items[#items + 1] = t
  end
  local p = "h" .. h
  add({ id = p .. "w", x = 6.5, y = 7.95, w = 11.3, h = 11, z = -3, shape = "box", radius = 0.04, color = C.stone, edge = C.ink, border = 0.008, enter = "none", leave = "none" })
  add({ id = p .. "r", x = 6.5, y = 2.42, w = 11.9, h = 0.56, z = -2, shape = "box", radius = 0.3, color = C.back, edge = C.ink, border = 0.13, enter = "none", leave = "none" })
  for c = 1, #lights do
    local x, y, pitch = place(size, c)
    local broken = lights[c] == 2
    local hit = more.hits and more.hits[c]
    if hit then
      -- Its light burns until the blow lands, and hides the cracks till then.
      items[#items + 1] = { id = p .. "p" .. c, x = x, y = y, size = 0.1, opacity = 0, z = 5, shape = "box", radius = 0.1, color = C.on,
                            icon = AWAKE[(c * 3 + h) % #AWAKE + 1], ink = C.ink, edge = C.ink, border = 0.035, delay = hit, leave = "none" }
    end
    add({ id = p .. "f" .. c, x = x, y = y, size = pitch * 0.88, z = 0, shape = "box", radius = 0.12,
          color = broken and C.ink or C.cell, edge = C.ink, border = 0.035, enter = "none", leave = "none",
          bump = more.bumps and more.bumps[c] or nil })
    if broken then
      -- A hole with cracks around it.
      for k = 1, 3 do
        add({ id = p .. "k" .. c .. k, x = x, y = y, w = pitch * 0.72, h = pitch * 0.035, z = 2, shape = "box", radius = 0, rotate = 0.07 + k / 6 + (c % 5) * 0.03,
              color = "#A7E1FB", enter = "none", leave = "none", fresh = true })
      end
      add({ id = p .. "o" .. c, x = x, y = y, size = pitch * 0.3, z = 3, shape = "hex", rotate = c * 0.13, color = "#000000", enter = "none", leave = "none", fresh = true })
    end
  end
end

local function effects_of(s, f, result, list)
  local n = 0
  local function add(e)
    n = n + 1
    e.id = "e" .. f.id .. "." .. n
    list[#list + 1] = e
  end
  local size = SIZES[f.house]
  local function at(c)
    local x, y = place(size, c)
    return { x = x, y = y }
  end
  local unit = 10.4 / size
  local k = f.kind
  if k == "press" then
    add({ fx = "shockwave", at = at(f.cell), size = unit * 1.1, color = C.on, sound = "place", buzz = "light", power = 0.7 })
  elseif k == "stone" then
    add({ sound = "whoosh" })
    add({ fx = "hit", at = at(f.cell), delay = 300, size = unit, color = "#A7E1FB" })
    add({ fx = "sparks", at = at(f.cell), delay = 300, size = unit, count = 26, color = "#A7E1FB", sound = "freeze" })
    add({ fx = "text", at = at(f.cell), delay = 320, text = "CRASH!", size = 2, color = C.white })
  elseif k == "cat" then
    for i, c in ipairs(f.cells) do
      add({ fx = "burst", at = at(c), delay = i * STEP - 10, size = unit * 1.1, color = C.on, sound = i == 1 and "hit" or "place", buzz = "medium" })
    end
    if not f.next and not s.asleep then add({ fx = "text", at = { x = 6.5, y = 7.9 }, delay = #f.cells * STEP + 150, text = "MEOW.", size = 2.2, color = C.white }) end
  elseif k == "bribe" then
    add({ fx = "coins", at = { anchor = "coins" }, to = { sprite = "sun" }, count = 10, size = 1.4 })
    add({ fx = "text", at = { x = 6.5, y = 3.6 }, delay = 500, text = "+" .. BRIBE .. " TAPS", size = 1.9, color = C.on })
    add({ fx = "text", at = { x = 10, y = 2 }, delay = 900, text = "ZZZ...", size = 1.3, color = C.white, ms = 900, sound = false })
  elseif k == "bolt" then
    local p = at(f.cell)
    add({ fx = "lightning", at = { x = p.x, y = 0.2 }, to = p, size = 3, ms = 420, color = C.sky, sound = "explode", buzz = "heavy" })
    add({ fx = "flash", color = "#A7E1FB", power = 0.7 })
    add({ fx = "shake", power = 0.9 })
    add({ fx = "beam", at = { x = 1.4, y = p.y }, to = { x = 11.6, y = p.y }, delay = 90, size = 2, color = C.sky, ms = 420 })
    add({ fx = "beam", at = { x = p.x, y = 2.8 }, to = { x = p.x, y = 13.1 }, delay = 90, size = 2, color = C.sky, ms = 420, sound = false })
    for i, c in ipairs(f.cells or {}) do add({ fx = "sparks", at = at(c), delay = 160 + i * 40, size = unit, count = 8, color = C.sky }) end
  elseif k == "blackout" then
    add({ fx = "flash", color = "#000000", power = 1, sound = "zap", buzz = "heavy" })
    add({ fx = "shockwave", at = { x = 6.5, y = 7.9 }, size = 11, color = C.sky })
    if not f.next then add({ fx = "text", at = { x = 6.5, y = 7.9 }, delay = 250, text = "ONE TAP LEFT", size = 2, color = C.white, ms = 1100 }) end
  end
  local _, land = hits(f)
  if f.next then
    add({ fx = "text", at = { x = 6.5, y = 7.9 }, delay = land + 120, text = "GOOD NIGHT!", size = 2.2, color = C.mint, ms = 700, sound = "coin", buzz = "medium" })
    add({ sound = "whoosh", delay = land + 750 })
  end
  if result and s.asleep then
    add({ fx = "slow", ms = 300, delay = land })
    for i = 1, 6 do
      add({ fx = "confetti", at = { x = i * 1.9 - 0.3, y = 5 + (i % 2) * 4 }, delay = land + 250 + i * 110, size = 2.5, count = 16, sound = "coin" })
    end
    add({ fx = "text", at = { x = 6.5, y = 7.9 }, delay = land + 300, text = "ALL ASLEEP", size = 2.4, color = C.mint, ms = 1300 })
  elseif result then
    add({ fx = "glow", at = { sprite = "sun" }, size = 9, ms = 1500, color = C.on })
    add({ fx = "flash", color = "#FFEC9E", power = 0.7, delay = 250 })
    add({ fx = "text", at = { x = 6.5, y = 7.9 }, delay = 300, text = "GOOD MORNING!", size = 1.8, color = C.on, ms = 1300 })
  end
end

local function board(s, result, cheat)
  local items, taps, fx = {}, {}, {}
  local function add(t) items[#items + 1] = t end
  local last = s.log[1] or { kind = "none", id = 0 }
  local size = s.size

  -- The sky, and the sun coming for the moon. The night stays dark: the stars
  -- fade and a thin line of light grows on the horizon.
  local part = s.used / s.night
  if part > 1 or (result and not s.asleep) then part = 1 end
  add({ id = "sky", x = 6.5, y = 1.4, w = 12, h = 1.9, z = -20, shape = "box", radius = 0.2, color = C.cell, enter = "none" })
  add({ id = "dawn", x = 6.5, y = 2.08, w = 11.2, h = 0.16, z = -18, shape = "box", radius = 0.5, color = C.on, opacity = part, ms = 420, enter = "none" })
  for i = 1, 6 do
    add({ id = "st" .. i, x = i * 1.9 - 0.4, y = 0.9 + (i * 7 % 5) * 0.2, size = 0.2, z = -19, color = C.white, opacity = 0.8 - part * 0.7, enter = "none" })
  end
  add({ id = "moon", x = 1.5, y = 1.35, size = 1.35, z = -10, icon = "bedtime_rounded", ink = "#FFFFFF", enter = "none" })
  add({ id = "sun", x = 11.4 - 8.8 * part, y = 1.45 - 0.2 * part, size = 1.5 + part * 0.5, z = -9, icon = "wb_sunny_rounded", ink = C.on,
        ms = 420, pulse = part >= 0.75, bump = last.kind == "bribe" and last.id or nil })

  -- The street moves on: the dark house leaves, the next one comes.
  local at, land = hits(last)
  local go = land + 750
  if last.next then
    house(s, last.house, last.dark, -14, { ms = 620, delay = go, hits = at }, items)
  end
  -- Something else can happen before it has left: it still slides out in peace.
  for i = 2, 3 do
    local e = s.log[i]
    if e and e.next then house(s, e.house, e.dark, -14, {}, items) end
  end
  local bumps = {}
  if last.kind == "press" and not last.next then bumps[last.cell] = last.id end
  house(s, s.house, s.lights, 0, last.next and { arrive = true, ms = 620, delay = go } or { bumps = bumps, hits = at }, items)

  for c = 1, #s.lights do
    local x, y, pitch = place(size, c)
    local target = cheat and not wrong_window(s, cheat, c)
    if s.lights[c] == 1 then
      -- The light swells as the ripple of the tap reaches it.
      local wait = 0
      if last.kind == "press" and not last.next and last.cell ~= c then wait = 90 end
      add({ id = "h" .. s.house .. "p" .. c, x = x, y = y, size = pitch * 0.88, z = 5, shape = "box", radius = 0.12, color = C.on, edge = C.ink, border = 0.035,
            icon = AWAKE[(c * 3 + s.house) % #AWAKE + 1], ink = C.ink, from = last.next and { x = x + 14, y = y } or nil,
            ms = last.next and 620 or nil, delay = last.next and go or last.kind == "blackout" and 350 or wait })
    end
    if target then
      add({ id = "t" .. c, x = x, y = y, size = pitch * 0.92, z = 8, shape = "box", radius = 0.14, color = "#00000000", edge = C.coral, border = 0.08, pulse = true })
    end
    if not result and (target or not cheat) then
      taps[#taps + 1] = { x = x, y = y, w = pitch, h = pitch, onTap = { actionType = "move", data = { cell = c } } }
    end
  end

  for i = #s.log, 1, -1 do
    local e = s.log[i]
    if i == 1 and e.kind == "stone" then
      -- The stone, on its way in; it is gone in the hole.
      local x, y, pitch = place(SIZES[e.house], e.cell)
      add({ id = "stone" .. e.id, x = x, y = y, from = { x = 6.5, y = 15 }, arc = 1.2, ms = 300, z = 2.5, size = pitch * 0.24, shape = "hex", color = C.white, edge = C.ink, border = 0.1 })
    elseif i == 1 and e.kind == "cat" and #e.cells > 0 then
      local way = {}
      for k, c in ipairs(e.cells) do
        local x, y = place(SIZES[e.house], c)
        way[k] = { x = x, y = y }
      end
      add({ id = "cat" .. e.id, x = 15, y = way[#way].y + 1, from = { x = -1.5, y = way[1].y + 1 }, path = way, ms = STEP * (#way + 1), z = 30, size = 2.3,
            shape = "circle", color = C.ink, edge = C.white, border = 0.06, icon = "pets_rounded", ink = C.white, leave = "none" })
    end
    effects_of(s, e, i == 1 and result, fx)
  end
  return { type = "sprites", cols = COLS, rows = ROWS, clip = true, items = items, taps = taps, effects = fx, label = "A house at night" }
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local cheat = not result and ctx.arming and manifest.cheats[ctx.arming] and ctx.arming or nil
  local left = s.night - s.used
  local n = crime_count(s)

  -- The stars still to be had. The ones that are not honest hang crooked.
  local pics, have = {}, stars(s)
  for i = 1, 3 do
    local stolen = i > 3 - n
    pics[i] = { type = "motion", ms = 300, rotate = i <= have and stolen and 0.07 or 0, scale = i <= have and 1 or 0.7, opacity = i <= have and 1 or 0.25,
                child = icon("star_rounded", 26, i <= have and (stolen and C.coral or C.on) or C.white) }
  end
  local hot = not result and left <= 8
  local status = result and (s.asleep and "ALL ASLEEP" or "GOOD MORNING!") or left .. (left == 1 and " TAP" or " TAPS") .. " TO SUNRISE"
  local hint = n == 0 and "Tap a window: it and its neighbours flip" or "Crimes: " .. n .. ". Rank: " .. rank(n)
  return {
    type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch",
    children = {
      { type = "seats", items = { { seat = 1, name = "House " .. s.house .. " of " .. HOUSES, icon = "touch_app_rounded", value = tostring(left),
        child = { type = "padding", padding = { left = 12 }, child = { type = "row", mainAxisSize = "min", children = pics } } } } },
      { type = "container", padding = 8,
        decoration = { color = C.table, borderRadius = 14, border = { color = cheat and C.coral or C.table, width = 4 } },
        child = board(s, result, cheat) },
      { type = "banner", icon = (hot or result and not s.asleep) and "wb_sunny_rounded" or "bedtime_rounded", mine = not result or s.asleep, hidden = cheat ~= nil,
        text = status, hint = hint },
    },
  }
end

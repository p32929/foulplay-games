-- Hello Colors, a live game for two players.
--
-- HELLO WORLD starts with every letter in a different colour. Both players tap
-- whenever they like, there are no turns: a tapped letter takes the colour of
-- a random other letter. Whoever's tap (or cheat) makes all ten letters the
-- same colour wins.
--
-- The word is restless: now and then a tap also makes a random other letter
-- jump to a new colour. At first every tap does; the gap grows by one tap for
-- every CALM taps played, so a match lasts a while and still always ends.
-- After LAST taps (a cheat counts as CRIME taps) comes the last stretch: no more jumps, and a tapped letter
-- always takes the most common colour. Shake and freeze hit one letter only
-- and backfire lasts two taps, so every match ends.
--
-- Nothing runs between taps, so everything that wears off is counted in taps.
-- Cooldowns count everybody's taps, about four a second when both play.
--
-- The cheats, and what the other one can do about them:
--   splat     a letter and the ones beside it take the most common colour
--   virus     a sick letter counts as any colour, for its owner only. It
--             spreads with every SPREAD taps of the other player, who heals a
--             letter by tapping it. A letter is sick for one player at a time.
--             The owner's word can be finished by anybody's tap; when one tap
--             finishes it for both, whoever tapped wins.
--   freeze    ice on up to three wrong letters, for the other player only:
--             each of their taps cracks it, the third one breaks it. The other
--             letters stay open, and no tap is ever lost to a message.
--   backfire  their next taps do the opposite: the letter takes a wrong colour
--   shake     three letters fall into new colours: the way to stop a win
--   flood     all but two letters match, and those two are iced for the other

manifest = {
  cheats = {
    virus    = { cost = 20, cooldown = 30, target = "cell",
                 icon = "coronavirus_rounded", description = "A sick letter counts as any colour for you. It spreads!" },
    backfire = { cost = 20, cooldown = 30, target = "none",
                 icon = "u_turn_left_rounded", description = "Their next 5 taps do the opposite: wrong colours only" },
    freeze   = { cost = 25, cooldown = 35, target = "none",
                 icon = "ac_unit_rounded", description = "Ice on 3 wrong letters: they must smash it first" },
    shake    = { cost = 25, cooldown = 35, target = "none",
                 icon = "vibration_rounded", description = "About to lose? Shake three letters into new colours" },
    splat    = { cost = 30, cooldown = 40, target = "cell",
                 icon = "format_paint_rounded", description = "Paint bomb: a letter and its neighbours match at once" },
    flood    = { super = true, target = "none",
                 icon = "water_rounded", description = "All letters match but two, and those are frozen for them" },
  },
}

local ICE = 3            -- taps to break the ice on a letter
local BACKFIRE = 5
local SPREAD, SICK = 3, 3 -- the rival's taps until the virus spreads, most sick letters of one owner
local CALM = 40
local LAST, CRIME = 160, 8 -- a cheat brings the last stretch as much closer as this many taps
local WORD = { "H", "E", "L", "L", "O", "W", "O", "R", "L", "D" }
local N = #WORD
local PALETTE = { "#FF6B6B", "#FFD93D", "#98D8C8", "#4FC3F7", "#B388FF", "#A6E22E" }

local function seat_of(players, uid)
  for i = 1, #players do
    if players[i] == uid then return i end
  end
  return nil
end

local function valid_cell(c)
  return type(c) == "number" and c >= 1 and c <= N and c == math.floor(c)
end

-- Is the word finished for this seat? Its own sick letters fit any colour,
-- the other one's fit none.
local function done_for(s, seat)
  local color
  for c = 1, N do
    if s.sick[c] ~= seat then
      if s.sick[c] ~= 0 or (color and s.colors[c] ~= color) then return false end
      color = s.colors[c]
    end
  end
  return true
end

-- The seat that has won, or nil. Whoever acted last goes first.
local function finished(s)
  if s.last == 0 then return nil end
  if done_for(s, s.last) then return s.last end
  if done_for(s, 3 - s.last) then return 3 - s.last end
  return nil
end

-- Is this the last stretch? s.n counts taps and cheats together.
local function late(s) return s.taps + (s.n - s.taps) * CRIME >= LAST end

-- The most common colour, and how many letters have it.
local function top_color(s)
  local count, best, best_n = {}, s.colors[1], 0
  for c = 1, N do
    local k = s.colors[c]
    count[k] = (count[k] or 0) + 1
    if count[k] > best_n or (count[k] == best_n and k < best) then best, best_n = k, count[k] end
  end
  return best, best_n
end

-- A tapped letter copies a random other letter whose colour differs from its
-- own; in the last stretch it takes the most common colour.
local function recolour(s, c)
  if late(s) then
    s.colors[c] = top_color(s)
    return
  end
  local pool = {}
  for i = 1, N do
    if i ~= c and s.colors[i] ~= s.colors[c] then pool[#pool + 1] = s.colors[i] end
  end
  if #pool > 0 then s.colors[c] = pool[math.random(#pool)] end
end

-- Puts a letter in a new random colour, never the most common one.
local function jump(s, c)
  local top, k = top_color(s)
  repeat k = math.random(#PALETTE) until k ~= s.colors[c] and k ~= top
  s.colors[c] = k
end

-- Remembers what just happened, for the screen: the last three things on the
-- board, and for every letter its own last one, so the other player's next tap
-- never cuts this one's animation short. order = its place in a wave.
local function event(s, kind, seat, cells)
  local e = { id = s.n, kind = kind, seat = seat, cells = cells or {} }
  s.log = { e, s.log[1], s.log[2] }
  return e
end
local function mark(s, c, kind, seat, order)
  s.marks[c] = { id = s.n, kind = kind, seat = seat, order = order or 0 }
end

-- The lists with one place per seat are always { seat 1, seat 2 }:
--   ice     per letter, the taps this seat needs to break it, 0 = none
--   wrong   how many more taps of this seat backfire
--   at      the letter this seat touched last, 0 = none
--   tapped  taps of this seat, for the virus of the other one
-- sick has one place per letter: the seat it is sick for, 0 = healthy
function init(players)
  local s = { players = players, colors = {}, marks = {}, sick = {}, ice = { {}, {} }, wrong = { 0, 0 },
              at = { 0, 0 }, tapped = { 0, 0 }, last = 0, n = 0, taps = 0, jump_at = 1, log = {} }
  for c = 1, N do
    s.colors[c] = ((c - 1) % #PALETTE) + 1
    s.sick[c], s.ice[1][c], s.ice[2][c] = 0, 0, 0
    mark(s, c, "none", 0)
  end
  -- Shuffle so every match starts differently (math.random is engine-seeded).
  for i = N, 2, -1 do
    local j = math.random(i)
    s.colors[i], s.colors[j] = s.colors[j], s.colors[i]
  end
  return s
end

local function sick_of(s, seat)
  local list = {}
  for c = 1, N do
    if s.sick[c] == seat then list[#list + 1] = c end
  end
  return list
end

-- The virus of `owner` jumps from a sick letter to a healthy one beside it.
local function spread(s, owner)
  local list = sick_of(s, owner)
  if #list == 0 or #list >= SICK then return nil end
  local open = {}
  for _, c in ipairs(list) do
    for _, d in ipairs({ c % 5 ~= 1 and c - 1 or 0, c % 5 ~= 0 and c + 1 or 0, c <= 5 and c + 5 or c - 5 }) do
      if d > 0 and s.sick[d] == 0 then open[#open + 1] = { d, c } end
    end
  end
  if #open == 0 then return nil end
  local hit = open[math.random(#open)]
  s.sick[hit[1]] = owner
  return hit[1], hit[2]
end

function move(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if not valid_cell(a.cell) then return nil, "tap a letter" end
  local c = a.cell
  if s.sick[c] == seat then return nil, "your virus lives there" end

  s.n = s.n + 1
  s.taps = s.taps + 1
  s.tapped[seat] = s.tapped[seat] + 1
  s.last = seat
  s.at[seat] = c

  local e
  if s.ice[seat][c] > 0 then
    -- The tap cracks the ice; the letter under it stays as it is.
    s.ice[seat][c] = s.ice[seat][c] - 1
    e = event(s, "crack", seat, { c })
    mark(s, c, "crack", seat)
    return s
  end

  local wrong, healed = s.wrong[seat] > 0, s.sick[c] ~= 0
  s.sick[c] = 0
  if wrong then
    s.wrong[seat] = s.wrong[seat] - 1
    jump(s, c)
  else
    recolour(s, c)
  end
  e = event(s, wrong and "wrong" or healed and "heal" or "tap", seat, { c })
  mark(s, c, "tap", seat)
  if finished(s) then return s end

  if not late(s) then
    if s.tapped[seat] % SPREAD == 0 then
      local d, from = spread(s, 3 - seat)
      if d then
        e.sick, e.from = d, from
        mark(s, d, "sick", 3 - seat)
        if finished(s) then return s end
      end
    end
    if s.taps >= s.jump_at then
      s.jump_at = s.taps + 1 + s.taps // CALM
      local d = math.random(N - 1)
      if d >= c then d = d + 1 end
      jump(s, d)
      e.jump = d
      mark(s, d, "jump", 0)
    end
  end
  return s
end

function outcome(s)
  local seat = finished(s)
  if not seat then return nil end
  return { winner = s.players[seat], message = #sick_of(s, seat) > 0 and "The winning word had a sick letter" or "One word, one colour" }
end

-- ── cheats ──────────────────────────────────────────────────────────────────

-- The letter and the ones beside it in its word.
local function around(c)
  local list = { c }
  if c % 5 ~= 1 then list[#list + 1] = c - 1 end
  if c % 5 ~= 0 then list[#list + 1] = c + 1 end
  return list
end

-- Why this cheat cannot hit letter `c`, or nil. The screen offers the others.
local function wrong_letter(s, cheat, c, seat)
  if not valid_cell(c) then return "pick a letter" end
  if cheat == "virus" then
    if s.sick[c] == seat then return "already sick" end
    if #sick_of(s, seat) >= SICK then return "sick enough" end
    return nil
  end
  local top = top_color(s)
  for _, d in ipairs(around(c)) do
    if s.colors[d] ~= top or s.sick[d] == 3 - seat then return nil end
  end
  return "those letters already match"
end

function cheat_splat(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  local why = wrong_letter(s, "splat", a.cell, seat)
  if why then return nil, why end
  s.n = s.n + 1
  s.last, s.at[seat] = seat, a.cell
  local top, cells = top_color(s), around(a.cell)
  for i, c in ipairs(cells) do
    s.colors[c] = top
    if s.sick[c] == 3 - seat then s.sick[c] = 0 end
    mark(s, c, "splat", seat, i - 1)
  end
  event(s, "splat", seat, cells)
  return s
end

function cheat_virus(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  local why = wrong_letter(s, "virus", a.cell, seat)
  if why then return nil, why end
  s.n = s.n + 1
  s.last, s.at[seat] = seat, a.cell
  s.sick[a.cell] = seat
  mark(s, a.cell, "sick", seat)
  event(s, "virus", seat, { a.cell })
  return s
end

function cheat_freeze(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  local them, top, open = 3 - seat, top_color(s), {}
  for c = 1, N do
    if s.colors[c] ~= top and s.ice[them][c] == 0 then open[#open + 1] = c end
  end
  if #open == 0 then return nil, "every wrong letter is frozen" end
  s.n = s.n + 1
  local cells = {}
  for i = 1, late(s) and 1 or 3 do
    if #open == 0 then break end
    local c = table.remove(open, math.random(#open))
    s.ice[them][c] = ICE
    cells[i] = c
    mark(s, c, "freeze", seat, i - 1)
  end
  event(s, "freeze", seat, cells)
  return s
end

function cheat_backfire(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if s.wrong[3 - seat] > 0 then return nil, "they are still upside down" end
  s.n = s.n + 1
  s.wrong[3 - seat] = late(s) and 2 or BACKFIRE
  event(s, "backfire", seat)
  return s
end

function cheat_shake(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  s.n = s.n + 1
  s.last = seat
  local open, cells = {}, {}
  for c = 1, N do open[c] = c end
  for i = 1, late(s) and 1 or 3 do
    cells[i] = table.remove(open, math.random(#open))
    jump(s, cells[i])
    mark(s, cells[i], "shake", seat, i - 1)
  end
  event(s, "shake", seat, cells)
  return s
end

-- Two taps from the end, for both: only the ice gives the cheater a start.
function cheat_flood(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  s.n = s.n + 1
  s.last = seat
  local top, them, open = top_color(s), 3 - seat, {}
  for c = 1, N do
    s.colors[c], s.sick[c], s.ice[1][c], s.ice[2][c] = top, 0, 0, 0
    mark(s, c, "flood", seat, c - 1)
    open[c] = c
  end
  s.wrong[seat] = 0
  local cells = {}
  for i = 1, 2 do
    local c = table.remove(open, math.random(#open))
    jump(s, c)
    s.ice[them][c] = ICE
    cells[i] = c
    mark(s, c, "freeze", seat, 10)
  end
  event(s, "flood", seat, cells)
  return s
end

-- ── screen ──────────────────────────────────────────────────────────────────

local C = { ink = "#121212", table = "#5E1C48", cell = "#33102A", dim = "#4A1A3C", white = "#FFFFFF",
            mint = "#98D8C8", coral = "#FF6B6B", sky = "#4FC3F7", yellow = "#FFD93D", purple = "#B388FF", sick = "#A6E22E" }
local SEAT = { "#00F5FF", "#FF0099" }   -- seat 1, seat 2

local function box(child, color, radius, border, padding)
  return { type = "container", padding = padding,
           decoration = { color = color, borderRadius = radius, border = border }, child = child }
end

-- Motion (the app animates these; see GUIDE.md, "Motion").
local function motion(child, to, from, opts)
  local m = { type = "motion", child = child, from = from }
  for k, v in pairs(to or {}) do m[k] = v end
  for k, v in pairs(opts or {}) do m[k] = v end
  return m
end

local function breathe(child, on, amount, ms)
  return motion(child, on and { scale = 1 + amount } or nil, { scale = 1 }, { loop = on, curve = "sine", ms = ms or 800 })
end

local COLS, ROWS = 10, 8
local CW, CH = 1.86, 3.6   -- a letter is a card
local THROW = 380   -- how long a paint bomb flies

local function xy(c) return ((c - 1) % 5) * 2 + 1.5, c <= 5 and 2.5 or 6.5 end
local function spot(c)
  local x, y = xy(c)
  return { x = x, y = y }
end

local function effects_of(s, f, me, won, list)
  local n = 0
  local function add(e)
    n = n + 1
    e.id = "e" .. f.id .. "." .. n
    if e.text and type(e.at) == "table" then
      -- Long words stay on the screen, whatever letter they belong to.
      local room = 5.7 - string.len(e.text) * e.size * 0.27
      e.at.x = e.at.x < 5.5 - room and 5.5 - room or e.at.x > 5.5 + room and 5.5 + room or e.at.x
    end
    list[#list + 1] = e
  end
  local k, mine, c = f.kind, f.seat == me, f.cells[1]
  local color = SEAT[f.seat]
  local paint = c and PALETTE[s.colors[c]]
  if k == "tap" or k == "heal" then
    add({ fx = "burst", at = spot(c), color = paint, size = 2.3, power = mine and 1 or 0.5, sound = mine and "pop" or false, buzz = mine and "light" or false })
    if k == "heal" then add({ fx = "text", at = spot(c), text = "HEALED", size = 1.3, color = C.sick }) end
  elseif k == "wrong" then
    add({ fx = "burst", at = spot(c), color = C.purple, size = 2.3, power = mine and 1 or 0.5, sound = mine and "slash" or false })
    if mine then add({ fx = "text", at = spot(c), text = "WRONG WAY!", size = 1.1, color = C.purple }) end
  elseif k == "crack" then
    local left = s.ice[f.seat][c]
    add({ fx = left > 0 and "sparks" or "burst", at = spot(c), color = "#A7E1FB", size = left > 0 and 1.8 or 2.8, count = 10,
          sound = mine and (left > 0 and "hit" or "freeze") or false, buzz = mine and "medium" or false })
    if mine then add({ fx = "kick", power = 0.25 }) end
    if left == 0 then add({ fx = "shockwave", at = spot(c), color = C.sky, size = 2 }) end
  elseif k == "splat" then
    for i, d in ipairs(f.cells) do
      add({ fx = "burst", at = spot(d), color = paint, size = 3.2, delay = THROW + (i - 1) * 60, power = 1.4, sound = i == 1 and "explode" or "pop" })
    end
    add({ fx = "kick", power = 0.6, delay = THROW, angle = mine and 0.75 or 0.25 })
    add({ fx = "text", at = spot(c), text = "SPLAT!", size = 2, color = C.white, delay = THROW + 40, sound = false })
  elseif k == "virus" then
    add({ fx = "lightning", at = { anchor = "seat" .. f.seat }, to = spot(c), color = C.sick, size = 1.6, sound = "steal" })
    add({ fx = "smoke", at = spot(c), color = C.sick, size = 3, delay = 150 })
    add({ fx = "text", at = spot(c), text = mine and "SICK!" or "SICK! TAP IT", size = 1.2, color = C.sick, delay = 200, ms = 650 })
  elseif k == "freeze" then
    for i, d in ipairs(f.cells) do
      add({ fx = "ice", at = spot(d), size = 2.2, ms = 350, delay = (i - 1) * 110, sound = i == 1 and "freeze" or false })
    end
    add({ fx = "flash", color = "#A7E1FB", power = 0.3 })
  elseif k == "backfire" then
    add({ fx = "beam", at = { anchor = "seat" .. f.seat }, to = "center", color = C.purple, size = 1.6 })
    add({ fx = "shockwave", at = "center", color = C.purple, size = 5, delay = 120 })
    if not mine then add({ fx = "text", at = "center", text = "TAPS BACKFIRE!", size = 1.5, color = C.white, delay = 150, ms = 1100 }) end
  elseif k == "shake" then
    add({ fx = "shake", power = 1.1, sound = "hit", buzz = "heavy" })
    for i, d in ipairs(f.cells) do
      add({ fx = "sparks", at = spot(d), color = PALETTE[s.colors[d]], size = 2.6, delay = i * 90, count = 16, sound = "place" })
    end
  elseif k == "flood" then
    for i = 0, 4 do
      add({ fx = "shockwave", at = { x = 1.5 + i * 2, y = 4.5 }, color = PALETTE[top_color(s)], size = 4, delay = i * 110, sound = i == 0 and "whoosh" or false })
      add({ fx = "burst", at = { x = 1.5 + i * 2, y = 4.5 }, color = PALETTE[top_color(s)], size = 4, delay = i * 110, power = 1.6 })
    end
    for i, d in ipairs(f.cells) do
      add({ fx = "ice", at = spot(d), size = 2.4, ms = 500, delay = 700, sound = i == 1 and "freeze" or false })
    end
    add({ fx = "text", at = "center", text = "TWO LEFT. GO!", size = 1.5, color = C.white, delay = 750, ms = 900 })
  end
  if f.sick then
    add({ fx = "smoke", at = spot(f.sick), color = C.sick, size = 2.4, delay = 160, sound = "steal" })
    add({ fx = "sparks", at = spot(f.sick), color = C.sick, size = 2, count = 10, delay = 160 })
  end
  if f.jump then add({ fx = "sparks", at = spot(f.jump), color = PALETTE[s.colors[f.jump]], size = 1.8, count = 6, delay = 60 }) end
  if won then
    local d = k == "splat" and THROW or 0
    add({ fx = "stop", ms = 110, delay = d })
    add({ fx = "shake", power = 0.7, delay = d + 90 })
    for i = 1, N do
      add({ fx = "burst", at = spot(i), color = PALETTE[top_color(s)], size = 2.6, delay = d + 260 + i * 75, sound = "coin", buzz = i == N and "heavy" or false })
    end
    add({ fx = "text", at = "center", text = "ONE COLOUR!", size = 1.8, color = C.white, delay = d + 350, ms = 1200 })
  end
end

local function board(s, me, result, cheat, won)
  local items, taps, fx = {}, {}, {}
  local function add(t) items[#items + 1] = t end
  local them, upside = 3 - me, s.wrong[me] > 0 and not result
  local last = s.log[1]
  for c = 1, N do
    local x, y = xy(c)
    local m, col = s.marks[c], PALETTE[s.colors[c]]
    local sick = s.sick[c]
    local target = cheat and not wrong_letter(s, cheat, c, me)
    local dim = cheat and not target
    -- What makes a letter move: a tap punches it, a wave rolls over the word.
    local wait = m.kind == "splat" and THROW + m.order * 60 or m.kind == "flood" and (m.order % 5) * 110
      or m.kind == "freeze" and m.order >= 10 and 600 or m.order * 90
    local letter = { id = "l" .. c, x = x, y = y, w = CW, h = CH, z = 1, shape = "tile", radius = 0.14,
          color = sick ~= 0 and "#64881C" or col,   -- darker than any play colour
          change = "flip", bump = won and "won" or m.id, delay = won and 260 + c * 75 or wait,
          rotate = upside and 0.5 or 0, pulse = target or false,
          edge = target and C.white or sick ~= 0 and col or C.ink, border = target and 0.08 or sick ~= 0 and 0.12 or 0.035 }
    add(letter)
    -- The letter is a piece of its own, so it can be bigger; it moves and turns over with its card.
    local big = {}
    for k, v in pairs(letter) do big[k] = v end
    big.id, big.z, big.shape, big.w, big.h, big.edge = "w" .. c, 1.2, "none", c == 6 and 2.5 or 3, 3, nil   -- the W is wide
    big.text, big.ink = WORD[c], sick ~= 0 and C.white or C.ink
    add(big)
    if dim then
      -- A dim card on top of it: this one cannot be hit. Its colour stays on the letter.
      add({ id = "o" .. c, x = x, y = y, w = CW, h = CH, z = 2, shape = "box", radius = 0.14, color = C.dim, edge = C.ink, border = 0.035, enter = "fade", leave = "fade" })
      add({ id = "p" .. c, x = x, y = y, size = c == 6 and 2.5 or 3, z = 2.2, shape = "none", text = WORD[c], ink = col, rotate = upside and 0.5 or 0, enter = "fade", leave = "fade" })
    end
    if sick ~= 0 then
      add({ id = "v" .. c, x = x + 0.4, y = y - 1.24, size = 1.05, z = 6, icon = "coronavirus_rounded", ink = C.sick, spin = 0.12, pulse = true,
            from = last and last.sick == c and spot(last.from) or nil, arc = 0.6 })
    end
    local ice = s.ice[me][c]
    if ice > 0 then
      -- Three layers of ice, one thinner with every crack.
      add({ id = "i" .. c, x = x, y = y, w = 2, h = 3.74, z = 4, shape = "box", radius = 0.14, color = "#A7E1FB@" .. (22 + ice * 16), edge = C.white, border = 0.05,
            icon = "ac_unit_rounded", ink = "#2F7594@" .. (40 + ice * 18), rotate = (ICE - ice) * 0.012, bump = m.kind == "crack" and m.id or nil, enter = "grow", leave = "burst" })
      for k = 1, ICE do
        add({ id = "h" .. c .. k, x = x - 0.45 + (k - 1) * 0.45, y = y + 1.4, size = 0.32, z = 5, color = k <= ice and "#2F7594" or "#2F7594@25", enter = "fade", leave = "fade" })
      end
    elseif s.ice[them][c] > 0 then
      add({ id = "j" .. c, x = x - 0.48, y = y - 1.36, size = 0.66, z = 4, icon = "ac_unit_rounded", ink = C.ink })
    end
    if not result and (cheat and target or not cheat and sick ~= me) then
      taps[#taps + 1] = { x = x, y = y, w = 1.98, h = 3.9, onTap = { actionType = "move", data = { cell = c } } }
    end
  end

  -- Paint bombs in the air, thrown from the side of whoever threw them.
  for i = #s.log, 1, -1 do
    local e = s.log[i]
    if e.kind == "splat" then
      for k, c in ipairs(e.cells) do
        if s.marks[c].id == e.id then
          local x, y = xy(c)
          -- A widget, because it must be gone when it lands: a plain piece would stay on the letter.
          add({ id = "b" .. e.id .. k, x = x, y = y, from = { x = 5.5, y = e.seat == me and 11 or -2 }, arc = e.seat == me and 1.5 or -1.5, ms = THROW, delay = (k - 1) * 60,
                z = 7, size = 1.5, leave = "none",
                child = { type = "motion", from = { opacity = 1 }, opacity = 0, ms = 60, delay = THROW + (k - 1) * 60,
                          child = box({ type = "sizedBox" }, PALETTE[s.colors[c]], 99, { color = C.ink, width = 3 }) } })
        end
      end
    end
    effects_of(s, e, me, won and i == 1, fx)
  end

  -- Where each player's finger was last: it runs from letter to letter.
  for seat = 1, 2 do
    if s.at[seat] ~= 0 and not won then
      local x, y = xy(s.at[seat])
      add({ id = "at" .. seat, x = x + (seat == 1 and -0.62 or 0.62), y = y + 1.45, size = 0.56, z = 20, shape = "circle", color = SEAT[seat],
            edge = C.ink, border = 0.12, trail = SEAT[seat] .. "@70", ms = 170, bump = s.tapped[seat] })
    end
  end
  return { type = "sprites", cols = COLS, rows = ROWS, items = items, taps = taps, effects = fx, label = "HELLO WORLD" }
end

-- Both players, and what is wrong with each of them: how many letters are frozen
-- for them, or how many of their taps go wrong.
local function players_bar(s, ctx, me)
  local items = {}
  for seat = 1, 2 do
    local iced = 0
    for c = 1, N do iced = iced + (s.ice[seat][c] > 0 and 1 or 0) end
    local n, pic = 0, nil
    if s.wrong[seat] > 0 then n, pic = s.wrong[seat], "u_turn_left_rounded"
    elseif iced > 0 then n, pic = iced, "ac_unit_rounded" end
    items[seat] = { seat = seat, name = seat == me and "You" or ctx.names[s.players[seat]] or "Opponent", value = n > 0 and tostring(n) or nil, icon = pic }
  end
  return { type = "seats", me = me, items = items }
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s.players, ctx.me) or 1
  local cheat = not result and ctx.arming and manifest.cheats[ctx.arming] and ctx.arming or nil
  local won = finished(s)
  local top, best_n = top_color(s)
  local upside = s.wrong[me] > 0 and not result

  local status, hint = "LIVE: BOTH PLAY AT ONCE", "Tap letters until all match. Now " .. best_n .. " of " .. N
  if won then
    status, hint = won == me and "YOU WIN!" or "THEY WIN", won == me and "All ten letters in one colour" or "They matched the word first"
  elseif result then
    status, hint = "GAME OVER", ""
  elseif upside then
    status, hint = "UPSIDE DOWN!", "Your next " .. s.wrong[me] .. (s.wrong[me] == 1 and " tap goes wrong" or " taps go wrong")
  elseif late(s) then
    status, hint = "TAP FAST!", "Last stretch: taps copy the most used colour"
  end

  -- How close the word is, as ten lamps. They breathe when it is almost done.
  local lamps, hot = {}, best_n >= 8 and not result
  for i = 1, N do
    lamps[i] = { type = "expanded", child = { type = "padding", padding = { left = 2, right = 2 },
      child = { type = "sizedBox", height = 16, child = box({ type = "sizedBox" }, i <= best_n and PALETTE[top] or C.cell, 5) } } }
  end

  return {
    type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch",
    children = {
      players_bar(s, ctx, me),
      box(board(s, me, result, cheat, won), C.table, 14, { color = cheat and C.coral or upside and C.purple or C.table, width = 4 }, 8),
      breathe({ type = "row", children = lamps }, hot, 0.03, 350),
      { type = "banner", icon = result and "emoji_events_rounded" or "bolt_rounded", mine = not result or won == me, hidden = cheat ~= nil,
        text = status, hint = hint },
    },
  }
end

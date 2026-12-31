-- Connect Four, with cheats. The heavy one: bombs, a cannonball, gravity itself.
--
-- Seats are 1 and 2; the board is 6 rows of 7, row 1 at the top, cells hold
-- 0 (empty), 1 or 2. A move is { col = 1..7 }; the disc falls to the bottom, or
-- to the top while gravity is turned over. When a cheat makes four in a row for
-- both players, the cheater's counts.

manifest = {
  cheats = {
    bomb   = { cost = 40, cooldown = 6, target = "opponent_disc",
               icon = "local_fire_department_rounded", description = "Blow up a disc of theirs. Everything above it comes down" },
    swap   = { cost = 30, cooldown = 6, target = "two_columns",
               icon = "swap_horiz_rounded", description = "Two columns next to each other trade places" },
    freeze = { cost = 40, cooldown = 8, target = "column",
               icon = "ac_unit_rounded", description = "Ice a column: they can't drop there for 2 turns" },
    cannon = { cost = 50, cooldown = 8, target = "column",
               icon = "sports_baseball_rounded", description = "Smash a whole column. Your ball stays at the bottom" },
    gravity = { super = true, target = "none",
               icon = "swap_vert_rounded", description = "Turn gravity over. All discs fall to the other side" },
  },
}

-- ── look ("Hand of cards": white cards on a plum table, all flat) ────────────

local C = {
  ink = "#121212", table = "#5E1C48", cell = "#33102A", cell2 = "#3B1430", dim = "#4A1A3C",
  stone = "#A34A80", back = "#C77BA8", white = "#FFFFFF",
  mint = "#98D8C8", coral = "#FF6B6B", sky = "#4FC3F7", yellow = "#FFD93D",
}
local SEAT = { "#00F5FF", "#FF0099" }   -- seat 1, seat 2

local function seat_of(players, uid)
  for i = 1, #players do
    if players[i] == uid then return i end
  end
  return nil
end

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
  return {
    type = "container", padding = padding,
    decoration = { color = color, borderRadius = radius, border = border },
    child = child,
  }
end

local function icon(name, size, color) return { type = "icon", icon = name, size = size, color = color } end

-- The players and the banner are the app's own parts (GUIDE.md, section 8).
local function players_bar(s, ctx, me, scores, turn)
  local items = {}
  for seat = 1, 2 do
    items[seat] = { seat = seat, name = seat == me and "You" or ctx.names[s.players[seat]] or "Opponent",
                    value = scores and tostring(scores[seat]) or nil }
  end
  return { type = "seats", turn = turn, me = me, items = items }
end

-- Whose turn it is, and one line that helps (46 letters at most). It keeps its
-- place when the game ends or a cheat is aimed, so the board never jumps.
local function banner(s, me, result, aim, label, hint)
  local mine = s.turn == me
  return { type = "banner", mine = mine, hidden = result ~= nil or aim ~= nil,
           text = label or (mine and "YOUR TURN" or "OPPONENT'S TURN"), hint = hint }
end

-- The board lies on the table; only an aimed cheat (or `edge`) draws a line around it.
local function board_card(child, aim, edge, color)
  return box(child, color or C.table, 14, { color = aim and C.coral or edge or color or C.table, width = 4 }, 8)
end

local function screen(children)
  return { type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch", children = children }
end

-- The cheat being aimed right now, or nil.
local function aiming(ctx, result)
  if result or not ctx.arming or not manifest.cheats[ctx.arming] then return nil end
  return ctx.arming
end

-- ── what happened (for the screen) ──────────────────────────────────────────

-- s.n counts every accepted move and cheat. s.log keeps the last three things
-- that happened, newest first: when two arrive in the same moment only the newer
-- screen is drawn, and it must still play the effects of the older one.
-- s.by is who did the last one: when a cheat makes a line for both, theirs wins.
local function event(s, kind, seat, t)
  t = t or {}
  s.n = s.n + 1
  t.kind, t.id, t.seat = kind, s.n, seat
  s.by = seat
  s.log = { t, s.log[1], s.log[2] }
  return t
end

local function whole(n, lo, hi)
  return type(n) == "number" and n == math.floor(n) and n >= lo and n <= hi
end

-- The smaller of two numbers.
local function least(a, b) return a < b and a or b end

-- Collects effects; the number of the event is in every id, so each plays once.
local function adder(f, list)
  local n = 0
  return function(e)
    n = n + 1
    e.id = "e" .. f.id .. "." .. n
    list[#list + 1] = e
  end
end

local function pick(cell) return { actionType = "move", data = cell } end

-- ── rules ───────────────────────────────────────────────────────────────────

local ROWS, COLS = 6, 7
local TALL = 2   -- the smallest column worth a cannonball
local function at(r, c) return (r - 1) * COLS + c end

-- The k-th row counted from the side the discs fall to.
local function floor_row(s, k) return s.up and k or ROWS + 1 - k end

local function height(s, c)
  local n = 0
  for r = 1, ROWS do
    if s.board[at(r, c)] ~= 0 then n = n + 1 end
  end
  return n
end

-- Lets everything in a column fall. Returns the ids of the discs that moved.
local function drop_column(s, c)
  local fell, k = {}, 1
  for j = 1, ROWS do
    local i = at(floor_row(s, j), c)
    if s.board[i] ~= 0 then
      local to = at(floor_row(s, k), c)
      if to ~= i then
        s.board[to], s.ids[to], s.board[i], s.ids[i] = s.board[i], s.ids[i], 0, 0
        fell[#fell + 1] = s.ids[to]
      end
      k = k + 1
    end
  end
  return fell
end

-- Is there any other column with room? Ice never leaves a player without a move.
local function other_open(s, col)
  for c = 1, COLS do
    if c ~= col and height(s, c) < ROWS then return true end
  end
  return false
end

local function iced(s, seat, col)
  return s.ice[seat] == col and s.melt[seat] > 0 and other_open(s, col)
end

-- ids names the disc in every cell, so the app knows a falling disc from a new
-- one. ice[seat] is the column that seat may not use, for melt[seat] more turns.
function init(players)
  local board, ids = {}, {}
  for i = 1, ROWS * COLS do board[i], ids[i] = 0, 0 end
  return { board = board, ids = ids, turn = 1, turns = 0, players = players, up = false, ice = { 0, 0 }, melt = { 0, 0 },
           last = 0, n = 0, by = 1, log = {} }
end

function move(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if seat ~= s.turn then return nil, "not your turn" end
  if not whole(a.col, 1, COLS) then return nil, "pick a column" end
  local k = height(s, a.col) + 1
  if k > ROWS then return nil, "that column is full" end
  if iced(s, seat, a.col) then return nil, "that column is frozen" end
  local i = at(floor_row(s, k), a.col)
  local f = event(s, "drop", seat, { rows = ROWS + 1 - k, cell = i })
  s.board[i], s.ids[i], s.last = seat, s.n, s.n
  if s.melt[seat] > 0 then
    s.melt[seat] = s.melt[seat] - 1
    if s.melt[seat] == 0 then f.thaw, s.ice[seat] = s.ice[seat], 0 end
  end
  s.turn, s.turns = 3 - seat, s.turns + 1
  return s
end

-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.turns end

function outcome(s)
  local dirs = { { 0, 1 }, { 1, 0 }, { 1, 1 }, { 1, -1 } }
  local found = {}
  for r = 1, ROWS do
    for c = 1, COLS do
      local who = s.board[at(r, c)]
      if who ~= 0 and not found[who] then
        for d = 1, 4 do
          local line = { at(r, c) }
          for k = 1, 3 do
            local rr, cc = r + dirs[d][1] * k, c + dirs[d][2] * k
            if rr < 1 or rr > ROWS or cc < 1 or cc > COLS or s.board[at(rr, cc)] ~= who then break end
            line[#line + 1] = at(rr, cc)
          end
          if #line == 4 then
            found[who] = line
            break
          end
        end
      end
    end
  end
  local who = found[s.by] and s.by or 3 - s.by
  if found[who] then return { winner = s.players[who], line = found[who] } end
  for c = 1, COLS do
    if height(s, c) < ROWS then return nil end
  end
  return { draw = true }
end

-- ── cheats ──────────────────────────────────────────────────────────────────

function cheat_bomb(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not whole(a.cell, 1, ROWS * COLS) then return nil, "pick a disc" end
  local owner = s.board[a.cell]
  if owner == 0 then return nil, "that cell is empty" end
  if owner == seat then return nil, "that disc is yours" end
  s.board[a.cell], s.ids[a.cell] = 0, 0
  local fell = drop_column(s, (a.cell - 1) % COLS + 1)
  event(s, "bomb", seat, { cell = a.cell, fell = fell })
  return s
end

-- Column col and the one right of it trade places.
function cheat_swap(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not whole(a.col, 1, COLS - 1) then return nil, "pick two columns" end
  local same = true
  for r = 1, ROWS do
    local i = at(r, a.col)
    if s.board[i] ~= s.board[i + 1] then same = false end
    s.board[i], s.board[i + 1] = s.board[i + 1], s.board[i]
    s.ids[i], s.ids[i + 1] = s.ids[i + 1], s.ids[i]
  end
  if same then return nil, "those two are the same" end
  event(s, "swap", seat, { col = a.col })
  return s
end

function cheat_freeze(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  local them = 3 - seat
  if not whole(a.col, 1, COLS) then return nil, "pick a column" end
  if height(s, a.col) == ROWS then return nil, "that column is full" end
  if s.ice[them] == a.col then return nil, "that one is frozen already" end
  if not other_open(s, a.col) then return nil, "they have no other column left" end
  s.ice[them], s.melt[them] = a.col, 2
  event(s, "freeze", seat, { col = a.col })
  return s
end

function cheat_cannon(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not whole(a.col, 1, COLS) then return nil, "pick a column" end
  if height(s, a.col) < TALL then return nil, "it takes a tower of 2 or more" end
  local hit = {}
  for k = 1, ROWS do
    local i = at(floor_row(s, k), a.col)
    if s.board[i] ~= 0 then
      hit[#hit + 1] = { id = s.ids[i], seat = s.board[i], k = k }
      s.board[i], s.ids[i] = 0, 0
    end
  end
  local f = event(s, "cannon", seat, { col = a.col, hit = hit })
  local i = at(floor_row(s, 1), a.col)
  s.board[i], s.ids[i], s.last = seat, s.n, s.n
  -- It goes through ice too.
  for p = 1, 2 do
    if s.ice[p] == a.col then s.ice[p], s.melt[p], f.thaw = 0, 0, a.col end
  end
  return s
end

-- The super: up is down, from now on.
function cheat_gravity(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  s.up = not s.up
  for c = 1, COLS do drop_column(s, c) end
  event(s, "gravity", seat, { up = s.up })
  return s
end

-- ── screen ──────────────────────────────────────────────────────────────────

local ICE = "#A7E1FB"
local RING, OUT = { "#009399", "#99005C" }, { "#18494B", "#4B1837" }   -- the ring on a disc; a disc that is out of it

-- How long the app takes to drop a disc r rows: it falls with real gravity.
local function fall_ms(r) return math.floor(1000 * math.sqrt(2 * r / 68)) end

local function xy(i) return (i - 1) % COLS + 1, (i - 1) // COLS + 1 end
local function spot(i)
  local x, y = xy(i)
  return { x = x, y = y }
end

-- An empty circle that shows inside a hole of the board: a target, a winner.
local function mark(id, i, color, border, more)
  local x, y = xy(i)
  local m = { id = id, x = x, y = y, z = 2, icon = "none", shape = "circle", size = 0.8, color = "#000000@0", edge = color,
              border = border, style = "snap" }
  for k, v in pairs(more or {}) do m[k] = v end
  return m
end

-- How long until everything the last event set off lies still.
local function settle_ms(f)
  if f == nil then return 0 end
  if f.kind == "drop" then return fall_ms(f.rows) end
  if f.kind == "bomb" then return 560 end
  if f.kind == "swap" then return 560 end
  if f.kind == "cannon" then return 480 end
  if f.kind == "gravity" then return 900 end
  return 200
end

-- What an event looks, sounds and feels like. Words go to the side the discs
-- are not on (they float up most of a cell).
local function effects_of(f, list, up)
  local add = adder(f, list)
  local id, color = tostring(f.id), SEAT[f.seat]
  local sky = up and ROWS + 0.75 or 1.75
  if f.kind == "drop" then
    -- The higher the fall, the harder it lands.
    local hard = f.rows / ROWS
    add({ fx = "shockwave", land = id, at = spot(f.cell), size = 0.45 + 0.3 * hard, color = color, sound = "place",
          buzz = hard > 0.6 and "medium" or "light", power = 0.4 + 0.6 * hard })
    add({ fx = "sparks", land = id, at = spot(f.cell), size = 0.55, count = math.floor(4 + 8 * hard), color = color })
    add({ fx = "kick", land = id, power = 0.15 + 0.55 * hard })
  elseif f.kind == "bomb" then
    add({ fx = "explode", at = spot(f.cell), color = "#FF7A2A", size = 1.1 })
    add({ fx = "flash", color = "#FFBC94", power = 0.4 })
    add({ fx = "text", at = { x = spot(f.cell).x, y = sky }, text = "BOOM!", color = C.yellow, delay = 90 })
    for k = 1, #f.fell do add({ sound = "place", buzz = "light", land = tostring(f.fell[k]) }) end
  elseif f.kind == "swap" then
    local mid = { x = f.col + 0.5, y = sky }
    add({ sound = "whoosh", buzz = "medium" })
    add({ fx = "kick", angle = 0, power = 0.7 })
    add({ fx = "text", at = mid, text = "SWITCHEROO!", color = C.yellow, delay = 120 })
    add({ sound = "place", buzz = "heavy", delay = 520 })
    add({ fx = "shake", power = 0.4, delay = 520 })
  elseif f.kind == "freeze" then
    for r = 1, 3 do
      add({ fx = "ice", at = { x = f.col, y = r * 2 - 0.5 }, size = 1.2, delay = r * 70, ms = 500, sound = r > 1 and false or nil,
            buzz = r > 1 and false or nil })
    end
    add({ fx = "text", at = { x = f.col, y = sky }, text = "FROZEN!", color = ICE, delay = 160 })
  elseif f.kind == "cannon" then
    add({ sound = "whoosh", buzz = "medium" })
    for k = 1, #f.hit do
      local h = f.hit[k]
      add({ fx = "burst", at = { x = f.col, y = f.up and h.k or ROWS + 1 - h.k }, delay = fall_ms(ROWS + 1 - h.k), color = SEAT[h.seat],
            size = 0.9, sound = "hit", buzz = "medium" })
    end
    add({ fx = "explode", land = id, color = color, size = 1 })
    add({ fx = "text", land = id, at = { x = f.col, y = sky }, text = "SMASH!", color = C.yellow })
  elseif f.kind == "gravity" then
    local floor = f.up and 1 or ROWS
    add({ fx = "shake", power = 1, sound = "whoosh", buzz = "heavy" })
    add({ fx = "flash", color = "#B388FF", power = 0.5 })
    add({ fx = "text", at = { x = 4, y = sky }, text = f.up and "UP IS DOWN!" or "DOWN IS DOWN!", color = "#FFFFFF", delay = 100 })
    for c = 1, COLS do
      add({ fx = "smoke", at = { x = c, y = floor }, size = 0.7, delay = 420 + c * 45, sound = "place", buzz = c % 3 == 1 and "medium" or false })
    end
    add({ fx = "shake", power = 0.8, delay = 560, sound = "hit" })
  end
  if f.thaw then
    add({ fx = "ice", at = { x = f.thaw, y = 3.5 }, size = 1.6, ms = 60, delay = 200 })
  end
end

local function cheer(f, line, color, wait, list)
  local add = adder({ id = f.id .. "w" }, list)
  local a, b = spot(line[1]), spot(line[4])
  add({ fx = "stop", delay = wait, ms = 90 })
  for k = 1, 4 do
    add({ fx = "burst", at = spot(line[k]), delay = wait + 180 + k * 90, color = color, size = 0.9, sound = "coin" })
  end
  add({ fx = "beam", at = a, to = b, delay = wait + 620, ms = 650, color = color, size = 0.8, sound = "zap", buzz = "heavy" })
  add({ fx = "shake", delay = wait + 680, power = 0.6 })
  -- Clear of the line itself.
  local free = least(a.y, b.y) <= 2 and ROWS or 1
  add({ fx = "text", at = { x = 4, y = free }, delay = wait + 680, text = "FOUR IN A ROW!", color = "#FFFFFF", size = 1, ms = 950 })
end

-- The board is one `sprites` widget: discs fall behind a plate with holes.
local function board(s, me, result, aim)
  local f, items, taps = s.log[1], {}, {}
  local kind, wait = f and f.kind or "", settle_ms(f)
  local win, fell = {}, {}
  local line = result and result.line
  for k = 1, line and #line or 0 do win[line[k]] = k end
  for k = 1, kind == "bomb" and #f.fell or 0 do fell[f.fell[k]] = true end
  -- New discs come in from the side the others are not on.
  local sky, over = s.up and ROWS + 1 or 0, s.up and -1.5 or ROWS + 2.5

  for i = 1, ROWS * COLS do
    local owner = s.board[i]
    if owner ~= 0 then
      local x, y = xy(i)
      local id = s.ids[i]
      local target = aim == "bomb" and owner ~= me
      local lost = line and not win[i]
      local m = {
        id = id, x = x, y = y, color = SEAT[owner], ink = RING[owner], from = { x = x, y = sky },
        delay = fell[id] and 230 or (lost and id ~= f.id and wait + 200) or 0,
      }
      -- Discs that are not part of it step back, once the last one is down.
      if lost or (aim == "bomb" and not target) then m.color = OUT[owner] end
      if kind == "swap" and (x == f.col or x == f.col + 1) then
        -- They pass each other: one lot over, one lot under.
        m.style, m.ms, m.arc, m.delay = "glide", 420, x == f.col and 0.3 or -0.3, y * 18
      elseif kind == "gravity" then
        m.delay = x * 45
      elseif kind == "cannon" and id == f.id then
        m.trail = SEAT[owner]
      end
      items[#items + 1] = m
      if target then
        items[#items + 1] = mark("t" .. id, i, "#FFFFFF", 0.12, { pulse = true, color = C.coral, icon = "crisis_alert_rounded", ink = C.ink, size = 0.7 })
        taps[#taps + 1] = { x = x, y = y, onTap = pick({ cell = i }) }
      elseif win[i] then
        items[#items + 1] = mark("w" .. i, i, "#FFFFFF", 0.13, { pulse = true, delay = wait + 180 + win[i] * 90 })
      elseif id == s.last and not result then
        items[#items + 1] = mark("l" .. id, i, C.ink, 0.12, { size = 0.32, color = C.white, leave = "fade", from = { x = x, y = y },
          -- It rides on its disc.
          style = m.style or "drop", ms = m.ms, arc = m.arc, delay = kind == "drop" and wait + 60 or m.delay })
      end
    end
  end

  -- What the ball smashed is pushed out through the floor.
  for k = 1, kind == "cannon" and #f.hit or 0 do
    local h = f.hit[k]
    items[#items + 1] = { id = h.id, x = f.col, y = over + (s.up and -k or k), color = SEAT[h.seat], ink = RING[h.seat], delay = fall_ms(ROWS + 1 - h.k) }
  end

  -- Ice covers the column on both phones; only the frozen player is stopped by it.
  for p = 1, 2 do
    if s.melt[p] > 0 and not result then
      items[#items + 1] = {
        id = "ice" .. p, x = s.ice[p], y = 3.5, w = 0.96, h = 5.96, z = 5, shape = "none", enter = "fade", leave = "burst",
        child = box({ type = "column", mainAxisAlignment = "center", children = {
          { type = "sizedBox", width = 36, height = 58, child = box({ type = "column", mainAxisAlignment = "center", children = {
            icon("ac_unit_rounded", 24, C.ink),
            text(tostring(s.melt[p]), 19, "w800", C.ink, { family = "Orbitron", align = "center" }),
          } }, C.white, 9, { color = C.ink, width = 2 }) },
        } }, ICE .. "@45", 12, { color = ICE, width = 4 }),
      }
    end
  end

  if aim == "swap" then
    for c = 1, COLS - 1 do
      local differ = false
      for r = 1, ROWS do
        if s.board[at(r, c)] ~= s.board[at(r, c + 1)] then differ = true end
      end
      if differ then
        items[#items + 1] = { id = "s" .. c, x = c + 0.5, y = 3.5, w = 0.72, h = 0.72, z = 6, shape = "none", pulse = true,
          child = box({ type = "center", child = icon("swap_horiz_rounded", 26, C.ink) }, C.coral, 30, { color = C.ink, width = 2 }) }
        taps[#taps + 1] = { x = c + 0.5, y = 3.5, h = ROWS, onTap = pick({ col = c }) }
      end
    end
  elseif aim == "freeze" or aim == "cannon" then
    for c = 1, COLS do
      local n = height(s, c)
      local can = aim == "cannon" and n >= TALL
        or aim == "freeze" and n < ROWS and s.ice[3 - me] ~= c and other_open(s, c)
      if can then
        items[#items + 1] = { id = "c" .. c, x = c, y = 3.5, w = 0.94, h = 5.94, z = 6, shape = "none", enter = "fade",
          child = box({ type = "center", child = { type = "sizedBox", width = 36, height = 36,
            child = box({ type = "center", child = icon(manifest.cheats[aim].icon, 24, C.ink) }, C.coral, 18, { color = C.ink, width = 2 }) } },
            "#00000000", 12, { color = C.coral, width = 4 }) }
        taps[#taps + 1] = { x = c, y = 3.5, h = ROWS, onTap = pick({ col = c }) }
      end
    end
  elseif not result and not aim and s.turn == me then
    for c = 1, COLS do
      if height(s, c) < ROWS and not iced(s, me, c) then
        taps[#taps + 1] = { x = c, y = 3.5, h = ROWS, onTap = pick({ col = c }) }
      end
    end
  end

  local list = {}
  for i = #s.log, 1, -1 do effects_of(s.log[i], list, s.up) end
  if line then cheer(f, line, SEAT[s.board[line[1]]], wait, list) end
  return {
    type = "sprites", cols = COLS, rows = ROWS, clip = true,
    each = { shape = "circle", size = 0.86, style = "drop", leave = "burst", edge = C.ink, border = 0.045, icon = "trip_origin_rounded" },
    grid = { color = "#1C0A17", gap = 0.06, radius = 0.47 },
    face = { color = C.stone, hole = 0.88 },
    items = items, taps = taps, effects = list,
  }
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s.players, ctx.me) or 1
  local aim = aiming(ctx, result)
  local tip = "Tap a column. Four in a row wins"
  if s.up then tip = "Gravity is turned over: discs fall UP" end
  if s.melt[me] > 0 then tip = "The frozen column is closed to you for now" end
  local children = {
    players_bar(s, ctx, me, nil, not result and s.turn or nil),
    -- Upside down shows as a violet edge; the plate keeps its colour.
    board_card(board(s, me, result, aim), aim, s.up and "#B388FF" or nil, C.stone),
  }
  children[#children + 1] = banner(s, me, result, aim, nil, tip)
  return screen(children)
end

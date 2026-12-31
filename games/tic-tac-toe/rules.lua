-- Tic Tac Toe, with cheats. The sneaky one: hidden traps, a virus, a shove.
--
-- Seats are 1 and 2; board cells hold 0 (empty), 1 or 2. Three in a row wins.
-- A move is { cell = 1..9 }. Cheats do not use up your turn, and you may cheat
-- on any turn, also the other one's, once a turn. When a cheat makes a line for both players, the cheater's counts.

manifest = {
  cheats = {
    trap  = { cost = 15, cooldown = 3, target = "empty_cell",
              icon = "crisis_alert_rounded", description = "Rig an empty cell. They can't see it. Boom." },
    virus = { cost = 25, cooldown = 4, target = "opponent_cell",
              icon = "coronavirus_rounded", description = "Infect their mark: after their next move it's yours" },
    shove = { cost = 25, cooldown = 4, target = "row",
              icon = "keyboard_double_arrow_right_rounded", description = "Shove a whole row one step to the right" },
    quake = { cost = 30, cooldown = 4, target = "none",
              icon = "vibration_rounded", description = "Every mark jumps to a random cell. Feeling lucky?" },
    switch = { super = true, target = "none",
              icon = "swap_calls_rounded", description = "Swap sides: all their marks are yours, yours are theirs" },
  },
  -- A match is short, so two cheats fill the meter.
  rewards = { meter_cheat = 50, meter_hit = 25 },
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

-- Motion (the app animates it; see GUIDE.md, "Motion"). `to` and `from` are
-- poses: opacity, scale, sx, sy, x, y (in the child's own size), rotate (in
-- turns). `opts`: ms, delay, curve, loop, key.
local function motion(child, to, from, opts)
  local m = { type = "motion", child = child, from = from }
  for k, v in pairs(to or {}) do m[k] = v end
  for k, v in pairs(opts or {}) do m[k] = v end
  return m
end

local function sized(w, h, child) return { type = "sizedBox", width = w, height = h, child = child } end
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

local N = 3
local LINES = { { 1, 2, 3 }, { 4, 5, 6 }, { 7, 8, 9 }, { 1, 4, 7 }, { 2, 5, 8 }, { 3, 6, 9 }, { 1, 5, 9 }, { 3, 5, 7 } }

local function zeros()
  local t = {}
  for i = 1, N * N do t[i] = 0 end
  return t
end

-- board: whose mark; ids: which mark it is, so the app sees it travel;
-- sick: the seat that infected the mark; traps[seat]: 1 where that seat rigged a cell.
function init(players)
  return { board = zeros(), ids = zeros(), sick = zeros(), traps = { zeros(), zeros() },
           turn = 1, turns = 0, players = players, n = 0, by = 1, log = {} }
end

local function line_of(s, seat)
  for i = 1, #LINES do
    local l = LINES[i]
    if s.board[l[1]] == seat and s.board[l[2]] == seat and s.board[l[3]] == seat then return l end
  end
  return nil
end

local function full(s)
  for i = 1, N * N do
    if s.board[i] == 0 then return false end
  end
  return true
end

-- Marks of `seat` (or of anyone) that are sick go over to who infected them.
local function turn_sick(s, seat)
  local ids = {}
  for i = 1, N * N do
    if s.sick[i] ~= 0 and (seat == nil or s.board[i] == seat) then
      s.board[i], s.sick[i] = s.sick[i], 0
      ids[#ids + 1] = { id = s.ids[i], cell = i }
    end
  end
  return ids
end

function move(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if seat ~= s.turn then return nil, "not your turn" end
  if not whole(a.cell, 1, N * N) then return nil, "cell out of range" end
  if s.board[a.cell] ~= 0 then return nil, "cell taken" end

  s.turn, s.turns = 3 - seat, s.turns + 1
  s.traps[seat][a.cell] = 0
  local f
  if s.traps[3 - seat][a.cell] == 1 then
    -- Rigged: the mark is blown away and the turn is gone.
    s.traps[3 - seat][a.cell] = 0
    f = event(s, "boom", seat, { cell = a.cell })
  else
    f = event(s, "place", seat, { cell = a.cell })
    s.board[a.cell], s.ids[a.cell] = seat, s.n
  end
  if not line_of(s, seat) then
    f.turned = turn_sick(s, seat)
    -- Nobody will move any more: every virus finishes its work now.
    if full(s) and not line_of(s, 3 - seat) then
      local more = turn_sick(s)
      for i = 1, #more do f.turned[#f.turned + 1] = more[i] end
    end
  end
  return s
end

-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.turns end

function outcome(s)
  local first = s.by
  for k = 1, 2 do
    local seat = k == 1 and first or 3 - first
    local l = line_of(s, seat)
    if l then return { winner = s.players[seat], line = l } end
  end
  if full(s) then return { draw = true } end
  return nil
end

-- ── cheats ──────────────────────────────────────────────────────────────────

-- A hidden bomb in an empty cell. Only its owner sees it.
function cheat_trap(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not whole(a.cell, 1, N * N) then return nil, "cell out of range" end
  if s.board[a.cell] ~= 0 then return nil, "that cell is taken" end
  if s.traps[seat][a.cell] == 1 then return nil, "you rigged that one already" end
  s.traps[seat][a.cell] = 1
  event(s, "trap", seat, { cell = a.cell })
  return s
end

-- Their mark falls ill, and changes sides after their next move.
function cheat_virus(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not whole(a.cell, 1, N * N) then return nil, "cell out of range" end
  if s.board[a.cell] == 0 then return nil, "that cell is empty" end
  if s.board[a.cell] == seat then return nil, "that mark is yours" end
  if s.sick[a.cell] ~= 0 then return nil, "it is sick already" end
  s.sick[a.cell] = seat
  event(s, "virus", seat, { mark = s.ids[a.cell], cell = a.cell })
  return s
end

-- One row moves a step to the right; what falls off comes back on the left.
function cheat_shove(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not whole(a.row, 1, N) then return nil, "pick a row" end
  local c = (a.row - 1) * N + 1
  local x, y, z = s.board[c], s.board[c + 1], s.board[c + 2]
  if x == 0 and y == 0 and z == 0 then return nil, "that row is empty" end
  for _, t in ipairs({ s.board, s.ids, s.sick }) do
    t[c], t[c + 1], t[c + 2] = t[c + 2], t[c], t[c + 1]
  end
  event(s, "shove", seat, { row = a.row, round = s.ids[c] })
  return s
end

-- Every mark lands somewhere else, wherever that is. (math.random comes from
-- the engine: the same on every phone.)
function cheat_quake(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  local from, to = {}, {}
  for i = 1, N * N do
    if s.board[i] ~= 0 then from[#from + 1] = i end
    to[i] = i
  end
  if #from < 2 then return nil, "not enough marks to shake" end
  for i = N * N, 2, -1 do
    local j = math.random(i)
    to[i], to[j] = to[j], to[i]
  end
  local board, ids, sick = zeros(), zeros(), zeros()
  for k = 1, #from do
    board[to[k]], ids[to[k]], sick[to[k]] = s.board[from[k]], s.ids[from[k]], s.sick[from[k]]
  end
  s.board, s.ids, s.sick = board, ids, sick
  event(s, "quake", seat)
  return s
end

-- The super: every mark changes sides. It can never make a line by itself.
function cheat_switch(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  local some = false
  for i = 1, N * N do
    if s.board[i] ~= 0 then
      s.board[i], some = 3 - s.board[i], true
      -- An infected mark is now with the one who infected it.
      s.sick[i] = 0
    end
  end
  if not some then return nil, "there is nothing to swap yet" end
  event(s, "switch", seat)
  return s
end

-- ── screen ──────────────────────────────────────────────────────────────────

local LETTER = { "X", "O" }
local SICK = "#A6E22E"
local SIGN = { "#00A9B0", "#FF0099" }   -- their colours on a white card

-- A mark is a playing card, always drawn at one size and fitted into its cell.
local function card(seat, dim, sick, delay)
  local color, small = dim and SEAT[seat] or SIGN[seat], dim and SEAT[seat] or C.ink
  local sign
  if seat == 1 then
    local function bar(turn) return motion({ type = "center", child = sized(56, 17, box(nil, color, 4)) }, { rotate = turn }) end
    sign = { type = "stack", fit = "expand", children = { bar(0.125), bar(-0.125) } }
  else
    sign = { type = "center", child = sized(46, 46, box(nil, "#00000000", 12, { color = color, width = 14 })) }
  end
  local function corner(place)
    place.type, place.child = "positioned", text(LETTER[seat], 14, "w800", small, { family = "Orbitron" })
    return place
  end
  local b = box({ type = "stack", fit = "expand", children = {
    sign, corner({ left = 5, top = 3 }),
    -- What makes it sick sits in the other corner.
    sick and { type = "positioned", right = 3, bottom = 3, child = icon("coronavirus_rounded", 24, C.ink) } or corner({ right = 5, bottom = 3 }),
  } }, dim and C.dim or sick and "#D2F096" or C.white, 9, { color = sick and SICK or C.ink, width = sick and 5 or 2.5 })
  b.animate = { ms = 240, delay = delay }
  return b
end

-- Both sides of it: it turns over when it changes hands.
local function mark(owner, dim, sick, wait, turn)
  return { type = "fittedBox", child = sized(80, 96, { type = "flip", flipped = owner == 2, ms = 380, delay = turn,
           front = card(1, dim, sick, wait), back = card(2, dim, sick, wait) }) }
end

-- Put down by hand: every card leans a little, always the same way.
local function lean(id) return (id * 7 % 5 - 2) * 0.008 end

local function xy(i) return (i - 1) % N + 1, (i - 1) // N + 1 end
local function spot(i) return { x = (i - 1) % N + 1, y = (i - 1) // N + 1 } end

-- How long the last event takes to settle: the winning line waits for it.
local function settle_ms(f)
  if f == nil then return 0 end
  if f.turned and #f.turned > 0 then return 900 end
  if f.kind == "place" then return 230 end
  if f.kind == "quake" then return 850 end
  if f.kind == "shove" then return 620 end
  return 450
end

-- Words float up most of a cell and stop on the gap next to theirs, so they
-- never cover a mark for long. `under` is the edge below the board.
local function word(i) return { x = (i - 1) % N + 1, y = i <= N and 2.25 or (i - 1) // N + 1.25 } end
local under = { x = 2, y = N + 1.45 }

local function effects_of(f, me, list)
  local add = adder(f, list)
  local color = SEAT[f.seat]
  if f.kind == "place" then
    local id = tostring(f.id)
    add({ fx = "shockwave", land = id, at = spot(f.cell), size = 0.7, color = color, sound = "place", buzz = "medium", power = 0.8 })
    add({ fx = "sparks", land = id, at = spot(f.cell), size = 0.7, count = 10, color = color })
    add({ fx = "kick", land = id, power = 0.4 })
  elseif f.kind == "boom" then
    add({ fx = "explode", at = spot(f.cell), delay = 250, color = "#FF7A2A", size = 1 })
    add({ fx = "flash", delay = 250, color = "#FFBC94", power = 0.4 })
    add({ fx = "text", at = word(f.cell), delay = 300, text = "TRAP!", color = C.yellow, size = 0.5 })
  elseif f.kind == "trap" then
    -- They hear a click and see nothing. You see the bomb go in.
    add({ sound = "tick", buzz = "light" })
    if f.seat == me then
      add({ fx = "text", at = word(f.cell), text = "RIGGED", color = C.coral, size = 0.35 })
    end
  elseif f.kind == "virus" then
    local at = { sprite = tostring(f.mark) }
    add({ fx = "beam", at = { anchor = "seat" .. f.seat }, to = at, color = SICK, size = 0.4, ms = 420, sound = "zap", buzz = "medium" })
    add({ fx = "smoke", at = at, color = SICK, size = 0.9, delay = 160 })
    add({ fx = "text", at = word(f.cell), text = "INFECTED!", color = SICK, size = 0.38, delay = 160 })
  elseif f.kind == "shove" then
    add({ fx = "kick", angle = 0, power = 1.3, sound = "whoosh", buzz = "medium" })
    add({ fx = "slash", at = { x = 2, y = f.row }, angle = 0, size = 1.6, color = color, sound = false })
    add({ fx = "text", at = word(f.row * N - 1), text = "SHOVE!", color = color, size = 0.45 })
    add({ sound = "hit", buzz = "heavy", delay = 330 })
    add({ fx = "shake", delay = 330, power = 0.45 })
  elseif f.kind == "quake" then
    add({ fx = "shake", power = 1.2, sound = "explode", buzz = "heavy" })
    add({ fx = "text", at = under, text = "QUAKE!", color = C.yellow, size = 0.7 })
    for i = 1, N do add({ fx = "smoke", at = { x = i, y = 3.3 }, size = 0.8, delay = i * 60, color = "#FFFFFF@30" }) end
    add({ fx = "shake", power = 0.6, delay = 560, sound = "place", buzz = "medium" })
  elseif f.kind == "switch" then
    add({ fx = "slow", ms = 380 })
    add({ fx = "flash", color = color, power = 0.5, sound = "steal", buzz = "heavy" })
    add({ fx = "shockwave", at = "center", size = 3, color = color })
    add({ fx = "text", at = under, text = "SIDES SWAPPED!", color = "#FFFFFF", size = 0.45, delay = 200 })
  end
  for i = 1, f.turned and #f.turned or 0 do
    local at = spot(f.turned[i].cell)
    add({ fx = "burst", at = at, delay = 420, color = SICK, size = 0.9, sound = "steal", buzz = "medium" })
    add({ fx = "text", at = word(f.turned[i].cell), delay = 450, text = "TURNED!", color = SICK, size = 0.4 })
  end
end

local function cheer(f, result, wait, list)
  local add = adder({ id = f.id .. "w" }, list)
  local l, color = result.line, SEAT[result.winner]
  add({ fx = "stop", delay = wait, ms = 90 })
  for k = 1, 3 do
    add({ fx = "burst", at = spot(l[k]), delay = wait + 60 + k * 110, color = color, size = 0.9, sound = "coin" })
  end
  add({ fx = "beam", at = spot(l[1]), to = spot(l[3]), delay = wait + 520, ms = 650, color = color, size = 0.5, sound = "zap", buzz = "heavy" })
  add({ fx = "shake", delay = wait + 560, power = 0.6 })
end

local function board(s, me, result, aim)
  local f, items, taps, win = s.log[1], {}, {}, {}
  local kind, wait = f and f.kind or "", settle_ms(f)
  if result and result.line then
    for k = 1, 3 do win[result.line[k]] = k end
  end
  local turned = {}
  for i = 1, f and f.turned and #f.turned or 0 do turned[f.turned[i].id] = true end

  for i = 1, N * N do
    local x, y = xy(i)
    local owner, row = s.board[i], (i - 1) // N + 1
    if owner ~= 0 then
      local id = s.ids[i]
      local target = aim == "virus" and owner ~= me and s.sick[i] == 0 or aim == "shove"
      local lost = result and result.line and not win[i]
      local dim = (lost or (aim and not target)) and true or false
      local m = {
        id = id, x = x, y = y, z = 2, w = 0.8, h = 0.96, shape = "none", rotate = lean(id),
        from = { x = x, y = y - 1.7 },
        pulse = win[i] and true or nil,
      }
      if s.sick[i] ~= 0 then m.pulse = true end
      if turned[id] then m.delay = 420 end
      if kind == "shove" and row == f.row then
        m.style, m.ms, m.delay = "glide", 330, 0
        -- The one that falls off flies over the others, back to the left.
        if id == f.round then m.arc, m.ms, m.z = 1.1, 560, 6 end
      elseif kind == "quake" then
        m.style, m.arc, m.ms, m.delay = "hop", 0.9, 480, (i * 5 % 7) * 40
      elseif kind == "switch" then
        m.delay = (x + y - 2) * 70
      end
      m.child = mark(owner, dim, s.sick[i] ~= 0, lost and id ~= f.id and wait + 150 or 0, m.delay or 0)
      items[#items + 1] = m
      if win[i] then
        items[#items + 1] = { id = "w" .. i, x = x, y = y, z = 1, shape = "box", size = 1, radius = 0.16, color = C.yellow, edge = C.ink, border = 0.025,
                              delay = wait + 60 + win[i] * 110, enter = "grow" }
      end
    elseif aim == "trap" and s.traps[me][i] == 0 then
      items[#items + 1] = { id = "a" .. i, x = x, y = y, size = 0.86, radius = 0.16, color = C.cell, edge = C.coral, border = 0.045,
                            icon = "crisis_alert_rounded", ink = C.coral, shape = "box", pulse = true }
      taps[#taps + 1] = { x = x, y = y, onTap = pick({ cell = i }) }
    end
    -- Your own trap, while the cell is empty. The other player gets no hint.
    if s.traps[me][i] == 1 and owner == 0 and not result then
      items[#items + 1] = { id = "t" .. i, x = x, y = y, z = 1, size = 0.56, color = C.coral, edge = C.ink, border = 0.04,
                            shape = "circle", icon = "crisis_alert_rounded", ink = C.ink, from = { x = x, y = y - 1 } }
    end
    if owner ~= 0 and owner ~= me and aim == "virus" and s.sick[i] == 0 then
      items[#items + 1] = { id = "v" .. s.ids[i], x = x, y = y, z = 1, shape = "box", size = 1, radius = 0.16, color = C.coral, pulse = true }
      taps[#taps + 1] = { x = x, y = y, onTap = pick({ cell = i }) }
    end
    if not result and not aim and s.turn == me and owner == 0 then
      taps[#taps + 1] = { x = x, y = y, onTap = pick({ cell = i }) }
    end
  end

  if aim == "shove" then
    for r = 1, N do
      local c = (r - 1) * N + 1
      if s.board[c] ~= 0 or s.board[c + 1] ~= 0 or s.board[c + 2] ~= 0 then
        items[#items + 1] = { id = "r" .. r, x = 2, y = r, z = -1, shape = "box", w = 2.98, h = 0.98, radius = 0.16, color = "#00000000", edge = C.coral, border = 0.04, enter = "fade" }
        items[#items + 1] = { id = "q" .. r, x = 3.32, y = r, z = 8, size = 0.36, pulse = true,
                              child = { type = "fittedBox", child = sized(42, 42, box({ type = "center",
                                child = icon("keyboard_double_arrow_right_rounded", 30, C.ink) }, C.coral, 21, { color = C.ink, width = 2 })) } }
        taps[#taps + 1] = { x = 2, y = r, w = 3, onTap = pick({ row = r }) }
      end
    end
  end

  if kind == "boom" then
    -- The poor mark: down it comes, and off the screen it goes.
    local x, y = xy(f.cell)
    items[#items + 1] = { id = f.id, x = x + 5, y = y - 12, z = 9, from = { x = x, y = y - 1.7 }, path = { { x = x, y = y }, { x = x + 1, y = y - 4 }, { x = x + 3, y = y - 8 } }, ms = 1000,
                          w = 0.8, h = 0.96, shape = "none", child = mark(f.seat, false, false, 0, 0), style = "glide", trail = "#FF7A2A" }
  end

  local list = {}
  for i = #s.log, 1, -1 do effects_of(s.log[i], me, list) end
  if win[1] or win[2] or win[3] or win[4] or win[5] or win[6] or win[7] then
    cheer(f, { line = result.line, winner = s.board[result.line[1]] }, wait, list)
  end
  return {
    type = "sprites", cols = N, rows = N,
    each = { style = "drop", leave = "burst" },
    grid = { color = C.cell, gap = 0.05, radius = 0.13 },
    items = items, taps = taps, effects = list,
  }
end

-- One line under the board: what to look out for now.
local function advice(s, me)
  for i = 1, N * N do
    if s.sick[i] == 3 - me then return "Your green card changes sides after your move" end
  end
  for i = 1, N * N do
    if s.traps[3 - me][i] == 1 and s.board[i] == 0 then return "One empty cell is rigged. Guess which..." end
  end
  return "Three in a row wins. One cheat a turn"
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s.players, ctx.me) or 1
  local aim = aiming(ctx, result)
  local children = {
    players_bar(s, ctx, me, LETTER, not result and s.turn or nil),
    board_card(board(s, me, result, aim), aim),
  }
  children[#children + 1] = banner(s, me, result, aim, nil, advice(s, me))
  return screen(children)
end

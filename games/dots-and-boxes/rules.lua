-- Dots and Boxes, with cheats. The neighbourhood where nobody's fence is safe.
--
-- A 4x4 grid of boxes (5x5 dots). On your turn draw one line. Close a box
-- and it is yours, and you draw again. When every box is taken, most boxes
-- wins. A move is { kind = "h" | "v", i = line number }.
--   h line i: row r = 1..5, column c = 1..4, i = (r - 1) * 4 + c
--   v line i: row r = 1..4, column c = 1..5, i = (r - 1) * 5 + c
--   box i:    row r = 1..4, column c = 1..4, i = (r - 1) * 4 + c

manifest = {
  cheats = {
    fake  = { cost = 25, cooldown = 6, target = "empty_line",
              icon = "gesture_rounded", description = "A line only you know is fake. Watch them fall for it" },
    squat = { cost = 25, cooldown = 6, target = "open_box",
              icon = "flag_rounded", description = "Plant your flag: whoever closes that box, it's yours" },
    dozer = { cost = 35, cooldown = 8, target = "box",
              icon = "agriculture_rounded", description = "Flatten a box: all four walls, gone" },
    thief = { cost = 40, cooldown = 8, target = "opponent_box",
              icon = "directions_run_rounded", description = "Send a thief to walk off with one of their boxes" },
    flood = { super = true, target = "none",
              icon = "tsunami_rounded", description = "Your colour floods every box of theirs next to yours" },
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

local function box(child, color, radius, border, padding)
  return {
    type = "container", padding = padding,
    decoration = { color = color, borderRadius = radius, border = border },
    child = child,
  }
end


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

local N = 4   -- boxes per side

local function H(r, c) return (r - 1) * N + c end         -- r 1..N+1, c 1..N
local function V(r, c) return (r - 1) * (N + 1) + c end   -- r 1..N,   c 1..N+1
local function B(r, c) return (r - 1) * N + c end         -- r 1..N,   c 1..N
local function row_of(b) return (b - 1) // N + 1 end
local function col_of(b) return (b - 1) % N + 1 end

-- The four lines of a box.
local function walls(b)
  local r, c = row_of(b), col_of(b)
  return { { "h", H(r, c) }, { "h", H(r + 1, c) }, { "v", V(r, c) }, { "v", V(r, c + 1) } }
end

-- The boxes on either side of a line.
local function sides(kind, i)
  local out = {}
  if kind == "h" then
    local r, c = (i - 1) // N + 1, (i - 1) % N + 1
    if r > 1 then out[#out + 1] = B(r - 1, c) end
    if r <= N then out[#out + 1] = B(r, c) end
  else
    local r, c = (i - 1) // (N + 1) + 1, (i - 1) % (N + 1) + 1
    if c > 1 then out[#out + 1] = B(r, c - 1) end
    if c <= N then out[#out + 1] = B(r, c) end
  end
  return out
end

local function valid_line(a)
  return (a.kind == "h" or a.kind == "v") and whole(a.i, 1, (N + 1) * N)
end

-- Fake lines: s.fakes.h[i] is 0, the seat that drew it (still hidden from the
-- other player), or seat + 2 once it is on both screens.
local function shown(s, kind, i) return s.fakes[kind][i] > 2 end

-- How many walls a box has; `looks` counts the fake ones on screen too.
local function count_walls(s, b, looks)
  local n, w = 0, walls(b)
  for k = 1, 4 do
    if s[w[k][1]][w[k][2]] ~= 0 or (looks and shown(s, w[k][1], w[k][2])) then n = n + 1 end
  end
  return n
end

local function scores(s)
  local sc = { 0, 0 }
  for i = 1, N * N do
    if s.boxes[i] ~= 0 then sc[s.boxes[i]] = sc[s.boxes[i]] + 1 end
  end
  return sc
end

function init(players)
  local h, v, fh, fv, boxes, flags = {}, {}, {}, {}, {}, {}
  for i = 1, (N + 1) * N do h[i], v[i], fh[i], fv[i] = 0, 0, 0, 0 end
  for i = 1, N * N do boxes[i], flags[i] = 0, 0 end
  return { h = h, v = v, fakes = { h = fh, v = fv }, boxes = boxes, flags = flags, turn = 1, turns = 0, players = players,
           n = 0, by = 1, log = {} }
end

function move(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if seat ~= s.turn then return nil, "not your turn" end
  if not valid_line(a) then return nil, "pick a line" end
  -- A fake on screen counts as drawn for the one who does not know.
  if s[a.kind][a.i] ~= 0 or s.fakes[a.kind][a.i] == 5 - seat then return nil, "that line is drawn" end
  s[a.kind][a.i], s.fakes[a.kind][a.i] = seat, 0
  local f = event(s, "line", seat, { lines = { { a.kind, a.i } }, won = {}, poof = {} })

  -- Your hidden fakes go up together with a real line, so nobody can tell
  -- which is which. One that would seem to close a box stays hidden.
  for _, kind in ipairs({ "h", "v" }) do
    for i = 1, (N + 1) * N do
      if s.fakes[kind][i] == seat then
        s.fakes[kind][i] = seat + 2
        local near, ok = sides(kind, i), true
        for k = 1, #near do
          if count_walls(s, near[k], true) == 4 then ok = false end
        end
        if ok then f.lines[#f.lines + 1] = { kind, i } else s.fakes[kind][i] = seat end
      end
    end
  end

  local scored = false
  local near = sides(a.kind, a.i)
  for k = 1, #near do
    local b = near[k]
    if s.boxes[b] == 0 then
      if count_walls(s, b) == 4 then
        -- A flag decides whose it is, whoever closes it.
        local owner = s.flags[b] ~= 0 and s.flags[b] or seat
        s.boxes[b], s.flags[b] = owner, 0
        f.won[#f.won + 1] = { box = b, seat = owner }
        if owner == seat then scored = true end
      elseif count_walls(s, b, true) == 4 then
        -- It only looked closed: the fake walls vanish.
        local w = walls(b)
        for j = 1, 4 do
          local kind, i = w[j][1], w[j][2]
          if shown(s, kind, i) then
            f.poof[#f.poof + 1] = { kind, i, s.fakes[kind][i] - 2 }
            s.fakes[kind][i] = 0
          end
        end
      end
    end
  end
  if not scored then s.turn = 3 - seat end
  s.turns = s.turns + 1                                -- a closed box: one more turn
  return s
end

-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.turns end

function outcome(s)
  for i = 1, N * N do
    if s.boxes[i] == 0 then return nil end
  end
  local sc = scores(s)
  if sc[1] == sc[2] then return { draw = true } end
  local w = sc[1] > sc[2] and 1 or 2
  return { winner = s.players[w], score = sc[w], message = sc[w] .. " to " .. sc[3 - w] }
end

-- ── cheats ──────────────────────────────────────────────────────────────────

-- Where a fake is worth drawing: no box next to it is almost closed.
local function can_fake(s, kind, i)
  if s[kind][i] ~= 0 or s.fakes[kind][i] ~= 0 then return false end
  local near = sides(kind, i)
  for k = 1, #near do
    if count_walls(s, near[k], true) >= 3 then return false end
  end
  return true
end

function cheat_fake(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not valid_line(a) then return nil, "pick a line" end
  -- The other player's hidden fake must not give itself away.
  if s.fakes[a.kind][a.i] ~= 3 - seat and not can_fake(s, a.kind, a.i) then return nil, "a fake would not work there" end
  -- One fake at a time: the one before is rubbed out.
  for _, way in ipairs({ "h", "v" }) do
    for i = 1, (N + 1) * N do
      if s.fakes[way][i] == seat or s.fakes[way][i] == seat + 2 then s.fakes[way][i] = 0 end
    end
  end
  s.fakes[a.kind][a.i] = seat
  event(s, "fake", seat, { line = { a.kind, a.i } })
  return s
end

function cheat_squat(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not whole(a.box, 1, N * N) then return nil, "pick a box" end
  if s.boxes[a.box] ~= 0 then return nil, "that box is taken" end
  if s.flags[a.box] == seat then return nil, "your flag is there already" end
  s.flags[a.box] = seat
  event(s, "squat", seat, { box = a.box })
  return s
end

function cheat_dozer(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not whole(a.box, 1, N * N) then return nil, "pick a box" end
  if count_walls(s, a.box, true) == 0 then return nil, "there is nothing to flatten" end
  local f = event(s, "dozer", seat, { box = a.box, down = {}, lost = {} })
  local w = walls(a.box)
  for k = 1, 4 do
    local kind, i = w[k][1], w[k][2]
    if s[kind][i] ~= 0 or shown(s, kind, i) then f.down[#f.down + 1] = { kind, i } end
    if s[kind][i] ~= 0 then
      -- The box behind that wall is open again as well.
      local near = sides(kind, i)
      for j = 1, #near do
        local b = near[j]
        if s.boxes[b] ~= 0 then
          f.lost[#f.lost + 1] = { b, s.boxes[b] }
          s.boxes[b] = 0
        end
      end
    end
    s[kind][i], s.fakes[kind][i] = 0, 0
  end
  return s
end

function cheat_thief(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not whole(a.box, 1, N * N) then return nil, "pick a box" end
  if s.boxes[a.box] == 0 then return nil, "nobody owns that box" end
  if s.boxes[a.box] == seat then return nil, "that box is yours" end
  s.boxes[a.box] = seat
  event(s, "thief", seat, { box = a.box })
  return s
end

-- The super: one step outwards from every box you have.
function cheat_flood(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  local wet = {}
  for b = 1, N * N do
    if s.boxes[b] == 3 - seat then
      local r, c = row_of(b), col_of(b)
      if (r > 1 and s.boxes[b - N] == seat) or (r < N and s.boxes[b + N] == seat)
        or (c > 1 and s.boxes[b - 1] == seat) or (c < N and s.boxes[b + 1] == seat) then
        wet[#wet + 1] = b
      end
    end
  end
  if #wet == 0 then return nil, "no box of theirs is next to yours" end
  for k = 1, #wet do s.boxes[wet[k]] = seat end
  event(s, "flood", seat, { boxes = wet })
  return s
end

-- ── screen ──────────────────────────────────────────────────────────────────

-- The board is 9 units wide: dots at 1, 3, 5, 7, 9 and boxes at 2, 4, 6, 8.
local U = 2 * N + 1
local DARK = { "#009399", "#99005C" }     -- a line while something else is aimed at
local SIGN = { "#00A9B0", "#FF0099" }   -- their colours on a white card

local function mid(b) return { x = 2 * col_of(b), y = 2 * row_of(b) } end

-- Where a line starts, and its middle.
local function place_of(kind, i)
  if kind == "h" then
    local r, c = (i - 1) // N + 1, (i - 1) % N + 1
    return 2 * c - 1, 2 * r - 1, 2 * c, 2 * r - 1
  end
  local r, c = (i - 1) // (N + 1) + 1, (i - 1) % (N + 1) + 1
  return 2 * c - 1, 2 * r - 1, 2 * c - 1, 2 * r
end

local function line_mid(l)
  local _, _, x, y = place_of(l[1], l[2])
  return { x = x, y = y }
end

-- Words float up three quarters of a unit and stop on the line above their box
-- (below it in the top row), not on the box itself.
local function word(m) return { x = m.x, y = m.y <= 2 and m.y + 1.9 or m.y - 0.35 } end
local under = { x = N + 1, y = 2 * N + 2.3 }

local function effects_of(f, me, list)
  local add = adder(f, list)
  local color = SEAT[f.seat]
  if f.kind == "line" then
    for k = 1, #f.lines do
      local x, y, mx, my = place_of(f.lines[k][1], f.lines[k][2])
      -- The pencil arrives at the far dot.
      add({ fx = "sparks", at = { x = 2 * mx - x, y = 2 * my - y }, delay = 220, count = 8, size = 0.9, color = color, sound = "place", buzz = "light" })
    end
    for k = 1, #f.won do
      local w = f.won[k]
      add({ fx = "burst", at = mid(w.box), delay = 430 + k * 110, size = 1.7, color = SEAT[w.seat], sound = "coin", buzz = "medium" })
      add({ fx = "kick", delay = 430 + k * 110, power = 0.5 })
      if w.seat ~= f.seat then
        add({ fx = "text", at = word(mid(w.box)), delay = 480, text = "SQUATTED!", color = SEAT[w.seat], size = 1.2 })
      elseif #f.won == 2 and k == 2 then
        add({ fx = "text", at = word(mid(w.box)), delay = 560, text = "DOUBLE!", color = color, size = 1.3 })
      end
    end
    for k = 1, #f.poof do
      local at = line_mid(f.poof[k])
      add({ fx = "smoke", at = at, delay = 420, size = 1.8, color = "#FFFFFF@50", sound = "pop", buzz = "heavy" })
      add({ fx = "text", at = word(at), delay = 440, text = "FAKE!", color = C.yellow, size = 1.4 })
    end
  elseif f.kind == "fake" then
    add({ sound = "tick", buzz = "light" })
    if f.seat == me then
      add({ fx = "text", at = word(line_mid(f.line)), text = "SHHH...", color = color, size = 1.1 })
    else
      add({ fx = "text", at = under, text = "FAKE LINE COMING!", color = C.coral, size = 1.2 })
    end
  elseif f.kind == "squat" then
    local id = "f" .. f.box .. "." .. f.seat
    add({ fx = "shockwave", land = id, at = mid(f.box), size = 1.5, color = color, sound = "hit", buzz = "medium" })
    add({ fx = "text", land = id, at = word(mid(f.box)), text = "MINE!", color = color, size = 1.3 })
  elseif f.kind == "dozer" then
    local m = mid(f.box)
    add({ fx = "shake", power = 0.4, sound = "fire", buzz = "medium", delay = 60 })
    add({ fx = "hit", at = m, delay = 480, size = 2.2, color = C.yellow, buzz = "heavy" })
    for k = 1, #f.down do
      local at = line_mid(f.down[k])
      add({ fx = "smoke", at = at, delay = 420 + k * 50, size = 1.5, color = "#FFFFFF@50" })
      add({ fx = "sparks", at = at, delay = 420 + k * 50, size = 1.4, count = 8, color = C.yellow, sound = "hit" })
    end
    add({ fx = "shake", power = 0.7, delay = 480 })
    add({ fx = "text", at = word(m), delay = 500, text = "FLATTENED!", color = C.yellow, size = 1.2 })
  elseif f.kind == "thief" then
    local m = mid(f.box)
    add({ sound = "whoosh", buzz = "light" })
    add({ fx = "smoke", at = m, delay = 430, size = 1.8, color = "#FFFFFF@50", sound = "steal", buzz = "medium" })
    add({ fx = "coins", at = m, to = { anchor = "seat" .. f.seat }, delay = 520, count = 9 })
    add({ fx = "text", at = word(m), delay = 480, text = "ROBBED!", color = C.yellow, size = 1.3 })
  elseif f.kind == "flood" then
    add({ fx = "slow", ms = 300, sound = "whoosh", buzz = "heavy" })
    add({ fx = "flash", color = color, power = 0.4 })
    add({ fx = "shake", power = 0.9 })
    for k = 1, #f.boxes do
      add({ fx = "burst", at = mid(f.boxes[k]), delay = 260 + k * 110, size = 2, color = color, count = 22, sound = "pop", buzz = "light" })
    end
    add({ fx = "text", at = under, delay = 200, text = "FLOOD! +" .. #f.boxes, color = "#FFFFFF", size = 1.8 })
  end
end

local function cheer(s, f, winner, wait, list)
  local add = adder({ id = f.id .. "w" }, list)
  local k = 0
  for b = 1, N * N do
    if s.boxes[b] == winner then
      k = k + 1
      add({ fx = "sparks", at = mid(b), delay = wait + k * 55, count = 9, size = 1.6, color = SEAT[winner], sound = "coin" })
    end
  end
  local sc = scores(s)
  add({ fx = "shockwave", at = "center", delay = wait + 800, size = 6, color = SEAT[winner], buzz = "heavy" })
  add({ fx = "text", at = "center", delay = wait + 800, text = sc[winner] .. " TO " .. sc[3 - winner] .. "!", color = "#FFFFFF", size = 2.6 })
end

local function board(s, ctx, me, result, aim)
  local f, items, taps = s.log[1], {}, {}
  local kind = f and f.kind or ""
  local my_turn = not result and not aim and s.turn == me
  local function put(t) items[#items + 1] = t end
  local names = {}
  for seat = 1, 2 do
    names[seat] = seat == me and "ME" or string.upper(string.sub(ctx.names[s.players[seat]] or "?", 1, 1))
  end
  local function big(owner) return string.len(names[owner]) > 1 and 1.45 or 2.1 end
  local function tile(b, owner, t)
    t.id, t.shape, t.size, t.radius, t.color, t.change, t.style = "b" .. b, "box", 1.5, 0.12, C.white, "flip", "drop"
    t.edge, t.border, t.rotate = C.ink, 0.04, (b * 7 % 5 - 2) * 0.006
    put(t)
    -- The sign is a piece of its own, so it can be bigger; it moves and turns over with its card.
    local w = {}
    for k, v in pairs(t) do w[k] = v end
    w.id, w.z, w.shape, w.edge = t.id .. "t", t.z + 0.2, "none", nil
    w.size, w.text, w.ink, w.color = big(owner), names[owner], SIGN[owner], SIGN[owner]
    put(w)
  end

  -- When a box or a wall shows what the last event did to it.
  local late = {}
  for k = 1, kind == "line" and #f.won or 0 do late[f.won[k].box] = 320 + k * 110 end
  for k = 1, kind == "flood" and #f.boxes or 0 do late[f.boxes[k]] = 260 + k * 110 end
  if kind == "thief" then late[f.box] = 440 end
  local down = {}
  for k = 1, kind == "dozer" and #f.down or 0 do down[f.down[k][1] .. f.down[k][2]] = 420 + k * 50 end
  local winner = result and result.score and (result.winner == s.players[1] and 1 or 2) or nil

  for b = 1, N * N do
    local m, owner, flag = mid(b), s.boxes[b], s.flags[b]
    local target = aim == "thief" and owner == 3 - me
      or aim == "dozer" and count_walls(s, b, true) > 0
      or aim == "squat" and owner == 0 and flag ~= me
    put({ id = "c" .. b, x = m.x, y = m.y, z = -1, shape = "box", size = 1.62, radius = 0.12, color = C.cell, enter = "none" })
    if owner ~= 0 then
      tile(b, owner, { x = m.x, y = m.y, z = 1, from = { x = m.x, y = m.y - 2.4 }, leave = "fall", delay = late[b] or 0 })
      if winner and owner ~= winner or aim and not target then
        -- A dim card on top of it: this one does not count now.
        put({ id = "o" .. b, x = m.x, y = m.y, z = 1.5, shape = "box", size = 1.5, radius = 0.12, color = C.dim, edge = C.ink, border = 0.04,
              rotate = (b * 7 % 5 - 2) * 0.006, enter = "fade", leave = "fade", delay = late[b] or 0 })
        put({ id = "o" .. b .. "t", x = m.x, y = m.y, z = 1.6, shape = "none", size = big(owner), text = names[owner], ink = SEAT[owner],
              rotate = (b * 7 % 5 - 2) * 0.006, enter = "fade", leave = "fade", delay = late[b] or 0 })
      end
    end
    if flag ~= 0 then
      put({ id = "f" .. b .. "." .. flag, x = m.x, y = m.y, z = 3, icon = "flag_rounded", shape = "circle", size = 1.1, color = SEAT[flag], edge = C.ink, border = 0.05,
            ink = C.ink, style = "drop", from = { x = m.x, y = m.y - 3 }, leave = "burst" })
    end
    if target then
      put({ id = "a" .. b, x = m.x, y = m.y, z = 4, shape = "box", size = 1.7, radius = 0.14, color = "#00000000", edge = C.coral, border = 0.07, pulse = true })
      taps[#taps + 1] = { x = m.x, y = m.y, w = 2, h = 2, onTap = pick({ box = b }) }
    end
  end

  for _, way in ipairs({ "h", "v" }) do
    local long, wide = way == "h", (N + 1) * N
    for i = 1, wide do
      local x0, y0, x, y = place_of(way, i)
      local who, fake = s[way][i], s.fakes[way][i]
      local mine = fake == me or fake == me + 2
      -- What this player sees there: a real line, a fake they fall for, or their own fake.
      local seen = who ~= 0 and who or (fake == 5 - me and 3 - me) or (mine and me) or 0
      local can = my_turn and who == 0 and fake ~= 5 - me
      local aimed = aim == "fake" and who == 0 and fake ~= 5 - me and (fake == 3 - me or can_fake(s, way, i))
      put({ id = "g" .. way .. i, x = x, y = y, z = 0, shape = "box", w = long and 1.5 or 0.26, h = long and 0.26 or 1.5, radius = 0.5,
            color = aimed and C.coral or (can and C.stone or C.dim) })
      -- Before it is drawn a line is a dot of ink at its first end, so it grows from there.
      local l = { id = "l" .. way .. i, x = x0, y = y0, z = 2, shape = "box", w = 0.4, h = 0.4, radius = 0.5, color = "#FFFFFF", edge = C.ink, border = 0.13, opacity = 0,
                  ms = 230, delay = down[way .. i] or 0 }
      if seen ~= 0 then
        l.x, l.y, l.color, l.opacity = x, y, SEAT[seen], 1
        if long then l.w = 1.96 else l.h = 1.96 end
        if who == 0 and mine then
          -- Only its owner sees through it.
          l.opacity, l.pulse = 0.4, true
        end
      end
      if seen ~= 0 and aim and aim ~= "fake" then l.color = DARK[seen] end
      put(l)
      if can or aimed then
        taps[#taps + 1] = { x = x, y = y, w = long and 1.4 or 1.1, h = long and 1.1 or 1.4, onTap = pick({ kind = way, i = i }) }
      end
    end
  end

  -- A fake that was found out: it hangs there a moment, then drops.
  for k = 1, kind == "line" and #f.poof or 0 do
    local p = f.poof[k]
    local at, long = line_mid(p), p[1] == "h"
    put({ id = "x" .. f.id .. "." .. k, x = at.x, y = at.y + 14, z = 6, shape = "box", w = long and 1.96 or 0.4, h = long and 0.4 or 1.96, radius = 0.5,
          edge = C.ink, border = 0.13, color = SEAT[p[3]], from = at, delay = 420, style = "drop", enter = "none" })
  end

  -- Boxes the bulldozer opened stand until it is there, then fall down.
  for k = 1, kind == "dozer" and #f.lost or 0 do
    local b, m = f.lost[k][1], mid(f.lost[k][1])
    tile(b, f.lost[k][2], { x = m.x, y = m.y + 14, z = 6, delay = 440, opacity = 1, leave = "none" })
  end

  for r = 1, N + 1 do
    for c = 1, N + 1 do
      put({ id = "d" .. r .. c, x = 2 * c - 1, y = 2 * r - 1, z = 5, shape = "circle", size = 0.62, color = "#FFFFFF", edge = C.ink, border = 0.1 })
    end
  end

  -- The visitors: they come in on one side and leave on the other.
  if kind == "dozer" then
    local m = mid(f.box)
    put({ id = "v" .. f.id, x = U + 6, y = m.y, z = 9, from = { x = -3, y = m.y }, path = { m }, ms = 1100, style = "glide",
          shape = "circle", size = 1.7, color = C.yellow, icon = "agriculture_rounded", ink = C.ink, edge = C.ink, border = 0.04 })
  elseif kind == "thief" then
    local m = mid(f.box)
    put({ id = "v" .. f.id, x = U + 6, y = m.y - 1, z = 9, from = { x = -3, y = m.y + 1 }, path = { m }, ms = 1000, style = "hop", trail = "#FFFFFF@50",
          shape = "circle", size = 1.5, color = C.ink, edge = C.yellow, border = 0.06, icon = "directions_run_rounded", ink = C.yellow })
  end

  local list = {}
  for i = #s.log, 1, -1 do effects_of(s.log[i], me, list) end
  if winner and f then cheer(s, f, winner, 700, list) end
  return {
    type = "sprites", cols = U, rows = U, clip = true,
    items = items, taps = taps, effects = list,
  }
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s.players, ctx.me) or 1
  local aim = aiming(ctx, result)
  local tip = "Draw a line. Close a box and you go again"
  for _, way in ipairs({ "h", "v" }) do
    for i = 1, (N + 1) * N do
      if s.fakes[way][i] == 5 - me then tip = "One of their lines is fake. Which one?" end
    end
  end
  local children = {
    players_bar(s, ctx, me, scores(s), not result and s.turn or nil),
    board_card(board(s, ctx, me, result, aim), aim),
  }
  children[#children + 1] = banner(s, me, result, aim, nil, tip)
  return screen(children)
end

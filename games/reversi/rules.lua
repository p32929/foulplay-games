-- Reversi (Othello) on a 6x6 board, with cheats. The one where nobody is loyal.
--
-- Place a disc so that it traps a line of the opponent's discs between it and
-- one of yours: the trapped discs flip to you. No move? Your turn is skipped.
-- When neither player can move, most discs wins. A move is { cell = 1..36 }.
--
-- Cells hold 0 (empty), 1 or 2 (a disc), 3 (stone) or 4 (a black hole). Stone
-- and holes count for nobody and stop every line.

manifest = {
  cheats = {
    splat  = { cost = 30, cooldown = 6, target = "empty_cell",
               icon = "format_color_fill_rounded", description = "Paint bomb: in 3 moves all discs around it are yours" },
    stone  = { cost = 25, cooldown = 6, target = "opponent_disc",
               icon = "landscape_rounded", description = "Turn their disc to stone. Worth nothing, for ever" },
    mutiny = { cost = 40, cooldown = 8, target = "row",
               icon = "campaign_rounded", description = "A whole row changes sides. Yours too, so choose well" },
    sneak  = { cost = 45, cooldown = 8, target = "empty_cell",
               icon = "nightlight_round", description = "Slip a disc onto any empty cell. Yes, that corner" },
    blackhole = { super = true, target = "cell",
               icon = "cyclone_rounded", description = "Open a black hole. It swallows everything around it" },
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

local S = 6
local STONE, HOLE, FUSE = 3, 4, 3
local DIRS = { { -1, -1 }, { -1, 0 }, { -1, 1 }, { 0, -1 }, { 0, 1 }, { 1, -1 }, { 1, 0 }, { 1, 1 } }

local function at(r, c) return (r - 1) * S + c end
local function row_of(i) return (i - 1) // S + 1 end
local function col_of(i) return (i - 1) % S + 1 end

-- How many steps apart two cells are, for waves.
local function steps(a, b)
  return math.max(math.abs(row_of(a) - row_of(b)), math.abs(col_of(a) - col_of(b)))
end

-- The discs that placing `seat` at `cell` would flip.
local function flips(board, cell, seat)
  local out = {}
  if board[cell] ~= 0 then return out end
  local r0, c0 = row_of(cell), col_of(cell)
  for d = 1, 8 do
    local run = {}
    local r, c = r0 + DIRS[d][1], c0 + DIRS[d][2]
    while r >= 1 and r <= S and c >= 1 and c <= S and board[at(r, c)] == 3 - seat do
      run[#run + 1] = at(r, c)
      r, c = r + DIRS[d][1], c + DIRS[d][2]
    end
    if #run > 0 and r >= 1 and r <= S and c >= 1 and c <= S and board[at(r, c)] == seat then
      for k = 1, #run do out[#out + 1] = run[k] end
    end
  end
  return out
end

local function can_move(board, seat)
  for i = 1, S * S do
    if #flips(board, i, seat) > 0 then return true end
  end
  return false
end

-- The cells around one.
local function around(cell)
  local out = {}
  for d = 1, 8 do
    local r, c = row_of(cell) + DIRS[d][1], col_of(cell) + DIRS[d][2]
    if r >= 1 and r <= S and c >= 1 and c <= S then out[#out + 1] = at(r, c) end
  end
  return out
end

-- A paint bomb goes off: every disc around it is the bomber's now.
local function go_off(s, b, f)
  local cells = {}
  local near = around(b.cell)
  for k = 1, #near do
    if s.board[near[k]] == 3 - b.seat then
      s.board[near[k]] = b.seat
      cells[#cells + 1] = near[k]
    end
  end
  f.blasts[#f.blasts + 1] = { id = b.id, cell = b.cell, seat = b.seat, cells = cells }
end

-- After anything changes: whoever must move but cannot passes. When nobody
-- can, the bombs that are left go off at once, and then it is over.
local function settle(s, f)
  while true do
    if can_move(s.board, s.turn) then return end
    if can_move(s.board, 3 - s.turn) then
      s.turn, s.turns = 3 - s.turn, s.turns + 1
      return
    end
    local b = table.remove(s.bombs, 1)
    if not b then
      s.over = true
      return
    end
    go_off(s, b, f)
  end
end

local function counts(board)
  local n = { 0, 0 }
  for i = 1, S * S do
    if board[i] == 1 or board[i] == 2 then n[board[i]] = n[board[i]] + 1 end
  end
  return n
end

-- ids: which disc lies in a cell. bombs: { cell, seat, left, id } each.
function init(players)
  local board, ids = {}, {}
  for i = 1, S * S do board[i], ids[i] = 0, 0 end
  board[at(3, 3)], board[at(4, 4)] = 2, 2
  board[at(3, 4)], board[at(4, 3)] = 1, 1
  ids[at(3, 3)], ids[at(3, 4)], ids[at(4, 3)], ids[at(4, 4)] = "a", "b", "c", "d"
  return { board = board, ids = ids, bombs = {}, turn = 1, turns = 0, players = players, over = false, last = 0, n = 0, by = 1, log = {} }
end

-- Puts a disc down and flips what it traps. A bomb under it is put out.
local function place(s, kind, seat, cell, trapped)
  local f = event(s, kind, seat, { cell = cell, cells = trapped, blasts = {} })
  s.board[cell], s.ids[cell], s.last = seat, s.n, cell
  for k = 1, #trapped do s.board[trapped[k]] = seat end
  for k = #s.bombs, 1, -1 do
    if s.bombs[k].cell == cell then
      table.remove(s.bombs, k)
      f.fizzle = true
    end
  end
  return f
end

function move(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if seat ~= s.turn then return nil, "not your turn" end
  if not whole(a.cell, 1, S * S) then return nil, "pick a cell" end
  if s.board[a.cell] ~= 0 then return nil, "that cell is taken" end
  local trapped = flips(s.board, a.cell, seat)
  if #trapped == 0 then return nil, "that move flips nothing" end
  local f = place(s, "place", seat, a.cell, trapped)
  -- Every move burns the fuses down.
  local left = {}
  for k = 1, #s.bombs do
    local b = s.bombs[k]
    b.left = b.left - 1
    if b.left > 0 then left[#left + 1] = b else go_off(s, b, f) end
  end
  s.bombs = left
  s.turn, s.turns = 3 - seat, s.turns + 1
  settle(s, f)
  return s
end

-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.turns end

function outcome(s)
  if not s.over then return nil end
  local n = counts(s.board)
  if n[1] == n[2] then return { draw = true } end
  local w = n[1] > n[2] and 1 or 2
  return { winner = s.players[w], score = n[w], message = n[w] .. " to " .. n[3 - w] }
end

-- ── cheats ──────────────────────────────────────────────────────────────────

-- Every cheat can be answered: none may end the match, or take a player's last
-- discs (with fewer than 3 the next move would wipe them out).
-- `had` is how many they had before it.
local function fair(s, seat, had)
  if s.over then return nil, "that would end the match. Leave them a move" end
  local left = counts(s.board)[3 - seat]
  if left < 3 and left < had then return nil, "leave them at least 3 discs" end
  return s
end

local function has_bomb(s, cell)
  for k = 1, #s.bombs do
    if s.bombs[k].cell == cell then return true end
  end
  return false
end

function cheat_splat(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if not whole(a.cell, 1, S * S) then return nil, "pick a cell" end
  if s.board[a.cell] ~= 0 then return nil, "that cell is taken" end
  if has_bomb(s, a.cell) then return nil, "there is a bomb already" end
  event(s, "splat", seat, { cell = a.cell, cells = {}, blasts = {} })
  s.bombs[#s.bombs + 1] = { cell = a.cell, seat = seat, left = FUSE, id = "p" .. s.n }
  return s
end

function cheat_stone(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  local had = counts(s.board)[3 - seat]
  if not whole(a.cell, 1, S * S) then return nil, "pick a disc" end
  if s.board[a.cell] == seat then return nil, "that disc is yours" end
  if s.board[a.cell] ~= 3 - seat then return nil, "there is no disc there" end
  s.board[a.cell] = STONE
  settle(s, event(s, "stone", seat, { cell = a.cell, cells = {}, blasts = {} }))
  return fair(s, seat, had)
end

function cheat_mutiny(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  local had = counts(s.board)[3 - seat]
  if not whole(a.row, 1, S) then return nil, "pick a row" end
  local cells, theirs = {}, false
  for c = 1, S do
    local i = at(a.row, c)
    if s.board[i] == 1 or s.board[i] == 2 then
      if s.board[i] ~= seat then theirs = true end
      s.board[i] = 3 - s.board[i]
      cells[#cells + 1] = i
    end
  end
  if not theirs then return nil, "none of theirs in that row" end
  settle(s, event(s, "mutiny", seat, { row = a.row, cells = cells, blasts = {} }))
  return fair(s, seat, had)
end

-- A disc anywhere, also where a move would trap nothing. Not your turn's move.
function cheat_sneak(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  local had = counts(s.board)[3 - seat]
  if not whole(a.cell, 1, S * S) then return nil, "pick a cell" end
  if s.board[a.cell] ~= 0 then return nil, "that cell is taken" end
  settle(s, place(s, "sneak", seat, a.cell, flips(s.board, a.cell, seat)))
  return fair(s, seat, had)
end

-- The super. The hole stays; the cells around it are free again.
function cheat_blackhole(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  local had = counts(s.board)[3 - seat]
  if not whole(a.cell, 1, S * S) then return nil, "pick a cell" end
  if s.board[a.cell] == HOLE then return nil, "there is a hole already" end
  local near = around(a.cell)
  near[#near + 1] = a.cell
  local eaten = {}
  for k = 1, #near do
    local i = near[k]
    if s.board[i] ~= 0 and s.board[i] ~= HOLE then
      eaten[#eaten + 1] = { id = s.ids[i], cell = i, was = s.board[i] }
      s.board[i], s.ids[i] = 0, 0
    end
    for j = #s.bombs, 1, -1 do
      if s.bombs[j].cell == i then table.remove(s.bombs, j) end
    end
  end
  if #eaten == 0 then return nil, "nothing there to swallow" end
  s.board[a.cell] = HOLE
  local f = event(s, "blackhole", seat, { cell = a.cell, cells = {}, blasts = {}, eaten = eaten })
  s.ids[a.cell], s.last = "o" .. s.n, 0
  settle(s, f)
  return fair(s, seat, had)
end

-- From every cell in every direction: the cells up to the edge, then a 0 (where
-- no board has anything).
local RAYS = {}
for i = 1, S * S do
  RAYS[i] = {}
  for d = 1, 8 do
    local ray, r, c = {}, row_of(i) + DIRS[d][1], col_of(i) + DIRS[d][2]
    while r >= 1 and r <= S and c >= 1 and c <= S do
      ray[#ray + 1] = at(r, c)
      r, c = r + DIRS[d][1], c + DIRS[d][2]
    end
    ray[#ray + 1] = 0
    if #ray > 2 then RAYS[i][#RAYS[i] + 1] = ray end
  end
end

-- What a cheat can be aimed at (rows for the mutiny, cells for the rest): only
-- what fair() would allow. Tried on the board itself and put back, which is a lot
-- cheaper than a copy for every cell.
local function targets(s, me, aim)
  local ok, b, them = {}, s.board, 3 - me
  local had = counts(b)[them]
  -- Can anybody still move? The cell found last time is mostly still one, so it
  -- is asked first. Both seats at once: a run of one colour that ends in the other.
  local last = 1
  local function open(i)
    if b[i] ~= 0 then return false end
    for _, ray in ipairs(RAYS[i]) do
      local v = b[ray[1]]
      if v == 1 or v == 2 then
        local k = 2
        while b[ray[k]] == v do k = k + 1 end
        if b[ray[k]] == 3 - v then return true end
      end
    end
    return false
  end
  local function alive()
    if open(last) then return true end
    for i = 1, S * S do
      if open(i) then
        last = i
        return true
      end
    end
    return false
  end
  -- Would the board be fair with these cells set to new values?
  local function try(cells, new)
    local was, lost = {}, 0
    for k = 1, #cells do
      local i = cells[k]
      was[k] = b[i]
      if was[k] == them then lost = lost + 1 end
      if new[k] == them then lost = lost - 1 end
      b[i] = new[k]
    end
    local good = (lost <= 0 or had - lost >= 3) and alive()
    for k = 1, #cells do b[cells[k]] = was[k] end
    return good
  end
  if aim == "mutiny" then
    for r = 1, S do
      local cells, new, theirs = {}, {}, false
      for c = 1, S do
        local v = b[at(r, c)]
        if v == 1 or v == 2 then
          cells[#cells + 1], new[#new + 1] = at(r, c), 3 - v
          theirs = theirs or v == them
        end
      end
      ok[r] = theirs and try(cells, new)
    end
    return ok
  end
  for i = 1, S * S do
    if aim == "splat" then
      ok[i] = b[i] == 0 and not has_bomb(s, i)
    elseif aim == "stone" then
      ok[i] = b[i] == them and try({ i }, { STONE })
    elseif aim == "sneak" and b[i] == 0 then
      local cells, new = flips(b, i, me), {}
      cells[#cells + 1] = i
      for k = 1, #cells do new[k] = me end
      ok[i] = try(cells, new)
    elseif aim == "blackhole" and b[i] ~= HOLE then
      local cells, new, food = {}, {}, b[i] ~= 0
      for _, c in ipairs(around(i)) do
        if b[c] ~= 0 and b[c] ~= HOLE then cells[#cells + 1], new[#new + 1], food = c, 0, true end
      end
      cells[#cells + 1], new[#new + 1] = i, HOLE
      ok[i] = food and try(cells, new)
    end
  end
  return ok
end

-- ── screen ──────────────────────────────────────────────────────────────────

local VOID = "#B388FF"
local RING, OUT = { "#009399", "#99005C" }, { "#18494B", "#4B1837" }   -- the ring on a disc; a disc that is out of it

local function spot(i) return { x = col_of(i), y = row_of(i) } end

-- When each flipped disc turns over (a wave), and when all of it is done.
local function waves(f)
  local turn, last = {}, 0
  if f == nil then return turn, last end
  local first = f.kind == "sneak" and 420 or 230
  for k = 1, #f.cells do
    local i = f.cells[k]
    turn[i] = f.kind == "mutiny" and 120 + col_of(i) * 80 or first + (steps(i, f.cell) - 1) * 90
    last = math.max(last, turn[i])
  end
  local base = last
  for k = 1, #f.blasts do
    local b = f.blasts[k]
    b.at = base + 380 + (k - 1) * 260
    for j = 1, #b.cells do turn[b.cells[j]] = b.at + 60 end
    last = b.at + 60
  end
  return turn, last
end

-- Words float up most of a cell and stop on the edge above theirs (below it in
-- the top row).
local function word(i) return { x = col_of(i), y = i <= S and 2.35 or row_of(i) + 0.15 } end

local function effects_of(f, list)
  local add = adder(f, list)
  local color, here = SEAT[f.seat], f.cell and spot(f.cell) or nil
  local turn = waves(f)
  if f.kind == "place" or f.kind == "sneak" then
    local id = tostring(f.id)
    if f.kind == "sneak" then
      add({ fx = "smoke", at = here, color = "#6B5299", size = 1.2, sound = "whoosh" })
      add({ fx = "text", land = id, at = word(f.cell), text = "SNEAKY!", color = color, size = 0.8 })
    end
    add({ fx = "shockwave", land = id, at = here, size = 0.8, color = color, sound = "place", buzz = "medium", power = 0.7 })
    add({ fx = "kick", land = id, power = 0.35 })
    for k = 1, least(#f.cells, 8) do
      add({ fx = "sparks", at = spot(f.cells[k]), delay = turn[f.cells[k]] + 190, count = 5, size = 0.5, color = color, sound = "tap" })
    end
    if #f.cells >= 4 then
      add({ fx = "text", at = word(f.cell), delay = 520, text = "+" .. #f.cells, color = color, size = 1 })
    end
    if f.fizzle then
      add({ fx = "smoke", at = here, delay = 180, size = 1.1, sound = "freeze" })
      add({ fx = "text", at = word(f.cell), delay = 200, text = "DEFUSED!", color = "#FFFFFF", size = 0.8 })
    end
  elseif f.kind == "mutiny" then
    add({ fx = "slash", at = { x = S / 2 + 0.5, y = f.row }, angle = 0, size = 3.2, color = C.yellow, sound = "steal", buzz = "heavy" })
    add({ fx = "shake", power = 0.5 })
    for k = 1, #f.cells do
      add({ fx = "sparks", at = spot(f.cells[k]), delay = turn[f.cells[k]] + 190, count = 7, size = 0.6, color = C.yellow, sound = "pop" })
    end
    add({ fx = "text", at = { x = S / 2 + 0.5, y = word(at(f.row, 1)).y }, text = "MUTINY!", color = C.yellow, size = 0.9, delay = 100 })
  elseif f.kind == "splat" then
    add({ fx = "shockwave", land = "p" .. f.id, at = here, size = 0.7, color = color, sound = "place", buzz = "medium" })
    add({ sound = "fire", land = "p" .. f.id, delay = 80 })
    add({ fx = "text", land = "p" .. f.id, at = word(f.cell), text = "TICK TICK...", color = color, size = 0.7 })
  elseif f.kind == "stone" then
    add({ fx = "beam", at = { anchor = "seat" .. f.seat }, to = here, color = "#FFFFFF", size = 0.6, ms = 380, sound = "zap", buzz = "medium" })
    add({ fx = "smoke", at = here, delay = 180, color = "#FFFFFF@50", sound = "hit" })
    add({ fx = "sparks", at = here, delay = 180, color = "#FFFFFF", count = 12 })
    add({ fx = "text", at = word(f.cell), delay = 180, text = "PETRIFIED!", color = "#FFFFFF", size = 0.8 })
  elseif f.kind == "blackhole" then
    add({ fx = "slow", ms = 500, sound = "whoosh", buzz = "heavy" })
    add({ fx = "glow", at = here, color = VOID, size = 4, ms = 1300 })
    add({ fx = "shake", power = 0.7 })
    for k = 1, #f.eaten do add({ sound = "pop", delay = 380 + k * 80, buzz = "light" }) end
    add({ fx = "shockwave", at = here, size = 2.6, color = VOID, delay = 1150, sound = "explode", buzz = "heavy" })
    add({ fx = "shake", power = 1, delay = 1150 })
    add({ fx = "text", at = here, text = "GULP!", color = "#D9C4FF", size = 1.3, delay = 1150 })
  end
  for k = 1, #f.blasts do
    local b = f.blasts[k]
    add({ fx = "explode", at = spot(b.cell), color = SEAT[b.seat], size = 1.7, delay = b.at })
    add({ fx = "burst", at = spot(b.cell), color = SEAT[b.seat], size = 2.6, count = 40, delay = b.at, sound = false })
    add({ fx = "text", at = spot(b.cell), text = "SPLAT!", color = SEAT[b.seat], size = 1.4, delay = b.at + 60 })
  end
end

-- The winner's discs ripple, one diagonal after the other. (The app shows the
-- result card 1.9 s after the last move: all is said by then.)
local function cheer(s, f, winner, wait, list)
  local add = adder({ id = f.id .. "w" }, list)
  for d = 2, 2 * S, 2 do
    local x = math.max(1, least(S, d / 2))
    add({ fx = "sparks", at = { x = x, y = x }, delay = wait + 300 + d * 45, count = 14, size = 1, color = SEAT[winner], sound = "coin" })
  end
  local n = counts(s.board)
  add({ fx = "shockwave", at = "center", delay = least(wait + 850, 1200), size = 4, color = SEAT[winner], buzz = "heavy" })
  add({ fx = "text", at = "center", delay = least(wait + 850, 1200), text = n[winner] .. " TO " .. n[3 - winner] .. "!", color = "#FFFFFF", size = 1.3 })
end

local function board(s, me, result, aim)
  local f, items, taps = s.log[1], {}, {}
  local kind = f and f.kind or ""
  local turn, last = waves(f)
  -- What comes next waits until everything has turned over.
  local settled = kind == "blackhole" and 1300 or (last > 0 and last + 400 or 200)
  local winner = result and result.score and (result.winner == s.players[1] and 1 or 2) or nil

  local ok = aim and targets(s, me, aim) or {}
  for i = 1, S * S do
    local v, x, y = s.board[i], col_of(i), row_of(i)
    if v == HOLE then
      items[#items + 1] = { id = s.ids[i], x = x, y = y, z = 1, shape = "circle", size = 0.92, color = "#000000", edge = VOID, border = 0.09,
                            icon = "cyclone_rounded", ink = "#B388FF", spin = 0.5, enter = "grow", leave = "none" }
    elseif v ~= 0 then
      local target = ok[aim == "mutiny" and row_of(i) or i] and not (aim == "mutiny" and v == STONE)
      local m = {
        id = s.ids[i], x = x, y = y, z = 2, change = "flip", style = "drop", from = { x = x, y = y - 1.6 },
        color = v == STONE and C.stone or SEAT[v], shape = v == STONE and "hex" or nil,
        icon = v == STONE and "lock_rounded" or nil, ink = RING[v] or C.white,
        delay = turn[i] or (kind == "stone" and f.cell == i and 180) or 0,
      }
      if kind == "sneak" and f.cell == i then
        -- It slips in from the side of the board, in the dark.
        m.style, m.from, m.arc, m.ms = "glide", { x = x <= S / 2 and -1 or S + 2, y = y + 0.6 }, 0.6, 420
      end
      if winner then
        -- (The last disc still has to land, and what it traps to turn over.)
        if turn[i] == nil and s.ids[i] ~= f.id then
          m.delay, m.bump = settled + (x + y) * 45, v == winner and "w" or nil
        end
      end
      items[#items + 1] = m
      if (aim and not target) or (winner and v ~= winner) then
        -- A dark one on top of it: this disc does not count now. (Its own colour
        -- stays, or it would turn over.)
        items[#items + 1] = { id = "z" .. s.ids[i], x = x, y = y, z = 2.5, color = OUT[v] or C.dim, shape = m.shape, icon = m.icon, ink = m.ink,
                              delay = winner and settled + (x + y) * 45 or 0, enter = "fade", leave = "fade" }
      end
      if i == s.last and not result then
        items[#items + 1] = { id = "l" .. s.ids[i], x = x, y = y, z = 3, shape = "circle", size = 0.3, color = C.white, icon = "none", delay = 260, leave = "fade" }
      end
      if aim == "stone" and target then
        items[#items + 1] = { id = "t" .. i, x = x, y = y, z = 3, shape = "circle", size = 0.96, color = "#00000000", edge = C.coral, border = 0.11, icon = "none", pulse = true }
        taps[#taps + 1] = { x = x, y = y, onTap = pick({ cell = i }) }
      end
    elseif (aim == "splat" or aim == "sneak") and ok[i] then
      items[#items + 1] = { id = "a" .. i, x = x, y = y, shape = "box", size = 0.9, radius = 0.16, color = C.cell, edge = C.coral, border = 0.06, icon = "none", enter = "fade" }
      taps[#taps + 1] = { x = x, y = y, onTap = pick({ cell = i }) }
    elseif not result and not aim and s.turn == me and #flips(s.board, i, me) > 0 then
      items[#items + 1] = { id = "h" .. i, x = x, y = y, shape = "circle", size = 0.4, color = C.mint, border = 0.08, icon = "none", delay = settled }
      taps[#taps + 1] = { x = x, y = y, onTap = pick({ cell = i }) }
    end
    if aim == "blackhole" and ok[i] then
      taps[#taps + 1] = { x = x, y = y, onTap = pick({ cell = i }) }
    end
  end

  for k = 1, #s.bombs do
    local b = s.bombs[k]
    items[#items + 1] = { id = b.id, x = col_of(b.cell), y = row_of(b.cell), z = 4, shape = "circle", size = 0.74, color = C.ink, icon = "none",
                          edge = SEAT[b.seat], border = 0.1, text = tostring(b.left), ink = "#FFFFFF", bump = b.left, pulse = b.left == 1,
                          style = "drop", from = { x = col_of(b.cell), y = row_of(b.cell) - 2 }, leave = "burst" }
  end

  -- A bomb that went off sits there until it does.
  for k = 1, f and #f.blasts or 0 do
    local b = f.blasts[k]
    local x, y = col_of(b.cell), row_of(b.cell)
    items[#items + 1] = { id = b.id, x = x, y = y, z = 4, shape = "circle", size = 1, color = C.ink, icon = "none", edge = SEAT[b.seat],
                          border = 0.09, text = "0", ink = "#FFFFFF", pulse = true, opacity = 0, delay = b.at, leave = "none" }
  end

  -- Swallowed discs circle in and shrink to nothing.
  for k = 1, kind == "blackhole" and #f.eaten or 0 do
    local e, h = f.eaten[k], spot(f.cell)
    local dx, dy = col_of(e.cell) - h.x, row_of(e.cell) - h.y
    items[#items + 1] = { id = e.id, x = h.x, y = h.y, z = 5, size = 0.05, color = e.was == STONE and C.stone or SEAT[e.was], ink = RING[e.was] or C.ink, change = "fade",
                          icon = e.was == STONE and "lock_rounded" or nil,
                          shape = e.was == STONE and "hex" or nil,
                          path = { { x = h.x - dy * 0.8, y = h.y + dx * 0.8 }, { x = h.x - dx * 0.5, y = h.y - dy * 0.5 } },
                          ms = 620, delay = k * 45, style = "glide", leave = "none" }
  end

  if aim == "mutiny" then
    for r = 1, S do
      if ok[r] then
        items[#items + 1] = { id = "r" .. r, x = S / 2 + 0.5, y = r, z = 0, shape = "box", w = S - 0.06, h = 0.92, color = "#00000000", icon = "none",
                              radius = 0.16, edge = C.coral, border = 0.06, enter = "fade" }
        taps[#taps + 1] = { x = S / 2 + 0.5, y = r, w = S, onTap = pick({ row = r }) }
      end
    end
  end

  local list = {}
  for i = #s.log, 1, -1 do effects_of(s.log[i], list) end
  if winner and f then cheer(s, f, winner, last, list) end
  return {
    type = "sprites", cols = S, rows = S,
    each = { shape = "circle", size = 0.84, edge = C.ink, border = 0.045, icon = "trip_origin_rounded" },
    grid = { color = C.cell, gap = 0.05, radius = 0.14 },
    items = items, taps = taps, effects = list,
  }
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s.players, ctx.me) or 1
  local aim = aiming(ctx, result)
  local tip = "Tap a mint dot. Discs you trap become yours"
  for k = 1, #s.bombs do
    if s.bombs[k].seat ~= me then tip = "Paint bomb! A disc on top of it stops it" end
  end
  local children = {
    players_bar(s, ctx, me, counts(s.board), not result and s.turn or nil),
    board_card(board(s, me, result, aim), aim),
  }
  children[#children + 1] = banner(s, me, result, aim, nil, tip)
  return screen(children)
end

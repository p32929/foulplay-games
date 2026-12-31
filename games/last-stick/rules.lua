-- Last Stick (Nim), with cheats, played with matches.
--
-- Three piles of matches. On your turn take 1 to 3 from one pile, always from
-- the right end. Whoever takes the very last real stick wins. A move is
-- { pile = p, take = n }. What you take is thrown on your own heap.
--
--   glue     the other player can pull only one stick from that pile, once
--   fire     a burning pile loses its left stick after every turn, down to one
--   fake     a firecracker that looks like a stick. Whoever else grabs it: bang,
--            everything they reached for stays, and their turn is over. It is
--            not a real stick, so it never decides who took the last one.
--   toss     two sticks from the other player's heap go back on a pile
--   twice    two turns in a row
--   tornado  every stick lands somewhere new, and then it is your turn. There
--            are always enough sticks left after it that nobody wins at once.

manifest = {
  cheats = {
    glue    = { cost = 15, cooldown = 3, target = "pile",
                icon = "water_drop_rounded", description = "Glue a pile: they can pull only one stick out of it" },
    fake    = { cost = 20, cooldown = 4, target = "pile",
                icon = "dangerous_rounded", description = "Hide a firecracker in a pile. They grab it: BANG, turn over" },
    toss    = { cost = 20, cooldown = 3, target = "pile",
                icon = "add_circle_rounded", description = "Throw two of their sticks back on a pile" },
    fire    = { cost = 25, cooldown = 4, target = "pile",
                icon = "local_fire_department_rounded", description = "Set a pile on fire: it loses a stick after every turn" },
    twice   = { cost = 35, cooldown = 4, target = "none",
                icon = "fast_forward_rounded", description = "Your turn: take sticks twice in a row" },
    tornado = { super = true, target = "none",
                icon = "cyclone_rounded", description = "Every stick flies to a new place, and it is your turn" },
  },
  rewards = { meter_cheat = 40, meter_hit = 10 },   -- a match has few turns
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

-- Motion (the app animates it; see GUIDE.md, "Motion"). `to` and `from` are
-- poses: opacity, scale, sx, sy, x, y (in the child's own size), rotate (in
-- turns). `opts`: ms, delay, curve, loop, key.
local function motion(child, to, from, opts)
  local m = { type = "motion", child = child, from = from }
  for k, v in pairs(to or {}) do m[k] = v end
  for k, v in pairs(opts or {}) do m[k] = v end
  return m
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

-- ── rules ───────────────────────────────────────────────────────────────────

local MAX_TAKE, MAX_PILE, PILES = 3, 9, 3
local START = { 4, 6, 8 }
local STORM = 7   -- a tornado leaves at least this many sticks on the table

local function whole(n, lo, hi)
  return type(n) == "number" and n == math.floor(n) and n >= lo and n <= hi
end

-- Real sticks on the table; firecrackers do not count.
local function total(s)
  local n = 0
  for p = 1, PILES do
    for _, k in ipairs(s.piles[p]) do
      if k.fake == 0 then n = n + 1 end
    end
  end
  return n
end

-- Remembers what happened, for the screen. The last three: when two actions
-- arrive in the same moment only the newer screen is drawn.
local function event(s, kind, t)
  s.n = s.n + 1
  t = t or {}
  t.kind, t.id = kind, s.n
  s.log = { t, s.log[1], s.log[2] }
  return t
end

local function new_stick(s, fake)
  s.made = s.made + 1
  return { id = s.made, fake = fake or 0 }
end

-- piles   lists of { id, fake }, left to right; fake = who hid it, 0 = a real stick
-- heap    the ids each seat has taken
-- glue    per pile: the seat that is stuck there, 0 = nobody
-- fire    per pile: is it burning
function init(players)
  local s = { piles = {}, heap = { {}, {} }, glue = { 0, 0, 0 }, fire = { false, false, false }, made = 0,
              turn = 1, turns = 0, players = players, extra = 0, winner = 0, n = 0, log = {} }
  for p = 1, PILES do
    s.piles[p] = {}
    for k = 1, START[p] do s.piles[p][k] = new_stick(s) end
  end
  return s
end

-- Every burning pile loses its left stick, and goes out at the last one. It
-- never eats the last real stick of all: that one must be taken.
local function burn(s)
  local gone = {}
  for p = 1, PILES do
    local pile = s.piles[p]
    if s.fire[p] and #pile > 1 and (pile[1].fake ~= 0 or total(s) > 1) then
      gone[#gone + 1] = { pile = p, id = pile[1].id }
      table.remove(pile, 1)
    end
    if #pile <= 1 then s.fire[p] = false end
  end
  return gone
end

function move(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if seat ~= s.turn then return nil, "not your turn" end
  if not whole(a.pile, 1, PILES) then return nil, "pick a pile" end
  if not whole(a.take, 1, MAX_TAKE) then return nil, "take 1 to 3 sticks" end
  local pile = s.piles[a.pile]
  if a.take > #pile then return nil, "not that many sticks in the pile" end
  if s.glue[a.pile] == seat then
    if a.take > 1 then return nil, "glued: only one comes loose" end
    s.glue[a.pile] = 0
  end

  local bang
  for i = #pile - a.take + 1, #pile do
    if pile[i].fake ~= 0 and pile[i].fake ~= seat then bang = i end
  end
  local e
  if bang then
    e = event(s, "bang", { seat = seat, pile = a.pile, at = bang, take = a.take })
    table.remove(pile, bang)
    s.extra, s.turn, s.turns = 0, 3 - seat, s.turns + 1
  else
    local ids, heap = {}, s.heap[seat]
    for _ = 1, a.take do
      local k = table.remove(pile)
      if k.fake == 0 then
        heap[#heap + 1] = k.id
        ids[#ids + 1] = k.id
      end
    end
    e = event(s, "take", { seat = seat, pile = a.pile, ids = ids })
    if total(s) == 0 then
      s.winner = seat
      return s
    end
    if s.extra > 0 then s.extra = s.extra - 1 else s.turn = 3 - seat end
    s.turns = s.turns + 1
  end
  if #pile == 0 then s.glue[a.pile] = 0 end
  e.burnt = burn(s)
  return s
end

-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.turns end

function outcome(s)
  if s.winner ~= 0 then return { winner = s.players[s.winner], message = "The last stick decides" } end
  return nil
end

-- ── cheats ──────────────────────────────────────────────────────────────────

-- Why this cheat cannot hit pile `p`, or nil when it can. The screen offers
-- exactly the piles this allows.
local function wrong_pile(s, cheat, p, seat)
  if not whole(p, 1, PILES) then return "pick a pile" end
  local n = #s.piles[p]
  if cheat == "toss" then return n + 2 > MAX_PILE and "that pile is full" or nil end
  if n == 0 then return "that pile is empty" end
  if cheat == "glue" and s.glue[p] == 3 - seat then return "already glued" end
  if cheat == "fake" and n + 1 > MAX_PILE then return "that pile is full" end
  if cheat == "fire" and s.fire[p] then return "already burning" end
  if cheat == "fire" and n < 3 then return "too small to burn" end
  return nil
end

function cheat_glue(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  local why = wrong_pile(s, "glue", a.pile, seat)
  if why then return nil, why end
  s.glue[a.pile] = 3 - seat
  event(s, "glue", { seat = seat, pile = a.pile })
  return s
end

function cheat_fire(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  local why = wrong_pile(s, "fire", a.pile, seat)
  if why then return nil, why end
  s.fire[a.pile] = true
  event(s, "fire", { seat = seat, pile = a.pile })
  return s
end

-- The pile is mixed while the firecracker slips in, so watching the board does
-- not give it away. It ends up where the next hand will reach.
function cheat_fake(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  local why = wrong_pile(s, "fake", a.pile, seat)
  if why then return nil, why end
  local pile = s.piles[a.pile]
  for i = #pile, 2, -1 do
    local j = math.random(i)
    pile[i], pile[j] = pile[j], pile[i]
  end
  local reach = #pile < 2 and #pile or 2
  table.insert(pile, #pile + 1 - math.random(0, reach), new_stick(s, seat))
  event(s, "fake", { seat = seat, pile = a.pile })
  return s
end

function cheat_toss(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  local why = wrong_pile(s, "toss", a.pile, seat)
  if why then return nil, why end
  local ids, heap, pile = {}, s.heap[3 - seat], s.piles[a.pile]
  for k = 1, 2 do
    -- Nothing taken yet: the sticks come from a fresh box.
    local id = table.remove(heap)
    pile[#pile + 1] = id and { id = id, fake = 0 } or new_stick(s)
    ids[k] = pile[#pile].id
  end
  event(s, "toss", { seat = seat, pile = a.pile, ids = ids })
  return s
end

function cheat_twice(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat ~= s.turn then return nil, "use it on your turn" end
  if s.extra > 0 then return nil, "already taking twice" end
  s.extra = 1
  event(s, "twice", { seat = seat })
  return s
end

function cheat_tornado(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  local all = {}
  for p = 1, PILES do
    for _, k in ipairs(s.piles[p]) do all[#all + 1] = k end
    s.piles[p], s.glue[p], s.fire[p] = {}, 0, false
  end
  -- The heaps are swept up too, the bigger one first.
  while #all < STORM do
    local heap = #s.heap[1] >= #s.heap[2] and s.heap[1] or s.heap[2]
    local id = table.remove(heap)
    all[#all + 1] = id and { id = id, fake = 0 } or new_stick(s)
  end
  for i = #all, 1, -1 do
    local k = table.remove(all, math.random(i))
    local p
    -- One each first, so no pile is empty.
    if i <= PILES and #s.piles[i] == 0 then p = i else
      repeat p = math.random(PILES) until #s.piles[p] < MAX_PILE
    end
    table.insert(s.piles[p], k)
  end
  if s.turn ~= seat then s.turns = s.turns + 1 end
  s.turn, s.extra = seat, 0
  event(s, "tornado", { seat = seat })
  return s
end

-- ── screen ──────────────────────────────────────────────────────────────────

local COLS, ROWS = 10, 9
local ORANGE, SLIME, HEAD, WOOD = "#FF7A2A", "#A6E22E", "#FF6B6B", "#FFD0BC"
local function row_y(p) return 0.95 + p * 2.35 end
local function stick_x(k) return 1.9 + (k - 1) * 0.9 end

-- One match: a head and a wooden stick, with ink edges. It shrinks while it
-- flies to a heap.
local function match(head, wood, mark, scale)
  local edge = { color = C.ink, width = 2 }
  return motion({ type = "column", crossAxisAlignment = "stretch", children = {
    { type = "expanded", flex = 4, child = box(mark and { type = "center", child = mark } or nil, head, 9, edge) },
    { type = "expanded", flex = 7, child = { type = "padding", padding = { left = 4, right = 4 },
      child = box(nil, wood, 3, edge) } },
  } }, { scale = scale or 1 }, nil, { ms = 480 })
end

local PLAIN = match(HEAD, WOOD)
local QUIET = match("#994040", "#996049")                               -- out of reach this turn
local TAKEN = match(HEAD, WOOD, nil, 0.68)
local HIDDEN = match("#FF6B6B@85", "#FFD0BC@95")                       -- a sharp eye sees the darker head
local HIDDEN_QUIET = match("#994040@85", "#996049@95")
local MINE = match(C.cell, C.yellow, icon("close_rounded", 14, C.coral))

local function effects_of(s, f, me, won, list)
  local n = 0
  local function add(e)
    n = n + 1
    e.id = "e" .. f.id .. "." .. n
    list[#list + 1] = e
  end
  local k, color = f.kind, SEAT[f.seat]
  local spot = f.pile and { x = f.pile and stick_x(#s.piles[f.pile] / 2 + 0.5), y = row_y(f.pile) }
  for _, b in ipairs(f.burnt or {}) do
    local at = { x = stick_x(1), y = row_y(b.pile) }
    add({ fx = "fire", at = at, size = 1.6, ms = 500, color = ORANGE, delay = 150 })
    add({ fx = "smoke", at = at, size = 1.4, delay = 350 })
  end
  if k == "take" then
    add({ sound = "whoosh" })
    add({ fx = "kick", power = 0.12 + 0.1 * #f.ids, angle = 0.75 })
    for i = 1, #f.ids do
      local id = "s" .. f.ids[i]
      add({ fx = "sparks", land = id, size = 0.8, count = 6, color = color, sound = "place", buzz = "light" })
    end
    if won then
      local last = "s" .. f.ids[#f.ids]
      add({ fx = "slow", ms = 550 })
      add({ fx = "stop", land = last, ms = 120 })
      add({ fx = "hit", land = last, size = 2.4, color = color })
      add({ fx = "shake", land = last, power = 0.8 })
      add({ fx = "text", land = last, at = { x = 5.5, y = 4.2 }, text = "LAST STICK!", size = 1.7, color = C.white, ms = 1100 })
      for i = 1, 5 do
        add({ fx = "fire", land = last, at = { x = 1.5 + i * 1.35, y = 7.5 }, delay = 120 + i * 90, size = 2.4, ms = 1300, color = color,
              sound = i == 1 and "fire" or false })
      end
    end
  elseif k == "bang" then
    local at = { x = stick_x(f.at), y = row_y(f.pile) }
    add({ fx = "explode", at = at, size = 2.2, color = ORANGE })
    add({ fx = "flash", color = "#FFBC94", power = 0.4 })
    add({ fx = "confetti", at = at, size = 1.5, count = 30 })
    add({ fx = "text", at = { x = 5.5, y = row_y(f.pile) }, text = f.seat == me and "FAKE! NO STICKS" or "THEY GRABBED IT!",
          size = 1.15, color = C.yellow, delay = 120, ms = 1000 })
  elseif k == "glue" then
    for i = 1, 3 do
      add({ fx = "burst", at = { x = stick_x(i * #s.piles[f.pile] / 3), y = row_y(f.pile) + 0.5 }, size = 1.5, color = SLIME, delay = i * 70 })
    end
  elseif k == "fire" then
    add({ fx = "beam", at = { anchor = "seat" .. f.seat }, to = { x = stick_x(1), y = row_y(f.pile) }, color = ORANGE, sound = "whoosh" })
    add({ fx = "fire", at = { x = stick_x(1), y = row_y(f.pile) }, size = 2.3, ms = 1300, color = ORANGE, delay = 160 })
    add({ fx = "shake", power = 0.35, delay = 160 })
  elseif k == "fake" then
    add({ fx = "smoke", at = spot, size = 3, sound = "whoosh", buzz = "light" })
  elseif k == "toss" then
    add({ sound = "steal" })
    for i = 1, #f.ids do
      add({ fx = "shockwave", land = "s" .. f.ids[i], size = 1.1, color = color, sound = "place", buzz = "medium" })
      add({ fx = "kick", land = "s" .. f.ids[i], power = 0.3 })
    end
  elseif k == "twice" then
    add({ fx = "text", at = { x = 5.5, y = 4.5 }, text = "TWICE!", size = 2, color = C.yellow, sound = "whoosh", buzz = "medium" })
  elseif k == "tornado" then
    add({ fx = "shake", power = 1, sound = "whoosh", buzz = "heavy" })
    for i = 1, 6 do
      add({ fx = "smoke", at = { x = 1.5 + i * 1.2, y = 3 + (i % 3) * 2 }, size = 3, delay = i * 90 })
    end
    add({ fx = "hit", at = "center", size = 3, color = color, delay = 850 })
  end
end

local function board(s, me, result, cheat, my_turn)
  local items, taps, fx = {}, {}, {}
  local function add(t) items[#items + 1] = t end
  local last = s.log[1] or { kind = "none", id = 0 }
  local storm = last.kind == "tornado"

  -- The heaps of what each player took, each on its own tray.
  for seat = 1, 2 do
    add({ id = "tray" .. seat, x = seat == 1 and 2.98 or 8.02, y = 1.32, w = 4.8, h = 1.6, z = -5, shape = "box", radius = 0.14, color = C.cell2, enter = "none" })
    local dir = seat == 1 and 1 or -1
    for i, id in ipairs(s.heap[seat]) do
      local new = last.kind == "take" and last.seat == seat and i > #s.heap[seat] - #last.ids
      add({ id = "s" .. id, x = 5.5 - dir * (4.62 - (i - 1) * 0.31), y = 1.27 + (i % 2) * 0.1, w = 0.66, h = 1.9, z = 30 + i,
            rotate = dir * (1 + (i % 3 - 1) * 0.05), arc = 1.3, ms = 520, child = TAKEN,
            delay = new and (i - #s.heap[seat] + #last.ids - 1) * 90 or 0,
            bump = s.winner == seat and "won" or nil })
    end
  end

  for p = 1, PILES do
    local pile, y = s.piles[p], row_y(p)
    local n = #pile
    local target = cheat and not wrong_pile(s, cheat, p, me)
    local stuck = s.glue[p]
    add({ id = "row" .. p, x = 5.5, y = y, w = 9.8, h = 2.2, z = -5, shape = "box", radius = 0.14, pulse = target or false,
          color = C.cell, enter = "none", edge = target and C.coral or s.fire[p] and ORANGE or C.cell, border = 0.05 })
    add({ id = "n" .. p, x = 1.22, y = y, z = -1, size = 1.3, text = tostring(n), ink = n > 0 and C.yellow or C.white,
          bump = n, enter = "none" })
    if target then taps[#taps + 1] = { x = 5.5, y = y, w = 10, h = 2.3, onTap = { actionType = "move", data = { pile = p } } } end
    if s.fire[p] and n > 0 then
      -- On the left, where the next stick burns away, clear of the number.
      for i = 1, 3 do
        add({ id = "flame" .. p .. i, x = stick_x(1) + 0.1 + (i - 1) * 0.6, y = y + 0.1 - (i % 2) * 0.2, size = 1.4 + (i - 1) * 0.35, z = -2 + i * 0.1,
              icon = "local_fire_department_rounded", ink = i == 2 and C.yellow or ORANGE, pulse = true, enter = "grow" })
      end
    end
    for k, st in ipairs(pile) do
      -- Tapping stick k takes it and every stick to its right.
      local take = n - k + 1
      local can = my_turn and take <= (stuck == me and 1 or MAX_TAKE)
      local x, bright = stick_x(k), can or cheat or not my_turn
      add({ id = "s" .. st.id, x = x, y = y, w = 0.66, h = 1.9, z = 10 + k,
            child = st.fake == 0 and (bright and PLAIN or QUIET) or (st.fake == me or result) and MINE or bright and HIDDEN or HIDDEN_QUIET,
            -- On their screen the firecracker is just one of the sticks that change places.
            from = storm and { x = 5.5, y = 5 } or st.fake ~= 0 and st.fake ~= me and { x = stick_x(1 + st.id % n), y = y } or { x = x, y = -1 }, leave = "burst",
            arc = storm and 0 or (last.kind == "toss" and 1.4 or 0.4), ms = storm and 950 or last.kind == "toss" and 520 or 320,
            path = storm and { { x = 9.5, y = 2 + p }, { x = 5 + k * 0.3, y = 8.5 }, { x = 1.2, y = 6 - k * 0.3 }, { x = 5.5, y = 1.5 + k * 0.2 } } or nil,
            delay = last.kind == "toss" and k > n - 2 and (k - n + 1) * 120 or 0,
            bump = last.kind == "bang" and last.pile == p and last.id or nil })
      if can then
        taps[#taps + 1] = { x = x, y = y, w = 0.9, h = 2.2, onTap = { actionType = "move", data = { pile = p, take = take } } }
      end
    end
    if stuck ~= 0 and n > 0 then
      -- Slime over the feet of the sticks, one drop hanging from it.
      local w = n * 0.9 + 0.3
      add({ id = "glue" .. p, x = stick_x(1) - 0.46 + w / 2 - 0.15, y = y + 0.7, w = w, h = 0.6, z = 40, enter = "grow",
            child = box({ type = "center", child = icon(stuck == me and "back_hand_rounded" or "water_drop_rounded", 18, C.ink) },
              SLIME, 10, { color = C.ink, width = 2 }) })
    end
  end

  for i = #s.log, 1, -1 do effects_of(s, s.log[i], me, i == 1 and s.winner ~= 0, fx) end
  return { type = "sprites", cols = COLS, rows = ROWS, items = items, taps = taps, effects = fx, label = "Three piles of matches" }
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s.players, ctx.me) or 1
  local aim = aiming(ctx, result)
  local my_turn = not result and not aim and s.turn == me
  local label = s.turn == me and s.extra > 0 and "TAKE TWICE" or nil
  local line = "Take 1 to 3 from the right. Last stick wins"
  for p = 1, PILES do
    if s.glue[p] == me and #s.piles[p] > 0 then line = "Glue! Only one stick comes out of that pile" end
  end
  local children = {
    players_bar(s, ctx, me, { #s.heap[1], #s.heap[2] }, not result and s.turn or nil),
    board_card(board(s, me, result, aim, my_turn), aim),
  }
  children[#children + 1] = banner(s, me, result, aim, label, line)
  return screen(children)
end

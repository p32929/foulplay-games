-- Memory Match, a live game with cheats.
--
-- 16 face-down cards, 8 pairs. Both players flip at the same time, there are
-- no turns: your first card stays up until you flip your second. A pair flies
-- to your side of the table; a missed pair stays on show until your own next
-- flip. A pair is one point, the golden star is two, so there is always a
-- winner. A move is { cell = 1..16 }.
--
-- When the two players meet on a card (the room decides who was first):
--  1. A card the other player holds face up as their first card is theirs:
--     you cannot flip it, except when it matches the first card you hold.
--     Then tapping it takes the pair. So when both hold one half of a pair,
--     the faster tap wins it, and the last pair can never get stuck.
--  2. Cards of a missed pair on show belong to nobody: anyone may take one.
--  3. Shuffle leaves both players' held cards alone; every other card in play
--     turns face down and moves, and all that was peeked at is lost. A clown
--     moves with its card.
--  4. Magnet takes the other half of the card you hold wherever it is, also
--     out of the other player's hand.
--  5. The thief takes the newest pair of the other player and hides on a card.
--     With every flip of his boss he runs to another card, and after THIEF
--     flips he is home. If the one he robbed taps him first, the pair goes
--     back. A tap that comes after he ran just flips that card. When no other
--     card is left on the table he is home at once. One thief at a time.
--  6. A clown jumps out at the other player only: that flip is lost and the
--     card they hold turns down. Its owner's own flip sends it away.
-- Nothing runs between taps, so no rule waits for time to pass.
--
-- Note: every phone holds the whole deck, so this is a game of honest
-- players plus paid cheats, not real secrets.
-- Cooldowns count everybody's flips.

manifest = {
  cheats = {
    clown   = { cost = 15, cooldown = 8, target = "hidden_card",
                icon = "theater_comedy_rounded", description = "Hide a clown under a card. They flip it: HA HA, turn wasted" },
    peek    = { cost = 20, cooldown = 10, target = "hidden_card",
                icon = "visibility_rounded", description = "Look under a whole row of cards. Only you see it" },
    shuffle = { cost = 25, cooldown = 14, target = "none",
                icon = "shuffle_rounded", description = "They know too much? Send every face-down card flying" },
    thief   = { cost = 35, cooldown = 18, target = "none",
                icon = "directions_run_rounded", description = "He grabs their newest pair. Home in 3 of your flips, if not caught" },
    magnet  = { cost = 40, cooldown = 18, target = "none",
                icon = "attractions_rounded", description = "Holding a card? Pull its twin out of the pile, or their hand" },
    xray    = { super = true, target = "none",
                icon = "remove_red_eye_rounded", description = "See through every card for your next 6 flips" },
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

local CARDS = 16
local THIEF, XRAY = 3, 6
local LIMBO = 3   -- in `matched`: this pair is in the thief's bag
local GOLD = 1    -- the face that counts double
local FACES = {
  { "star_rounded", "#FFD93D" }, { "favorite_rounded", "#FF6B6B" },
  { "bolt_rounded", "#00F5FF" }, { "pets_rounded", "#FFA07A" },
  { "rocket_launch_rounded", "#4FC3F7" }, { "music_note_rounded", "#FF0099" },
  { "eco_rounded", "#98D8C8" }, { "diamond_rounded", "#B388FF" },
}

local function whole(n, lo, hi)
  return type(n) == "number" and n == math.floor(n) and n >= lo and n <= hi
end

local function shuffle(list)
  for i = #list, 2, -1 do
    local j = math.random(i)
    list[i], list[j] = list[j], list[i]
  end
end

local function points(s)
  local p = { 0, 0 }
  for seat = 1, 2 do
    for _, pair in ipairs(s.tray[seat]) do
      p[seat] = p[seat] + (s.cards[pair[1]] == GOLD and 2 or 1)
    end
  end
  return p
end

local function peeked(s, seat, cell)
  if s.xray[seat] > 0 then return true end
  local list = s.peeks[seat]
  for k = 1, #list do
    if list[k] == cell then return true end
  end
  return false
end

-- Remembers what just happened, for the screen: the last three things on the
-- table, and for every card its own last one, so the other player's next flip
-- never cuts this one's animation short.
local function event(s, kind, seat, t)
  s.n = s.n + 1
  t = t or {}
  t.kind, t.id, t.seat = kind, s.n, seat
  s.log = { t, s.log[1], s.log[2] }
  return t
end
local function mark(s, cell, kind, seat) s.marks[cell] = { id = s.n, kind = kind, seat = seat } end

-- Is this card face up, and if so whose is it? Returns "pair", "held" or
-- "shown" and the seat, or nil for a face-down card.
local function face_up(s, cell)
  if s.matched[cell] ~= 0 then return "pair", s.matched[cell] end
  for seat = 1, 2 do
    if s.first[seat] == cell then return "held", seat end
    if s.shown[seat][1] == cell or s.shown[seat][2] == cell then return "shown", seat end
  end
  return nil
end

-- Can this seat catch the other one's thief on this card?
local function catches(s, seat, cell) return s.thief.seat == 3 - seat and s.thief.cell == cell end

-- Why this seat cannot flip this card now, or nil when it can.
local function blocked(s, seat, cell)
  if catches(s, seat, cell) then return nil end
  local mine = s.first[seat]
  if s.matched[cell] ~= 0 then return "that pair is taken" end
  if mine == cell then return "that card is already face up" end
  if s.first[3 - seat] == cell and not (mine ~= 0 and s.cards[mine] == s.cards[cell]) then
    return "the other player holds that card"
  end
  return nil
end

-- The lists with one place per seat are always { seat 1, seat 2 }:
--   first  the card this seat holds face up, 0 = none
--   shown  this seat's missed pair, still on show, 0 = none
--   peeks  cards this seat has peeked at (starts with a 0 so it stays a list)
--   xray   flips left to see through everything
--   tray   the pairs won, each { cell, cell }, oldest first
-- ids      which card lies where, so the app sees it travel
-- clown    per card: who hid a clown under it, 0 = none
-- thief    { seat = whose thief, 0 = none, pair, cell, left = flips until home }
function init(players)
  local cards, matched, marks, ids, clown = {}, {}, {}, {}, {}
  for i = 1, CARDS do
    cards[i] = (i - 1) // 2 + 1
    matched[i], ids[i], clown[i] = 0, i, 0
    marks[i] = { id = 0, kind = "none", seat = 0 }
  end
  shuffle(cards)
  return { cards = cards, matched = matched, ids = ids, clown = clown, first = { 0, 0 }, shown = { { 0, 0 }, { 0, 0 } },
           peeks = { { 0 }, { 0 } }, xray = { 0, 0 }, tray = { {}, {} }, thief = { seat = 0, cell = 0, left = 0 },
           players = players, n = 0, marks = marks, log = {} }
end

-- Takes a card out of both hands and off the show.
local function lift(s, cell)
  for seat = 1, 2 do
    if s.first[seat] == cell then s.first[seat] = 0 end
    for k = 1, 2 do
      if s.shown[seat][k] == cell then s.shown[seat][k] = 0 end
    end
  end
  s.clown[cell] = 0
end

local function give(s, seat, pair)
  s.matched[pair[1]], s.matched[pair[2]] = seat, seat
  local tray = s.tray[seat]
  tray[#tray + 1] = pair
end

-- The thief runs to another card in play that nobody holds. With nowhere to
-- run he is home.
local function run(s)
  local t, open = s.thief, {}
  if t.seat == 0 then return end
  for i = 1, CARDS do
    if s.matched[i] == 0 and i ~= t.cell and i ~= s.first[1] and i ~= s.first[2] then open[#open + 1] = i end
  end
  if t.left <= 0 or #open == 0 then
    give(s, t.seat, t.pair)
    s.thief = { seat = 0, cell = 0, left = 0 }
    return true
  end
  t.cell = open[math.random(#open)]
  return false
end

function move(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  local cell = a.cell
  if not whole(cell, 1, CARDS) then return nil, "pick a card" end
  local why = blocked(s, seat, cell)
  if why then return nil, why end

  if catches(s, seat, cell) then
    local pair = s.thief.pair
    s.thief = { seat = 0, cell = 0, left = 0 }
    give(s, seat, pair)
    event(s, "caught", seat, { cell = cell })
    return s
  end

  local them, mine = 3 - seat, s.first[seat]
  -- Your own missed pair turns back; a card taken from theirs is yours now.
  s.shown[seat] = { 0, 0 }
  if s.xray[seat] > 0 then s.xray[seat] = s.xray[seat] - 1 end

  if s.clown[cell] == them then
    s.clown[cell], s.first[seat] = 0, 0
    event(s, "clown", seat, { cell = cell })
    mark(s, cell, "clown", seat)
    return s
  end

  local e
  if mine == 0 then
    lift(s, cell)
    s.first[seat] = cell
    e = event(s, "flip", seat, { cell = cell })
    mark(s, cell, "flip", seat)
  elseif s.cards[mine] == s.cards[cell] then
    lift(s, mine)
    lift(s, cell)
    give(s, seat, { mine, cell })
    e = event(s, "match", seat, { cell = cell, other = mine })
    mark(s, mine, "match", seat)
    mark(s, cell, "match", seat)
  else
    lift(s, cell)
    s.shown[seat] = { mine, cell }
    s.first[seat] = 0
    e = event(s, "miss", seat, { cell = cell, other = mine })
    mark(s, mine, "miss", seat)
    mark(s, cell, "miss", seat)
  end
  if s.thief.seat == seat then
    s.thief.left = s.thief.left - 1
    e.home = run(s)
  elseif s.thief.seat ~= 0 and s.matched[s.thief.cell] ~= 0 then
    e.home = run(s)
  end
  return s
end

function outcome(s)
  for i = 1, CARDS do
    if s.matched[i] == 0 or s.matched[i] == LIMBO then return nil end
  end
  local p = points(s)
  local w = p[1] > p[2] and 1 or 2
  return { winner = s.players[w], score = p[w], message = p[w] .. " points to " .. p[3 - w] }
end

-- ── cheats ──────────────────────────────────────────────────────────────────

local function row_of(cell) return (cell - 1) // 4 end

-- Why this cheat cannot hit this card, or nil when it can. The screen offers
-- exactly the cards this allows.
local function wrong_card(s, cheat, cell, seat)
  if not whole(cell, 1, CARDS) then return "pick a card" end
  if face_up(s, cell) then return "that card is face up" end
  if cheat == "clown" then
    if s.clown[cell] == seat then return "your clown is already there" end
    return nil
  end
  for i = row_of(cell) * 4 + 1, row_of(cell) * 4 + 4 do
    if not face_up(s, i) and not peeked(s, seat, i) then return nil end
  end
  return "you already know that row"
end

function cheat_peek(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  local why = wrong_card(s, "peek", a.cell, seat)
  if why then return nil, why end
  local list, r = s.peeks[seat], row_of(a.cell)
  for i = r * 4 + 1, r * 4 + 4 do
    if not face_up(s, i) and not peeked(s, seat, i) then list[#list + 1] = i end
  end
  event(s, "peek", seat, { row = r })
  return s
end

-- The other player's screen shows nothing of it: the only warning is that a
-- clown is out there somewhere.
function cheat_clown(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  local why = wrong_card(s, "clown", a.cell, seat)
  if why then return nil, why end
  s.clown[a.cell] = seat
  event(s, "hide", seat, { cell = a.cell })
  return s
end

function cheat_shuffle(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  local free, deck = {}, {}
  for i = 1, CARDS do
    if s.matched[i] == 0 and i ~= s.first[1] and i ~= s.first[2] then
      free[#free + 1] = i
      deck[#deck + 1] = { s.cards[i], s.ids[i], s.clown[i] }
    end
  end
  if #free < 2 then return nil, "nothing to shuffle" end
  shuffle(deck)
  event(s, "shuffle", seat)
  for k, i in ipairs(free) do
    s.cards[i], s.ids[i], s.clown[i] = deck[k][1], deck[k][2], deck[k][3]
    mark(s, i, "shuffle", 0)
  end
  s.peeks, s.shown, s.xray = { { 0 }, { 0 } }, { { 0, 0 }, { 0, 0 } }, { 0, 0 }
  return s
end

function cheat_thief(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  local tray = s.tray[3 - seat]
  if #tray == 0 then return nil, "they have no pairs yet" end
  if s.thief.seat ~= 0 then return nil, "a thief is already out" end
  local open = {}
  for i = 1, CARDS do
    if s.matched[i] == 0 and i ~= s.first[1] and i ~= s.first[2] then open[#open + 1] = i end
  end
  if #open == 0 then return nil, "nowhere to hide" end
  local pair = table.remove(tray)
  s.matched[pair[1]], s.matched[pair[2]] = LIMBO, LIMBO
  s.thief = { seat = seat, pair = pair, cell = open[math.random(#open)], left = THIEF }
  event(s, "thief", seat, { pair = pair })
  return s
end

function cheat_magnet(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  local mine, twin = s.first[seat], nil
  if mine == 0 then return nil, "flip a card first" end
  for i = 1, CARDS do
    if i ~= mine and s.cards[i] == s.cards[mine] then twin = i end
  end
  local hand = s.first[3 - seat] == twin
  lift(s, mine)
  lift(s, twin)
  give(s, seat, { mine, twin })
  local e = event(s, "magnet", seat, { cell = twin, other = mine, hand = hand })
  mark(s, mine, "magnet", seat)
  mark(s, twin, "pulled", seat)
  -- He was sitting on it, or it was the last card on the table.
  if s.thief.seat ~= 0 and s.matched[s.thief.cell] ~= 0 then e.home = run(s) end
  return s
end

function cheat_xray(s, a, ctx)
  local seat = seat_of(s.players, ctx.uid)
  if seat == nil then return nil, "not a player" end
  s.xray[seat] = XRAY
  event(s, "xray", seat)
  return s
end

-- ── screen ──────────────────────────────────────────────────────────────────

local COLS, ROWS = 8, 8
local CW, CH = 1.9, 1.6
local function xy(i) return ((i - 1) % 4) * 2 + 1.5, ((i - 1) // 4) * 1.72 + 2.52 end
local function spot(i)
  local x, y = xy(i)
  return { x = x, y = y }
end
-- Where pair k of a seat lies at the top of the table: seat 1 left, seat 2 right.
local function tray_x(seat, k, n)
  local step = n > 4 and 2.7 / (n - 1) or 0.9
  return seat == 1 and 1.15 + (k - 1) * step or 7.85 - (k - 1) * step
end

-- A picture card, always drawn at one size and fitted, so it can shrink.
local function card_child(front, back, up, scale, ms)
  return motion({ type = "fittedBox", child = sized(95, 80, { type = "flip", flipped = up, ms = 440, front = back, back = front }) },
    { scale = scale }, nil, { ms = ms or 420 })
end

local function badge(pic, size, color, ink)
  return { type = "fittedBox", child = sized(50, 50, box({ type = "center", child = icon(pic, size, ink) }, color, 25, { color = C.ink, width = 2 })) }
end

-- A picture: a round patch in its own colour with an ink sign, easy to read on any card.
local function picture(face, size)
  return sized(size, size, box({ type = "center", child = icon(face[1], size * 0.68, C.ink) }, face[2], size / 2, { color = C.ink, width = 2 }))
end

local function effects_of(s, f, me, list)
  local n = 0
  local function add(e)
    n = n + 1
    e.id = "e" .. f.id .. "." .. n
    list[#list + 1] = e
  end
  local k, mine, color = f.kind, f.seat == me, SEAT[f.seat]
  local at = f.cell and spot(f.cell)
  -- Words stay on the table, whatever card they belong to.
  local function word(t)
    t.fx = "text"
    local p = t.at or at
    -- How far from the middle it may be before its end leaves the screen.
    local room = 4.8 - string.len(t.text) * t.size * 0.27
    if room < 0 then room = 0 end
    t.at = { x = p.x < 4.5 - room and 4.5 - room or p.x > 4.5 + room and 4.5 + room or p.x, y = p.y }
    add(t)
  end
  local card = f.cell and "c" .. s.ids[f.cell]
  if k == "flip" then
    if mine then add({ sound = "place", buzz = "light", delay = 180 }) end
  elseif k == "miss" then
    if mine then add({ sound = "hit", buzz = "light", delay = 330 }) end
  elseif k == "match" then
    add({ fx = "burst", at = at, size = 2.2, color = color, delay = 400, sound = mine and "coin" or "pop" })
    add({ fx = "burst", at = spot(f.other), size = 2.2, color = color, delay = 400, sound = false })
    add({ fx = "sparks", land = card, size = 1.6, count = 12, color = color, sound = "place" })
    if s.cards[f.cell] == GOLD then word({ text = "GOLD! 2 POINTS", size = 1.2, color = C.yellow, delay = 420, ms = 900 }) end
  elseif k == "clown" then
    add({ fx = "confetti", at = at, size = 2, count = 40, sound = "explode", buzz = "heavy" })
    add({ fx = "shake", power = mine and 0.8 or 0.3 })
    word({ at = { x = at.x, y = at.y - 0.9 }, text = mine and "HA HA HA!" or "GOT THEM!", size = 1.6, color = C.yellow, delay = 80, ms = 1000 })
  elseif k == "hide" then
    if mine then add({ fx = "smoke", at = at, size = 2, color = C.yellow, sound = "whoosh" }) else add({ sound = "whoosh" }) end
  elseif k == "peek" then
    if mine then
      add({ fx = "beam", at = { x = 0.6, y = xy(1) and f.row * 1.72 + 2.52 }, to = { x = 8.4, y = f.row * 1.72 + 2.52 }, color = C.yellow, size = 2.2, ms = 450 })
    else
      add({ sound = "zap" })
    end
  elseif k == "shuffle" then
    add({ fx = "shake", power = 0.6, sound = "whoosh", buzz = "medium" })
    for i = 1, 3 do add({ sound = "slash", delay = i * 130 }) end
    add({ fx = "kick", delay = 780, power = 0.5, sound = "place" })
  elseif k == "thief" then
    add({ fx = "smoke", at = { x = tray_x(3 - f.seat, 1, 1), y = 1.05 }, size = 2.4, sound = "steal", buzz = "medium" })
    add({ fx = "text", at = { x = 4.5, y = 1.9 }, text = mine and "RUN!" or "TAP THE THIEF!", size = 1.25, color = mine and color or C.coral, delay = 150, ms = 1300 })
  elseif k == "caught" then
    add({ fx = "hit", at = at, size = 2.4, color = color })
    add({ fx = "coins", at = at, to = { anchor = "seat" .. f.seat }, count = 8, color = color, sound = "coin" })
    word({ text = "CAUGHT!", size = 1.9, color = color, ms = 900 })
  elseif k == "magnet" then
    add({ fx = "lightning", at = spot(f.other), to = at, color = C.coral, size = 1.6, ms = 350 })
    add({ fx = "hit", at = spot(f.other), size = 2.2, color = color, delay = 380 })
    if f.hand then word({ text = mine and "OUT OF THEIR HAND!" or "YOUR CARD!", size = 1, color = C.yellow, ms = 900 }) end
  elseif k == "xray" then
    for r = 0, 3 do
      add({ fx = "beam", at = { x = 0.6, y = r * 1.72 + 2.52 }, to = { x = 8.4, y = r * 1.72 + 2.52 }, color = C.sky, size = 2, ms = 500, delay = r * 120, sound = r == 0 and "zap" or false })
    end
    word({ at = { x = 4.5, y = 5.1 }, text = mine and "YOU SEE IT ALL" or "THEY SEE IT ALL!", size = 1.1, color = C.white, delay = 350, ms = 1200 })
  end
  if f.home then
    add({ fx = "text", at = { x = 4.5, y = 1.9 }, text = "THE THIEF IS HOME", size = 1, color = C.yellow, sound = "coin", ms = 1000, delay = 200 })
  end
end

local function board(s, me, result, cheat)
  local items, taps, fx = {}, {}, {}
  local function add(t) items[#items + 1] = t end
  local last = s.log[1] or { kind = "none", id = 0, seat = 0 }
  local thief = s.thief
  for seat = 1, 2 do
    add({ id = "tray" .. seat, x = seat == 1 and 2.5 or 6.5, y = 1.05, w = 3.9, h = 1.2, z = -5, shape = "box", radius = 0.16, color = C.cell, enter = "none" })
  end

  local slot = {}   -- cell of a won card: where it lies in the tray
  for seat = 1, 2 do
    for k, pair in ipairs(s.tray[seat]) do
      for j = 1, 2 do slot[pair[j]] = { seat = seat, k = k, j = j, n = #s.tray[seat] } end
    end
  end

  for i = 1, CARDS do
    local state, seat = face_up(s, i)
    local mine_peek = not state and peeked(s, me, i)
    local target = cheat and cheat ~= "none" and not wrong_card(s, cheat, i, me)
    local can = not result and not cheat and not blocked(s, me, i)
    local m, face = s.marks[i], FACES[s.cards[i]]
    local who = SEAT[seat == LIMBO and thief.seat or seat or m.seat] or face[2]
    local pair, held = state == "pair", state == "held"

    -- The face side, framed in the colour of the player who turned it.
    local gold = s.cards[i] == GOLD
    local front = box(box({ type = "center", child = gold and icon(face[1], 58, C.ink) or picture(face, 54) }, gold and C.yellow or C.white, 7,
      { color = who, width = held and 7 or 4 }), C.ink, 9, nil, 2)
    front = motion(front, { x = 0.1 }, { x = 0 }, { curve = "shake", ms = 460, delay = 420, replay = m.kind == "miss" and m.id or 0 })
    -- The back: what this player knows about it shows through.
    local clown = s.clown[i] == me and not state
    local sign = mine_peek and picture(face, 46)
      or s.xray[3 - me] > 0 and sized(40, 40, box({ type = "center", child = icon("remove_red_eye_rounded", 28, C.ink) }, C.coral, 20))
      or icon("auto_awesome_rounded", 34, C.ink)
    local back = box({ type = "stack", fit = "expand", children = {
      { type = "center", child = sign },
      clown and { type = "positioned", right = 3, top = 3, child = sized(30, 30, box({ type = "center", child = icon("theater_comedy_rounded", 21, C.yellow) }, C.ink, 15)) }
        or { type = "sizedBox" },
    } }, C.back, 9, { color = C.ink, width = 2 })
    -- One to aim at gets a coral frame.
    back = box(back, target and C.coral or C.ink, 9, nil, target and 6 or 0)

    local x, y = xy(i)
    local t = { id = "c" .. s.ids[i], x = x, y = y, w = CW, h = CH, z = held and 12 or 10, ms = 420, enter = "pop" }
    local scale, ms = 1, 420
    if slot[i] then
      local p = slot[i]
      t.x, t.y = tray_x(p.seat, p.k, p.n) + (p.j - 1.5) * 0.24, 1.05 + (p.j - 1.5) * 0.1
      t.z, t.rotate, t.arc, scale = 20 + p.k * 2 + p.j, (p.j - 1.5) * 0.05, 0.9, 0.5
      -- Turn over first, then fly.
      t.delay = m.kind == "match" and 560 or m.kind == "magnet" and 460 or 0
      if m.kind == "pulled" then t.path, t.arc, t.ms = { spot(last.other or i) }, 0, 900 end
      ms = (t.delay or 0) + 420
      t.bump = result and "end" or nil
    elseif seat == LIMBO then
      -- In the thief's bag: it runs with him.
      local tx, ty = xy(thief.cell)
      local j = thief.pair[1] == i and -1 or 1
      t.x, t.y, t.z, t.rotate, t.arc, scale = tx + j * 0.38, ty - 0.42, 38, j * 0.06, 0.8, 0.42
    elseif m.kind == "shuffle" and m.id == last.id then
      t.arc, t.ms, t.delay, t.z = (i % 2 == 0 and 1.6 or -1.6), 620, (i % 5) * 45, 14 + i % 5
    end
    t.pulse = target or false
    t.child = card_child(front, back, state ~= nil, scale, ms)
    add(t)
    if not result and (can or target) and not pair or catches(s, me, i) and not result and not cheat then
      taps[#taps + 1] = { x = x, y = y, w = 1.98, h = 1.7, onTap = { actionType = "move", data = { cell = i } } }
    end
  end

  if thief.seat ~= 0 then
    local x, y = xy(thief.cell)
    add({ id = "thief", x = x, y = y + 0.1, size = 1.25, z = 40, style = "hop", ms = 380, pulse = true, from = { x = tray_x(3 - thief.seat, 1, 1), y = 1.05 }, leave = "burst",
          child = badge("directions_run_rounded", 36, SEAT[thief.seat], C.ink) })
    add({ id = "bag", x = x + 0.62, y = y + 0.55, size = 0.55, z = 41, style = "hop", ms = 380, bump = thief.left, from = { x = tray_x(3 - thief.seat, 1, 1), y = 1.05 },
          child = { type = "fittedBox", child = sized(30, 30, box({ type = "center", child = text(tostring(thief.left), 21, "w800", C.white) }, C.ink, 15)) } })
  end
  for i = #s.log, 1, -1 do
    local e = s.log[i]
    if e.kind == "clown" and s.marks[e.cell].id == e.id then
      local x, y = xy(e.cell)
      add({ id = "ha" .. e.id, x = x, y = y, size = 1.7, z = 45, leave = "fall", child = badge("sentiment_very_satisfied_rounded", 46, C.yellow, C.ink) })
    end
    effects_of(s, e, me, fx)
  end
  if result and not result.forfeit and last.id > 0 then
    fx[#fx + 1] = { id = "end", fx = "text", at = { x = 4.5, y = 4.6 }, text = "TABLE CLEARED!", size = 1.25, color = C.white, delay = 1000, ms = 1000, sound = "coin" }
    for k = 1, 5 do fx[#fx + 1] = { id = "end" .. k, fx = "burst", at = { x = k * 1.5, y = 5.2 }, size = 2.5, delay = 1000 + k * 80, color = FACES[k][2] } end
  end
  return { type = "sprites", cols = COLS, rows = ROWS, items = items, taps = taps, effects = fx, label = "Sixteen cards on a table" }
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s.players, ctx.me) or 1
  local aim = aiming(ctx, result)
  local line = "Find pairs. The gold star counts double"
  if s.thief.seat == 3 - me then
    line = "Thief! Tap him. Home in " .. s.thief.left .. " of their flips"
  elseif s.xray[3 - me] > 0 then
    line = "They see all for " .. s.xray[3 - me] .. " flips. Shuffle blinds them"
  elseif s.xray[me] > 0 then
    line = "You see every card for " .. s.xray[me] .. " more flips"
  end
  local children = {
    players_bar(s, ctx, me, points(s), nil),
    board_card(board(s, me, result, aim), aim),
  }
  -- Both play at once, so it never points at one player.
  children[#children + 1] = { type = "banner", icon = "bolt_rounded", text = "LIVE: BOTH PLAY AT ONCE", hint = line,
                              hidden = result ~= nil or aim ~= nil }
  return screen(children)
end

-- Slap, a live card game on the clock for 2 to 6 players.
--
-- Cards flip onto one pile by themselves, faster and faster. Slap the pile when it shows
--   a pair       the same picture twice in a row
--   a sandwich   the same picture with one card in between
--   a star       always
-- First hand down takes the pile. Every other right hand gets 1 card. A wrong slap
-- pays 3 cards into the pile and the hand hurts for a moment. The deck is the clock:
-- when it is empty, most cards win. A tie on top gets up to two short extra decks.
--
-- Everybody who can be decided about, decided:
--   Two hands at once          the server's order counts; both land, the second is second.
--   A slow connection          a match stays open for HOLD ticks or until somebody slaps, and a
--                              slap up to GRACE ticks after the next card came still takes it.
--   A tap for an older card    does nothing: it is not punished.
--   Nobody slaps               the next card comes and the pile keeps growing.
--   Somebody leaves            their hand is taken away; the next hand has the pile.
--   Giant hand during a slap   the giant hand takes it all.
--
-- The coming card (`next`) is on every phone. The screen shows it only to who paid to peek.

local TICK = 200
manifest = {
  tick = TICK,
  rewards = { payback = 10, meter_cheat = 18, meter_hit = 6 },
  cheats = {
    fake   = { secret = true, cost = 25, cooldown = 10, target = "none", icon = "theater_comedy_rounded",
               description = "Soon everybody else sees a match that is not there" },
    puppet = { cost = 25, cooldown = 10, target = "player", icon = "back_hand_rounded",
               description = "Make one player's hand slap a wrong card. They pay 3" },
    glue   = { cost = 20, cooldown = 10, target = "player", icon = "do_not_touch_rounded",
               description = "Glue one player's hand: at the next match they must tap 3 times" },
    thief  = { secret = true, cost = 30, cooldown = 10, target = "none", icon = "local_mall_rounded",
               description = "Somebody else wins the next slap? You take their pile" },
    lag    = { cost = 20, cooldown = 10, target = "none", icon = "hourglass_top_rounded",
               description = "Everybody else sees the next 6 cards too late" },
    peek   = { secret = true, cost = 15, cooldown = 10, target = "none", icon = "visibility_rounded",
               description = "See the next card before it is played, 8 times" },
    giant  = { super = true, target = "none", icon = "front_hand_rounded",
               description = "A giant hand smashes the table: cards fall out of all pockets, all for you" },
  },
}

local START = 18                       -- ticks before the first card
local CARDS, EXTRA = 90, 6             -- the deck, and the deck of an extra round
local BEGIN = 5                        -- cards everybody starts with
local SLOW, STEPS = 8, 5               -- ticks between two cards: 8, 7, 6, 5, 4
local HOLD, GRACE = 7, 2
local COLLECT, LIFT, PAUSE = 5, 6, 10  -- hands may land; the others lift; the pile is gone
local FINE, LOCK, SMACK = 3, 8, 2      -- a wrong slap: cards, ticks it hurts, ticks the hand lies there
local GLUE, LATE, LAGS, PEEKS = 3, 3, 6, 8
local CRASH, HAUL, GIANT = 2, 6, 11    -- the giant hand: lands, takes everything, is gone
local SHAKE = { 8, 6, 5, 4, 3 }        -- cards that fall from each pocket, by how many are hit
local CHEER = 5                        -- ticks between the last pile and the result card
local KINDS, STAR = 7, 8

-- ── who is who ──────────────────────────────────────────────────────────────

local function whole(n, lo, hi)
  return type(n) == "number" and n == math.floor(n) and n >= lo and n <= hi
end

local function seat_of(s, uid)
  for i = 1, #s.players do
    if s.players[i] == uid then return i end
  end
  return nil
end

local function is_in(s, seat) return s.players[seat] ~= nil and not s.out[seat] end

local function others(s, seat)
  local uids, seats = {}, {}
  for i = 1, #s.players do
    if i ~= seat and not s.out[i] then uids[#uids + 1], seats[#seats + 1] = s.players[i], i end
  end
  return uids, seats
end

-- What just happened, for the screen to play once. The last eight, newest first.
local function event(s, kind, seat, e)
  e = e or {}
  s.n = s.n + 1
  e.id, e.kind, e.seat, e.t = s.n, kind, seat, s.t
  table.insert(s.log, 1, e)
  s.log[9] = nil
end

-- ── cards ───────────────────────────────────────────────────────────────────

local function top(s) return s.pile[#s.pile] end
local function pot(s) return #s.pile + s.bonus end

-- "pair", "sandwich", "star" or nil: what a card of this kind makes on the pile.
local function match_of(pile, kind)
  if kind == STAR then return "star" end
  local n = #pile
  if n >= 1 and pile[n].kind == kind then return "pair" end
  if n >= 2 and pile[n - 1].kind == kind then return "sandwich" end
  return nil
end

-- Picks the card after this one: a match about every fifth card, never two at once.
local function plan(s)
  local a, b = s.pile[#s.pile], s.pile[#s.pile - 1]
  if s.left == 1 then s.next = STAR return end
  if s.since >= 2 and math.random(100) <= 36 then
    local r = math.random(100)
    if r <= 45 and a and a.kind ~= STAR then s.next = a.kind return end
    if r <= 78 and b and b.kind ~= STAR then s.next = b.kind return end
    s.next = STAR
    return
  end
  local free = {}
  for k = 1, KINDS do
    if not (a and a.kind == k) and not (b and b.kind == k) then free[#free + 1] = k end
  end
  s.next = free[math.random(#free)]
end

local function pace(s)
  if s.extra > 0 then return SLOW - STEPS + 1 end
  return SLOW - (CARDS - s.left) * STEPS // CARDS
end

local function clear_table(s)
  s.pile, s.bonus, s.open, s.missed, s.slaps, s.fines, s.p, s.giant, s.taker = {}, 0, false, false, {}, {}, 0, false, false
  if s.fake and s.fake.card then s.fake = false end
end

-- Cards out of a pocket into the pile. Returns how many there were.
local function pay(s, seat, n)
  n = math.min(n, s.score[seat])
  s.score[seat], s.bonus = s.score[seat] - n, s.bonus + n
  if n > 0 then s.fines[#s.fines + 1] = { seat = seat, n = n, t = s.t } end
  return n
end

local function wrong(s, seat, by)
  local n = pay(s, seat, FINE)
  s.lock[seat], s.smack[seat] = LOCK, s.t
  local fell = s.fake and s.fake.card and by == nil and s.fake.by ~= seat or false
  local laugh = fell and not s.fake.fell      -- one HA HA! per fake, not one per victim
  if laugh then s.fake.fell = s.t end
  event(s, "wrong", seat, { n = n, by = by, fake = fell, laugh = laugh })
end

-- ── the rules ───────────────────────────────────────────────────────────────

function init(players)
  local s = { players = players, t = 0, n = 0, log = {}, out = {}, score = {}, lock = {}, smack = {}, glue = {}, late = {}, lag = {},
              peek = {}, thief = {}, puppet = {}, fake = false, left = CARDS, made = 0, since = 0, wait = START, at = 0, extra = 0,
              over = false, cheer = 0, last_win = 0 }
  for i = 1, #players do
    s.out[i], s.score[i], s.lock[i], s.smack[i], s.glue[i] = false, BEGIN, 0, -9, 0
    s.late[i], s.lag[i], s.peek[i], s.thief[i], s.puppet[i] = false, 0, 0, 0, 0
  end
  clear_table(s)
  plan(s)
  return s
end

-- The card a slap is about: the one it saw. Also the match that was just covered.
local function counts(s, card)
  if #s.slaps > 0 then return card == s.made or s.missed and card == s.missed.card end
  if s.open then return s.open == card or (s.missed and s.missed.card == card and s.t - s.missed.t <= GRACE) end
  return s.missed and s.t - s.missed.t <= GRACE and (card == s.missed.card or card == s.made)
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil or s.out[seat] then return nil, "you are not in this match" end
  if not whole(a.card, 1, s.made) then return nil, "nothing to slap" end
  if s.over or s.giant or s.p > COLLECT then return nil, "too late" end
  if s.lock[seat] > 0 then return nil, "your hand still hurts" end
  for _, h in ipairs(s.slaps) do
    if h.seat == seat then return nil, "your hand is down already" end
  end
  if counts(s, a.card) then
    if s.glue[seat] > 1 then
      s.glue[seat] = s.glue[seat] - 1
      event(s, "pull", seat, { left = s.glue[seat] })
      return s
    end
    s.glue[seat] = 0
    if #s.slaps == 0 then s.p, s.first = 1, ctx.ts end
    s.slaps[#s.slaps + 1] = { seat = seat, ms = math.max(0, ctx.ts - s.first) }
    event(s, "slap", seat, { nth = #s.slaps })
    return s
  end
  -- Only the card on top can be slapped wrong.
  if #s.slaps > 0 or s.open or #s.pile == 0 or a.card ~= s.made then return nil, "too late" end
  wrong(s, seat)
  return s
end

-- The next card lands.
local function flip(s)
  local kind, before = s.next, top(s)
  local what = match_of(s.pile, kind)
  if s.fake and s.fake.card then
    event(s, "reveal", s.fake.by)
    s.fake = false
  end
  s.missed = s.open and { card = s.open, t = s.t } or false
  local old = pace(s)
  s.made, s.left, s.at = s.made + 1, s.left - 1, s.t
  s.pile[#s.pile + 1] = { id = s.made, kind = kind }
  s.open = what and s.made or false
  s.since = what and 0 or s.since + 1
  s.wait = what and math.max(HOLD, pace(s)) or pace(s)
  for i = 1, #s.players do
    s.peek[i] = math.max(0, s.peek[i] - 1)
    s.late[i] = s.lag[i] > 0
    s.lag[i] = math.max(0, s.lag[i] - 1)
  end
  if s.fake then
    s.fake.wait = s.fake.wait - 1
    if s.fake.wait <= 0 and not what and before and before.kind ~= STAR and s.left > 0 then
      s.fake.card, s.fake.kind = s.made, before.kind
      s.wait = math.max(HOLD, s.wait)
    end
  end
  event(s, "flip", 0, { card = s.made })
  if s.left > 0 and s.extra == 0 and pace(s) < old then event(s, "faster", 0) end
  if s.left > 0 then plan(s) end
end

-- Who has the pile gets it. Every other hand on it gets one card.
local function settle(s)
  if #s.slaps == 0 then return end
  local first, thief = s.slaps[1].seat, nil
  for i = 1, #s.players do
    if s.thief[i] > 0 and i ~= first and not s.out[i] and (not thief or s.thief[i] < s.thief[thief]) then thief = i end
  end
  local got = pot(s)
  s.taker = thief or first
  s.score[s.taker] = s.score[s.taker] + got
  for _, h in ipairs(s.slaps) do
    if h.seat ~= s.taker then s.score[h.seat] = s.score[h.seat] + 1 end
  end
  if thief then
    s.thief[thief] = 0
    event(s, "steal", thief, { from = first })
  end
  event(s, "take", s.taker, { n = got })
end

-- Best first, in groups of the same number of cards. Who left is not in it.
local function places(s)
  local list, seats = {}, {}
  for i = 1, #s.players do
    if not s.out[i] then seats[#seats + 1] = i end
  end
  table.sort(seats, function(a, b)
    if s.score[a] ~= s.score[b] then return s.score[a] > s.score[b] end
    return a < b
  end)
  for k, i in ipairs(seats) do
    if k > 1 and s.score[i] == s.score[seats[k - 1]] then table.insert(list[#list], i) else list[#list + 1] = { i } end
  end
  return list
end

function tick(s, ctx)
  if s.over then
    s.cheer = s.cheer - 1
    return s
  end
  s.t = s.t + 1
  for i = 1, #s.players do s.lock[i] = math.max(0, s.lock[i] - 1) end

  if s.giant then
    s.p = s.p + 1
    if s.p == CRASH then
      local _, seats = others(s, s.giant)
      for _, i in ipairs(seats) do pay(s, i, SHAKE[#seats]) end
      event(s, "crash", s.giant)
    elseif s.p == HAUL then
      local got = pot(s)
      s.taker, s.score[s.giant] = s.giant, s.score[s.giant] + got
      event(s, "take", s.giant, { n = got })
    elseif s.p >= GIANT then
      clear_table(s)
      s.wait = 2
    end
    return s
  end

  if s.p > 0 then
    s.p = s.p + 1
    if s.p == LIFT then settle(s)
    elseif s.p >= PAUSE then
      clear_table(s)
      s.wait = 2
    end
    return s
  end

  -- Strings pull a hand onto a card that is no match, when everybody can see it.
  if #s.pile > 0 and not s.open and s.t - s.at >= 1 then
    for i = 1, #s.players do
      if s.puppet[i] > 0 and not s.out[i] then
        wrong(s, i, s.puppet[i])
        s.puppet[i] = 0
      end
    end
  end
  if s.fake and s.fake.fell and s.t - s.fake.fell >= 3 then
    event(s, "reveal", s.fake.by, { fell = true })
    s.fake = false
  end

  s.wait = s.wait - 1
  if s.wait > 0 then return s end
  if s.left > 0 then
    flip(s)
    return s
  end
  -- The deck is empty.
  local best = places(s)[1]
  if best and #best > 1 and s.extra < 2 then
    s.extra, s.left, s.since, s.wait = s.extra + 1, EXTRA, 0, 8
    plan(s)
    event(s, "tie", 0)
  else
    s.over, s.cheer = true, CHEER
    event(s, "won", best and #best == 1 and best[1] or 0)
  end
  return s
end

-- Gone for good: the hand off the pile, and nothing of theirs waits any more.
function leave(s, uid, ctx)
  local seat = seat_of(s, uid)
  if seat == nil or s.out[seat] then return s end
  s.out[seat] = true
  s.lock[seat], s.glue[seat], s.lag[seat], s.late[seat], s.thief[seat], s.puppet[seat], s.peek[seat] = 0, 0, 0, false, 0, 0, 0
  if s.p > 0 and s.p < LIFT and not s.giant then
    local stay = {}
    for _, h in ipairs(s.slaps) do
      if h.seat ~= seat then stay[#stay + 1] = h end
    end
    s.slaps = stay
  end
  event(s, "leave", seat)
  return s
end

local function standing(s)
  if not s.over then return nil end
  local list = places(s)
  if #list == 0 then return { draw = true } end
  local ranking = {}
  for k, seats in ipairs(list) do
    local place = {}
    for i, seat in ipairs(seats) do place[i] = s.players[seat] end
    ranking[k] = #place > 1 and place or place[1]
  end
  if #list[1] > 1 then return { draw = true, ranking = ranking, message = "The same number of cards" } end
  return { winner = ranking[1], ranking = ranking, score = s.score[list[1][1]], message = "Top score: " .. s.score[list[1][1]] .. " cards" }
end

-- The result card comes a moment after the last pile: the cheer is seen, and a tap meant for the
-- game does not land on the card's buttons.
function outcome(s, ctx)
  if s.cheer > 0 then return nil end
  return standing(s)
end

-- ── cheats ──────────────────────────────────────────────────────────────────

local function ending(s) return s.over or s.left == 0 and s.p > COLLECT end

local function cheater(s, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil or s.out[seat] then return nil, "you are not in this match" end
  if s.made == 0 then return nil, "wait for the first card" end
  if ending(s) then return nil, "it is over" end
  return seat
end

local function can_hit(s, name, by, seat)
  if s.made == 0 or ending(s) or not is_in(s, seat) or seat == by then return false end
  if name == "glue" then return s.glue[seat] == 0 end
  return s.puppet[seat] == 0
end

local function victim(s, a, ctx, name)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if not whole(a.seat, 1, #s.players) or a.seat == seat or not is_in(s, a.seat) then return nil, "pick somebody else" end
  if not can_hit(s, name, seat, a.seat) then return nil, "they have that already" end
  return seat, a.seat
end

function cheat_fake(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if s.fake then return nil, "a fake is already on its way" end
  s.fake = { by = seat, wait = math.random(1, 3), card = false, fell = false }
  event(s, "sneaky", seat)
  return s, { hit = (others(s, seat)) }
end

function cheat_puppet(s, a, ctx)
  local seat, to = victim(s, a, ctx, "puppet")
  if seat == nil then return nil, to end
  s.puppet[to] = seat
  event(s, "strings", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_glue(s, a, ctx)
  local seat, to = victim(s, a, ctx, "glue")
  if seat == nil then return nil, to end
  s.glue[to] = GLUE
  event(s, "glue", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_thief(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if s.thief[seat] > 0 then return nil, "you are waiting for a pile already" end
  event(s, "sneaky", seat)
  s.thief[seat] = s.n
  local first = s.p > 0 and s.p <= COLLECT and s.slaps[1]
  return s, { hit = first and first.seat ~= seat and { s.players[first.seat] } or {} }
end

function cheat_lag(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  local uids, seats = others(s, seat)
  for _, i in ipairs(seats) do s.lag[i] = LAGS end
  event(s, "lag", seat)
  return s, { hit = uids }
end

function cheat_peek(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if s.peek[seat] > 2 then return nil, "you see it already" end
  s.peek[seat] = PEEKS
  event(s, "peek", seat)
  return s, { hit = {} }
end

function cheat_giant(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if s.giant or s.p > COLLECT then return nil, "one moment" end
  s.giant, s.p, s.slaps, s.open, s.missed = seat, 0, {}, false, false
  event(s, "giant", seat)
  return s, { hit = (others(s, seat)) }
end

-- ═══ the screen ═════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { ink = "#121212", cell = "#33102A", page = "#1C0A17", none = "#00000000", back = "#C77BA8",
            mint = "#98D8C8", coral = "#FF6B6B", sky = "#4FC3F7", yellow = "#FFD93D", white = "#FFFFFF", slime = "#A6E22E", violet = "#B388FF" }
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E", "#FFA07A", "#B388FF" }
local SLEEVE = { "#009399", "#99005C", "#998225", "#64881C", "#996049", "#6B5299" }
local COLS, ROWS = 12, 13

-- The pictures: a card in its colour with an ink sign, so nobody needs to tell red from green.
-- Colours as far apart as they can be: a pair must jump out at once.
local FACE = {
  { "#FF6B6B", "favorite_rounded" }, { "#4FC3F7", "water_drop_rounded" }, { "#A6E22E", "eco_rounded" }, { "#98D8C8", "pets_rounded" },
  { "#B388FF", "rocket_launch_rounded" }, { "#FFFFFF", "music_note_rounded" }, { "#FF0099", "cake_rounded" }, { "#FFD93D", "star_rounded" },
}

-- Where the others sit, from my left hand round to my right, by how many there are.
local PLACE = {
  { { 6.5, 1.75 } }, { { 2.7, 2.2 }, { 10.3, 2.2 } }, { { 1.75, 3.5 }, { 6.5, 1.6 }, { 11.25, 3.5 } },
  { { 1.6, 4.4 }, { 3.9, 1.5 }, { 9.1, 1.5 }, { 11.4, 4.4 } }, { { 1.55, 4.7 }, { 2.7, 1.5 }, { 6.5, 1.4 }, { 10.3, 1.5 }, { 11.45, 4.7 } },
}
local DECK = { 6.5, 3.95 }
local FAN = { { 8.05, 7.75, 0.015 }, { 5.75, 7.55, -0.02 }, { 3.75, 7.4, -0.045 } }   -- the newest card, the one before, the one before that
local HIT_X, HIT_Y = 7.1, 7.9
local MY_X, MY_Y = 1.75, 12

-- Place and scale of a face, where its hand rests, and the hand's direction (in turns, 0 = up) and scale.
local function seat_at(s, me, seat)
  if seat == me then return MY_X, MY_Y, 1.15, 6.6, 12.05, 0.01, 1.2 end
  local p = PLACE[#s.players - 1][(seat - me - 1) % #s.players + 1]
  local k = #s.players == 2 and 1.25 or #s.players == 3 and 1.15 or #s.players == 4 and 1.05 or 0.92
  if #s.players <= 4 then
    -- Room for the hand beside the face.
    local hx = p[1] + (p[1] > 7 and -1.75 or p[1] < 6 and 1.75 or -2.0) * k
    return p[1], p[2], k, hx, p[2] + 0.5, math.atan(HIT_X - hx, p[2] - HIT_Y) / (2 * math.pi), k * 0.95
  end
  local dx, dy = HIT_X - p[1], HIT_Y - p[2]
  local d = math.sqrt(dx * dx + dy * dy)
  return p[1], p[2], k, p[1] + dx / d * 0.35, p[2] + dy / d * 0.35, math.atan(dx, -dy) / (2 * math.pi), k * 0.95
end

local function text(data, size, color, family)
  return { type = "text", data = data, textAlign = "center", maxLines = 1, overflow = "ellipsis", style = "bodyMedium",
           copyWithStyle = { fontSize = size, fontWeight = "w700", color = color, fontFamily = family } }
end

-- A hand from above, fingers along `turn`. `o`: z, ms, delay, hurt, glued, from (it falls from there).
local FINGERS = { { "a", -0.74, -0.95, 0.46, 1.35 }, { "b", -0.25, -1.22, 0.48, 1.6 }, { "c", 0.25, -1.24, 0.48, 1.6 }, { "d", 0.74, -1.0, 0.46, 1.35 } }
local function draw_hand(items, id, x, y, turn, k, color, sleeve, o)
  local c, n = math.cos(turn * 2 * math.pi), math.sin(turn * 2 * math.pi)
  local flip = o.left and -1 or 1
  local function put(name, px, py, w, h, col, z, rotate, radius)
    px = px * flip
    local ox, oy = (px * c - py * n) * k, (px * n + py * c) * k
    items[#items + 1] = { id = id .. name, x = x + ox, y = y + oy, w = w * k, h = h * k, color = col, shape = "box", radius = radius or 0.5,
      rotate = turn + (rotate or 0) * flip, z = o.z + z, edge = C.ink, border = 0.07 / math.min(w, h), style = o.from and "drop" or "glide",
      ms = o.ms, delay = o.delay, from = o.from and { x = x + ox, y = y + oy - o.from } or nil, enter = "none", leave = "none" }
  end
  if o.hurt then color = C.coral end
  put("t", 1.12, 0.05, 0.5, 1.35, color, 0, 0.11)
  for _, f in ipairs(FINGERS) do put(f[1], f[2], f[3], f[4], f[5], color, 0.1) end
  put("p", 0, 0.25, 2.0, 1.85, color, 0.2, 0, 0.32)
  if o.arm then
    put("w", 0, 1.42, 1.55, 0.6, C.white, 0.3, 0, 0.3)
    put("s", 0, 1.6 + o.arm / 2, 1.2, o.arm, sleeve, (o.arm_z or o.z) - o.z - 0.1, 0, 0.1)      -- under the faces
  end
  if o.glued then
    put("g", 0.1, -0.1, 2.3, 1.1, C.slime, 0.6, 0.04, 0.5)
    put("q", 0.5, -1.5, 0.5, 0.9, C.slime, 0.6, 0, 0.5)
    put("r", -0.6, -1.3, 0.45, 0.7, C.slime, 0.6, 0, 0.5)
  end
end

-- A face, drawn from circles. `mood`: "ok", "hurt", "happy", "scared", "sad", "gone".
local function draw_face(add, id, x, y, k, color, mood, look, blink)
  local function put(name, px, py, w, h, col, z, more)
    local p = more or {}
    p.id, p.x, p.y, p.w, p.h, p.color, p.z = id .. name, x + px * k, y + py * k, w * k, h * k, col, 30 + z
    p.shape, p.enter = p.shape or "circle", "none"
    add(p)
  end
  put("b", 0, 0, 1.9, 1.9, mood == "gone" and C.back or color, 0, { edge = C.ink, border = 0.04 })
  for i = -1, 1, 2 do
    local e = i < 0 and "l" or "r"
    if mood == "hurt" or mood == "gone" then put("x" .. e, i * 0.4, -0.15, 0.95, 0.95, C.ink, 1, { shape = "none", text = "X" })
    else
      local big = mood == "scared" and 1.3 or 1
      put("e" .. e, i * 0.4, -0.18, 0.56 * big, (blink and 0.1 or 0.62) * big, C.white, 1)
      if not blink then put("p" .. e, i * 0.4 + look[1] * 0.12, -0.18 + look[2] * 0.14, 0.28, 0.3, C.ink, 2) end
    end
  end
  if mood == "happy" then
    put("g", 0, 0.45, 1.0, 0.52, C.ink, 1, { shape = "box", radius = 0.5 })
    put("h", 0, 0.33, 0.74, 0.2, C.white, 2, { shape = "box", radius = 0.3 })
  elseif mood == "ok" then put("m", 0, 0.42, 0.5, 0.13, C.ink, 1, { shape = "box", radius = 0.5 })
  elseif mood == "sad" then put("m", 0, 0.5, 0.42, 0.13, C.ink, 1, { shape = "box", radius = 0.5, rotate = 0.06 })
  else put("m", 0, 0.5, 0.4, 0.45, C.ink, 1) end
end

-- What this player sees as the kind of a card on the pile; nil = its back.
local function seen(s, me, i)
  local card = s.pile[i]
  local calm = s.p == 0 and not s.giant and not s.over
  if i == #s.pile and calm and s.late[me] and s.t - s.at < LATE then return nil end
  if s.fake and s.fake.card == card.id and s.fake.by ~= me and calm then return s.fake.kind end
  return card.kind
end

local function name_of(s, ctx, seat) return ctx.names[s.players[seat]] or "Player " .. seat end

-- The size at which big words still fit on the board.
local function fit(words, size) return math.max(1, math.min(size, 26 / #words)) end

-- The banner: its words, the line under them, and whether there is something for me to do.
local LIVE = "A pair, a sandwich or a star"
local function banner(s, ctx, me, result, arming)
  local function say(words, hint, mine, sign) return { type = "banner", text = words, hint = hint, mine = mine, icon = sign or "bolt_rounded" } end
  if result then
    local best = result.winner and seat_of(s, result.winner)
    return say(best == nil and "A DRAW!" or best == me and "YOU WIN!" or string.upper(name_of(s, ctx, best)) .. " WINS!", result.forfeit and "Everybody else left" or "Most cards win", best == me, "flag_rounded")
  end
  if s.out[me] then return say("YOU LEFT", "", false, "flag_rounded") end
  if arming then return say("PICK A PLAYER", "Tap the red ones", true, "touch_app_rounded") end
  if s.giant then return say("GIANT HAND!", "It takes everything", false, "back_hand_rounded") end
  if s.p == 0 then
    if s.lock[me] > 0 then return say("OUCH! HAND HURTS", "Slap only what matches", false, "back_hand_rounded") end
    if s.glue[me] > 0 and s.glue[me] < GLUE then return say("STUCK! TAP " .. s.glue[me] .. " MORE", "Pull your hand off the glue", true, "touch_app_rounded") end
    if s.made == 0 then return say("GET READY...", LIVE, false, "hourglass_top_rounded") end
    if s.fake and s.fake.by == me and s.fake.card then return say("FAKE! DO NOT SLAP", "Only you know", false, "theater_comedy_rounded") end
    if s.lag[me] > 0 or s.late[me] then return say("YOU ARE LAGGING...", "Your cards turn over late", false, "hourglass_top_rounded") end
    if s.glue[me] > 0 then return say("GLUED! TAP 3 TIMES", "At the next match", true, "back_hand_rounded") end
    if s.left == 0 and s.open then return say("LAST CARD!", LIVE, true) end
  end
  return say("LIVE: SLAP FIRST!", LIVE, true)
end

local function effects(s, ctx, me)
  local list = {}
  for i = #s.log, 1, -1 do
    local e, n = s.log[i], 0
    local function fx(t)
      n = n + 1
      t.id = e.id .. "." .. n
      list[#list + 1] = t
    end
    local mine = e.seat == me
    local x, y = 6.5, 7
    if e.seat > 0 then x, y = seat_at(s, me, e.seat) end
    local color = SEAT[e.seat] or C.white
    local pile = { x = HIT_X, y = HIT_Y }
    if e.kind == "flip" then
      fx({ land = "c" .. e.card, fx = "shockwave", size = 1.7, color = C.white, sound = "place", buzz = false })
      fx({ land = "c" .. e.card, fx = "kick", angle = 0.25, power = 0.25 })
    elseif e.kind == "slap" then
      local first = e.nth == 1
      if first then
        fx({ fx = "hit", at = pile, delay = 70, color = color, size = 4, power = 1.3, sound = "explode", buzz = "heavy" })
        fx({ fx = "kick", delay = 70, angle = 0.25, power = 1.7 })
        fx({ fx = "shockwave", at = pile, delay = 80, color = C.white, size = 6 })
        fx({ fx = "smoke", at = { x = HIT_X - 2, y = HIT_Y + 1.6 }, delay = 90, size = 1.6 })
        fx({ fx = "smoke", at = { x = HIT_X + 2, y = HIT_Y + 1.6 }, delay = 90, size = 1.6 })
      else
        fx({ fx = "hit", at = pile, delay = 70, color = color, size = 2, power = 0.5, sound = "hit", buzz = mine and "medium" or "light" })
        fx({ fx = "kick", delay = 70, angle = 0.25, power = 0.6 })
      end
    elseif e.kind == "wrong" then
      fx({ fx = "hit", at = { x = HIT_X + 1.2, y = HIT_Y + 1 }, delay = 70, color = C.coral, size = 2.4, power = mine and 1.2 or 0.5, sound = "hit", buzz = mine and "heavy" or false })
      if mine then
        fx({ fx = "flash", color = C.coral, power = 0.4, delay = 70 })
        fx({ fx = "shake", power = 0.9, delay = 70 })
      end
      if e.laugh or e.by or mine then
        local words = e.fake and (mine and "FAKED!" or "HA HA!") or e.by and "PUPPET!" or "WRONG!"
        fx({ fx = "text", at = { x = 6.5, y = 5.4 }, text = words, color = (e.fake or e.by) and C.violet or C.coral, size = 1.9, ms = 900, delay = 90 })
      end
      fx({ fx = "text", at = { x = x + (mine and 0.6 or 0), y = y + (mine and -1 or 0.6) }, text = e.n > 0 and "-" .. e.n or "OW!", color = C.coral, size = 1.6, ms = 800, delay = 250, sound = "steal" })
      if e.by then
        local u, v = seat_at(s, me, e.by)
        fx({ fx = "beam", at = { x = u, y = v }, to = { x = x, y = y }, color = C.violet, ms = 400, sound = false })
      end
    elseif e.kind == "take" then
      local words = mine and "YOURS! +" .. e.n or string.upper(name_of(s, ctx, e.seat)) .. " +" .. e.n
      fx({ fx = "text", at = { x = 6.5, y = 7.6 }, text = words, color = color, size = fit(words, 2), ms = 1100, sound = "whoosh", buzz = mine and "medium" or false })
      fx({ fx = "burst", at = { x = x, y = y }, color = color, size = 3, delay = 480, sound = "coin", buzz = mine and "medium" or false })
      if mine then fx({ fx = "confetti", at = { x = x, y = y }, count = 24, delay = 480 }) end
    elseif e.kind == "steal" then
      local u, v = seat_at(s, me, e.from)
      fx({ fx = "slash", at = pile, color = color, size = 5, sound = "slash", buzz = "heavy" })
      fx({ fx = "text", at = { x = 6.5, y = 4.6 }, text = "STOLEN!", color = C.coral, size = 2.4, ms = 1200, sound = "steal" })
      fx({ fx = "smoke", at = { x = u, y = v }, size = 1.5, delay = 100 })
    elseif e.kind == "pull" then
      fx({ fx = "burst", at = { x = (mine and 6.6 or x), y = mine and 11.6 or y }, color = C.slime, size = mine and 2.6 or 1.4, sound = "pop", buzz = mine and "medium" or false })
    elseif e.kind == "faster" then
      fx({ fx = "text", at = { x = 6.5, y = 5.4 }, text = "FASTER!", color = C.yellow, size = 2.2, ms = 1000, sound = "go", buzz = "medium" })
    elseif e.kind == "tie" then
      fx({ fx = "text", at = { x = 6.5, y = 6.8 }, text = "TIE! " .. EXTRA .. " MORE CARDS", color = C.yellow, size = 1.7, ms = 1500, sound = "go", buzz = "heavy" })
    elseif e.kind == "reveal" then
      fx({ fx = "text", at = { x = 6.5, y = 5.4 }, text = "IT WAS A FAKE!", color = C.violet, size = 1.6, ms = 900, sound = "pop" })
      fx({ fx = "smoke", at = { x = FAN[1][1], y = FAN[1][2] }, size = 2.4 })
    elseif e.kind == "sneaky" and mine then
      fx({ fx = "smoke", at = { x = x, y = y }, size = 2, sound = "whoosh" })
    elseif e.kind == "strings" or e.kind == "glue" then
      local u, v = seat_at(s, me, e.to)
      if e.to == me then u, v = 6.6, 12 end
      local col = e.kind == "glue" and C.slime or C.violet
      fx({ fx = "beam", at = { x = x, y = y }, to = { x = u, y = v }, color = col, ms = 350, sound = "zap" })
      fx({ fx = "burst", at = { x = u, y = v }, color = col, size = 2.4, count = 36, delay = 120, sound = "place", buzz = e.to == me and "heavy" or false })
    elseif e.kind == "lag" then
      fx({ fx = "shockwave", at = { x = 6.5, y = 7.5 }, color = C.violet, size = 7, sound = "freeze" })
    elseif e.kind == "peek" and mine then
      fx({ fx = "glow", at = { x = DECK[1], y = DECK[2] }, color = C.yellow, size = 4, sound = "go" })
    elseif e.kind == "giant" then
      fx({ sound = "whoosh", buzz = "medium" })
      fx({ fx = "explode", at = { x = 6.5, y = 7.7 }, delay = 360, color = color, size = 5, power = 1.6, buzz = "heavy" })
      fx({ fx = "shockwave", at = { x = 6.5, y = 7.7 }, delay = 380, color = C.white, size = 11 })
      fx({ fx = "shake", delay = 370, power = 2 })
      fx({ fx = "text", at = { x = 6.5, y = 4.8 }, delay = 380, text = "GIANT HAND!", color = C.yellow, size = 2.4, ms = 700 })
    elseif e.kind == "crash" then
      local _, seats = others(s, e.seat)
      for _, i in ipairs(seats) do
        local u, v = seat_at(s, me, i)
        fx({ fx = "burst", at = { x = u, y = v }, color = SEAT[i], size = 1.8, sound = "steal", buzz = i == me and "heavy" or false })
      end
    elseif e.kind == "won" and e.seat == 0 then
      fx({ fx = "text", at = { x = 6.5, y = 7.6 }, text = "A DRAW!", color = C.white, size = 2.6, ms = 1900, sound = "go", buzz = "heavy" })
    elseif e.kind == "won" then
      local words = mine and "YOU WIN!" or string.upper(name_of(s, ctx, e.seat)) .. " WINS!"
      fx({ fx = "text", at = { x = 6.5, y = 6.6 }, text = words, color = C.yellow, size = fit(words, 2.6), ms = 1900, sound = "go", buzz = "heavy" })
      fx({ fx = "text", at = { x = 6.5, y = 8.6 }, text = s.score[e.seat] .. " CARDS", color = C.white, size = 1.6, ms = 1700, delay = 200 })
      fx({ fx = "shockwave", at = { x = x, y = y }, color = C.yellow, size = 6 })
      for i = 1, 4 do
        fx({ fx = "confetti", at = { x = 1 + i * 2.2, y = 5 + i % 2 * 3 }, count = 36, delay = i * 170, sound = "pop" })
        fx({ fx = "coins", at = { x = 6.5, y = 7.8 }, to = { x = x, y = y }, count = 6, delay = i * 190, sound = i % 2 == 1 and "coin" or false })
      end
    elseif e.kind == "leave" then
      fx({ fx = "smoke", at = { x = x, y = y }, size = 2.5, sound = "whoosh" })
    end
  end
  return list
end

function view(s, ctx)
  local result = ctx.outcome or standing(s)
  local me = seat_of(s, ctx.me) or 1
  local playing = not result and not s.out[me]
  local arming = playing and ctx.arming or nil
  local items, taps = {}, {}
  local function add(t) items[#items + 1] = t end
  local function words(id, x, y, w, h, z, child) add({ id = id, x = x, y = y, w = w, h = h, z = z, enter = "none", leave = "none", child = { type = "center", child = child } }) end

  add({ id = "table", x = 6.5, y = 7.5, w = 11.8, h = 8, z = 1, shape = "box", radius = 0.42, color = C.cell, enter = "none" })
  if playing and (s.lock[me] > 0 or arming) then
    add({ id = "frame", x = 6.5, y = 7, w = 12, h = 13, z = 0.5, shape = "box", radius = 0.035, color = C.none, edge = C.coral, border = 0.01, enter = "fade", leave = "fade" })
  end

  -- ── cards ──
  local sweeping = s.taker and s.p > (s.giant and HAUL - 1 or LIFT)
  local tx, ty = 0, 0
  if s.taker then tx, ty = seat_at(s, me, s.taker) end
  local n = #s.pile
  local function card(id, kind, x, y, w, turn, z, o)
    local f = kind and FACE[kind] or nil
    local t = o or {}
    t.id, t.x, t.y, t.w, t.h, t.rotate, t.z = id, x, y, w, w * 1.36, turn, z
    t.shape, t.radius, t.color, t.edge, t.border = "box", 0.1, f and f[1] or C.back, C.ink, w > 3 and 0.025 or 0.045
    t.icon, t.ink = f and f[2] or t.icon or "auto_awesome_rounded", C.ink
    t.change, t.style, t.enter, t.leave = "flip", "glide", "none", "none"
    add(t)
    if t.marks and f then
      -- Corner marks, once the card has turned over. The big sign never waits for them.
      local co, si = math.cos(turn * 2 * math.pi), math.sin(turn * 2 * math.pi)
      for i = -1, 1, 2 do
        local px, py = i * 0.36 * w, i * 0.39 * w * 1.36
        add({ id = id .. (i < 0 and "a" or "b"), x = x + px * co - py * si, y = y + px * si + py * co, size = w * 0.2, rotate = turn, z = z + 0.5, shape = "none", icon = f[2], ink = C.ink,
              ms = t.ms, enter = "pop", delay = t.arc and 260 or nil, leave = "none" })
      end
    end
  end
  for i = math.max(1, n - 7), n do
    local c = s.pile[i]
    local slot = n - i + 1
    local p = FAN[math.min(3, slot)]
    if sweeping then
      card("c" .. c.id, c.kind, tx, ty, 0.9, 0.1 * (i % 3), 18 + i * 0.1, { ms = 380, delay = 28 * (n - i), opacity = s.p >= (s.giant and HAUL + 2 or LIFT + 3) and 0 or 1 })
    else
      local wiggle = (c.id * 7 % 5 - 2)
      local kind = seen(s, me, i)
      local jump = s.giant and s.p >= CRASH and s.p < HAUL and 1 or 0
      card("c" .. c.id, kind, p[1] - (slot > 3 and 0.12 * (slot - 3) or 0) + wiggle * 0.05 + jump * wiggle * 0.9, p[2] + (slot > 3 and wiggle * 0.12 or 0) + jump * (c.id % 3 - 1) * 1.1,
        3.7, p[3] + wiggle * 0.006 + jump * wiggle * 0.07, 10 + i - n + 7,
        { ms = slot == 1 and 230 or 200, arc = slot == 1 and not s.giant and 0.8 or nil, icon = not kind and "hourglass_top_rounded" or nil, marks = slot <= 3 and not s.giant })
    end
  end
  -- The deck: the next card on it is the one that will flip.
  if s.left > 0 and not result then
    for i = math.min(3, s.left // 8), 1, -1 do
      add({ id = "deck" .. i, x = DECK[1] + 0.09 * i, y = DECK[2] + 0.1 * i, w = 1.75, h = 2.38, z = 5 - i * 0.1, shape = "box", radius = 0.1, color = C.back, edge = C.ink, border = 0.045, enter = "none", leave = "none" })
    end
    local peek = s.peek[me] > 0 and playing
    local kind = peek and s.next or nil
    card("c" .. (s.made + 1), kind, DECK[1], DECK[2], peek and 2.0 or 1.75, 0, 8)
    if peek then add({ id = "eye", x = DECK[1] - 1.55, y = DECK[2], size = 1.2, z = 9, shape = "circle", color = C.yellow, edge = C.ink, border = 0.07, icon = "visibility_rounded", ink = C.ink }) end
    local last = s.left <= 10
    add({ id = "pill", x = DECK[1] + 0.1, y = DECK[2] + 1.12, w = 1.6, h = 0.95, z = 18.5, shape = "box", radius = 0.3, color = last and C.yellow or C.white, edge = C.ink, border = 0.07, bump = last and s.left or nil, enter = "none" })
    add({ id = "left", x = DECK[1] + 0.1, y = DECK[2] + 1.12, size = 1.25, z = 18.6, shape = "none", text = tostring(s.left), ink = C.ink, enter = "none" })
  end
  -- Cards that were just paid fly under the pile; under a giant hand, all over the table.
  for _, f in ipairs(s.fines) do
    if s.giant and s.p <= HAUL + 2 or s.t - f.t <= 3 and not sweeping then
      local fx, fy = seat_at(s, me, f.seat)
      for i = 1, f.n do
        local x, y = 3.2 + 0.3 * i, 8.4 + 0.25 * (i % 3)
        if s.giant then x, y = 2.6 + (i * 2.3 + f.seat * 1.7) % 8, 5.6 + (i * 1.9 + f.seat * 1.1) % 4.4 end
        if sweeping then x, y = tx, ty end
        add({ id = "f" .. f.t .. "." .. f.seat .. "." .. i, x = x, y = y, w = 1.7, h = 2.3, rotate = (i + f.seat) * 0.13, z = s.giant and 75 + i or 9, shape = "box", radius = 0.1,
              color = C.back, edge = C.ink, border = 0.045, from = { x = fx, y = fy }, ms = 380, delay = sweeping and 25 * i or s.giant and 50 * i or 200 + 60 * i, arc = 1.5, style = "glide", leave = "fade" })
      end
    end
  end
  if pot(s) > 0 and not s.taker then
    add({ id = "pot", x = 11.2, y = 9.6, size = 1.9, z = 26, shape = "circle", color = C.yellow, edge = C.ink, border = 0.05, text = "+" .. pot(s), ink = C.ink, bump = pot(s) })
  end

  -- ── hands and faces ──
  local nth = {}
  for i, h in ipairs(s.slaps) do nth[h.seat] = i end
  local best, plates = places(s)[1] or {}, {}
  for seat = 1, #s.players do
    local x, y, k, hx, hy, turn, hk = seat_at(s, me, seat)
    local gone, hurt = s.out[seat], s.lock[seat] > 0
    local aim = arming and can_hit(s, arming, me, seat)
    local o = { z = 20 + seat, arm_z = 19.5, ms = 220, hurt = hurt, glued = s.glue[seat] > 0, left = x > 7 }
    -- The arm stays on while a hand goes back.
    if nth[seat] and s.p > COLLECT and s.p <= LIFT + 1 or s.t - s.smack[seat] == SMACK then o.arm = 7 / hk end
    local down = nth[seat] and s.p <= COLLECT and not s.giant
    local taking = s.taker == seat and not s.giant and s.p == LIFT
    local c, sn = math.sin(turn * 2 * math.pi), -math.cos(turn * 2 * math.pi)
    if down or taking then
      -- On the pile, one on top of the other, each from its own side.
      local i = nth[seat] or 7
      hx, hy = HIT_X - c * 0.9, HIT_Y - sn * 0.9 - 0.16 * (i - 1)
      o.ms, o.z = 85, 40 + i * 2
      o.arm = 7 / hk
    elseif s.t - s.smack[seat] < SMACK and s.p == 0 then
      hx, hy = HIT_X + 1.2 - c * 1.5, HIT_Y + 1 - sn * 1.5
      o.ms, o.z, o.arm = 85, 60 + seat, 7 / hk
    elseif sweeping and s.taker == seat and not s.giant then
      o.ms, o.z, o.arm = 400, 40, 7 / hk
    elseif hurt and seat == me then
      hx = hx + (s.t % 2 == 0 and 0.12 or -0.12)
      o.ms = 150
    elseif seat ~= me and s.glue[seat] == 0 and not gone and s.p == 0 and not s.over then
      -- Fingers itch.
      hx, hy = hx + c * ((s.t + seat * 3) % 6 < 3 and 0.12 or 0), hy + sn * ((s.t + seat * 3) % 6 < 3 and 0.12 or 0)
      o.ms = 400
    end
    if not gone then draw_hand(items, "h" .. seat, hx, hy, turn, hk, SEAT[seat], SLEEVE[seat], o) end

    local mood = gone and "gone" or hurt and "hurt" or s.taker == seat and "happy" or s.giant and s.giant ~= seat and "scared" or s.giant and "happy"
      or s.taker and "sad" or "ok"
    if result then mood = gone and "gone" or result.winner == s.players[seat] and "happy" or "sad" end
    local tox, toy = HIT_X - x, HIT_Y - y
    local d = math.sqrt(tox * tox + toy * toy)
    if aim then
      add({ id = "ring" .. seat, x = x, y = y, size = 2.7 * k, z = 29, shape = "circle", color = C.cell, edge = C.coral, border = 0.08, pulse = true })
      -- Against one rival there is nothing to aim: the whole table is the target.
      local two = #s.players == 2
      taps[#taps + 1] = { x = two and 6.5 or x, y = two and 7 or y + 0.2, w = two and 12 or #s.players >= 5 and 3 or 3.6, h = two and 13 or 3.4, onTap = { actionType = "move", data = { seat = seat } } }
    end
    draw_face(add, "u" .. seat, x, y, k, SEAT[seat], mood, { tox / d, toy / d }, (s.t + seat * 7) % 19 == 0)
    if s.puppet[seat] > 0 then
      for i = -1, 1 do add({ id = "string" .. seat .. i, x = x + i * 0.45, y = y - 1.9, w = 0.12, h = 2.4, z = 34, shape = "box", color = C.violet, leave = "fade" }) end
    end
    -- Who sees the cards too late. Without it the one who did it would not see that it works.
    if (s.lag[seat] > 0 or s.late[seat]) and not gone and not result then
      add({ id = "slow" .. seat, x = math.min(x + 1.05 * k, 11.7), y = math.max(y - 0.75 * k, 1.35), size = 1.3 * k, z = 36, shape = "circle", color = C.violet, edge = C.ink, border = 0.07, icon = "hourglass_bottom_rounded", ink = C.ink })
    end
    local lead = false
    for _, i in ipairs(#best < #s.players and best or {}) do lead = lead or i == seat end
    -- The plate: how many cards, the number everybody plays for, and a cup for who leads.
    plates[seat] = { seat = seat, name = (seat == me and "You" or name_of(s, ctx, seat)) .. (gone and " left" or ""), value = tostring(s.score[seat]), out = gone,
      under = true, aim = aim or nil, onTap = aim and { actionType = "move", data = { seat = seat } } or nil, child = (lead or #s.players > 2) and
      { type = "container", width = 26, height = 22, animate = false, decoration = { color = lead and C.yellow or C.none, borderRadius = 7 },
        child = { type = "icon", icon = "emoji_events_rounded", size = 17, color = lead and C.ink or C.none } } or nil }
    if result and result.winner == s.players[seat] then
      add({ id = "cup", x = math.min(x + 1.2 * k, 11.15), y = y - 1.0 * k, size = 1.6 * k, z = 70, icon = "emoji_events_rounded", color = C.yellow, pulse = true })
    end
  end

  -- ── the giant hand ──
  if s.giant then
    local gx, gy, mine = 6.5, 7.8, s.giant == me
    local o = { z = 60, ms = 360, from = 22, arm = s.p >= CRASH and 6 or nil }      -- the arm would arrive before the hand
    if s.p >= HAUL then
      o.from, o.ms = nil, 650
      gx, gy = mine and 6.5 or tx, mine and 24 or -9
    end
    add({ id = "shade", x = 6.5, y = 8.3, w = s.p >= HAUL and 0.5 or 9, h = s.p >= HAUL and 0.5 or 7, z = 19, shape = "circle", color = C.page, enter = "grow", opacity = s.p >= HAUL and 0 or 1 })
    draw_hand(items, "giant", gx, gy, mine and 0.01 or 0.5, 3.2, SEAT[s.giant], SLEEVE[s.giant], o)
  end

  -- ── my side ──
  if #s.slaps > 0 and s.p < PAUSE - 1 and not s.giant then
    add({ id = "row", x = 6.5, y = 11.9, w = #s.slaps * 1.95 + 0.4, h = 2.7, z = 79, shape = "box", radius = 0.2, color = C.page, enter = "fade", leave = "fade" })
    for i, h in ipairs(s.slaps) do
      local x = 6.5 + (i - (#s.slaps + 1) / 2) * 1.95
      add({ id = "o" .. s.made .. "." .. h.seat, x = x, y = 11.4, size = 1.5, z = 80, shape = "circle", color = SEAT[h.seat], edge = i == 1 and C.white or C.ink, border = 0.08, text = tostring(i), ink = C.ink, ms = 120 })
      words("w" .. s.made .. "." .. h.seat, x, 12.65, 2.1, 0.85, 80, text(i == 1 and "FIRST" or string.format("+%.2fs", h.ms / 1000), 16, i == 1 and C.yellow or C.white))
    end
  end

  local badge = 0
  local function note(id, icon, col, count)
    local x = 11.25 - 1.55 * badge
    badge = badge + 1
    add({ id = id, x = x, y = 12.4, size = 1.5, z = 50, shape = "circle", color = col, edge = C.ink, border = 0.06, icon = icon, ink = C.ink })
    if count then add({ id = id .. "n", x = x + 0.5, y = 12.95, size = 0.8, z = 51, shape = "circle", color = C.ink, edge = col, border = 0.1, text = tostring(count), ink = C.white }) end
  end
  if playing and #s.slaps == 0 then
    if s.thief[me] > 0 then note("nthief", "local_mall_rounded", C.violet) end
    if s.fake and s.fake.by == me then note("nfake", "theater_comedy_rounded", C.violet) end
  end

  -- When to slap, in pictures. The one that counted lights up.
  local before = {}
  for i = 1, n - 1 do before[i] = s.pile[i] end
  local why = #s.slaps > 0 and n > 0 and s.open == s.made and match_of(before, s.pile[n].kind) or ""
  local strip = {}
  for k, r in ipairs({ { "pair", { 2, 2 } }, { "sandwich", { 1, 3, 1 } }, { "star", { STAR } } }) do
    local on, cards = why == r[1], {}
    for i, kind in ipairs(r[2]) do
      cards[i] = { type = "container", width = 29, height = 38, margin = { left = 1.5, right = 1.5 }, animate = false,
        decoration = { color = FACE[kind][1], borderRadius = 5, border = { color = C.ink, width = 2 } }, child = { type = "icon", icon = FACE[kind][2], size = 20, color = C.ink } }
    end
    if k > 1 then strip[#strip + 1] = { type = "sizedBox", width = 6 } end
    strip[#strip + 1] = { type = "expanded", child = { type = "motion", curve = "bump", from = { scale = 1 }, scale = 1.12, ms = 380, replay = on and s.made or 0, child =
      { type = "container", height = 50, decoration = { color = on and C.yellow or C.cell, borderRadius = 12 }, child =
        { type = "row", mainAxisAlignment = "center", children = cards } } } }
  end

  -- The whole lower table is the pile for a thumb.
  if playing and not arming and n > 0 and s.lock[me] == 0 and not nth[me] and not s.giant and s.p <= COLLECT then
    taps[1] = { x = 6.5, y = 9.2, w = 12, h = 8.6, onTap = { actionType = "move", data = { card = s.made } } }
  end

  return { type = "column", children = {
    { type = "seats", items = plates, me = me },
    { type = "sprites", cols = COLS, rows = ROWS, flow = TICK, clip = true, each = { ms = 180, style = "glide" },
      items = items, taps = taps, effects = effects(s, ctx, me), label = "Slap table" },
    banner(s, ctx, me, result, arming),
    { type = "row", children = strip },
  } }
end

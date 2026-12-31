-- Old Maid: pick a hidden card from the next player, pairs go away by themselves,
-- and whoever has the grumpy cat at the end is last. 2 to 6 players.
--
--  1. The cards deal themselves, and the first pairs go away.
--  2. In your turn you tap one of the hidden cards of the next player. It turns over
--     in the middle: a pair goes away, anything else goes into your hand, at a random place.
--  3. No cards left = safe. The last one in has the cat and is last.
--  4. With 2 players a round is short, so they play until one had the cat LOSSES times.
--  5. Tapping one of your own cards pushes it up. That is all it does.
--  6. After 12 seconds the game picks for whoever sleeps (the card that is pushed up, if
--     there is one), the next time after 6, then after 3. At CAP the cat decides.
--  7. Who leaves: their cards go to those still in, pairs go away as always.
--  8. A tap that comes too late is accepted and does nothing.
--
-- What is hidden: a card of somebody else is only ever drawn as "place k of that hand",
-- never with its number. Which card it is, a player sees in their own hand, in the
-- middle after their own pick, on the pile, or with a cheat.

local TICK = 400
manifest = {
  tick = TICK,
  cheats = {
    peek   = { secret = true, cost = 15, cooldown = 8, target = "none", icon = "visibility_rounded",
               description = "See 3 cards of the hand you pick from" },
    magnet = { secret = true, cost = 20, cooldown = 9, target = "card", icon = "back_hand_rounded",
               description = "Choose a card of yours: the next one who picks from you gets it" },
    mask   = { secret = true, cost = 20, cooldown = 10, target = "none", icon = "theater_comedy_rounded",
               description = "Your cat looks like a normal card to the next one who gets it" },
    pair   = { cost = 30, cooldown = 10, target = "card", icon = "join_inner_rounded",
               description = "Pull the partner of one of your cards out of any hand" },
    meow   = { cost = 35, cooldown = 12, target = "player", icon = "pets_rounded",
               description = "The cat jumps into the hand you choose, wherever it is" },
    swap   = { super = true, target = "player", icon = "swap_horiz_rounded",
               description = "Swap your whole hand with one player" },
  },
}

-- ═══ cards ══════════════════════════════════════════════════════════════════

-- A card is a number: picture p has the cards 4p - 3 to 4p. The cat is alone.
local CAT = 99
-- By number of players: how many pictures are split over the hands, and how many cards each has.
-- With many players four of each, or a pick would hardly ever make a pair.
local SPLIT = { { 0, 2 }, { 11, 2 }, { 16, 2 }, { 12, 2 }, { 8, 4 }, { 7, 4 } }
local LOSSES = 2                            -- with 2 players: so many cats and you lose
local WAIT = { 30, 15, 8 }                  -- ticks for a turn: awake, slept once, slept again
local CAP = 900                             -- ticks a match lasts at most: 6 minutes
local STUCK = 9                             -- ticks to look at the cat at the end
local HELD, OPEN, DROP = 5, 3, 1            -- a picked card: ticks in the middle, when it turns, when it goes on

-- Every picture has its own sign and colour.
local PICS = {
  { "local_pizza_rounded", "#FFD93D" }, { "favorite_rounded", "#FF6B6B" }, { "rocket_launch_rounded", "#4FC3F7" }, { "eco_rounded", "#A6E22E" },
  { "icecream_rounded", "#FFFFFF" }, { "umbrella_rounded", "#B388FF" }, { "sports_basketball_rounded", "#FFA07A" }, { "anchor_rounded", "#98D8C8" },
  { "key_rounded", "#FFEC9E" }, { "bolt_rounded", "#00F5FF" }, { "directions_car_rounded", "#FF7A2A" }, { "ac_unit_rounded", "#A7E1FB" },
  { "music_note_rounded", "#D9C4FF" }, { "local_florist_rounded", "#FFB5B5" }, { "bug_report_rounded", "#D2F096" }, { "cake_rounded", "#FFD0BC" },
  { "lightbulb_rounded", "#CCECE4" }, { "flight_rounded", "#80FAFF" }, { "smart_toy_rounded", "#FFBC94" }, { "star_rounded", "#C77BA8" },
  { "sailing_rounded", "#00A9B0" }, { "headphones_rounded", "#5B8278" }, { "home_rounded", "#FF80CC" }, { "savings_rounded", "#FF0099" },
}

local function pic_of(c) return c ~= CAT and (c + 3) // 4 or 0 end

local function whole(n, lo, hi)
  return type(n) == "number" and n == math.floor(n) and n >= lo and n <= hi
end

local function shuffle(list)
  for i = #list, 2, -1 do
    local j = math.random(i)
    list[i], list[j] = list[j], list[i]
  end
  return list
end

local function has(hand, card)
  for i = 1, #hand do
    if hand[i] == card then return i end
  end
  return nil
end

-- Where in this hand there is a card with the same picture, or nil.
local function partner(hand, card)
  for i = 1, #hand do
    if hand[i] ~= card and pic_of(hand[i]) == pic_of(card) then return i end
  end
  return nil
end

-- ═══ seats and events ═══════════════════════════════════════════════════════

local function seat_of(s, uid)
  for i = 1, #s.players do
    if s.players[i] == uid then return i end
  end
  return nil
end

-- Still in: neither gone nor safe.
local function is_in(s, seat) return s.players[seat] ~= nil and not s.out[seat] and s.place[seat] == 0 end

local function count_in(s)
  local n = 0
  for i = 1, #s.players do
    if is_in(s, i) then n = n + 1 end
  end
  return n
end

local function next_in(s, seat)
  for _ = 1, #s.players do
    seat = seat % #s.players + 1
    if is_in(s, seat) then return seat end
  end
  return seat
end

-- What just happened, for the screen to play once. The last eight, newest first.
local function event(s, kind, seat, e)
  e = e or {}
  s.n = s.n + 1
  e.id, e.kind, e.seat = s.n, kind, seat
  table.insert(s.log, 1, e)
  s.log[9] = nil
end

-- The number a player knows a card by: a cat with a mask on has the number of what it looks like.
local function known(s, seat, c)
  return c == CAT and s.mask and s.mask.to == seat and 4 * s.mask.pic - 3 or c
end

-- The card in this hand that its owner knows by this number, or nil.
local function own(s, seat, number)
  for _, c in ipairs(s.hands[seat]) do
    if known(s, seat, c) == number then return c end
  end
  return nil
end

-- The cards are being dealt, or a round is over.
local function busy(s) return s.deal > 0 or s.done > 0 or s.over end

-- ═══ a round ════════════════════════════════════════════════════════════════

local function begin_turn(s, seat)
  s.turn, s.from, s.step = seat, next_in(s, seat), 0
  s.turns = s.turns + 1
  s.left = WAIT[math.min(s.idle[seat] + 1, #WAIT)]
end

local function away(s, seat, a, b, other)
  s.pile[#s.pile + 1] = { a, b, seat }
  if #s.pile > 6 then table.remove(s.pile, 1) end
  s.show = 4
  event(s, "pair", seat, { cards = { a, b }, other = other })
end

-- Pairs in one hand go away.
local function drop(s, seat)
  local hand, k = s.hands[seat], 1
  while k <= #hand do
    local j = partner(hand, hand[k])
    if j then
      local a, b = hand[k], hand[j]
      table.remove(hand, j)
      table.remove(hand, k)
      away(s, seat, a, b)
    else
      k = k + 1
    end
  end
end

-- After every change: who has no cards is safe, and the last one in has the cat.
local function settle(s)
  for k = 0, #s.players - 1 do
    -- First the one picked from, then the others in order: that is the order they got rid of their cards.
    local i = (s.from + k - 1) % #s.players + 1
    if is_in(s, i) and #s.hands[i] == 0 and not (s.held and s.held.by == i) then
      s.safe[#s.safe + 1] = i
      s.place[i] = #s.safe
      s.up[i] = 0
      event(s, "safe", i, { place = #s.safe })
    end
  end
  if s.held or s.deal > 0 then return s end
  if count_in(s) == 1 then
    s.loser = next_in(s, 1)
    s.done, s.step = STUCK + 3, 0              -- the last pair first, then the cat
  elseif s.step == 0 then
    -- A cheat took the cards of who was to pick, or of who was picked from.
    if not is_in(s, s.turn) then begin_turn(s, next_in(s, s.turn))
    elseif not is_in(s, s.from) then s.from = next_in(s, s.turn) end
  end
  return s
end

local function deal(s)
  local n = #s.players
  for i = 1, n do
    s.hands[i], s.place[i], s.up[i], s.rig[i], s.peek[i], s.fresh[i] = {}, 0, 0, 0, {}, 0
  end
  s.safe, s.pile, s.mask, s.held, s.loser, s.show = {}, {}, nil, nil, 0, 0
  local pics = {}
  for i = 1, #PICS do pics[i] = i end
  shuffle(pics)
  -- One pair for everybody to start with: it shows what a pair does.
  for i = 1, n do
    local p = table.remove(pics)
    s.hands[i] = { 4 * p - 3, 4 * p - 2 }
  end
  -- The others are split, each card of a picture to another of the smallest hands.
  local cat = math.random(n)
  for _ = 1, SPLIT[n][1] do
    local p, order = table.remove(pics), {}
    for i = 1, n do order[i] = { #s.hands[i] + (i == cat and 1 or 0) + math.random() * 0.9, i } end
    table.sort(order, function(a, b) return a[1] < b[1] end)
    for k = 1, SPLIT[n][2] do table.insert(s.hands[order[k][2]], 4 * p - 4 + k) end
  end
  s.spare = pics                              -- pictures nobody has: what a cat with a mask on can look like
  table.insert(s.hands[cat], CAT)
  for i = 1, n do shuffle(s.hands[i]) end
  s.deal, s.step, s.round = 8, 0, s.round + 1
  s.from = s.turn
  event(s, "deal", s.turn)
end

function init(players)
  local s = { players = players, t = 0, n = 0, log = {}, out = {}, place = {}, hands = {}, cats = {}, idle = {}, up = {}, rig = {}, peek = {},
              fresh = {}, turn = math.random(#players), from = 1, turns = 0, round = 0, done = 0, left = 0, over = false }
  for i = 1, #players do s.out[i], s.cats[i], s.idle[i], s.place[i] = false, 0, 0, 0 end
  deal(s)
  return s
end

local function pick(s, slot)
  local hand, by = s.hands[s.from], s.turn
  local rigged = has(hand, s.rig[s.from])
  local card = hand[rigged or slot]
  table.remove(hand, rigged or slot)
  s.rig[s.from] = 0
  if s.up[s.from] == card then s.up[s.from] = 0 end
  if card == CAT and s.mask then
    if s.mask.to then
      s.mask = nil                            -- fooled one player: that was it
    else
      s.mask.to = by
    end
  end
  s.held, s.step, s.show = { card = card, by = by, from = s.from, slot = slot }, HELD, 0
  event(s, "pick", by, { from = s.from, card = card })
  return settle(s)
end

-- The card in the middle goes on: a pair away, anything else into the hand.
local function land(s)
  local h = s.held
  local hand = s.hands[h.by]
  s.held, s.step = nil, 2
  s.peek[h.by] = {}
  local k = partner(hand, h.card)
  if k then
    s.step = 3
    away(s, h.by, h.card, table.remove(hand, k), h.by)
  else
    table.insert(hand, math.random(#hand + 1), h.card)
    s.fresh[h.by] = h.card
    event(s, "keep", h.by, { card = h.card, from = h.from })
  end
  return settle(s)
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "You are not in this match" end
  if a.up ~= nil then
    if not whole(a.up, 1, CAT) then return nil, "Tap one of your cards" end
    if busy(s) or not is_in(s, seat) then return s end     -- too late: nothing happens
    local card = own(s, seat, a.up)
    if card == nil then return s end
    s.up[seat] = s.up[seat] ~= card and card or 0
    event(s, "up", seat, { up = s.up[seat] ~= 0 })
    return s
  end
  if not whole(a.slot, 1, 60) or type(a.n) ~= "number" then return nil, "Tap a hidden card at the top" end
  if busy(s) or s.held or s.step > 0 or seat ~= s.turn or a.n ~= s.turns or a.slot > #s.hands[s.from] then return s end
  s.idle[seat] = 0
  return pick(s, a.slot)
end

function tick(s, ctx)
  s.t = s.t + 1
  if s.show > 0 then s.show = s.show - 1 end
  if s.over then return s end
  if s.done > 0 then
    s.done = s.done - 1
    if s.done == STUCK then
      s.cats[s.loser] = s.cats[s.loser] + 1
      event(s, "stuck", s.loser)
    end
    if s.done > 0 then return s end
    if #s.players == 2 and s.cats[s.loser] < LOSSES then
      s.turn = s.loser
      deal(s)
    else
      s.over = true
    end
    return s
  end
  if s.t >= CAP then
    for i = 1, #s.players do
      if has(s.hands[i], CAT) or s.held and s.held.card == CAT and s.held.by == i then s.loser = i end
    end
    s.over = true
    event(s, "stuck", s.loser)
    return s
  end
  if s.deal > 0 then
    s.deal = s.deal - 1
    if s.deal == 4 then
      for i = 1, #s.players do drop(s, i) end
    elseif s.deal == 0 then
      if not is_in(s, s.turn) then s.turn = next_in(s, s.turn) end
      begin_turn(s, s.turn)
      settle(s)
    end
    return s
  end
  if s.held then
    s.step = s.step - 1
    if s.step == OPEN then
      s.held.open = true
      event(s, "open", s.held.by, { card = s.held.card })
    elseif s.step <= DROP then
      land(s)
    end
    return s
  end
  if s.step > 0 then
    s.step = s.step - 1
    if s.step == 0 then begin_turn(s, next_in(s, s.turn)) end
    return s
  end
  s.left = s.left - 1
  if s.left <= 0 then
    s.idle[s.turn] = s.idle[s.turn] + 1
    event(s, "sleep", s.turn)
    return pick(s, has(s.hands[s.from], s.up[s.from]) or math.random(#s.hands[s.from]))
  end
  return s
end

-- Gone for good: their cards go to those still in, the smallest hands first.
function leave(s, uid, ctx)
  local seat = seat_of(s, uid)
  if seat == nil or s.out[seat] then return s end
  local cards, was_in = s.hands[seat], is_in(s, seat)
  s.out[seat] = true
  event(s, "leave", seat)
  if s.over or s.done > 0 or not was_in then return s end
  if s.held and s.held.by == seat then
    cards[#cards + 1] = s.held.card
    s.held, s.step = nil, 1
  end
  s.hands[seat] = {}
  local got = {}
  for _, c in ipairs(cards) do
    local best
    for i = 1, #s.players do
      if is_in(s, i) and (best == nil or #s.hands[i] < #s.hands[best]) then best = i end
    end
    if best then
      table.insert(s.hands[best], math.random(#s.hands[best] + 1), c)
      got[best] = true
    end
  end
  if s.deal > 4 then return s end               -- the first pairs go away in a moment anyway
  for i = 1, #s.players do
    if got[i] then drop(s, i) end
  end
  return settle(s)
end

-- Places: who got rid of their cards first, and the cat last. Who left is not named: last.
-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.turns end

function outcome(s, ctx)
  if not s.over then return nil end
  local ranking = {}
  if #s.players == 2 then
    ranking = { s.players[3 - s.loser], s.players[s.loser] }
  else
    for _, i in ipairs(s.safe) do
      if not s.out[i] then ranking[#ranking + 1] = s.players[i] end
    end
    local rest = {}
    for i = 1, #s.players do
      if is_in(s, i) and i ~= s.loser then rest[#rest + 1] = s.players[i] end
    end
    if #rest > 0 then ranking[#ranking + 1] = #rest > 1 and rest or rest[1] end
    if not s.out[s.loser] then ranking[#ranking + 1] = s.players[s.loser] end
  end
  if type(ranking[1]) == "table" then return { draw = true, ranking = ranking, message = "Nobody got safe in time" } end
  return { winner = ranking[1], ranking = ranking, message = "The last one is stuck with the cat" }
end

-- ═══ cheats ═════════════════════════════════════════════════════════════════

-- The seat of who cheats, or nil and why not. `safe`: also for who has no cards any more.
local function cheater(s, ctx, safe)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "You are not in this match" end
  if busy(s) then return nil, "Wait for the cards" end
  if not safe and not is_in(s, seat) then return nil, "You have no cards any more" end
  return seat
end

local function aimed(s, a, seat)
  if not whole(a.seat, 1, #s.players) or a.seat == seat or not is_in(s, a.seat) then return nil, "Pick a player who has cards" end
  return a.seat
end

function cheat_peek(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  local from, list = next_in(s, seat), {}
  for i, c in ipairs(s.hands[from]) do list[i] = c end
  shuffle(list)
  s.peek[seat] = { list[1], list[2], list[3] }
  event(s, "peek", seat)
  return s, { hit = {} }
end

function cheat_magnet(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  local card = own(s, seat, a.up)
  if card == nil then return nil, "Pick one of your cards" end
  s.rig[seat] = card
  event(s, "magnet", seat, { card = a.up })
  return s, { hit = {} }
end

function cheat_mask(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  -- Who has a cat with a mask on does not know it: to them it is not there.
  if not has(s.hands[seat], CAT) or s.mask and s.mask.to == seat then return nil, "You do not have the cat" end
  if s.mask then return nil, "It has a mask on already" end
  s.mask = { by = seat, pic = s.spare[math.random(#s.spare)] }
  event(s, "mask", seat)
  return s, { hit = {} }
end

function cheat_pair(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  local hand = s.hands[seat]
  local card = own(s, seat, a.up)
  if card == nil then return nil, "Pick one of your cards" end
  if #hand < 2 then return nil, "Not with your last card" end
  -- To who has a masked cat it looks like a card: they learn what it is.
  if card == CAT then
    if a.up == CAT then return nil, "The cat has no partner" end
    s.mask = nil
    event(s, "unmask", seat)
    return s, { hit = {} }
  end
  local want, other
  if s.held and pic_of(s.held.card) == pic_of(card) then
    want, other = s.held.card, s.held.by
    s.held, s.step = nil, 2
  end
  for i = 1, #s.players do
    local k = not want and i ~= seat and partner(s.hands[i], card)
    if k then want, other = table.remove(s.hands[i], k), i end
  end
  table.remove(hand, has(hand, card))
  away(s, seat, card, want, other)
  return settle(s), { hit = other ~= seat and { s.players[other] } or {} }
end

function cheat_meow(s, a, ctx)
  local seat, why = cheater(s, ctx, true)
  if seat == nil then return nil, why end
  local to, no = aimed(s, a, seat)
  if to == nil then return nil, no end
  if s.held and s.held.card == CAT then s.held, s.step = nil, 2 end
  for i = 1, #s.players do
    local k = has(s.hands[i], CAT)
    if k then
      table.remove(s.hands[i], k)
      if s.up[i] == CAT then s.up[i] = 0 end
    end
  end
  s.mask = nil
  table.insert(s.hands[to], math.random(#s.hands[to] + 1), CAT)
  s.fresh[to] = CAT
  event(s, "meow", seat, { to = to })
  return settle(s), { hit = { s.players[to] } }
end

function cheat_swap(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  local to, no = aimed(s, a, seat)
  if to == nil then return nil, no end
  s.hands[seat], s.hands[to] = s.hands[to], s.hands[seat]
  for _, i in ipairs({ seat, to }) do s.up[i], s.rig[i], s.fresh[i] = 0, 0, 0 end
  event(s, "swap", seat, { to = to })
  return settle(s), { hit = { s.players[to] } }
end

-- ═══ screen ═════════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { ink = "#121212", cell = "#33102A", dim = "#4A1A3C", back = "#C77BA8", page = "#1C0A17", none = "#00000000",
            mint = "#98D8C8", coral = "#FF6B6B", white = "#FFFFFF", gold = "#FFD93D", sky = "#A7E1FB", violet = "#B388FF" }
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E", "#FFA07A", "#B388FF" }
local NTH = { "1st", "2nd", "3rd", "4th", "5th", "6th" }

-- Three parts: the hand I pick from, the middle where a picked card turns over, my hand.
local COLS, ROWS, MID = 12, 13, 6.5
local TOP = { 1.0, 4.8 }
local STAGE = 6.3
local MINE = { 8.65, 13.4 }
local STRIP = 7.85
local GO = 340                          -- ms a card travels

local function words(data, size, color, family)
  return { type = "text", data = data, textAlign = "center", maxLines = 1, overflow = "ellipsis", style = "bodyMedium",
           copyWithStyle = { fontSize = size, fontWeight = "w700", color = color, fontFamily = family } }
end

-- Place k of n cards between two heights: x, y, w, h, and the room for a tap.
local function place(k, n, zone)
  local rows = n <= 6 and 1 or n <= 16 and 2 or 3
  local per = (n + rows - 1) // rows
  local row = (k - 1) // per
  local here = row < rows - 1 and per or n - per * (rows - 1)
  local high = (zone[2] - zone[1]) / rows
  local step = math.min(12 / per, 2.7)
  local h = math.min(high - 0.2, step * 1.4, 3.5)
  local w = math.min(step * 0.9, h * 0.8)
  step = math.min(step, w + 0.4)
  return MID + ((k - 1) % per - (here - 1) / 2) * step, zone[1] + (row + 0.5) * high, w, h, step, high
end

-- Where the plate of a seat is: above the board.
local function plate(s, seat) return MID + (seat - (#s.players + 1) / 2) * COLS / #s.players, -1.2 end

local function short(name) return string.upper(string.sub(name, 1, 11)) end

-- What the screen plays for each event.
local function effects(s, me, name)
  local list = {}
  for i = #s.log, 1, -1 do
    local e, n = s.log[i], 0
    local function fx(t)
      n = n + 1
      t.id = e.id .. "." .. n
      list[#list + 1] = t
    end
    local mine, at, mid = e.seat == me, { anchor = "seat" .. e.seat }, { x = MID, y = STAGE }
    local k = e.kind
    if k == "deal" then
      for d = 0, 5 do fx({ sound = "whoosh", delay = d * 70 }) end
    elseif k == "up" and mine then
      fx({ sound = "pop", buzz = "tick" })
    elseif k == "sleep" then
      fx({ fx = "text", text = "TOO SLOW!", at = at, color = C.gold, size = 1.3 })
    elseif k == "pick" then
      fx({ sound = e.from == me and "steal" or "whoosh", buzz = (mine or e.from == me) and "light" or false })
      if e.from == me and e.card == CAT then
        fx({ fx = "text", text = "BYE BYE, CAT!", at = { x = MID, y = 10.2 }, color = C.mint, size = 2, ms = 1200 })
        fx({ fx = "confetti", at = { x = MID, y = 11 }, count = 50, sound = "coin" })
      end
    elseif k == "open" and mine then
      if e.card == CAT and not (s.mask and s.mask.to == me) then
        fx({ fx = "text", text = "OH NO! THE CAT!", at = { x = MID, y = 4.4 }, color = C.coral, size = 2.1, ms = 1100, sound = "hit", buzz = "heavy" })
        fx({ fx = "shake", power = 0.9 })
        fx({ fx = "smoke", at = mid, size = 4 })
      else
        fx({ fx = "shockwave", at = mid, color = C.white, size = 4, sound = "place" })
      end
    elseif k == "pair" then
      fx({ fx = "burst", at = mid, color = SEAT[e.seat], size = 3.4, delay = 200, sound = "coin", buzz = mine and "medium" or false })
      fx({ fx = "text", text = mine and "PAIR!" or short(name(e.seat)) .. ": PAIR!", at = { x = MID, y = 4.5 }, color = mine and C.mint or SEAT[e.seat], size = mine and 2.1 or 1.3, delay = 160 })
    elseif k == "safe" then
      fx({ fx = "text", text = "SAFE!", at = at, color = C.mint, size = 1.6, delay = 350, sound = "go" })
      fx({ fx = "confetti", at = at, count = 40, delay = 350 })
      if mine then fx({ fx = "win", sound = false, delay = 350 }) end
    elseif k == "stuck" then
      fx({ fx = "explode", at = { x = MID, y = 5 }, size = 3.5, delay = 350 })
      fx({ fx = "text", text = mine and "YOU HAVE THE CAT!" or short(name(e.seat)) .. " HAS THE CAT!", at = { x = MID, y = 1.4 }, color = C.gold, size = 1.9, ms = 2200, delay = 420 })
      fx({ fx = "shake", power = 1, delay = 350 })
    elseif k == "leave" then
      fx({ fx = "smoke", at = at, size = 3, sound = "whoosh" })
    elseif k == "peek" and mine then
      fx({ fx = "shockwave", at = { x = MID, y = 3 }, color = C.sky, size = 5, sound = "zap" })
    elseif k == "magnet" and mine then
      fx({ fx = "shockwave", at = { sprite = "c" .. e.card }, color = C.violet, size = 4, sound = "zap" })
    elseif k == "mask" and mine then
      fx({ fx = "smoke", at = { sprite = "c" .. CAT }, size = 3, sound = "whoosh" })
      fx({ fx = "text", text = "WHAT CAT?", at = { sprite = "c" .. CAT }, color = C.violet, size = 1.5, ms = 1000 })
    elseif k == "unmask" and mine then
      fx({ fx = "text", text = "IT IS THE CAT!", at = { x = MID, y = STAGE }, color = C.coral, size = 2, ms = 1200, sound = "hit", buzz = "heavy" })
      fx({ fx = "smoke", at = { sprite = "c" .. CAT }, size = 3 })
    elseif k == "meow" then
      local to = { anchor = "seat" .. e.to }
      fx({ fx = "text", text = "MEOW!", at = { x = MID, y = STAGE }, color = C.gold, size = 3, ms = 1000, sound = "steal", buzz = "medium" })
      fx({ fx = "smoke", at = { x = MID, y = STAGE }, size = 4 })
      fx({ fx = "slash", at = to, color = C.coral, size = 3, delay = 380 })
      fx({ fx = "hit", at = to, color = C.coral, size = 1.8, delay = 420, buzz = e.to == me and "heavy" or false })
      if e.to == me then fx({ fx = "shake", power = 0.9, delay = 420 }) end
    elseif k == "swap" then
      local to = { anchor = "seat" .. e.to }
      fx({ fx = "lightning", at = at, to = to, color = SEAT[e.seat], ms = 500, sound = "steal" })
      fx({ fx = "lightning", at = to, to = at, color = SEAT[e.to], ms = 500, delay = 120 })
      fx({ fx = "text", text = "SWAP!", at = { x = MID, y = STAGE }, color = C.gold, size = 3, ms = 1000, delay = 200 })
      fx({ fx = "shake", power = 1, delay = 200 })
    end
  end
  return list
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s, ctx)
  local me = seat_of(s, ctx.me) or 1
  local quiet = busy(s) or result ~= nil                     -- nothing to tap
  local arming = not quiet and ctx.arming or nil
  local inside = is_in(s, me)
  local mine = not quiet and s.turn == me and s.step == 0 and not s.held
  local asked = not quiet and s.from == me and s.step == 0 and not s.held       -- somebody picks from me now
  local two = #s.players == 2
  local open = (s.done == 0 or s.done > STUCK) and not s.over
  local items, taps = {}, {}
  local function name(seat) return seat == me and "You" or ctx.names[s.players[seat]] or "Player " .. seat end
  local function add(t) items[#items + 1] = t return t end
  local function tap(x, y, w, h, data) taps[#taps + 1] = { x = x, y = y, w = w, h = h, onTap = { actionType = "move", data = data } } end

  -- The cat. All its parts travel with its card. To who was fooled it is another card.
  local function cat(x, y, w, z, o)
    local function part(id, dx, dy, pw, ph, color, shape, turn, dz)
      add({ id = "cat" .. id, x = x + dx * w, y = y + dy * w, w = pw * w, h = ph * w, z = z + 0.1 + dz * 0.05, shape = shape, color = color, rotate = turn,
            from = o.from and { x = o.from.x + dx * w, y = o.from.y + dy * w }, enter = o.from and "none" or "fade", ms = o.ms, border = 0, leave = "none" })
    end
    for i = -1, 1, 2 do
      local e = i < 0 and "l" or "r"
      part("ear" .. e, i * 0.25, -0.27, 0.32, 0.4, C.ink, "triangle", i * 0.05, 0)
      part("in" .. e, i * 0.25, -0.24, 0.15, 0.2, C.back, "triangle", i * 0.05, 1)
      part("eye" .. e, i * 0.18, 0.04, 0.25, 0.25, C.gold, "circle", 0, 2)
      part("pup" .. e, i * 0.16, 0.07, 0.08, 0.17, C.ink, "circle", 0, 3)
      part("lid" .. e, i * 0.18, -0.09, 0.36, 0.15, C.ink, "box", i * -0.06, 4)
      part("lip" .. e, i * 0.065, 0.285, 0.17, 0.045, C.white, "box", i * 0.09, 4)
    end
    part("head", 0, 0.08, 0.84, 0.72, C.ink, "circle", 0, 0.5)
    part("nose", 0, 0.19, 0.11, 0.09, C.coral, "triangle", 0.5, 4)
  end

  -- A card face up. `o`: edge, border, from, dim, tilt, id, ms.
  local function face(c, x, y, w, h, z, o)
    o = o or {}
    local as = open and known(s, me, c) or c
    local p = PICS[pic_of(as)]
    add({ id = o.id or "c" .. as, x = x, y = y, w = w, h = h, z = z, rotate = o.tilt, color = p and p[2] or C.white, icon = p and p[1] or nil, ink = C.ink,
          edge = o.edge or C.ink, border = o.edge and 0.075 or 0.045, from = o.from, enter = o.from and "none" or "fade", leave = o.leave or "none", change = "flip", ms = o.ms })
    if not p then cat(x, y, w, z, o) end
  end
  local function hidden(id, x, y, w, h, z, o)
    o = o or {}
    add({ id = id, x = x, y = y, w = w, h = h, z = z, color = o.dim and C.dim or C.back, icon = w > 0.5 and "auto_awesome_rounded" or nil, ink = o.dim and C.back or C.ink,
          edge = o.edge or C.ink, border = o.edge and 0.075 or 0.045, from = o.from, enter = "none", leave = o.leave or "none", change = "flip" })
  end
  local function label(id, x, y, w, data, color, size)
    add({ id = id, x = x, y = y, w = w, h = 0.95, z = 90, shape = "none", enter = "fade", leave = "none", child = { type = "center", child = words(data, size or 17, color or C.white) } })
  end

  -- ── the hand at the top: always the one I pick from (or, when I am safe, the one in play) ──
  local top = inside and next_in(s, me) or s.from
  if open and top ~= me and is_in(s, top) then
    local hand, px, py = s.hands[top], plate(s, top)
    label("toplabel", MID, 0.55, 11.6, mine and "Tap one of " .. name(top) .. "'s cards" or name(top) .. "'s cards")
    for k, c in ipairs(hand) do
      local x, y, w, h, tw, th = place(k, #hand, TOP)
      local up = s.up[top] == c
      if up then y = y - 0.35 end
      local id, o = "t" .. top .. "." .. k, { from = { x = px, y = py }, edge = mine and C.white or up and C.gold or nil }
      if has(s.peek[me], c) then
        o.id, o.edge = id, C.violet
        -- The cat stays one drawing: only the face of its card is this place in the hand.
        face(c, x, y, w, h, 20 + k, o)
      else
        o.dim = not mine and inside
        hidden(id, x, y, w, h, 20 + k, o)
      end
      if mine and not arming then tap(x, y, tw, th, { slot = k, n = s.turns }) end
    end
  end

  -- ── the middle ──
  local h, last = s.held, nil
  for i = 1, #s.log do
    if s.log[i].kind == "keep" then last = s.log[i] break end
  end
  if h and open then
    local px, py = plate(s, h.from)
    if h.from == top and inside then px, py = place(math.min(h.slot, #s.hands[top] + 1), #s.hands[top] + 1, TOP) end
    if h.by == me and not h.open then
      hidden("c" .. known(s, me, h.card), MID, STAGE, 2.35, 3.2, 70, { from = { x = px, y = py }, edge = C.white })
    elseif h.by == me then
      face(h.card, MID, STAGE, 2.35, 3.2, 70, { edge = C.white })
    elseif h.from == me then
      face(h.card, MID, STAGE, 2.35, 3.2, 70, { ms = GO })
    else
      hidden("held" .. s.turns, MID, STAGE, 2.35, 3.2, 70, { from = { x = px, y = py }, edge = SEAT[h.by] })
    end
  elseif last and s.step > 0 and open and last.seat ~= me and s.show == 0 then
    -- It goes into the hand of who picked it, face down for all.
    local px, py = plate(s, last.seat)
    -- (A swap may have brought it back to me: then it is drawn in my hand.)
    hidden(last.from == me and not has(s.hands[me], last.card) and "c" .. last.card or "held" .. s.turns, px, py, 0.03, 0.04, 70)
  end
  -- The pairs: the newest one big in the middle for a moment, then on the pile.
  local many = s.deal > 0 and 6 or 3
  for i = math.max(1, #s.pile - many + 1), #s.pile do
    local p, big = s.pile[i], i == #s.pile and s.show > 0 and not h and s.deal == 0 and open
    local px, py = plate(s, p[3])
    if p[3] == me then px, py = MID, 11.5 elseif p[3] == top then px, py = MID, 3 end
    for j = 1, 2 do
      local side = j == 1 and -1 or 1
      local x, y, w = 10.9 + side * 0.42 + (p[1] // 2 % 3 - 1) * 0.14, STAGE + (p[1] // 2 % 5 - 2) * 0.09, 1.45
      if big then x, y, w = MID + side * 1.25, STAGE, 2.2 end
      face(p[j], x, y, w, w * 1.36, (big and 75 or 4 + i * 0.2) + j * 0.05, { tilt = side * (big and 0.015 or 0.03), from = { x = px, y = py }, leave = "fade" })
    end
  end
  -- What to do now, as a big sign, and the seconds left.
  if not quiet and not h and s.show == 0 and s.step == 0 then
    local up, act = mine or not asked, mine or asked
    add({ id = "sign", x = MID, y = STAGE, size = act and 2.5 or 1.9, z = 60, shape = "circle", color = mine and C.mint or asked and C.coral or C.cell, edge = C.ink, border = act and 0.045 or 0,
          icon = mine and "touch_app_rounded" or asked and "back_hand_rounded" or "hourglass_top_rounded", ink = act and C.ink or C.white, pulse = act, leave = "none" })
    if act then
      for i = -1, 1, 2 do
        add({ id = "way" .. i, x = MID + i * 2.4, y = STAGE, size = 1.7, z = 60, shape = "none", icon = up and "keyboard_double_arrow_up_rounded" or "keyboard_double_arrow_down_rounded",
              ink = mine and C.mint or C.coral, pulse = true, leave = "none" })
      end
    end
    local secs = math.ceil(s.left * TICK / 1000)
    add({ id = "clock", x = 1.5, y = STAGE, size = 1.8, z = 60, shape = "circle", color = secs <= 4 and C.gold or C.cell, text = tostring(secs), ink = secs <= 4 and C.ink or C.white,
          bump = secs <= 4 and secs or 0, leave = "none" })
  end

  -- ── my hand ──
  if inside and open then
    local hand = s.hands[me]
    local aim = arming == "magnet" or arming == "pair" and #hand > 1
    label("minelabel", MID, STRIP + 0.42, 11.6, aim and "Tap a card" or asked and "Tap a card to push it up" or "Your cards")
    for k, c in ipairs(hand) do
      local x, y, w, hh, tw, th = place(k, #hand, MINE)
      local seen = c ~= CAT or s.mask ~= nil and s.mask.to == me
      local can = arming == "magnet" or aim and seen
      if s.up[me] == c then y = y - 0.5 end
      face(c, x, y, w, hh, 40 + k, { edge = can and C.coral or s.up[me] == c and C.gold or s.fresh[me] == c and C.white or nil, ms = GO })
      if s.rig[me] == c then
        add({ id = "rig", x = x + w * 0.36, y = y - hh * 0.4, size = 0.95, z = 60 + k, shape = "circle", color = C.violet, edge = C.ink, border = 0.08, icon = "back_hand_rounded", ink = C.ink, pulse = true })
      end
      if c == CAT and s.mask and s.mask.by == me and not s.mask.to then
        add({ id = "masked", x = x - w * 0.36, y = y - hh * 0.4, size = 0.95, z = 60 + k, shape = "circle", color = C.violet, edge = C.ink, border = 0.08, icon = "theater_comedy_rounded", ink = C.ink, pulse = true })
      end
      if arming and can or not arming and not quiet then tap(x, y, tw, th, { up = known(s, me, c) }) end
    end
    if asked or aim then
      add({ id = "frame", x = MID, y = (STRIP + ROWS + 0.5) / 2, w = 12, h = ROWS + 0.3 - STRIP, z = 2, radius = 0.06, color = C.none, edge = C.coral, border = 0.016, enter = "fade", leave = "fade" })
    end
  elseif open and s.place[me] > 0 then
    add({ id = "cup", x = MID, y = 10.3, size = 2.6, z = 40, shape = "none", icon = "emoji_events_rounded", ink = C.gold })
    label("safe", MID, 12.1, 11.6, "You are safe: " .. NTH[s.place[me]] .. "!", C.white, 22)
  end

  -- ── the end of a round: everybody sees who has the cat ──
  if not open and s.loser > 0 then
    local px, py = plate(s, s.loser)
    if s.loser == me then px, py = MID, 11.5 end
    face(CAT, MID, 5.4, 4.6, 6.4, 80, { edge = C.coral, from = { x = px, y = py }, ms = 420 })
    label("who", MID, 10.4, 11.6, s.loser == me and "The grumpy cat is yours" or name(s.loser) .. " is stuck with the cat", C.white, 21)
    if two and not result and s.cats[s.loser] < LOSSES then label("again", MID, 11.6, 11.6, "Next round!", C.white, 18) end
  end

  -- ── the players ──
  local seats = {}
  for i = 1, #s.players do
    local n = #s.hands[i]
    local aim = (arming == "meow" or arming == "swap" and inside) and i ~= me and is_in(s, i)
    local safe = s.place[i] > 0 and not s.out[i]
    local child
    if s.out[i] then child = words("left", 16, C.white)
    elseif safe then child = words(NTH[s.place[i]], 19, quiet and i == me and C.ink or C.white) end
    seats[i] = { seat = i, name = name(i), value = is_in(s, i) and tostring(n) or "", out = s.out[i], aim = aim or nil, child = child, under = child and true or nil,
                 hearts = two and LOSSES - s.cats[i] or nil, of = two and LOSSES or nil, onTap = aim and { actionType = "move", data = { seat = i } } or nil }
  end

  -- ── what there is to do ──
  local title, hint, icon, lit = "", "", "hourglass_top_rounded", false
  if result then
    local best = result.winner and seat_of(s, result.winner)
    title, hint, icon, lit = best == me and "YOU WIN!" or best and short(name(best)) .. " WINS!" or "A DRAW!", result.forfeit and "Everybody else left" or "The cat is always last", "flag_rounded", best == me
  elseif s.done > STUCK then
    title, icon = "WHO HAS THE CAT?", "pets_rounded"
  elseif s.done > 0 then
    title, hint, icon = s.loser == me and "STUCK WITH THE CAT!" or "MEOW!", two and "The cat " .. LOSSES .. " times and you lose" or "Everybody else is safe", "pets_rounded"
  elseif s.deal > 0 then
    title, hint = "PAIRS GO AWAY", "The cat has no pair: do not keep it"
  elseif arming == "magnet" then
    title, hint, icon, lit = "PICK A CARD", "The next one gets it, whatever they tap", "touch_app_rounded", true
  elseif arming == "pair" then
    title, hint, icon, lit = "PICK A CARD", #s.hands[me] > 1 and "Its partner comes, and both go away" or "Not with your last card", "touch_app_rounded", true
  elseif arming then
    title, hint, icon, lit = "PICK A PLAYER", arming == "meow" and "The cat jumps into their hand" or "You swap all your cards", "touch_app_rounded", true
  elseif mine then
    title, hint, icon, lit = "YOUR TURN: PICK A CARD", "Any card at the top", "touch_app_rounded", true
  elseif asked then
    title, hint, icon, lit = short(name(s.turn)) .. " PICKS FROM YOU", "Push up a card to tempt them", "back_hand_rounded", true
  elseif s.place[me] > 0 then
    title, hint, icon = "YOU ARE SAFE!", "Use MEOW to throw somebody the cat", "emoji_events_rounded"
  elseif h and h.by == me and h.open and known(s, me, h.card) == CAT then
    title, hint, icon = "THE GRUMPY CAT!", "Get somebody to take it", "pets_rounded"
  elseif s.turn == me then
    title, hint = "WHAT IS IT?", "A pair goes away by itself"
  else
    title, hint = short(name(s.turn)) .. " PICKS A CARD", s.from == me and "One of yours!" or "From " .. name(s.from)
  end

  return { type = "column", children = {
    { type = "seats", items = seats, turn = not quiet and s.turn or nil, me = me },
    { type = "sprites", cols = COLS, rows = ROWS, label = "Old Maid table",
      bands = { { y = (STRIP + ROWS + 0.5) / 2, h = ROWS + 0.5 - STRIP, color = C.page } },
      each = { shape = "box", radius = 0.1, ms = GO }, items = items, taps = taps, effects = effects(s, me, name) },
    { type = "banner", text = title, hint = hint, icon = icon, mine = lit },
  } }
end

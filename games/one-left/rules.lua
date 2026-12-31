-- One Left: match the colour or the number of the top card, or draw one.
-- The first empty hand wins; the others are placed by cards left. 2 to 6 players.
--
--  1. Anybody taps the deck to deal. After that players take turns.
--  2. A drawn card that fits may be played at once, or kept.
--  3. Down to one card? Tap ONE LEFT. Until the next player acts, anybody
--     else can catch you: two more cards.
--  4. A wild is played first, then its owner picks the colour.
--  5. A clock looks once a second, so nobody can hold up the table: after 20
--     seconds the game draws a card (or picks the colour) for whoever sleeps,
--     the next time after 10, then after 5. It also deals when nobody does.
--  6. LAST CALL: after a fixed number of turns (see `call_at`) every card fits, and
--     nobody may draw instead of playing. So every turn a hand gets smaller,
--     until one is empty. Only +2, +4, a catch and cheats still hand out cards.
--     Many cheats hand out cards faster than turns take them away, so the clock
--     counts too: LAST CALL after LATE ms, and at END ms the fewest cards win.
--  7. Cheats work in any turn, not only your own, one a turn. The last card of a hand
--     cannot be slipped or sneaked away: it has to be played.
--  8. A mirror sends the next bad thing back to who did it: a +2 or +4 card,
--     a catch, a slip, a spy, the rain. Only the super goes through it.

manifest = {
  tick = 1000,
  cheats = {
    paint  = { cost = 15, cooldown = 8, target = "color",
               icon = "format_paint_rounded", description = "Change the colour in play, even on their turn" },
    mirror = { secret = true, cost = 15, cooldown = 10, target = "none",
               icon = "shield_rounded", description = "The next bad thing done to you hits them instead" },
    slip   = { cost = 20, cooldown = 9, target = "player",
               icon = "redeem_rounded", description = "Slip your worst card into somebody's hand" },
    spy    = { cost = 25, cooldown = 10, target = "player",
               icon = "visibility_rounded", description = "See a hand and swap your worst card for one of theirs" },
    sneak  = { cost = 30, cooldown = 12, target = "card",
               icon = "back_hand_rounded", description = "Throw away any card, even when it is not your turn" },
    rain   = { cost = 35, cooldown = 12, target = "none",
               icon = "umbrella_rounded", description = "Everybody else draws a card" },
    swap   = { super = true, target = "player",
               icon = "swap_horiz_rounded", description = "Swap your whole hand with one player" },
  },
}

-- ═══ cards ══════════════════════════════════════════════════════════════════

-- Cards are the numbers 1 to 104, so the app sees the same card travel.
-- Four colours of 24: 1 to 9, skip, turn around and draw two, two of each.
-- Then four wilds and four wild draw fours.
local CARDS = 104
local SLEEPY = { 20000, 10000, 5000 }  -- ms for a turn: the first time somebody sleeps, the second, after that
local DEALS = 6000                     -- ms until the cards are dealt by themselves
local LATE, END = 180000, 300000       -- ms after the deal: LAST CALL at the latest, and the end
local CALL = { 30, 34, 36, 38, 40, 42 }  -- turns before LAST CALL, by number of players
local SKIP, TURN, TWO, WILD, FOUR = 10, 11, 12, 13, 14

local function color_of(c) return c > 96 and 0 or (c - 1) // 24 + 1 end
local function kind_of(c)
  if c > 100 then return FOUR elseif c > 96 then return WILD end
  return (c - 1) % 24 // 2 + 1
end

-- Fewer cards with many players, so a match is not longer than its fun.
local function hand_size(s) return #s.players >= 5 and 5 or #s.players == 4 and 6 or 7 end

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

local function add_card(hand, card)
  local at = #hand + 1
  while at > 1 and hand[at - 1] > card do at = at - 1 end
  table.insert(hand, at, card)
end

local function fits(s, c)
  local k = kind_of(c)
  return s.call or k >= WILD or color_of(c) == s.color or k == s.kind
end

-- ═══ seats and events ═══════════════════════════════════════════════════════

local function seat_of(s, uid)
  for i = 1, #s.players do
    if s.players[i] == uid then return i end
  end
  return nil
end

local function is_in(s, seat) return s.players[seat] ~= nil and not s.out[seat] end

local function count_in(s)
  local n = 0
  for i = 1, #s.players do
    if not s.out[i] then n = n + 1 end
  end
  return n
end

local function next_seat(s, seat)
  local n = #s.players
  for _ = 1, n do
    seat = (seat - 1 + s.dir) % n + 1
    if not s.out[seat] then return seat end
  end
  return seat
end

-- The last three things that happened, newest first, for the screen.
local function event(s, kind, seat, t)
  t = t or {}
  s.n = s.n + 1
  t.id, t.kind, t.seat = s.n, kind, seat
  -- A mirror is a secret: it may not push out what the others still see.
  -- So the last three of those count, and the last three secret ones of each player.
  local function whose(e) return e.kind == "mirror" and e.seat or 0 end
  local log, count = { t }, { [whose(t)] = 1 }
  for _, e in ipairs(s.log) do
    local k = whose(e)
    count[k] = (count[k] or 0) + 1
    if count[0] == 4 then break end
    if count[k] <= 3 then log[#log + 1] = e end
  end
  s.log = log
  return t
end

-- Gives up to `n` cards from the deck. An empty deck is made again from the
-- pile without its top card. Returns the cards.
local function deal(s, seat, n)
  local got = {}
  for i = 1, n do
    if #s.deck == 0 and #s.pile > 1 then
      local top, look = table.remove(s.pile), table.remove(s.look)
      s.deck, s.pile, s.look = shuffle(s.pile), { top }, { look }
    end
    if #s.deck == 0 then break end
    local c = table.remove(s.deck)
    got[i] = c
    add_card(s.hands[seat], c)
  end
  return got
end

local function put(s, card)
  s.pile[#s.pile + 1] = card
  s.look[#s.look + 1] = color_of(card)
  s.kind = kind_of(card)
  if color_of(card) > 0 then s.color = color_of(card) end
end

local function sizes(s)
  local t = {}
  for i = 1, #s.players do t[i] = #s.hands[i] end
  return t
end

-- After every change: who came down to one card has to say so, and a drawn
-- card that went away no longer counts. Who is picking a colour is safe until
-- it is picked: only then both sides get their button.
local function settle(s, before)
  for i = 1, #s.players do
    local n = #s.hands[i]
    if n ~= 1 or (s.pick and i == s.turn) then s.risk[i] = false elseif before[i] ~= 1 and not s.out[i] then s.risk[i] = true end
  end
  if s.drawn and not has(s.hands[s.turn], s.drawn) then s.drawn = nil end
  return s
end

-- LAST CALL starts after this many turns.
local function call_at(s) return CALL[#s.players] end

local function pass_to(s, seat, e)
  s.turn, s.turns = seat, s.turns + 1
  s.drawn, s.pick = nil, nil
  if e then e.next = seat end
  if not s.call and (s.late or s.turns >= call_at(s)) then
    s.call = true
    if e then e.call = true end
  end
end

-- True once if this seat holds a mirror: it breaks.
local function bounces(s, seat)
  if not s.mirror[seat] then return false end
  s.mirror[seat] = false
  return true
end

-- The card its owner would miss least: one that cannot be played now, of the
-- colour they have fewest of. Never a wild if there is anything else.
local function worst(s, seat)
  local hand, many = s.hands[seat], { 0, 0, 0, 0 }
  for i = 1, #hand do
    local c = color_of(hand[i])
    if c > 0 then many[c] = many[c] + 1 end
  end
  local best, score = hand[1], -100
  for i = 1, #hand do
    local c = hand[i]
    local v = color_of(c) == 0 and -50 or (fits(s, c) and 0 or 20) - many[color_of(c)]
    if v > score then best, score = c, v end
  end
  return best
end

-- ═══ rules ══════════════════════════════════════════════════════════════════

function init(players)
  local s = { players = players, out = {}, hands = {}, risk = {}, mirror = {}, spy = {}, idle = {}, deck = {}, pile = {}, look = {},
              turn = 1, dir = 1, color = 1, kind = 0, turns = 0, n = 0, log = {}, dealt = false }
  for i = 1, #players do
    s.out[i], s.hands[i], s.risk[i], s.mirror[i], s.spy[i], s.idle[i] = false, {}, false, false, false, 0
  end
  for c = 1, CARDS do s.deck[c] = c end
  shuffle(s.deck)
  s.turn = math.random(#players)
  return s
end

local function start(s, seat)
  s.dealt = true
  local order = {}
  for _ = 1, hand_size(s) do
    for i = 1, #s.players do
      if not s.out[i] then order[#order + 1] = deal(s, i, 1)[1] end
    end
  end
  -- The first card on the table is a plain number.
  local at = #s.deck
  while kind_of(s.deck[at]) > 9 do at = at - 1 end
  put(s, table.remove(s.deck, at))
  event(s, "deal", seat, { cards = order, first = s.pile[1], next = s.turn })
  return s
end

-- What the card that was just played does to the next player.
local function power(s, seat, e)
  local k, to = s.kind, next_seat(s, seat)
  if k == TURN then
    s.dir = -s.dir
    e.act = "turn"
    -- With two players the turn comes straight back.
    to = count_in(s) == 2 and seat or next_seat(s, seat)
  elseif k == SKIP then
    e.act, e.to = "skip", to
    to = next_seat(s, to)
  elseif k == TWO or k == FOUR then
    e.act, e.to = "draw", to
    if bounces(s, to) then
      e.back, e.cards = true, deal(s, seat, k == TWO and 2 or 4)
    else
      e.cards = deal(s, to, k == TWO and 2 or 4)
      to = next_seat(s, to)
    end
  end
  pass_to(s, to, e)
end

local function play(s, seat, card)
  local hand = s.hands[seat]
  table.remove(hand, has(hand, card))
  put(s, card)
  s.drawn = nil
  local e = event(s, "play", seat, { card = card })
  if #hand == 0 then e.last = true return end          -- won: nothing else happens
  -- In the last call no colour counts, so nobody has to pick one.
  if color_of(card) == 0 and not s.call then s.pick = true else power(s, seat, e) end
end

local function pick(s, seat, color)
  s.color, s.look[#s.look] = color, color
  power(s, seat, event(s, "color", seat, { color = color }))
end

-- Somebody who sleeps: the game goes on for them.
local function wake(s, seat)
  if s.pick then
    local many, best = { 0, 0, 0, 0 }, 1
    for _, c in ipairs(s.hands[seat]) do
      if color_of(c) > 0 then many[color_of(c)] = many[color_of(c)] + 1 end
    end
    for c = 2, 4 do if many[c] > many[best] then best = c end end
    return pick(s, seat, best)
  end
  local e = event(s, "sleep", seat, { cards = s.drawn and {} or deal(s, seat, 1) })
  pass_to(s, next_seat(s, seat), e)
end

local function turn_move(s, seat, a)
  if seat ~= s.turn then return nil, "Not your turn" end
  if s.pick then
    if not whole(a.color, 1, 4) then return nil, "Pick a colour first" end
    pick(s, seat, a.color)
  elseif a.draw == true then
    if s.drawn then return nil, "You drew a card already" end
    if s.call then return nil, "Last call: every card fits, play one" end
    local got = deal(s, seat, 1)
    local e = event(s, "draw", seat, { cards = got })
    if got[1] and fits(s, got[1]) then
      s.drawn = got[1]
    else
      pass_to(s, next_seat(s, seat), e)
    end
  elseif a.keep == true then
    if not s.drawn then return nil, "Play a card or draw one" end
    pass_to(s, next_seat(s, seat), event(s, "keep", seat))
  else
    if not whole(a.card, 1, CARDS) or not has(s.hands[seat], a.card) then return nil, "You do not have that card" end
    if s.drawn and a.card ~= s.drawn then return nil, "Play the card you drew, or keep it" end
    if not fits(s, a.card) then return nil, "Same colour or same number" end
    play(s, seat, a.card)
  end
  return s
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil or s.out[seat] then return nil, "You are not in this match" end
  if not s.dealt then
    if a.deal ~= true then return nil, "Tap the deck to deal" end
    s.since = ctx.ts
    return start(s, seat)
  end
  if a.deal == true then return nil, "The cards are dealt" end
  local before = sizes(s)
  if s.pick then before[s.turn] = 0 end

  if a.one == true then
    if not s.risk[seat] then return nil, "Not now" end
    s.risk[seat] = false
    event(s, "one", seat)
  elseif a.catch ~= nil then
    if not whole(a.catch, 1, #s.players) or a.catch == seat or not s.risk[a.catch] then return nil, "Too late" end
    local to, back = a.catch, bounces(s, a.catch)
    s.risk[to] = false
    event(s, "catch", seat, { to = to, back = back, cards = deal(s, back and seat or to, 2) })
  elseif a.take ~= nil then
    local spy = s.spy[seat]
    if not spy then return nil, "Too late" end
    local from = s.hands[spy.to]
    if not whole(a.take, 1, CARDS) or not has(from, a.take) then return nil, "That card is gone" end
    local mine = worst(s, seat)
    table.remove(from, has(from, a.take))
    table.remove(s.hands[seat], has(s.hands[seat], mine))
    add_card(from, mine)
    add_card(s.hands[seat], a.take)
    event(s, "take", seat, { to = spy.to, cards = { a.take, mine } })
    s.spy[seat] = false
  elseif a.close == true then
    if not s.spy[seat] then return nil, "Not now" end
    s.spy[seat] = false
    event(s, "close", seat)
  else
    local risk = s.risk
    s.risk = {}
    for i = 1, #s.players do s.risk[i] = false end      -- the next player acts: too late to catch
    local ok, why = turn_move(s, seat, a)
    if not ok then s.risk = risk return nil, why end
    for i = 1, #s.players do
      if s.spy[i] and s.turns >= s.spy[i].ends then s.spy[i] = false end
    end
    s.since, s.left = ctx.ts, nil
  end
  s.idle[seat] = 0
  return settle(s, before)
end

function tick(s, ctx)
  if s.since == nil then
    s.since = ctx.ts
    return s
  end
  if not s.dealt then
    if ctx.ts - s.since < DEALS then return nil end
    s.since = ctx.ts
    return start(s, s.turn)
  end
  if not s.began then
    s.began = ctx.ts
    return s
  end
  local rest = math.ceil((s.began + END - ctx.ts) / 1000)
  if rest <= 0 then
    s.over = true
    event(s, "time", s.turn)
    return s
  end
  s.late = ctx.ts - s.began >= LATE
  -- The last minute is shown to everybody.
  local shown = rest < 60 and rest or nil
  local same = shown == s.rest
  s.rest = shown
  local seat = s.turn
  local left = math.ceil((s.since + SLEEPY[math.min(s.idle[seat] + 1, #SLEEPY)] - ctx.ts) / 1000)
  if left > 0 then
    -- The last seconds are counted down for everybody.
    left = left <= 8 and left or nil
    if left == s.left and same then return nil end
    s.left = left
    return s
  end
  local before = sizes(s)
  if s.pick then before[seat] = 0 end
  for i = 1, #s.players do s.risk[i] = false end
  s.idle[seat], s.since, s.left = s.idle[seat] + 1, ctx.ts, nil
  wake(s, seat)
  return settle(s, before)
end

function leave(s, uid, ctx)
  local seat = seat_of(s, uid)
  if seat == nil or s.out[seat] then return s end
  s.out[seat] = true
  for i = 1, #s.hands[seat] do table.insert(s.deck, 1, s.hands[seat][i]) end
  s.hands[seat], s.risk[seat], s.mirror[seat], s.spy[seat] = {}, false, false, false
  for i = 1, #s.players do
    if s.spy[i] and s.spy[i].to == seat then s.spy[i] = false end
  end
  local e = event(s, "leave", seat)
  if s.turn == seat then
    if s.pick then s.look[#s.look] = s.color end        -- the colour stays as it was
    pass_to(s, next_seat(s, seat), e)
    s.since, s.left = ctx.ts, nil
  end
  return s
end

-- Never needed so far: only so that no match can go on for ever.
local function limit(s) return 200 end

-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.turns end

function outcome(s)
  if not s.dealt then return nil end
  local done = s.over or s.turns >= limit(s)
  for i = 1, #s.players do
    if not s.out[i] and #s.hands[i] == 0 then done = true end
  end
  if not done then return nil end
  local ranking = {}
  for n = 0, CARDS do
    local tied = {}
    for i = 1, #s.players do
      if not s.out[i] and #s.hands[i] == n then tied[#tied + 1] = s.players[i] end
    end
    if #tied > 0 then ranking[#ranking + 1] = tied end
  end
  if #ranking[1] > 1 then return { draw = true, ranking = ranking } end
  return { winner = ranking[1][1], ranking = ranking }
end

-- ═══ cheats ═════════════════════════════════════════════════════════════════

-- The cheater's seat and, for an aimed cheat, the seat it is for.
local function aimed(s, a, ctx)
  if not s.dealt then return nil, "Deal the cards first" end
  local seat = seat_of(s, ctx.uid)
  if a.seat == seat then return nil, "Pick somebody else" end
  if not whole(a.seat, 1, #s.players) or not is_in(s, a.seat) then return nil, "Pick a player" end
  return seat, a.seat
end

-- Who suffers from a new top card: whose turn it is, or who comes next.
local function bothered(s, seat)
  return { hit = { s.players[s.turn ~= seat and s.turn or next_seat(s, seat)] } }
end

function cheat_paint(s, a, ctx)
  if not s.dealt then return nil, "Deal the cards first" end
  if s.pick then return nil, "A colour is being picked" end
  if s.call then return nil, "Last call: every colour fits" end
  if not whole(a.color, 1, 4) then return nil, "Pick a colour" end
  if a.color == s.color then return nil, "It is that colour already" end
  local seat = seat_of(s, ctx.uid)
  s.color, s.look[#s.look] = a.color, a.color
  event(s, "paint", seat, { color = a.color })
  return s, bothered(s, seat)
end

function cheat_mirror(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if s.mirror[seat] then return nil, "Your mirror is still up" end
  s.mirror[seat] = true
  event(s, "mirror", seat)
  return s, { hit = {} }
end

function cheat_slip(s, a, ctx)
  local seat, to = aimed(s, a, ctx)
  if seat == nil then return nil, to end
  if #s.hands[seat] < 2 then return nil, "Your last card has to be played" end
  local before, back = sizes(s), bounces(s, to)
  local from, goal = back and to or seat, back and seat or to
  local e = event(s, "slip", seat, { to = to, back = back, cards = {} })
  if #s.hands[from] > 1 then
    local c = worst(s, from)
    table.remove(s.hands[from], has(s.hands[from], c))
    add_card(s.hands[goal], c)
    e.cards[1] = c
  end
  return settle(s, before), { hit = back and {} or { s.players[to] } }
end

function cheat_spy(s, a, ctx)
  local seat, to = aimed(s, a, ctx)
  if seat == nil then return nil, to end
  local back = bounces(s, to)
  local eye, goal = back and to or seat, back and seat or to
  s.spy[eye] = { to = goal, ends = s.turns + 2 * count_in(s) }
  event(s, "spy", seat, { to = to, back = back })
  return s, { hit = back and {} or { s.players[to] } }
end

function cheat_sneak(s, a, ctx)
  if not s.dealt then return nil, "Deal the cards first" end
  if s.pick then return nil, "A colour is being picked" end
  local seat = seat_of(s, ctx.uid)
  local hand = s.hands[seat]
  if not whole(a.card, 1, CARDS) or not has(hand, a.card) then return nil, "Pick one of your cards" end
  if #hand < 2 then return nil, "Your last card has to be played" end
  if color_of(a.card) == 0 then return nil, "Not a wild: it always fits" end
  local before = sizes(s)
  table.remove(hand, has(hand, a.card))
  put(s, a.card)
  event(s, "sneak", seat, { card = a.card })
  return settle(s, before), bothered(s, seat)
end

function cheat_rain(s, a, ctx)
  if not s.dealt then return nil, "Deal the cards first" end
  local seat, before, hit = seat_of(s, ctx.uid), sizes(s), {}
  local e = event(s, "rain", seat, { cards = {}, to = {}, backs = {} })
  for i = 1, #s.players do
    if i ~= seat and not s.out[i] then
      local back = bounces(s, i)
      e.cards[#e.cards + 1] = deal(s, back and seat or i, 1)[1]
      if back then e.backs[#e.backs + 1] = i else e.to[#e.to + 1], hit[#hit + 1] = i, s.players[i] end
    end
  end
  return settle(s, before), { hit = hit }
end

function cheat_swap(s, a, ctx)
  local seat, to = aimed(s, a, ctx)
  if seat == nil then return nil, to end
  local before = sizes(s)
  s.hands[seat], s.hands[to] = s.hands[to], s.hands[seat]
  s.spy[seat], s.spy[to] = false, false
  event(s, "swap", seat, { to = to })
  return settle(s, before), { hit = { s.players[to] } }
end

-- ═══ screen ═════════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { ink = "#121212", cell = "#33102A", dim = "#4A1A3C", back = "#C77BA8", page = "#1C0A17", none = "#00000000",
            mint = "#98D8C8", coral = "#FF6B6B", white = "#FFFFFF", gold = "#FFD93D", sky = "#4FC3F7", ice = "#A7E1FB" }
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E", "#FFA07A", "#B388FF" }
-- The four colours: a card's fill, its name and a sign, so nobody needs to tell red from green.
local FACE = { "#FF6B6B", "#4FC3F7", "#FFD93D", "#A6E22E" }
local SIGN = { "local_fire_department_rounded", "water_drop_rounded", "wb_sunny_rounded", "eco_rounded" }
local NAME = { "RED", "BLUE", "YELLOW", "GREEN" }
local ACT = { [SKIP] = "block_rounded", [TURN] = "sync_rounded", [WILD] = "palette_rounded" }

-- The table, and below it my hand on a dark strip. The players and the banner are
-- parts of the app around it. One cell is about 30 pixels on a phone.
local COLS, ROWS, MID = 12, 13, 6.5
local DECK, PILE, SIDE = { x = 2.3, y = 3.5 }, { x = 6.45, y = 3.5 }, { x = 10.6, y = 2.7 }
local TABLE = { y = 4.15, h = 7.3 }
local LOW = 7.05                        -- the buttons, under the pile
local HAND_TOP, HAND_BOTTOM = 8.35, 13.45
local GO = 380                          -- ms a card travels

-- ── the same in all card and dice games ──

local function text(data, size, color, opts)
  opts = opts or {}
  return { type = "text", data = data, textAlign = "center", maxLines = 1, overflow = "ellipsis", style = "bodyMedium",
           copyWithStyle = { fontSize = size, fontWeight = opts.weight or "w700", color = color,
                             fontFamily = opts.family, letterSpacing = opts.spacing, height = opts.high } }
end

-- Small cards face down, for a player's plate: a big hand looks big. `sign`: an
-- icon on top of them, something that was done to this player.
local function fan(n, players, sign)
  local w, h = players == 2 and 150 or players == 3 and 84 or players == 4 and 72 or players == 5 and 56 or 46, 27
  local cw, shown = 18, math.min(n, 14)
  local step = math.min(10, (w - cw) / math.max(shown - 1, 1))
  local cards, left = {}, players <= 3 and 0 or (w - cw - step * (shown - 1)) / 2
  for i = 1, shown do
    local off = (i - (shown + 1) / 2) / math.max(shown / 2, 3)
    cards[i] = { type = "positioned", left = left + (i - 1) * step, top = 3 * off * off, child =
      { type = "container", width = cw, height = 24, animate = false,
        decoration = { color = C.back, borderRadius = 3, border = { color = C.ink, width = 1.5 } } } }
  end
  if sign then
    cards[#cards + 1] = { type = "positioned", left = players <= 3 and 0 or w / 2 - 12, top = 1, child =
      { type = "container", width = 24, height = 24, animate = false, decoration = { color = C.gold, borderRadius = 12, border = { color = C.ink, width = 1.5 } },
        child = { type = "icon", icon = sign, size = 16, color = C.ink } } }
  end
  return { type = "sizedBox", width = w, height = h, child = { type = "stack", children = cards } }
end

-- Where the cards of the others come from and go to: up, into their plates.
local function seat_at(s, me, seat)
  if seat == me then return MID, 10.9 end
  local n = #s.players - 1
  local k = (seat - me - 1) % #s.players + 1
  return MID + (k - (n + 1) / 2) * COLS / n, -0.9
end

-- Card k of n of my hand: big while there are few. Returns x, y, w, h, tap w, tap h.
local function hand_at(k, n)
  local rows = n <= 6 and 1 or n <= 14 and 2 or 3
  local per = (n + rows - 1) // rows
  local row = (k - 1) // per
  local here = row < rows - 1 and per or n - per * (rows - 1)
  local high = (HAND_BOTTOM - HAND_TOP) / rows
  local step = math.min(COLS / per, 2.9)
  local h = math.min(high - 0.2, step * 1.42, 3.7)
  return MID + ((k - 1) % per - (here - 1) / 2) * step, HAND_TOP + (row + 0.5) * high + 0.1,
         math.min(step * 0.92, h * 0.74), h, step, high
end

local function adder(f, list)
  local n = 0
  return function(e)
    n = n + 1
    e.id = "e" .. f.id .. "." .. n
    list[#list + 1] = e
  end
end

-- Effects of one event. `d` is when its cards have landed.
local function effects_of(s, me, f, list)
  local add = adder(f, list)
  local function at(seat) return { anchor = "seat" .. seat } end
  local k = f.kind
  local landed = f.cards and (k == "catch" and 200 or 400) + 130 * (#f.cards - 1) + GO or 420
  local function say(words, seat, color, delay, size)
    add({ fx = "text", text = words, at = at(seat), color = color, size = size or 1.3, delay = delay })
  end
  local function bounced(from, to, delay)
    add({ fx = "shockwave", at = at(from), color = C.ice, size = 3, delay = delay, sound = "freeze" })
    add({ fx = "beam", at = at(from), to = at(to), color = C.ice, delay = delay + 60, sound = "zap" })
    say("BOUNCED!", from, C.ice, delay, 1.4)
  end

  if k == "deal" then
    local rounds = hand_size(s)
    for r = 0, rounds - 1 do add({ sound = "whoosh", delay = r * #f.cards // rounds * 45 }) end
    add({ fx = "shockwave", land = "c" .. f.first, color = C.white, size = 3, sound = "place" })
  elseif k == "play" or k == "sneak" then
    local color = FACE[color_of(f.card)] or "#FFFFFF"
    if k == "sneak" then
      add({ fx = "smoke", at = at(f.seat), size = 2.4, sound = "steal" })
      add({ fx = "smoke", land = "c" .. f.card, size = 3 })
    end
    add({ fx = f.last and "explode" or "shockwave", land = "c" .. f.card, color = color, size = f.last and 3 or 3.2,
          sound = not f.last and "place" or nil, buzz = "light" })
    if f.last then add({ fx = "win", sound = false, delay = 500 }) end
    if kind_of(f.card) >= SKIP then add({ fx = "sparks", land = "c" .. f.card, color = color, size = 2, count = 22 }) end
  elseif k == "color" then
    add({ fx = "burst", at = PILE, color = FACE[f.color], size = 3.4, sound = "pop" })
    add({ fx = "shockwave", at = PILE, color = FACE[f.color], size = 5 })
  elseif k == "paint" then
    add({ fx = "beam", at = at(f.seat), to = PILE, color = FACE[f.color], sound = "whoosh" })
    add({ fx = "burst", at = PILE, color = FACE[f.color], size = 4.5, delay = 160, sound = "hit" })
    add({ fx = "sparks", at = PILE, color = FACE[f.color], size = 3, count = 40, delay = 160 })
    add({ fx = "shake", power = 0.4, delay = 160 })
  elseif k == "draw" or k == "sleep" then
    add({ sound = "whoosh" })
    if k == "sleep" then say("TOO SLOW!", f.seat, C.gold, 0) end
  elseif k == "one" then
    say("ONE LEFT!", f.seat, C.mint, 0, 1.8)
    add({ fx = "shockwave", at = at(f.seat), color = C.mint, size = 4, sound = "go", buzz = "medium" })
  elseif k == "catch" then
    add({ fx = "lightning", at = at(f.seat), to = at(f.to), color = SEAT[f.seat], sound = "zap" })
    if f.back then bounced(f.to, f.seat, 200) else say("CAUGHT! +2", f.to, C.coral, 160, 1.7) end
    add({ fx = "hit", at = at(f.back and f.seat or f.to), delay = landed, color = C.coral, size = 1.6 })
  elseif k == "take" then
    add({ fx = "beam", at = at(f.to), to = at(f.seat), color = SEAT[f.seat], sound = "steal" })
  elseif k == "mirror" then
    if f.seat == me then add({ fx = "shockwave", at = at(f.seat), color = C.ice, size = 4, sound = "freeze" }) end
  elseif k == "time" then
    add({ fx = "text", text = "TIME!", at = { x = 6.5, y = TABLE.y }, color = C.gold, size = 2.6, ms = 1600, sound = "go", buzz = "heavy" })
    add({ fx = "shockwave", at = { x = 6.5, y = TABLE.y }, color = C.gold, size = 11 })
  elseif k == "leave" then
    add({ fx = "smoke", at = at(f.seat), size = 3 })
  elseif k == "spy" then
    if f.back then bounced(f.to, f.seat, 0)
    else add({ fx = "beam", at = at(f.seat), to = at(f.to), color = C.sky, sound = "zap" }) end
  elseif k == "slip" then
    if f.back then bounced(f.to, f.seat, 0) end
    local to = f.back and f.seat or f.to
    if f.cards[1] then
      say("+1", to, C.coral, 480, 1.7)
      add({ fx = "burst", at = at(to), color = C.coral, size = 1.8, delay = 480, sound = "steal", buzz = "medium" })
    end
  elseif k == "rain" then
    for i, seat in ipairs(f.to) do
      say("+1", seat, C.coral, 380 + 90 * i, 1.6)
      add({ fx = "hit", at = at(seat), color = C.sky, size = 1.2, power = 0.5, delay = 380 + 90 * i })
    end
    for _, seat in ipairs(f.backs) do bounced(seat, f.seat, 200) end
    add({ sound = "whoosh" })
  elseif k == "swap" then
    add({ fx = "lightning", at = at(f.seat), to = at(f.to), color = SEAT[f.seat], ms = 500, sound = "steal" })
    add({ fx = "lightning", at = at(f.to), to = at(f.seat), color = SEAT[f.to], ms = 500, delay = 120 })
    say("SWAP!", f.to, SEAT[f.seat], 580, 2)
    add({ fx = "explode", at = at(f.to), size = 1.6, delay = 580 })
    add({ fx = "explode", at = at(f.seat), size = 1.6, delay = 640 })
  end

  if f.act == "skip" then
    say("SKIPPED!", f.to, C.coral, 400, 1.5)
    add({ fx = "slash", at = at(f.to), color = C.coral, size = 2.4, delay = 400 })
  elseif f.act == "turn" then
    add({ fx = "text", text = "TURN AROUND!", at = { x = 6.5, y = 1.1 }, color = C.white, size = 1.4, delay = 380 })
    add({ sound = "whoosh", delay = 380 })
  elseif f.act == "draw" then
    local n = #f.cards
    if f.back then bounced(f.to, f.seat, 380) end
    local to = f.back and f.seat or f.to
    say("+" .. n, to, C.coral, landed, 2)
    add({ fx = n > 2 and "explode" or "hit", at = at(to), color = C.coral, size = n > 2 and 1.5 or 1.8, delay = landed })
  end
  -- LAST CALL: its words go in the free room under the pile, over no card. That
  -- is also where the button for the last card is: then they wait until it is gone.
  if f.call and not has(s.risk, true) then
    add({ fx = "text", text = "LAST CALL!", at = { x = 6.5, y = LOW }, color = C.gold, size = 1.8, delay = landed + 250, ms = 1700, sound = "go", buzz = "heavy" })
    add({ fx = "shockwave", at = { x = 6.5, y = TABLE.y }, color = C.gold, size = 11, delay = landed + 250 })
    add({ fx = "sparks", at = SIDE, color = C.gold, size = 2.4, count = 30, delay = landed + 400, sound = "coin" })
    add({ fx = "shake", power = 0.5, delay = landed + 250 })
  end
  if f.next == me and s.turn == me and #s.players > 1 then
    local wait = k == "deal" and 2300 or f.cards and landed + 150 or 450
    add({ fx = "shockwave", at = at(me), color = C.mint, size = 5, delay = wait, sound = "pop", buzz = "medium" })
  end
end

-- The newest thing that happened, as this player knows it: a secret cheat of
-- somebody else is no news, or what is on the screen now would end early and tell.
local function newest(s, me)
  for _, e in ipairs(s.log) do
    if e.kind ~= "mirror" or e.seat == me then return e end
  end
  return nil
end

-- The line under the banner while somebody else plays.
local function cheat_line(ctx)
  for _, c in pairs(ctx.cheats or {}) do
    if c.used then return "You cheated this turn" end
  end
  return "Good time for a cheat"
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s, ctx.me) or 1
  local playing = not result and not s.out[me]
  local arming = playing and s.dealt and ctx.arming or nil
  local free = playing and s.dealt and not arming         -- normal taps count
  local mine = free and s.turn == me
  local picking = mine and s.pick
  local spy = free and not picking and s.spy[me] or nil
  local last = newest(s, me) or { kind = "", id = 0 }
  local items, taps, list = {}, {}, {}
  local function name(seat) return seat == me and "You" or ctx.names[s.players[seat]] or "Player " .. seat end
  local function put_item(t) items[#items + 1] = t end
  local function tap(x, y, w, h, data) taps[#taps + 1] = { x = x, y = y, w = w, h = h, onTap = { actionType = "move", data = data } } end

  -- When a card sets off: after the one that was played, one after another.
  local wait, arc = {}, {}
  if last.cards then
    for i, c in ipairs(last.cards) do
      wait[c] = last.kind == "deal" and 45 * (i - 1)
        or (last.kind == "play" or last.kind == "color") and 400 + 130 * (i - 1)
        or last.kind == "catch" and 200 + 130 * (i - 1) or 90 * (i - 1)
      arc[c] = last.kind == "take" and (i == 1 and 1.5 or -1.5) or last.kind == "deal" and 0.4 or 1
    end
  end
  if last.first then wait[last.first] = 45 * #last.cards + 100 end
  if last.card then arc[last.card] = 1.6 end
  if last.kind == "swap" then
    for turn, seat in ipairs({ last.seat, last.to }) do
      for i, c in ipairs(s.hands[seat]) do wait[c], arc[c] = 35 * i, turn == 1 and 2.5 or -2.5 end
    end
  end
  local quiet = last.kind == "play" and 400 or last.cards and #last.cards > 0 and 45 * #last.cards or 0

  -- A card face up: its body in its colour, and its sign (four dots for a wild) on top.
  -- `fresh`: it turns over on the way, so the sign waits until it lies there.
  local function face_up(c, x, y, w, h, z, o)
    local kind, color = kind_of(c), o.look or color_of(c)
    local d = wait[c] or 0
    local turn = o.rotate or 0
    local own = FACE[color] or C.white
    put_item({ id = "c" .. c, x = x, y = y, w = w, h = h, z = z, rotate = turn, delay = d, arc = arc[c], change = o.change,
               color = o.dim and C.dim or own, edge = o.edge or C.ink, border = o.edge and 0.07 or 0.045, leave = "none",
               text = kind <= 9 and tostring(kind) or kind == TWO and "+2" or kind == FOUR and "+4" or nil, icon = ACT[kind],
               ink = o.dim and own or C.ink })
    if o.plain then return end
    local late = d + (o.fresh and GO or 0)
    local co, si = math.cos(turn * 2 * math.pi), math.sin(turn * 2 * math.pi)
    local function mark(n, dx, dy, t)
      t.id, t.x, t.y, t.z = t.id or "m" .. c .. "." .. n, x + dx * w * co - dy * h * si, y + dx * w * si + dy * h * co, z + 0.5
      t.delay, t.arc, t.leave, t.change = late, arc[c], "none", o.change
      put_item(t)
    end
    if color == 0 then
      for i = 1, 4 do mark(i, i % 2 == 1 and -0.28 or 0.28, i < 3 and -0.35 or 0.35, { id = "w" .. c .. "." .. i, shape = "circle", size = w * 0.24, color = FACE[i], edge = C.ink, border = 0.1 }) end
    else
      mark(1, -0.28, -0.34, { shape = "none", icon = SIGN[color], size = w * 0.32, ink = o.dim and own or C.ink })
      mark(2, 0.28, 0.34, { shape = "none", icon = SIGN[color], size = w * 0.32, ink = o.dim and own or C.ink })
    end
  end
  local function face_down(c, x, y, w, h, z, t)
    t = t or {}
    t.id, t.x, t.y, t.w, t.h, t.z = "c" .. c, x, y, w, h, z
    t.color, t.edge, t.border, t.delay, t.arc, t.leave = t.color or C.back, C.ink, 0.045, wait[c], arc[c], "none"
    put_item(t)
  end
  local function button(id, x, y, w, h, words, color, data, wide)
    put_item({ id = id, x = x, y = y, w = w, h = h, z = 90, shape = "box", radius = 0.25, color = color, edge = C.ink, border = 0.05, pulse = true })
    put_item({ id = id .. "t", x = x, y = y, size = wide or w * 0.78, z = 91, shape = "none", text = words, ink = C.ink, pulse = true })
    if data then tap(x, y, w + 0.3, h + 0.4, data) end
  end

  -- The table keeps its colour: only while aiming, or in the last call, it has an
  -- edge. An arrow shows the way round.
  local color = s.dealt and s.color or nil
  if arming or s.call then
    put_item({ id = "table", x = MID, y = TABLE.y, w = 12, h = TABLE.h, z = 0, radius = 0.06, enter = "fade", leave = "fade",
               color = C.none, edge = arming and C.coral or C.gold, border = 0.018 })
  end
  put_item({ id = "way", x = PILE.x, y = PILE.y, size = 7, z = 1, shape = "none", enter = "fade", change = "pop",
             icon = s.dir == 1 and "rotate_right_rounded" or "rotate_left_rounded", ink = C.dim })

  -- The players: the app draws their plates above the board.
  local turn = s.dealt and not result and s.turn or nil
  local seats = {}
  for k = 1, #s.players - 1 do
    local seat = (me + k - 1) % #s.players + 1
    local x, y = seat_at(s, me, seat)
    local aim = (arming == "slip" and #s.hands[me] > 1 or arming == "spy" or arming == "swap") and is_in(s, seat)
    local gone, n = s.out[seat], #s.hands[seat]
    local risk = free and s.risk[seat]
    seats[k] = { seat = seat, name = name(seat), value = gone and "" or tostring(n), out = gone, aim = aim or risk or nil, under = true,
                 child = gone and text("left", 16, C.white) or fan(n, #s.players),
                 onTap = (aim or risk) and { actionType = "move", data = aim and { seat = seat } or { catch = seat } } or nil }
    -- Their cards are in the plate. What goes there gets small on the way, and what
    -- comes from there grows, so it can still be followed.
    if not (spy and spy.to == seat) then
      for i, c in ipairs(s.hands[seat]) do face_down(c, x, y, 0.03, 0.04, 40 + i * 0.01) end
    end
  end
  put_item({ id = "seat" .. me, x = MID, y = HAND_TOP + 0.5, w = 6, h = 1, z = 10, shape = "none", enter = "none", child =
    { type = "anchor", name = "seat" .. me, child = { type = "sizedBox" } } })

  -- What there is to do, and the seconds when somebody sleeps.
  local banner
  do
    local won = result and result.winner and seat_of(s, result.winner)
    local title = result and (won == me and "YOU WIN!" or won and string.upper(name(won)) .. " WINS!" or "A DRAW!") or s.out[me] and "YOU LEFT" or not s.dealt and "TAP THE DECK TO DEAL"
      or arming and (arming == "sneak" and "PICK A CARD TO THROW" or arming == "paint" and "PICK A COLOUR" or "PICK A PLAYER")
      or picking and "PICK A COLOUR" or mine and "YOUR TURN" or string.upper(name(s.turn)) .. (s.pick and " PICKS A COLOUR" or "'S TURN")
    if s.left and turn and not arming then title = title .. "  " .. s.left end
    local left = call_at(s) - s.turns
    local hint = result and (result.forfeit and "The others left" or won and #s.hands[won] == 0 and "An empty hand!" or "Fewest cards left") or not s.dealt and hand_size(s) .. " cards for everybody"
      or arming == "sneak" and "It does not have to fit" or arming == "paint" and "It changes at once" or arming and "Tap the red ones" or picking and "Everybody has to follow it"
      or s.rest and "LAST MINUTE! Every card fits, fewest cards win"
      or s.call and "LAST CALL! Every card fits"
      or left <= math.max(4, #s.players) and "LAST CALL in " .. left .. (left == 1 and " turn" or " turns") .. ": then every card fits"
      or mine and (s.drawn and "Play the card you drew, or keep it" or "Same colour or same sign, or draw")
      or cheat_line(ctx)
    banner = { type = "banner", text = title, hint = hint, mine = won == me or not result and (mine or arming or not s.dealt and playing) and true or false,
               icon = s.mirror[me] and "shield_rounded" or result and "flag_rounded" or (mine or arming or not s.dealt) and "touch_app_rounded" or "hourglass_top_rounded" }
  end

  -- The deck: the next cards really lie there, so they can fly off and turn over.
  -- In the last call nobody draws: it goes dark.
  local deep = s.dealt and 10 or hand_size(s) * #s.players + 1
  put_item({ id = "slot", x = DECK.x, y = DECK.y, w = 3.3, h = 4.7, z = 1, color = C.cell, enter = "none" })
  for i = math.max(1, #s.deck - deep + 1), #s.deck do
    local down = math.min(#s.deck - i, 5)
    face_down(s.deck[i], DECK.x, DECK.y + down * 0.11, 3.3, 4.7, 3 + i * 0.001, { change = "fade", color = s.call and C.dim or nil })
  end
  if s.dealt then
    put_item({ id = "decks", x = DECK.x, y = DECK.y, size = 2.3, z = 3.9, shape = "none", icon = "auto_awesome_rounded", ink = #s.deck > 0 and C.ink or C.none,
               pulse = mine and not s.call and not picking and not s.drawn or nil })
    if mine and not s.call and not picking and not s.drawn and not spy then tap(DECK.x, DECK.y, 3.8, 5.6, { draw = true }) end
  elseif playing then
    button("deal", 8.35, DECK.y, 6.6, 2.6, "DEAL", C.mint, not ctx.arming and { deal = true } or nil, 4.4)
    if not ctx.arming then tap(DECK.x, DECK.y, 3.8, 5.6, { deal = true }) end
  end

  -- The colour in play, big, with its sign and its name.
  -- In the last call no colour counts any more, and it says so.
  if color and not picking and arming ~= "paint" then
    put_item({ id = "now", x = SIDE.x, y = SIDE.y, size = 2.6, z = 2, shape = "circle", color = s.call and C.gold or FACE[color], edge = C.ink, border = 0.045,
               icon = s.call and "done_all_rounded" or SIGN[color], pulse = s.call, ink = C.ink, delay = quiet > 400 and 400 or quiet })
    local word = s.rest and string.format("0:%02d", s.rest) or s.call and "ANY!" or NAME[color]
    put_item({ id = "nowt", x = SIDE.x, y = SIDE.y + 2, size = math.min(0.62 * string.len(word), 2.8), z = 2, shape = "none", text = word,
               ink = C.white, change = s.rest and "fade" or nil, delay = quiet > 400 and 400 or quiet })
  end

  -- The pile, a little untidy.
  for i = math.max(1, #s.pile - 4), #s.pile do
    local c, top = s.pile[i], i == #s.pile
    face_up(c, PILE.x + (c % 3 - 1) * 0.1, PILE.y + (c % 4 - 1.5) * 0.07, 3.6, 5, 5 + (i - #s.pile + 5), {
      look = s.look[i], rotate = (c % 7 - 3) * 0.009, plain = i < #s.pile - 1, fresh = top and last.seat ~= me })
  end

  -- My hand. In my turn the cards that fit stand up, the others go dark.
  local hand = s.hands[me]
  for k, c in ipairs(hand) do
    local x, y, w, h, tw, th = hand_at(k, #hand)
    local can = (mine and not picking and fits(s, c) and (not s.drawn or c == s.drawn))
      or (arming == "sneak" and not s.pick and #hand > 1 and color_of(c) > 0)
    local dim = (mine and not picking or arming == "sneak") and not can
    -- What just came in is easy to find: a white edge until something else happens.
    local new = wait[c] ~= nil and last.kind ~= "deal" and last.kind ~= "swap"
    face_up(c, x, y - (can and h * 0.09 or 0), w, h, 50 + k, {
      dim = dim, edge = new and C.white or nil,
      change = not wait[c] and "fade" or nil,       -- only a card on its way turns over
      fresh = wait[c] ~= nil and not (last.kind == "take" and last.seat == me) })
    if can then tap(x, y, tw, th, { card = c }) end
  end

  -- A hand I spy on lies open on the table: tap a card to take it.
  if spy then
    local open = s.hands[spy.to]
    local n = #open
    local rows = n <= 6 and 1 or n <= 14 and 2 or 3
    local per = (n + rows - 1) // rows
    local high = 5.4 / rows
    local step = math.min(11.2 / per, 2.6)
    put_item({ id = "panel", x = MID, y = TABLE.y, w = 12, h = TABLE.h, z = 60, radius = 0.06, color = C.cell, edge = C.sky, border = 0.018, enter = "grow" })
    put_item({ id = "panelt", x = MID, y = 1.35, size = 5.6, z = 61, shape = "none", text = "TAKE ONE", ink = C.white })
    for i, c in ipairs(open) do
      local row = (i - 1) // per
      local here = row < rows - 1 and per or n - per * (rows - 1)
      local x, y = 6.5 + ((i - 1) % per - (here - 1) / 2) * step, 2.15 + (row + 0.5) * high
      local h = math.min(high - 0.15, step * 1.42)
      face_up(c, x, y, math.min(step * 0.92, h * 0.72), h, 62 + i, { fresh = true })
      tap(x, y, step, high, { take = c })
    end
    put_item({ id = "close", x = 11.45, y = 1.5, size = 1.4, z = 80, shape = "circle", color = C.white, icon = "close_rounded", ink = C.ink })
    tap(11.45, 1.5, 2, 1.9, { close = true })
  end

  -- Four big colours, for a wild or for the paint cheat.
  if picking or arming == "paint" and not s.pick and not s.call then
    for i = 1, 4 do
      if picking or i ~= s.color then
        local x, y = i % 2 == 1 and 2.3 or 10.6, i < 3 and 2.3 or 6
        put_item({ id = "pick" .. i, x = x, y = y, w = 3.5, h = 3.4, z = 85, shape = "box", color = FACE[i], delay = i * 40,
                   icon = SIGN[i], ink = C.ink, edge = C.ink, border = 0.045 })
        tap(x, y, 3.8, 3.6, { color = i })
      else                                           -- the one in play already
        put_item({ id = "pick" .. i, x = i % 2 == 1 and 2.3 or 10.6, y = i < 3 and 2.3 or 6, w = 3.5, h = 3.4, z = 85, shape = "box", color = C.dim, delay = i * 40,
                   icon = SIGN[i], ink = FACE[i], edge = C.ink, border = 0.045 })
      end
    end
  end

  if free and not picking then
    if mine and s.drawn then button("side", 10.55, LOW, 2.8, 1.5, "KEEP", C.mint, { keep = true }) end
    -- The race: I say it, or somebody catches me.
    if s.risk[me] then
      button("one", 4.8, LOW, 8, 1.5, "ONE LEFT!", C.mint, { one = true }, 6)
    else
      for seat = 1, #s.players do
        if s.risk[seat] then
          button("catch", 4.8, LOW, 8, 1.5, "CATCH!", C.coral, { catch = seat }, 4.4)
          break
        end
      end
    end
  end

  if mine and s.left and s.left <= 5 then list[#list + 1] = { id = "k" .. s.turns .. "." .. s.left, sound = "tick", buzz = "light" } end
  for i = #s.log, 1, -1 do effects_of(s, me, s.log[i], list) end

  local board = { type = "sprites", cols = COLS, rows = ROWS, touch = false, label = "One Left",
    bands = { { y = (HAND_TOP + ROWS + 0.5) / 2 - 0.1, h = ROWS + 0.5 - HAND_TOP + 0.2, color = C.page } },
    each = { shape = "box", radius = 0.1, change = "flip", ms = GO },
    items = items, taps = taps, effects = list }
  return { type = "column", children = { { type = "seats", items = seats, turn = turn }, board, banner } }
end

-- Bluff (also called Cheat), for 2 to 6 players, on a clock.
--
-- On your turn put 1 to 4 cards face down. The game says what you must call
-- them: tens, then jacks, then queens ... one rank further every turn. They may
-- be something else. Anybody else may shout BLUFF: the cards turn over in front
-- of everybody. A lie: the liar takes the whole pile. The truth: the caller
-- does. The first one without cards wins; the others are placed by cards left.
--
-- Every clash, decided:
--   Two call at once    the first call to reach the room counts, the other does nothing.
--   How long to call    until the next player puts cards down, which they cannot
--                       do for the first 3 seconds.
--   The last cards      everybody gets 5 seconds and nobody can play over them.
--                       Nobody calls, or the cards are true: that player has won.
--   Somebody is asleep  after 20 seconds the game plays a card for them, and
--                       after two of those in a row they get only 5.
--   Somebody sleeps on  the game never plays their last card for them: no win asleep.
--   Round and round     FIRE! from 3 minutes on, cards nobody calls burn up, and one
--                       more card of whoever got away with it burns with them (never
--                       their last one). There is no pile to take any more, so hands
--                       shrink fast until one is empty. (At 7 minutes the fewest
--                       cards win, which hardly ever happens.)
--   Somebody leaves     their hand is out. What they put down can still be called;
--                       cards that would go to them are out too.
--   Cheats after a call work until the first card turns; each one gives the
--                       others at least a second and a half to answer.
--
-- Moves: { pick = card } (in and out of your choice), { play = turn number },
-- { call = claim number }. Every phone has the whole state, so `view` shows a
-- hidden card only by its random tag, never by its number.

local TICK = 250
manifest = {
  -- For `foulplay check --full`: a fifth card; the others stay chosen.
  check = { refuses = { "4 cards at most" } },
  tick = TICK,
  cheats = {
    x_ray    = { secret = true, cost = 15, cooldown = 14, target = "none", icon = "visibility_rounded",
                 description = "See through the cards that were just put down" },
    wire     = { cost = 20, cooldown = 18, target = "player", icon = "sensors_rounded",
                 description = "Wire up a player: everybody sees if their next cards are a lie" },
    switch   = { cost = 25, cooldown = 18, target = "none", icon = "autorenew_rounded",
                 description = "Your cards on the table become true, even after BLUFF" },
    frame    = { cost = 30, cooldown = 20, target = "none", icon = "gavel_rounded",
                 description = "Slip a wrong card into what somebody just put down" },
    slip     = { cost = 25, cooldown = 18, target = "player", icon = "back_hand_rounded",
                 description = "Hide 2 of your cards in a player's hand. Pick them first" },
    gag      = { cost = 20, cooldown = 18, target = "player", icon = "volume_off_rounded",
                 description = "Tape a mouth shut: no BLUFF from them for 15 seconds" },
    storm    = { super = true, target = "none", icon = "cyclone_rounded",
                 description = "Throw all your cards but 3 at everybody else" },
  },
  -- Four cheats to a super: with three, a storm in the first turns won at once.
  rewards = { payback = 16, meter_cheat = 25 },
}

-- ═══ Numbers ════════════════════════════════════════════════════════════════

-- For 2, 3, ... 6 players: ranks in the deck (4 cards each) and cards to start
-- with. The ranks never divide by the players, so everybody meets every rank.
-- A few cards stay out: nobody can work out all the hands.
local RANKS = { 5, 7, 7, 11, 11, 11 }
local HAND  = { 8, 10, 8, 8, 8, 7 }
local SIGN = { "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K", "A" }
local ONE  = { "FOUR", "FIVE", "SIX", "SEVEN", "EIGHT", "NINE", "TEN", "JACK", "QUEEN", "KING", "ACE" }
local MANY = { "FOURS", "FIVES", "SIXES", "SEVENS", "EIGHTS", "NINES", "TENS", "JACKS", "QUEENS", "KINGS", "ACES" }

local MOST = 4                          -- cards in one turn
local DEAL, GO = 8, 14                  -- ticks: the cards fly out, the first turn
local OPEN, LAST = 12, 20               -- to call before the next can play; for the last cards
local THINK, ASLEEP = 80, 20            -- to play, after OPEN; for somebody who sleeps
local DRUM, FLIP, HOLD, SHOW = 10, 3, 2, 7 -- after a call: wait, per card, before the verdict, the verdict
local ANSWER = 6                        -- at least this long after a cheat on called cards
local GAG = 60
local FIRE = 720                        -- 3 minutes: uncalled cards burn from here on
local LIMIT = 1680                      -- 7 minutes

-- ═══ Rules ══════════════════════════════════════════════════════════════════

local function whole(n, lo, hi)
  return type(n) == "number" and n == math.floor(n) and n >= lo and n <= hi
end

local function seat_of(s, uid)
  for i = 1, #s.players do
    if s.players[i] == uid then return i end
  end
  return nil
end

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
    seat = seat % n + 1
    if not s.out[seat] then return seat end
  end
  return seat
end

local function rank_of(card) return (card - 1) // 4 + 1 end
local function sign(s, rank) return SIGN[#SIGN - s.ranks + rank] end
local function word(s, rank, n) return (n == 1 and ONE or MANY)[#ONE - s.ranks + rank] end

-- What just happened, for the screen: the last four, each with its own number.
local function event(s, kind, seat, t)
  t = t or {}
  s.n = s.n + 1
  t.id, t.kind, t.seat = s.n, kind, seat
  s.log = { t, s.log[1], s.log[2], s.log[3] }
end

local function shuffle(list)
  for i = #list, 2, -1 do
    local j = math.random(i)
    list[i], list[j] = list[j], list[i]
  end
  return list
end

local function index_of(list, v)
  for i = 1, #list do
    if list[i] == v then return i end
  end
  return nil
end

local function add_card(hand, card)
  local at = #hand + 1
  while at > 1 and hand[at - 1] > card do at = at - 1 end
  table.insert(hand, at, card)
end

local function take_card(list, card)
  local i = index_of(list, card)
  if i then table.remove(list, i) end
end

-- Nobody keeps a card chosen that they no longer hold.
local function tidy(s)
  for seat = 1, #s.players do
    local keep = {}
    for _, c in ipairs(s.pick[seat]) do
      if index_of(s.hands[seat], c) then keep[#keep + 1] = c end
    end
    s.pick[seat] = keep
  end
end

-- These cards leave one after the other (only for the screen).
local function flock(s, cards) s.fly = { at = s.time, cards = cards } end

local function is_lie(s, claim)
  for _, c in ipairs(claim.cards) do
    if rank_of(c) ~= claim.rank then return true end
  end
  return false
end

function init(players)
  local n = #players
  local s = { players = players, ranks = RANKS[n], time = 0, n = 0, log = {}, phase = "deal", t = 0,
              turn = 1, turns = 1, rank = 1, open = 0, clock = THINK, pile = {}, rest = {}, tag = {},
              out = {}, hands = {}, pick = {}, gag = {}, wire = {}, idle = {}, xray = {} }
  local deck = {}
  for c = 1, s.ranks * 4 do deck[c], s.tag[c] = c, c end
  shuffle(deck)
  shuffle(s.tag)
  for i = 1, n do
    s.out[i], s.hands[i], s.pick[i], s.gag[i], s.wire[i], s.idle[i], s.xray[i] = false, {}, {}, 0, false, 0, 0
    for _ = 1, HAND[n] do add_card(s.hands[i], table.remove(deck)) end
  end
  s.rest = deck
  s.turn = math.random(n)
  return s
end

-- One rank further. When the players left divide the ranks, everybody would get
-- the same few ranks for ever, so each lap then starts somewhere else.
local function next_rank(s)
  s.rank = s.rank % s.ranks + 1
  if s.rank == 1 and s.ranks % count_in(s) == 0 then s.rank = math.random(s.ranks) end
end

local function new_clock(s)
  s.clock = s.open + (s.idle[s.turn] >= 2 and ASLEEP or THINK)
end

-- The cards on the table were not called: they are part of the pile now.
local function bury(s)
  if not s.claim then return end
  for _, c in ipairs(s.claim.cards) do s.pile[#s.pile + 1] = c end
  s.claim = nil
end

-- The pile goes up in flames: those cards are out of the match.
local function burn(s)
  for _, c in ipairs(s.pile) do s.rest[#s.rest + 1] = c end
  s.pile = {}
end

local function put_down(s, seat, cards)
  local claim = s.claim
  bury(s)
  if s.fire and claim then
    local hand, n = s.hands[claim.seat], #claim.cards
    if #hand > 1 then
      s.pile[#s.pile + 1] = table.remove(hand, math.random(#hand))
      tidy(s)
      n = n + 1
    end
    burn(s)
    event(s, "burn", claim.seat, { count = n })
  end
  for _, c in ipairs(cards) do take_card(s.hands[seat], c) end
  s.pick[seat] = {}
  local last = #s.hands[seat] == 0
  event(s, last and "last" or "put", seat, { count = #cards })
  s.claim = { id = s.n, seat = seat, rank = s.rank, cards = cards, wired = s.wire[seat], from = seat }
  if s.wire[seat] then
    s.wire[seat] = false
    event(s, "read", seat, { lie = is_lie(s, s.claim) })
  end
  s.open = last and LAST or OPEN
  s.turn, s.turns = next_seat(s, seat), s.turns + 1
  next_rank(s)
  new_clock(s)
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil or s.out[seat] then return nil, "not a player" end
  if s.won then return nil, "the match is over" end
  if a.pick ~= nil then
    if s.phase == "deal" then return nil, "the cards are still coming" end
    if not whole(a.pick, 1, #s.tag) or not index_of(s.hands[seat], a.pick) then return nil, "you do not have that card" end
    local i = index_of(s.pick[seat], a.pick)
    if i then
      table.remove(s.pick[seat], i)
    else
      if #s.pick[seat] >= MOST then return nil, "4 cards at most" end
      table.insert(s.pick[seat], a.pick)
    end
  elseif a.call ~= nil then
    if s.phase ~= "play" or not s.claim or s.claim.id ~= a.call then return nil, "too late" end
    if s.claim.seat == seat then return nil, "those are your own cards" end
    if s.gag[seat] > 0 then return nil, "your mouth is taped shut" end
    -- The lies turn over last.
    local show = {}
    for pass = 1, 2 do
      for i, c in ipairs(s.claim.cards) do
        if (rank_of(c) == s.claim.rank) == (pass == 1) then show[#show + 1] = i end
      end
    end
    s.phase, s.t, s.claim.caller, s.claim.show = "call", 0, seat, show
    event(s, "call", seat, { on = s.claim.seat })
  elseif a.play ~= nil then
    if s.phase ~= "play" then return nil, "wait for the cards" end
    if seat ~= s.turn then return nil, "not your turn" end
    if a.play ~= s.turns then return nil, "too late" end
    if s.open > 0 then return nil, "the others may still call" end
    if #s.pick[seat] == 0 then return nil, "tap 1 to 4 cards first" end
    put_down(s, seat, s.pick[seat])
  else
    return nil, "unknown move"
  end
  s.idle[seat] = 0
  return s
end

-- How many of the called cards are open now.
local function shown(s)
  if s.phase == "verdict" then return #s.claim.cards end
  if s.phase ~= "call" or s.t < DRUM then return 0 end
  return math.min(#s.claim.cards, (s.t - DRUM) // FLIP + 1)
end

-- The pile and the called cards go to whoever was wrong.
local function settle(s)
  local claim, to = s.claim, s.claim.loser
  bury(s)
  local hand = s.out[to] and s.rest or s.hands[to]
  for _, c in ipairs(s.pile) do
    if s.out[to] then hand[#hand + 1] = c else add_card(hand, c) end
  end
  flock(s, s.pile)
  event(s, "take", to, { count = #s.pile })
  s.pile = {}
  s.phase, s.t, s.open = "play", 0, 0
  if #s.hands[claim.seat] == 0 and not s.out[claim.seat] then s.won = claim.seat end
  new_clock(s)
end

function tick(s, ctx)
  if s.won then return nil end
  s.time, s.t = s.time + 1, s.t + 1
  for i = 1, #s.players do
    if s.gag[i] > 0 then s.gag[i] = s.gag[i] - 1 end
  end
  if s.phase == "deal" then
    if s.t == DEAL then
      -- One card to each in turn, like a real deal.
      local cards = {}
      for k = 1, #s.hands[1] do
        for i = 1, #s.players do cards[#cards + 1] = s.hands[i][k] end
      end
      flock(s, cards)
      event(s, "deal", s.turn)
    elseif s.t >= GO then
      s.phase, s.t = "play", 0
      event(s, "turn", s.turn)
    end
  elseif s.phase == "call" then
    local before = s.t - 1 >= DRUM and (s.t - 1 - DRUM) // FLIP + 1 or 0
    local now = shown(s)
    if now > before then
      local i = s.claim.show[now]
      event(s, "flip", s.claim.seat, { i = i, count = #s.claim.cards, good = rank_of(s.claim.cards[i]) == s.claim.rank })
    elseif s.t >= DRUM + (#s.claim.cards - 1) * FLIP + HOLD + 1 then
      local lie = is_lie(s, s.claim)
      s.claim.lie, s.claim.loser = lie, lie and s.claim.seat or s.claim.caller
      s.phase, s.t = "verdict", 0
      event(s, lie and "lie" or "true", s.claim.loser)
    end
  elseif s.phase == "verdict" then
    if s.t >= SHOW then settle(s) end
  else
    if s.open > 0 then
      s.open = s.open - 1
      if s.open == 0 and s.claim and #s.hands[s.claim.seat] == 0 and not s.out[s.claim.seat] then
        s.won = s.claim.seat
        return s
      end
    end
    if s.time >= FIRE and not s.fire then
      s.fire = s.time
      event(s, "fire", s.turn, { count = #s.pile })
      burn(s)
    end
    s.clock = s.clock - 1
    if s.clock <= 0 and s.open == 0 then
      -- Asleep: what they chose, else a true card, else any card.
      local seat = s.turn
      local cards = s.pick[seat]
      if #cards == 0 then
        cards = { s.hands[seat][1] }
        for _, c in ipairs(s.hands[seat]) do
          if rank_of(c) == s.rank then cards = { c } end
        end
      end
      s.idle[seat] = s.idle[seat] + 1
      if #cards < #s.hands[seat] then
        put_down(s, seat, cards)
      else                               -- nobody wins in their sleep
        s.turn, s.turns = next_seat(s, seat), s.turns + 1
        next_rank(s)
        new_clock(s)
      end
    end
  end
  return s
end

function leave(s, uid, ctx)
  local seat = seat_of(s, uid)
  if seat == nil or s.out[seat] then return s end
  s.out[seat] = true
  for _, c in ipairs(s.hands[seat]) do s.rest[#s.rest + 1] = c end
  s.hands[seat], s.pick[seat] = {}, {}
  event(s, "leave", seat)
  if s.turn == seat then
    s.turn, s.turns = next_seat(s, seat), s.turns + 1
    new_clock(s)
  end
  return s
end

-- Time is up, but never in the middle of a call or of somebody's last cards.
local function timed_out(s)
  return s.time >= LIMIT and s.phase == "play" and not (s.claim and #s.hands[s.claim.seat] == 0 and not s.out[s.claim.seat])
end

-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.turns end

function outcome(s)
  if not s.won and not timed_out(s) then return nil end
  local ranking = {}
  for n = 0, #s.tag do
    local tied = {}
    for i = 1, #s.players do
      if not s.out[i] and #s.hands[i] == n then tied[#tied + 1] = s.players[i] end
    end
    if #tied > 0 then ranking[#ranking + 1] = tied end
  end
  if #ranking[1] > 1 then return { draw = true, ranking = ranking, message = "Time is up" } end
  return { winner = ranking[1][1], ranking = ranking, message = not s.won and "Time is up: fewest cards" or nil }
end

-- ═══ Cheats ═════════════════════════════════════════════════════════════════

local function target(s, a, seat)
  if not whole(a.seat, 1, #s.players) then return nil, "pick a player" end
  if a.seat == seat then return nil, "not yourself" end
  if s.out[a.seat] then return nil, "they left" end
  return a.seat
end

-- Cheats on the cards on the table work until the first one turns over.
local function on_table(s)
  if not s.claim then return nil, "no cards on the table" end
  if s.phase == "verdict" or shown(s) > 0 then return nil, "too late, they turned over" end
  return s.claim
end

-- Time to answer a cheat on called cards.
local function hold_on(s)
  if s.phase == "call" and s.t > DRUM - ANSWER then s.t = DRUM - ANSWER end
end

-- Trades card i on the table for one that fits, out of the spare cards, the
-- pile or a hand. Always a trade: nobody's number of cards changes.
local function trade(s, i, seat, fits)
  local places = { s.rest, s.pile, s.hands[seat] }
  for p = 1, #s.players do
    if p ~= seat then places[#places + 1] = s.hands[p] end
  end
  for p, list in ipairs(places) do
    local can = {}
    for k = 1, #list do
      if fits(list[k]) then can[#can + 1] = k end
    end
    if #can > 0 then
      local k, old = can[math.random(#can)], s.claim.cards[i]
      s.claim.cards[i] = list[k]
      if p <= 2 then
        list[k] = old
      else
        table.remove(list, k)
        add_card(list, old)
      end
      return true
    end
  end
  return false
end

function cheat_x_ray(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  local claim, why = on_table(s)
  if not claim then return nil, why end
  if claim.seat == seat then return nil, "those are your own cards" end
  if s.xray[seat] == claim.id then return nil, "you see them already" end
  s.xray[seat] = claim.id
  event(s, "xray", seat)
  return s, { hit = { s.players[claim.seat] } }
end

function cheat_wire(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  local to, why = target(s, a, seat)
  if to == nil then return nil, why end
  if s.wire[to] then return nil, "they are wired already" end
  s.wire[to] = true
  event(s, "wire", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_switch(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  local claim, why = on_table(s)
  if not claim then return nil, why end
  if claim.seat ~= seat then return nil, "put your own cards down first" end
  if not is_lie(s, claim) then return nil, "your cards are true" end
  claim.from, claim.framed = seat, nil
  for i = 1, #claim.cards do
    if rank_of(claim.cards[i]) ~= claim.rank then
      trade(s, i, seat, function(c) return rank_of(c) == claim.rank end)
    end
  end
  tidy(s)
  hold_on(s)
  event(s, "switch", seat)
  return s, { hit = { claim.caller and s.players[claim.caller] or nil } }
end

function cheat_frame(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  local claim, why = on_table(s)
  if not claim then return nil, why end
  if claim.seat == seat then return nil, "those are your own cards" end
  -- Also when they lied anyway: it must not tell whether they did.
  local i = math.random(#claim.cards)
  for k, c in ipairs(claim.cards) do
    if rank_of(c) == claim.rank then i = k end
  end
  claim.from = seat
  claim.framed = { i = i, by = seat }              -- a sign on it, only for the one who did it
  trade(s, i, seat, function(c) return rank_of(c) ~= claim.rank end)
  tidy(s)
  hold_on(s)
  event(s, "frame", seat)
  return s, { hit = { s.players[claim.seat] } }
end

function cheat_slip(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  local to, why = target(s, a, seat)
  if to == nil then return nil, why end
  local hand = s.hands[seat]
  if #hand < 2 then return nil, "you need 2 cards for that" end
  local cards = { s.pick[seat][1], s.pick[seat][2] }
  if #cards == 0 then
    for _ = 1, 2 do
      local c = hand[math.random(#hand)]
      if not index_of(cards, c) then cards[#cards + 1] = c end
    end
  end
  if #cards == #hand then table.remove(cards) end    -- the last card has to be played
  for _, c in ipairs(cards) do
    take_card(hand, c)
    add_card(s.hands[to], c)
  end
  tidy(s)
  flock(s, cards)
  event(s, "slip", seat, { to = to, count = #cards })
  return s, { hit = { s.players[to] } }
end

function cheat_gag(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  local to, why = target(s, a, seat)
  if to == nil then return nil, why end
  s.gag[to] = GAG
  event(s, "gag", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_storm(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  local hand = s.hands[seat]
  if #hand < 4 then return nil, "you need more than 3 cards" end
  local keep = { s.pick[seat][1], s.pick[seat][2], s.pick[seat][3] }
  while #keep < 3 do
    local c = hand[math.random(#hand)]
    if not index_of(keep, c) then keep[#keep + 1] = c end
  end
  local cards, got, to = {}, {}, seat
  for i = 1, #s.players do got[i] = 0 end
  for _, c in ipairs(hand) do
    if not index_of(keep, c) then cards[#cards + 1] = c end
  end
  shuffle(cards)
  for _, c in ipairs(cards) do
    to = next_seat(s, to)
    if to == seat then to = next_seat(s, to) end
    add_card(s.hands[to], c)
    got[to] = got[to] + 1
  end
  s.hands[seat] = {}
  for _, c in ipairs(keep) do add_card(s.hands[seat], c) end
  tidy(s)
  flock(s, cards)
  event(s, "storm", seat, { got = got })
  return s
end

-- ═══ The screen ═════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { ink = "#121212", cell = "#33102A", dim = "#4A1A3C", back = "#C77BA8", page = "#1C0A17", none = "#00000000",
            mint = "#98D8C8", coral = "#FF6B6B", gold = "#FFD93D", white = "#FFFFFF", fire = "#FF7A2A" }
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E", "#FFA07A", "#B388FF" }
local BACK_SIGN = "auto_awesome_rounded"

-- The table, and below it my hand on a dark strip. The players, the banner and
-- the two big buttons are parts of the app around it.
local COLS, ROWS, MID = 12, 13, 6.5
local TABLE_Y, HAND_TOP, HAND_BOTTOM = 5.2, 8.35, 13.45
local PILE = { x = 1.95, y = TABLE_Y }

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
local function title(data, size, color) return text(data, size, color, { family = "Orbitron", weight = "w900", spacing = 0.5 }) end
local function icon(name, size, color) return { type = "icon", icon = name, size = size, color = color } end
local function gap(w) return { type = "sizedBox", width = w } end
local function center(child) return { type = "center", child = child } end
local function line(children) return { type = "row", mainAxisSize = "min", mainAxisAlignment = "center", children = children } end
local function lines(children) return { type = "column", mainAxisAlignment = "center", children = children } end

-- Where the cards of a seat come from and go to: up into the plates of the
-- others, in turn order, and down to my hand.
local function seat_at(s, me, seat)
  if seat == me then return MID, 10.9 end
  local n = #s.players - 1
  local k = (seat - me - 1) % #s.players + 1
  return MID + (k - (n + 1) / 2) * COLS / n, -0.9
end

-- Card k of n in my hand: x, y, w, h and the room for a thumb.
local function hand_at(k, n)
  local rows = n <= 6 and 1 or n <= 16 and 2 or n <= 30 and 3 or 4
  local per = (n + rows - 1) // rows
  local row = (k - 1) // per
  local here = row < rows - 1 and per or n - per * (rows - 1)
  local high = math.min((HAND_BOTTOM - HAND_TOP) / rows, 4.2)
  local step = math.min(COLS / per, 2.6)
  local h = math.min(high - 0.3, step * 1.42)
  step = math.min(step, h * 0.86)
  local x = MID + ((k - 1) % per - (here - 1) / 2) * step
  local y = (HAND_TOP + HAND_BOTTOM) / 2 + (row - (rows - 1) / 2) * high + 0.1
  return x, y, math.min(step * 0.92, h * 0.76), h, step, high
end

local function adder(f, list)
  local n = 0
  return function(e)
    n = n + 1
    e.id = "e" .. f.id .. "." .. n
    list[#list + 1] = e
  end
end

-- Card i of n on the table; big and in the middle once it is called.
local function claim_at(i, n, big)
  if big then return MID + (i - (n + 1) / 2) * 2.85, TABLE_Y, 2.6, 3.7 end
  return 7.9 + (i - (n + 1) / 2) * 2.2, TABLE_Y, 2.05, 2.95
end

local function effects_of(f, list, me)
  local add = adder(f, list)
  local at = { anchor = "seat" .. f.seat }
  local to = f.to and { anchor = "seat" .. f.to }
  local mid = { x = MID, y = TABLE_Y }
  local k = f.kind
  if k == "deal" then
    for i = 0, 5 do add({ sound = "whoosh", delay = i * 170 }) end
  elseif k == "turn" then
    add({ sound = "go" })
  elseif k == "put" or k == "last" then
    add({ sound = "whoosh" })
    for i = 1, f.count do
      local x, y = claim_at(i, f.count)
      add({ fx = "shockwave", at = { x = x, y = y }, size = 1.5, color = SEAT[f.seat], delay = 300 + i * 90, sound = "place", buzz = "light" })
    end
    if k == "last" then
      add({ fx = "flash", color = C.gold, power = 0.5, delay = 500 })
      add({ fx = "shake", power = 0.6, delay = 500, sound = "zap", buzz = "heavy" })
      add({ fx = "text", text = "LAST CARDS!", at = { x = MID, y = TABLE_Y + 1.7 }, size = 2, color = C.gold, ms = 1300, delay = 500 })
    end
  elseif k == "fire" then
    add({ fx = "flash", color = C.fire, power = 0.8 })
    add({ fx = "explode", at = PILE, size = 3, color = C.fire, buzz = "heavy" })
    add({ fx = "fire", at = PILE, size = 3.4, ms = 2200, delay = 120 })
    add({ fx = "shockwave", at = mid, size = 12, color = C.fire, delay = 120 })
    add({ fx = "shake", power = 1, delay = 60 })
  elseif k == "burn" then
    -- Away from the cards: in the fire, and over the plate of who got away with it.
    add({ fx = "fire", at = PILE, size = 2.2 + f.count * 0.2, ms = 900 })
    add({ fx = "text", text = "-" .. f.count, at = PILE, size = 1.6, color = C.white, ms = 900, delay = 80 })
  elseif k == "read" then
    add({ fx = "lightning", at = at, to = mid, color = f.lie and C.coral or C.mint, delay = 350 })
    add({ fx = "text", text = f.lie and "LIE!" or "TRUE", at = at, size = 1.6, color = f.lie and C.coral or C.mint, ms = 1100, delay = 450,
          sound = f.lie and "zap" or "coin", buzz = "medium" })
  elseif k == "call" then
    add({ fx = "flash", color = C.coral, power = 0.8 })
    add({ fx = "lightning", at = at, to = mid, color = SEAT[f.seat], ms = 420, sound = "hit", buzz = "heavy" })
    add({ fx = "shake", power = 1 })
    add({ fx = "text", text = "BLUFF!", at = { x = MID, y = TABLE_Y + 1 }, size = 3.4, color = C.coral, ms = 650 })
    add({ fx = "shockwave", at = mid, size = 6, color = C.coral, delay = 80 })
  elseif k == "flip" then
    local x, y = claim_at(f.i, f.count, true)
    add({ fx = "burst", at = { x = x, y = y }, size = f.good and 1.6 or 2.6, color = f.good and C.mint or C.coral, delay = 190, sound = f.good and "place" or "slash", buzz = "medium" })
    if not f.good then add({ fx = "kick", angle = 0.25, power = 1, delay = 190 }) end
  elseif k == "lie" then
    add({ fx = "explode", at = mid, size = 3.4 })
    add({ fx = "flash", color = C.coral, power = 1 })
    add({ fx = "fire", at = at, size = 2, ms = 1500, sound = false, delay = 150 })
  elseif k == "true" then
    add({ fx = "win", sound = false, buzz = "heavy" })
    add({ fx = "sparks", at = mid, color = C.gold, count = 60, size = 3, sound = "coin" })
    add({ fx = "shockwave", at = mid, color = C.gold, size = 7 })
    add({ fx = "smoke", at = at, size = 2, delay = 200 })
  elseif k == "take" then
    add({ sound = "whoosh" })
    add({ fx = "text", text = "+" .. f.count, at = at, color = C.coral, size = 2, ms = 1000, delay = 420 })
    add({ fx = "hit", at = at, size = 2, delay = 420, buzz = f.seat == me and "heavy" or false })
    add({ fx = "shake", power = math.min(1.2, 0.3 + f.count * 0.06), delay = 420 })
  elseif k == "leave" then
    add({ fx = "smoke", at = at, size = 2 })
  elseif k == "xray" then
    if f.seat == me then
      add({ fx = "beam", at = at, to = mid, color = SEAT[f.seat], ms = 500 })
      add({ fx = "glow", at = mid, color = SEAT[f.seat], size = 6, ms = 900 })
    end
  elseif k == "wire" then
    add({ fx = "lightning", at = at, to = to, color = C.gold, ms = 500 })
    add({ fx = "text", text = "WIRED!", at = to, size = 1.3, color = C.gold, ms = 900, delay = 200 })
  elseif k == "switch" or k == "frame" then
    local color = k == "switch" and C.mint or C.coral
    add({ fx = "smoke", at = mid, size = 4, sound = "steal", buzz = "medium" })
    add({ fx = "slash", at = mid, size = 5, color = color, angle = 0.1, sound = false })
    add({ fx = "shockwave", at = mid, size = 5, color = color, delay = 260 })
  elseif k == "slip" then
    add({ sound = "steal" })
    add({ fx = "text", text = "+" .. f.count, at = to, color = C.coral, size = 1.8, ms = 900, delay = 450 })
    add({ fx = "hit", at = to, size = 1.6, delay = 450 })
  elseif k == "gag" then
    add({ fx = "slash", at = to, color = C.white, size = 2, sound = "slash" })
    add({ fx = "text", text = "MMMPH!", at = to, size = 1.4, color = C.white, ms = 1000, delay = 120 })
  elseif k == "storm" then
    add({ fx = "explode", at = at, size = 3.5 })
    add({ fx = "flash", color = "#B388FF", power = 1 })
    add({ fx = "shake", power = 2, delay = 200 })
    add({ fx = "text", text = "CARD STORM!", at = { x = MID, y = TABLE_Y + 1.7 }, size = 2, color = C.gold, ms = 1700, delay = 100 })
    for seat = 1, #f.got do
      if f.got[seat] > 0 then
        local a = { anchor = "seat" .. seat }
        add({ fx = "text", text = "+" .. f.got[seat], at = a, color = C.coral, size = 1.9, ms = 1300, delay = 700 + seat * 90 })
        add({ fx = "hit", at = a, size = 2, delay = 700 + seat * 90, buzz = seat == me and "heavy" or false })
      end
    end
  end
end

local function name_of(s, ctx, me, seat)
  return seat == me and "YOU" or string.upper(ctx.names[s.players[seat]] or "PLAYER " .. seat)
end

-- The others, as the app draws them above the board.
local function plates(s, ctx, me, o)
  local items = {}
  for k = 1, #s.players - 1 do
    local seat = (me + k - 1) % #s.players + 1
    local gone, n = s.out[seat], #s.hands[seat]
    local aim = o.aim and not gone and not (o.aim == "wire" and s.wire[seat]) and not (o.aim == "slip" and #s.hands[me] < 2) or nil
    items[k] = { seat = seat, name = ctx.names[s.players[seat]] or "Player " .. seat, value = gone and "" or tostring(n), out = gone, under = true, aim = aim,
                 child = gone and text("left", 16, C.white) or fan(o.dealing and 0 or n, #s.players, s.gag[seat] > 0 and "volume_off_rounded" or s.wire[seat] and "sensors_rounded" or nil),
                 onTap = aim and { actionType = "move", data = { seat = seat } } or nil }
  end
  return { type = "seats", items = items, turn = o.turn }
end

local function box(id, x, y, w, h, z, color, child, more)
  local t = more or {}
  t.id, t.x, t.y, t.w, t.h, t.z, t.color, t.child = id, x, y, w, h, z, color, child
  t.shape = t.shape or "box"
  t.enter = t.enter or "fade"
  return t
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s, ctx.me) or 1
  local playing = not result and not s.out[me]
  local arming = playing and ctx.arming or nil
  local claim, called = s.claim, s.phase == "call" or s.phase == "verdict"
  local my_turn = playing and s.phase == "play" and s.turn == me
  local pending = claim and #s.hands[claim.seat] == 0 and not s.out[claim.seat]     -- the last cards lie there
  local items, taps, list = {}, {}, {}

  local seats = plates(s, ctx, me, { turn = not result and not called and not pending and s.phase == "play" and s.turn or nil, aim = arming, dealing = s.phase == "deal" and s.t < DEAL })
  items[1] = box("seat" .. me, MID, HAND_TOP + 0.5, 6, 1, 10, C.none, { type = "anchor", name = "seat" .. me, child = { type = "sizedBox" } }, { shape = "none", enter = "none" })

  -- Cards that leave together leave one after the other.
  local wait, flying = {}, {}
  if s.fly and s.time - s.fly.at < 8 then
    local each = math.min(80, 1000 // math.max(1, #s.fly.cards))
    for i, c in ipairs(s.fly.cards) do
      flying[c] = true
      if s.time - s.fly.at < 2 then wait[c] = i * each end
    end
  end
  local function card(c, x, y, w, h, z, t)
    t = t or {}
    t.id, t.x, t.y, t.w, t.h, t.z = "c" .. s.tag[c], x, y, w, h, z
    t.delay = wait[c]
    -- "flip" keeps the old face until the card's own delay is over.
    if flying[c] then t.ms, t.arc, t.z, t.change = 600, 0.8, z >= 50 and 58 or 30, "flip" end
    if not t.color then
      t.color = C.back
      if w > 1.7 then t.icon, t.ink = BACK_SIGN, C.ink end
    end
    t.edge, t.border = t.edge or C.ink, t.border or 0.045
    -- The corner marks of a card that lies open and still.
    if t.text and w > 1.3 and not flying[c] and not t.back then
      for i = -1, 1, 2 do
        items[#items + 1] = { id = t.id .. (i < 0 and "a" or "b"), x = x + i * w * 0.32, y = y + i * h * 0.37, size = w * 0.42, z = t.z + 0.5, shape = "none",
                              text = t.text, ink = t.ink, enter = t.late and "pop" or "none", delay = t.late, leave = "none", ms = t.ms }
      end
    end
    items[#items + 1] = t
    return t
  end

  -- The table keeps its colour: an edge tells of danger and fire.
  if called or arming or s.fire then
    items[#items + 1] = box("table", MID, 4.15, 12, 7.3, 0, C.none, nil, { edge = (called or arming) and C.coral or C.fire, border = 0.018, radius = 0.06, leave = "fade" })
  end

  if s.phase == "deal" and s.t < DEAL then
    for seat = 1, #s.players do
      for k, c in ipairs(s.hands[seat]) do
        card(c, MID, TABLE_Y, 2.4, 3.4, 5, { rotate = (s.tag[c] % 9 - 4) * 0.008 })
      end
    end
  else
    for seat = 1, #s.players do
      local hand = s.hands[seat]
      local x, y = seat_at(s, me, seat)
      for k, c in ipairs(hand) do
        if seat == me then
          local cx, cy, cw, ch, tw, th = hand_at(k, #hand)
          local up, fits = index_of(s.pick[me], c) ~= nil, rank_of(c) == s.rank and my_turn
          -- White cards; gold and higher once picked, a mint edge when they are true.
          card(c, cx, up and cy - 0.38 or cy, cw, ch, up and 55 or 50, {
            color = up and C.gold or C.white, text = sign(s, rank_of(c)), ink = C.ink,
            edge = fits and C.mint or C.ink, border = fits and 0.1 or 0.045 })
          if playing and not arming and s.phase ~= "deal" then
            taps[#taps + 1] = { x = cx, y = cy - 0.1, w = tw, h = th, onTap = { actionType = "move", data = { pick = c } } }
          end
        else
          -- In their plate: small on arrival, and it grows when it comes back.
          card(c, x, y, 0.03, 0.04, 20, { style = "glide" })
        end
      end
    end
  end

  -- Before the fire the seconds run down next to the pile; then it burns in its place.
  local hot = (FIRE - s.time + 3) // 4
  if s.fire then
    -- Three or four called cards take its room (an icon would shine through them).
    if not (called and #claim.cards > 2) then items[#items + 1] = box("pit", PILE.x, PILE.y, 2.5, 2.5, 3, C.fire, nil,
      { shape = "circle", edge = C.ink, border = 0.045, pulse = true, icon = "local_fire_department_rounded", ink = C.ink, enter = "pop" }) end
  elseif hot <= 30 and hot > 0 and not result then
    items[#items + 1] = box("soon", PILE.x + 0.1, 7.3, 2.8, 0.95, 30, hot <= 10 and C.fire or C.cell,
      center(line({ icon("local_fire_department_rounded", 16, hot <= 10 and C.ink or C.fire), gap(2), text(string.format("0:%02d", hot), 16, hot <= 10 and C.ink or C.white) })),
      { radius = 0.3, pulse = hot <= 10 or nil })
  end

  -- The pile, a bit messy. Only the top of it is drawn.
  for i = math.max(1, #s.pile - 9), #s.pile do
    local c = s.pile[i]
    local t = s.tag[c]
    card(c, PILE.x + (t % 5 - 2) * 0.1, PILE.y + (t % 7 - 3) * 0.08, 2, 2.85, 5 + i * 0.01, { rotate = (t % 11 - 5) * 0.018, leave = "none" })
  end
  if #s.pile > 0 then
    items[#items + 1] = box("pilecount", PILE.x, PILE.y, 1.7, 1.2, 8, C.white, center(title(tostring(#s.pile), 18, C.ink)), { radius = 0.3, edge = C.ink, border = 0.05, bump = #s.pile })
  end

  -- The cards on the table.
  if claim then
    local n, open = #claim.cards, shown(s)
    local lit = {}
    for i = 1, open do lit[claim.show[i]] = true end
    local know = (claim.seat == me or s.xray[me] == claim.id) and not s.out[me]
    for i, c in ipairs(claim.cards) do
      local x, y, w, h = claim_at(i, n, called)
      local t = { change = "flip", arc = 0.6, ms = 380, leave = s.fire and "burst" or nil }
      local sx, sy = seat_at(s, me, claim.from)
      t.from = { x = sx, y = sy }
      if lit[i] or know then
        local good = rank_of(c) == claim.rank
        t.text = sign(s, rank_of(c))
        -- Turned over: open for all, a white card. Still a back: only I know what it is.
        t.back = not lit[i]
        t.color, t.ink = lit[i] and C.white or C.back, C.ink
        t.edge, t.border, t.late = good and C.mint or C.coral, 0.1, lit[i] and 200 or nil
      end
      if called and not lit[i] then t.pulse = true end
      t.rotate = called and 0 or (i - (n + 1) / 2) * 0.012
      card(c, x, y, w, h, called and 72 + i or 10 + i, t)
      local f = claim.framed
      if f and f.i == i and f.by == me and not lit[i] then
        items[#items + 1] = { id = "framed", x = x + w * 0.42, y = y - h * 0.42, size = 1.15, z = called and 80 or 20, shape = "circle",
                              color = C.coral, icon = "gavel_rounded", ink = C.ink, edge = C.ink, border = 0.06, enter = "pop", leave = "none" }
      end
    end
  end

  if not claim and s.phase == "play" and not result then
    items[#items + 1] = box("slot", MID, TABLE_Y, 2.6, 3.7, 1, C.cell, nil,
      { edge = SEAT[s.turn], border = 0.05, text = sign(s, s.rank), ink = C.white })
  end

  -- What was said, over the table.
  local small, big = "", ""
  local turn_name = name_of(s, ctx, me, s.turn)
  local next_word = word(s, s.rank, 2)
  if result then
    local best = result.winner and seat_of(s, result.winner)
    small, big = s.won and "NO CARDS LEFT" or "GAME OVER", best and name_of(s, ctx, me, best) .. (best == me and " WIN!" or " WINS!") or "A DRAW"
  elseif claim then
    small, big = name_of(s, ctx, me, claim.seat) .. (claim.seat == me and " SAY" or " SAYS"), #claim.cards .. " " .. word(s, claim.rank, #claim.cards)
    if called then small = name_of(s, ctx, me, claim.caller) .. (claim.caller == me and " CALL" or " CALLS") .. " BLUFF!  IS IT" ; big = big .. "?" end
  elseif s.phase == "deal" then
    small, big = "TELL THE TRUTH, OR LIE", "BLUFF"
  else
    small, big = "PUT 1 TO 4 CARDS DOWN AND SAY", next_word
  end
  items[#items + 1] = box("said", MID, 1.8, 11.6, 2.2, 74, C.none, { type = "swap", id = small .. big, child =
    lines({ text(small, 16, C.white, { high = 1.1 }), title(big, 26, C.white) }) }, { shape = "none" })
  if claim and claim.wired and not called then
    local lie = is_lie(s, claim)
    items[#items + 1] = box("lamp", 10.9, 7.3, 2.6, 1.1, 75, lie and C.coral or C.mint, center(title(lie and "LIE!" or "TRUE", 16, C.ink)),
      { pulse = lie, radius = 0.3, enter = "pop" })
  end
  if s.phase == "verdict" then
    local who = name_of(s, ctx, me, claim.loser)
    local n = #s.pile + #claim.cards
    local tone = claim.lie and C.coral or C.mint
    items[#items + 1] = box("stamp", MID, 8.7, 11.7, 2.7, 90, tone,
      { type = "fittedBox", fit = "scaleDown", child = lines({ title(claim.lie and "LIAR!" or "TRUE!", 30, C.ink),
              text(who .. (claim.loser == me and " TAKE " or " TAKES ") .. n .. (n == 1 and " CARD" or " CARDS"), 18, C.ink) }) },
      { rotate = -0.006, enter = "pop", edge = C.ink, border = 0.035, radius = 0.15 })
  end

  -- Whose turn it is, with the time they have left.
  local lit = my_turn and not pending and not arming
  local say = string.lower(next_word)
  local status, hint = s.turn == me and "YOUR TURN" or turn_name .. "'S TURN", "They have to say " .. say
  local sign_ = lit and "touch_app_rounded" or "hourglass_top_rounded"
  if s.turn == me then hint = "Put 1 to 4 cards down and say " .. say end
  if result then status, hint, sign_ = "GAME OVER", "", "flag_rounded"
  elseif s.out[me] then status, hint, sign_ = "YOU LEFT", "", "flag_rounded"
  elseif arming then status, hint, sign_ = "PICK A PLAYER", "Tap the red ones", "touch_app_rounded"
  elseif s.phase == "deal" then status, hint = "DEALING", "Get rid of all your cards"
  elseif called then status, hint = s.phase == "call" and "HOLD YOUR BREATH" or claim.lie and "CAUGHT!" or "WRONG CALL!", "The loser takes the pile"
  elseif s.fire and s.time - s.fire < 24 and not pending and not (my_turn and s.open == 0) then hint = "FIRE! Uncalled cards burn, and one more"
  elseif pending then status, hint = claim.seat == me and "YOUR LAST CARDS!" or "LAST CARDS!", claim.seat == me and "Will anybody call it?" or "Call it, or it is over" end
  local banner = { type = "banner", text = status, hint = hint, icon = sign_,
                   mine = (lit or arming or pending and playing and not called and claim.seat ~= me or result and result.winner == s.players[me]) and true or false }
  local full = s.idle[s.turn] >= 2 and ASLEEP or THINK
  if not result and s.phase == "play" and not pending and s.clock < full then
    items[#items + 1] = box("clock", MID, 7.98, 12 * math.max(0.02, s.clock / full), 0.2, 41, s.clock <= 20 and C.coral or SEAT[s.turn], nil, { radius = 0.5 })
    if s.turn == me and s.clock <= 20 and s.clock % 4 == 0 then list[#list + 1] = { id = "k" .. s.time, sound = "tick" } end
  end
  local left = (LIMIT - s.time) // 4
  if left <= 60 and left >= 0 and not result then
    items[#items + 1] = box("left", claim and claim.wired and 8.2 or 11.1, 7.3, 2.2, 0.95, 30, left <= 15 and C.gold or C.cell, center(text(string.format("0:%02d", math.min(59, left)), 16, left <= 15 and C.ink or C.white)),
      { radius = 0.3 })
  end

  -- BLUFF and PLAY: two keys of the app. BLUFF always stays; PLAY comes beside it.
  local keys = {}
  do
    local gagged = s.gag[me] > 0
    local can = playing and claim and s.phase == "play" and claim.seat ~= me and not gagged and not arming
    -- How long one can still call.
    local fuse = can and s.open > 0 and { type = "container", width = 120, height = 7, alignment = "center", child =
      { type = "container", width = math.max(1, 120 * s.open / (pending and LAST or OPEN)), height = 4, decoration = { color = C.ink, borderRadius = 2 } } } or nil
    keys[1] = { type = "expanded", child = { type = "motion", scale = 1, from = { scale = can and pending and 0.95 or 1 }, loop = can and pending or nil, curve = can and pending and "sine" or nil, ms = 500, child =
      { type = "key", text = playing and gagged and "MMMPH! " .. (s.gag[me] + 3) // 4 or "BLUFF!", color = C.coral, height = 52, child = fuse,
        onTap = can and { actionType = "move", data = { call = claim.id } } or nil } } }
    if my_turn and not pending then
      local n = #s.pick[me]
      local go = n > 0 and s.open == 0 and not arming
      keys[2] = { type = "sizedBox", width = 8 }
      keys[3] = { type = "expanded", child = { type = "anchor", name = "play", child = { type = "motion", scale = 1, from = { scale = 0.5 }, curve = "pop", child =
        { type = "key", text = n == 0 and "TAP CARDS" or s.open > 0 and "WAIT " .. (s.open + 3) // 4 or "PLAY " .. n, color = C.mint, height = 52,
          onTap = go and { actionType = "move", data = { play = s.turns } } or nil } } } }
    end
  end

  if my_turn and not pending and s.open == 0 then
    list[#list + 1] = { id = "t" .. s.turns, fx = "shockwave", at = { anchor = "play" }, size = 4, color = C.mint, sound = "go", buzz = "medium" }
  end
  for i = #s.log, 1, -1 do effects_of(s.log[i], list, me) end
  -- The drum roll: faster and faster until the first card turns.
  if s.phase == "call" and s.t > 1 and s.t < DRUM then
    list[#list + 1] = { id = "d" .. claim.id .. "." .. s.time, sound = "tick", buzz = "light" }
    if s.t > DRUM - 5 then list[#list + 1] = { id = "D" .. claim.id .. "." .. s.time, sound = "tick", buzz = "light", delay = 125 } end
    list[#list + 1] = { id = "g" .. claim.id .. "." .. s.time, fx = "shake", power = 0.08 + s.t * 0.03 }
  end

  local board = { type = "sprites", cols = COLS, rows = ROWS, label = "Bluff",
    bands = { { y = (HAND_TOP + ROWS + 0.5) / 2 - 0.1, h = ROWS + 0.5 - HAND_TOP + 0.2, color = C.page } },
    each = { shape = "box", radius = 0.1, ms = 420 }, items = items, taps = taps, effects = list }
  return { type = "column", children = { seats, board, banner, { type = "row", children = keys } } }
end

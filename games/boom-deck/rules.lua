-- Boom Deck, card roulette for 2 to 6 players, on a clock.
--
-- One face-down deck with bombs in it, always one fewer than the players still
-- in. On your turn play as many cards as you like, then draw one. A bomb: its
-- fuse burns in front of everybody. Snips cut it, and you hide the bomb in the
-- deck again, for whoever you like. No snips and no cheat in time: BOOM, you
-- are out. The last one alive wins; the others are placed by who blew up last.
--
-- Everything that can clash, decided:
--   Somebody is asleep    after 15 seconds the game draws for them; after two of
--                         those in a row they get only 2. Snips then cut by
--                         themselves when the fuse is out, and the bomb is hidden
--                         somewhere in the lower half of the deck.
--   While a fuse burns    every cheat works: steal the snips, swap hands, hand the
--                         lit bomb to somebody else. Once the snips close, too late.
--   Fake bombs            look real to all but who put them in. Whoever holds one can
--                         call it a fake and keep the snips; if it was real: BOOM.
--   Roulette in the middle of a draw    waits until that draw is over.
--   Somebody leaves       their cards and one bomb leave with them.
--   It always ends        only bombs and fakes ever come back into the deck, and
--                         after 6 minutes everybody has 4 seconds for a turn.
--
-- Every phone has the whole state, so `view` alone keeps secrets: a card of
-- somebody else has no name on it, and only who looked or cheated sees the deck.
--
-- Moves: { pick = card }, { play = step, seat = n }, { draw = step }, { cut = id },
-- { fake = id }, { hide = seat or 0, id = id }, { boo = true } (when you are out).

local TICK = 250
manifest = {
  tick = TICK,
  cheats = {
    peek     = { secret = true, cost = 10, cooldown = 12, target = "none", icon = "visibility_rounded",
                 description = "See the next card of the deck" },
    dud      = { secret = true, cost = 15, cooldown = 14, target = "none", icon = "theater_comedy_rounded",
                 description = "Slip a fake bomb in near the top. Only you know it is fake" },
    rig      = { secret = true, cost = 25, cooldown = 14, target = "player", icon = "my_location_rounded",
                 description = "Put a bomb where one player will draw it" },
    swap     = { cost = 30, cooldown = 14, target = "player", icon = "swap_horiz_rounded",
                 description = "Trade your whole hand with a player" },
    nab      = { cost = 30, cooldown = 14, target = "player", icon = "content_cut_rounded",
                 description = "Steal a player's snips, even while their fuse burns" },
    pass     = { cost = 35, cooldown = 14, target = "player", icon = "redo_rounded",
                 description = "Make a player draw for you, or hand them your lit bomb" },
    roulette = { super = true, target = "none", icon = "casino_rounded",
                 description = "Everybody else draws right now, and one of the cards is a bomb" },
  },
  rewards = { move_gap = 4000, max_coins = 80, payback = 14, meter_cheat = 28 },
}

-- ═══ Numbers ════════════════════════════════════════════════════════════════

-- For 2, 3 ... 6 players: how many of each card there are, bombs aside.
local COPIES = {
  --        2  3  4  5  6
  snips = { 3, 4, 6, 7, 8 },          -- one for everybody, the others in the deck
  scope = { 3, 3, 4, 4, 5 },
  duck  = { 3, 3, 4, 4, 5 },
  push  = { 2, 3, 3, 4, 4 },
  mix   = { 2, 2, 3, 3, 4 },
  grab  = { 2, 3, 3, 4, 4 },
  rat   = { 3, 3, 4, 4, 5 },
  dodo  = { 3, 3, 4, 4, 5 },
  hare  = { 3, 3, 3, 4, 4 },
}
local ORDER = { "snips", "scope", "duck", "push", "mix", "grab", "rat", "dodo", "hare" }
local HAND = 4                          -- cards to start with, besides the snips
local CROOK = { rat = true, dodo = true, hare = true }

local DEAL, GO = 5, 13                  -- ticks: the cards fly out, the first turn
local THINK, MORE, ASLEEP = 60, 32, 8   -- for a turn; at least this after playing a card; for a sleeper
local BUSY = 4                          -- a played card is seen before the next one
local OPEN = 4                          -- a safe card stays up this long
local FUSE, HOT, SAVED = 24, 18, 10     -- a drawn bomb; one that was handed on; after snips came in time
local SNIP, POOF, HIDE, STASH = 6, 6, 36, 3
local BLAST, SHOWN = 13, 10             -- a blast, and when the last one is over
local HURRY = 1440                      -- 6 minutes

-- ═══ Who and what ═══════════════════════════════════════════════════════════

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

-- What just happened, for the screen to play once: the last six, newest first.
local function event(s, kind, seat, e)
  e = e or {}
  s.n = s.n + 1
  e.id, e.kind, e.seat, e.at = s.n, kind, seat, s.time
  table.insert(s.log, 1, e)
  s.log[7] = nil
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

local function find_kind(s, list, kind, but)
  for i = 1, #list do
    if s.kind[list[i]] == kind and list[i] ~= but then return i end
  end
  return nil
end

local function is_bomb(s, card) return s.kind[card] == "bomb" or s.kind[card] == "dud" end

-- Bombs in the deck as everybody counts them: nobody can tell a fake.
local function bombs_in(s)
  local n = 0
  for _, c in ipairs(s.deck) do
    if is_bomb(s, c) then n = n + 1 end
  end
  return n
end

-- ═══ The deck and the hands ═════════════════════════════════════════════════

-- The deck changed where nobody could see: what anybody knew of it is worth nothing.
local function forget(s)
  for i = 1, #s.players do s.know[i], s.mine[i], s.off[i] = {}, 0, 0 end
end

local function slip_in(s, card, place, by)
  forget(s)
  table.insert(s.deck, math.max(1, math.min(place, #s.deck + 1)), card)
  s.mine[by] = card
end

-- The same by a secret cheat. The others go on believing what they knew of the
-- deck, or their screen would tell on the cheat: s.off[i] is how many places the
-- card they put in lies from where they think it is. `from`: the card is taken from there.
local function slip_secretly(s, card, place, by, from)
  local was = {}
  for i = 1, #s.players do was[i] = s.mine[i] ~= 0 and index_of(s.deck, s.mine[i]) end
  if from then table.remove(s.deck, from) end
  table.insert(s.deck, math.max(1, math.min(place, #s.deck + 1)), card)
  for i = 1, #s.players do
    if was[i] then s.off[i] = s.off[i] + index_of(s.deck, s.mine[i]) - was[i] end
  end
  s.know[by], s.mine[by], s.off[by] = {}, card, 0
end

-- Where the card I put in lies, as far as I know.
local function mine_in(s, me)
  local at = s.mine[me] ~= 0 and index_of(s.deck, s.mine[me])
  return at and at - s.off[me] >= 1 and at - s.off[me] or nil
end

-- These cards fly from one seat to another (0 = the deck); only for the screen.
local function fly(s, cards, from, to)
  for _, c in ipairs(cards) do s.fly[#s.fly + 1] = { c = c, from = from, to = to, at = s.time } end
end

local function drop_pick(s, seat)
  if s.pick[seat] ~= 0 and not index_of(s.hands[seat], s.pick[seat]) then s.pick[seat] = 0 end
end

local function hand_over(s, from, to, card)
  table.remove(s.hands[from], index_of(s.hands[from], card))
  s.hands[to][#s.hands[to] + 1] = card
  drop_pick(s, from)
end

local function discard(s, seat, card)
  local i = index_of(s.hands[seat], card)
  if i then table.remove(s.hands[seat], i) end
  s.pile[#s.pile + 1] = { c = card, from = seat }
  if #s.pile > 6 then table.remove(s.pile, 1) end
  drop_pick(s, seat)
end

-- How far down the card is that this seat draws next, if nobody plays a card.
local function slot_of(s, seat)
  local p = 1
  for _, q in ipairs(s.queue) do
    if q == seat then return p end
    if not s.out[q] then p = p + 1 end
  end
  local turn, then_ = s.turn, math.max(1, s.push)
  local owe = s.out[turn] and 0 or math.max(0, s.owe - (s.d and s.d.counts and 1 or 0))
  for _ = 1, #s.players + 1 do
    if turn == seat and owe > 0 then return p end
    p = p + owe
    turn, owe, then_ = next_seat(s, turn), then_, 1
  end
  return p
end

-- ═══ Turns ══════════════════════════════════════════════════════════════════

local function sleeps(s, seat) return s.idle[seat] >= 2 end

local function start_draw(s, seat, counts)
  local odds = bombs_in(s) / #s.deck
  local card, by = table.remove(s.deck, 1), 0
  for i = 1, #s.players do
    if s.know[i][1] == card then table.remove(s.know[i], 1) else s.know[i] = {} end
    if s.mine[i] == card then s.mine[i], by = 0, i end
  end
  local hold = not counts and 3 or odds >= 0.45 and 7 or odds >= 0.25 and 6 or 5
  s.step = s.step + 1
  s.phase, s.t = "draw", 0
  s.d = { id = s.step, seat = seat, card = card, by = by, counts = counts, hold = hold, odds = math.floor(odds * 100 + 0.5), left = 0, full = 0 }
  s.pick[seat] = 0
  event(s, "draw", seat)
end

-- The next one who has to draw, the same turn again, or the next player's.
local function go_on(s)
  s.d = nil
  local first = s.wheel > 0
  if count_in(s) < 2 then
    s.phase, s.t = "over", 0
    return
  end
  if s.wheel > 0 then
    -- Roulette: one of the cards they are about to draw is a bomb.
    s.queue = {}
    local seat = s.wheel
    for _ = 1, #s.players do
      seat = seat % #s.players + 1
      if seat ~= s.wheel and not s.out[seat] then s.queue[#s.queue + 1] = seat end
    end
    s.wheel = 0
    local at
    for i = 1, math.min(#s.queue, #s.deck) do
      if s.kind[s.deck[i]] == "bomb" then at = i end
    end
    if not at then
      forget(s)
      local bomb = table.remove(s.deck, find_kind(s, s.deck, "bomb"))
      table.insert(s.deck, math.random(math.min(#s.queue, #s.deck + 1)), bomb)
    end
  end
  while #s.queue > 0 do
    local seat = table.remove(s.queue, 1)
    if not s.out[seat] then
      start_draw(s, seat, false)
      if first then s.d.hold = 7 end                    -- the table has to take it in
      return
    end
  end
  if s.out[s.turn] or s.owe <= 0 then
    s.turn, s.turns = next_seat(s, s.turn), s.turns + 1
    s.owe, s.push = math.max(1, s.push), 0
    event(s, "turn", s.turn)
  end
  s.step = s.step + 1
  s.phase, s.t, s.busy = "play", 0, 2
  s.full = sleeps(s, s.turn) and ASLEEP or s.time >= HURRY and 16 or THINK
  s.clock = s.full
end

local function finish_draw(s)
  if s.d and s.d.counts then
    s.owe = s.owe - 1
    if s.owe > 0 then s.turns = s.turns + 1 end        -- one more turn for the same player
  end
  go_on(s)
end

local function boom(s)
  local seat = s.d.seat
  s.out[seat] = true
  s.ko[#s.ko + 1] = seat
  for k = #s.hands[seat], 1, -1 do discard(s, seat, s.hands[seat][k]) end
  s.phase, s.t = "boom", 0
  event(s, "boom", seat)
end

local function cut(s)
  local d = s.d
  local i = find_kind(s, s.hands[d.seat], "snips")
  discard(s, d.seat, s.hands[d.seat][i])
  s.phase, s.t, d.late = "snip", 0, d.left <= 6
  event(s, "snip", d.seat, { late = d.late })
end

local function poof(s, cutter)
  s.phase, s.t = "poof", 0
  event(s, "poof", s.d.seat, { wasted = cutter })
end

-- Hides the bomb: for a player, or (0) somewhere in the lower half.
local function hide(s, to)
  local d = s.d
  local half = #s.deck // 2 + 1
  local place = to > 0 and slot_of(s, to) or math.random(half, #s.deck + 1)
  slip_in(s, d.card, place, d.seat)
  s.phase, s.t = "stash", 0
  event(s, "hide", d.seat)
end

function init(players)
  local n = #players
  local s = { players = players, n = 0, time = 0, t = 0, log = {}, phase = "deal", step = 0, busy = 0,
              turn = math.random(n), turns = 0, owe = 1, push = 0, clock = THINK, full = THINK, wheel = 0, queue = {}, fakes = 0,
              deck = {}, pile = {}, fly = {}, ko = {}, kind = {}, tag = {},
              out = {}, hands = {}, pick = {}, idle = {}, know = {}, mine = {}, off = {}, boo = {} }
  local snips, rest = {}, {}
  for _, k in ipairs(ORDER) do
    for _ = 1, COPIES[k][n - 1] do
      s.kind[#s.kind + 1] = k
      local to = k == "snips" and snips or rest
      to[#to + 1] = #s.kind
    end
  end
  shuffle(rest)
  for i = 1, n do
    s.out[i], s.pick[i], s.idle[i], s.know[i], s.mine[i], s.off[i], s.boo[i] = false, 0, 0, {}, 0, 0, 0
    s.hands[i] = { table.remove(snips) }
    for _ = 1, HAND do s.hands[i][#s.hands[i] + 1] = table.remove(rest) end
  end
  for _, c in ipairs(snips) do rest[#rest + 1] = c end
  for _ = 1, n - 1 do
    s.kind[#s.kind + 1] = "bomb"
    rest[#rest + 1] = #s.kind
  end
  s.deck = shuffle(rest)
  -- Room for the fake bombs that cheats bring in: the names on the pieces say nothing.
  for c = 1, #s.kind + 20 do s.tag[c] = c end
  shuffle(s.tag)
  return s
end

local function robbable(s, seat, by) return is_in(s, seat) and seat ~= by and #s.hands[seat] > 0 end

-- What a chosen card would do now: "yes", "seat" (tap who), or nil and why not.
local function usable(s, seat, card)
  local k = s.kind[card]
  if k == "snips" then return nil, "keep them for a bomb" end
  if CROOK[k] and not find_kind(s, s.hands[seat], k, card) then return nil, "you need two of them" end
  if CROOK[k] or k == "grab" then
    for i = 1, #s.players do
      if robbable(s, i, seat) then return "seat" end
    end
    return nil, "nobody has a card to take"
  end
  return "yes"
end

local function rob(s, by, from, n)
  local cards = {}
  for _ = 1, math.min(n, #s.hands[from]) do
    local c = s.hands[from][math.random(#s.hands[from])]
    cards[#cards + 1] = c
    hand_over(s, from, by, c)
  end
  fly(s, cards, from, by)
  return #cards
end

local function play_card(s, seat, a)
  local card = s.pick[seat]
  if card == 0 then return nil, "tap a card first" end
  local how, why = usable(s, seat, card)
  if not how then return nil, why end
  local k, to = s.kind[card], a.seat
  if how == "seat" then
    if to == nil and count_in(s) == 2 then to = next_seat(s, seat) end
    if not whole(to, 1, #s.players) then return nil, "tap who to rob" end
    if not robbable(s, to, seat) then return nil, "nothing to take there" end
  end
  local twin = CROOK[k] and s.hands[seat][find_kind(s, s.hands[seat], k, card)]
  if twin then discard(s, seat, twin) end
  discard(s, seat, card)
  s.pick[seat], s.step, s.busy = 0, s.step + 1, BUSY
  s.clock = math.max(s.clock, math.min(MORE, s.full))
  if how == "seat" then
    event(s, "rob", seat, { to = to, count = rob(s, seat, to, twin and 2 or 1), card = k })
  elseif k == "scope" then
    s.know[seat] = { s.deck[1], s.deck[2], s.deck[3] }
    event(s, "scope", seat)
  elseif k == "mix" then
    forget(s)
    shuffle(s.deck)
    event(s, "mix", seat)
  elseif k == "duck" then
    s.owe = s.owe - 1
    if s.owe > 0 then s.turns = s.turns + 1 end
    event(s, "duck", seat)
  else
    s.push, s.owe = math.min(4, s.owe + 1), 0
    event(s, "push", seat, { to = next_seat(s, seat), count = s.push })
  end
  return s
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if a.boo then
    if is_in(s, seat) then return nil, "you are not a ghost yet" end
    if s.boo[seat] > s.time or s.phase == "over" then return nil, "too late" end
    s.boo[seat] = s.time + 12
    event(s, "boo", seat)
    return s
  end
  if not is_in(s, seat) then return nil, "you are out" end
  local d = s.d
  if a.pick ~= nil then
    if s.phase == "deal" then return nil, "the cards are still coming" end
    if type(a.pick) ~= "number" or not index_of(s.hands[seat], a.pick) then return nil, "you do not have that card" end
    s.pick[seat] = s.pick[seat] == a.pick and 0 or a.pick
  elseif a.play ~= nil or a.draw ~= nil then
    if s.phase ~= "play" or (a.play or a.draw) ~= s.step then return nil, "too late" end
    if seat ~= s.turn then return nil, "not your turn" end
    if s.busy > 0 or s.owe <= 0 then return nil, "too late" end
    if a.play ~= nil then
      local ok, why = play_card(s, seat, a)
      if not ok then return nil, why end
    else
      start_draw(s, seat, true)
    end
  elseif a.cut ~= nil or a.fake ~= nil then
    if s.phase ~= "burn" or d.seat ~= seat or (a.cut or a.fake) ~= d.id then return nil, "too late" end
    if a.cut ~= nil then
      if not find_kind(s, s.hands[seat], "snips") then return nil, "you have no snips" end
      cut(s)
    elseif s.fakes == 0 then return nil, "there is no fake bomb"
    elseif s.kind[d.card] == "dud" then poof(s, false)
    else boom(s) end
  elseif a.hide ~= nil then
    if s.phase ~= "hide" or d.seat ~= seat or a.id ~= d.id then return nil, "too late" end
    if a.hide ~= 0 and not (whole(a.hide, 1, #s.players) and is_in(s, a.hide) and a.hide ~= seat) then return nil, "pick somebody else" end
    hide(s, a.hide)
  else
    return nil, "unknown move"
  end
  s.idle[seat] = 0
  return s
end

function tick(s, ctx)
  if s.phase == "over" then return nil end
  s.time, s.t = s.time + 1, s.t + 1
  while s.fly[1] and s.time - s.fly[1].at > 7 do table.remove(s.fly, 1) end
  local d = s.d
  if s.phase == "deal" then
    if s.t == DEAL then
      -- One card to each in turn, like a real deal.
      for k = 1, HAND + 1 do
        for i = 1, #s.players do fly(s, { s.hands[i][k] }, 0, i) end
      end
      event(s, "deal", s.turn)
    elseif s.t >= GO then
      event(s, "turn", s.turn)
      go_on(s)
    end
  elseif s.phase == "play" then
    if s.busy > 0 then
      s.busy = s.busy - 1
      if s.busy == 0 and s.owe <= 0 then go_on(s) end
    else
      s.clock = s.clock - 1
      if s.clock <= 0 then
        s.idle[s.turn] = s.idle[s.turn] + 1
        start_draw(s, s.turn, true)
      end
    end
  elseif s.phase == "draw" then
    if s.t == d.hold then
      if is_bomb(s, d.card) then
        s.phase, s.t = "burn", 0
        d.full = sleeps(s, d.seat) and 12 or FUSE
        d.left = d.full
        event(s, "lit", d.seat)
      else
        event(s, "safe", d.seat, { odds = d.odds })
      end
    elseif s.t >= d.hold + OPEN then
      local hand = s.hands[d.seat]
      hand[#hand + 1] = d.card
      fly(s, { d.card }, 0, d.seat)
      finish_draw(s)
    end
  elseif s.phase == "burn" then
    d.left = d.left - 1
    if d.left <= 0 then
      if find_kind(s, s.hands[d.seat], "snips") then cut(s)
      elseif s.kind[d.card] == "dud" then poof(s, false)
      else boom(s) end
    end
  elseif s.phase == "snip" then
    if s.t >= SNIP then
      if s.kind[d.card] == "dud" then
        poof(s, true)
      else
        s.phase, s.t = "hide", 0
        d.full = sleeps(s, d.seat) and 6 or s.time >= HURRY and 16 or HIDE
        d.left = d.full
      end
    end
  elseif s.phase == "poof" then
    if s.t >= POOF then
      s.fakes = s.fakes - 1
      finish_draw(s)
    end
  elseif s.phase == "hide" then
    d.left = d.left - 1
    if d.left <= 0 then hide(s, 0) end
  elseif s.phase == "stash" then
    if s.t >= STASH then finish_draw(s) end
  elseif s.phase == "boom" then
    if s.t == SHOWN - 1 and count_in(s) == 1 then event(s, "won", next_seat(s, d.seat)) end
    if s.t >= BLAST then finish_draw(s) end
  end
  return s
end

-- Gone for good: out, with their cards and one bomb, so there is still one bomb
-- fewer than there are players.
function leave(s, uid, ctx)
  local seat = seat_of(s, uid)
  if seat == nil or s.out[seat] then return s end
  s.out[seat], s.hands[seat], s.pick[seat] = true, {}, 0
  local d = s.d
  local held = d ~= nil and d.seat == seat and s.phase ~= "stash"
  local real = held and s.kind[d.card] == "bomb"
  if held and s.kind[d.card] == "dud" then s.fakes = math.max(0, s.fakes - 1) end
  if held and not is_bomb(s, d.card) then table.insert(s.deck, 1, d.card) end
  forget(s)
  if not real then
    local at = {}
    for i, c in ipairs(s.deck) do
      if s.kind[c] == "bomb" then at[#at + 1] = i end
    end
    if #at > 0 then table.remove(s.deck, at[math.random(#at)]) end
  end
  event(s, "leave", seat)
  if held then finish_draw(s)
  elseif s.phase == "play" and (s.turn == seat or count_in(s) < 2) then go_on(s) end
  return s
end

-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.turns end

function outcome(s, ctx)
  if count_in(s) > 1 or (s.phase == "boom" and s.t < SHOWN) then return nil end
  local ranking = {}
  for i = 1, #s.players do
    if not s.out[i] then ranking[1] = s.players[i] end
  end
  if not ranking[1] then return { draw = true } end
  for k = #s.ko, 1, -1 do ranking[#ranking + 1] = s.players[s.ko[k]] end
  return { winner = ranking[1], ranking = ranking, message = "The last one alive wins" }
end

-- ═══ Cheats ═════════════════════════════════════════════════════════════════

-- The seat of who cheats. Ghosts may use the cheats that need no hands.
local function cheater(s, ctx, hands)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if s.phase == "deal" then return nil, "wait for the cards" end
  if count_in(s) < 2 then return nil, "it is over" end
  if hands and s.out[seat] then return nil, "a ghost has no hands" end
  return seat
end

-- Whether the lit bomb, the card in the air or the turn is still this seat's to hand on.
local function can_pass(s, seat)
  if s.phase == "play" then return s.turn == seat and s.owe > 0 end
  return s.d ~= nil and s.d.seat == seat and (s.phase == "burn" or s.phase == "draw" and s.t < s.d.hold)
end

local function can_hit(s, name, by, seat)
  if s.phase == "deal" or not is_in(s, seat) or seat == by or s.out[by] and name ~= "rig" then return false end
  if name == "rig" then return find_kind(s, s.deck, "bomb") ~= nil end
  if name == "pass" then return can_pass(s, by) end
  if name == "nab" then return #s.hands[seat] > 0 end
  if name == "swap" then return #s.hands[seat] + #s.hands[by] > 0 end
  return true
end

local function victim(s, a, ctx, name)
  local seat, why = cheater(s, ctx, name ~= "rig")
  if seat == nil then return nil, why end
  if not whole(a.seat, 1, #s.players) or a.seat == seat then return nil, "pick somebody else" end
  if not is_in(s, a.seat) then return nil, "they are out" end
  if name == "rig" and not find_kind(s, s.deck, "bomb") then return nil, "no bomb in the deck now" end
  if name == "pass" and not can_pass(s, seat) then return nil, "wait until you have to draw" end
  if not can_hit(s, name, seat, a.seat) then return nil, "they have no cards" end
  return seat, a.seat
end

-- Snips that arrive while your fuse burns: time to use them.
local function saved(s, seat)
  if s.phase == "burn" and s.d.seat == seat and find_kind(s, s.hands[seat], "snips") then
    s.d.left = math.max(s.d.left, SAVED)
  end
end

function cheat_peek(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if #s.deck == 0 then return nil, "the deck is empty" end
  if s.know[seat][1] then return nil, "you know the next card" end
  s.know[seat] = { s.deck[1] }
  event(s, "peek", seat)
  return s, { hit = {} }
end

function cheat_dud(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if s.fakes >= 2 then return nil, "two fakes are in already" end
  if #s.kind >= #s.tag then return nil, "no more fakes" end
  s.kind[#s.kind + 1] = "dud"
  s.fakes = s.fakes + 1
  -- Somebody draws it soon, but not me with the cards I still have to draw.
  local mine = s.turn == seat and not s.out[seat] and s.phase == "play" and s.owe or 0
  slip_secretly(s, #s.kind, mine + math.random(math.max(1, count_in(s) - 1)), seat)
  event(s, "dud", seat)
  return s, { hit = {} }
end

function cheat_rig(s, a, ctx)
  local seat, to = victim(s, a, ctx, "rig")
  if seat == nil then return nil, to end
  local at
  for i, c in ipairs(s.deck) do
    if s.kind[c] == "bomb" then at = i end              -- the deepest one
  end
  slip_secretly(s, s.deck[at], slot_of(s, to), seat, at)
  event(s, "rig", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_swap(s, a, ctx)
  local seat, to = victim(s, a, ctx, "swap")
  if seat == nil then return nil, to end
  s.hands[seat], s.hands[to] = s.hands[to], s.hands[seat]
  s.pick[seat], s.pick[to] = 0, 0
  fly(s, s.hands[seat], to, seat)
  fly(s, s.hands[to], seat, to)
  saved(s, seat)
  saved(s, to)
  event(s, "swap", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_nab(s, a, ctx)
  local seat, to = victim(s, a, ctx, "nab")
  if seat == nil then return nil, to end
  local i = find_kind(s, s.hands[to], "snips")
  local card = s.hands[to][i or math.random(#s.hands[to])]
  hand_over(s, to, seat, card)
  fly(s, { card }, to, seat)
  saved(s, seat)
  event(s, "nab", seat, { hot = s.phase == "burn", to = to, got = i ~= nil })
  return s, { hit = { s.players[to] } }
end

function cheat_pass(s, a, ctx)
  local seat, to = victim(s, a, ctx, "pass")
  if seat == nil then return nil, to end
  local d = s.d
  if s.phase == "play" then
    start_draw(s, to, true)
  elseif s.phase == "draw" then
    d.seat, s.t = to, math.min(s.t, d.hold - 3)
  else
    d.seat, d.full, d.left, d.tossed = to, HOT, HOT, s.time
    s.step = s.step + 1
    d.id = s.step
  end
  event(s, "pass", seat, { to = to, lit = s.phase == "burn" })
  return s, { hit = { s.players[to] } }
end

function cheat_roulette(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if s.wheel > 0 or #s.queue > 0 then return nil, "one at a time" end
  local hit = {}
  for i = 1, #s.players do
    if i ~= seat and not s.out[i] then hit[#hit + 1] = s.players[i] end
  end
  s.wheel = seat
  event(s, "roulette", seat)
  if s.phase == "play" then go_on(s) end
  return s, { hit = hit }
end

-- ═══ The screen ═════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { ink = "#121212", cell = "#33102A", dim = "#4A1A3C", back = "#C77BA8", page = "#1C0A17", none = "#00000000",
            mint = "#98D8C8", coral = "#FF6B6B", sky = "#4FC3F7", yellow = "#FFD93D", white = "#FFFFFF",
            fire = "#FF7A2A", violet = "#B388FF" }
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E", "#FFA07A", "#B388FF" }
local BACK_SIGN = "auto_awesome_rounded"

-- The faces, the table, and below them my hand on a dark strip. The players,
-- the banner and the big buttons are parts of the app around it. Words that must
-- stay under other things are the `text` of a piece; a `child` is always on top.
local COLS, ROWS, MID = 12, 13, 6.5
local HAND_TOP = 9.1
local DECK = { x = 6.6, y = 4.75, w = 2.6, h = 3.6 }
local PILE = { x = 10.7, y = 4.75, w = 2.4, h = 3.4 }
local STAGE = { x = 6.5, y = 4.2, w = 4.2, h = 5.8 }
local ME = { x = 2.05, y = 7.85 }
local STAND, CALL = 8.9, 12.2        -- in the big scenes: who stands in the middle, and the words below

local LOOK = {
  snips = { "SNIPS", "content_cut_rounded", "#98D8C8" },
  scope = { "SCOPE", "visibility_rounded", "#4FC3F7" },
  duck  = { "DUCK", "keyboard_double_arrow_down_rounded", "#FFD93D" },
  push  = { "PUSH", "double_arrow_rounded", "#FFA07A" },
  mix   = { "MIX", "shuffle_rounded", "#B388FF" },
  grab  = { "GRAB", "back_hand_rounded", "#FF0099" },
  rat   = { "RAT", "pest_control_rodent_rounded", "#C77BA8" },
  dodo  = { "DODO", "flutter_dash_rounded", "#C77BA8" },
  hare  = { "HARE", "cruelty_free_rounded", "#C77BA8" },
  bomb  = { "BOMB", "local_fire_department_rounded", "#FF6B6B" },
  dud   = { "FAKE", "theater_comedy_rounded", "#B388FF" },
}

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
local function center(child) return { type = "center", child = child } end
local function gap(w) return { type = "sizedBox", width = w } end

local function name_of(s, ctx, me, seat)
  return seat == me and "YOU" or string.upper(ctx.names[s.players[seat]] or "PLAYER " .. seat)
end

-- Place and scale of a seat: the others along the top in turn order, me below.
local function seat_at(s, me, seat)
  if seat == me then return ME.x, ME.y, 0.95 end
  local n = #s.players - 1
  local k = (seat - me - 1) % #s.players + 1
  return MID + (k - (n + 1) / 2) * COLS / n, 1.55, n == 5 and 0.86 or n == 4 and 0.92 or 1
end

-- Where the cards of a seat are: up in the plates of the others, or my hand.
local function cards_at(s, me, seat)
  if seat == me then return MID, 11.3 end
  return (seat_at(s, me, seat)), -0.9
end

-- One player, drawn from circles. `o`: mood ("ok", "happy", "scared", "ko", "ghost"), look = { x, y }, hands,
-- turn, opacity, style, ms, z.
local function draw_player(items, id, x, y, k, color, o)
  local c, n = math.cos((o.turn or 0) * 2 * math.pi), math.sin((o.turn or 0) * 2 * math.pi)
  local function put(name, px, py, w, h, col, shape, more)
    local p = more or {}
    p.id, p.x, p.y = id .. name, x + (px * c - py * n) * k, y + (px * n + py * c) * k
    p.w, p.h, p.color, p.shape = w * k, h * k, col, shape
    p.rotate, p.opacity = (p.rotate or 0) + (o.turn or 0), o.opacity
    p.z, p.style, p.ms, p.enter, p.leave = o.z + (p.z or 0), o.style, o.ms or 320, "fade", "fade"
    items[#items + 1] = p
  end
  local mood = o.mood
  if mood == "ghost" then color, o.edge = C.back, color end      -- a pale shade, its edge still says who
  local ko, big = mood == "ko", mood == "scared" and 1.25 or 1
  put("b", 0, 0, 2, 2, ko and C.dim or color, "circle", { bump = o.bump, edge = o.edge or C.ink, border = 0.045 })
  for i = -1, 1, 2 do
    local e = i < 0 and "l" or "r"
    if ko then
      put("x" .. e, i * 0.42, -0.2, 1.15, 1.15, C.white, "none", { text = "X", z = 0.1 })
    else
      put("e" .. e, i * 0.4, -0.2, 0.62 * big, (o.blink and 0.1 or 0.7) * big, C.white, "circle", { z = 0.1 })
      put("p" .. e, i * 0.4 + o.look[1] * 0.14, -0.2 + o.look[2] * 0.16, 0.3 / big, o.blink and 0.05 or 0.32 / big, C.ink, "circle", { z = 0.2 })
    end
  end
  if mood == "ok" then put("m", 0, 0.42, 0.6, 0.14, C.ink, "box", { z = 0.1, radius = 0.5 })
  elseif mood == "happy" then put("m", 0, 0.42, 0.95, 0.42, C.white, "box", { z = 0.1, radius = 0.45, edge = C.ink, border = 0.12 })
  else put("m", 0, 0.5, 0.42, ko and 0.3 or 0.52, C.ink, "circle", { z = 0.1 }) end
  if o.hands then
    for i = 1, 3, 2 do
      put(i == 1 and "h" or "j", o.hands[i], o.hands[i + 1], 0.66, 0.66, color, "circle", { z = 6, edge = C.ink, border = 0.09 })
    end
  end
end

-- The bomb: ball, neck, fuse (1 = whole, 0 = burned down), spark, face.
local BALL = { C.ink, "#4B3020", "#994919", "#FF7A2A" }
local function draw_bomb(items, x, y, size, z, o)
  local function put(name, px, py, w, h, color, shape, more)
    local p = more or {}
    p.id, p.x, p.y, p.w, p.h, p.color, p.shape = "bomb" .. name, x + px * size, y + py * size, w * size, h * size, color, shape
    p.z, p.ms, p.enter, p.leave, p.arc = z + (p.z or 0), o.ms or 240, p.enter or "pop", "shrink", o.arc
    items[#items + 1] = p
  end
  local hot = o.hot
  put("n", 0.3, -0.42, 0.3, 0.26, C.ink, "box", { rotate = 0.1, z = -0.2, edge = C.white, border = 0.14 })
  if o.fuse > 0 then put("f", 0.4, -0.5 - 0.2 * o.fuse, 0.09, 0.08 + 0.46 * o.fuse, "#FFD0BC", "box", { rotate = 0.08, z = -0.3 }) end
  put("", 0, 0, 1, 1, o.beat and (hot == 4 and C.coral or hot == 3 and C.fire) or BALL[hot], "circle", { edge = C.white, border = 0.045 })
  if o.lit then
    put("s", 0.44, -0.56 - 0.42 * o.fuse, 0.4, 0.4, C.yellow, "star", { spin = 0.8, edge = C.fire, border = 0.12, z = 0.3 })
  end
  local ink = hot == 4 and C.ink or "#FFBC94"
  local tilt = o.lit and 0.07 or 0
  put("l", -0.17, -0.04, 0.24, 0.12, ink, "box", { rotate = tilt, z = 0.2, radius = 0.4 })
  put("r", 0.17, -0.04, 0.24, 0.12, ink, "box", { rotate = -tilt, z = 0.2, radius = 0.4 })
  put("m", 0, 0.2, o.lit and 0.3 or 0.14, o.lit and 0.07 or 0.12, ink, "box", { z = 0.2, radius = 0.5 })
end

-- A card with a face, like the cheats: white, its sign in ink on a tile of its
-- colour, its name below. One that cannot be played is dark. The parts travel together.
local function draw_face(items, id, look, x, y, w, h, z, o)
  local function put(part, t)
    t.id, t.y, t.x = id .. part, t.y or y, x
    if o.rotate then t.x, t.y = x - (t.y - y) * math.sin(o.rotate * 2 * math.pi), y + (t.y - y) * math.cos(o.rotate * 2 * math.pi) end
    t.z, t.ms, t.delay, t.arc, t.rotate, t.leave = z + (t.z or 0), o.ms, o.delay, o.arc, o.rotate, o.leave or "none"
    if o.from then t.from = { x = o.from.x, y = o.from.y + (t.y - y) } end
    items[#items + 1] = t
  end
  put("", { w = w, h = h, shape = "box", radius = 0.1, color = o.dim and C.dim or C.white, edge = o.up and C.yellow or C.ink, border = o.up and 0.08 or 0.045,
            change = (o.turned or o.from) and "flip" or "fade", pulse = o.pulse })
  -- A card that turns over shows its sign only from the middle of the turn on.
  local late = o.turned and "pop" or "none"
  if o.turned then o.delay = (o.delay or 0) + 190 end
  local tile = math.min(w * 0.76, h * 0.56)
  put("p", { w = w * 0.76, h = tile, y = y - h * 0.44 + tile / 2 + w * 0.04, shape = "box", radius = 0.14, color = o.dim and C.cell or look[3], icon = look[2],
             ink = o.dim and look[3] or C.ink, z = 0.003, enter = late, pulse = o.pulse })
  put("t", { size = w * 0.185 * #look[1], y = y + h * 0.32, shape = "none", text = look[1], ink = o.dim and C.white or C.ink, z = 0.004, enter = late, pulse = o.pulse })
end

local function draw_back(items, id, x, y, w, h, z, o)
  o.id, o.x, o.y, o.w, o.h, o.z = id, x, y, w, h, z
  o.shape, o.radius, o.color, o.edge, o.border, o.change = "box", 0.1, C.back, C.ink, 0.045, "flip"
  o.leave = o.leave or "none"
  items[#items + 1] = o
end

-- My hand in stacks of the same card.
local function stacks(s, seat)
  local list = {}
  for _, kind in ipairs(ORDER) do
    local cards = {}
    for _, c in ipairs(s.hands[seat]) do
      if s.kind[c] == kind then cards[#cards + 1] = c end
    end
    if #cards > 0 then list[#list + 1] = { kind = kind, cards = cards } end
  end
  return list
end

-- Stack k of n: x, y, w, h.
local function stack_at(k, n)
  if n <= 5 then
    local step = n <= 4 and 2.75 or 2.4
    return MID + (k - (n + 1) / 2) * step, 11.5, step * 0.9, step * 0.9 * 1.4
  end
  local per = (n + 1) // 2
  local row = (k - 1) // per
  local here = row == 0 and per or n - per
  return MID + ((k - 1) % per - (here - 1) / 2) * 2.4, 10.4 + row * 2.1, 2.1, 1.98
end

local function hint_of(s, me, card)
  local k = s.kind[card]
  if k == "snips" then return "They save you: they cut the fuse of a bomb" end
  if k == "scope" then return "See the next 3 cards of the deck" end
  if k == "duck" then return "Skip one draw" end
  if k == "push" then return "Do not draw. The next player draws " .. math.min(4, (s.turn == me and s.owe or 1) + 1) end
  if k == "mix" then return "Shuffle the deck" end
  local how, why = usable(s, me, card)
  if why == "nobody has a card to take" then return "Nobody has a card you could take" end
  if k == "grab" then return "Take a card: tap a player" end
  if how then return "Twins! Take 2 cards: tap a player" end
  return "Useless alone. Two of them rob a player"
end

local function effects_of(s, ctx, me, e, list)
  local n = 0
  local function fx(t)
    n = n + 1
    if t.fx == "text" then                            -- words stay on the board
      local half = 0.21 * #t.text * t.size
      t.at = { x = half > 5.5 and MID or math.max(0.5 + half, math.min(COLS + 0.5 - half, t.at.x)), y = t.at.y }
    end
    t.id = "e" .. e.id .. "." .. n
    list[#list + 1] = t
  end
  local low = (s.phase == "play" or s.phase == "deal" or s.phase == "over") and 8 or CALL
  local x, y = seat_at(s, me, e.seat)
  if s.phase == "burn" and s.d.seat == e.seat and e.kind ~= "pass" then x, y = MID, STAND end
  local at, mine = { x = x, y = y }, e.seat == me
  local to, for_me
  if e.to then
    local u, v = seat_at(s, me, e.to)
    if s.phase == "burn" and s.d.seat == e.to and e.kind ~= "pass" then u, v = MID, STAND end
    to, for_me = { x = u, y = v }, e.to == me
  end
  local deck, stage, pile = { x = DECK.x, y = DECK.y }, { x = STAGE.x, y = STAGE.y }, { x = PILE.x, y = PILE.y }
  local color = SEAT[e.seat]
  local k = e.kind
  local function played()                             -- a card slaps on the pile
    fx({ sound = "whoosh" })
    fx({ fx = "shockwave", at = pile, size = 2, color = color, delay = 330, sound = "place", buzz = "medium" })
  end
  if k == "deal" then
    for i = 0, 5 do fx({ sound = "whoosh", delay = i * 190 }) end
  elseif k == "turn" then
    if mine then
      fx({ fx = "shockwave", at = at, size = 5, color = C.mint, sound = "go", buzz = "medium" })
      fx({ fx = "text", text = s.owe > 1 and "DRAW " .. s.owe .. "!" or "YOUR TURN!", at = { x = MID, y = low }, size = 2, color = s.owe > 1 and C.coral or C.mint, ms = 900 })
    else
      fx({ fx = "shockwave", at = at, size = 2.4, color = color, sound = "tap" })
      if s.turn == e.seat and s.owe > 1 then fx({ fx = "text", text = "DRAWS " .. s.owe .. "!", at = at, size = 1.5, color = C.coral, ms = 900 }) end
    end
  elseif k == "draw" then
    fx({ sound = "whoosh", buzz = mine and "medium" or false })
    fx({ fx = "shockwave", at = deck, size = 2.5, color = color })
  elseif k == "safe" then
    fx({ fx = "burst", at = stage, size = 4, color = C.mint, delay = 200, sound = "pop", buzz = mine and "medium" or false })
    fx({ fx = "shockwave", at = stage, size = 5, color = C.mint, delay = 200 })
    fx({ fx = "text", text = e.odds >= 45 and "WHAT LUCK!" or e.odds >= 25 and "PHEW!" or "SAFE", at = { x = MID, y = CALL }, size = e.odds >= 25 and 2.4 or 1.8, color = C.mint, ms = 640, delay = 230, sound = "coin" })
    if e.odds >= 45 then fx({ fx = "confetti", at = stage, count = 50, delay = 230 }) end
  elseif k == "lit" then
    fx({ fx = "flash", color = C.coral, power = 1 })
    fx({ fx = "hit", at = stage, size = 5, power = 1.4, color = C.fire, sound = "hit", buzz = "heavy" })
    fx({ fx = "shake", power = 1.3 })
    fx({ fx = "fire", at = { sprite = "bombs" }, size = 2, ms = 1500, delay = 200 })
    fx({ fx = "shockwave", at = stage, size = 9, color = C.coral, delay = 120 })
  elseif k == "snip" then
    local tip = { x = STAGE.x + 1.8, y = STAGE.y - 1.6 }
    fx({ fx = "slash", at = tip, size = 4, color = C.white, angle = 0.05, delay = 430, sound = "slash", buzz = "heavy" })
    fx({ fx = "sparks", at = tip, size = 3, count = 40, color = C.yellow, delay = 450 })
    fx({ fx = "smoke", at = tip, size = 2.5, delay = 520 })
    fx({ fx = "kick", angle = 0.5, power = 1, delay = 430 })
    if e.late then
      fx({ fx = "slow", ms = 400, delay = 470 })
      fx({ fx = "flash", color = C.yellow, power = 0.8, delay = 450 })
      fx({ fx = "text", text = "LAST SECOND!", at = { x = MID, y = CALL }, size = 2.1, color = C.yellow, ms = 1100, delay = 480, sound = "win" })
    else
      fx({ fx = "text", text = "SNIP!", at = { x = MID, y = CALL }, size = 3, color = C.mint, ms = 900, delay = 460, sound = "coin" })
    end
  elseif k == "poof" then
    fx({ fx = "confetti", at = stage, count = 60, sound = "pop", buzz = "medium" })
    fx({ fx = "smoke", at = stage, size = 4 })
    fx({ fx = "text", text = "IT WAS A FAKE!", at = { x = MID, y = 1.5 }, size = 2, color = C.violet, ms = 1300 })
    if e.wasted then fx({ fx = "text", text = "SNIPS WASTED", at = { x = MID, y = CALL }, size = 1.5, color = C.coral, ms = 1000, delay = 400 }) end
  elseif k == "hide" then
    fx({ fx = "shockwave", at = deck, size = 4, color = C.coral, delay = 420, sound = "place", buzz = "medium" })
    fx({ fx = "smoke", at = deck, size = 2.5, delay = 420 })
  elseif k == "boom" then
    fx({ fx = "explode", at = stage, size = 9, power = 2, count = 60, sound = "explode", buzz = "heavy" })
    fx({ fx = "flash", color = "#FFEC9E", power = 1 })
    fx({ fx = "shake", power = mine and 2 or 1.5 })
    fx({ fx = "shockwave", at = stage, size = 11, color = C.fire, delay = 120 })
    fx({ fx = "shockwave", at = stage, size = 8, color = C.white, delay = 260 })
    fx({ fx = "fire", at = stage, size = 5, ms = 1200, delay = 200, sound = false })
    fx({ fx = "smoke", at = stage, size = 6, delay = 450 })
    fx({ fx = "text", text = "BOOM!", at = { x = MID, y = 4 }, size = 4.4, color = C.yellow, ms = 1100, delay = 150 })
    fx({ sound = "lose", delay = 1250 })
  elseif k == "won" then
    fx({ fx = "confetti", at = { x = MID, y = 5.5 }, count = 100, sound = "go" })
    fx({ fx = "shockwave", at = { x = MID, y = 5 }, color = C.yellow, size = 7 })
  elseif k == "scope" then
    played()
    fx({ fx = "beam", at = at, to = deck, color = C.sky, ms = 500, delay = 350, sound = "zap" })
    fx({ fx = "glow", at = deck, color = C.sky, size = 5, ms = 700, delay = 400 })
  elseif k == "duck" then
    played()
    fx({ fx = "text", text = "DUCKED!", at = mine and { x = MID, y = low } or at, size = mine and 2 or 1.5, color = C.yellow, ms = 900, delay = 250 })
  elseif k == "push" then
    played()
    fx({ fx = "beam", at = at, to = to, color = C.fire, ms = 450, delay = 350, sound = "whoosh" })
    fx({ fx = "hit", at = to, size = 2.4, color = C.fire, delay = 450, buzz = for_me and "heavy" or false })
  elseif k == "mix" then
    played()
    for i = 0, 2 do fx({ sound = "whoosh", delay = 350 + i * 170 }) end
    fx({ fx = "shockwave", at = deck, size = 4, color = C.violet, delay = 380 })
    fx({ fx = "sparks", at = deck, size = 3, count = 30, color = C.violet, delay = 500 })
  elseif k == "rob" then
    played()
    fx({ fx = "slash", at = to, size = 2.4, color = C.white, delay = 200, sound = "steal", buzz = for_me and "heavy" or false })
    fx({ fx = "text", text = "LOST " .. e.count .. "!", at = for_me and { x = MID, y = low } or to, size = for_me and 2 or 1.4, color = C.coral, ms = 900, delay = 250 })
  elseif k == "leave" then
    fx({ fx = "smoke", at = at, size = 2.5, sound = "whoosh" })
  elseif k == "boo" then
    fx({ fx = "text", text = "BOO!", at = at, size = 1.8, color = C.white, ms = 800, sound = mine and "whoosh" or false })
    fx({ fx = "smoke", at = at, size = 1.5 })
    fx({ fx = "shake", power = 0.25 })
  elseif k == "peek" then
    if mine then
      fx({ fx = "beam", at = at, to = deck, color = C.sky, ms = 500, sound = "zap" })
      fx({ fx = "glow", at = deck, color = C.sky, size = 5, ms = 800 })
    end
  elseif k == "dud" and mine then
    fx({ fx = "smoke", at = deck, size = 3, sound = "steal" })
    fx({ fx = "sparks", at = deck, size = 3, count = 24, color = C.violet })
  elseif k == "rig" and mine then
    fx({ fx = "lightning", at = deck, to = to, color = C.coral, ms = 600, buzz = "medium" })
    fx({ fx = "text", text = "RIGGED!", at = to, size = 1.4, color = C.coral, ms = 1100, delay = 150 })
    fx({ fx = "shockwave", at = deck, size = 4, color = C.coral, delay = 80 })
  elseif k == "swap" then
    fx({ fx = "lightning", at = at, to = to, color = C.violet, ms = 400, sound = "steal" })
    for _, p in ipairs({ at, to }) do fx({ fx = "shockwave", at = p, size = 3, color = C.violet, delay = 350 }) end
    if mine or for_me then fx({ fx = "text", text = "SWAPPED!", at = { x = MID, y = low }, size = 2, color = C.violet, ms = 900, delay = 200 }) end
  elseif k == "nab" then
    fx({ fx = "slash", at = to, size = 3, color = C.mint, sound = "slash", buzz = for_me and "heavy" or "medium" })
    fx({ fx = "hit", at = to, size = 2, color = C.mint, delay = 100 })
    if mine or for_me then
      -- Under a burning fuse the CUT! button that pops up says it, and must stay free.
      if not (mine and e.got and e.hot) then fx({ fx = "text", text = e.got and (mine and "GOT THE SNIPS!" or "SNIPS GONE!") or "NO SNIPS THERE", at = { x = MID, y = e.hot and CALL or low }, size = 1.8, color = mine and e.got and C.mint or C.coral, ms = 1200, delay = 250 }) end
    end
  elseif k == "pass" then
    fx({ fx = "lightning", at = at, to = to, color = C.fire, ms = 400, sound = "whoosh" })
    fx({ fx = "kick", angle = 0.75, power = 1.2 })
    if e.lit then fx({ fx = "hit", at = to, size = 3, color = C.fire, delay = 260, sound = "hit", buzz = for_me and "heavy" or "medium" })
    else fx({ fx = "text", text = for_me and "YOU DRAW!" or "THEY DRAW!", at = { x = MID, y = CALL }, size = 2.4, color = C.fire, ms = 900, delay = 100 }) end
  elseif k == "roulette" then
    fx({ fx = "flash", color = C.violet, power = 1 })
    fx({ fx = "shockwave", at = deck, size = 11, color = C.violet })
    fx({ fx = "shake", power = 1.6 })
    fx({ fx = "confetti", at = deck, count = 60 })
    fx({ fx = "text", text = "EVERYBODY DRAWS!", at = { x = MID, y = low }, size = 1.8, color = C.yellow, ms = 1200, delay = 60, sound = "explode", buzz = "heavy" })
  end
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s, ctx)
  local me = seat_of(s, ctx.me) or 1
  local ghost = s.out[me]
  local arming = not result and ctx.arming or nil
  local d, phase = s.d, s.phase
  local blink = s.time % 2 == 0
  local items, taps, list = {}, {}, {}
  local function add(t) items[#items + 1] = t end
  local function tap(x, y, w, h, data) taps[#taps + 1] = { x = x, y = y, w = w, h = h, onTap = { actionType = "move", data = data } } end
  -- Big words that other things can cover. `size` is the height of the letters in cells.
  local function word(id, data, x, y, size, color, z, more)
    local t = more or {}
    t.id, t.text, t.x, t.y, t.z, t.color, t.shape = id, data, x, y, z, color, "none"
    t.size, t.enter = math.max(2 * size, #data * 0.9 * size), t.enter or "fade"
    add(t)
  end

  local stage = not result and (phase == "draw" or phase == "burn" or phase == "snip" or phase == "poof" or phase == "boom" and s.t < 4)
  local my_turn = not result and phase == "play" and s.turn == me and s.owe > 0
  local my_bomb = not result and d ~= nil and d.seat == me
  local hiding = phase == "hide" and my_bomb
  local card = s.pick[me]
  local how = card ~= 0 and usable(s, me, card)
  local robbing = my_turn and not arming and how == "seat" and s.busy == 0
  -- A lit bomb on its way to somebody: they catch it in their seat, then step forward.
  local flying = phase == "burn" and d.tossed ~= nil and s.time - d.tossed < 2
  local hot = d and d.full > 0 and (d.left * 4 > d.full * 3 and 1 or d.left * 2 > d.full and 2 or d.left * 4 > d.full and 3 or 4) or 1

  -- ── the table ──
  local bombs, left = bombs_in(s), #s.deck
  -- A fake of somebody else does not count: one more card would give it away.
  for _, c in ipairs(s.deck) do
    if s.kind[c] == "dud" and s.mine[me] ~= c then bombs, left = bombs - 1, math.max(1, left - 1) end
  end
  local cards = left
  local odds = left > 0 and math.floor(bombs * 100 / left + 0.5) or 0
  local first = s.know[me][1]
  local mine_at = mine_in(s, me)
  local sure = first or mine_at == 1 and s.mine[me]
  if sure then odds = is_bomb(s, sure) and not (s.kind[sure] == "dud" and s.mine[me] == sure) and 100 or 0 end
  local heat = odds < 15 and C.mint or odds < 30 and C.yellow or odds < 50 and C.fire or C.coral
  -- The table keeps its colour. A coral frame while somebody is to be picked.
  if arming and not stage then
    add({ id = "frame", x = MID, y = 4.7, w = 12, h = 8.2, z = 76, shape = "box", radius = 0.05, color = C.none, edge = C.coral, border = 0.015, enter = "fade", leave = "fade" })
  end

  -- ── the deck: as thick as it is full ──
  local bx = phase == "play" and s.log[1] and s.log[1].kind == "mix" and s.busy > 0 and (blink and 0.25 or -0.25) or 0
  if phase == "deal" and s.t < DEAL then left = 12 end
  local thick = math.min(9, (left + 2) // 3)
  if result then thick = 0 end
  for i = 1, thick do
    draw_back(items, "deck" .. i, DECK.x + (i % 2 == 0 and bx or -bx), DECK.y + (thick / 2 - i) * 0.1, DECK.w, DECK.h, 2 + i * 0.01,
      { ms = 160, enter = "none", leave = "fade" })
  end
  local top = DECK.y - thick / 2 * 0.1
  if thick > 0 then
  add({ id = "logo", x = DECK.x, y = top, size = 1.6, z = 2.2, shape = "none", icon = BACK_SIGN, ink = C.ink, enter = "none", ms = 160 })
  add({ id = "left", x = DECK.x + DECK.w / 2 - 0.15, y = top - DECK.h / 2 + 0.2, w = 1.5, h = 1.05, z = 2.3, shape = "box", radius = 0.3, color = C.white, edge = C.ink, border = 0.06,
        text = tostring(cards), ink = C.ink, enter = "none", bump = cards, ms = 160 })
  end

  -- ── how likely the next card is a bomb ──
  local done = result ~= nil or phase == "over"
  if not stage and not done then
    -- A card filled in the colour of the danger.
    add({ id = "risk", x = 2.45, y = DECK.y, w = 3.7, h = 3.6, z = 2.9, shape = "box", radius = 0.1, color = heat, edge = C.ink, border = 0.03, enter = "none" })
    word("oddsa", "NEXT CARD", 2.45, 3.6, 0.36, C.ink, 3)
    word("odds", odds .. "%", 2.45, 4.6, odds == 100 and 0.98 or 1.2, C.ink, 3, { bump = odds, pulse = odds >= 50 or nil })
    add({ id = "barb", x = 2.45, y = 5.42, w = 3.1, h = 0.36, z = 3, shape = "box", radius = 0.5, color = C.ink, enter = "none" })
    add({ id = "bar", x = 0.9 + 1.55 * math.max(0.12, odds / 100), y = 5.42, w = 3.1 * math.max(0.12, odds / 100), h = 0.36, z = 3.1, shape = "box", radius = 0.5, color = C.white, edge = C.ink, border = 0.16, enter = "none" })
    word("oddsb", sure and (odds > 0 and "BOMB!" or "SAFE!") or bombs == 1 and "1 BOMB" or bombs .. " BOMBS", 2.45, 6, 0.46, C.ink, 3)
  end

  -- ── what I know of the deck ──
  if not stage and not result then
    for i = #s.know[me], 1, -1 do
      local look = LOOK[s.kind[s.know[me][i]] == "dud" and s.mine[me] ~= s.know[me][i] and "bomb" or s.kind[s.know[me][i]]]
      draw_face(items, "know" .. s.tag[s.know[me][i]], look, DECK.x + (#s.know[me] == 1 and 0 or (i - 2) * 1.35), 5.75, 1.6, 2.2, 4 - i * 0.1,
        { from = { x = DECK.x, y = DECK.y }, ms = 350, delay = i * 60, leave = "fade", dim = i > 1 })
    end
  end
  if mine_at and not stage then
    local fake = s.kind[s.mine[me]] == "dud"
    add({ id = "tag", x = DECK.x, y = 6.65, w = 4.2, h = 0.76, z = 4.5, shape = "box", radius = 0.3, color = fake and C.violet or C.coral, edge = C.ink, border = 0.08, enter = "fade" })
    word("mine", (fake and "FAKE " or "BOMB ") .. (mine_at == 1 and "IS NEXT" or mine_at - 1 .. " DOWN"), DECK.x, 6.65, 0.36, C.ink, 4.6)
  end

  -- ── the pile ──
  if not result then add({ id = "slot", x = PILE.x, y = PILE.y, w = PILE.w, h = PILE.h, z = 0.5, shape = "box", radius = 0.1, color = C.cell, enter = "none" }) end
  local on_top = s.pile[#s.pile]
  for i, p in ipairs(result and {} or s.pile) do
    local t = s.tag[p.c]
    local fx, fy = cards_at(s, me, p.from)
    draw_face(items, "c" .. t, LOOK[s.kind[p.c]], PILE.x + (t % 5 - 2) * 0.06, PILE.y + (t % 3 - 1) * 0.08, PILE.w, PILE.h, p == on_top and s.busy > 0 and 30 or 5 + i * 0.01,
      { from = { x = fx, y = fy }, ms = 420, arc = 1.2, rotate = (t % 9 - 4) * 0.009 })
  end

  -- ── cards on their way between players ──
  -- One that was passed on at once has two flights: only the newest is drawn.
  local coming, lifted, newest = {}, {}, {}
  for i, f in ipairs(s.fly) do newest[f.c] = i end
  for i, f in ipairs(s.fly) do
    local x, y = DECK.x, DECK.y
    if f.from ~= 0 then x, y = cards_at(s, me, f.from) end
    local wait = s.time - f.at < 2 and (i % 5) * 50 or nil
    coming[f.c] = { x = x, y = y, wait = phase ~= "deal" and wait or nil, later = phase == "deal" and s.time - f.at < (i - 1) * 5 // #s.fly }
    if newest[f.c] == i and f.to ~= me and index_of(s.hands[f.to], f.c) then
      local u, v = cards_at(s, me, f.to)
      draw_back(items, "c" .. s.tag[f.c], u, v, 0.03, 0.04, 58, { from = { x = x, y = y }, ms = 480, arc = 0.8, delay = phase == "deal" and i * 55 or wait, opacity = s.time - f.at >= 5 and 0 or 1 })
    end
  end

  -- ── my hand ──
  local groups = stacks(s, me)
  if card ~= 0 then lifted[card] = true end
  if card ~= 0 and CROOK[s.kind[card]] then
    local twin = find_kind(s, s.hands[me], s.kind[card], card)
    if twin then lifted[twin] = true end
  end
  if phase == "deal" and s.t < DEAL then groups = {} end
  for g, stack in ipairs(groups) do
    local x, y, w, h = stack_at(g, #groups)
    local n = #stack.cards
    local use = usable(s, me, stack.cards[1])
    local up = false
    for i, c in ipairs(stack.cards) do
      up = up or lifted[c]
      local off = (n - i) * math.min(0.16, 0.4 / n)
      local from = coming[c]
      if not (from and from.later) then draw_face(items, "c" .. s.tag[c], LOOK[stack.kind], x + off, y - off - (lifted[c] and 0.45 or 0), w, h, 20 + g + i * 0.01 + (lifted[c] and 0.5 or 0),
        { from = from or { x = MID, y = 20 }, ms = from and 480 or 260, arc = from and 0.8 or nil, delay = from and from.wait, 
          up = lifted[c], dim = my_turn and not use and not lifted[c] }) else n = 0 end
    end
    if n > 1 then
      add({ id = "n" .. stack.kind, x = x + w / 2 - 0.1, y = y - h / 2 - (up and 0.45 or 0) + 0.2, size = 1.1, z = 30.5, shape = "circle", color = use and CROOK[stack.kind] and C.yellow or C.white,
            edge = C.ink, border = 0.08, text = "x" .. n, ink = C.ink, bump = n })
    end
    if not result and not arming and not stage and phase ~= "deal" then
      local pick = stack.cards[#stack.cards]
      for _, c in ipairs(stack.cards) do
        if c == card then pick = c end
      end
      tap(x, y, w + 0.3, h + 0.3, { pick = pick })
    end
  end
  if #groups == 0 and not ghost and phase ~= "deal" then word("empty", "NO CARDS", MID, 11.3, 0.7, C.white, 3) end

  -- ── the veil: it gets dark while somebody draws. A burning bomb lights up its edge ──
  local burning = stage and phase == "burn"
  add({ id = "veil", x = MID, y = 7, w = 12.6, h = 13.4, z = 60, shape = "box", radius = 0, color = C.page, opacity = stage and 1 or 0, enter = "none" })
  if burning then
    add({ id = "alarm", x = MID, y = 7, w = 12.2, h = 13, z = 61, shape = "box", radius = 0.05, color = C.none, border = 0.02,
          edge = hot >= 3 and (blink and C.coral or "#994040") or "#994919", enter = "fade", leave = "fade" })
  end

  -- ── everybody ──
  local plates = {}
  for seat = 1, #s.players do
    local x, y, k = seat_at(s, me, seat)
    local out, color = s.out[seat], SEAT[seat]
    local champion = false
    local on_stage = stage and d.seat == seat and not flying
    local turn = not result and phase ~= "deal" and s.turn == seat and not out
    local aim = arming and can_hit(s, arming, me, seat)
    local pick = (robbing and robbable(s, seat, me)) or (hiding and not arming and seat ~= me and not out)
    local data = aim and { seat = seat } or pick and (hiding and { hide = seat, id = d.id } or { play = s.step, seat = seat }) or nil
    local o = { mood = out and "ghost" or "ok", z = seat == me and 32 or 40, look = { 0, 0 }, opacity = 1, blink = (s.time + seat * 7) % 17 == 0 }
    if flying and d.seat == seat then o.z = 64 end
    -- Everybody looks at the deck, or at the card in the air.
    local dx, dy = DECK.x - x, DECK.y - y
    local len = math.max(0.1, math.sqrt(dx * dx + dy * dy))
    o.look = { dx / len, dy / len }
    if stage and not out then o.mood = phase == "burn" and "scared" or phase == "poof" and "happy" or "ok" end
    if result and result.winner == s.players[seat] or phase == "over" and not out then
      o.mood, o.z, o.hands, champion = "happy", 66, { -1.15, -0.55, 1.15, -0.55 }, true
      x, y, k = MID, 6, 1.7
      add({ id = "cup", x = x, y = y - 1.42 * k, size = 1.5 * k, z = 75, icon = "emoji_events_rounded", color = C.yellow, pulse = true })
    end
    if s.boo[seat] - s.time > 8 then o.bump = s.boo[seat] end
    if seat == me then
      if not ghost and not champion then o.hands = { -1.0, 0.5, 1.0, 0.5 } end
    end
    -- The plate of the app: name and cards.
    if seat ~= me then
      local n = phase == "deal" and s.t < DEAL and 0 or #s.hands[seat]
      plates[(seat - me - 1) % #s.players + 1] = { seat = seat, name = ctx.names[s.players[seat]] or "Player " .. seat, value = not out and tostring(n) or "", out = out, under = true,
        aim = (aim or pick) and true or nil, child = out and text(ctx.left and ctx.left[s.players[seat]] and "left" or "out", 16, C.white) or fan(n, #s.players),
        onTap = data and { actionType = "move", data = data } or nil }
    end
    if on_stage then
      -- In the middle with the card in both hands.
      local boom_ = phase == "boom"
      o.z, o.ms, o.opacity = 66, 260, 1
      o.look = { 0, -1 }
      o.mood = boom_ and "ko" or phase == "burn" and "scared" or (phase == "poof" or phase == "snip" and s.t >= 2 or phase == "draw" and s.t >= d.hold) and "happy" or "scared"
      o.blink = false
      o.hands = { -1.3, -0.85, 1.3, -0.85 }
      local shiver = phase == "burn" and (blink and 0.07 or -0.07) * hot or phase == "draw" and s.t < d.hold and (blink and 0.05 or -0.05) or 0
      if boom_ then
        o.hands = nil
        o.style = s.t > 0 and "flow" or nil
        o.ms = 250
        o.turn = s.t * 0.29
      end
      draw_player(items, "u" .. seat, MID + shiver, STAND - (boom_ and s.t * 0.8 or 0), 1.7 + (boom_ and s.t * 0.5 or 0), color, o)
    elseif phase == "boom" and d.seat == seat and s.t < 9 then
      -- Into the screen, then down and out of the picture.
      o.mood, o.z, o.opacity, o.style, o.ms, o.blink = "ko", 66, s.t >= 8 and 0 or 1, "flow", 250, false
      o.turn = 1 + (blink and 0.02 or -0.02)
      draw_player(items, "u" .. seat, MID, 6.2 + math.max(0, s.t - 4) ^ 2 * 0.6, 3.6, color, o)
    else
      if hiding and seat == me then o.look = { blink and -1 or 1, 0 } end
      if out then y = y + math.sin(s.time * 0.4 + seat) * 0.15 end
      if turn and seat ~= me then k = k * 1.08 end
      draw_player(items, "u" .. seat, x, y, k, color, o)
    end
    if aim or pick then
      if on_stage then x, y, k = MID, STAND, 1.7 end       -- they stand in the middle now
      -- In the big scenes the others are only up in their plates.
      if on_stage or not stage then
        add({ id = "ring" .. seat, x = x, y = y, size = 2.6 * k, z = o.z - 0.5, shape = "circle", color = C.cell, edge = C.coral, border = 0.08, pulse = true })
        if #s.players < 6 or not aim then add({ id = "hand" .. seat, x = x, y = y + 1.2 * k, size = 1.1, z = 69, icon = "touch_app_rounded", color = C.white, pulse = true }) end
        if on_stage then tap(MID, 6, 6, 9, data) else tap(x, y, math.min(3.6, COLS / (#s.players - 1)), 2.7, data) end
      end
    end
  end

  -- ── whose turn, over the table; or what is going on ──
  local small, big, sign, lit = "", "", "hourglass_top_rounded", false
  local who = name_of(s, ctx, me, d and d.seat or s.turn)
  if result then
    local best = result.winner and seat_of(s, result.winner)
    big, sign, lit = best and (best == me and "YOU WIN!" or name_of(s, ctx, me, best) .. " WINS!") or "NOBODY WINS", "flag_rounded", best == me
  elseif arming then
    big, small, sign, lit = "PICK A PLAYER", "Tap the red ones", "touch_app_rounded", true
  elseif phase == "deal" then
    big, small = "DEALING", "Draw a card. Hope it is not a bomb"
  elseif phase == "draw" then
    big = who .. (d.seat == me and " DRAW..." or " DRAWS...")
    small = s.t < d.hold and d.odds .. "% BOMB" or ""
  elseif phase == "burn" then
    local snips = d.seat == me and find_kind(s, s.hands[me], "snips")
    sign, lit = "local_fire_department_rounded", d.seat == me
    if d.tossed and s.time - d.tossed < 4 then big, small = "CATCH!", d.seat == me and "It is yours now" or who .. " has it now"
    elseif s.t < 4 then big, small = "BOMB!", d.seat == me and (snips and "Cut it!" or "You have no snips!") or who .. " drew it"
    elseif d.seat ~= me then big, small = who .. " HAS A BOMB!", ghost and "Look away" or "Cheat now, or watch"
    elseif snips then big, small = "CUT THE FUSE!", s.fakes > 0 and "Or is it the fake one?" or "Before somebody steals your snips"
    else big, small = "NO SNIPS!", "Nab them, swap hands or pass the bomb" end
  elseif phase == "boom" then
    big, sign = s.t < 9 and "BOOM!" or d.seat == me and "YOU ARE OUT!" or who .. " IS OUT!", "flag_rounded"
  elseif phase == "snip" then
    big, sign = who .. " CUT IT!", "content_cut_rounded"
  elseif phase == "poof" then
    big, sign = "PHEW!", "theater_comedy_rounded"
  elseif phase == "hide" or phase == "stash" then
    if d.seat == me and phase == "hide" then big, small, sign, lit = "WHO GETS THE BOMB?", "Tap a player. Nobody will know", "touch_app_rounded", true
    else big = who .. (d.seat == me and " HID THE BOMB" or phase == "hide" and " HIDES THE BOMB" or " HID THE BOMB") end
  elseif s.turn == me then
    big, sign, lit = "YOUR TURN", "touch_app_rounded", my_turn
    small = robbing and count_in(s) > 2 and "Tap the player you rob" or s.owe > 1 and "You must draw " .. s.owe .. " cards" or "Play cards, then draw one"
  else
    big = who .. "'S TURN"
    small = s.owe > 1 and "Must draw " .. s.owe .. " cards" or ""
  end

  -- ── the stage: the card, the bomb ──
  if stage and phase == "draw" then
    local open = s.t >= d.hold
    local wobble = open and 0 or (blink and 0.012 or -0.012) * (1 + s.t * 0.3)
    local from = { x = DECK.x, y = DECK.y }
    if open then
      local look = d.seat == me and LOOK[s.kind[d.card]] or { "SAFE", "check_rounded", C.mint }
      draw_face(items, "c" .. s.tag[d.card], look, STAGE.x, STAGE.y, STAGE.w, STAGE.h, 68, { ms = 420, turned = true })
    else
      draw_back(items, "c" .. s.tag[d.card], STAGE.x, STAGE.y, STAGE.w + (blink and 0.25 or 0), STAGE.h + (blink and 0.34 or 0), 68, { from = from, ms = 420, arc = 1.4, rotate = wobble, enter = "none" })
      if s.t >= 1 then
        word("ask", "?", STAGE.x, STAGE.y, 2.6, C.ink, 68.1, { enter = "pop", leave = "none", rotate = wobble })
      end
    end
  elseif stage and phase ~= "boom" and phase ~= "poof" then
    local size = 4.2 + (phase == "burn" and (blink and hot * 0.12 or 0) or 0)
    if phase == "burn" and s.t == 0 then
      draw_face(items, "c" .. s.tag[d.card], LOOK.bomb, STAGE.x, STAGE.y, STAGE.w, STAGE.h, 67, { turned = true })
    end
    local lit = phase == "burn" or s.t < 2
    local bx, by = STAGE.x, STAGE.y + 0.9
    if flying then
      bx, by = seat_at(s, me, d.seat)
      by, size = by - (d.seat == me and 1.9 or 0.2), 2.4
    end
    draw_bomb(items, bx, by, size, 68, { arc = d.tossed and s.time - d.tossed < 4 and 0.8 or nil, fuse = phase == "burn" and d.left / d.full or lit and d.left / d.full or 0, hot = lit and hot or 1, lit = lit, beat = blink })
    if phase == "burn" and d.by == me and d.seat ~= me then
      word("yours", s.kind[d.card] == "dud" and "YOUR FAKE!" or "YOUR BOMB!", MID, CALL, 0.95, s.kind[d.card] == "dud" and C.violet or C.yellow, 73, { enter = "pop" })
    end
    if phase == "burn" then
      word("secs", tostring((d.left + 3) // 4), 2, STAGE.y + 0.6, 1.8, hot >= 3 and C.coral or C.white, 69, { bump = (d.left + 3) // 4 })
    end
    if phase == "snip" then
      -- The snips fly in from the side and close on the fuse.
      add({ id = "cutter", x = 9.6, y = STAGE.y - 1.7, size = 3.8, z = 72, icon = "content_cut_rounded", color = LOOK.snips[3], from = { x = 15, y = 3 }, ms = 430,
            enter = "none", leave = "fall", rotate = 0.45, bump = s.t >= 2 and 1 or 0 })
    end
  elseif phase == "hide" and not result then
    draw_bomb(items, DECK.x, DECK.y - 0.6, 2.6, 35, { fuse = 0, hot = 1, ms = 380 })
  elseif phase == "stash" and not result then
    draw_bomb(items, DECK.x, DECK.y + 0.2, s.t < 1 and 1.9 or 0.5, s.t < 1 and 35 or 1, { fuse = 0, hot = 1, ms = 260 })
  end
  if phase == "boom" and s.t < 3 then
    -- A ball of fire that eats the whole screen.
    add({ id = "blast", x = STAGE.x, y = STAGE.y, size = s.t == 0 and 6 or s.t == 1 and 11 or 14, z = 90, shape = "circle", color = s.t == 0 and "#FFEC9E" or C.fire, opacity = s.t < 2 and 1 or 0, enter = "none", leave = "none" })
  end

  -- ── buttons: keys of the app, always one row ──
  local keys = {}
  local function key(label, color, data, pulse)
    if #keys > 0 then keys[#keys + 1] = gap(8) end
    keys[#keys + 1] = { type = "expanded", child = { type = "motion", scale = 1, from = { scale = pulse and 0.95 or 1 }, loop = pulse or nil, curve = pulse and "sine" or nil, ms = 500, child =
      { type = "key", text = label, color = color, height = 52, onTap = data and { actionType = "move", data = data } or nil } } }
  end
  local armed = phase == "burn" and my_bomb and not ghost
  if armed and find_kind(s, s.hands[me], "snips") then
    key("CUT!", C.mint, not arming and { cut = d.id } or nil, not arming)
    if s.fakes > 0 then key("IT IS A FAKE", C.violet, not arming and { fake = d.id } or nil) end
  elseif hiding and not ghost then
    key("DEEP DOWN", C.mint, not arming and { hide = 0, id = d.id } or nil)
  elseif ghost and not result then
    key("BOO!", C.mint, s.boo[me] <= s.time and not stage and not arming and { boo = true } or nil)
  else
    if armed then
      local loud = false                            -- the last cheat still has its words there
      for _, e in ipairs(s.log) do loud = loud or (e.kind == "nab" or e.kind == "swap" or e.kind == "pass") and s.time - e.at < 5 end
      if not arming and not loud then word("now", "CHEAT NOW!", MID, 11.4, 1.05, C.coral, 70, { pulse = true }) end
      for i = 1, arming and 0 or 3 do
        add({ id = "down" .. i, x = i * 3 + 0.5, y = 12.6 + (blink and 0.2 or 0), size = 1.7, z = 70, icon = "keyboard_double_arrow_down_rounded", color = C.coral, ms = 220 })
      end
    end
    local go = my_turn and s.busy == 0 and not arming
    local can = go and how
    key(how == "seat" and count_in(s) > 2 and "ROB WHO?" or "PLAY", C.mint, can and (how == "yes" or count_in(s) == 2) and { play = s.step } or nil)
    -- One bright button at a time: DRAW steps back while a card can be played.
    key(s.owe > 1 and my_turn and "DRAW " .. s.owe or "DRAW", can and C.white or C.mint, go and { draw = s.step } or nil, go and card == 0)
    if go then tap(DECK.x, DECK.y, DECK.w + 0.4, DECK.h + 0.4, { draw = s.step }) end
  end
  if ghost and not result and not stage and phase ~= "boom" then
    add({ id = "dead", x = MID, y = 11.3, w = 11.8, h = 2.4, z = 51, child = { type = "column", mainAxisAlignment = "center", children = {
      text("Ghosts can still cheat:", 18, C.white), text("peek, dud, rig, roulette", 18, C.yellow) } } })
  end
  -- What the chosen card does.
  if card ~= 0 and not stage and phase ~= "boom" and not result and not hiding then
    local note = text(hint_of(s, me, card), 17, C.white, { high = 1.15 })
    note.maxLines = 2
    add({ id = "hint", x = 8, y = ME.y, w = 8.8, h = 1.7, z = 51, enter = "none", child = center(note) })
  end
  -- The time left for a turn, or to hide the bomb.
  local clock, full = s.clock, s.full
  if phase == "hide" then clock, full = d.left, d.full end
  if not result and (phase == "play" or phase == "hide") then
    local part = math.max(0.02, clock / full)
    add({ id = "clock", x = MID, y = HAND_TOP - 0.1, w = 12 * part, h = 0.2, z = 31, shape = "box", radius = 0.5, color = clock <= 16 and C.coral or SEAT[d and d.seat or s.turn], enter = "none" })
    if (s.turn == me or hiding) and clock <= 16 and clock % 4 == 0 and clock > 0 then list[#list + 1] = { id = "k" .. s.time, sound = "tick", buzz = "light" } end
  end

  -- ── sounds and sparks ──
  for i = #s.log, 1, -1 do effects_of(s, ctx, me, s.log[i], list) end
  if phase == "draw" and s.t > 0 and s.t < d.hold and not result then
    -- A heart beats, faster when the odds are bad.
    list[#list + 1] = { id = "h" .. s.time, sound = "tick", buzz = d.seat == me and "medium" or "tick" }
    if d.odds >= 25 then list[#list + 1] = { id = "H" .. s.time, sound = "tick", delay = 125 } end
    list[#list + 1] = { id = "g" .. s.time, fx = "shake", power = 0.06 + s.t * 0.05 }
  elseif phase == "burn" and s.t > 0 and not result then
    list[#list + 1] = { id = "b" .. s.time, fx = "sparks", at = { sprite = "bombs" }, color = C.yellow, count = 8, size = 1.6, sound = (hot >= 3 or blink) and "tick" or false, buzz = d.seat == me and "light" or false }
    if hot == 4 then
      list[#list + 1] = { id = "B" .. s.time, sound = "tick", delay = 125 }
      list[#list + 1] = { id = "V" .. s.time, fx = "shake", power = 0.3 }
    end
  end

  local board = { type = "sprites", cols = COLS, rows = ROWS, label = "Boom Deck", each = { ms = 320 },
    bands = stage and { { y = 7, h = 13, color = C.page } } or { { y = (HAND_TOP + ROWS + 0.5) / 2, h = ROWS + 0.5 - HAND_TOP, color = C.page } },
    items = items, taps = taps, effects = list }
  return { type = "column", children = {
    { type = "seats", items = plates, turn = not result and phase ~= "deal" and not s.out[s.turn] and s.turn or nil }, board,
    { type = "banner", text = big, hint = small, icon = sign, mine = lit },
    { type = "row", children = keys } } }
end

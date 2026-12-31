-- Liar's Dice for 2 to 6 players, with cheats.
--
-- Everybody has dice under a cup and sees only their own. In turn you say how
-- many dice of one face are on the whole table ("five 4s"), always higher than
-- the last bid, or you call LIAR. Then all cups lift and the dice are counted.
-- Who was wrong loses a die; without dice you are out. The last one wins.
--
--  1. 1s are wild: they count as every face. So nobody bids on 1s.
--  2. Higher = more dice, or as many dice of a higher face.
--  3. The first bid of a round starts near what is likely, not at one die:
--     rounds stay short.
--  4. Every round ends, because a bid cannot be more than all dice, and every
--     round takes one die off the table. No cheat ever adds one (Steal moves
--     one), so every match ends.
--     With 5 or 6 players a wrong word costs two dice from round 7 on: a match
--     stays near 6 minutes.
--  5. Who is out keeps watching, and may still cheat on the others.
--  6. A clock looks once a second, so the table never waits for one person:
--     after SLEEPY ms the game plays for whoever sleeps; asleep on their next
--     turn too, they are out. Anybody can start the next roll, and READ ms
--     after the verdict it starts by itself.
--     SUDDEN DEATH: after LATE ms a wrong word costs all your dice.
--  7. Hidden dice are in the state of every phone, so `view` is what hides
--     them: a die is drawn for its owner, for who has seen it (d.m), and for
--     everybody while the cups are up.
--
-- Moves: { n = 5, f = 4 } a bid, { liar = true }, { roll = true } the next
-- round.

manifest = {
  tick = 1000,
  cheats = {
    reroll = { cost = 10, cooldown = 6, target = "none",
               icon = "casino_rounded", description = "Roll your own dice again" },
    peek = { cost = 15, cooldown = 6, target = "player",
             icon = "visibility_rounded", description = "Look under one player's cup" },
    bump = { cost = 20, cooldown = 8, target = "player",
             icon = "sports_mma_rounded", description = "Hit one cup: all dice in it roll again" },
    joker = { secret = true, cost = 25, cooldown = 8, target = "none",
              icon = "auto_awesome_rounded", description = "Turn one of your dice into a wild 1" },
    gag = { cost = 30, cooldown = 10, target = "player",
            icon = "volume_off_rounded", description = "One player cannot call LIAR next turn: they must raise" },
    steal = { cost = 45, cooldown = 12, target = "player",
              icon = "back_hand_rounded", description = "Take a die from one player and keep it" },
    quake = { super = true, target = "none",
              icon = "vibration_rounded", description = "Shake all other cups and see every die in them" },
  },
}

-- ═══ rules ══════════════════════════════════════════════════════════════════

local START = { 5, 5, 4, 3, 3, 3 }      -- dice each, by number of players
local MOST = 6                          -- dice one player can have
local DOUBLE = 7                        -- from this round on 5 or 6 players lose two dice
local SLEEPY, ASLEEP = 20000, 10000     -- ms for a turn; and for somebody who slept through the last one
local READ = 6000                       -- ms to read the verdict
local LATE = 360000                     -- 6 minutes: from the next round on it is sudden death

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
  for _ = 1, #s.players do
    seat = seat % #s.players + 1
    if not s.out[seat] then return seat end
  end
  return seat
end

-- The last three things that happened, newest first (see the effects).
local function event(s, kind, seat, t)
  t = t or {}
  s.n = s.n + 1
  t.id, t.kind, t.seat = s.n, kind, seat
  -- A joker is a secret: it may not push out what the others still see.
  -- So the last three of those count, and the last three secret ones of each player.
  local function whose(e) return e.kind == "joker" and e.seat or 0 end
  local log, count = { t }, { [whose(t)] = 1 }
  for _, e in ipairs(s.log) do
    local k = whose(e)
    count[k] = (count[k] or 0) + 1
    if count[0] == 4 then break end
    if count[k] <= 3 then log[#log + 1] = e end
  end
  s.log = log
end

local function total(s)
  local n = 0
  for i = 1, #s.players do n = n + #s.dice[i] end
  return n
end

local function matches(d, face) return d.v == face or d.v == 1 end

-- d.m holds who has seen a die: one bit per seat.
local function saw(d, seat) return d.m // (1 << (seat - 1)) % 2 == 1 end
local function show(d, seat) if not saw(d, seat) then d.m = d.m + (1 << (seat - 1)) end end

-- A new value for one die: d.r changes with every roll, d.w is an extra wait
-- (ms) for the picture, and nobody has seen it any more.
local function set_die(s, d, v, wait)
  s.rolls = s.rolls + 1
  d.v, d.r, d.m, d.w, d.old = v, s.rolls, 0, wait or 0, nil
end

local NOW = -640                        -- d.w for a die that does not wait for a cup

local function roll(s, seat, wait)
  for _, d in ipairs(s.dice[seat]) do set_die(s, d, math.random(6), wait) end
  s.rattle[seat] = s.rattle[seat] + 1
end

local function new_round(s, starter)
  s.phase, s.turn, s.bid, s.res, s.calm = "bid", starter, nil, nil, false
  s.turns = s.turns + 1
  s.round = s.round + 1
  for i = 1, #s.players do
    s.said[i] = false
    if not s.out[i] then roll(s, i) end
  end
end

-- The lowest count that may be bid on a face now.
local function lowest(s, face)
  local b = s.bid
  if b == nil then return math.max(1, total(s) // 3 - 1) end
  return face > b.f and b.n or b.n + 1
end

local function price(s)
  if s.late then return MOST end
  return #s.players >= 5 and s.round >= DOUBLE and 2 or 1
end
local function can_raise(s) return lowest(s, 6) <= total(s) end
local function can_call(s, seat) return s.bid ~= nil and not (s.gag[seat] and can_raise(s)) end

-- When what happens while the dice are counted, in ms after LIAR: the cups
-- start to lift, the first die lights up, the time per die, the verdict.
local LIFT = 550
local function times(s)
  local first = LIFT + 80 * #s.players + 650
  local count = s.res.count
  local step = math.max(200, math.min(430, 4400 // math.max(count, 1)))
  return first, step, first + count * step + 250
end

function init(players)
  local s = { players = players, out = {}, quit = {}, dice = {}, said = {}, gag = {}, rattle = {}, fin = {},
              idle = {}, turn = 1, turns = 0, round = 0, rolls = 0, since = 0, ready = 0, n = 0, log = {}, phase = "bid" }
  s.start = START[#players] or 3
  for i = 1, #players do
    s.idle[i] = 0
    s.out[i], s.quit[i], s.gag[i], s.rattle[i], s.dice[i] = false, false, false, 0, {}
    for k = 1, s.start do s.dice[i][k] = { id = i * 10 + k, v = 1, r = 0, m = 0, w = 0 } end
  end
  new_round(s, math.random(#players))
  s.calm = true                         -- the countdown of the app was long enough
  return s
end

local function bid(s, seat, n, f, ts, hurried)
  if s.bid ~= nil then s.gag[seat] = false end
  s.bid = { seat = seat, n = n, f = f, id = s.n + 1 }
  s.said[seat] = { n = n, f = f }
  event(s, "bid", seat, { hurried = hurried })
  s.turn, s.since, s.left, s.turns = next_seat(s, seat), ts, nil, s.turns + 1
end

local function liar(s, seat, ts, hurried)
  local b, count, order = s.bid, 0, {}
  local at = seat
  for _ = 1, #s.players do              -- from the one after the caller, round to the caller
    at = at % #s.players + 1
    for _, d in ipairs(s.dice[at]) do
      if matches(d, b.f) then
        count = count + 1
        order[count] = d.id
      end
    end
  end
  s.phase, s.left, s.calm = "show", nil, false
  s.res = { caller = seat, bidder = b.seat, n = b.n, f = b.f, count = count, order = order, loser = count >= b.n and seat or b.seat }
  s.res.lose = math.min(price(s), #s.dice[s.res.loser])
  s.gag[seat] = false
  event(s, "liar", seat, { hurried = hurried })
  local _, _, done = times(s)
  s.ready = ts + done
end

local function next_round(s, ts)
  local loser, dropped = s.res.loser, nil
  if not s.out[loser] then
    for _ = 1, s.res.lose do table.remove(s.dice[loser]) end
    if #s.dice[loser] == 0 then
      s.out[loser], dropped = true, loser
      s.fin[#s.fin + 1] = loser
    end
  end
  s.left = nil
  if count_in(s) < 2 then
    s.phase = "over"
    event(s, "over", loser)
    return
  end
  local first = not s.late and s.began ~= nil and ts - s.began >= LATE
  s.late = s.late or first
  new_round(s, s.out[loser] and next_seat(s, loser) or loser)
  event(s, "round", s.turn, { dropped = dropped, late = first })
  s.since, s.ready = ts, ts + 900
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if s.phase == "over" then return nil, "the match is over" end
  if a.roll == true then
    if s.phase ~= "show" then return nil, "the dice are rolling already" end
    if ctx.ts < s.ready then return nil, "Let them count first" end
    next_round(s, ctx.ts)
    return s
  end
  if s.phase ~= "bid" then return nil, "The dice are being counted" end
  if s.out[seat] then return nil, "You are out" end
  if seat ~= s.turn then return nil, "Not your turn" end
  if ctx.ts < s.ready then return nil, "The dice are still rolling" end
  if a.liar == true then
    if s.bid == nil then return nil, "Nobody has bid yet" end
    if not can_call(s, seat) then return nil, "You are gagged: raise!" end
    s.idle[seat] = 0
    liar(s, seat, ctx.ts)
    return s
  end
  if not whole(a.f, 2, 6) or not whole(a.n, 1, total(s)) then return nil, "no such bid" end
  if a.n < lowest(s, a.f) then return nil, "Bid higher" end
  s.idle[seat] = 0
  bid(s, seat, a.n, a.f, ctx.ts)
  return s
end

-- Somebody who sleeps: once the game plays for them, then they are out.
local function asleep(s, seat, ts)
  s.idle[seat] = s.idle[seat] + 1
  if s.idle[seat] > 1 then
    s.res = { loser = seat, lose = #s.dice[seat] }
    next_round(s, ts)
    s.res = nil
    return
  end
  local n = lowest(s, 6)
  if n > total(s) or (can_call(s, seat) and n > total(s) // 2) then liar(s, seat, ts, true)
  else bid(s, seat, n, 6, ts, true) end
end

function tick(s, ctx)
  if s.phase == "over" then return nil end
  -- The buttons light up when the dice lie still, or have been counted.
  local calm = not s.calm and ctx.ts >= s.ready
  if calm then s.calm = true end
  if s.began == nil then
    s.began, s.since = ctx.ts, ctx.ts
    return s
  end
  if s.phase == "show" then
    if ctx.ts < s.ready + READ then return calm and s or nil end
    next_round(s, ctx.ts)
    return s
  end
  local left = math.ceil((s.since + (s.idle[s.turn] > 0 and ASLEEP or SLEEPY) - ctx.ts) / 1000)
  if left <= 0 then
    asleep(s, s.turn, ctx.ts)
    return s
  end
  -- The last seconds are counted down for everybody.
  left = left <= 8 and left or nil
  if left == s.left then return calm and s or nil end
  s.left = left
  return s
end

-- Gone for good: their dice go with them. Without the one who made the bid
-- there is nobody to call a liar, so then everybody rolls again.
function leave(s, uid, ctx)
  local seat = seat_of(s, uid)
  if seat == nil or s.quit[seat] then return s end
  s.quit[seat] = true
  if s.out[seat] then return s end
  s.out[seat], s.dice[seat], s.said[seat] = true, {}, false
  event(s, "leave", seat)
  if count_in(s) < 2 then
    s.phase = "over"
  elseif s.phase == "bid" then
    if s.bid ~= nil and s.bid.seat == seat then
      new_round(s, next_seat(s, seat))
      event(s, "round", s.turn)
      s.since, s.ready = ctx.ts, ctx.ts + 900
    elseif s.turn == seat then
      s.turn, s.since, s.left, s.turns = next_seat(s, seat), ctx.ts, nil, s.turns + 1
    end
  end
  return s
end

-- The last one in wins; then who went out last. Who left is not named and
-- shares the last place.
-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.turns end

function outcome(s)
  if s.phase ~= "over" then return nil end
  local ranking = {}
  for i = 1, #s.players do
    if not s.out[i] then ranking[1] = s.players[i] end
  end
  if ranking[1] == nil then return { draw = true } end
  for i = #s.fin, 1, -1 do ranking[#ranking + 1] = s.players[s.fin[i]] end
  return { winner = ranking[1], ranking = ranking }
end

-- ── cheats: while people bid, also when it is not your turn, one a turn ──

local WAIT = "Wait for the next roll"

local function aimed(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if s.phase ~= "bid" then return nil, WAIT end
  if not whole(a.seat, 1, #s.players) then return nil, "Pick a player" end
  if a.seat == seat then return nil, "Not yourself" end
  if s.out[a.seat] then return nil, "They have no dice" end
  return seat, a.seat
end

local function own(s, ctx)
  local seat = seat_of(s, ctx.uid)
  if s.phase ~= "bid" then return nil, WAIT end
  if s.out[seat] then return nil, "You have no dice left" end
  return seat
end

function cheat_reroll(s, a, ctx)
  local seat, why = own(s, ctx)
  if seat == nil then return nil, why end
  roll(s, seat)
  event(s, "reroll", seat)
  return s, { hit = {} }
end

function cheat_joker(s, a, ctx)
  local seat, why = own(s, ctx)
  if seat == nil then return nil, why end
  -- The die that helps least: one that does not match the bid, if there is one.
  local pick
  for _, d in ipairs(s.dice[seat]) do
    if d.v ~= 1 and (pick == nil or (s.bid ~= nil and pick.v == s.bid.f)) then pick = d end
  end
  if pick == nil then return nil, "All your dice are wild already" end
  -- Who has seen this die goes on seeing the old number, or it would tell on the joker.
  local seen, old = pick.m, { v = pick.v, r = pick.r, w = pick.w }
  set_die(s, pick, 1, NOW)
  pick.m, pick.old = seen, old
  event(s, "joker", seat, { die = pick.id })
  return s, { hit = {} }
end

function cheat_peek(s, a, ctx)
  local seat, to = aimed(s, a, ctx)
  if seat == nil then return nil, to end
  local new = false
  for _, d in ipairs(s.dice[to]) do
    if not saw(d, seat) then new = true end
    show(d, seat)
  end
  if not new then return nil, "You have seen these dice" end
  event(s, "peek", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_bump(s, a, ctx)
  local seat, to = aimed(s, a, ctx)
  if seat == nil then return nil, to end
  roll(s, to)
  event(s, "bump", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_gag(s, a, ctx)
  local seat, to = aimed(s, a, ctx)
  if seat == nil then return nil, to end
  if s.gag[to] then return nil, "They are gagged already" end
  s.gag[to] = true
  event(s, "gag", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_steal(s, a, ctx)
  local seat, why = own(s, ctx)
  if seat == nil then return nil, why end
  local _, to = aimed(s, a, ctx)
  if _ == nil then return nil, to end
  if #s.dice[to] < 2 then return nil, "Not their last die" end
  if #s.dice[seat] >= MOST then return nil, "Your cup is full" end
  local d = table.remove(s.dice[to], math.random(#s.dice[to]))
  s.dice[seat][#s.dice[seat] + 1] = d
  d.w = NOW
  event(s, "steal", seat, { to = to, die = d.id })
  return s, { hit = { s.players[to] } }
end

function cheat_quake(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if s.phase ~= "bid" then return nil, WAIT end
  local hit = {}
  for i = 1, #s.players do
    if i ~= seat and not s.out[i] then
      roll(s, i, 200)
      for _, d in ipairs(s.dice[i]) do show(d, seat) end
      hit[#hit + 1] = s.players[i]
    end
  end
  event(s, "quake", seat)
  return s, { hit = hit }
end

-- Who this cheat would work on now.
local function can_hit(s, name, by, seat)
  if s.phase ~= "bid" or seat == by or s.out[seat] then return false end
  if name == "gag" then return not s.gag[seat] end
  if name == "steal" then return not s.out[by] and #s.dice[seat] > 1 and #s.dice[by] < MOST end
  if name == "peek" then
    for _, d in ipairs(s.dice[seat]) do if not saw(d, by) then return true end end
    return false
  end
  return true
end

-- ═══ the screen ═════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { ink = "#121212", cell = "#33102A", dim = "#4A1A3C", back = "#C77BA8", page = "#1C0A17", none = "#00000000",
            mint = "#98D8C8", coral = "#FF6B6B", gold = "#FFD93D", white = "#FFFFFF" }
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E", "#FFA07A", "#B388FF" }

-- The cups of the others, the bid in the middle, and my dice on a dark strip.
-- The players' plates and the banner are parts of the app around it.
local COLS, ROWS = 12, 10
local MID = 6.5
local MINE, MY_Y, MY_FOOT = 6.7, 8.1, 9.85        -- where my strip starts, my dice, the line under them

local function text(data, size, color, opts)
  opts = opts or {}
  return { type = "text", data = data, textAlign = "center", maxLines = opts.lines or 1, overflow = "ellipsis", style = "bodyMedium",
           copyWithStyle = { fontSize = size, fontWeight = opts.weight or "w700", color = color,
                             fontFamily = opts.family, letterSpacing = opts.spacing } }
end
local function icon(name, size, color) return { type = "icon", icon = name, size = size, color = color } end
local function gap(w, h) return { type = "sizedBox", width = w, height = h } end
local function fit(child) return { type = "fittedBox", fit = "scaleDown", child = child } end
local function row(children) return { type = "row", mainAxisSize = "min", mainAxisAlignment = "center", children = children } end

-- A white die with ink dots that fills the room it gets. The wild one is gold.
local DOTS = {
  { "center" },
  { "topRight", "bottomLeft" },
  { "topRight", "center", "bottomLeft" },
  { "topLeft", "topRight", "bottomLeft", "bottomRight" },
  { "topLeft", "topRight", "center", "bottomLeft", "bottomRight" },
  { "topLeft", "topRight", "centerLeft", "centerRight", "bottomLeft", "bottomRight" },
}
local function die(v, px)
  local wild, dots = v == 1, {}
  for i, at in ipairs(DOTS[v]) do
    local k = wild and 0.44 or 0.3
    dots[i] = { type = "fractionallySizedBox", widthFactor = k, heightFactor = k, alignment = at, child =
      { type = "container", animate = false, decoration = { shape = "circle", color = C.ink } } }
  end
  return { type = "container", animate = false,
    decoration = { color = wild and C.gold or C.white, borderRadius = px * 0.22, border = { width = math.max(1.5, math.min(2.5, px * 0.06)), color = C.ink } }, child =
      { type = "center", child = { type = "fractionallySizedBox", widthFactor = 0.76, heightFactor = 0.76, child =
        { type = "stack", fit = "expand", children = dots } } } }
end
local function small_die(v, px) return { type = "sizedBox", width = px, height = px, child = die(v, px) } end
local function bid_text(n, f, size, color)
  local small = size < 20
  return row({ text(tostring(n), size * 1.2, color), text(small and "×" or " × ", size * 0.7, color), gap(small and 2 or 0), small_die(f, size * (small and 1.3 or 1.12)) })
end

-- One of my dice: a new roll (d.r) tumbles in and turns over two more sides
-- on the way, so it looks thrown and not swapped.
local function tumbling(d, k, px)
  local a, b = (d.v + 1) % 6 + 1, (d.v + 3) % 6 + 1
  local late = 640 + d.w + (d.w < 0 and 0 or k * 55)
  return { type = "motion", key = "r" .. d.r, from = { rotate = k % 2 == 0 and 0.8 or -0.8, y = -1.1, scale = 0.5, opacity = 0 },
    ms = 560, delay = late, curve = "pop", child =
      { type = "flip", key = "f" .. d.r, axis = "x", initial = false, flipped = true, ms = 430, delay = late + 30, front = die(a, px), back =
        { type = "flip", key = "g" .. d.r, initial = false, flipped = true, ms = 380, delay = late + 190, front = die(b, px), back = die(d.v, px) } } }
end

-- After a quake the dice of the others show when the shaking is over.
local OPEN = 1000
local function appearing(d, k, child)
  return { type = "motion", key = "o" .. d.r, from = { scale = 0.2, opacity = 0, rotate = k % 2 == 0 and 0.5 or -0.5 },
           delay = OPEN + k * 70, ms = 420, curve = "pop", child = child }
end

-- An upside-down cup in the colour of its owner; their last bid of the round is
-- written on it.
local function cup(seat, said)
  return { type = "stack", fit = "expand", children = {
    { type = "fractionallySizedBox", widthFactor = 0.84, heightFactor = 0.97, alignment = "topCenter", child =
      { type = "container", animate = false, decoration = { color = SEAT[seat], border = { width = 2, color = C.ink },
          borderRadius = { topLeft = 14, topRight = 14, bottomLeft = 4, bottomRight = 4 } } } },
    { type = "fractionallySizedBox", widthFactor = 1, heightFactor = 0.2, alignment = "bottomCenter", child =
      { type = "container", animate = false, decoration = { color = SEAT[seat], border = { width = 2, color = C.ink }, borderRadius = 5 } } },
    { type = "fractionallySizedBox", widthFactor = 0.98, heightFactor = 0.46, alignment = "center", child = said
      and { type = "container", animate = false, decoration = { color = C.white, border = { width = 2, color = C.ink }, borderRadius = 7 }, padding = { left = 3, right = 3, top = 1, bottom = 1 },
            child = { type = "center", child = fit(bid_text(said.n, said.f, 19, C.ink)) } }
      or { type = "center", child = fit(icon("question_mark_rounded", 24, C.ink)) } },
  } }
end

-- Where the cups of the others stand, seen by `me`: in turn order, each below its
-- plate. Returns x, y and width in cells.
local CUPS = 2
local function place(s, me, seat)
  if seat == me then return MID, MY_Y, 11.6 end
  local n = #s.players - 1
  local k = (seat - me - 1) % #s.players + 1
  return MID + (k - (n + 1) / 2) * COLS / n, CUPS, math.min(COLS / n, 6)
end

local function name_of(s, ctx, seat) return ctx.names[s.players[seat]] or "Player " .. seat end

-- The dice somebody still has, as small squares; lost ones stay dark.
local function lives(s, seat, size, lit)
  local list, have = {}, #s.dice[seat]
  for k = 1, math.max(have, s.start) do
    list[k] = { type = "container", width = size, height = size, margin = { left = 1.5, right = 1.5 },
                decoration = { color = k <= have and SEAT[seat] or lit and C.white or C.dim, borderRadius = 3, border = { width = 1.5, color = C.ink } } }
  end
  return row(list)
end

local function ticks(add, at, from)
  for i = 0, 4 do add({ sound = "tick", delay = from + i * 110 }) end
  add({ fx = "shockwave", at = at, size = 2, delay = from + 640, sound = "place", buzz = "medium" })
end

-- What just happened, as effects. Each has an id made of the event's number,
-- so it plays once.
local function effects_of(s, f, me, list)
  local n = 0
  local function add(e)
    n = n + 1
    e.id = "e" .. f.id .. "." .. n
    list[#list + 1] = e
  end
  local function at(seat)
    local x, y = place(s, me, seat)
    return { x = x, y = y }
  end
  local here = at(f.seat)
  local there = f.to and at(f.to)
  if f.kind == "bid" then
    add({ fx = "shockwave", at = { x = MID, y = 5.3 }, delay = 230, color = SEAT[f.seat], size = 1.8, sound = "place", buzz = "light" })
    if f.hurried then add({ fx = "text", text = "TOO SLOW!", at = here, color = C.gold, size = 1.4 }) end
  elseif f.kind == "liar" and s.res then
    local r = s.res
    local first, step, done = times(s)
    add({ fx = "beam", at = here, to = at(r.bidder), color = C.coral, sound = "slash", buzz = "heavy" })
    add({ fx = "text", text = "LIAR!", at = { x = MID, y = 5 }, size = 3.4, color = C.coral, ms = 900 })
    add({ fx = "shake", power = 0.9 })
    add({ sound = "whoosh", delay = LIFT })
    for i, id in ipairs(r.order) do
      add({ fx = "burst", at = { sprite = "d" .. id }, delay = first + (i - 1) * step, color = C.gold, size = 1.1,
            sound = i == r.n and "hit" or "coin", buzz = i == r.n and "medium" or "light" })
    end
    add({ fx = "explode", at = at(r.loser), size = 1.4, delay = done, color = C.coral })
    add({ fx = "text", text = r.lose > 1 and "-" .. r.lose .. " DICE" or "-1 DIE", at = at(r.loser), size = 1.7, delay = done + 60, color = C.coral, ms = 1100 })
  elseif f.kind == "round" then
    if f.dropped then
      add({ fx = "smoke", at = at(f.dropped), size = 2.5 })
      add({ fx = "text", text = s.idle[f.dropped] > 1 and "ASLEEP!" or "OUT!", at = at(f.dropped), size = 1.8, color = C.coral, ms = 1000, sound = "explode" })
    end
    ticks(add, at(me), 0)
    add({ fx = "shake", power = 0.35, delay = 640 })
    if f.late then
      add({ fx = "shockwave", at = { x = MID, y = 5 }, size = 10, color = C.coral, delay = 700, sound = "explode", buzz = "heavy" })
    end
  elseif f.kind == "leave" then
    add({ fx = "smoke", at = here, size = 2.5 })
  elseif f.kind == "reroll" then
    ticks(add, here, 0)
  elseif f.kind == "joker" and f.seat == me then
    add({ fx = "sparks", at = here, color = C.gold, size = 1.6, count = 24, sound = "zap", buzz = "light" })
    add({ fx = "text", text = "WILD!", at = { sprite = "d" .. f.die }, color = C.gold, size = 1.4, delay = 480, sound = "coin" })
  elseif f.kind == "peek" then
    add({ fx = "beam", at = here, to = there, color = SEAT[f.seat], sound = "whoosh" })
    add({ fx = "glow", at = there, color = SEAT[f.seat], size = 2.4, ms = 800 })
  elseif f.kind == "bump" then
    add({ fx = "hit", at = there, size = 2, power = 1.2 })
    ticks(add, there, 60)
  elseif f.kind == "gag" then
    add({ fx = "slash", at = there, size = 2.2, color = C.coral })
    add({ fx = "text", text = "GAGGED", at = there, size = 1.3, color = C.coral, delay = 120, ms = 900 })
  elseif f.kind == "steal" then
    add({ fx = "lightning", at = there, to = here, color = SEAT[f.seat], sound = "steal", buzz = "medium" })
    add({ fx = "text", text = "-1", at = there, size = 1.6, color = C.coral, delay = 150 })
    add({ fx = "text", text = "+1", at = here, size = 1.6, color = C.mint, delay = 480, ms = 800 })
  elseif f.kind == "quake" then
    add({ fx = "shake", power = 2, buzz = "heavy" })
    add({ fx = "shake", power = 1.6, delay = 350 })
    add({ sound = "explode" })
    for i = 0, 4 do add({ sound = "tick", delay = 100 + i * 110 }) end
    for i = 1, #s.players do
      if i ~= f.seat and not s.out[i] then add({ fx = "explode", at = at(i), size = 1, power = 0.3, delay = 620, color = SEAT[i], sound = "place" }) end
    end
  end
end

-- The bids to tap, three for every face: the lowest one in the bottom row,
-- next to the thumb. White keys on an edge: green is likely, yellow a stretch, red a bluff (counted
-- from my own dice and a third of all others). LIAR is next to them.
local ROW_H, PAD_H = 38, 124
local function pad(s, ctx, me, mine)
  local all, rows = total(s), {}
  local rest = all - #s.dice[me]
  for up = 2, 0, -1 do
    local cells = {}
    for f = 2, 6 do
      local n = lowest(s, f) + up
      local ok = n <= all
      local have = 0
      for _, d in ipairs(s.dice[me]) do if matches(d, f) then have = have + 1 end end
      local need = n - have
      local color = need <= rest * 0.36 and C.mint or need <= rest * 0.52 + 0.3 and C.gold or C.coral
      local on = mine and ok
      cells[#cells + 1] = { type = "expanded", child = { type = "padding", padding = { right = 5 }, child =
        { type = "gestureDetector", touch = false, onTap = on and { actionType = "move", data = { n = n, f = f } } or nil, child =
          { type = "container", height = ROW_H, padding = { bottom = 5 }, decoration = { color = on and color or C.dim, borderRadius = 10 }, child =
            { type = "container", padding = { left = 3, right = 3 }, decoration = { color = on and C.white or C.dim, borderRadius = 9 },
              child = { type = "center", child = ok and fit(bid_text(n, f, 19, on and C.ink or C.white)) or gap() } } } } } }
    end
    rows[#rows + 1] = { type = "row", children = cells }
    if up > 0 then rows[#rows + 1] = gap(nil, 5) end
  end
  local call = mine and can_call(s, me)
  local gagged = mine and s.bid ~= nil and not call
  local side = { type = "sizedBox", width = 80, height = PAD_H, child =
    { type = "key", touch = false, height = PAD_H, color = C.coral, icon = gagged and "volume_off_rounded" or "campaign_rounded", text = gagged and "GAGGED" or "LIAR!",
      onTap = call and { actionType = "move", data = { liar = true } } or nil } }
  return { type = "row", children = { { type = "expanded", child = { type = "column", children = rows } }, side } }
end

-- One number of the count, there from `from` to `to` (ms). Widgets on pieces lie
-- above all pieces, so a number has to go before the next one comes.
local function counted(i, from, to, color)
  return { type = "motion", from = { opacity = 1 }, opacity = to and 0 or 1, ms = 20, delay = to or 0, child =
    { type = "motion", from = { opacity = 0 }, opacity = 1, ms = 20, delay = from, child = { type = "center", child = text(tostring(i), 30, color, { family = "Orbitron" }) } } }
end

-- What stands in the place of the bids while the dice are counted.
local function verdict(s, ctx, me)
  local r = s.res
  local _, _, done = times(s)
  local true_bid = r.count >= r.n
  local what = r.lose == 2 and "two dice" or "a die"
  local who = r.loser == me and "You lose " .. what or name_of(s, ctx, r.loser) .. " loses " .. what
  local out = #s.dice[r.loser] <= r.lose
  if out then who = r.loser == me and "Your last die is gone" or name_of(s, ctx, r.loser) .. " is out" end
  local last = out and count_in(s) == 2
  local color = true_bid and C.mint or C.coral
  return { type = "motion", key = "v" .. s.round, from = { opacity = 0, y = 0.12 }, delay = done, ms = 320, child =
    { type = "sizedBox", height = PAD_H, child = { type = "column", mainAxisAlignment = "center", children = {
      fit(text(true_bid and "THE BID WAS TRUE" or "IT WAS A LIE!", 21, color, { family = "Orbitron", weight = "w800" })), gap(nil, 2),
      text(who, 18, C.white), gap(nil, 8),
      not s.calm and gap(nil, 52) or { type = "sizedBox", width = 250, child = { type = "key", touch = false, height = 52, color = C.mint, text = last and "FINISH" or "ROLL AGAIN",
        onTap = not ctx.arming and { actionType = "move", data = { roll = true } } or nil } } } } } }
end

-- The newest thing that happened, as this player knows it: a secret cheat of
-- somebody else is no news, or what is on the screen now would end early and tell.
local function newest(s, me)
  for _, e in ipairs(s.log) do
    if e.kind ~= "joker" or e.seat == me then return e end
  end
  return nil
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local eyes = seat_of(s, ctx.me)
  local me = eyes or 1
  local bidding = s.phase == "bid" and not result
  local showing = s.res ~= nil and s.phase == "show"
  local arming = bidding and ctx.arming or nil
  local my_turn = bidding and s.turn == eyes and not s.out[me]
  local items, taps, list = {}, {}, {}
  local function put(it) items[#items + 1] = it end
  local first, step, done = 0, 0, 0
  local lit = {}
  if showing then
    first, step, done = times(s)
    for i, id in ipairs(s.res.order) do lit[id] = i end
  end

  if arming then
    put({ id = "felt", x = MID, y = 3.55, w = 12, h = 6.1, z = -8, shape = "box", radius = 0.07, color = C.none, enter = "fade", leave = "fade", border = 0.022, edge = C.coral })
  end

  local plates = {}
  for k = 1, #s.players - 1 do
    local seat = (me + k - 1) % #s.players + 1
    local out, aim = s.out[seat], arming ~= nil and can_hit(s, arming, me, seat) or nil
    plates[k] = { seat = seat, name = name_of(s, ctx, seat), value = out and "" or tostring(#s.dice[seat]), out = out, under = true, aim = aim,
                  child = out and text(s.quit[seat] and "left" or "out", 16, C.white) or fit(lives(s, seat, #s.players <= 4 and 13 or 10, bidding and s.turn == seat)),
                  onTap = aim and { actionType = "move", data = { seat = seat } } or nil }
  end

  for seat = 1, #s.players do
    local x, y, w = place(s, me, seat)
    local mine, out = seat == me, s.out[seat]
    local aim = arming ~= nil and can_hit(s, arming, me, seat)
    local loser = showing and s.res.loser == seat
    local dice = s.dice[seat]

    -- Red behind the loser, only when the count is over.
    if loser then
      put({ id = "lost" .. s.round, x = x, y = mine and 8.65 or 2.1, w = mine and 11.8 or w - 0.2, h = mine and 3.6 or 3.1, z = -4, shape = "box", radius = 0.12,
            color = C.cell, edge = C.coral, border = mine and 0.035 or 0.045, delay = done, enter = "fade", leave = "fade" })
    end
    if aim then
      put({ id = "aim" .. seat, x = x, y = 2, w = math.min(w - 0.3, 3), h = 2.9, z = -4, shape = "box", radius = 0.16, color = C.cell, edge = C.coral, border = 0.05, pulse = true, enter = "fade" })
    end
    if mine and not out then
      put({ id = "lives", x = 5.2, y = MY_FOOT, w = 5.4, h = 1, z = 5, enter = "none", child = { type = "center", child = fit(lives(s, seat, 13)) } })
    end

    if not out then
      -- The cup. A new number in s.rattle moves it by a hair, and the way
      -- there is the shaking.
      local px = 0.02 * (s.rattle[seat] % 2)
      local seen = 0
      for _, d in ipairs(dice) do if seat ~= eyes and eyes and saw(d, eyes) then seen = seen + 1 end end
      local cx, cy, size, tilt, path = x + px, y, 2.25, 0, {}
      if mine then
        cx, cy, size = 1.4 + px, 9.75, 1.25
        path[1] = { x = MID, y = MY_Y }
        for i = 1, 5 do path[#path + 1] = { x = MID + (i % 2 == 0 and 0.6 or -0.6), y = MY_Y - 0.15 * (i % 2) } end
        path[#path + 1] = { x = MID, y = MY_Y }
      else
        for i = 1, 6 do path[#path + 1] = { x = cx + (i % 2 == 0 and 0.35 or -0.35), y = cy - 0.12 * (i % 2) } end
        path[#path + 1] = { x = cx, y = cy }
        if showing then cx, cy, tilt, path = x, y - 1.05, 0.06, nil end
      end
      local first_die = not mine and dice[1].old or dice[1]
      local quaked = seen > 0 and not showing and first_die.w > 0
      local wait = showing and LIFT + 80 * ((seat - me) % #s.players) or 0
      put({ id = "cup" .. seat, x = cx, y = cy, w = size * (mine and 1.02 or 1.06), h = size, z = mine and 30 or 20, rotate = tilt, path = path,
            ms = showing and 380 or mine and 900 or 760, delay = wait,
            enter = "fade", leave = "fall", child =
            -- Smaller while lifted: a scale, because a new `w` would not wait for `delay`.
            { type = "motion", scale = showing and not mine and 0.5 or 1, opacity = seen > 0 and not showing and 0.3 or 1,
              from = quaked and { opacity = 1 } or nil, key = quaked and "q" .. first_die.r or "cup", delay = quaked and OPEN or wait, ms = 380, child = cup(seat, not mine and s.said[seat] or nil) } })

      if s.gag[seat] then
        put({ id = "gag" .. seat, x = mine and 2.6 or x + 1, y = mine and MY_FOOT or y - 1, size = 1.1, z = 35, shape = "circle", color = C.coral, edge = C.ink, border = 0.07, icon = "volume_off_rounded", ink = C.ink })
      end

      -- The dice, only those this player may see.
      local n = #dice
      -- Mine lie in one row, those of the others in rows of three under their cup.
      local per = mine and n or w >= 4 and math.max(3, (n + 1) // 2) or n <= 4 and math.min(n, 2) or (n + 1) // 2
      local rows = (n + per - 1) // per
      local big = mine and math.min(2.1, 11 / 1.15 / n) or math.min(rows > 1 and 1.05 or 1.25, (w - 0.15) / per / 1.1)      -- two rows stay clear of the line below
      local gapx = big * (mine and 1.15 or 1.1)
      for k, d in ipairs(dice) do
        if showing or seat == eyes or (eyes and saw(d, eyes)) then
          local line = (k - 1) // per
          local here = line < rows - 1 and per or n - per * (rows - 1)
          local dx = x + ((k - 1) % per - (here - 1) / 2) * gapx
          local dy = mine and MY_Y or y + (showing and 0.75 or 0) + (line - (rows - 1) / 2) * gapx
          local turn_no = lit[d.id]
          local look = not mine and not showing and d.old or d
          local face = mine and tumbling(d, k, 56) or die(look.v, big * 30)
          if not mine and not showing and look.w > 0 then face = appearing(look, k, face) end
          local e, fly = newest(s, me), nil
          if mine and e and e.kind == "steal" and e.die == d.id then fly = { place(s, me, e.to) } end
          put({ id = "d" .. d.id, x = dx, y = dy, w = big, h = big, z = mine and 10 or showing and 15 or 25, shape = "none", ms = 340,
                from = fly and { x = fly[1], y = fly[2] } or { x = x, y = mine and dy or y }, arc = fly and 1 or nil, delay = showing and not mine and LIFT + 60 + 80 * ((seat - me) % #s.players) or 0, leave = "shrink", child =
            { type = "motion", from = { opacity = 1 }, opacity = (showing and not turn_no) and 0.4 or 1, delay = showing and first - 200 or 0, ms = 260, child =
              { type = "motion", curve = "bump", from = { scale = 1 }, scale = 1.4, ms = 380, replay = turn_no and s.round or 0,
                delay = turn_no and first + (turn_no - 1) * step or 0, child = face } } })
          if turn_no then
            put({ id = "lit" .. d.id, x = dx, y = dy, size = big * 1.2, z = 9, shape = "box", radius = 0.25, color = C.mint,
                  delay = first + (turn_no - 1) * step, leave = "fade" })
          end
        end
      end
    end
    if aim then taps[#taps + 1] = { x = x, y = 2, w = w, h = 3, onTap = { actionType = "move", data = { seat = seat } } } end
  end

  -- The middle: the bid now, and whose turn it is; then the count.
  local b = s.bid
  local wide = 11
  local function line(id, y, h, child, w) put({ id = id, x = MID, y = y, w = w or wide, h = h, z = 6, enter = "fade", leave = "none", child = { type = "center", child = fit(child) } }) end
  if b and s.phase ~= "over" and not result then
    line("who", showing and 4.45 or 4.1, 0.9, text(showing and (s.res.caller == eyes and "You call LIAR on" or name_of(s, ctx, s.res.caller) .. " calls LIAR on")
      or (b.seat == eyes and "You say" or name_of(s, ctx, b.seat) .. " says"), 18, C.white))
    local fx, fy = place(s, me, b.seat)
    put({ id = "bid" .. b.id, x = MID, y = 5.45, w = 5.4, h = 1.8, z = 45, from = { x = fx, y = fy }, ms = 300, leave = "fade", child =
      { type = "center", child = fit(bid_text(b.n, b.f, 40, C.white)) } })
  elseif bidding then
    line("who", 5, 1.6, s.late and text("SUDDEN DEATH!", 24, C.coral, { family = "Orbitron", weight = "w800" }) or text(my_turn and "Make the first bid" or "No bid yet", 24, C.white, { family = "Orbitron", weight = "w800" }))
  end
  if showing then
    for i = 0, s.res.count do
      local over = i >= s.res.n
      put({ id = "sum" .. i, x = 10.7, y = 5.2, size = 2.3, z = 46 + i, shape = "circle", color = over and C.mint or C.gold, edge = C.ink, border = 0.05,
            child = counted(i, i == 0 and LIFT or first + (i - 1) * step, i < s.res.count and first + i * step, C.ink),
            delay = i == 0 and LIFT or first + (i - 1) * step, leave = "fade" })
    end
  end
  local banner
  do
    local label = arming and "PICK A PLAYER" or my_turn and "YOUR TURN" or string.upper(name_of(s, ctx, s.turn)) .. "'S TURN"
    if s.left and not arming then label = label .. "  " .. s.left end
    local hint = arming and "Tap the red ones" or s.late and "Now you lose ALL dice!" or price(s) == 2 and "Now you lose 2 dice!"
      or total(s) .. (my_turn and b and can_call(s, me) and " dice on the table. Go higher, or call LIAR" or " dice on the table")
    local bright = (my_turn or arming) and true or false
    local sign = bright and "touch_app_rounded" or "hourglass_top_rounded"
    if result then
      local best = result.winner and seat_of(s, result.winner)
      label, hint, bright, sign = best == nil and "NOBODY WINS" or best == eyes and "YOU WIN!" or string.upper(name_of(s, ctx, best)) .. " WINS!", result.forfeit and "Everybody else left" or "The last one with dice", best ~= nil and best == eyes, "flag_rounded"
    elseif showing then
      label, hint, bright, sign = "LIAR!", "Every " .. s.res.f .. " counts, and every 1", false, "campaign_rounded"
    end
    banner = { type = "banner", text = label, hint = hint, mine = bright, icon = sign }
  end

  -- The stolen die, seen by everybody, goes under the cup of the thief.
  local e = newest(s, me)
  if e and e.kind == "steal" and bidding and e.seat ~= me then
    local ax, ay = place(s, me, e.to)
    local bx, by = place(s, me, e.seat)
    put({ id = "loot" .. e.id, x = bx, y = by, size = 1.1, z = 19, from = { x = ax, y = ay }, arc = 1.4, ms = 520, shape = "box", radius = 0.22, color = C.back, edge = C.ink, border = 0.07, leave = "none" })
  end

  if result then
    local best = result.winner and seat_of(s, result.winner)
    line("who", 5, 2, text(best == nil and "NOBODY WINS" or best == eyes and "YOU WIN!" or string.upper(name_of(s, ctx, best)) .. " WINS!", 30,
      C.white, { family = "Orbitron", weight = "w800" }))
  elseif s.out[me] then
    line("ghost", 8.6, 2.4, { type = "column", mainAxisSize = "min", children = {
      text(s.idle[me] > 1 and "YOU FELL ASLEEP" or "YOU ARE OUT", 24, C.coral, { family = "Orbitron", weight = "w800" }), text(s.idle[me] > 1 and "out, but you can still cheat" or "but you can still cheat", 18, C.white) } }, 11)
  else
    put({ id = "wild", x = 10.2, y = MY_FOOT, w = 4, h = 1.1, z = 4, enter = "none", opacity = (s.gag[me] or s.out[me]) and 0 or 1, child =
      { type = "center", child = fit(row({ small_die(1, 22), text("  = any face", 16, C.white) })) } })
  end
  for i = #s.log, 1, -1 do effects_of(s, s.log[i], me, list) end

  local foot
  if showing and not result then foot = verdict(s, ctx, me)
  elseif bidding and not s.out[me] then foot = pad(s, ctx, me, my_turn and s.calm and not arming)
  else foot = { type = "sizedBox", height = PAD_H, child = { type = "center", child = text(result and "" or "Watch, or make trouble", 18, C.white) } } end
  return { type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch", children = {
    { type = "seats", items = plates, turn = bidding and s.turn or nil },
    { type = "sprites", cols = COLS, rows = ROWS, touch = false, items = items, taps = taps, effects = list,
      bands = { { y = (MINE + ROWS + 0.5) / 2, h = ROWS + 0.5 - MINE, color = C.page } } },
    banner,
    foot,
  } }
end

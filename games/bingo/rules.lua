-- Bingo, for 2 to 6 players, live on a clock.
--
-- Everybody has a card of 4 x 4 numbers. A ball comes every few seconds; tap its
-- number on your card. Four in a line, then BINGO: the line is shown to all, and
-- anybody may shout FAKE. The first to win two rounds wins the match.
--
-- Every clash, decided:
--   Two shout BINGO    the first one to reach the room counts. The other can
--                      shout again if that one was a fake.
--   Two shout FAKE     the first counts, the others do nothing.
--   A late tap         (that number has just gone from my card, the round is
--                      over) is taken and changes nothing.
--   A number that was  never called: wrong tap, the card is locked for two
--                      seconds. Else one could tap them all and see what sticks.
--   All balls are out  ten more seconds to find a line, then a new round.
--   Nobody plays       after 5 minutes the most rounds win.
--   Somebody leaves    their card is out; a line of theirs is not checked further.
--
-- Column k holds 8 numbers: 1-8, 9-16, 17-24, 25-32. Every phone has the whole
-- state, so `view` never tells anything of another card but the stamps the
-- others may know of (`open`): a secret stamp shows there only together with
-- the next honest one. A covered ball is drawn without its number.
--
-- Moves: { mark = square, n = number }, { bingo = round }, { fake = claim }.

local TICK = 250
manifest = {
  tick = TICK,
  cheats = {
    stamp  = { secret = true, cost = 15, cooldown = 10, target = "square", icon = "approval_rounded",
               description = "Stamp a number that was not called. Hope nobody shouts FAKE" },
    magic  = { secret = true, cost = 30, cooldown = 14, target = "square", icon = "auto_fix_high_rounded",
               description = "Turn one of your numbers into one that was called" },
    rig    = { secret = true, cost = 25, cooldown = 14, target = "none", icon = "sports_baseball_rounded",
               description = "The next ball is a number you need" },
    blind  = { cost = 20, cooldown = 14, target = "none", icon = "visibility_off_rounded",
               description = "Nobody but you sees this ball and the next 2" },
    sneeze = { cost = 20, cooldown = 14, target = "none", icon = "sick_rounded",
               description = "ACHOO! Blow 3 stamps off every other card" },
    switch = { cost = 20, cooldown = 14, target = "player", icon = "published_with_changes_rounded",
               description = "Change a stamped number on somebody's best line" },
    heist  = { super = true, target = "none", icon = "style_rounded",
               description = "Swap cards with the player closest to BINGO" },
  },
  rewards = { payback = 14 },
}

-- ═══ Numbers ════════════════════════════════════════════════════════════════

local SIDE, RANGE = 4, 8                -- a card is 4 x 4; numbers in each column
local BALLS = SIDE * RANGE
local DEAL = 10                         -- ticks before the first ball of a round
local PACE = { 13, 12, 11 }             -- ticks between balls: every round a bit faster
local CHECK, VERDICT, WON = 16, 8, 14   -- a line is checked; a fake is laughed at; a round is over
local REST = 40                         -- after the last ball
local LOCK, SHAME = 8, 4                -- ticks for a wrong tap; balls for a wrong FAKE
local STARS, LIMIT = 2, 1200            -- rounds to win; 5 minutes
local SEEN = 5                          -- balls that stay on the table

local LINES = { { 1, 6, 11, 16 }, { 4, 7, 10, 13 } }
for i = 1, SIDE do
  local across, down = {}, {}
  for k = 1, SIDE do across[k], down[k] = (i - 1) * SIDE + k, (k - 1) * SIDE + i end
  LINES[#LINES + 1], LINES[#LINES + 2] = across, down
end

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

local function index_of(list, v)
  for i = 1, #list do
    if list[i] == v then return i end
  end
  return nil
end

local function event(s, kind, seat, t)
  t = t or {}
  s.n = s.n + 1
  t.id, t.kind, t.seat = s.n, kind, seat
  s.log = { t, s.log[1], s.log[2], s.log[3] }
end

-- Something only this player may know of; the numbers of the others stay the same.
local function private(s, kind, seat, t)
  t = t or {}
  s.q = s.q + 1
  t.id, t.kind, t.seat = "q" .. s.q, kind, seat
  s.own[seat] = { t, s.own[seat][1], s.own[seat][2] }
end

-- Marks: 0 none, 1 stamped, 2 stamped but never called (the cheat).
local function new_round(s)
  s.round, s.phase, s.t, s.wait = s.round + 1, "play", 0, DEAL
  s.called, s.rig, s.claim = {}, {}, nil
  s.bag = {}
  for n = 1, BALLS do s.bag[n] = n end
  for seat = 1, #s.players do
    local card = {}
    for col = 1, SIDE do
      local pool = {}
      for k = 1, RANGE do pool[k] = (col - 1) * RANGE + k end
      while #pool > SIDE do table.remove(pool, math.random(#pool)) end
      for row = 1, SIDE do card[(row - 1) * SIDE + col] = pool[row] end
    end
    s.card[seat], s.mark[seat], s.open[seat] = card, {}, {}
    for i = 1, SIDE * SIDE do s.mark[seat][i], s.open[seat][i] = 0, false end
    s.lock[seat], s.blind[seat] = 0, 0
    s.late[seat], s.shame[seat] = s.shame[seat], 0
  end
  event(s, "round", 0)
end

function init(players)
  local s = { players = players, time = 0, n = 0, q = 0, round = 0, claims = 0, log = {}, own = {}, card = {}, mark = {}, open = {},
              stars = {}, out = {}, lock = {}, late = {}, shame = {}, blind = {}, slip = {} }
  for i = 1, #players do
    s.own[i], s.stars[i], s.out[i], s.shame[i] = {}, 0, false, 0
  end
  new_round(s)
  return s
end

-- The line with the most stamps: how many, and which squares.
local function best_line(s, seat)
  local most, line = -1, nil
  for _, l in ipairs(LINES) do
    local n = 0
    for _, i in ipairs(l) do
      if s.mark[seat][i] > 0 then n = n + 1 end
    end
    if n > most then most, line = n, l end
  end
  return most, line
end

-- What the others may know of my stamps is what they are now.
local function publish(s, seat)
  for i = 1, SIDE * SIDE do s.open[seat][i] = s.mark[seat][i] > 0 end
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil or s.out[seat] then return nil, "not a player" end
  if a.mark ~= nil then
    if not whole(a.mark, 1, SIDE * SIDE) then return nil, "tap a number" end
    if s.phase ~= "play" or s.lock[seat] > 0 or #s.called < s.late[seat] then return s end
    if s.card[seat][a.mark] ~= a.n or s.mark[seat][a.mark] > 0 then return s end
    if index_of(s.called, a.n) then
      s.mark[seat][a.mark] = 1
      publish(s, seat)
      private(s, "stamp", seat, { i = a.mark, line = best_line(s, seat) == SIDE })
    else
      s.lock[seat] = LOCK
      private(s, "wrong", seat, { i = a.mark })
    end
  elseif a.bingo ~= nil then
    if s.phase ~= "play" or a.bingo ~= s.round then return s end
    local n, line = best_line(s, seat)
    if n < SIDE then return nil, "you need 4 stamps in a line" end
    publish(s, seat)
    local nums, fake = {}, {}
    for k, i in ipairs(line) do nums[k], fake[k] = s.card[seat][i], s.mark[seat][i] == 2 end
    s.claims = s.claims + 1
    s.claim = { id = s.claims, seat = seat, line = line, nums = nums, fake = fake }
    s.phase, s.t = "check", 0
    event(s, "bingo", seat)
  elseif a.fake ~= nil then
    if s.phase ~= "check" or s.claim.id ~= a.fake or s.claim.seat == seat then return s end
    local claim, lie = s.claim, false
    for k = 1, SIDE do lie = lie or claim.fake[k] end
    claim.by, claim.lie = seat, lie
    s.t = 0
    if lie then
      s.phase = "verdict"
      event(s, "caught", claim.seat, { by = seat })
      for i = 1, SIDE * SIDE do s.mark[claim.seat][i] = 0 end
      publish(s, claim.seat)
    else
      s.shame[seat] = SHAME
      s.phase = "won"
      s.stars[claim.seat] = s.stars[claim.seat] + 1
      event(s, "won", claim.seat, { by = seat })
    end
  else
    return nil, "unknown move"
  end
  return s
end

local function next_ball(s)
  local n
  while #s.rig > 0 and not n do
    local want = table.remove(s.rig, 1)
    if index_of(s.bag, want.n) then n = want.n end
  end
  n = n or s.bag[math.random(#s.bag)]
  table.remove(s.bag, index_of(s.bag, n))
  s.called[#s.called + 1] = n
  s.wait = #s.bag == 0 and REST or PACE[math.min(s.round, #PACE)]
end

function outcome(s)
  local most, over = 0, s.time >= LIMIT and s.phase == "play"
  for i = 1, #s.players do
    if not s.out[i] then most = math.max(most, s.stars[i]) end
  end
  if most < STARS and not over then return nil end
  local ranking = {}
  for n = STARS, 0, -1 do
    local tied = {}
    for i = 1, #s.players do
      if not s.out[i] and s.stars[i] == n then tied[#tied + 1] = s.players[i] end
    end
    if #tied > 0 then ranking[#ranking + 1] = tied end
  end
  if #ranking[1] > 1 then return { draw = true, ranking = ranking, message = "Time is up" } end
  return { winner = ranking[1][1], ranking = ranking, message = most < STARS and "Time is up: the most rounds win" or nil }
end

function tick(s, ctx)
  if outcome(s) then return nil end
  s.time, s.t = s.time + 1, s.t + 1
  for i = 1, #s.players do s.lock[i] = math.max(0, s.lock[i] - 1) end
  if s.phase == "play" then
    s.wait = s.wait - 1
    if s.wait <= 0 then
      if #s.bag > 0 then next_ball(s) else new_round(s) end
    end
  elseif s.phase == "check" then
    if s.t >= CHECK then
      local claim, lie = s.claim, false
      for k = 1, SIDE do lie = lie or claim.fake[k] end
      claim.lie = lie
      s.phase, s.t = "won", 0
      s.stars[claim.seat] = s.stars[claim.seat] + 1
      event(s, "won", claim.seat, { lie = lie })
    end
  elseif s.phase == "verdict" then
    if s.t >= VERDICT then s.phase, s.t, s.claim, s.wait = "play", 0, nil, math.max(s.wait, 6) end
  elseif s.t >= WON then
    new_round(s)
  end
  return s
end

function leave(s, uid, ctx)
  local seat = seat_of(s, uid)
  if seat == nil or s.out[seat] then return s end
  s.out[seat] = true
  if s.phase == "check" and s.claim.seat == seat then s.phase, s.t, s.claim, s.wait = "play", 0, nil, math.max(s.wait, 6) end
  event(s, "leave", seat)
  return s
end

-- ═══ Cheats ═════════════════════════════════════════════════════════════════

local function playing(s, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil or s.out[seat] then return nil, "not a player" end
  if s.phase ~= "play" then return nil, "wait for the next ball" end
  return seat
end

function cheat_stamp(s, a, ctx)
  local seat, why = playing(s, ctx)
  if not seat then return nil, why end
  if not whole(a.mark, 1, SIDE * SIDE) then return nil, "tap a number on your card" end
  if s.mark[seat][a.mark] > 0 then return nil, "that one is stamped already" end
  -- Called after all? Then it is an honest stamp.
  s.mark[seat][a.mark] = index_of(s.called, s.card[seat][a.mark]) and 1 or 2
  private(s, "forged", seat, { i = a.mark })
  return s
end

-- The newest ball that is not on this card: what Magic turns a square into.
local function stray(s, seat)
  for k = #s.called, 1, -1 do
    if not index_of(s.card[seat], s.called[k]) then return s.called[k] end
  end
end

function cheat_magic(s, a, ctx)
  local seat, why = playing(s, ctx)
  if not seat then return nil, why end
  if not whole(a.mark, 1, SIDE * SIDE) then return nil, "tap a number on your card" end
  if s.mark[seat][a.mark] > 0 then return nil, "that one is stamped already" end
  local n = stray(s, seat)
  if not n then return nil, "wait for a ball you do not have" end
  s.card[seat][a.mark], s.mark[seat][a.mark] = n, 1
  private(s, "magic", seat, { i = a.mark })
  return s
end

function cheat_rig(s, a, ctx)
  local seat, why = playing(s, ctx)
  if not seat then return nil, why end
  -- Of the lines with the most stamps, one whose next number is still in the bag. Not one I rigged already.
  local most, want, mine = -1, nil, {}
  for _, w in ipairs(s.rig) do
    if w.seat == seat then mine[w.n] = true end
  end
  for _, l in ipairs(LINES) do
    local n, can = 0, nil
    for _, i in ipairs(l) do
      if s.mark[seat][i] > 0 then n = n + 1
      elseif not mine[s.card[seat][i]] and index_of(s.bag, s.card[seat][i]) then can = s.card[seat][i] end
    end
    if can and n > most then most, want = n, can end
  end
  if not want then return nil, "none of your numbers is left to rig" end
  s.rig[#s.rig + 1] = { n = want, seat = seat }
  private(s, "rig", seat)
  return s
end

function cheat_blind(s, a, ctx)
  local seat, why = playing(s, ctx)
  if not seat then return nil, why end
  if #s.called == 0 then return nil, "wait for the first ball" end
  if s.blind[seat] >= #s.called then return nil, "they are blind already" end
  s.blind[seat] = #s.called + 2
  event(s, "blind", seat)
  return s
end

function cheat_sneeze(s, a, ctx)
  local seat, why = playing(s, ctx)
  if not seat then return nil, why end
  local hit, off = {}, {}
  for k = 1, #s.players do
    off[k] = {}
    if k ~= seat and not s.out[k] then
      local have = {}
      for i = 1, SIDE * SIDE do
        if s.mark[k][i] > 0 then have[#have + 1] = i end
      end
      while #have > 0 and #off[k] < 3 do
        local i = table.remove(have, math.random(#have))
        s.mark[k][i] = 0
        off[k][#off[k] + 1] = i
      end
      if #off[k] > 0 then hit[#hit + 1] = s.players[k] end
      publish(s, k)
    end
  end
  if #hit == 0 then return nil, "their cards are still empty" end
  event(s, "sneeze", seat, { off = off })
  return s, { hit = hit }
end

function cheat_switch(s, a, ctx)
  local seat, why = playing(s, ctx)
  if not seat then return nil, why end
  if not whole(a.seat, 1, #s.players) or a.seat == seat or s.out[a.seat] then return nil, "tap another player" end
  local most, line = best_line(s, a.seat)
  if most == 0 then return nil, "their card is still empty" end
  local can = {}
  for _, i in ipairs(line) do
    if s.mark[a.seat][i] > 0 then can[#can + 1] = i end
  end
  local i = can[math.random(#can)]
  -- A number of the same colour that they do not have, not called if there is one.
  local first = (i - 1) % SIDE * RANGE
  local fresh, any = {}, {}
  for n = first + 1, first + RANGE do
    if not index_of(s.card[a.seat], n) then
      any[#any + 1] = n
      if index_of(s.bag, n) then fresh[#fresh + 1] = n end
    end
  end
  if #fresh == 0 then fresh = any end
  s.card[a.seat][i], s.mark[a.seat][i] = fresh[math.random(#fresh)], 0
  publish(s, a.seat)
  event(s, "swap", seat, { to = a.seat, i = i })
  return s, { hit = { s.players[a.seat] } }
end

function cheat_heist(s, a, ctx)
  local seat, why = playing(s, ctx)
  if not seat then return nil, why end
  local most, to = -1, nil
  for k = 1, #s.players do
    if k ~= seat and not s.out[k] then
      local n = best_line(s, k)
      if n > most then most, to = n, k end
    end
  end
  if best_line(s, seat) > most then return nil, "your card is the best one already" end
  s.card[seat], s.card[to] = s.card[to], s.card[seat]
  s.mark[seat], s.mark[to] = s.mark[to], s.mark[seat]
  s.slip[seat], s.slip[to], s.slipped = s.n + 1, s.n + 1, s.time
  publish(s, seat)
  publish(s, to)
  event(s, "heist", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

-- ═══ The screen ═════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { ink = "#121212", cell = "#33102A", dim = "#4A1A3C", page = "#1C0A17", back = "#C77BA8", white = "#FFFFFF", none = "#00000000",
            mint = "#98D8C8", coral = "#FF6B6B", gold = "#FFD93D", violet = "#B388FF", light = "#A7E1FB" }
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E", "#FFA07A", "#B388FF" }
-- The four columns of a card, and their balls.
local COLUMN = { "#FF6B6B", "#4FC3F7", "#FFD93D", "#A6E22E" }

local COLS, ROWS = 16, 17
local TOP, SQ, HIGH = 4.05, 3.9, 3.2    -- the card: its top, and the size of a square
local BALL = { x = 2.25, y = 2.2 }

local function text(data, size, color, opts)
  opts = opts or {}
  return { type = "text", data = data, textAlign = "center", maxLines = 1, overflow = "ellipsis", style = "bodyMedium",
           copyWithStyle = { fontSize = size, fontWeight = opts.weight or "w700", color = color, fontFamily = opts.family, height = 1.05 } }
end
local function title(data, size, color) return text(data, size, color, { family = "Orbitron", weight = "w900" }) end
local function center(child) return { type = "center", child = child } end
local function fit(child) return { type = "fittedBox", fit = "scaleDown", child = child } end

local function column_of(n) return COLUMN[(n - 1) // RANGE + 1] end
local function spot(i)
  return { x = 0.5 + 0.2 + ((i - 1) % SIDE + 0.5) * SQ, y = TOP + ((i - 1) // SIDE + 0.5) * HIGH }
end

local function adder(f, list)
  local n = 0
  return function(e)
    n = n + 1
    e.id = "e" .. f.id .. "." .. n
    list[#list + 1] = e
  end
end

local function effects_of(f, list, me, names)
  local add = adder(f, list)
  local at = { anchor = "seat" .. f.seat }
  local mid, ball = { x = 8.5, y = 10.4 }, { x = BALL.x, y = BALL.y }
  local k = f.kind
  if k == "round" then
    add({ sound = "go", buzz = "medium" })
    add({ fx = "shockwave", at = mid, size = 14, color = C.white })
  elseif k == "stamp" then
    add({ fx = "shockwave", at = spot(f.i), size = 4, color = SEAT[me], sound = "place", buzz = "light" })
    add({ fx = "sparks", at = spot(f.i), size = 3, color = SEAT[me], count = 12 })
    if f.line then
      add({ fx = "text", text = "LINE!", at = mid, size = 5, color = C.gold, delay = 120, sound = "coin", buzz = "heavy" })
      add({ fx = "confetti", at = mid, delay = 120 })
    end
  elseif k == "wrong" then
    add({ fx = "hit", at = spot(f.i), size = 3, color = C.coral, sound = "zap", buzz = "heavy" })
    add({ fx = "text", text = "NOT CALLED!", at = mid, size = 3, color = C.coral, ms = 900 })
  elseif k == "bingo" then
    add({ fx = "flash", color = C.gold, power = 0.8 })
    add({ fx = "shake", power = 1 })
    add({ fx = "text", text = "BINGO!", at = { x = 8.5, y = 5.6 }, size = 5.5, color = C.gold, ms = 1100, sound = "explode", buzz = "heavy" })
    add({ fx = "burst", at = at, size = 4, color = SEAT[f.seat], delay = 80 })
  elseif k == "caught" then
    add({ fx = "explode", at = mid, size = 5 })
    add({ fx = "shake", power = 1.4 })
    add({ fx = "flash", color = C.coral, power = 0.8 })
    add({ fx = "lightning", at = { anchor = "seat" .. f.by }, to = at, color = C.coral, ms = 500 })
    add({ fx = "smoke", at = at, size = 4, delay = 250 })
  elseif k == "won" then
    add({ fx = "coins", at = mid, to = at, count = 14 })
    add({ fx = "confetti", at = mid, sound = "coin", buzz = "medium" })
    if f.lie then add({ fx = "sparks", at = mid, size = 6, color = C.violet, count = 40, delay = 200, sound = "steal" }) end
    if f.by then add({ fx = "smoke", at = { anchor = "seat" .. f.by }, size = 3, delay = 250 }) end
  elseif k == "leave" then
    add({ fx = "smoke", at = at, size = 3 })
  elseif k == "forged" then
    add({ fx = "sparks", at = spot(f.i), size = 3, color = C.violet, count = 18, sound = "steal", buzz = "medium" })
    add({ fx = "text", text = "SHHH!", at = spot(f.i), size = 2.4, color = C.violet, ms = 900 })
  elseif k == "magic" then
    add({ fx = "lightning", at = ball, to = spot(f.i), color = C.violet, buzz = "medium" })
    add({ fx = "burst", at = spot(f.i), size = 3, color = C.violet, delay = 180 })
  elseif k == "rig" then
    add({ fx = "sparks", at = ball, size = 4, color = C.violet, count = 24, sound = "zap", buzz = "medium" })
    add({ fx = "text", text = "RIGGED!", at = { x = 4, y = BALL.y }, size = 2.4, color = C.violet, ms = 900 })
  elseif k == "blind" then
    add({ fx = "smoke", at = ball, size = 4, sound = "whoosh", buzz = "medium" })
    add({ fx = "text", text = "LIGHTS OUT!", at = { x = 8.5, y = BALL.y + 0.4 }, size = 2.8, color = C.white, ms = 900 })
  elseif k == "sneeze" then
    add({ fx = "text", text = "ACHOO!", at = f.seat == me and { x = 8.5, y = BALL.y + 0.6 } or mid, size = 5, color = C.mint, ms = 1000, sound = "explode", buzz = "heavy" })
    add({ fx = "shake", power = 1.2 })
    for seat = 1, #f.off do
      if #f.off[seat] > 0 then
        if seat == me then
          add({ fx = "beam", at = at, to = mid, color = C.mint, ms = 400, sound = false })
          for n, i in ipairs(f.off[seat]) do add({ fx = "burst", at = spot(i), size = 3, color = SEAT[me], delay = 180 + n * 90 }) end
        else
          add({ fx = "burst", at = { anchor = "seat" .. seat }, size = 3, color = C.mint, delay = 200, sound = false })
        end
      end
    end
  elseif k == "swap" then
    local to = f.to == me and spot(f.i) or { anchor = "seat" .. f.to }
    add({ fx = "lightning", at = at, to = to, color = C.coral, sound = "steal", buzz = "medium" })
    add({ fx = "text", text = "SWITCH!", at = to, size = 2.4, color = C.coral, delay = 200, ms = 900 })
  elseif k == "heist" then
    local mine = f.seat == me or f.to == me
    add({ fx = "flash", color = C.violet, power = 0.8 })
    add({ fx = "shake", power = 1.6, sound = "whoosh", buzz = "heavy" })
    add({ fx = "lightning", at = at, to = { anchor = "seat" .. f.to }, color = C.violet, ms = 600 })
    add({ fx = "burst", at = { anchor = "seat" .. f.to }, size = 4, color = C.violet, delay = 250, sound = "steal" })
    add({ fx = "text", text = f.to == me and "HEY! MY CARD!" or "CARD HEIST!", at = mid, size = mine and 3.4 or 2.8, color = C.gold, delay = 250, ms = 1300 })
  end
end

-- One plate per player: the rounds they won, and a tiny card with the stamps they show.
local function plates(s, ctx, me, seat, aim, result)
  local items = {}
  local dot = #s.players > 4 and 8 or 9
  for k = 1, #s.players do
    local rows = {}
    for r = 0, SIDE - 1 do
      local row = {}
      for c = 1, SIDE do
        local on = s.open[k][r * SIDE + c]
        row[c] = { type = "container", width = dot, height = dot - 1, margin = 0.5, decoration = { color = on and SEAT[k] or C.white, borderRadius = 2 } }
      end
      rows[r + 1] = { type = "row", mainAxisSize = "min", children = row }
    end
    local card = { type = "container", padding = 1.5, decoration = { color = C.ink, borderRadius = 4 }, child = { type = "column", mainAxisSize = "min", children = rows } }
    local target = aim and k ~= me and not s.out[k] and best_line(s, k) > 0
    items[k] = { seat = k, name = k == me and seat and "You" or ctx.names[s.players[k]] or "Player " .. k, value = tostring(s.stars[k]), icon = "star_rounded", out = s.out[k] or nil, under = true,
                 aim = target or nil, onTap = target and { actionType = "move", data = { seat = k } } or nil,
                 child = card }
  end
  return { type = "seats", items = items, me = me }
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local seat = seat_of(s, ctx.me)
  local me = seat or 1
  local alive = seat and not s.out[me] and not result
  local arming = alive and ctx.arming or nil
  local items, taps, list = {}, {}, {}
  local function add(t) items[#items + 1] = t return t end
  local function name(k) return k == me and seat and "YOU" or string.upper(ctx.names[s.players[k]] or "PLAYER " .. k) end
  local count, claim = #s.called, s.claim

  -- ── the balls ──
  add({ id = "rail", x = 8.5, y = BALL.y, w = 15.6, h = 3.1, z = 0, shape = "box", radius = 0.5, color = C.cell, enter = "none" })
  local function hidden(k)
    for p = 1, #s.players do
      if p ~= me and s.blind[p] >= k and s.blind[p] - 2 <= k and count <= s.blind[p] then return true end
    end
    return false
  end
  -- A small violet sign for the one who did it: "the others cannot read this ball".
  local function sign(t, x, y, icon)
    t.x, t.y, t.size, t.shape, t.color, t.edge, t.border, t.icon, t.ink = x, y, 1.25, "circle", C.violet, C.ink, 0.06, icon, C.ink
    return add(t)
  end
  local mine = seat and s.blind[me] or 0
  for k = math.max(1, count - SEEN + 1), count do
    local n, back, dark = s.called[k], count - k, hidden(k)
    local d = back == 0 and 3.3 or 2.15
    add({ id = "ball" .. s.round .. "." .. k, x = back == 0 and BALL.x or 3.0 + back * 2.45, y = BALL.y, size = d, z = 10 - back, shape = "circle",
          color = dark and C.back or column_of(n), edge = back == 0 and C.white or C.ink, border = back == 0 and 0.06 or 0.05, ink = C.ink, change = "flip",
          text = not dark and tostring(n) or nil, icon = dark and "visibility_off_rounded" or nil, ms = 350, style = "glide",
          from = back == 0 and { x = -3, y = BALL.y } or nil, leave = "fade" })
    if count <= mine and k >= mine - 2 then
      local x = back == 0 and BALL.x + 1.25 or 3.0 + back * 2.45 + 0.75
      sign({ id = "hid" .. s.round .. "." .. k, z = 11, ms = 350, style = "glide", enter = "pop", leave = "fade" }, x, BALL.y - 0.95, "visibility_off_rounded")
    end
    if back == 0 and s.phase == "play" then list[#list + 1] = { id = "c" .. s.round .. "." .. k, fx = "shockwave", at = { x = BALL.x, y = BALL.y }, size = 4, delay = 300,
      color = dark and C.back or column_of(n), sound = "pop", buzz = "tick" } end
  end
  -- My rigged ball waits at the end of the rail. Only I see it.
  for _, w in ipairs(seat and s.rig or {}) do
    if w.seat == me and index_of(s.bag, w.n) then
      add({ id = "rigged" .. w.n, x = 15.0, y = BALL.y + 0.2, size = 2.0, z = 6, shape = "circle", color = column_of(w.n), edge = C.violet, border = 0.12, ink = C.ink,
            text = tostring(w.n), enter = "pop", leave = "fade" })
      sign({ id = "rigsign" .. w.n, z = 11, enter = "pop", leave = "fade" }, 15.6, BALL.y - 0.95, "sports_baseball_rounded")
    end
  end
  if count == 0 then
    add({ id = "ready", x = 8.5, y = BALL.y, w = 15, h = 2.6, z = 5, shape = "none", child = center(title("ROUND " .. s.round, 24, C.white)) })
  end

  -- ── my card ──
  local forced = seat and #s.called < s.late[me]
  local locked = alive and (s.lock[me] > 0 or forced)
  local most, line = best_line(s, me)
  local slip = s.slip[me]
  local id = "r" .. s.round .. (slip and "h" .. slip or "") .. "."
  add({ id = "card", x = 8.5, y = TOP + 2 * HIGH, w = 15.9, h = 4 * HIGH + 0.3, z = 1, shape = "box", radius = 0.04, color = C.ink, edge = arming and arming ~= "switch" and C.coral or SEAT[me], border = 0.012, enter = "none" })
  for i = 1, seat and SIDE * SIDE or 0 do
    local p, n, m = spot(i), s.card[me][i], s.mark[me][i]
    local col = (i - 1) % SIDE + 1
    local target = s.phase == "play" and (arming == "stamp" or arming == "magic" and stray(s, me)) and m == 0
    -- A new card flies in square by square: from above, or from who had it.
    add({ id = id .. i, x = p.x, y = p.y, w = SQ - 0.2, h = HIGH - 0.2, z = 2, shape = "box", radius = 0.12, color = locked and C.dim or C.white,
          edge = target and C.coral or column_of(n), border = 0.07, from = { x = p.x, y = -4 }, delay = (i - 1) * 35, ms = 380, leave = "fall", change = "flip", bump = n })
    add({ id = id .. "n" .. i, x = p.x, y = p.y, size = 2.5, z = 6, shape = "none", text = tostring(n), ink = locked and m == 0 and C.white or C.ink,
          from = { x = p.x, y = -4 }, delay = (i - 1) * 35, ms = 380, leave = "fall" })
    if m > 0 then
      -- The stamp: a big round blot in my colour. A fake one has a violet edge, only for me.
      add({ id = id .. "m" .. i, x = p.x, y = p.y, size = 2.75, z = 4, shape = "circle", color = SEAT[me], edge = m == 2 and C.violet or C.ink, border = m == 2 and 0.13 or 0.05,
            leave = "burst", delay = slip and s.time - s.slipped < 2 and i * 35 + 380 or nil, pulse = most == SIDE and index_of(line, i) and s.phase == "play" and not result or nil })
      if m == 2 then
        add({ id = id .. "f" .. i, x = p.x + 1.35, y = p.y - 1, size = 1.1, z = 7, delay = slip and s.time - s.slipped < 2 and i * 35 + 380 or nil, shape = "circle", color = C.violet, edge = C.ink, border = 0.06, icon = "approval_rounded", ink = C.ink })
      end
    end
    if alive and s.phase == "play" and arming ~= "switch" and (arming and target or not arming and m == 0 and not locked) then
      taps[#taps + 1] = { x = p.x, y = p.y, w = SQ, h = HIGH, onTap = { actionType = "move", data = { mark = i, n = n } } }
    end
  end
  if locked and s.phase == "play" then
    add({ id = "lock", x = 8.5, y = TOP + 2 * HIGH, w = 9, h = 3, z = 30, shape = "none", child = { type = "container", alignment = "center",
          decoration = { color = C.coral, borderRadius = 12, border = { color = C.ink, width = 3 } }, child = { type = "row", mainAxisSize = "min", children = {
            { type = "icon", icon = "lock_rounded", size = 24, color = C.ink }, { type = "sizedBox", width = 6 },
            title(forced and (s.late[me] - count) .. (s.late[me] - count == 1 and " BALL" or " BALLS") or "LOCKED", 20, C.ink) } } } })
  end

  -- ── somebody's line, for all to check ──
  if claim then
    local lie = s.phase ~= "check" and claim.lie
    local tone = (s.phase == "check" or lie) and C.white or C.mint
    local y = TOP + 2 * HIGH
    local head, foot = name(claim.seat) .. (claim.seat == me and seat and " HAVE BINGO!" or " HAS BINGO!"), ""
    if s.phase == "check" then foot = claim.seat == me and "Keep a straight face..." or "Were all 4 called?"
    elseif s.phase == "verdict" then head, foot = "CAUGHT!", name(claim.seat) .. (claim.seat == me and seat and " LOSE" or " LOSES") .. " ALL STAMPS"
    elseif lie then head, foot = "IT WAS A FAKE!", "Nobody noticed. Haha!"
    else head, foot = "TRUE!", claim.by and name(claim.by) .. (claim.by == me and seat and " WERE" or " WAS") .. " WRONG" or name(claim.seat) .. (claim.seat == me and seat and " WIN" or " WINS") .. " THE ROUND" end
    local body = {}
    for k, n in ipairs(claim.nums) do
      local bad = lie and claim.fake[k]
      body[#body + 1] = { type = "padding", padding = { left = 3, right = 3 }, child = { type = "container", width = 54, height = 54, alignment = "center",
        decoration = { color = bad and C.ink or column_of(n), borderRadius = 27, border = { color = bad and C.coral or C.ink, width = bad and 5 or 3 } }, child = title(tostring(n), 23, bad and C.white or C.ink) } }
    end
    local left = math.max(0, CHECK - s.t) / CHECK
    add({ id = "claim" .. claim.id, x = 8.5, y = y, w = 15.4, h = 9.6, z = 40, shape = "none", enter = "pop", leave = "fade", bump = s.phase,
          child = { type = "container", alignment = "center", padding = 6, decoration = { color = tone, borderRadius = 14, border = { color = lie and C.coral or C.ink, width = lie and 8 or 3 } },
            child = fit({ type = "column", mainAxisSize = "min", children = {
              title(head, 22, C.ink), { type = "sizedBox", height = 8 }, { type = "row", mainAxisSize = "min", children = body }, { type = "sizedBox", height = 8 },
              text(foot, 20, C.ink), { type = "sizedBox", height = 5 },
              { type = "container", width = 240, height = 8, alignment = "centerLeft", decoration = { color = s.phase == "check" and C.back or tone, borderRadius = 4 },
                child = { type = "container", width = s.phase == "check" and math.max(1, 240 * left) or 1, height = 8, decoration = { color = s.phase == "check" and C.ink or tone, borderRadius = 4 } } },
            } }) } })
    if s.phase == "check" and s.t % 4 == 1 then list[#list + 1] = { id = "h" .. claim.id .. "." .. s.t, sound = "tick", buzz = "light" } end
  end

  -- ── words and keys ──
  local status, hint, lit = "", "", false
  local can = alive and s.phase == "play" and most == SIDE and not arming
  local judge = alive and s.phase == "check" and claim.seat ~= me and not arming
  if result then
    local best = result.winner and seat_of(s, result.winner)
    status, hint = best and name(best) .. (best == me and seat and " WIN!" or " WINS!") or "A DRAW", result.message or best and s.stars[best] >= STARS and "2 rounds won" or ""
    lit = best == me
  elseif seat and s.out[me] then status = "YOU LEFT"
  elseif s.phase == "check" then
    lit = judge
    status, hint = judge and "TRUE OR FAKE?" or "THEY ARE CHECKING...", judge and "Wrong: your card starts the next round locked" or "Will anybody shout FAKE?"
  elseif s.phase == "verdict" then status, hint = "WHAT A CHEATER", "The round goes on"
  elseif s.phase == "won" then status, hint = "ROUND " .. s.round .. " IS OVER", "The first to win 2 rounds wins"
  elseif arming == "magic" and not stray(s, me) then status, hint = "NOT YET", "Magic needs a ball that is not on your card"
  elseif can then status, hint, lit = "TAP BINGO!", "Quick, before somebody else does", true
  elseif locked then status, hint = "LOCKED", forced and "You shouted FAKE at a true line" or "Tap only numbers that were called"
  elseif count == 0 then status, hint = "GET READY", "Four in a line, then tap BINGO"
  else status, hint, lit = most == 3 and "ONE TO GO!" or "STAMP YOUR NUMBERS", "Is the ball on your card? Tap it", true end

  for i = #s.log, 1, -1 do effects_of(s.log[i], list, me) end
  if seat then
    for i = #s.own[me], 1, -1 do effects_of(s.own[me][i], list, me) end
  end

  local function key(words, color, on, data, flex)
    return { type = "expanded", flex = flex, child = { type = "motion", scale = 1, from = { scale = on and 0.94 or 1 }, loop = on or nil, curve = on and "sine" or nil, ms = 450, child =
      { type = "key", text = words, color = color, height = 52, onTap = on and { actionType = "move", data = data } or nil } } }
  end
  return { type = "column", children = {
    plates(s, ctx, me, seat, arming == "switch" and s.phase == "play", result),
    { type = "sprites", cols = COLS, rows = ROWS, label = "Bingo", items = items, taps = taps, effects = list },
    { type = "banner", text = status, hint = hint, mine = lit },
    { type = "row", children = { key("BINGO!", C.gold, can, { bingo = s.round }, 3), { type = "sizedBox", width = 8 }, key("FAKE!", C.coral, judge, { fake = claim and claim.id }, 2) } },
  } }
end

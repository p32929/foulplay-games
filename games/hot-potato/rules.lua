-- Hot Potato, a live game on the clock for 2 to 6 players.
--
-- A bomb goes round the table and nobody knows when it blows up. Whoever has it
-- then loses a life; no lives left = out, and the last one in wins.
--
--   You have the bomb   tap the button with the sign that is on it, twice, then
--                       tap who gets it. A wrong button locks yours for a moment.
--   You do not          match 3 signs and your gloves are ready: the next bomb can
--                       be thrown on at once. After that, coins hop over the buttons.
--   You are out         a ghost: coins still hop, and ghosts can still cheat.
--
-- Everybody who can be decided about, decided:
--   Fuse ends in the air        it blows up in the hands of who catches it; at a party the
--                               ones in the air go off with the others and hit nobody.
--   Two bombs in one pair of hands   the one that came first is thrown first.
--   A blast                     the clock stands still for everybody while it lasts.
--   Everybody left is hit       it does not count, or nobody would win.
--   Who holds a bomb leaves     it flies to somebody else.
--   Nobody taps                 the bomb blows up where it is: the match always ends.
--   A tap from an older picture its number (q) is old: it does nothing.
--
-- The real fuse (`fuse`) is on every phone. The screen only uses `age`, how long the
-- bomb has been burning, except for who paid to peek.

local TICK = 200
local LIVES = { 0, 4, 3, 3, 2, 2 }      -- by how many play, so a match is neither over at once nor endless
manifest = {
  -- For `foulplay check --full`: everybody sees the decoy fly, but it looks like a real throw.
  check = { shown = { decoy = true } },
  tick = TICK,
  rewards = { move_coins = 3, move_gap = 800, max_coins = 200, meter_cheat = 18, meter_hit = 6 },
  cheats = {
    burn   = { cost = 30, cooldown = 16, target = "none", icon = "local_fire_department_rounded",
               description = "Burn 4 seconds off the fuse while somebody else has the bomb" },
    glue   = { cost = 25, cooldown = 16, target = "player", icon = "back_hand_rounded",
               description = "Glue the bomb to one player's hands: 3 more signs to get it off" },
    mirror = { cost = 25, cooldown = 16, secret = true, target = "none", icon = "u_turn_left_rounded",
               description = "The next bomb thrown at you flies straight back" },
    jumble = { cost = 20, cooldown = 16, target = "player", icon = "shuffle_rounded",
               description = "One player's buttons run around until they get rid of a bomb" },
    decoy  = { cost = 20, cooldown = 16, secret = true, target = "player", icon = "theater_comedy_rounded",
               description = "Throw a fake bomb at one player. Only you can see it is fake" },
    peek   = { cost = 10, cooldown = 16, secret = true, target = "none", icon = "visibility_rounded",
               description = "See how many seconds are really left, until the next blast" },
    party  = { super = true, target = "none", icon = "celebration_rounded",
               description = "Everybody else gets a real bomb, and all bombs blow up together" },
  },
}

local START = 18                   -- ticks before the first bomb
local FLY, DROP = 4, 4             -- ticks a bomb is in the air
local FUSE, SPREAD = 50, 45        -- a fuse is 50 to 95 ticks: 10 to 19 seconds
local DUEL, DUEL_SPREAD = 40, 35   -- with two players left
local SWELL = 2                    -- it swells up, too late to throw
local PAUSE, SHOW = 14, 9          -- ticks a blast lasts, and the last one before the result
local NEED, GLOVE, GLUE = 2, 3, 3  -- signs to match: to throw, for the gloves, for the glue
local LOCK = 4                     -- ticks after a wrong button
local COIN_GAP, COIN = 6, 3        -- a coin hops up this long after the last tap; what it pays
local BURN, DECOY = 20, 40
local HOT = 65                     -- how old the bombs of a party look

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

-- Everybody still in; without `but`.
local function alive(s, but)
  local list = {}
  for i = 1, #s.players do
    if not s.out[i] and i ~= but then list[#list + 1] = i end
  end
  return list
end

local function any(list) return list[math.random(#list)] end

-- What just happened, for the screen to play once. The last eight, newest first.
local function event(s, kind, seat, e)
  e = e or {}
  s.n = s.n + 1
  e.id, e.kind, e.seat = s.n, kind, seat
  table.insert(s.log, 1, e)
  s.log[9] = nil
end

-- ── bombs ───────────────────────────────────────────────────────────────────

-- The bomb a player is working on: the one that landed first.
local function in_hands(s, seat)
  for _, b in ipairs(s.bombs) do
    if b.at == seat and b.fly == 0 then return b end
  end
  return nil
end

-- Another sign to match, never the same twice: a double tap is not a right answer.
local function new_sign(s, seat)
  local k = math.random(3)
  if k >= s.want[seat] then k = k + 1 end
  s.want[seat] = k
  s.q[seat] = s.q[seat] + 1
end

local function send(s, b, from, to)
  b.from, b.at, b.fly, b.need, b.stuck, b.sent = from, to, FLY, NEED, false, b.age
  -- To the end of the list: the last to arrive is thrown last.
  local rest = {}
  for _, o in ipairs(s.bombs) do
    if o.id ~= b.id then rest[#rest + 1] = o end
  end
  rest[#rest + 1] = b
  s.bombs = rest
end

local function new_bomb(s, from, to, fuse)
  s.made = s.made + 1
  local b = { id = s.made, from = from, at = to, fly = from == 0 and DROP or FLY, need = NEED, age = 0, sent = 0, fuse = fuse,
              swell = 0, fake = 0, stuck = false, party = false }
  s.bombs[#s.bombs + 1] = b
  return b
end

local function land(s, b)
  local seat = b.at
  if s.mirror[seat] and b.from ~= 0 and b.from ~= seat then
    s.mirror[seat] = false
    local to = is_in(s, b.from) and b.from or any(alive(s, seat))
    send(s, b, seat, to)
    event(s, "mirror", seat, { to = to, bomb = b.id })
    return
  end
  local first = in_hands(s, seat) == b
  b.need = s.glove[seat] >= GLOVE and 0 or NEED
  s.glove[seat] = 0
  if s.glue[seat] then
    s.glue[seat], b.stuck, b.need = false, true, b.need + GLUE
  end
  b.hit = s.t
  if first then
    new_sign(s, seat)
    s.coin[seat], s.free[seat] = 0, s.t + 1
  end
end

-- A seat that is out keeps no bombs.
local function rehome(s, seat)
  local left = alive(s)
  if #left == 0 then return end
  for _, b in ipairs(s.bombs) do
    if b.at == seat then
      b.from, b.at, b.fly, b.need, b.stuck, b.sent = seat, any(left), FLY, NEED, false, b.age
    end
  end
end

-- Everything in `blown` goes off at once.
local function blast(s, blown)
  local hit, seen, gone = {}, {}, {}
  for _, b in ipairs(blown) do
    gone[b.id] = true
    if not seen[b.at] then
      seen[b.at] = true
      hit[#hit + 1] = b.at
    end
  end
  local keep = {}
  for _, b in ipairs(s.bombs) do
    -- The bombs of a party go off together; one in the air then hits nobody.
    if not gone[b.id] and not (b.party and blown[1].party) then keep[#keep + 1] = b end
  end
  s.bombs = keep
  local spared = #hit == #alive(s)
  local dead = {}
  for _, seat in ipairs(hit) do
    if not spared then s.lives[seat] = s.lives[seat] - 1 end
    if s.lives[seat] == 0 then
      s.out[seat] = true
      dead[#dead + 1] = seat
    end
  end
  if #dead > 0 then s.ko[#s.ko + 1] = dead end
  for _, seat in ipairs(dead) do
    s.glue[seat], s.jumble[seat], s.mirror[seat], s.glove[seat] = false, false, false, 0
    rehome(s, seat)
  end
  if #alive(s) < 2 then s.bombs = {} end     -- the winner's hands are free for the cup
  for i = 1, #s.players do
    s.peek[i], s.coin[i], s.lock[i], s.free[i] = false, 0, 0, s.t + PAUSE
  end
  s.hurt, s.pause, s.wait = hit, PAUSE, 2
  event(s, "boom", hit[1], { hit = hit, dead = dead, spared = spared })
end

-- ── the rules ───────────────────────────────────────────────────────────────

function init(players)
  local s = { players = players, t = 0, n = 0, made = 0, log = {}, bombs = {}, ko = {}, hurt = {}, pause = 0, wait = START,
              out = {}, lives = {}, glove = {}, want = {}, q = {}, lock = {}, free = {}, coin = {}, pad = {},
              glue = {}, jumble = {}, mirror = {}, peek = {} }
  for i = 1, #players do
    s.out[i], s.lives[i], s.glove[i] = false, LIVES[#players], 0
    s.want[i], s.q[i], s.lock[i], s.free[i] = math.random(4), 0, 0, START - 4
    s.coin[i], s.pad[i] = 0, { 1, 2, 3, 4 }       -- coin: the button it is on; pad: the sign on each button
    s.glue[i], s.jumble[i], s.mirror[i], s.peek[i] = false, false, false, false
  end
  return s
end

-- What the buttons of a player are for right now.
local function mode(s, seat)
  if s.pause > 0 then return "wait" end
  if s.out[seat] then return "coins" end
  local b = in_hands(s, seat)
  if b then return b.swell > 0 and "wait" or b.need > 0 and "signs" or "throw" end
  for _, o in ipairs(s.bombs) do
    if o.at == seat then return "incoming" end
  end
  return s.glove[seat] >= GLOVE and "coins" or "signs"
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "not a player" end
  local now = mode(s, seat)
  if a.to ~= nil then
    local b = in_hands(s, seat)
    if now ~= "throw" or b.id ~= a.bomb then return nil, "you have no bomb to throw" end
    if not whole(a.to, 1, #s.players) or not is_in(s, a.to) or a.to == seat then return nil, "pick somebody else" end
    send(s, b, seat, a.to)
    s.jumble[seat], s.pad[seat], s.free[seat] = false, { 1, 2, 3, 4 }, s.t + 2
    new_sign(s, seat)
    event(s, "throw", seat, { to = a.to, bomb = b.id })
    return s
  end
  if a.q ~= s.q[seat] then return nil, "too late" end
  if a.coin == true then
    if now ~= "coins" or s.coin[seat] == 0 then return nil, "no coin there" end
    local st = ctx.stats and ctx.stats[ctx.uid]
    event(s, "coin", seat, { at = s.coin[seat], full = st ~= nil and st.earned >= 200 })
    s.coin[seat], s.q[seat], s.free[seat] = 0, s.q[seat] + 1, s.t + COIN_GAP
    return s
  end
  if not whole(a.sign, 1, 4) or now ~= "signs" then return nil, "nothing to match" end
  if s.lock[seat] > 0 then return nil, "wait a moment" end
  local b = in_hands(s, seat)
  if a.sign ~= s.want[seat] then
    s.lock[seat] = LOCK
    event(s, "wrong", seat, { sign = a.sign })
    new_sign(s, seat)
    return s
  end
  if b then b.need = b.need - 1 else s.glove[seat] = s.glove[seat] + 1 end
  local full = b and b.need == 0 or not b and s.glove[seat] >= GLOVE
  event(s, "right", seat, { sign = a.sign, full = full, bomb = b ~= nil })
  if b and full then b.stuck = false end
  new_sign(s, seat)
  s.free[seat] = s.t + (full and not b and COIN_GAP or 2)
  return s
end

function tick(s, ctx)
  s.t = s.t + 1
  if s.pause > 0 then
    s.pause = s.pause - 1
    if s.pause == 0 then s.hurt = {} end
    if s.pause == PAUSE - SHOW and #alive(s) == 1 then event(s, "won", alive(s)[1]) end
    return s
  end
  if #alive(s) < 2 then return s end

  for i = 1, #s.players do
    if s.lock[i] > 0 then s.lock[i] = s.lock[i] - 1 end
    local now = mode(s, i)
    if now == "coins" and s.coin[i] == 0 and s.t >= s.free[i] and s.t > START then
      s.coin[i] = math.random(4)
    elseif now == "signs" and s.jumble[i] and s.t % 4 == 0 then
      -- Every button moves on by one or two places, so none stays where it was.
      local by, p, old = math.random(3), {}, s.pad[i]
      for k = 1, 4 do p[k] = old[(k + by - 1) % 4 + 1] end
      s.pad[i] = p
    end
  end

  local blown, poof, came = {}, {}, {}
  for _, b in ipairs(s.bombs) do
    if b.swell > 0 then
      b.swell = b.swell - 1
      if b.swell == 0 then blown[#blown + 1] = b end
    else
      b.age, b.fuse = b.age + 1, math.max(0, b.fuse - 1)
      if b.fly > 0 then
        b.fly = b.fly - 1
        if b.fly == 0 then came[#came + 1] = b end
      elseif b.fuse == 0 then
        if b.fake > 0 then poof[#poof + 1] = b else b.swell = SWELL end
      end
    end
  end
  for _, b in ipairs(came) do land(s, b) end
  for _, b in ipairs(poof) do
    for k = #s.bombs, 1, -1 do
      if s.bombs[k].id == b.id then table.remove(s.bombs, k) end
    end
    event(s, "poof", b.at, { by = b.fake })
    new_sign(s, b.at)
    s.free[b.at] = s.t + 2
  end
  if #blown > 0 then
    blast(s, blown)
    return s
  end

  -- One bomb, or two while five or more are in.
  local left, real = alive(s), 0
  for _, b in ipairs(s.bombs) do
    if b.fake == 0 then real = real + 1 end
  end
  if real < (#left >= 5 and 2 or 1) then
    s.wait = s.wait - 1
    if s.wait <= 0 then
      local free = {}
      for _, i in ipairs(left) do
        local busy = i == s.last
        for _, b in ipairs(s.bombs) do busy = busy or b.at == i end
        if not busy then free[#free + 1] = i end
      end
      local to = any(#free > 0 and free or left)
      local duel = #left == 2
      new_bomb(s, 0, to, (duel and DUEL or FUSE) + math.random(0, duel and DUEL_SPREAD or SPREAD))
      s.last, s.wait = to, 20
      event(s, "drop", to, { bomb = s.made })
    end
  end
  return s
end

-- Gone for good: out, on the last place, and the bomb flies to somebody else.
function leave(s, uid, ctx)
  local seat = seat_of(s, uid)
  if seat == nil or s.out[seat] then return s end
  s.out[seat], s.lives[seat] = true, 0
  s.glue[seat], s.jumble[seat], s.mirror[seat], s.glove[seat], s.coin[seat] = false, false, false, 0, 0
  for _, b in ipairs(s.bombs) do
    if b.at == seat and b.swell > 0 then b.swell, b.fuse = 0, 15 end     -- not fair to who gets it now
  end
  rehome(s, seat)
  event(s, "leave", seat)
  return s
end

-- Places: the last one in, then who went out last. Who left is not named: last.
function outcome(s, ctx)
  local left = alive(s)
  if #left > 1 or s.pause > PAUSE - SHOW then return nil end
  if #left == 0 then return { draw = true, message = "Nobody is left" } end
  local ranking = { s.players[left[1]] }
  for k = #s.ko, 1, -1 do
    local place = {}
    for i, seat in ipairs(s.ko[k]) do place[i] = s.players[seat] end
    ranking[#ranking + 1] = #place > 1 and place or place[1]
  end
  return { winner = ranking[1], ranking = ranking, message = "The last one standing wins" }
end

-- ── cheats ──────────────────────────────────────────────────────────────────

-- The seat of who cheats, or nil and why not. Ghosts may.
local function cheater(s, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "not a player" end
  if s.made == 0 then return nil, "wait for the first bomb" end
  if #alive(s) < 2 then return nil, "it is over" end
  return seat
end

-- Can `name` be used on this seat?
local function can_hit(s, name, by, seat)
  if s.made == 0 or not is_in(s, seat) or seat == by or #alive(s) < 2 then return false end
  if name == "jumble" then return not s.jumble[seat] end
  if name == "glue" then
    local b = in_hands(s, seat)
    if b then return not b.stuck and b.swell == 0 end
    return not s.glue[seat]
  end
  return true
end

local function victim(s, a, ctx, name)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if not whole(a.seat, 1, #s.players) or a.seat == seat then return nil, "pick somebody else" end
  if not is_in(s, a.seat) then return nil, "they are out" end
  if not can_hit(s, name, seat, a.seat) then return nil, "they have that already" end
  return seat, a.seat
end

function cheat_burn(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  local best
  for _, b in ipairs(s.bombs) do
    if b.at ~= seat and b.fake == 0 and b.swell == 0 and (best == nil or b.fuse < best.fuse) then best = b end
  end
  if best == nil then return nil, #s.bombs > 0 and "not while YOU have the bomb" or "wait for the next bomb" end
  best.fuse, best.age = math.max(best.fly + 3, best.fuse - BURN), best.age + BURN // 2
  event(s, "burn", seat, { to = best.at, bomb = best.id })
  return s, { hit = { s.players[best.at] } }
end

function cheat_glue(s, a, ctx)
  local seat, to = victim(s, a, ctx, "glue")
  if seat == nil then return nil, to end
  local b = in_hands(s, to)
  if b then
    b.stuck, b.need = true, b.need + GLUE
    new_sign(s, to)
    s.free[to] = s.t + 2
  else
    s.glue[to] = true
  end
  event(s, "glue", seat, { to = to, now = b ~= nil })
  return s, { hit = { s.players[to] } }
end

function cheat_jumble(s, a, ctx)
  local seat, to = victim(s, a, ctx, "jumble")
  if seat == nil then return nil, to end
  s.jumble[to] = true
  s.pad[to] = { 3, 4, 1, 2 }
  event(s, "jumble", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_decoy(s, a, ctx)
  local seat, to = victim(s, a, ctx, "decoy")
  if seat == nil then return nil, to end
  local age = 0
  for _, b in ipairs(s.bombs) do age = math.max(age, b.age) end
  local b = new_bomb(s, seat, to, DECOY)
  b.fake, b.age, b.sent = seat, age, age                  -- as nervous as the real one
  event(s, "decoy", seat, { to = to, bomb = b.id })
  return s, { hit = { s.players[to] } }
end

function cheat_mirror(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if s.out[seat] then return nil, "nobody throws at a ghost" end
  if s.mirror[seat] then return nil, "your mirror is still up" end
  s.mirror[seat] = true
  event(s, "shield", seat)
  return s, { hit = {} }
end

function cheat_peek(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if s.peek[seat] then return nil, "you see it already" end
  s.peek[seat] = true
  event(s, "peek", seat)
  return s, { hit = {} }
end

function cheat_party(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  local fuse, hit = math.random(38, 50), {}
  for _, b in ipairs(s.bombs) do
    if b.fake == 0 and b.swell == 0 then b.fuse, b.age, b.party = fuse, math.max(b.age, HOT), true end
  end
  for _, to in ipairs(alive(s, seat)) do
    local b = new_bomb(s, seat, to, fuse)
    b.age, b.sent, b.party = HOT, HOT, true
    hit[#hit + 1] = s.players[to]
  end
  event(s, "party", seat)
  return s, { hit = hit }
end

-- ═══ the screen ═════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { ink = "#121212", cell = "#33102A", dim = "#4A1A3C", back = "#C77BA8", page = "#1C0A17", none = "#00000000",
            mint = "#98D8C8", coral = "#FF6B6B", sky = "#4FC3F7", yellow = "#FFD93D", white = "#FFFFFF",
            slime = "#A6E22E", fire = "#FF7A2A", violet = "#B388FF" }
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E", "#FFA07A", "#B388FF" }
local COLS, ROWS = 12, 13

-- The four signs: a shape and a colour each.
local SIGN = { { "star", "#FFD93D" }, { "diamond", "#4FC3F7" }, { "triangle", "#A6E22E" }, { "circle", "#FF0099" } }

-- Where the others sit, by how many there are: along the top of an oval, from
-- my left hand round to my right.
local ANGLE = { { 270 }, { 222, 318 }, { 196, 270, 344 }, { 184, 240, 300, 356 }, { 180, 230, 270, 310, 360 } }
local CX, CY, RX, RY = 6.5, 4.95, 4.5, 3.3      -- RX: a wider oval puts the outer gloves over the screen edge
local MY_Y, MY_BOMB = 9.2, 7.05
local BAND, PAD_Y = 10.55, 12.0      -- where the dark strip starts, and my buttons on it

-- Place and scale of a seat, and place and size of a bomb in its hands.
local function seat_at(s, me, seat)
  if seat == me then return 6.5, MY_Y, 1.25, 6.5, MY_BOMB, 3.1 end
  local m = #s.players - 1
  local a = math.rad(ANGLE[m][(seat - me - 1) % #s.players + 1])
  local x, y = CX + RX * math.cos(a), CY + RY * math.sin(a)
  local k = m <= 2 and 1.2 or m == 3 and 1.1 or m == 4 and 1 or 0.9
  local dx, dy = CX - x, CY + 1.8 - y
  local d = math.sqrt(dx * dx + dy * dy)
  return x, y, k, x + dx / d * 1.45 * k, y + dy / d * 1.45 * k, 2.0 * k
end

-- How nervous a bomb looks: only from how long it has burned, never from the fuse.
local function heat(age) return age < 22 and 1 or age < 42 and 2 or age < HOT - 5 and 3 or 4 end
local BEAT = { 5, 3, 2, 1 }            -- ticks between two beats
local BALL = { C.ink, "#4B3020", "#994919", "#FF7A2A" }

-- One player, drawn from circles. `o`: mood ("ok", "scared", "ko", "ghost"), look = { x, y } where the
-- eyes go, hands = { x, y, x, y } from the middle, gloves, glued, style, ms, z, turn, opacity.
local function draw_player(items, id, x, y, k, color, o)
  local c, n = math.cos((o.turn or 0) * 2 * math.pi), math.sin((o.turn or 0) * 2 * math.pi)
  local function put(name, px, py, w, h, col, shape, more)
    local p = more or {}
    p.id, p.x, p.y = id .. name, x + (px * c - py * n) * k, y + (px * n + py * c) * k
    p.w, p.h, p.color, p.shape = w * k, h * k, col, shape
    p.rotate, p.opacity = (p.rotate or 0) + (o.turn or 0), o.opacity
    p.z, p.style, p.ms = o.z + (p.z or 0), o.style, o.ms
    items[#items + 1] = p
  end
  local mood = o.mood
  if mood == "ghost" then color, o.edge = C.back, color end      -- a pale shade, its edge still says who
  local ko = mood == "ko"
  local squash = o.squash and 1.14 or 1
  put("b", 0, 0, 2 * squash, 2 / squash, ko and C.dim or color, "circle", { bump = o.bump, edge = o.edge or C.ink, border = 0.045 })
  local big = mood == "scared" and 1.2 or 1
  for i = -1, 1, 2 do
    local e = i < 0 and "l" or "r"
    if ko then
      put("e" .. e, i * 0.42, -0.2, 1.15, 1.15, C.white, "none", { text = "X", z = 1 })
    else
      put("e" .. e, i * 0.4, -0.2, 0.62 * big, (o.blink and 0.1 or 0.7) * big, C.white, "circle", { z = 1 })
      if not o.blink then
        put("p" .. e, i * 0.4 + o.look[1] * 0.14, -0.2 + o.look[2] * 0.16, 0.3, 0.32, C.ink, "circle", { z = 2 })
      end
    end
  end
  if mood == "ok" then put("m", 0, 0.42, 0.6, 0.14, C.ink, "box", { z = 1, radius = 0.5 })
  else put("m", 0, 0.5, 0.42, ko and 0.3 or 0.5, C.ink, "circle", { z = 1 }) end
  if o.hands then
    for i = 1, 3, 2 do
      put(i == 1 and "h" or "j", o.hands[i], o.hands[i + 1], o.gloves and 0.95 or 0.66, o.gloves and 0.95 or 0.66,
        o.glued and C.slime or o.gloves and C.mint or color, "circle",
        { z = 6, edge = C.ink, border = 0.09 })
    end
  end
end

-- A bomb: ball, neck, fuse, spark. All parts travel together.
local function draw_bomb(s, items, b, me, x, y, size)
  local id, h = "b" .. b.id, heat(b.age)
  local beat = b.fly == 0 and s.t % BEAT[h] == 0 and (h < 4 or s.t % 2 == 0)
  local k = size * (b.swell > 0 and (b.swell == 2 and 1.3 or 1.55) or beat and 1.03 + h * 0.035 or 1)
  local reach = b.swell > 0 and k or size
  local style, ms, arc, from = "glide", 130, 0, nil
  if b.fly > 0 then
    if b.from == 0 then style, ms, from = "drop", 640, { x = 6.5, y = -4 }
    else
      -- Across the table in a high arc; towards or away from me flatter, or it would hang in the air.
      local _, _, _, _, v = seat_at(s, me, b.from)
      style, ms, arc = "hop", 560, math.max(0.7, 2.6 - 0.4 * math.abs(v - y))
    end
  elseif b.hit == s.t then
    y, ms = y + 0.45, 90                 -- the hands give way
  end
  local fx, fy
  if from == nil and b.from > 0 then
    local _, _, _, u, v = seat_at(s, me, b.from)
    fx, fy = u, v                        -- a bomb a cheat made comes from the cheater
  end
  local function put(name, px, py, w, hh, color, shape, more)
    local p = more or {}
    p.id, p.x, p.y, p.w, p.h, p.color, p.shape = id .. name, x + px * reach, y + py * reach, w * k, hh * k, color, shape
    p.z, p.style, p.ms, p.arc = 60 + (p.z or 0) + (b.fly > 0 and 20 or 0), style, ms, arc
    if from then p.from = { x = from.x + px * reach, y = from.y + py * reach }
    elseif fx and b.fly > 0 then p.from = { x = fx + px * reach, y = fy + py * reach } end
    p.leave = "none"
    items[#items + 1] = p
  end
  -- The parts stay where they are on the bomb from one throw to the next (`reach`, and the
  -- fuse as long as when it was thrown): one that still moves would fly on another curve.
  local burn = 1 - math.min(b.sent, 95) / 130
  if b.stuck then put("g", 0, 0.16, 1.3, 1.06, C.slime, "circle", { z = -1 }) end
  put("n", 0.3, -0.42, 0.3, 0.26, C.ink, "box", { rotate = 0.1, z = -0.5, edge = C.white, border = 0.14 })
  put("f", 0.4, -0.5 - 0.16 * burn, 0.09, 0.42 * burn, "#FFD0BC", "box", { rotate = 0.08, z = -0.6 })
  local color = b.swell > 0 and "#FFEC9E" or h == 4 and beat and C.yellow or BALL[h]
  put("", 0, 0, 1, 1, color, "circle", { edge = C.white, border = 0.045,
    trail = b.fly > 0 and C.fire or nil })
  put("s", 0.46, -0.56 - 0.34 * burn, 0.34 + h * 0.06, 0.34 + h * 0.06, C.yellow, "star", { spin = 0.8, edge = C.fire, border = 0.12, z = 2 })
  if b.at ~= me or b.fly > 0 then
    -- A cross face, until I have to read a sign there.
    put("l", -0.17, -0.04, 0.24, 0.13, h == 4 and C.ink or "#FFBC94", "box", { rotate = 0.07, z = 1, radius = 0.4 })
    put("r", 0.17, -0.04, 0.24, 0.13, h == 4 and C.ink or "#FFBC94", "box", { rotate = -0.07, z = 1, radius = 0.4 })
    put("m", 0, 0.22, 0.3, 0.07, h == 4 and C.ink or "#FFBC94", "box", { z = 1, radius = 0.4 })
  end
  -- Secrets, only for who cheated.
  if b.fake == me then put("t", 0, 0.52, 1.5, 0.62, C.violet, "box", { edge = C.ink, border = 0.06, z = 4, radius = 0.5 })
    put("w", 0, 0.52, 1.2, 1.2, C.ink, "none", { text = "FAKE", z = 5 })
  elseif s.peek[me] and b.swell == 0 then
    put("t", -0.42, -0.42, 0.52, 0.52, C.yellow, "circle", { text = b.fake > 0 and "X" or tostring((b.fuse + 4) // 5), ink = C.ink, z = 4 })
  end
end

local function draw_sign(items, id, k, x, y, size, z, more)
  local p = more or {}
  p.id, p.x, p.y, p.size, p.z, p.shape, p.color = id, x, y, size, z, SIGN[k][1], SIGN[k][2]
  p.edge, p.border = C.ink, 0.06
  items[#items + 1] = p
end

local function text(data, size, color, family, spacing)
  return { type = "text", data = data, textAlign = "center", maxLines = 1, overflow = "ellipsis", style = "bodyMedium",
           copyWithStyle = { fontSize = size, fontWeight = "w700", color = color, fontFamily = family, letterSpacing = spacing } }
end

local function button_x(slot) return slot * 3 - 1 end

-- The banner: its words, the line under them, its icon, and true when I have something to do.
local function hint(s, me, now, result, arming, name)
  local bad, wait, live = "warning_rounded", "hourglass_top_rounded", "bolt_rounded"
  if result then
    local best = result.winner and seat_of(s, result.winner)
    return best == nil and "A DRAW!" or best == me and "YOU WIN!" or string.upper(name(best)) .. " WINS!", result.forfeit and "Everybody else left" or "The last one in", "flag_rounded", best == me
  end
  if arming then return "PICK A PLAYER", "Tap the red ones", "touch_app_rounded", true end
  if s.pause > 0 then
    for _, seat in ipairs(s.hurt) do
      if seat == me then return s.out[me] and "YOU ARE OUT!" or "OUCH!", s.out[me] and "But you can still cheat" or "That was a life", bad end
    end
    if s.out[me] then return "SERVES THEM RIGHT!", "Keep cheating", wait end
    if in_hands(s, me) then return "YOURS IS STILL BURNING!", "Get rid of it", bad end
    return "PHEW! NOT YOU", "The next bomb is coming", live
  end
  if s.lock[me] > 0 then return "WRONG SIGN!", "Wait a moment", "close_rounded" end
  local b = in_hands(s, me)
  if now == "throw" then return "NOW TAP WHO GETS IT!", "Quick, before it goes off", "touch_app_rounded", true end
  if now == "wait" then return "TOO LATE!", "It goes off", bad end
  if now == "incoming" then return "INCOMING!", "It is coming to you", bad end
  if s.out[me] then return "GHOST! KEEP CHEATING", "You are out, your cheats are not", live end
  if b then return b.stuck and "GLUED!" or "MATCH THE SIGN!", b.need .. " to go, then throw it", "touch_app_rounded", true end
  if now == "coins" then return "GLOVES ON! GRAB COINS", "With gloves you throw faster", live, true end
  if s.made == 0 and s.t < START then return "GET READY...", "Tap the sign you see", wait end
  return "GET YOUR GLOVES", "Tap the sign you see: " .. (GLOVE - s.glove[me]) .. " to go", live, true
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
    local x, y, _, bx, by = seat_at(s, me, e.seat)
    -- A decoy looks, sounds and feels exactly like a real throw.
    if e.kind == "throw" or e.kind == "mirror" or e.kind == "decoy" then
      local id, for_me = "b" .. e.bomb, e.to == me
      if e.kind == "mirror" then
        fx({ fx = "shockwave", at = { x = bx, y = by }, color = C.sky, size = 3, sound = "zap", buzz = "medium" })
        fx({ fx = "text", at = { x = 6.5, y = 4.3 }, text = "RIGHT BACK!", color = C.sky, size = 1.7 })
      else
        fx({ fx = "burst", at = { x = bx, y = by }, color = SEAT[e.seat], size = 1.3, sound = "whoosh", buzz = mine and "medium" or false })
        if mine then fx({ fx = "kick", angle = 0.75, power = 0.8 }) end
      end
      -- The catch: it has weight.
      if for_me then
        fx({ fx = "hit", land = id, size = 3, power = 1.2, color = C.coral, sound = "hit", buzz = "heavy" })
        fx({ fx = "kick", land = id, angle = 0.25, power = 1.6 })
      else
        fx({ fx = "shockwave", land = id, size = 1.8, color = SEAT[e.to], sound = "place", buzz = false })
      end
    elseif e.kind == "drop" then
      fx({ fx = "shockwave", land = "b" .. e.bomb, size = mine and 4 or 2.5, color = C.fire, sound = "place", buzz = mine and "heavy" or "light" })
      fx({ fx = "smoke", land = "b" .. e.bomb, size = 1.5 })
      if mine then fx({ fx = "kick", land = "b" .. e.bomb, angle = 0.25, power = 1.4 }) end
      fx({ sound = "go" })
    elseif e.kind == "right" and mine then
      fx({ fx = "burst", at = { x = 6.5, y = by }, color = SIGN[e.sign][2], size = e.full and 2.6 or 1.6, sound = e.full and "go" or "pop", buzz = e.full and "medium" or "light" })
      if e.full and not e.bomb then fx({ fx = "text", at = { x = 6.5, y = MY_BOMB + 0.6 }, text = "READY!", color = C.mint, size = 1.4 }) end
    elseif e.kind == "right" and e.full and not e.bomb then
      fx({ fx = "sparks", at = { x = x, y = y }, color = C.mint, size = 1.4, count = 10 })
    elseif e.kind == "wrong" and mine then
      fx({ fx = "shake", power = 0.4, sound = "hit", buzz = "heavy" })
    elseif e.kind == "coin" and mine then
      local at = { x = button_x(e.at), y = PAD_Y }
      fx({ fx = "coins", at = at, count = 3 })
      if not e.full then fx({ fx = "text", at = at, text = "+" .. COIN, color = C.yellow, size = 1.3 }) end
    elseif e.kind == "boom" then
      local me_too = false
      for k, seat in ipairs(e.hit) do
        local _, _, _, u, v = seat_at(s, me, seat)
        me_too = me_too or seat == me
        fx({ fx = "explode", at = { x = u, y = v }, size = seat == me and 7 or 5, power = 1.4, delay = (k - 1) * 130, count = #e.hit > 2 and 14 or nil,
             sound = k == 1 and "explode" or "hit", buzz = k == 1 and "heavy" or false })
        fx({ fx = "shockwave", at = { x = u, y = v }, size = 6, color = C.fire, delay = (k - 1) * 130 + 60 })
        fx({ fx = "smoke", at = { x = u, y = v }, size = 3, delay = (k - 1) * 130 + 350 })
      end
      fx({ fx = "flash", color = C.fire, power = me_too and 0.9 or 0.5 })
      fx({ fx = "shake", power = me_too and 1.6 or 1 })
      fx({ fx = "text", at = { x = 6.5, y = 4.4 }, text = #e.hit > 1 and "BOOM! BOOM!" or "BOOM!", color = C.yellow, size = 3, ms = 1000, delay = 80 })
      if e.spared then
        fx({ fx = "text", at = { x = 6.5, y = 6.2 }, text = "ALL HIT: NO LIFE LOST", color = C.mint, size = 1.2, ms = 1500, delay = 900 })
      elseif #e.dead > 0 then
        local who = #e.dead > 1 and #e.dead .. " ARE" or e.dead[1] == me and "YOU ARE" or string.upper(string.sub(ctx.names[s.players[e.dead[1]]] or "PLAYER", 1, 12)) .. " IS"
        fx({ fx = "text", at = { x = 6.5, y = 6 }, text = who .. " OUT!", color = C.coral, size = 1.7, ms = #alive(s) > 1 and 1400 or 700, delay = 1100, sound = "steal" })
      end
    elseif e.kind == "poof" then
      fx({ fx = "confetti", at = { x = bx, y = by }, count = 30, sound = "pop", buzz = mine and "medium" or false })
      fx({ fx = "smoke", at = { x = bx, y = by }, size = 2 })
      fx({ fx = "text", at = { x = 6.5, y = 4.4 }, text = mine and "IT WAS A FAKE!" or "FAKE!", color = C.violet, size = 1.7, ms = 1000 })
    elseif e.kind == "won" then
      fx({ fx = "confetti", at = { x = x, y = y - 1 }, count = 90 })
      fx({ fx = "shockwave", at = { x = x, y = y }, color = C.yellow, size = 5 })
      fx({ fx = "text", at = { x = 6.5, y = 4.4 }, text = "LAST ONE IN!", color = C.yellow, size = 2, ms = 1800, sound = "go" })
    elseif e.kind == "leave" then
      fx({ fx = "smoke", at = { x = x, y = y }, size = 2.5, sound = "whoosh" })
    elseif e.kind == "burn" then
      fx({ fx = "fire", at = { sprite = "b" .. e.bomb }, size = 2.6, ms = 900, buzz = e.to == me and "heavy" or false })
      fx({ fx = "beam", at = { x = x, y = y }, to = { sprite = "b" .. e.bomb }, color = C.fire, sound = false })
    elseif e.kind == "glue" then
      local _, _, _, u, v = seat_at(s, me, e.to)
      fx({ fx = "burst", at = { x = u, y = v }, color = C.slime, size = 3, count = 40, sound = "place", buzz = e.to == me and "heavy" or false })
      fx({ fx = "shockwave", at = { x = u, y = v }, color = C.slime, size = 2.5, delay = 80 })
    elseif e.kind == "jumble" then
      local u, v = seat_at(s, me, e.to)
      if e.to == me then u, v = 6.5, PAD_Y end
      fx({ fx = "shockwave", at = { x = u, y = v }, color = C.violet, size = e.to == me and 7 or 3, sound = "whoosh", buzz = e.to == me and "heavy" or false })
      fx({ fx = "sparks", at = { x = u, y = v }, color = C.violet, size = 2 })
    elseif e.kind == "shield" and mine then
      fx({ fx = "shockwave", at = { x = x, y = y }, color = C.sky, size = 4, sound = "zap" })
    elseif e.kind == "peek" and mine then
      fx({ fx = "glow", at = { x = 6.5, y = 4.9 }, color = C.yellow, size = 5, sound = "go" })
    elseif e.kind == "party" then
      fx({ fx = "confetti", at = { x = 6.5, y = 3 }, count = 60 })
      fx({ fx = "text", at = { x = 6.5, y = 4.6 }, text = "BOMB PARTY!", color = C.yellow, size = 2.4, ms = 1300, sound = "fire", buzz = "heavy" })
      fx({ fx = "shake", power = 1.2, delay = 560, sound = "hit" })
    end
  end
  -- The ticking, faster and faster. For who holds it the phone ticks along.
  if s.pause == 0 and #alive(s) > 1 then
    local hot, mine = 0, false
    for _, b in ipairs(s.bombs) do
      if b.swell == 0 then hot = math.max(hot, heat(b.age)) end
      mine = mine or b.at == me
      if b.swell == SWELL then
        list[#list + 1] = { id = "w" .. b.id, fx = "glow", at = { sprite = "b" .. b.id }, color = "#FFEC9E", size = 4, ms = 400, sound = "fire", buzz = b.at == me and "heavy" or false }
      elseif heat(b.age) >= 3 and s.t % 3 == 0 and b.fly == 0 then
        list[#list + 1] = { id = "z" .. b.id .. "." .. s.t, fx = "sparks", at = { sprite = "b" .. b.id .. "s" }, color = C.yellow, count = 7, size = 1.2 }
      end
    end
    if hot > 0 and s.t % BEAT[hot] == 0 then
      list[#list + 1] = { id = "t" .. s.t, sound = "tick", buzz = mine and (hot >= 3 and "light" or "tick") or false }
    end
  end
  return list
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s, ctx)
  local me = seat_of(s, ctx.me) or 1
  local arming = not result and ctx.arming or nil
  local now = mode(s, me)
  local mine = in_hands(s, me)
  local items, taps = {}, {}
  local function add(t) items[#items + 1] = t end

  -- The table keeps its colour. The older the oldest bomb, the redder its edge; my strip gets one when I have one.
  local h, target = 1, nil
  for _, b in ipairs(s.bombs) do h = math.max(h, heat(b.age)) end
  if s.pause > 0 or result then h = 1 end
  local danger = not result and #alive(s) > 1 and (mine or now == "incoming")
  local blink = s.t % 2 == 0
  add({ id = "table", x = CX, y = CY + 0.4, w = 7.6, h = 4.2, z = 1, shape = "circle", enter = "none",
        color = C.cell, edge = ({ C.cell, "#4B3020", "#994919", blink and C.coral or "#994040" })[h], border = 0.045 })
  if arming then
    add({ id = "frame", x = 6.5, y = 5.45, w = 12, h = 9.8, z = 0.5, shape = "box", radius = 0.045, color = C.none, edge = C.coral, border = 0.013, enter = "fade", leave = "fade" })
  end
  if danger then
    add({ id = "mat", x = 6.5, y = PAD_Y, w = 12, h = 3, z = 2, shape = "box", radius = 0.12, enter = "none", leave = "none", ms = 200, color = C.none, edge = blink and C.coral or "#994040", border = 0.05 })
  end

  -- Everybody looks at the bomb that comes to them, or else at the oldest one.
  for _, b in ipairs(s.bombs) do
    if target == nil or b.age > target.age then target = b end
  end
  local held, squashed, plates = {}, {}, {}
  for _, b in ipairs(s.bombs) do
    if b.fly == 0 then held[b.at] = true end
    if b.hit == s.t then squashed[b.at] = true end
  end

  local throwing = now == "throw" and not arming and not result
  local since = PAUSE - s.pause
  for seat = 1, #s.players do
    local x, y, k, bx, by, bs = seat_at(s, me, seat)
    local ghost, color = s.out[seat], SEAT[seat]
    local hurt = false
    if s.pause > 0 then
      for _, i in ipairs(s.hurt) do hurt = hurt or i == seat end
    end
    local aim = arming and can_hit(s, arming, me, seat)
    local pick = throwing and seat ~= me and not ghost
    local o = { mood = ghost and "ghost" or "ok", z = seat == me and 30 or 10, style = "flow", look = { 0, 0 },
                opacity = 1, bump = s.lives[seat], glued = s.glue[seat], squash = squashed[seat],
                gloves = s.glove[seat] >= GLOVE, blink = (s.t + seat * 7) % 19 == 0 }
    if target then
      local _, _, _, u, v = seat_at(s, me, target.at)
      local dx, dy = u - x, v - y
      local d = math.max(0.1, math.sqrt(dx * dx + dy * dy))
      o.look = { dx / d, dy / d }
      if held[seat] then o.look = { (bx - x) / 1.6, (by - y) / 1.6 } end
    end
    local px, py, pk = x, y, k
    if hurt and since < PAUSE - 5 then
      -- Knocked out of the seat, head over heels: the others off the table, me into the screen.
      o.mood, o.gloves, o.opacity, o.blink = "ko", false, 1, false
      o.z = 90
      if seat == me then
        local p = math.min(since, 3) / 3
        px, py, pk = 6.5, MY_Y - 4 * p + math.max(0, since - 5) * 1.8, k * (1 + 1.1 * p)
        o.turn = since < 3 and since * 0.33 or (since % 2 == 0 and 0.02 or -0.02)
        if since >= 8 then o.opacity = 0 end
      else
        local dx = x < 6 and -1 or x > 7 and 1 or (seat % 2 == 0 and 1 or -1)
        px, py = x + dx * since * 0.85, y - since * 1.5 + since * since * 0.33
        o.turn = dx * since * 0.21
        if since >= 7 then o.opacity = 0 end
      end
    elseif hurt then
      o.style = since == PAUSE - 5 and "drop" or "flow"
      o.ms = o.style == "drop" and 260 or nil
      o.squash = since == PAUSE - 4
    elseif ghost then
      py = y + math.sin(s.t * 0.35 + seat) * 0.18
    elseif held[seat] and s.pause == 0 then
      o.mood = "scared"
      px = x + (blink and 0.05 or -0.05) * h
    end
    -- Hands: under the bomb, up to catch, or at rest.
    if o.mood ~= "ko" and not ghost then
      local ux, uy = (bx - x) / k, (by - y) / k
      if held[seat] and s.pause == 0 then
        local w = bs / k * 0.5
        local d = math.sqrt(ux * ux + uy * uy)
        local nx, ny = -uy / d * w, ux / d * w
        o.hands = { ux + nx, uy + ny + 0.12, ux - nx, uy - ny + 0.12 }
      elseif seat == me then o.hands = { -1.15, -0.35, 1.15, -0.35 }
      else o.hands = { -1.0, 0.45, 1.0, 0.45 } end
    end
    if aim or pick then
      local c = C.coral
      add({ id = "ring" .. seat, x = x, y = y, size = 2.5 * k, z = 9, shape = "circle", color = C.cell, edge = c, border = 0.08, pulse = true })
      if pick then add({ id = "arrow" .. seat, x = x, y = y + 1.35 * k, size = 1.0, z = 45, icon = "touch_app_rounded", color = C.white, pulse = true }) end
      taps[#taps + 1] = { x = x, y = y, w = #s.players >= 5 and 3 or 3.8, h = #s.players >= 5 and 3.2 or 4,
        onTap = { actionType = "move", data = aim and { seat = seat } or { to = seat, bomb = mine.id } } }
    end
    if result and result.winner == s.players[seat] then
      add({ id = "cup", x = x, y = y - 1.5 * k, size = 1.5 * k, z = 75, icon = "emoji_events_rounded", color = C.yellow, pulse = true })
    end
    draw_player(items, "u" .. seat, px, py, pk, color, o)
    -- Whose buttons run around, for the others: who has it sees the buttons (`mixed`).
    if s.jumble[seat] and seat ~= me and not ghost then
      add({ id = "mixed" .. seat, x = x - 1.3 * k, y = y - 0.6 * k, size = 1.1 * k, z = 50, shape = "circle", color = C.violet, edge = C.ink, border = 0.07, icon = "shuffle_rounded", ink = C.ink, pulse = true })
    end

    -- The plate: name and lives.
    local hearts, name = {}, seat == me and "You" or ctx.names[s.players[seat]] or "Player " .. seat
    for i = 1, LIVES[#s.players] do
      local full = i <= s.lives[seat]
      hearts[i] = { type = "motion", curve = "bump", from = { scale = 1 }, scale = 1.4, ms = 400, replay = full and 0 or 1, child =
        { type = "icon", icon = "favorite_rounded", size = 19, color = full and C.coral or seat == me and C.back or "#994040" } }
    end
    plates[seat] = { seat = seat, name = name, out = ghost, under = true, aim = (aim or pick) and true or nil,
      child = ghost and text(ctx.left and ctx.left[s.players[seat]] and "left" or "out", 17, seat == me and C.ink or C.white)
        or { type = "fittedBox", fit = "scaleDown", child = { type = "row", mainAxisSize = "min", children = hearts } },
      onTap = (aim or pick) and { actionType = "move", data = aim and { seat = seat } or { to = seat, bomb = mine.id } } or nil }
  end

  -- Bombs. A second one in the same hands sits beside the first.
  local count = {}
  for _, b in ipairs(s.bombs) do
    local _, _, _, bx, by, bs = seat_at(s, me, b.at)
    local n = count[b.at] or 0
    count[b.at] = n + 1
    if n > 0 then
      bx, by, bs = bx + (bx > 6.6 and -1 or 1) * (0.35 + 0.5 * math.min(n, 2)) * bs, by + (0.4 * math.max(0, n - 2) - 0.1) * bs, bs * 0.72
    end
    draw_bomb(s, items, b, me, bx, by, bs)
  end

  -- My side: what I carry, the sign to match, four buttons.
  local play = not result and not arming
  if s.mirror[me] then add({ id = "mirror", x = 9.3, y = MY_Y - 0.1, size = 1.5, z = 50, shape = "circle", color = C.sky, edge = C.ink, border = 0.06, icon = "u_turn_left_rounded", ink = C.ink, pulse = true }) end
  if s.jumble[me] then add({ id = "mixed", x = 10.9, y = MY_Y - 0.1, size = 1.5, z = 50, shape = "circle", color = C.violet, edge = C.ink, border = 0.06, icon = "shuffle_rounded", ink = C.ink, pulse = true }) end
  if now == "signs" and not result then
    local size = mine and 1.95 or 2.2
    local y = MY_BOMB
    add({ id = "card", x = 6.5, y = y, size = size, z = 70, shape = mine and "circle" or "box", radius = 0.14, color = C.white, bump = s.q[me], leave = "fade",
          edge = C.ink, border = 0.05, ms = 120 })
    draw_sign(items, "want" .. s.want[me], s.want[me], 6.5, y, size * 0.68, 71, { leave = "none" })
    if not mine then
      for i = 1, GLOVE do
        add({ id = "pip" .. i, x = 8.3, y = y + (2 - i) * 0.72, size = 0.6, z = 50, shape = "circle", color = i <= s.glove[me] and C.mint or C.dim, edge = C.ink, border = 0.12, bump = i <= s.glove[me] and 1 or 0 })
      end
    end
  end
  local locked = s.lock[me] > 0
  if now == "throw" then
    for i = 1, 3 do
      add({ id = "up" .. i, x = i * 3 + 0.5, y = PAD_Y + (blink and -0.25 or 0.1), size = 2.8, z = 40, icon = "keyboard_double_arrow_up_rounded", color = C.coral, style = "flow" })
    end
  else
    local on = now == "signs"
    for slot = 1, 4 do
      local sign = s.pad[me][slot]
      local x = button_x(slot)
      add({ id = "pad" .. sign, x = x, y = PAD_Y, w = 2.75, h = 2.6, z = 40, shape = "box", radius = 0.14, ms = 220,
            color = on and not locked and C.white or C.dim, edge = locked and C.coral or C.none, border = locked and 0.05 or 0 })
      draw_sign(items, "sign" .. sign, sign, x, PAD_Y, 1.7, 41, { ms = 220 })
      if on and play and not locked and s.t >= s.free[me] then
        taps[#taps + 1] = { x = x, y = PAD_Y, w = 3, h = 3.4, onTap = { actionType = "move", data = { sign = sign, q = s.q[me] } } }
      end
    end
    if now == "coins" and s.coin[me] > 0 and not result then
      local x = button_x(s.coin[me])
      add({ id = "coin" .. s.q[me], x = x, y = PAD_Y, size = 2.3, z = 45, shape = "circle", color = C.yellow, edge = C.ink, border = 0.045, text = "+" .. COIN, ink = C.ink, leave = "none", pulse = true })
      if play then
        taps[#taps + 1] = { x = x, y = PAD_Y, w = 3, h = 3.4, onTap = { actionType = "move", data = { coin = true, q = s.q[me] } } }
      end
    end
  end

  local line, note, pic, lit = hint(s, me, now, result, arming, function(seat) return ctx.names[s.players[seat]] or "Player " .. seat end)
  return { type = "column", children = {
    { type = "seats", items = plates, me = me },
    { type = "sprites", cols = COLS, rows = ROWS, flow = TICK, each = { ms = 180, style = "glide" },
      bands = { { y = (BAND + ROWS + 0.5) / 2, h = ROWS + 0.5 - BAND, color = C.page } },
      items = items, taps = taps, effects = effects(s, ctx, me), label = "Hot Potato table" },
    { type = "banner", text = line, hint = note, icon = pic, mine = lit == true },
  } }
end

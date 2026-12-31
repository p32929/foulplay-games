-- Rock Paper Scissors, a live game on the clock for 2 to 6 players.
--
-- Every round everybody plays one other player. ROCK, PAPER, SCISSORS, SHOOT: all
-- hands open at once, and the loser of each pair loses a heart. Last one with hearts wins.
--
--   You tap nothing     you play the same hand again. After SLEEP such rounds the game picks for you.
--   The same hands      nobody loses a heart.
--   An odd number       somebody who is out plays the one left over; nobody out yet: the robot does.
--   You are out         a ghost: you go on playing the others who are out (or stand in), and can cheat.
--   Somebody leaves     the robot takes their hand for this round.
--   A tap too late      is accepted and does nothing.
--   At the end          after LONG rounds a lost round costs 2 hearts, so every match ends.
--
-- A round: PICK ticks to choose, SHOW ticks with all hands open (time to switch!), HIT ticks for who lost.
-- Picks are on every phone, but a view only draws my own, until all hands open.

local TICK = 250
manifest = {
  -- For `foulplay check --full`: who peeks sees the bomb in the hand.
  check = { shown = { bomb = "peek" } },
  tick = TICK,
  rewards = { meter_cheat = 34, meter_hit = 10 },
  cheats = {
    peek   = { secret = true, cost = 15, cooldown = 6, target = "none", icon = "visibility_rounded",
               description = "See what the hand against you is going to be this round" },
    glue   = { cost = 20, cooldown = 9, target = "player", icon = "lock_rounded",
               description = "One player has to play the same hand as last time" },
    thief  = { secret = true, cost = 20, cooldown = 10, target = "none", icon = "volunteer_activism_rounded",
               description = "Win this round and their heart is yours" },
    switch = { cost = 30, cooldown = 10, target = "none", icon = "published_with_changes_rounded",
               description = "Losing? Your hand changes to the one that wins, even after SHOOT" },
    bomb   = { secret = true, cost = 35, cooldown = 12, target = "none", icon = "local_fire_department_rounded",
               description = "Your hand is a bomb this round. Only scissors can stop it" },
    slap   = { super = true, target = "none", icon = "back_hand_rounded",
               description = "Slap everybody else: a heart each, but never their last one" },
  },
}

local ROCK, PAPER, SCISSORS, BOMB = 1, 2, 3, 4
local HEARTS = { 0, 7, 7, 6, 6, 6 }        -- by how many play, so a match takes 2 to 3 minutes
local PICK, SHOW, HIT = 17, 7, 7          -- ticks
local FIRST = 6                           -- a little longer the first time
local SLEEP, LONG = 2, 25
-- WINS[a][b]: a beats b.
local WINS = { { false, false, true, false }, { true, false, false, false }, { false, true, false, true }, { true, true, false, false } }
local ANSWER = { PAPER, SCISSORS, ROCK, SCISSORS }        -- what beats it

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

local function here(s, seat) return s.players[seat] ~= nil and not s.gone[seat] end
local function alive(s, seat) return here(s, seat) and s.lives[seat] > 0 end

local function count(s)
  local n = 0
  for i = 1, #s.players do
    if alive(s, i) then n = n + 1 end
  end
  return n
end

local function shuffle(list)
  for i = #list, 2, -1 do
    local j = math.random(i)
    list[i], list[j] = list[j], list[i]
  end
  return list
end

-- What just happened, for the screen to play once. The last eight, newest first.
local function event(s, kind, seat, e)
  e = e or {}
  s.n = s.n + 1
  e.id, e.kind, e.seat = s.n, kind, seat
  table.insert(s.log, 1, e)
  s.log[9] = nil
end

-- ── a round ─────────────────────────────────────────────────────────────────

-- The two of duel d that are players: seat 0 is the robot.
local function duel_of(s, seat)
  for _, d in ipairs(s.duels) do
    if d.a == seat then return d, d.b end
    if d.b == seat then return d, d.a end
  end
  return nil
end

-- The hand somebody plays. The robot (and who left) has the hand of the duel.
local function hand_of(s, seat, d)
  if seat == 0 then return d.robot end
  if s.bomb[seat] then return BOMB end
  return s.pick[seat]
end

-- Everybody gets somebody: first those with hearts, not twice the same if it can be helped.
local function pair_up(s)
  local live, ghosts = {}, {}
  for i = 1, #s.players do
    if alive(s, i) then live[#live + 1] = i elseif here(s, i) then ghosts[#ghosts + 1] = i end
  end
  for _ = 1, 6 do
    shuffle(live)
    local again = false
    for k = 1, #live - 1, 2 do again = again or s.met[live[k]] == live[k + 1] end
    if not again then break end
  end
  shuffle(ghosts)
  if #live % 2 == 1 then live[#live + 1] = table.remove(ghosts) or 0 end
  if #ghosts % 2 == 1 then ghosts[#ghosts + 1] = 0 end
  s.duels = {}
  for _, list in ipairs({ live, ghosts }) do
    for k = 1, #list, 2 do
      s.duels[#s.duels + 1] = { a = list[k], b = list[k + 1], robot = math.random(3), fun = list == ghosts }
      if list[k] > 0 then s.met[list[k]] = list[k + 1] end
      if list[k + 1] > 0 then s.met[list[k + 1]] = list[k] end
    end
  end
end

local function new_round(s)
  s.round, s.phase, s.left = s.round + 1, "pick", PICK + (s.round == 0 and FIRST or 0)
  for i = 1, #s.players do
    s.peek[i], s.switch[i], s.bomb[i], s.thief[i] = false, false, false, false
    s.glue[i], s.stuck[i] = s.stuck[i], false          -- glue from after the last SHOOT counts now
    s.pick[i] = s.last[i]
    if s.sleep[i] >= SLEEP and not s.glue[i] then s.pick[i] = math.random(3) end
    s.sleep[i] = s.sleep[i] + 1
  end
  s.lost = {}
  pair_up(s)
  event(s, "round", 0)
end

-- Who loses duel d with the hands as they are, or nil.
local function loser(s, d)
  local a, b = hand_of(s, d.a, d), hand_of(s, d.b, d)
  if WINS[a][b] then return d.b, d.a end
  if WINS[b][a] then return d.a, d.b end
  return nil
end

-- SWITCH: each one works once, so two of them end with the one who came last.
local function use_switches(s, d)
  for _ = 1, 2 do
    local out = loser(s, d)
    if not out or out == 0 or not s.switch[out] then return end
    local other = out == d.a and d.b or d.a
    s.switch[out], s.bomb[out] = false, false
    s.pick[out] = ANSWER[hand_of(s, other, d)]
    event(s, "switched", out, { hand = s.pick[out] })
  end
end

local function shoot(s)
  s.phase, s.left = "show", SHOW
  event(s, "shoot", 0)
  for _, d in ipairs(s.duels) do use_switches(s, d) end
end

local function hit(s)
  s.phase, s.left = "hit", HIT
  local dead, hurt = {}, {}
  local cost = s.round > LONG and 2 or 1
  for _, d in ipairs(s.duels) do
    local out, by = loser(s, d)
    d.out, d.by = out, by
    d.ha, d.hb = hand_of(s, d.a, d), hand_of(s, d.b, d)
    if out and alive(s, out) and not d.fun then
      s.lives[out] = math.max(0, s.lives[out] - cost)
      hurt[#hurt + 1] = out
      if s.lives[out] == 0 then dead[#dead + 1] = out end
      if by > 0 and s.thief[by] and alive(s, by) and s.lives[by] < s.most then
        s.lives[by] = s.lives[by] + 1
        event(s, "stole", by, { from = out })
      end
    end
  end
  if #dead > 0 then s.ko[#s.ko + 1] = dead end
  s.lost = hurt
  event(s, "hit", 0, { dead = dead })
  for i = 1, #s.players do s.last[i] = s.pick[i] end
end

function init(players)
  local n = #players
  local s = { players = players, n = 0, t = 0, round = 0, phase = "pick", left = 0, most = HEARTS[n], log = {}, duels = {}, ko = {}, lost = {}, over = false,
              gone = {}, lives = {}, pick = {}, last = {}, sleep = {}, met = {}, peek = {}, switch = {}, bomb = {}, thief = {}, glue = {}, stuck = {} }
  for i = 1, n do
    s.gone[i], s.lives[i], s.pick[i], s.last[i], s.sleep[i], s.met[i] = false, HEARTS[n], ROCK, ROCK, 0, -1
    s.peek[i], s.switch[i], s.bomb[i], s.thief[i], s.glue[i], s.stuck[i] = false, false, false, false, false, false
  end
  new_round(s)
  return s
end

function move(s, a, ctx)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "You are not in this match" end
  if not whole(a.hand, 1, 3) then return nil, "Tap rock, paper or scissors" end
  -- Too late, stuck, or from the round before: nothing happens.
  if a.round ~= s.round or s.phase ~= "pick" or s.glue[seat] or s.bomb[seat] then return s end
  s.pick[seat], s.sleep[seat] = a.hand, 0
  event(s, "pick", seat)
  return s
end

function tick(s, ctx)
  s.t = s.t + 1
  if s.over then return s end
  s.left = s.left - 1
  if s.left > 0 then return s end
  if s.phase == "pick" then shoot(s)
  elseif s.phase == "show" then hit(s)
  elseif count(s) < 2 then s.over = true
  else new_round(s) end
  return s
end

-- Gone for good: out, on the last place. The robot finishes their round.
function leave(s, uid, ctx)
  local seat = seat_of(s, uid)
  if seat == nil or s.gone[seat] then return s end
  local d = duel_of(s, seat)
  if d then
    d.robot = hand_of(s, seat, d)
    if d.a == seat then d.a = 0 else d.b = 0 end
    if d.out == seat then d.out = 0 elseif d.by == seat then d.by = 0 end
  end
  s.gone[seat], s.lives[seat] = true, 0
  event(s, "leave", seat)
  if count(s) < 2 then s.over = true end
  return s
end

-- Places: the last one in, then who went out last. Who left is not named: last.
-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.round end

function outcome(s, ctx)
  if not s.over then return nil end
  local ranking = {}
  for i = 1, #s.players do
    if alive(s, i) then ranking[1] = s.players[i] end
  end
  for k = #s.ko, 1, -1 do
    local place = {}
    for _, seat in ipairs(s.ko[k]) do
      if not s.gone[seat] then place[#place + 1] = s.players[seat] end
    end
    if #place > 0 then ranking[#ranking + 1] = #place > 1 and place or place[1] end
  end
  if type(ranking[1]) ~= "string" then return { draw = true, message = "Nobody has a heart left" } end
  return { winner = ranking[1], ranking = ranking, message = "The last one with hearts wins" }
end

-- ── cheats ──────────────────────────────────────────────────────────────────

local function cheater(s, ctx, needs_duel)
  local seat = seat_of(s, ctx.uid)
  if seat == nil then return nil, "You are not in this match" end
  if s.over or count(s) < 2 then return nil, "It is over" end
  if needs_duel and s.phase ~= "pick" then return nil, "Too late, wait for the next round" end
  return seat
end

function cheat_peek(s, a, ctx)
  local seat, why = cheater(s, ctx, true)
  if seat == nil then return nil, why end
  if s.peek[seat] then return nil, "You see it already" end
  s.peek[seat] = true
  event(s, "peek", seat)
  return s, { hit = {} }
end

function cheat_glue(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if not whole(a.seat, 1, #s.players) or a.seat == seat or not here(s, a.seat) then return nil, "Pick somebody else" end
  local to = a.seat
  if s.glue[to] and s.phase == "pick" or s.stuck[to] then return nil, "They are stuck already" end
  if s.phase == "pick" then
    s.glue[to], s.pick[to] = true, s.last[to]
  else
    s.stuck[to] = true                       -- after SHOOT it is for the next round
  end
  event(s, "glue", seat, { to = to })
  return s, { hit = { s.players[to] } }
end

function cheat_thief(s, a, ctx)
  local seat, why = cheater(s, ctx, true)
  if seat == nil then return nil, why end
  if s.lives[seat] == 0 then return nil, "A ghost cannot have hearts" end
  if s.thief[seat] then return nil, "You do that already" end
  s.thief[seat] = true
  event(s, "thief", seat)
  return s, { hit = {} }
end

function cheat_switch(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  if s.phase == "hit" then return nil, "Too late! Be quicker after SHOOT" end
  if s.switch[seat] then return nil, "You are ready to switch already" end
  local d, other = duel_of(s, seat)
  if not d then return nil, "Wait for the next round" end
  s.switch[seat] = true
  if s.phase == "show" then
    if loser(s, d) ~= seat then return nil, "You are not losing" end
    use_switches(s, d)
    s.left = math.max(s.left, 4)            -- time to see it, and to answer it
  else
    event(s, "ready", seat)
  end
  return s, { hit = other > 0 and { s.players[other] } or {} }
end

function cheat_bomb(s, a, ctx)
  local seat, why = cheater(s, ctx, true)
  if seat == nil then return nil, why end
  if s.bomb[seat] then return nil, "You have a bomb already" end
  s.bomb[seat], s.sleep[seat] = true, 0
  event(s, "bomb", seat)
  return s, { hit = {} }
end

function cheat_slap(s, a, ctx)
  local seat, why = cheater(s, ctx)
  if seat == nil then return nil, why end
  local victims, uids = {}, {}
  for i = 1, #s.players do
    if i ~= seat and s.lives[i] > 1 then
      s.lives[i] = s.lives[i] - 1
      victims[#victims + 1], uids[#uids + 1] = i, s.players[i]
    end
  end
  if #victims == 0 then return nil, "They all have one heart: win it yourself" end
  event(s, "slap", seat, { to = victims })
  return s, { hit = uids }
end

-- ═══ the screen ═════════════════════════════════════════════════════════════

-- Every colour here is from the shared look (GUIDE.md, section 8).
local C = { ink = "#121212", cell = "#33102A", dim = "#4A1A3C", back = "#C77BA8", stone = "#A34A80", page = "#1C0A17", none = "#00000000",
            mint = "#98D8C8", coral = "#FF6B6B", sky = "#4FC3F7", gold = "#FFD93D", white = "#FFFFFF", violet = "#B388FF", fire = "#FF7A2A", slime = "#A6E22E" }
local SEAT = { "#00F5FF", "#FF0099", "#FFD93D", "#A6E22E", "#FFA07A", "#B388FF" }
local PALE = { "#009399", "#99005C", "#998225", "#64881C", "#996049", "#6B5299" }     -- the same seats as ghosts
local WORD = { "ROCK", "PAPER", "SCISSORS", "BOMB" }
-- What the winning hand does to the other one.
local DOES = { { [3] = "ROCK BREAKS SCISSORS" }, { [1] = "PAPER WRAPS ROCK" }, { [2] = "SCISSORS CUT PAPER", [4] = "SCISSORS CUT THE FUSE" },
               { [1] = "THE BOMB BLOWS UP ROCK", [2] = "THE BOMB BURNS PAPER" } }
local COLS, ROWS, MID = 12, 13, 6.5
local STRIP, KEY_Y = 9.6, 11.65

-- For each hand: how long the four fingers are and how they lean, and the thumb.
local POSE = {
  { len = { 0.36, 0.4, 0.4, 0.36 }, lean = { 0, 0, 0, 0 }, thumb = { 0.02, 0.14, 0.62, 0.3, 0.25 } },
  { len = { 0.95, 1.15, 1.1, 0.85 }, lean = { -0.035, -0.012, 0.012, 0.045 }, thumb = { -0.74, 0.12, 0.72, 0.3, 0.13 } },
  { len = { 1.15, 1.15, 0.36, 0.34 }, lean = { -0.055, 0.045, 0, 0 }, thumb = { 0.14, 0.14, 0.66, 0.3, 0.25 } },
}

-- A hand from boxes, about 2 wide and 2.6 high at k = 1. The parts keep their ids, so a fist
-- really opens. `o`: up (1: fingers up, -1: down), turn, z, dim, ms, delay, style.
local function draw_hand(items, id, hand, x, y, k, color, o)
  local up, turn = o.up or 1, o.turn or 0
  local c, n = math.cos(turn * 2 * math.pi), math.sin(turn * 2 * math.pi)
  local function part(name, px, py, w, h, z, more)
    local p = more or {}
    px, py = px * k, py * k * up
    p.id, p.x, p.y, p.w, p.h, p.z = id .. name, x + px * c - py * n, y + px * n + py * c, w * k, h * k, o.z + z
    p.rotate = (p.rotate or 0) * up + turn
    p.shape, p.color, p.edge = p.shape or "box", p.color or color, p.edge or C.ink
    p.radius, p.border = p.radius or 0.45, p.border or 0.1
    p.ms, p.style, p.delay, p.enter, p.leave, p.opacity = o.ms or 160, o.style or "glide", o.delay, "fade", "fade", o.opacity
    items[#items + 1] = p
  end
  local pose = POSE[hand] or POSE[1]
  if not o.bare then part("arm", 0, 1.25, 0.95, 0.9, 0, { radius = 0.12, color = o.sleeve or C.white, border = 0.05 }) end
  for i = 1, 4 do
    local len, lean = pose.len[i], pose.lean[i]
    local fx = -0.57 + (i - 1) * 0.38
    -- A finger grows out of the palm, and leans around its foot.
    part("f" .. i, fx + math.sin(lean * 2 * math.pi) * len * 0.6, -0.32 - len * 0.5, 0.42, len + 0.35, 1 + i * 0.01, { rotate = lean, border = 0.11 })
  end
  part("palm", 0, 0.28, 1.56, 1.25, 2, { radius = 0.3, border = 0.036 })
  local t = pose.thumb
  part("thumb", t[1], t[2], t[3], t[4], 3, { rotate = t[5], border = 0.14 })
  if hand == BOMB then
    part("ball", 0, -0.55, 1.5, 1.5, 4, { shape = "circle", color = C.ink, edge = C.white, border = 0.045 })
    part("fuse", 0.55, -1.25, 0.13, 0.5, 3.5, { rotate = 0.1, color = "#FFD0BC", border = 0 })
    part("spark", 0.68, -1.55, 0.6, 0.6, 5, { shape = "star", color = C.gold, edge = C.fire, border = 0.12 })
  end
end

local function words(data, size, color, family)
  return { type = "text", data = data, textAlign = "center", maxLines = 1, overflow = "ellipsis", style = "bodyMedium",
           copyWithStyle = { fontSize = size, fontWeight = "w700", color = color, fontFamily = family } }
end

local function short(name) return string.upper(string.sub(name, 1, 11)) end

local function effects(s, me, name, spot)
  local list = {}
  for i = #s.log, 1, -1 do
    local e, n = s.log[i], 0
    local function fx(t)
      n = n + 1
      t.id = e.id .. "." .. n
      list[#list + 1] = t
    end
    local mine, k = e.seat == me, e.kind
    local x, y, big = spot(e.seat)
    if k == "round" and s.round > 1 then
      fx({ sound = "whoosh" })
    elseif k == "pick" and mine then
      fx({ sound = "pop", buzz = "tick" })
    elseif k == "shoot" then
      fx({ fx = "text", text = "SHOOT!", at = { x = MID, y = 9.5 }, color = C.gold, size = 2, sound = "go", buzz = "heavy" })
      fx({ fx = "kick", angle = 0.75, power = 0.8 })
    elseif k == "switched" then
      fx({ fx = "smoke", at = { x = x, y = y }, size = big and 4 or 2, sound = "steal", buzz = mine and "heavy" or false })
      fx({ fx = "text", text = "SWITCH!", at = { x = x, y = y }, color = C.violet, size = big and 2.2 or 1.2, ms = 900, delay = 120 })
    elseif k == "hit" then
      for j, d in ipairs(s.phase == "hit" and s.duels or {}) do
        local my = d.a == me or d.b == me
        if d.out then
          local u, v, large = spot(d.out, d)
          local blast = d.ha == BOMB or d.hb == BOMB
          fx({ fx = blast and d.by and (d.by == d.a and d.ha or d.hb) == BOMB and "explode" or "hit", at = { x = u, y = v }, size = large and 4 or 2, power = large and 1.3 or 0.3, color = C.coral,
               delay = 170, sound = not my and "" or nil, buzz = d.out == me and "heavy" or my and "medium" or false })
          if my and d.out == me and not d.fun and s.lost[1] then
            fx({ fx = "text", text = "OUCH!", at = { x = MID, y = 4.85 }, color = C.coral, size = 2.6, ms = 900, delay = 200 })
            fx({ fx = "shake", power = 0.9, delay = 170 })
          elseif my then
            fx({ fx = "text", text = d.out == me and "OOPS!" or "YOU WIN IT!", at = { x = MID, y = 4.85 }, color = C.mint, size = 2.2, ms = 900, delay = 200, sound = "coin" })
          end
        elseif my then
          fx({ fx = "text", text = "THE SAME!", at = { x = MID, y = 4.85 }, color = C.white, size = 2.2, ms = 900, sound = "place" })
          fx({ fx = "shockwave", at = { x = MID, y = 4.85 }, color = C.white, size = 4 })
        end
      end
      for j, seat in ipairs(e.dead) do
        fx({ fx = "text", text = seat == me and "YOU ARE OUT!" or short(name(seat)) .. " IS OUT!", at = { x = MID, y = 1.2 + j * 1.1 }, color = C.gold, size = 1.7, ms = 1300, delay = 800, sound = "explode" })
        fx({ fx = "smoke", at = { anchor = "seat" .. seat }, size = 3, delay = 800 })
      end
    elseif k == "stole" then
      fx({ fx = "coins", at = { anchor = "seat" .. e.from }, to = { anchor = "seat" .. e.seat }, count = 6, delay = 500, sound = "steal" })
      fx({ fx = "text", text = "+1 HEART!", at = { anchor = "seat" .. e.seat }, color = C.coral, size = 1.5, ms = 1000, delay = 700 })
    elseif k == "glue" then
      local u, v, large = spot(e.to)
      fx({ fx = "burst", at = { x = u, y = v }, color = C.slime, size = large and 4 or 2.4, count = 40, sound = "place", buzz = e.to == me and "heavy" or false })
      fx({ fx = "text", text = "STUCK!", at = { x = u, y = v }, color = C.slime, size = large and 2 or 1.2, ms = 900 })
    elseif k == "ready" and mine then
      fx({ fx = "shockwave", at = { x = x, y = y }, color = C.violet, size = 5, sound = "zap" })
    elseif k == "peek" and mine then
      fx({ fx = "shockwave", at = { x = 8.6, y = 1.75 }, color = C.violet, size = 2, sound = "zap" })
    elseif k == "thief" and mine then
      fx({ fx = "shockwave", at = { x = x, y = y }, color = C.coral, size = 5, sound = "zap" })
    elseif k == "bomb" and mine then
      fx({ fx = "fire", at = { x = x, y = y - 1 }, size = 2, ms = 700, sound = "fire", buzz = "medium" })
    elseif k == "slap" then
      fx({ fx = "slash", at = { x = MID, y = 4.85 }, color = C.white, size = 9, sound = "slash", buzz = "heavy" })
      fx({ fx = "text", text = "SLAP!", at = { x = MID, y = 4.85 }, color = C.gold, size = 3.4, ms = 1100, delay = 80 })
      fx({ fx = "shake", power = 1.5, delay = 120 })
      for j, seat in ipairs(e.to) do
        fx({ fx = "hit", at = { anchor = "seat" .. seat }, color = C.coral, size = 1.6, delay = 150 + j * 90 })
      end
    elseif k == "leave" then
      fx({ fx = "smoke", at = { anchor = "seat" .. e.seat }, size = 3, sound = "whoosh" })
    end
  end
  if s.phase == "pick" and not s.over then
    if s.left == 12 or s.left == 8 or s.left == 4 then
      list[#list + 1] = { id = "b" .. s.round .. "." .. s.left, sound = "tick", buzz = "light" }
    end
  end
  return list
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s, ctx)
  local me = seat_of(s, ctx.me) or 1
  local arming = not result and count(s) > 1 and ctx.arming or nil
  local items, taps, plates = {}, {}, {}
  local function add(t) items[#items + 1] = t end
  local function name(seat) return seat == 0 and "Robot" or seat == me and "You" or ctx.names[s.players[seat]] or "Player " .. seat end
  local picking, showing, over = s.phase == "pick" and not result, s.phase ~= "pick", s.phase == "hit"
  local my_duel, foe = duel_of(s, me)

  -- Mine in the middle, the others left and right of it.
  local column, sides = {}, { 1.6, 11.4 }
  for _, d in ipairs(s.duels) do
    if d ~= my_duel then column[#column + 1] = d end
  end
  local function spot(seat, d)
    if my_duel and (d == nil or d == my_duel) then
      if seat == me then return MID, 7.25, true end
      if seat == foe and seat ~= nil then return MID, 2.45, true end
    end
    for k, o in ipairs(column) do
      if (d == nil or d == o) and (o.a == seat or o.b == seat) then return sides[k] or MID, o.a == seat and 3.2 or 6.4, false end
    end
    return MID, 4.85, false
  end

  -- The fists go up and down with ROCK, PAPER, SCISSORS.
  local beat = s.left % 4
  local bob = picking and s.left <= 14 and (beat == 1 and -0.35 or beat == 0 and 0.2) or 0

  local function label(id, x, y, w, data, color, size)
    add({ id = id, x = x, y = y, w = w, h = 0.95, z = 90, shape = "none", enter = "fade", leave = "none", child = { type = "center", child = words(data, size, color) } })
  end

  -- One hand of a duel, with its part in what happens.
  local function player(d, seat, up)
    local x, y, big = spot(seat, d)
    local k = big and 1.2 or 0.5
    local secret = not showing
    local hand = secret and seat ~= me and ROCK or hand_of(s, seat, d)
    if secret and seat == me and hand ~= BOMB then hand = ROCK end
    local ghost = seat > 0 and s.lives[seat] == 0 and not (over and d.out == seat)
    local o = { up = up, z = big and 30 or 12, ms = 130 }
    local dy = bob * up * (big and 1 or 0.6)
    if over and d.out == seat then
      -- Knocked away.
      o.turn, dy, o.z = up * 0.07, up * (big and 0.5 or 0.35), o.z - 6
      x, o.ms, o.delay = x + (big and 0.8 or 0.35), 260, 150
    elseif over and d.by == seat then
      dy, o.ms = -up * (big and 0.85 or 0.5), 170
    elseif showing then
      dy = -up * (big and 0.25 or 0.1)
    end
    local color = seat == 0 and C.back or ghost and PALE[seat] or SEAT[seat]
    o.sleeve = ghost and C.dim or C.white
    local id = seat
    if seat == 0 then
      -- A robot: more than one may play at the same time, also against each other.
      id = "r"
      for i, o in ipairs(s.duels) do
        if o == d and d ~= my_duel then id = "r" .. i .. (up < 0 and "a" or "b") end
      end
    end
    draw_hand(items, (big and "h" or "s") .. id, hand, x, y + dy, k, color, o)
    return x, y, big, k
  end

  for k, d in ipairs(column) do
    if sides[k] then
      add({ id = "lane" .. k, x = sides[k], y = 4.8, w = 2.9, h = 8.3, z = 1, shape = "box", radius = 0.1, color = "#3B1430", enter = "fade", leave = "none" })
      player(d, d.a, -1)
      player(d, d.b, 1)
      label("na" .. k, sides[k], 1.2, 2.7, name(d.a), C.white, 16)
      label("nb" .. k, sides[k], 8.4, 2.7, name(d.b), C.white, 16)
      local lost = over and d.out
      add({ id = "mid" .. k, x = sides[k], y = 4.8, size = 0.9, z = 25, shape = "none", ink = lost and C.gold or C.white, change = "pop",
            icon = over and (not lost and "drag_handle_rounded" or d.out == d.a and "keyboard_double_arrow_up_rounded" or "keyboard_double_arrow_down_rounded") or "bolt_rounded" })
    end
  end

  -- My duel.
  if my_duel then
    player(my_duel, foe, -1)
    player(my_duel, me, 1)
    label("foe", 4.15, 0.85, 2.5, name(foe), C.white, 18)
    label("me", 4.15, 8.9, 2.5, "You", C.white, 18)
    if s.peek[me] and picking then
      local seen = hand_of(s, foe, my_duel)
      add({ id = "bubble", x = 8.6, y = 1.75, w = 2.1, h = 2.7, z = 60, shape = "box", radius = 0.14, color = C.violet, edge = C.ink, border = 0.04 })
      draw_hand(items, "seen", seen, 8.6, 1.75, 0.55, C.white, { z = 61, sleeve = C.violet })
    end
    if foe > 0 and s.glue[foe] and picking then
      add({ id = "gluef", x = MID, y = 2.9, size = 1.3, z = 50, shape = "circle", color = C.slime, edge = C.ink, border = 0.07, icon = "lock_rounded", ink = C.ink })
      draw_hand(items, "known", s.last[foe], 4.1, 2.6, 0.5, C.slime, { z = 61, bare = true })
    end
    if s.switch[me] then add({ id = "sw", x = 4.0, y = 7.3, size = 1.3, z = 60, shape = "circle", color = C.violet, edge = C.ink, border = 0.07, icon = "published_with_changes_rounded", ink = C.ink, pulse = true }) end
    if s.thief[me] and not over then add({ id = "th", x = 9.0, y = 7.3, size = 1.3, z = 60, shape = "circle", color = C.coral, edge = C.ink, border = 0.07, icon = "favorite_rounded", ink = C.ink, pulse = true }) end
  end

  -- ROCK, PAPER, SCISSORS: one word a beat, between the two hands.
  if picking and s.left <= 12 then
    local w = s.left > 8 and 1 or s.left > 4 and 2 or 3
    add({ id = "beat" .. w, x = MID, y = 4.85, w = 6, h = 1.5, z = 70, shape = "none", leave = "none", child =
      { type = "center", child = { type = "fittedBox", fit = "scaleDown", child = words(WORD[w] .. "...", 30, C.white, "Orbitron") } } })
  elseif picking then
    add({ id = "vs", x = MID, y = 4.85, w = 6, h = 1.5, z = 70, shape = "none", leave = "none", child =
      { type = "center", child = words("VS", 30, C.gold, "Orbitron") } })
  end

  -- My three buttons.
  local stuck, bomb = s.glue[me], s.bomb[me]
  for i = 1, 3 do
    local x = 2.5 + (i - 1) * 4
    local on = s.pick[me] == i and not bomb
    local can = picking and not stuck and not bomb
    local lit = on and (picking or showing)
    add({ id = "key" .. i, x = x, y = KEY_Y - (lit and 0.12 or 0), w = 3.75, h = 3.35, z = 40, shape = "box", radius = 0.1, ms = 120, enter = "none",
          color = lit and (stuck and C.slime or C.mint) or can and C.white or C.dim, edge = C.ink, border = 0.035 })
    draw_hand(items, "k" .. i, i, x, KEY_Y - 0.35 - (lit and 0.12 or 0), 0.72, lit and C.white or can and "#FFD0BC" or C.stone, { z = 41, bare = true, ms = 120 })
    add({ id = "kt" .. i, x = x, y = KEY_Y + 1.13 - (lit and 0.12 or 0), w = 3.5, h = 0.85, z = 50, shape = "box", radius = 0.2, enter = "none", ms = 120,
          color = lit and (stuck and C.slime or C.mint) or can and C.white or C.dim })
    label("kw" .. i, x, KEY_Y + 1.13 - (lit and 0.12 or 0), 3.6, WORD[i], (lit or can) and C.ink or C.white, 17)
    if can and not arming then taps[#taps + 1] = { x = x, y = KEY_Y, w = 4, h = 3.8, onTap = { actionType = "move", data = { hand = i, round = s.round } } } end
  end
  if arming then
    add({ id = "frame", x = MID, y = 4.95, w = 12, h = 8.9, z = 0.5, shape = "box", radius = 0.05, color = C.none, edge = C.coral, border = 0.013, enter = "fade", leave = "fade" })
  end

  -- The players.
  for i = 1, #s.players do
    local hearts = {}
    for h = 1, s.most do
      local full = h <= s.lives[i]
      hearts[h] = { type = "motion", curve = "bump", from = { scale = 1 }, scale = 1.4, ms = 400, replay = full and 0 or 1, child =
        { type = "icon", icon = "favorite_rounded", size = 18, color = full and C.coral or i == me and C.back or "#994040" } }
    end
    -- With many players there is no room for all hearts: one, and how many.
    if #s.players > 2 then
      hearts = { hearts[1], { type = "sizedBox", width = 4 }, { type = "swap", id = s.lives[i], style = "up", child = words(tostring(s.lives[i]), 20, i == me and C.ink or C.white, "Orbitron") } }
    end
    local out = s.lives[i] == 0
    local aim = arming == "glue" and i ~= me and here(s, i) and not (picking and s.glue[i]) and not s.stuck[i]
    plates[i] = { seat = i, name = name(i), out = s.gone[i], under = true, aim = aim or nil,
      child = out and words(s.gone[i] and "left" or "ghost", 17, i == me and C.ink or C.white)
        or { type = "fittedBox", fit = "scaleDown", child = { type = "row", mainAxisSize = "min", children = hearts } },
      onTap = aim and { actionType = "move", data = { seat = i } } or nil }
  end

  -- What to do.
  local title, hint, icon, lit = "", "", "hourglass_top_rounded", false
  if result then
    local best = result.winner and seat_of(s, result.winner)
    title, hint, icon, lit = best == me and "YOU WIN!" or best and short(name(best)) .. " WINS!" or "A DRAW!", result.forfeit and "Everybody else left" or "The last one with hearts", "flag_rounded", best == me
  elseif arming then
    title, hint, icon, lit = "PICK A PLAYER", "They play the same hand as last time", "touch_app_rounded", true
  elseif not my_duel then
    title, hint = "WATCH!", "You play again in the next round"
  elseif over then
    local d = my_duel
    local mine, theirs = d.a == me and d.ha or d.hb, d.a == me and d.hb or d.ha
    if not d.out then title, hint, icon = "THE SAME!", "Nobody loses a heart", "drag_handle_rounded"
    else
      local won = d.by == me
      title, icon, lit = won and "YOU WIN THIS ONE!" or "YOU LOSE THIS ONE", won and "emoji_events_rounded" or "heart_broken_rounded", won
      hint = won and DOES[mine][theirs] or DOES[theirs][mine]
    end
  elseif showing then
    local out = loser(s, my_duel)
    if out == me then title, hint, icon, lit = "LOSING! CHEAT!", "SWITCH still works, be quick", "published_with_changes_rounded", true
    elseif out then title, hint, icon = "YOU ARE WINNING", "If nobody cheats", "emoji_events_rounded"
    else title, hint, icon = "THE SAME!", "Nobody loses a heart", "drag_handle_rounded" end
  elseif bomb then title, hint, icon = "YOU HAVE A BOMB!", "It beats all but scissors", "local_fire_department_rounded"
  elseif stuck then title, hint, icon = "YOUR HAND IS STUCK!", "You play the same as last time", "lock_rounded"
  else
    title, icon, lit = "PICK A HAND!", "touch_app_rounded", true
    hint = s.lives[me] == 0 and "You are a ghost: play for fun, and cheat" or s.round > LONG and "LAST ROUNDS: losing costs 2 hearts" or "You play " .. name(foe)
  end

  return { type = "column", children = {
    { type = "seats", items = plates, me = me },
    { type = "sprites", cols = COLS, rows = ROWS, label = "Rock Paper Scissors table",
      bands = { { y = (STRIP + ROWS + 0.5) / 2, h = ROWS + 0.5 - STRIP, color = C.page } },
      each = { shape = "box", ms = 160 }, items = items, taps = taps, effects = effects(s, me, name, spot) },
    { type = "banner", text = title, hint = hint, icon = icon, mine = lit },
  } }
end

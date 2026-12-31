-- Tank Duel, with cheats.
--
-- Two tanks on hills above lava. Both aim at the same time; when both have
-- fired (or the time is up) both shells fly together, so nobody waits and
-- shells can crash in mid-air. Every blast digs a real hole, tanks fall into
-- it, and from round 9 the lava rises, so every match ends.
--
-- Everything that decides a match is in whole numbers, so every phone and
-- every browser gets exactly the same flight:
--   place and speed of a shell: 10000 = one cell (speed per step of 40 ms)
--   ground, tanks and blasts:     100 = one cell, counted up from the bottom
-- Only the drawing at the end uses fractions.

manifest = {
  tick = 500,
  rewards = { payback = 14, meter_cheat = 34, meter_hit = 12 },
  cheats = {
    homing = { cost = 50, cooldown = 18, target = "none", icon = "gps_fixed_rounded",
               description = "Your next shell curves toward their tank" },
    triple = { cost = 50, cooldown = 20, target = "none", icon = "filter_3_rounded",
               description = "Your next shot is three shells at once" },
    mirror = { cost = 50, cooldown = 24, target = "none", icon = "shield_rounded",
               description = "For one round: a shield that throws their shell back" },
    bounce = { cost = 30, cooldown = 14, target = "none", icon = "sports_volleyball_rounded",
               description = "Bounce their tank away. Best right after they fire" },
    grease = { cost = 40, cooldown = 18, target = "none", icon = "water_drop_rounded",
               description = "Grease their barrel: their next shot goes wild" },
    airstrike = { super = true, target = "none", icon = "flight_rounded",
                  description = "A plane drops five bombs on them, right now" },
  },
}

-- ── the world ───────────────────────────────────────────────────────────────

local W, H = 64, 48          -- the board, in cells
local U = 10000              -- one cell, for shells
local G = 400                -- gravity per step
local WIND = 12              -- push per step for one point of wind
local KICK = 174              -- shell speed for one point of power
local STEP = 40              -- ms in one step of a flight
local STEPS = 130            -- the longest flight
local BODY = 230             -- a tank is a ball of this radius, for shells
local DOME = 460             -- and so big with a mirror shield
local STEEP = 150            -- loose ground slides until it is no steeper
local LAVA, LAVA_ROUND, LAVA_UP = 250, 9, 260
local PULL = 800             -- how hard a homing shell can steer
local TURN, FIRST, HURRY = 30, 40, 14   -- ticks to aim; in round 1; once the other has fired
local FULL = 100

-- r: how far it hurts, dig: size of the hole, dmg: a direct hit
local SHELL = { r = 700, dig = 300, dmg = 28 }
local BACK = { r = 600, dig = 240, dmg = 14 }   -- one thrown back by a shield
local THIRD = { r = 560, dig = 210, dmg = 9 }
local BOMB  = { r = 620, dig = 260, dmg = 8 }

-- sin of 0 to 90 degrees, times 10000: the same numbers on every phone
local SIN = { [0] = 0,
  175, 349, 523, 698, 872, 1045, 1219, 1392, 1564, 1736, 1908, 2079, 2250, 2419, 2588,
  2756, 2924, 3090, 3256, 3420, 3584, 3746, 3907, 4067, 4226, 4384, 4540, 4695, 4848, 5000,
  5150, 5299, 5446, 5592, 5736, 5878, 6018, 6157, 6293, 6428, 6561, 6691, 6820, 6947, 7071,
  7193, 7314, 7431, 7547, 7660, 7771, 7880, 7986, 8090, 8192, 8290, 8387, 8480, 8572, 8660,
  8746, 8829, 8910, 8988, 9063, 9135, 9205, 9272, 9336, 9397, 9455, 9511, 9563, 9613, 9659,
  9703, 9744, 9781, 9816, 9848, 9877, 9903, 9925, 9945, 9962, 9976, 9986, 9994, 9998, 10000,
}

local function sin(d)
  d = d % 360
  if d > 180 then return -sin(d - 180) end
  return SIN[d > 90 and 180 - d or d]
end
local function cos(d) return sin(d + 90) end

-- The smaller of two numbers.
local function least(a, b) return a < b and a or b end
local function root(n) return math.floor(math.sqrt(n)) end
local function clamp(n, lo, hi) return n < lo and lo or (n > hi and hi or n) end

local function seat_of(players, uid)
  for i = 1, #players do
    if players[i] == uid then return i end
  end
  return nil
end

-- The ground under a tank: the middle of the three columns it stands on.
local function ground(h, x) return (h[x - 1] + h[x] + h[x + 1]) // 3 end

-- Loose earth slides down until no step is steeper than STEEP.
local function settle(h, from, to)
  for _ = 1, 4 do
    for i = math.max(1, from), least(W - 1, to) do
      local d = h[i] - h[i + 1]
      if d > STEEP then
        local m = (d - STEEP + 1) // 2
        h[i], h[i + 1] = h[i] - m, h[i + 1] + m
      elseif d < -STEEP then
        local m = (-d - STEEP + 1) // 2
        h[i], h[i + 1] = h[i] + m, h[i + 1] - m
      end
    end
  end
end

-- New ground every match, the same for both: the right half mirrors the left.
local function hills()
  local h, kind = {}, math.random(5)
  local base = 1500 + math.random(0, 250)
  local high, wide = math.random(600, 1150), math.random(13, 22)
  local wave, turn, small = math.random(9, 17), math.random(0, 359), math.random(60, 170)
  for i = 1, W // 2 do
    local u = W // 2 + 1 - i                    -- how far from the middle
    local y = base + small * sin(turn + i * wave) // 10000
    local function bump(at, w, tall)
      local d = math.abs(u - at)
      if d < w then y = y + tall * (10000 + cos(180 * d // w)) // 20000 end
    end
    if kind == 1 then bump(0, wide, high)                                 -- one mountain
    elseif kind == 2 then bump(0, wide, -high * 6 // 10)                  -- a valley
    elseif kind == 3 then bump(13, 8, high * 7 // 10) bump(0, 9, -300)    -- two peaks
    elseif kind == 4 then if u < 11 then y = y + high * 6 // 10 end       -- a table
    else bump(0, 6, high) bump(16, 6, high // 3) end                      -- a needle
    h[i] = math.max(700, y)
  end
  local x = 7 + math.random(0, 5)
  for i = x - 2, x + 2 do h[i] = h[x] end       -- a flat place to start
  for i = 1, W // 2 do h[W + 1 - i] = h[i] end
  settle(h, 1, W - 1)
  settle(h, 1, W - 1)
  for i = 1, W // 2 do h[W + 1 - i] = h[i] end  -- sliding goes left to right
  return h, x
end

-- Wind blows both ways equally often: every second round turns it around.
local function wind_for(s)
  if s.round % 2 == 0 then return -s.wind end
  local w = math.random(0, 6)
  return math.random(2) == 1 and w or -w
end

-- What just happened, for the screen. While shells fly, the first is their flight. The last three: when two things arrive
-- in the same moment only the newer screen is drawn.
local function event(s, kind, e)
  s.n = s.n + 1
  e.kind, e.id = kind, s.n
  s.log = { e, s.log[1], s.log[2] }
  return e
end

function init(players)
  local h, x = hills()
  local s = {
    players = players, n = 0, log = {}, phase = "aim", round = 1, left = FIRST, ticks = 0,
    h = h, burnt = {}, theme = math.random(4), lava = LAVA, wind = 0, drift = 0,
    x = { x, W + 1 - x }, y = {}, hp = { FULL, FULL }, shown = { FULL, FULL }, sunk = { false, false },
    a = { 60, 120 }, p = { 55, 55 }, fired = { false, false }, moved = { 0, 0 },
    homing = { false, false }, triple = { false, false }, mirror = { false, false }, grease = { false, false },
    ghost = { {}, {} },
  }
  for i = 1, W do s.burnt[i] = false end
  for k = 1, 2 do s.y[k] = ground(h, s.x[k]) end
  s.wind = wind_for(s)
  return s
end

-- ── a flight ────────────────────────────────────────────────────────────────

local function hurt(s, v, k, dmg, t, note)
  if dmg <= 0 or s.hp[k] <= 0 then return end
  s.hp[k] = math.max(0, s.hp[k] - dmg)
  v.pain[#v.pain + 1] = { seat = k, dmg = dmg, t = t, note = note }
end

-- Puts a tank on the ground below it. A long fall hurts; no ground is the end.
local function drop(s, v, k, t)
  local y = ground(s.h, s.x[k])
  local fall = s.y[k] - y
  if fall ~= 0 and not v.shift[k] then v.shift[k] = t end
  s.y[k] = y
  if fall > 350 then hurt(s, v, k, least(15, (fall - 350) // 40 + 3), t, "fall") end
  if y <= s.lava and not s.sunk[k] then
    s.sunk[k] = true
    hurt(s, v, k, s.hp[k], t, "lava")
  end
end

-- A blast at x, y (100 = a cell): digs, hurts, pushes, and lets tanks fall.
local function blast(s, v, b, x, y, t, by, direct)
  -- A direct hit goes off right under the tank, so it loses its ground.
  if direct then x, y = s.x[direct] * 100, s.y[direct] + 40 end
  local h, lo, hi = s.h, (x - b.dig) // 100, (x + b.dig) // 100 + 1
  local was = {}
  for i = math.max(1, lo - 7), least(W, hi + 7) do was[i] = h[i] end
  for i = math.max(1, lo), least(W, hi) do
    local d = i * 100 - x
    if d * d < b.dig * b.dig then
      local half = root(b.dig * b.dig - d * d)
      local top, bottom = least(h[i], y + half), math.max(0, y - half)
      if top > bottom then
        h[i] = h[i] - (top - bottom)
        s.burnt[i] = true
      end
    end
  end
  settle(h, lo - 6, hi + 6)
  for i = math.max(1, lo - 7), least(W, hi + 7) do
    if h[i] ~= was[i] and v.dug[i] == 0 then v.dug[i] = t end
  end
  v.booms[#v.booms + 1] = { x = x, y = y, t = t, r = b.dig, by = by, on = direct or 0 }
  for k = 1, 2 do
    local dx, dy = s.x[k] * 100 - x, s.y[k] + 140 - y
    local d = direct == k and 0 or root(dx * dx + dy * dy)
    if d < b.r then
      local dmg = b.dmg * (b.r - d) // b.r
      hurt(s, v, k, dmg, t, direct == k and (by == k and "own" or "hit") or "near")
      -- Pushed away from the blast; a heavy one pushes two cells.
      local push = dmg >= 22 and 2 or (dmg >= 8 and 1 or 0)
      if dx < 0 or (dx == 0 and k == 1) then push = -push end
      local x2 = clamp(s.x[k] + push, k == 1 and 5 or W // 2 + 4, k == 1 and W // 2 - 3 or W - 4)
      if x2 ~= s.x[k] and not v.shift[k] then v.shift[k] = t end
      s.x[k] = x2
    end
  end
  for k = 1, 2 do drop(s, v, k, t) end
end

local TOUCH = 81000000  -- two shells closer than 0.9 cells crash (squared)

local function shot(s, seat, a, p, kind)
  return { seat = seat, kind = kind, x = s.x[seat] * U, y = (s.y[seat] + 230) * 100,
           vx = p * KICK * cos(a) // 10000, vy = p * KICK * sin(a) // 10000, homing = s.homing[seat],
           born = 0, out = false, back = false, xs = {}, ys = {} }
end

-- Flies all shells together, step by step, and changes the world as they
-- land. What it returns is only for the screen.
local function fly(s, shells)
  local v = { shells = {}, booms = {}, pain = {}, notes = {}, shift = { false, false }, dug = {}, ms = 0 }
  for i = 1, W do v.dug[i] = 0 end
  local broke = { false, false }
  local alive, last, wind = #shells, 1, s.wind * WIND
  for n = 1, #shells do shells[n].x0, shells[n].y0 = shells[n].x // 1000, shells[n].y // 1000 end
  local tx, ty = {}, {}

  local function note(kind, t, x, y, seat)
    v.notes[#v.notes + 1] = { kind = kind, t = t, x = x // 100, y = y // 100, seat = seat }
  end
  local function finish(b, t)
    b.done, alive, last = t, alive - 1, t
  end
  local function explode(b, t, direct)
    finish(b, t)
    blast(s, v, b.bomb and BOMB or (b.back and BACK or (b.third and THIRD or SHELL)), b.x // 100, b.y // 100, t, b.seat, direct)
  end

  local h, lava, abs = s.h, s.lava, math.abs
  local near, dome2, body2 = DOME * 100, DOME * DOME, BODY * BODY
  -- Only looked at when both tanks have shells: they can meet in the air.
  local ours, theirs, look = {}, {}, 1
  -- When to look at each pair again.
  local function meets()
    local m = {}
    for i = 1, #ours do m[i] = { 1, 1, 1 } end
    return m
  end
  for n = 1, #shells do
    local side = shells[n].seat == 1 and ours or theirs
    side[#side + 1] = shells[n]
  end
  local meet = meets()
  for k = 1, 2 do tx[k], ty[k] = s.x[k] * U, (s.y[k] + 140) * 100 end

  -- Above every hill and tank there is nothing to hit.
  local high = math.max(ty[1], ty[2]) + near
  for i = 1, W do
    if h[i] * 100 > high then high = h[i] * 100 end
  end

  for t = 1, STEPS do
    if alive == 0 then break end
    for n = 1, #shells do
      local b = shells[n]
      if not b.done then
        local x, y, vx, vy = b.x, b.y, b.vx, b.vy
        if t <= b.born then
          x = x + b.ride                      -- still under the plane
          b.x = x
        else
          if vy < 0 and b.homing then
            if t % 2 == 0 then
              -- The speed that brings it to their tank when it is down there.
              local r = 3 - b.seat
              -- (Worked out once, and again when a blast has moved the tank.)
              if b.aimed ~= ty[r] then
                b.aimed = ty[r]
                b.down = t + (vy + root(vy * vy + 2 * G * math.max(0, y - ty[r]))) // G
              end
              local left = b.down - t
              local pull = (tx[r] - x) // (left > 1 and left or 1) - vx
              vx = vx + (pull > PULL and PULL or pull < -PULL and -PULL or pull)
              b.vx = vx
            end
          elseif not b.bomb then
            vx = vx + wind
            b.vx = vx
          end
          vy = vy - G
          x, y = x + vx, y + vy
          b.x, b.y, b.vy = x, y, vy
          -- High up, and away from both tanks, a step costs little.
          local d1, d2 = x - tx[1], x - tx[2]
          if y > high then b.out = true end
          for k = 1, y <= high and (not b.out or d1 <= near and d1 >= -near or d2 <= near and d2 >= -near) and 2 or 0 do
            local dx = x - tx[k]
            if k == b.seat and (dx > near or dx < -near) then
              b.out = true
            elseif dx <= near and dx >= -near and not b.done then
              local dy = (y - ty[k]) // 100
              dx = dx // 100
              local d = dx * dx + dy * dy
              if k == b.seat then
                if d > dome2 then b.out = true end
                if b.out and d < body2 then explode(b, t, k) end
              elseif s.mirror[k] and d < dome2 then
                broke[k] = true
                if b.back or b.bomb then
                  finish(b, t)
                  note("block", t, x, y, k)
                else
                  -- The very same way back, to where it came from.
                  b.vx, b.vy, b.seat, b.back, b.out, b.homing, b.turn = -vx, -vy, k, true, false, false, t
                  note("back", t, x, y, k)
                  look, meet = 1, meets()
                end
              elseif d < body2 then
                explode(b, t, k)
              end
            end
          end
          if y <= high and not b.done then
            local i = (x + 5000) // U
            if i < -4 or i > W + 5 then
              finish(b, t)
            elseif i >= 1 and i <= W and y <= h[i] * 100 then
              if h[i] <= lava then
                finish(b, t)
                note("splash", t, x, lava * 100, b.seat)
              else
                -- Half a step back, when that is in the ground too.
                local x2, y2 = x - vx // 2, y - vy // 2
                local c = h[(x2 + 5000) // U]
                if c and y2 <= c * 100 then b.x, b.y = x2, y2 end
                explode(b, t)
              end
            elseif y <= 0 then
              finish(b, t)
            end
          end
          if b.done then
            for k = 1, 2 do tx[k], ty[k] = s.x[k] * U, (s.y[k] + 140) * 100 end
          end
        end
        b.xs[t], b.ys[t] = x // 1000, y // 1000
      end
    end
    if t >= look and #theirs > 0 then
      look = STEPS + 1
      for i = 1, #ours do
        local a = ours[i]
        for j = 1, a.done and 0 or #theirs do
          local when, b = meet[i][j], theirs[j]
          if b.done or a.done or a.seat == b.seat then
            when = STEPS + 1                    -- nothing to meet
          elseif t >= when then
            local dx, dy, fall = a.x - b.x, a.y - b.y, a.vy - b.vy
            when = t + 1
            if dx >= 15000 or dx <= -15000 then
              -- Too far apart: no need to look again before they can be close.
              when = t + math.max(1, (abs(dx) - 15000) // 37000)
            end
            if dy >= 15000 or dy <= -15000 then
              -- Both fall alike, so they close in (or never do) at one steady speed.
              when = dy * fall >= 0 and STEPS + 1 or math.max(when, t + (abs(dy) - 15000) // abs(fall))
            elseif dx < 15000 and dx > -15000 then
              -- Where they are, or where they were half a step ago: no slipping past.
              local hx, hy = dx - (a.vx - b.vx) // 2, dy - fall // 2
              if dx * dx + dy * dy < TOUCH or hx * hx + hy * hy < TOUCH then
                note("clash", t, a.x, a.y, 0)
                explode(a, t)
                explode(b, t)
              end
            end
            meet[i][j] = when
          end
          if when < look then look = when end
        end
      end
    end
  end
  for n = 1, #shells do
    if not shells[n].done then finish(shells[n], STEPS) end
  end

  -- From steps to milliseconds: long flights run a little faster.
  local step = least(STEP * 100, 480000 // last)
  local function ms(t) return t * step // 100 end
  for i = 1, W do v.dug[i] = ms(v.dug[i]) end
  for k = 1, 2 do v.shift[k] = v.shift[k] and ms(v.shift[k]) end
  for _, list in ipairs({ v.booms, v.pain, v.notes }) do
    for i = 1, #list do list[i].t = ms(list[i].t) end
  end
  for n = 1, #shells do
    -- The start and 20 points of the way, evenly spaced in time, 10 = a cell.
    local b, parts = shells[n], 20
    local path = { b.x0, b.y0 }
    for i = 1, parts do
      local t = math.max(1, b.done * i // parts)
      if b.turn and math.abs(t - b.turn) * 2 * parts <= b.done then t = b.turn end
      path[i * 2 + 1], path[i * 2 + 2] = b.xs[t], b.ys[t]
    end
    v.shells[n] = { seat = b.first or b.seat, path = path, ms = ms(b.done), bomb = b.bomb, third = b.third }
  end
  for k = 1, 2 do
    if broke[k] then s.mirror[k] = false end
  end
  v.ms = ms(last)
  s.phase, s.wait = "fly", v.ms // 500 + 3
  return v
end

local function lucky(lo, hi) return (math.random(2) == 1 and 1 or -1) * math.random(lo, hi) end

-- Both have fired, or the time is up.
local function volley(s)
  local shells = {}
  for k = 1, 2 do
    local a, p = s.a[k], s.p[k]
    if s.grease[k] then
      -- Angle and power slip the same way, both farther or both shorter. Else one makes up for
      -- the other, and the shell of a greased barrel still hits.
      local turn = lucky(3, 8)
      local steeper, high = (a <= 90) == (turn > 0), a > 45 and a < 135
      a, p = a + turn, clamp(p + (steeper == high and -1 or 1) * math.random(2, 7), 10, 100)
    end
    if s.triple[k] then
      for d = -1, 1 do
        local b = shot(s, k, a + d * 5, p)
        b.third, b.first = true, k
        shells[#shells + 1] = b
      end
    else
      local b = shot(s, k, a, p)
      b.first = k
      shells[#shells + 1] = b
    end
  end
  local v = fly(s, shells)
  v.greased, v.super = { s.grease[1], s.grease[2] }, false
  for k = 1, 2 do
    s.homing[k], s.triple[k], s.grease[k], s.mirror[k] = false, false, false, false
    -- The way your last shell went stays on your screen, to correct from.
    for n = #v.shells, 1, -1 do
      if v.shells[n].seat == k then s.ghost[k] = v.shells[n].path end
    end
    if v.shells[2].third and #v.shells >= 3 and v.shells[2].seat == k then s.ghost[k] = v.shells[2].path end
  end
  event(s, "volley", v)
end

-- Who is still standing decides. When both go down together, the one who had
-- more health before it wins.
local function judge(s, before)
  local a, b = s.hp[1] > 0, s.hp[2] > 0
  if a and b then return end
  if a ~= b then
    s.result = { winner = s.players[a and 1 or 2], message = s.sunk[a and 2 or 1] and "One tank sank in the lava" or nil }
  elseif before[1] ~= before[2] then
    s.result = { winner = s.players[before[1] > before[2] and 1 or 2], message = "Both went down. More health wins" }
  else
    s.result = { draw = true, message = "Double knockout!" }
  end
end

local function next_round(s)
  s.round, s.phase, s.left = s.round + 1, "aim", TURN
  s.fired = { false, false }
  s.wind = wind_for(s)
  if s.round >= LAVA_ROUND then
    s.lava = s.lava + LAVA_UP
    local before = { s.hp[1], s.hp[2] }
    local sank = {}
    for k = 1, 2 do
      if s.y[k] <= s.lava then
        s.sunk[k], s.hp[k], s.shown[k] = true, 0, 0
        sank[#sank + 1] = k
      end
    end
    event(s, "lava", { sank = sank })
    judge(s, before)
  end
end

function tick(s, ctx)
  if s.result then return nil end
  s.ticks, s.drift = s.ticks + 1, s.drift + s.wind
  if s.phase == "fly" then
    s.wait = s.wait - 1
    if s.wait > 0 then return s end
    local before = s.shown
    s.shown = { s.hp[1], s.hp[2] }
    -- Landed: only what its effects need stays, so the state is small again.
    local v = s.log[1]
    v.dug = {}
    for _, b in ipairs(v.shells) do b.path = { b.path[1], b.path[2] } end
    judge(s, before)
    if s.result then
      s.phase = "over"
      return s
    end
    if v.super then
      s.phase, s.left = "aim", math.max(s.left, HURRY)
    else
      next_round(s)
    end
    return s
  end
  s.left = s.left - 1
  if s.left <= 0 then volley(s) end
  return s
end

-- One cheat a turn: this changes when a new turn begins.
function turn_id(s) return s.round end

function outcome(s) return s.result end

-- ── moves ───────────────────────────────────────────────────────────────────

-- The angle and power whose curve has its top at dx, dy (100 = a cell).
local function aim_at(dx, dy)
  dy = math.max(dy, 60)
  local vy = root(2 * G * dy * 100)
  local vx = dx * 100 * G // vy
  local best, a = nil, 90
  for d = 0, 180 do
    local c = vx * cos(d) + vy * sin(d)
    if not best or c > best then best, a = c, d end
  end
  return a, clamp((root(vx * vx + vy * vy) + KICK // 2) // KICK, 10, 100)
end

local function whole(n, lo, hi) return type(n) == "number" and n == math.floor(n) and n >= lo and n <= hi end

function move(s, a, ctx)
  local k = seat_of(s.players, ctx.uid)
  if k == nil then return nil, "not a player" end
  if s.phase ~= "aim" then return nil, "wait until the shells land" end
  if s.fired[k] then return nil, "you have fired; wait for the other tank" end
  if a.k == "aim" then
    if not whole(a.x, 1, W) or not whole(a.y, 1, H) then return nil, "tap the sky" end
    s.a[k], s.p[k] = aim_at((a.x - s.x[k]) * 100, (H - a.y) * 100 + 50 - s.y[k] - 230)
  elseif a.k == "a" and (a.d == 1 or a.d == -1) then
    -- Up is up for both: seat 2 aims to the left.
    s.a[k] = clamp(s.a[k] + (k == 1 and a.d or -a.d), 0, 180)
  elseif a.k == "p" and (a.d == 1 or a.d == -1) then
    s.p[k] = clamp(s.p[k] + a.d, 10, 100)
  elseif a.k == "fire" then
    s.fired[k] = true
    if s.fired[3 - k] then
      volley(s)
    else
      s.left = least(s.left, HURRY)
      event(s, "ready", { seat = k })
    end
  else
    return nil, "tap the sky to aim"
  end
  return s
end

-- ── cheats ──────────────────────────────────────────────────────────────────

-- Cheats work while tanks are aiming, also after you have fired.
local function cheater(s, ctx)
  if s.phase ~= "aim" then return nil, "wait until the shells land" end
  return seat_of(s.players, ctx.uid), "not a player"
end

local function arm(s, ctx, what, why, victim)
  local k, err = cheater(s, ctx)
  if not k then return nil, err end
  local on = victim and 3 - k or k
  if s[what][on] then return nil, why end
  s[what][on] = true
  event(s, what, { seat = k })
  return s
end

function cheat_homing(s, a, ctx) return arm(s, ctx, "homing", "your shell is homing already") end
function cheat_triple(s, a, ctx) return arm(s, ctx, "triple", "three shells are loaded already") end
function cheat_mirror(s, a, ctx) return arm(s, ctx, "mirror", "your shield is up already") end
function cheat_grease(s, a, ctx) return arm(s, ctx, "grease", "their barrel is greased already", true) end

function cheat_bounce(s, a, ctx)
  local k, err = cheater(s, ctx)
  if not k then return nil, err end
  local r = 3 - k
  local lo, hi = r == 1 and 5 or W // 2 + 4, r == 1 and W // 2 - 3 or W - 4
  -- Somewhere 5 to 10 cells away with solid ground, on their own side.
  local spots = {}
  for x = lo, hi do
    local d = math.abs(x - s.x[r])
    if d >= 5 and d <= 10 and ground(s.h, x) > s.lava + 100 then spots[#spots + 1] = x end
  end
  if #spots == 0 then return nil, "there is no ground to land on" end
  s.x[r] = spots[math.random(#spots)]
  s.y[r] = ground(s.h, s.x[r])
  s.moved[r] = s.n + 1
  event(s, "bounce", { seat = k, x = s.x[r] })
  return s
end

function cheat_airstrike(s, a, ctx)
  local k, err = cheater(s, ctx)
  if not k then return nil, err end
  local r, bombs = 3 - k, {}
  local dir, plane = k == 1 and 1 or -1, 19000
  local start = k == 1 and -8 or W + 9
  for i = 1, 5 do
    local x = clamp(s.x[r] + (i - 3) * 4 + math.random(-1, 1), 2, W - 1)
    local born = math.abs(x - start) * U // plane
    bombs[i] = { seat = k, first = k, bomb = true, x = x * U - dir * born * plane, y = 43 * U, vx = 0, vy = -2400,
                 ride = dir * plane, born = born, xs = {}, ys = {}, out = true }
  end
  local v = fly(s, bombs)
  v.super, v.by = true, k
  event(s, "volley", v)
  return s
end

-- ── look (the app's style: true dark, mint, pink, sky, yellow, coral) ───────

local C = {
  dark = "#121212", white = "#FFFFFF", cell = "#33102A", stone = "#A34A80", back = "#C77BA8", dim = "#4A1A3C",
  coral = "#FF6B6B", sky = "#4FC3F7", yellow = "#FFD93D", lime = "#A6E22E",
}
local SEAT = { "#00F5FF", "#FF0099" }
local GRASS = { "#98D8C8", "#4FC3F7", "#FFD93D", "#FFA07A" }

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
  return { type = "container", padding = padding,
           decoration = { color = color, borderRadius = radius, border = border }, child = child }
end

local function motion(child, to, from, opts)
  local m = { type = "motion", child = child, from = from }
  for k, v in pairs(to or {}) do m[k] = v end
  for k, v in pairs(opts or {}) do m[k] = v end
  return m
end

local function icon(name, size, color) return { type = "icon", icon = name, size = size, color = color } end
local function gap(n) return { type = "sizedBox", width = n, height = n } end

-- When the pain of the last flight starts for a seat, in ms after firing.
local function pain_at(s, k)
  if s.phase ~= "fly" then return 0 end
  for _, p in ipairs(s.log[1].pain) do
    if p.seat == k then return p.t end
  end
  return 0
end

-- Names, and health as a bar that drops the moment the shell lands.
local function players_bar(s, ctx, me)
  local function plate(k)
    local name = k == me and "You" or (ctx.names[s.players[k]] or "Opponent")
    local part = s.hp[k] / FULL
    local low = s.shown[k] <= 30
    local bar = { type = "container", height = 14, clipBehavior = "antiAlias",
                  decoration = { color = k == me and C.back or "#5E1C48", borderRadius = 7, border = { color = C.dark, width = 2 } },
                  child = motion(box(nil, low and C.coral or SEAT[k], 0), { sx = part, x = (part - 1) / 2 }, nil,
                    { ms = 420, delay = pain_at(s, k) }) }
    return { seat = k, name = name, value = tostring(s.shown[k]), child = bar }
  end
  return { type = "seats", me = me, stack = true, items = { plate(1), plate(2) } }
end

local function button(name, k, d, on)
  return { type = "sizedBox", width = 48, child = { type = "key", icon = name, height = 48, onTap = on and { actionType = "move", data = { k = k, d = d } } or nil } }
end

local function dial(label, value, k, on)
  return { type = "row", children = {
    button("remove_rounded", k, -1, on), gap(5),
    { type = "expanded", child = { type = "container", height = 48, alignment = "center", decoration = { color = C.cell, borderRadius = 12 },
      child = { type = "fittedBox", child = { type = "column", mainAxisSize = "min", children = {
        text(label, 15, "w700", C.white), text(value, 20, "w800", C.white, { family = "Orbitron" }),
      } } } } }, gap(5),
    button("add_rounded", k, 1, on),
  } }
end

local function controls(s, ctx, me, result)
  local aiming = s.phase == "aim" and not result
  local on = aiming and not s.fired[me]
  local rival = ctx.names[s.players[3 - me]] or "Opponent"
  local label = on and "YOUR SHOT" or (result and "GAME OVER" or (aiming and "FIRED" or "INCOMING!"))
  local sign = on and "rocket_launch_rounded" or (aiming and "lock_rounded" or "whatshot_rounded")
  local soon = LAVA_ROUND - s.round
  local hint = "Tap the sky: your shell climbs to that point"
  if aiming and s.fired[me] then hint = "Waiting for " .. rival .. ". You can still cheat"
  elseif aiming and s.fired[3 - me] then hint = rival .. " has fired. Hurry!"
  elseif soon <= 0 then hint = "The lava rises every round now"
  elseif soon <= 3 then hint = "Lava starts rising in " .. soon .. (soon == 1 and " round" or " rounds")
  elseif s.round > 2 then hint = "White dots: where your last shell went" end
  local up = me == 1 and s.a[1] or 180 - s.a[2]
  return {
    { type = "banner", icon = sign, mine = on, text = label, hint = hint, hidden = result and true or false },
    { type = "row", children = {
      { type = "expanded", flex = 6, child = { type = "column", mainAxisSize = "min", children = {
        dial("ANGLE", up .. "°", "a", on), gap(5), dial("POWER", tostring(s.p[me]), "p", on) } } }, gap(8),
      { type = "expanded", flex = 4, child = { type = "key", height = 101, icon = sign, text = on and "FIRE!" or aiming and "FIRED" or "WAIT", color = C.coral,
        onTap = on and { actionType = "move", data = { k = "fire" } } or nil } },
    } },
  }
end

-- ── the battlefield ─────────────────────────────────────────────────────────

local function Y(up) return H + 0.5 - up / 100 end   -- height to board row

-- A tank out of simple shapes, all turned with the ground it stands on.
local function tank(s, k, me, result, add)
  local id, x, up, color = "t" .. k, s.x[k], s.y[k], SEAT[k]
  local slope = clamp((s.h[x + 2] - s.h[x - 2]) / 400, -0.7, 0.7)
  local tilt = -math.atan(slope)
  local ca, sa = math.cos(tilt), math.sin(tilt)
  local dead, delay = s.hp[k] <= 0, 0
  if s.phase == "fly" then delay = s.log[1].shift[k] or pain_at(s, k) end
  if s.sunk[k] then up = s.lava - 60 end
  local e = s.log[1]
  local jump = e and e.kind == "bounce" and 3 - e.seat == k
  if jump then delay = 60 end
  local wreck = dead and (s.phase ~= "fly" or true)
  local paint = wreck and C.back or color
  local turn = tilt / (2 * math.pi)
  local function part(name, dx, dy, it)
    it.id = id .. name
    it.x, it.y = x + dx * ca - dy * sa, Y(up) + dx * sa + dy * ca
    it.rotate = (it.rotate or 0) + (it.free and 0 or turn)
    it.free, it.z, it.enter, it.delay = nil, (it.z or 0) + 20, "none", delay
    if jump then it.arc, it.ms = 11, 620 else it.style = it.style or "drop" end
    add(it)
  end
  part("base", 0, -0.7, { shape = "box", w = 5.4, h = 1.6, radius = 0.5, color = C.dark, edge = paint, border = 0.16, z = 3 })
  for n = -1, 1 do part("w" .. n, n * 1.6, -0.7, { size = 0.8, color = C.white, z = 4 }) end
  part("top", 0, -3, { shape = "circle", size = 2.8, color = paint, edge = C.dark, border = 0.13, z = 1.5 })
  part("hull", 0, -2.1, { shape = "box", w = 4.9, h = 2.1, radius = 0.35, color = paint, edge = C.dark, border = 0.17, z = 2 })
  -- The barrel is where the shell comes out; three when three are loaded.
  local px, py = x + 2.6 * sa, Y(up) - 2.6 * ca
  for n = -1, 1 do
    local a = s.a[k] + (s.triple[k] and n * 11 or 0)
    local c, d = cos(a) / 10000, sin(a) / 10000
    local it = { id = id .. "gun" .. n, x = px + c * 2, y = py - d * 2, w = 4, h = s.triple[k] and 1 or 1.4, shape = "box", radius = 0.3,
          rotate = -a / 360, color = wreck and C.back or (s.grease[k] and C.lime or C.white), edge = C.dark, border = 0.2, z = 21, enter = "none",
          delay = delay, pulse = s.grease[k] and not wreck }
    if jump then it.arc, it.ms = 11, 620 elseif delay > 0 then it.style = "drop" end
    add(it)
  end
  if wreck then return end

  -- What belongs to the tank jumps with it.
  local function with(it)
    if jump then it.arc, it.ms, it.delay = 11, 620, delay end
    add(it)
  end
  -- What is loaded, above the tank: both players see it.
  local lift, tags = Y(up) - 7.4, {}
  if s.homing[k] then tags[#tags + 1] = { "gps_fixed_rounded", C.coral } end
  if s.triple[k] then tags[#tags + 1] = { "filter_3_rounded", C.yellow } end
  if s.grease[k] then tags[#tags + 1] = { "water_drop_rounded", C.lime } end
  if s.fired[k] and s.phase == "aim" then tags[#tags + 1] = { "lock_rounded", "#FFFFFF" } end
  for i, t in ipairs(tags) do
    with({ id = id .. t[1], x = x + (i - (#tags + 1) / 2) * 4, y = lift, size = 4.4, icon = t[1], color = t[2], z = 30, leave = "burst" })
  end
  if k == me and not result and s.round == 1 and #tags == 0 and s.phase == "aim" then
    add({ id = "you", x = x, y = Y(up) + 4, size = 7, text = "YOU", color = C.white, z = 30, pulse = true })
  end
  if s.mirror[k] then
    with({ id = id .. "dome", x = x, y = Y(up) - 1.4, size = 9.4, color = "#4FC3F7@14", edge = "#A7E1FB", border = 0.07,
          z = 28, pulse = true, enter = "grow", leave = "burst", delay = delay })
  end
  if s.homing[3 - k] then
    with({ id = id .. "mark", x = x, y = Y(up) - 1.6, size = 7.6, shape = "ring", color = C.coral, z = 29, pulse = true, spin = 0.3,
          enter = "grow", leave = "burst" })
  end
end

-- Effects of one thing that happened. Every id has the number of its event,
-- so it plays once.
local function effects_of(s, f, list)
  local n = 0
  local function add(e)
    n = n + 1
    if #list >= 40 then return end    -- the app reads 40, newest first
    e.id = f.id .. "." .. n
    list[#list + 1] = e
  end
  local function at(k, up) return { x = s.x[k], y = Y(s.y[k]) - (up or 2) } end
  if f.kind == "volley" then
    if f.super then
      add({ fx = "text", at = { x = W / 2, y = 17 }, text = "AIR STRIKE!", color = SEAT[f.by], size = 6.5, ms = 1300, sound = "go", buzz = "heavy" })
      add({ fx = "flash", color = "#FF6B6B", power = 0.5 })
      add({ sound = "whoosh", delay = 350 })
    else
      for _, b in ipairs(f.shells) do
        if not b.third or b == f.shells[1] or b == f.shells[#f.shells] then
          local x, y = b.path[1] / 10, H + 0.5 - b.path[2] / 10
          add({ fx = "smoke", at = { x = x, y = y }, size = 2.4, count = 8 })
          add({ fx = "sparks", at = { x = x, y = y }, size = 1.6, count = 9, color = SEAT[b.seat], sound = "explode", power = 0.35 })
        end
      end
      add({ fx = "kick", power = 0.7, buzz = "medium" })
    end
    for i, b in ipairs(f.booms) do
      local p, big = { x = b.x / 100, y = Y(b.y) }, b.r / 330
      -- Fire and weight, then earth thrown up, then a slow column of smoke.
      add({ fx = "explode", at = p, size = 2 * big, power = i > 3 and 0.6 or 1, delay = b.t })
      if #f.booms < 5 or i % 2 == 1 then
        add({ fx = "burst", at = p, size = 2.6 * big, count = 26, color = "#996049", delay = b.t + 30, sound = false, buzz = false })
        add({ fx = "smoke", at = { x = p.x, y = p.y - 1.5 }, size = 3.4 * big, count = 10, color = "#FFFFFF@50", delay = b.t + 90 })
      end
    end
    for _, p in ipairs(f.pain) do
      local spot = at(p.seat, 7)
      if p.note == "lava" then
        add({ fx = "fire", at = at(p.seat, 0), size = 7, ms = 1500, delay = p.t + 250 })
        add({ fx = "text", at = spot, text = "INTO THE LAVA!", color = "#FF7A2A", size = 4.6, delay = p.t + 250, ms = 1500 })
      elseif #f.pain < 5 or p.dmg >= 8 then
        add({ fx = "text", at = p.note == "fall" and at(p.seat, 3) or spot, text = "-" .. p.dmg .. (p.note == "fall" and " FALL" or ""),
              color = p.note == "fall" and C.yellow or "#FFFFFF", size = p.dmg >= 20 and 5.5 or 4, delay = p.t + 60 + n % 3 * 60, ms = 1300 })
      end
      if p.note == "own" then
        add({ fx = "text", at = { x = W / 2, y = 17 }, text = "OWN GOAL!", color = C.yellow, size = 6, delay = p.t + 260, ms = 1500, sound = "steal" })
      elseif p.note == "hit" and not f.super and p.dmg >= 25 then
        add({ fx = "text", at = { x = W / 2, y = 17 }, text = "DIRECT HIT!", color = SEAT[3 - p.seat], size = 5.5, delay = p.t + 200, ms = 1200 })
      end
    end
    for _, p in ipairs(f.notes) do
      local spot = { x = p.x / 100, y = Y(p.y) }
      if p.kind == "back" then
        add({ fx = "shockwave", at = at(p.seat, 1.4), size = 5, color = C.sky, delay = p.t, sound = "zap", buzz = "heavy" })
        add({ fx = "text", at = { x = W / 2, y = 17 }, text = "RIGHT BACK AT YOU!", color = C.sky, size = 4.6, delay = p.t + 60, ms = 1300 })
      elseif p.kind == "block" then
        add({ fx = "ice", at = spot, size = 4, ms = 300, delay = p.t })
        add({ fx = "text", at = spot, text = "BLOCKED", color = C.sky, size = 4, delay = p.t })
      elseif p.kind == "clash" then
        add({ fx = "text", at = { x = spot.x, y = spot.y + 5 }, text = "MID-AIR CRASH!", color = C.yellow, size = 5, delay = p.t + 80, ms = 1400 })
        add({ fx = "flash", power = 0.7, delay = p.t })
      elseif p.kind == "splash" then
        add({ fx = "fire", at = spot, size = 4, ms = 500, delay = p.t })
      end
    end
    for k = 1, 2 do
      if f.greased and f.greased[k] then
        add({ fx = "text", at = at(k, 9), text = "SLIPPED!", color = C.lime, size = 5, delay = 60, sound = "slash" })
      end
    end
  elseif f.kind == "ready" then
    add({ fx = "shockwave", at = at(f.seat), size = 3, color = SEAT[f.seat], sound = "place", buzz = "light" })
  elseif f.kind == "lava" then
    add({ fx = "text", at = { x = W / 2, y = 17 }, text = "LAVA RISES!", color = "#FF7A2A", size = 5.5, ms = 1200, sound = "fire", buzz = "medium" })
    add({ fx = "shake", power = 0.5 })
    for _, k in ipairs(f.sank) do
      add({ fx = "fire", at = at(k, 0), size = 7, ms = 1500 })
      add({ fx = "explode", at = at(k), size = 2.4, delay = 500 })
    end
  elseif f.kind == "homing" then
    local r = 3 - f.seat
    add({ fx = "beam", at = at(f.seat, 3), to = at(r), color = C.coral, size = 1.2, ms = 500 })
    add({ fx = "text", at = at(r, 9), text = "LOCKED ON", color = C.coral, size = 4.6, delay = 140, sound = "tick" })
  elseif f.kind == "triple" then
    for i = 0, 2 do add({ fx = "burst", at = at(f.seat, 4), size = 1.8, color = C.yellow, delay = i * 130, sound = "place" }) end
    add({ fx = "text", at = at(f.seat, 9), text = "TRIPLE!", color = C.yellow, size = 5, delay = 100 })
  elseif f.kind == "mirror" then
    add({ fx = "shockwave", at = at(f.seat, 1.4), size = 5, color = C.sky, sound = "freeze", buzz = "medium" })
    add({ fx = "text", at = at(f.seat, 9), text = "MIRROR UP", color = C.sky, size = 4.6, delay = 100 })
  elseif f.kind == "grease" then
    local r = 3 - f.seat
    add({ fx = "burst", at = at(r, 4), size = 3, count = 34, color = C.lime, sound = "slash", buzz = "medium" })
    add({ fx = "text", at = at(r, 9), text = "GREASED!", color = C.lime, size = 5, delay = 80 })
  elseif f.kind == "bounce" then
    local r = 3 - f.seat
    add({ fx = "text", at = { x = W / 2, y = 17 }, text = "BOING!", color = C.yellow, size = 7, sound = "whoosh", buzz = "heavy" })
    add({ fx = "kick", angle = 0.75, power = 1 })
    add({ fx = "hit", at = { x = f.x, y = Y(s.y[r]) }, size = 3, delay = 690 })
    add({ fx = "smoke", at = { x = f.x, y = Y(s.y[r]) }, size = 3.4, count = 12, color = "#996049", delay = 690 })
  end
end

local STARS = { 5, 6, 12, 14, 19, 5, 26, 11, 38, 4, 45, 13, 51, 6, 59, 15, 9, 20, 55, 21, 33, 14 }
local STONES = { 5, 5, 11, 9, 17, 6, 23, 10, 28, 4, 36, 8, 42, 5, 49, 9, 54, 4, 60, 7 }

local function battlefield(s, me, result)
  local items, flying = {}, s.phase == "fly"
  local function add(it) items[#items + 1] = it end

  -- Sky: stars, a moon, and clouds that blow with the wind.
  for i = 1, #STARS, 2 do
    add({ id = "s" .. i, x = STARS[i], y = STARS[i + 1], size = i % 3 == 0 and 0.8 or 0.55, color = C.back, z = 0, enter = "none" })
  end
  add({ id = "moon", x = 53, y = 9, size = 6, shape = "circle", color = "#FFD0BC", z = 0, enter = "none" })
  for i = 1, 3 do
    local x = (i * 29 * 4 + s.drift) % 336 / 4 - 10
    add({ id = "c" .. i, x = x, y = 7 + i * 5 % 11, w = 9 + i, h = 1.8, shape = "box", radius = 0.5, color = "#5E1C48", z = 1,
          style = "flow", ms = 500, enter = "fade" })
  end

  -- Lava lies behind the ground: every deep hole shows it.
  for i = 0, 1 do
    add({ id = "hot" .. i, x = 16.5 + i * 32, y = Y(s.lava) + 20.4, w = 32.4, h = 40, radius = 0, shape = "box", color = "#FF7A2A", z = 5, ms = 900, enter = "none" })
    add({ id = "top" .. i, x = 16.5 + i * 32, y = Y(s.lava) + 0.3, w = 32.4, h = 0.9, radius = 0, shape = "box", color = "#FFD93D", z = 6, ms = 900, enter = "none" })
  end

  -- Ground: tall columns that sink, under a line of grass that follows them.
  local grass = GRASS[s.theme]
  for i = 1, W do
    local wait = flying and s.log[1].dug[i] or 0
    local y = Y(s.h[i])
    add({ id = i, x = i, y = y + 20, w = 1.12, h = 40, shape = "box", color = C.stone, z = 10, ms = 170, delay = wait })
    if i < W then
      local d = Y(s.h[i + 1]) - y
      local wide = math.sqrt(1 + d * d)
      add({ id = "g" .. i, x = i + 0.5, y = y + d / 2 + 0.25, w = wide + 0.4, h = 0.95, shape = "box", radius = 0.4, rotate = math.atan(d) / (2 * math.pi),
            color = (s.burnt[i] or s.burnt[i + 1]) and "#994919" or grass, z = 12, ms = 170, delay = wait })
    end
  end
  for i = 1, #STONES, 2 do
    local x, up = STONES[i], STONES[i + 1] * 100
    if s.h[x] > up + 150 then
      add({ id = "r" .. i, x = x, y = Y(up), w = 1.6 + i % 3 * 0.5, h = 1.1, radius = 0.5, color = C.back, z = 11, enter = "none" })
    end
  end

  for k = 1, 2 do tank(s, k, me, result, add) end

  if flying then
    -- Shells. The way starts and ends twice, so the app keeps an even speed;
    -- the very last stop is far below, out of sight behind the ground.
    for n, b in ipairs(s.log[1].shells) do
      local from = { x = b.path[1] / 10, y = H + 0.5 - b.path[2] / 10 }
      local path, high, above = {}, {}, false
      for i = 1, #b.path, 2 do
        local x, y = b.path[i] / 10, H + 0.5 - b.path[i + 1] / 10
        path[#path + 1] = { x = x, y = y }
        high[#high + 1] = { x = x, y = y < -0.5 and 1.6 or -5 }
        above = above or y < -0.5
      end
      local len = #path
      local time = b.ms * (len + 2) // (len - 1)
      path[len + 1] = { x = path[len].x, y = 70 }
      add({ id = "b" .. s.log[1].id .. "." .. n, x = path[len].x, y = 70, from = from, path = path, ms = time, z = 9,
            size = b.third and 1.7 or 2.3, shape = "circle", color = b.bomb and C.coral or C.white, trail = SEAT[b.seat], edge = SEAT[b.seat], border = 0.2 })
      if above then
        high[len + 1] = { x = path[len].x, y = -5 }
        add({ id = "h" .. s.log[1].id .. "." .. n, x = path[len].x, y = -5, from = { x = from.x, y = -5 }, path = high, ms = time, z = 40, size = 2, shape = "triangle",
              color = SEAT[b.seat] })
      end
    end
    if s.log[1].super then
      local right, way = s.log[1].by == 1, {}
      for i = 0, 10 do way[i + 1] = { x = right and -8 + i * 8.3 or 73 - i * 8.3, y = 5 } end
      add({ id = "plane" .. s.log[1].id, x = right and 75 or -10, y = 5, from = way[1], path = way, ms = 2110,
            icon = "airplanemode_active_rounded", size = 9, rotate = right and 0.25 or -0.25, color = SEAT[s.log[1].by], z = 41 })
    end
  elseif not result then
    -- Where my last shell went, and the start of the next one.
    local g = s.ghost[me]
    for i = 3, #g - 2, 2 do
      add({ id = "l" .. i, x = g[i] / 10, y = H + 0.5 - g[i + 1] / 10, size = 1.3, color = C.white, edge = C.dark, border = 0.12, z = 7, style = "snap", enter = "fade" })
    end
    if not s.fired[me] then
      local b = shot(s, me, s.a[me], s.p[me])
      for t = 1, 24 do
        b.vx, b.vy = b.vx + s.wind * WIND, b.vy - G
        b.x, b.y = b.x + b.vx, b.y + b.vy
        if t % 3 == 0 then
          add({ id = "d" .. t, x = b.x / U, y = H + 0.5 - b.y / U, size = 1.6 - t / 30, color = s.grease[me] and C.lime or SEAT[me], z = 25, ms = 140 })
        end
      end
    end
  end

  -- Time and wind, at the top of the sky.
  local sec = (s.left + 1) // 2
  if s.phase == "aim" and not result then
    add({ id = "clock", x = W / 2 + 0.5, y = 5.2, size = 11, text = tostring(sec), color = sec <= 5 and C.yellow or C.white, z = 45,
          bump = sec <= 5 and sec or nil })
  end
  local force = math.abs(s.wind)
  local arrow = icon(s.wind < 0 and "chevron_left_rounded" or "chevron_right_rounded", 22, C.white)
  local kids = { text(force == 0 and "NO WIND" or ("WIND " .. force), 17, "w700", C.white) }
  for _ = 1, (force + 1) // 2 do table.insert(kids, s.wind < 0 and 1 or #kids + 1, arrow) end
  add({ id = "wind", x = W / 2 + 0.5, y = 11, w = 30, h = 5, z = 44, enter = "none",
        child = { type = "center", child = { type = "row", mainAxisSize = "min", children = kids } } })

  local list = {}
  for i = 1, #s.log do effects_of(s, s.log[i], list) end
  if s.phase == "aim" and sec <= 3 and not result and not s.fired[me] then
    table.insert(list, 1, { id = "k" .. s.round .. "." .. sec, sound = "tick" })
  end
  return {
    type = "sprites", cols = W, rows = H, clip = true, label = "Battlefield",
    each = { radius = 0 },
    items = items, effects = list,
    onTap = not flying and not result and not s.fired[me] and { actionType = "move", data = { k = "aim" } } or nil,
  }
end

function view(s, ctx)
  local result = ctx.outcome or outcome(s)
  local me = seat_of(s.players, ctx.me) or 1
  local children = {
    players_bar(s, ctx, me),
    -- A window into the night, on the table.
    box({ type = "container", clipBehavior = "antiAlias", decoration = { color = C.cell, borderRadius = 14 }, child = battlefield(s, me, result) }, "#5E1C48", 14),
  }
  for _, w in ipairs(controls(s, ctx, me, result)) do children[#children + 1] = w end
  return { type = "column", mainAxisSize = "min", crossAxisAlignment = "stretch", children = children }
end

-- Better Driving for VISE (Luau): steadier launches and corners without changing the feel, optional engine power, a
-- vehicle that holds together, a seatbelt, a speed limit held on part throttle, and autodrive. The VISE twin of the
-- PengVIn and ViceHook mods of the same name; the rules are the same.
-- Not here: the Sport gearbox (it writes to the game's memory, which VISE scripts cannot) and the state file for HUDs.
--
-- VISE menu (F4 or Insert, pad RB + D-pad left) > Extensions & Custom Menus > Better Driving.
-- Autodrive: brake to take over (S on the keyboard, or the left trigger: LT on Xbox, L2 on PlayStation).
-- Settings are remembered between starts. Remove: delete this file.
--
-- Written in the part of Luau that is also plain Lua, so its test runs with `lua` (vise/tests/test.lua).
local MenuBridge = require("menu_bridge")

local VERSION = "1.7.4"
local LEVELS = {"Off", "Light", "Strong"}
local POWERS = {"Game's own", "x1.25", "x1.5", "x2"}
local PACES = {"Calm", "Normal", "Fast"}
local LIMITS = {"Off", "At the limit", "Limit +10 %", "Limit +20 %"}

-- ---- the rules, apart from the game so they can be tested --------------------------------------------------------
local B = {POWER = {1, 1.25, 1.5, 2}, PACE = {15, 20, 30}, BIKE_SHARE = 0.5}
local atan2 = math.atan2 or math.atan
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function number(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
local function fade(v, full, none) return clamp((none - v) / (none - full), 0, 1) end

-- The sideways push, in m/s2 in the vehicle's own frame (positive: to its right), that takes some of a slide away.
-- `launch` and `corner` are 1 (off) to 3 (strong); `side` and `forward` the speed across and along the vehicle.
-- It only ever works against the sideways speed, in proportion to it and never past a ceiling: the snap is taken
-- out, not the slide. Launch help is whole to 8 m/s and gone by 14, on slides up to 20 degrees (gone by 45);
-- cornering help comes in between, only on small slides: up to 8 degrees, gone by 25. Nothing in reverse.
local L_RATE, L_MOST, C_RATE, C_MOST = {0, 1.5, 3}, {0, 4, 6}, {0, 0.6, 1.2}, {0, 2.5, 4}
function B.assist(launch, corner, side, forward)
  if not number(side) or not number(forward) or forward < 0.5 or side == 0 then return 0 end
  local speed = math.sqrt(side * side + forward * forward)
  local slip = math.deg(atan2(math.abs(side), forward))
  local l = math.min(L_RATE[launch] * math.abs(side), L_MOST[launch]) * fade(speed, 8, 14) * fade(slip, 20, 45)
  local c = math.min(C_RATE[corner] * math.abs(side), C_MOST[corner]) * (1 - fade(speed, 8, 14)) * fade(slip, 8, 25)
  return (side > 0 and -1 or 1) * math.max(l, c)
end
-- The vehicle's speed across itself (positive: to its right) and along itself, from its speed in the world.
function B.across_along(vx, vy, vz, fx, fy, fz)
  local flat = math.max(1e-3, math.sqrt(fx * fx + fy * fy))
  return (vx * fy - vy * fx) / flat, vx * fx + vy * fy + vz * fz
end
-- Whether the game's speed in the world can be believed against its plain speed (within a fifth).
function B.believable(vx, vy, vz, speed)
  local whole = math.sqrt(vx * vx + vy * vy + vz * vz)
  return number(whole) and number(speed) and math.abs(whole - speed) <= 0.2 * math.max(speed, 1)
end
-- Up to half as much again in a downpour (the game's rain level, 0 to 1).
function B.wet(rain) return 1 + 0.5 * (number(rain) and clamp(rain, 0, 1) or 0) end
-- The share of its engine power (0.05 to 1) the vehicle keeps so that it holds the road's limit; 1 is free.
-- `setting` is 1 (off) to 4, `limit` and `speed` in m/s, `throttle` 0 to 1. Full power up to 3 m/s under the
-- limit, then less, down to a twentieth at it; floored (0.9) it is free. A limit that cannot be a road's (under 5
-- or over 60 m/s, or no number) is not followed.
function B.hold(setting, limit, speed, throttle)
  if setting <= 1 or throttle >= 0.9 or not number(speed) or not number(limit) or limit < 5 or limit > 60 then return 1 end
  return clamp((limit * ({1, 1, 1.1, 1.2})[setting] - speed) / 3, 0.05, 1)
end
-- Autodrive: 0 off, 1 cruising, 2 to the waypoint. What it becomes, and what to say. `ask` is the mode an action
-- asked for (asking for the running mode again turns it off). It ends when the player brakes, leaves the vehicle,
-- or, on the way to the waypoint, when the waypoint is gone (the game removes it on arrival).
function B.autodrive(mode, ask, in_vehicle, brake, waypoint)
  if ask then
    if ask == mode then return 0, "Autodrive off" end
    if not in_vehicle then return mode, "Get in a vehicle first" end
    if ask == 2 and not waypoint then return mode, "No waypoint set" end
    if ask == 2 then return 2, "Autodrive: to the waypoint. Brake to take over" end
    return 1, "Autodrive: cruising. Brake to take over"
  end
  if mode == 0 or not in_vehicle then return 0 end
  if brake then return 0, "Autodrive off: you have the wheel" end
  if mode == 2 and not waypoint then return 0, "Autodrive: arrived" end
  return mode
end
-- For a switch the game keeps once set: what to send now, or nil. Nothing while it was never turned on; once on,
-- turning it off is sent too. A new vehicle (`fresh`) gets it again. `sent` is a table with one field, `on`.
function B.switch(sent, want, fresh)
  if want and (not sent.on or fresh) then sent.on = true return true end
  if not want and sent.on then sent.on = false return false end
end
-- The next choice in a list, round to the first.
function B.next(list, value)
  for i, v in ipairs(list) do if v == value then return list[i % #list + 1] end end
  return list[1]
end
if BETTER_DRIVING_TEST then BETTER_DRIVING_TEST.logic = B end

-- ---- settings, remembered by VISE --------------------------------------------------------------------------------
local DEFAULTS = {on = true, launch = "Light", corner = "Light", bikes = false, wet = true, power = "Game's own",
  limit = "At the limit", pace = "Normal", sturdy = true, tyres = false, belt = true}
local CHOICES = {launch = LEVELS, corner = LEVELS, power = POWERS, limit = LIMITS, pace = PACES}
local cfg = {}
for key, default in pairs(DEFAULTS) do
  local ok, v = pcall(vise.storage.get, "better_driving." .. key)
  local list = CHOICES[key]
  local fits = ok and type(v) == type(default)
  if fits and list then fits = false for _, c in ipairs(list) do if c == v then fits = true end end end
  cfg[key] = fits and v or default
end
local function index(list, value) for i, v in ipairs(list) do if v == value then return i end end return 1 end
local function store(key, value) cfg[key] = value pcall(vise.storage.set, "better_driving." .. key, value) end

local function say(text)
  local shown = false
  if type(vise.gameui) == "table" and vise.gameui.notice then
    local ok, id = pcall(vise.gameui.notice, "tip", "", text, nil, 3)
    shown = ok and type(id) == "number"
  end
  vise.log("better_driving: " .. text .. (shown and "" or " (no notice shown)"))
end

-- ---- the menu ----------------------------------------------------------------------------------------------------
local ask, paused = nil, false
local bridge = MenuBridge.new()
local page = bridge:add_menu("better_driving", "Better Driving", "Steadier handling, speed limiter and autodrive.")
local LABELS = {launch = "Steady launches", corner = "Steady cornering", power = "Engine power",
  limit = "Follow the speed limit", pace = "Autodrive pace"}
local function label(key) page:set_label(key, LABELS[key] .. ": " .. cfg[key]) end
page:add_toggle("on", "Better Driving", "Turns everything below on or off.", cfg.on, function(v) store("on", v) end)
page:add_action("autodrive_cruise", "Autodrive: cruise", "The game drives you around. Pick again or brake to take over.", function() ask = 1 end)
page:add_action("autodrive_waypoint", "Autodrive: to the waypoint", "The game drives you to the map waypoint. Pick again or brake to take over.", function() ask = 2 end)
page:add_action("compare", "Steadying on or off", "Switches the steadying off and on again, to feel the difference.", function()
  paused = not paused
  say(paused and "Steadying off: the game's own handling" or "Steadying on")
end)
for _, key in ipairs({"launch", "corner", "power", "limit", "pace"}) do
  page:add_action(key, LABELS[key], "Pick to change.", function()
    store(key, B.next(CHOICES[key], cfg[key]))
    label(key)
  end)
  label(key)
end
page:add_toggle("bikes", "Steady motorcycles too", "Half the push of a car. Pedal bicycles are left alone.", cfg.bikes, function(v) store("bikes", v) end)
page:add_toggle("wet", "More help in the rain", "Up to half as much again on a wet road.", cfg.wet, function(v) store("wet", v) end)
page:add_toggle("sturdy", "Sturdy vehicle", "Axles hold, wheels stay on and the engine does not wear out.", cfg.sturdy, function(v) store("sturdy", v) end)
page:add_toggle("tyres", "Tyres never burst", "Bullets and kerbs leave the tyres whole.", cfg.tyres, function(v) store("tyres", v) end)
page:add_toggle("belt", "Seatbelt", "You are never thrown off a bike or out through the windscreen.", cfg.belt, function(v) store("belt", v) end)
pcall(bridge.sync, bridge, true)

-- ---- the game ----------------------------------------------------------------------------------------------------
local missing = {}
-- A native call by name and signature; on an error it is given up for the session and said once in the log.
local function call(name, sig, ...)
  if missing[name] then return nil end
  local res = table.pack(pcall(vise.native.call, name, sig, ...))
  if res[1] then return table.unpack(res, 2, res.n) end
  missing[name] = true
  vise.log("better_driving: goes on without " .. name .. ": " .. tostring(res[2]))
  return nil
end
local function valid(h) return type(h) == "number" and vise.native.handle_valid(h) end
local function pad_axis(name)
  if not (vise.input and vise.input.pad_axis) then return 0 end
  local ok, v = pcall(vise.input.pad_axis, name)
  return ok and number(v) and v or 0
end
local function key_down(name)
  if not (vise.input and vise.input.is_down) then return false end
  local ok, v = pcall(vise.input.is_down, name)
  return ok and v == true
end

local THROTTLE, HANDBRAKE = 0xEA0151DC, 0x281E61A5
local STYLE = 786603  -- obeys the lights, goes round other cars (the cruise task; ViceMenu's own autodrive uses it)
local out = buffer.create(16)
-- What the driver asks of the vehicle, 0 to 1, or nil if the game does not say.
local function control(v, key)
  buffer.writef32(out, 0, 0)
  if call("VEHICLE::_TRY_GET_VEHICLE_CONTROL_INPUT_VALUE", "h,u32,buf->b", v, key, out) ~= true then return nil end
  local value = buffer.readf32(out, 0)
  return number(value) and clamp(value, 0, 1) or nil
end
-- 1 a car or a quad, 2 a motorcycle, 0 anything else (never steadied or limited). The whole 64-bit model key.
local function kind_of(v)
  local key = call("ENTITY::GET_ENTITY_MODEL", "h->u64", v)
  if key == nil then return 0 end
  if call("VEHICLE::IS_THIS_MODEL_A_CAR", "u64->b", key) or call("VEHICLE::IS_THIS_MODEL_A_QUADBIKE", "u64->b", key) then return 1 end
  if call("VEHICLE::IS_THIS_MODEL_A_BIKE", "u64->b", key) and not call("VEHICLE::IS_THIS_MODEL_A_BICYCLE", "u64->b", key) then return 2 end
  return 0
end

local s = {auto = 0, kind = 0, helped = 0, peak = 0, clock = 0, summary_at = 60, slow_at = 0, rest_until = 0,
  frame = 0, belt = {}, sturdy = {}, tyres = {}}

local function drive(dt)
  local on = cfg.on
  local me = call("PLAYER::PLAYER_PED_ID", "->h")
  if not valid(me) then return end
  local v = call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", me, false)
  if not valid(v) then v = nil end
  -- only a vehicle the player drives: as a passenger (a taxi) it is someone else's. An empty driver's seat counts.
  if v then
    local driver = call("VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", v, -1)
    if valid(driver) and driver ~= me then v = nil end
  end
  local fresh = v ~= s.car
  if fresh then
    if s.car and s.powered then call("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE", "h,f32->", s.car, 1.0) end  -- its own engine back
    s.car, s.powered, s.kind = v, false, v and kind_of(v) or 0
    if v then vise.log("better_driving: " .. ({[0] = "vehicle: not a car or motorbike; left to the game", "vehicle: a car", "vehicle: a motorbike"})[s.kind]) end
  end
  local slow = fresh or s.clock >= s.slow_at
  if slow then
    s.slow_at = s.clock + 0.5  -- the game's scripts set switches back now and then
    local belt = B.switch(s.belt, on and cfg.belt, true)  -- the seatbelt is the player's, in a vehicle or not
    if belt ~= nil then call("PED::SET_PED_CAN_BE_KNOCKED_OFF_VEHICLE", "h,i32->", me, belt and 1 or 0) end
  end

  -- autodrive: the game's own driver takes the wheel; braking (S, or the left trigger on any pad) gives it back
  if ask or s.auto ~= 0 then
    local brake = key_down("S") or pad_axis("LT") > 0.3
    local nxt, text = B.autodrive(s.auto, ask, v ~= nil, brake, call("MAP::IS_WAYPOINT_ACTIVE", "->b") == true)
    local pace = B.PACE[index(PACES, cfg.pace)]
    if v and nxt ~= 0 and (nxt ~= s.auto or fresh) then
      if nxt == 2 then  -- exactly ViceMenu's own call, which is seen working
        local x, y, z = call("MAP::_GET_WAYPOINT_COORDS", "->v3")
        call("TASK::TASK_VEHICLE_DRIVE_TO_COORD", "h,h,v3,f32,i32,u32,i32,f32,f32->", me, v, x or 0, y or 0, z or 0, pace, 0, 0, 0, 10.0, -1.0)
      else
        call("TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", me, v, pace, STYLE, false)
        call("TASK::SET_DRIVE_TASK_CRUISE_SPEED", "h,f32->", me, pace)
      end
    elseif nxt == 0 and s.auto ~= 0 and v then
      call("TASK::CLEAR_PED_TASKS", "h,b,b->", me, true, false)  -- on foot the task has ended with the vehicle
    end
    s.auto, ask = nxt, nil
    if text then say(text) end
  end
  if not v then return end

  local speed = call("ENTITY::GET_ENTITY_SPEED", "h->f32", v) or 0
  -- the speed limit: on part throttle the engine is eased off towards it; floored, it is free
  local share = 1
  local follow = (on and s.auto == 0 and s.kind ~= 0) and index(LIMITS, cfg.limit) or 1
  if follow > 1 then
    local limit = call("VEHICLE::_GET_SEGMENT_SPEED_LIMIT_FOR_VEHICLE", "h,b->f32", v, false)
    local throttle = math.max(control(v, THROTTLE) or 0, pad_axis("RT"))
    if limit then share = B.hold(follow, limit, speed, throttle) end
  end
  -- engine power: every frame while it differs from the game's own, and back to that once
  local power = share * (on and B.POWER[index(POWERS, cfg.power)] or 1)
  if power ~= 1 or s.powered then
    call("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE", "h,f32->", v, power)
    s.powered = power ~= 1
  end

  -- steadying: a push against the sideways speed, across the vehicle, while all wheels are on the road. Not while
  -- autodrive has the wheel.
  local steadied = on and not paused and s.auto == 0 and (s.kind == 1 or (s.kind == 2 and cfg.bikes))
  local launch = steadied and index(LEVELS, cfg.launch) or 1
  local corner = steadied and index(LEVELS, cfg.corner) or 1
  if launch + corner > 2 then
    if call("ENTITY::HAS_ENTITY_COLLIDED_WITH_ANYTHING", "h->b", v) then s.rest_until = s.clock + 0.5 end
    local vx, vy, vz = call("ENTITY::GET_ENTITY_SPEED_VECTOR", "h,b->v3", v, false)
    local fx, fy, fz = call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", v)
    -- a pulled handbrake asks for the slide: never worked against
    if number(vx) and number(fx) and speed > 2 and not ((control(v, HANDBRAKE) or 0) > 0.1) then
      local side, forward = B.across_along(vx, vy, vz, fx, fy, fz)
      local ok = B.believable(vx, vy, vz, speed)
      if s.frame == 0 and speed > 8 then
        s.frame = ok and 1 or 2
        vise.log(string.format("better_driving: speed across %.1f, along %.1f against %.1f m/s: %s", side, forward, speed, ok and "believed" or "not believed; no steadying"))
      end
      local a = (ok and s.clock >= s.rest_until) and B.assist(launch, corner, side, forward) or 0
      if a ~= 0 and cfg.wet then a = a * B.wet(call("MISC::GET_RAIN_LEVEL", "->f32")) end
      if s.kind == 2 then a = a * B.BIKE_SHARE end
      if a ~= 0 and call("VEHICLE::IS_VEHICLE_ON_ALL_WHEELS", "h->b", v) then
        s.helped, s.peak = s.helped + 1, math.max(s.peak, math.abs(a))
        call("ENTITY::APPLY_FORCE_TO_ENTITY", "h,i32,v3,v3,i32,b,b,b,b,b->", v, 0, a, 0.0, 0.0, 0.0, 0.0, 0.0, 0, true, false, true, true, true)
      end
    end
  end
  if s.clock >= s.summary_at then  -- once a minute of driving: what the steadying did, for the log
    s.summary_at = s.clock + 60
    if s.helped > 0 then vise.log(string.format("better_driving: steadied %d frames in the last minute, strongest push %.1f m/s2", s.helped, s.peak)) end
    s.helped, s.peak = 0, 0
  end
  if slow then
    local sturdy = B.switch(s.sturdy, on and cfg.sturdy, fresh)
    if sturdy ~= nil then
      call("VEHICLE::SET_VEHICLE_HAS_STRONG_AXLES", "h,b->", v, sturdy)
      call("VEHICLE::SET_VEHICLE_WHEELS_CAN_BREAK", "h,b->", v, not sturdy)
      call("VEHICLE::SET_VEHICLE_ENGINE_CAN_DEGRADE", "h,b->", v, not sturdy)
    end
    local tyres = B.switch(s.tyres, on and cfg.tyres, fresh)
    if tyres ~= nil then call("VEHICLE::SET_VEHICLE_TYRES_CAN_BURST", "h,b->", v, not tyres) end
  end
end

vise.log("better_driving: running " .. VERSION .. " (VISE)")
vise.on_tick(function(dt)
  pcall(bridge.poll, bridge)
  if bridge:is_dirty() then pcall(bridge.sync, bridge, false) end
  if not vise.native.available() then return end
  dt = (number(dt) and dt > 0) and math.min(dt, 0.25) or 0
  s.clock = s.clock + dt
  drive(dt)
end)

-- Better Driving for ViceMenu (ViceHook 0.12.0 or newer): steadier launches and corners without changing the feel,
-- optional engine power, a vehicle that holds together, a seatbelt, a speed limit held on part throttle, and
-- autodrive. The Lua twin of the PengVIn mod of the same name; the rules are the same.
-- Not here: the Sport gearbox (it writes to the game's memory, which a Lua mod cannot) and the state file for HUDs.
-- shortcut: Lua has no fault guard of its own, so a native that faults is ViceHook's to catch; a native that
-- errors is given up for the session and said once in the log.
local LEVELS = {"Off", "Light", "Strong"}
local POWERS = {"Game's own", "x1.25", "x1.5", "x2"}
local PACES = {"Calm", "Normal", "Fast"}
local LIMITS = {"Off", "At the limit", "Limit +10 %", "Limit +20 %"}

local cfg = vh.settings({
  {key = "on", label = "Better Driving", default = true},
  {key = "launch", label = "Steady launches", default = LEVELS[2], options = LEVELS},
  {key = "corner", label = "Steady cornering", default = LEVELS[2], options = LEVELS},
  {key = "bikes", label = "Steady motorcycles too", default = false},
  {key = "wet", label = "More help in the rain", default = true},
  {key = "power", label = "Engine power", default = POWERS[1], options = POWERS},
  {key = "limit", label = "Follow the speed limit", default = LIMITS[2], options = LIMITS},
  {key = "pace", label = "Autodrive pace", default = PACES[2], options = PACES},
  {key = "sturdy", label = "Sturdy vehicle", default = true},
  {key = "tyres", label = "Tyres never burst", default = false},
  {key = "belt", label = "Seatbelt", default = true},
})

-- ---- the rules, apart from the game so they can be tested --------------------------------------------------------
local B = {POWER = {1, 1.25, 1.5, 2}, PACE = {15, 20, 30}, BIKE_SHARE = 0.5}
local function index(list, value) for i, v in ipairs(list) do if v == value then return i end end return 1 end
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function number(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
-- From 1 at `full` and below to 0 at `none` and above.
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
  local slip = math.deg(math.atan(math.abs(side), forward))
  local l = math.min(L_RATE[launch] * math.abs(side), L_MOST[launch]) * fade(speed, 8, 14) * fade(slip, 20, 45)
  local c = math.min(C_RATE[corner] * math.abs(side), C_MOST[corner]) * (1 - fade(speed, 8, 14)) * fade(slip, 8, 25)
  return (side > 0 and -1 or 1) * math.max(l, c)
end
-- The vehicle's speed across itself (positive: to its right) and along itself, from its speed in the world.
function B.across_along(v, ahead)
  local flat = math.max(1e-3, math.sqrt(ahead.x * ahead.x + ahead.y * ahead.y))
  return (v.x * ahead.y - v.y * ahead.x) / flat, v.x * ahead.x + v.y * ahead.y + v.z * ahead.z
end
-- Whether a speed worked out from two positions can be believed against the game's plain speed (within a fifth).
function B.believable(v, speed)
  local whole = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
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
-- A float from a raw native cell (an integer holding its bits), or the number itself if it came typed.
function B.float(raw)
  if math.type(raw) == "integer" then return (string.unpack("<f", string.pack("<I4", raw & 0xFFFFFFFF))) end
  return type(raw) == "number" and raw or nil
end
-- Yes or no from a raw native cell, or from a boolean if it came typed; nil for anything else.
function B.yes(raw)
  if type(raw) == "boolean" then return raw end
  if math.type(raw) == "integer" then return raw & 0xFF ~= 0 end
end
if BETTER_DRIVING_TEST then BETTER_DRIVING_TEST.logic = B end

-- ---- the game ----------------------------------------------------------------------------------------------------
local missing = {}
local function try(default, name, ...)
  if missing[name] then return default end
  local ok, value = pcall(vh.native, name, ...)
  if ok then return value end
  missing[name] = true
  vh.log("goes on without " .. (type(name) == "number" and string.format("native 0x%016X", name) or name) .. ": " .. tostring(value))
  return default
end
-- Natives ViceHook has no name for, by id (PengVIn's catalogue for game build 1.0.2.1). Seen working in the PengVIn
-- twin: the model checks with the whole 64-bit model key, the speed limit in m/s, the control reading.
local IS_CAR, IS_QUAD, IS_BIKE, IS_BICYCLE = 0x53852E42645E00E9, 0xEAFCEB0E8164EABF, 0xDEDA33888CCE42E0, 0xD7CA5AE9D45F5198
local SPEED_LIMIT, CONTROL, THROTTLE, HANDBRAKE = 0x0E2EAF351DD42328, 0x2FB102F52A8CC950, 0xEA0151DC, 0x281E61A5
local STYLE = 786603  -- obeys the lights, goes round other cars (the cruise task; ViceMenu's own autodrive uses it)

local out
-- What the driver asks of the vehicle, 0 to 1, or nil if the game does not say.
local function control(v, key)
  if missing[CONTROL] then return nil end
  out = out or vh.buffer(16)
  out:set_f32(0, 0)
  if not B.yes(try(nil, CONTROL, v, key, out)) then return nil end
  local value = out:f32(0)
  return number(value) and clamp(value, 0, 1) or nil
end
local function pad() local ok, p = pcall(vh.pad) return ok and type(p) == "table" and p or nil end

-- 1 a car or a quad, 2 a motorcycle, 0 anything else (never steadied or limited).
-- shortcut: if this ViceHook cannot ask the model (no vh.model_key or no natives by id), every vehicle that is not a
-- bike counts as a car; a boat or an aircraft is then only kept from the push by "all wheels on the ground".
local function kind_of(me, v)
  local ok, key = pcall(vh.model_key, v)
  local car = nil
  if ok and math.type(key) == "integer" then car = B.yes(try(nil, IS_CAR, key)) end
  if car == nil then return try(false, "PED::IS_PED_ON_ANY_BIKE", me) and 2 or 1 end
  if car or B.yes(try(nil, IS_QUAD, key)) then return 1 end
  if B.yes(try(nil, IS_BIKE, key)) and not B.yes(try(nil, IS_BICYCLE, key)) then return 2 end
  return 0
end

local s = {auto = 0, kind = 0, helped = 0, peak = 0, summary_at = 0, slow_at = 0, rest_until = 0,
  belt = {}, sturdy = {}, tyres = {}}
local ask, paused, was_paused, last, said

local page = vh.page("Better Driving")
page:action("Steadying on or off", function() paused = not paused end)
page:action("Autodrive: cruise", function() ask = 1 end)
page:action("Autodrive: to the waypoint", function() ask = 2 end)

local function drive(now, dt)
  local on = cfg.on ~= false
  local me = try(nil, "PLAYER::PLAYER_PED_ID")
  if not me then return end
  local v = try(nil, "PED::GET_VEHICLE_PED_IS_USING", me, false)
  -- only a vehicle the player drives: as a passenger (a taxi) it is someone else's. Only told where ViceHook can
  -- compare two entities; an empty driver's seat counts as driving.
  if v and me == try(nil, "PLAYER::PLAYER_PED_ID") then
    local driver = try(nil, "VEHICLE::GET_PED_IN_VEHICLE_SEAT", v, -1)
    if driver and driver ~= me then v = nil end
  end
  local fresh = v ~= s.car
  if fresh then
    if s.car and s.powered then try(nil, "VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE", s.car, 1.0) end  -- its own engine back
    s.car, s.powered, s.at, s.kind = v, false, nil, v and kind_of(me, v) or 0
    if v then vh.log(({[0] = "vehicle: not a car or motorbike; left to the game", "vehicle: a car", "vehicle: a motorbike"})[s.kind]) end
  end
  local slow = fresh or now >= s.slow_at
  if slow then
    s.slow_at = now + 500  -- the game's scripts set switches back now and then
    local belt = B.switch(s.belt, on and cfg.belt ~= false, true)  -- the seatbelt is the player's, in a vehicle or not
    if belt ~= nil then try(nil, "PED::SET_PED_CAN_BE_KNOCKED_OFF_VEHICLE", me, belt and 1 or 0) end
  end

  -- autodrive: the game's own driver takes the wheel; braking gives it back
  if ask or s.auto ~= 0 then
    local p = pad()
    local next, say = B.autodrive(s.auto, ask, v ~= nil, p ~= nil and (p.lt or 0) > 0.3, try(false, "HUD::IS_WAYPOINT_ACTIVE") == true)
    local pace = B.PACE[index(PACES, cfg.pace)] + 0.0
    if v and next ~= 0 and (next ~= s.auto or fresh) then
      if next == 2 then  -- exactly ViceMenu's own call
        try(nil, "TASK::TASK_VEHICLE_DRIVE_TO_COORD", me, v, try({x = 0, y = 0, z = 0}, "MAP::_GET_WAYPOINT_COORDS"), pace, 0, 0, 0, 10.0, -1.0)
      else
        try(nil, "TASK::TASK_VEHICLE_DRIVE_WANDER", me, v, pace, STYLE, false)
        try(nil, "TASK::SET_DRIVE_TASK_CRUISE_SPEED", me, pace)
      end
    elseif next == 0 and s.auto ~= 0 and v then
      try(nil, "TASK::CLEAR_PED_TASKS", me, true, false)  -- on foot the task has ended with the vehicle
    end
    s.auto, ask = next, nil
    if say then vh.notify(say) end
  end
  if not v then return end

  local speed = try(0, "ENTITY::GET_ENTITY_SPEED", v)
  -- the speed limit: on part throttle the engine is eased off towards it; floored, it is free
  local share = 1
  local follow = on and s.auto == 0 and s.kind ~= 0 and index(LIMITS, cfg.limit) or 1
  if follow > 1 then
    local limit = B.float(try(nil, SPEED_LIMIT, v, false))
    local p = pad()
    local throttle = math.max(control(v, THROTTLE) or 0, p and p.rt or 0)
    if limit then share = B.hold(follow, limit, speed, throttle) end
  end
  -- engine power: every frame while it differs from the game's own, and back to that once
  local power = share * (on and B.POWER[index(POWERS, cfg.power)] or 1)
  if power ~= 1 or s.powered then
    try(nil, "VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE", v, power + 0.0)
    s.powered = power ~= 1
  end

  -- steadying: a push against the sideways speed, across the vehicle, while all wheels are on the road. Not while
  -- autodrive has the wheel. The speed in the world is worked out from where the vehicle stood a frame ago
  -- (ViceHook's table has no usable signature for the game's own speed vector) and checked against its plain speed.
  local steadied = on and not paused and s.auto == 0 and (s.kind == 1 or (s.kind == 2 and cfg.bikes == true))
  local launch, corner = steadied and index(LEVELS, cfg.launch) or 1, steadied and index(LEVELS, cfg.corner) or 1
  local at = try(nil, "ENTITY::GET_ENTITY_COORDS", v, true)
  local was = s.at
  s.at = at
  if launch + corner > 2 and at and was and dt >= 0.004 and dt <= 0.1 then
    if try(false, "ENTITY::HAS_ENTITY_COLLIDED_WITH_ANYTHING", v) then s.rest_until = now + 500 end
    local vel = {x = (at.x - was.x) / dt, y = (at.y - was.y) / dt, z = (at.z - was.z) / dt}
    local ahead = try(nil, "ENTITY::GET_ENTITY_FORWARD_VECTOR", v)
    -- a pulled handbrake asks for the slide: never worked against
    if ahead and speed > 2 and now >= s.rest_until and B.believable(vel, speed) and not ((control(v, HANDBRAKE) or 0) > 0.1) then
      local side, forward = B.across_along(vel, ahead)
      local a = B.assist(launch, corner, side, forward)
      if a ~= 0 and cfg.wet ~= false then a = a * B.wet(try(0, "MISC::GET_RAIN_LEVEL")) end
      if s.kind == 2 then a = a * B.BIKE_SHARE end
      if a ~= 0 and try(false, "VEHICLE::IS_VEHICLE_ON_ALL_WHEELS", v) then
        s.helped, s.peak = s.helped + 1, math.max(s.peak, math.abs(a))
        try(nil, "ENTITY::APPLY_FORCE_TO_ENTITY", v, 0, {x = a, y = 0.0, z = 0.0}, {x = 0.0, y = 0.0, z = 0.0}, 0, true, false, true, true, true)
      end
    end
  end
  if now >= s.summary_at then  -- once a minute of driving: what the steadying did, for the log
    s.summary_at = now + 60000
    if s.helped > 0 then vh.log(string.format("steadied %d frames in the last minute, strongest push %.1f m/s2", s.helped, s.peak)) end
    s.helped, s.peak = 0, 0
  end
  if slow then
    local sturdy = B.switch(s.sturdy, on and cfg.sturdy ~= false, fresh)
    if sturdy ~= nil then
      try(nil, "VEHICLE::SET_VEHICLE_HAS_STRONG_AXLES", v, sturdy)
      try(nil, "VEHICLE::SET_VEHICLE_WHEELS_CAN_BREAK", v, not sturdy)
      try(nil, "VEHICLE::SET_VEHICLE_ENGINE_CAN_DEGRADE", v, not sturdy)
    end
    local tyres = B.switch(s.tyres, on and cfg.tyres == true, fresh)
    if tyres ~= nil then try(nil, "VEHICLE::SET_VEHICLE_TYRES_CAN_BURST", v, not tyres) end
  end
end

vh.on_frame(function()
  local now = vh.ticks()
  local dt = last and (now - last) / 1000 or 0
  last = now
  if not said then said = true vh.log("running 1.7.4 (Lua)") end
  if paused ~= was_paused then
    was_paused = paused
    if paused ~= nil then vh.notify(paused and "Steadying off: the game's own handling" or "Steadying on") end
  end
  drive(now, dt)
end)

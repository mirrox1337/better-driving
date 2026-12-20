-- Run from the vodka folder: lua tests/test.lua
-- The script against a stub game: the rules on their own, then whole frames with every native call recorded.
BETTER_DRIVING_TEST = {}
local checks = 0
local function ok(cond, what) checks = checks + 1 if not cond then error("FAILED: " .. what, 2) end end
local function near(a, b, tol) return math.abs(a - b) <= (tol or 1e-4) end

-- ---- the stub game ----------------------------------------------------------------------------------------------
local cfg, actions, calls, notes, logs, frame = nil, {}, {}, {}, {}, nil
local now = 0
local G = {car = nil, driver = "me", kind = "car", pos = {x = 0, y = 0, z = 0}, ahead = {x = 0, y = 1, z = 0}, speed = 0,
  limit = 0, throttle = 0, handbrake = 0, wheels = true, hit = false, rain = 0, waypoint = false, lt = 0, rt = 0,
  by_id = true, model_key = true}
local function bits(f) return (string.unpack("<I4", string.pack("<f", f))) end
local KIND = {[0x53852E42645E00E9] = "car", [0xEAFCEB0E8164EABF] = "quad", [0xDEDA33888CCE42E0] = "bike", [0xD7CA5AE9D45F5198] = "bicycle"}
local function native(name, ...)
  local a = {...}
  calls[#calls + 1] = {name = name, args = a}
  if type(name) == "number" then
    if not G.by_id then error("no natives by id here") end
    if KIND[name] then
      if G.kind == "bicycle" then return (KIND[name] == "bike" or KIND[name] == "bicycle") and 1 or 0 end
      return KIND[name] == G.kind and 1 or 0
    end
    if name == 0x0E2EAF351DD42328 then return bits(G.limit) end
    if name == 0x2FB102F52A8CC950 then a[3].v = a[2] == 0xEA0151DC and G.throttle or G.handbrake return 1 end
    error("unknown id")
  end
  if name == "PLAYER::PLAYER_PED_ID" then return "me" end
  if name == "PED::GET_VEHICLE_PED_IS_USING" then return G.car end
  if name == "VEHICLE::GET_PED_IN_VEHICLE_SEAT" then return G.driver end
  if name == "PED::IS_PED_ON_ANY_BIKE" then return G.kind == "bike" end
  if name == "ENTITY::GET_ENTITY_SPEED" then return G.speed end
  if name == "ENTITY::GET_ENTITY_COORDS" then return {x = G.pos.x, y = G.pos.y, z = G.pos.z} end
  if name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return G.ahead end
  if name == "ENTITY::HAS_ENTITY_COLLIDED_WITH_ANYTHING" then return G.hit end
  if name == "VEHICLE::IS_VEHICLE_ON_ALL_WHEELS" then return G.wheels end
  if name == "MISC::GET_RAIN_LEVEL" then return G.rain end
  if name == "HUD::IS_WAYPOINT_ACTIVE" then return G.waypoint end
  if name == "MAP::_GET_WAYPOINT_COORDS" then return {x = 100, y = 200, z = 7} end
  return nil  -- the setters
end
vh = {
  settings = function(list) cfg = {} for _, o in ipairs(list) do cfg[o.key] = o.default end return cfg end,
  native = native,
  model_key = function(v) if not G.model_key then error("no model_key") end return 0x1122334455667788 end,
  buffer = function() local b = {v = 0} function b:set_f32(_, v) self.v = v end function b:f32() return self.v end return b end,
  pad = function() return {lt = G.lt, rt = G.rt} end,
  page = function() return {action = function(_, label, fn) actions[label] = fn end} end,
  on_frame = function(fn) frame = fn end,
  ticks = function() return now end,
  notify = function(t) notes[#notes + 1] = t end,
  log = function(t) logs[#logs + 1] = t end,
}
dofile("scripts/betterdriving/main.lua")
local B = BETTER_DRIVING_TEST.logic

-- ---- the rules: the same numbers as the PengVIn twin's unit tests ------------------------------------------------
ok(B.assist(2, 1, 0, 5) == 0 and B.assist(2, 2, 1, 0) == 0 and B.assist(2, 2, 1, -5) == 0, "no slide, a standstill or reverse: nothing")
ok(B.assist(1, 1, 2, 5) == 0, "both off: nothing")
ok(B.assist(2, 1, 1, 5) < 0 and B.assist(2, 1, -1, 5) > 0, "the push is against the sideways speed")
ok(near(B.assist(2, 1, 1, 5), -1.5) and near(B.assist(3, 1, 1, 5), -3), "launch: 1.5 and 3 a second of the sideways speed")
ok(near(B.assist(2, 1, 1.8, 5), -2.7), "launch: whole at a slide of 20 degrees")
ok(near(B.assist(3, 1, 5, 6), -6 * 5 / 25, 0.3), "launch: fading with the angle")  -- about 40 degrees
ok(B.assist(2, 1, 5, 5.1) == 0 or math.abs(B.assist(2, 1, 5, 5.1)) < 0.2, "launch: next to nothing by 45 degrees")
ok(B.assist(2, 1, 1, 20) == 0, "launch help is gone by 14 m/s")
ok(near(B.assist(1, 2, 1, 20), -0.6) and near(B.assist(1, 3, 1, 20), -1.2), "cornering: 0.6 and 1.2 a second, small slides")
ok(B.assist(1, 3, 10, 20) == 0, "cornering: a slide of 27 degrees is yours")
ok(B.assist(1, 2, 1, 5) == 0, "no cornering help below 8 m/s")
for side = -12, 12 do for forward = 1, 40, 3 do
  local a = B.assist(3, 3, side, forward)
  ok(math.abs(a) <= 6 + 1e-9 and a * side <= 0, "never past the ceiling, never with the slide")
end end
ok(B.assist(2, 2, 0 / 0, 5) == 0 and B.assist(2, 2, 1, 1 / 0) == 0, "not a number: nothing")
local side, forward = B.across_along({x = 3, y = 10, z = 0}, {x = 0, y = 1, z = 0})
ok(near(side, 3) and near(forward, 10), "heading north, drifting east: to the right")
side, forward = B.across_along({x = 10, y = 0, z = 0}, {x = 1, y = 0, z = 0})
ok(near(side, 0) and near(forward, 10), "heading east, going east: no slide")
side = B.across_along({x = 0, y = 5, z = 0}, {x = 1, y = 0, z = 0})
ok(near(side, -5), "heading east, drifting north: to the left")
ok(B.believable({x = 3, y = 4, z = 0}, 5) and B.believable({x = 3, y = 4, z = 0}, 5.9) and not B.believable({x = 3, y = 4, z = 0}, 9), "a worked-out speed must match the game's within a fifth")
ok(not B.believable({x = 0 / 0, y = 0, z = 0}, 5), "not a number is not believed")
ok(B.wet(0) == 1 and B.wet(1) == 1.5 and B.wet(7) == 1.5 and B.wet(0 / 0) == 1, "rain: up to half as much again")
ok(B.hold(1, 20, 30, 0.5) == 1 and B.hold(2, 20, 30, 0.95) == 1, "limit off, or floored: free")
ok(B.hold(2, 20, 10, 0.5) == 1 and near(B.hold(2, 20, 18.5, 0.5), 0.5) and B.hold(2, 20, 25, 0.5) == 0.05, "easing off over the last 3 m/s, never to nothing")
ok(near(B.hold(3, 20, 20.5, 0.5), 0.5) and near(B.hold(4, 20, 22.5, 0.5), 0.5), "the margins: +10 and +20 %")
ok(B.hold(2, 2, 30, 0.5) == 1 and B.hold(2, 90, 30, 0.5) == 1 and B.hold(2, 0 / 0, 30, 0.5) == 1 and B.hold(2, -1, 30, 0.5) == 1, "a limit that cannot be a road's is not followed")
local m, say = B.autodrive(0, 1, true, false, false)
ok(m == 1 and say:find("cruising"), "asked to cruise")
m, say = B.autodrive(0, 2, true, false, false)
ok(m == 0 and say == "No waypoint set", "no waypoint")
m, say = B.autodrive(0, 2, false, false, true)
ok(m == 0 and say == "Get in a vehicle first", "on foot")
ok(B.autodrive(1, 1, true, false, false) == 0 and B.autodrive(2, nil, true, true, true) == 0, "asked again, or braking: off")
m, say = B.autodrive(2, nil, true, false, false)
ok(m == 0 and say == "Autodrive: arrived", "the waypoint is gone: arrived")
ok(B.autodrive(2, nil, true, false, true) == 2 and B.autodrive(1, nil, false, false, false) == 0 and B.autodrive(0, nil, true, true, true) == 0, "it goes on, ends on foot, and off stays off")
local sent = {}
ok(B.switch(sent, false, true) == nil and B.switch(sent, true, false) == true and B.switch(sent, true, false) == nil, "a switch is sent once")
ok(B.switch(sent, true, true) == true and B.switch(sent, false, false) == false and B.switch(sent, false, false) == nil, "again for a new vehicle, and off once")
ok(near(B.float(bits(17.9)), 17.9) and B.float(2.5) == 2.5 and B.float(nil) == nil, "a float from a raw cell or as it comes")
ok(B.yes(1) and not B.yes(0) and not B.yes(0x100) and B.yes(true) and B.yes(nil) == nil, "yes from the low byte, or a boolean")

-- ---- whole frames -----------------------------------------------------------------------------------------------
local function run(frames, vx, vy)  -- 16 ms a frame, the car moving at (vx, vy) m/s
  for _ = 1, frames do
    now = now + 16
    G.pos.x, G.pos.y = G.pos.x + (vx or 0) * 0.016, G.pos.y + (vy or 0) * 0.016
    calls = {}
    frame()
  end
end
local function called(name) local n, last = 0, nil for _, c in ipairs(calls) do if c.name == name then n, last = n + 1, c end end return n, last end
local function clean() for _, c in ipairs(calls) do ok(c.name ~= "ENTITY::APPLY_FORCE_TO_ENTITY", "no push") end end

-- on foot: nothing is done to any vehicle
run(40)
ok(called("ENTITY::APPLY_FORCE_TO_ENTITY") == 0 and called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE") == 0, "on foot: nothing")
ok(logs[1] == "running 1.7.4 (Lua)", "it says it runs")
-- into a car: recognised with the whole model key, the switches sent
G.car = "car"
calls = {}
now = now + 16 frame()
local n, c = called(0x53852E42645E00E9)
ok(n == 1 and c.args[1] == 0x1122334455667788, "the model is asked with the whole 64-bit key")
ok(logs[#logs] == "vehicle: a car", "a car")
n, c = called("VEHICLE::SET_VEHICLE_HAS_STRONG_AXLES")
ok(n == 1 and c.args[2] == true and select(2, called("VEHICLE::SET_VEHICLE_WHEELS_CAN_BREAK")).args[2] == false, "sturdy: sent for the new vehicle")
ok(called("VEHICLE::SET_VEHICLE_TYRES_CAN_BURST") == 0, "tyres: off by default, nothing sent")
n, c = called("PED::SET_PED_CAN_BE_KNOCKED_OFF_VEHICLE")
ok(c == nil or c.args[2] == 1, "the seatbelt is on")
-- driving straight: no push, no power sent
G.speed = 20
run(30, 0, 20)
clean()
ok(called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE") == 0, "the game's own power is never sent")
-- a small slide in a fast corner: a push to the left against drifting right
run(5, 1, 20)
G.speed = math.sqrt(401)
run(1, 1, 20)
n, c = called("ENTITY::APPLY_FORCE_TO_ENTITY")
ok(n == 1 and near(c.args[3].x, -0.6, 0.01) and c.args[3].y == 0 and c.args[2] == 0 and #c.args == 10, "a small slide: 0.6 m/s2 against it, across the vehicle")
ok(c.args[6] == true and c.args[7] == false and c.args[8] == true, "the force's switches as the PengVIn twin sends them")
G.rain = 1
run(1, 1, 20)
ok(near(select(2, called("ENTITY::APPLY_FORCE_TO_ENTITY")).args[3].x, -0.9, 0.01), "half as much again in a downpour")
G.rain = 0
-- what stops the push
G.wheels = false run(2, 1, 20) clean() G.wheels = true
G.handbrake = 1 run(2, 1, 20) clean() G.handbrake = 0
G.hit = true run(1, 1, 20) G.hit = false run(20, 1, 20) clean()  -- half a second of rest after an impact
run(20, 1, 20)
ok(called("ENTITY::APPLY_FORCE_TO_ENTITY") == 1, "and then it is back")
G.speed = 40 run(2, 1, 20) clean() G.speed = math.sqrt(401)  -- the worked-out speed does not match the game's
actions["Steadying on or off"]()
run(2, 1, 20) clean()
ok(notes[#notes] == "Steadying off: the game's own handling", "switched off from the menu, and said")
actions["Steadying on or off"]()
run(2, 1, 20)
ok(called("ENTITY::APPLY_FORCE_TO_ENTITY") == 1 and notes[#notes] == "Steadying on", "and on again")
cfg.on = false run(2, 1, 20) clean() cfg.on = true
-- a teleport: one frame of impossible speed is not believed
run(2, 1, 20)
G.pos.x = G.pos.x + 500
run(1, 1, 20) clean()
-- the speed limit: eased off on part throttle, free when floored, back to the game's own after
run(3, 0, 20)
G.speed, G.limit, G.throttle = 19.5, 20, 0.5
run(1, 0, 19.5)
n, c = called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE")
ok(n == 1 and near(c.args[2], 0.5 / 3, 0.001), "near the limit on part throttle: the engine is eased off")
G.speed = 25 run(1, 0, 25)
ok(near(select(2, called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE")).args[2], 0.05), "over the limit: a twentieth, never nothing")
G.throttle = 1 run(1, 0, 25)
n, c = called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE")
ok(n == 1 and c.args[2] == 1, "floored: its own power back, sent once")
run(1, 0, 25)
ok(called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE") == 0, "and then nothing more is sent")
G.throttle, G.rt = 0, 1 G.speed = 25 run(1, 0, 25)
ok(called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE") == 0, "the pad's trigger stands in for the throttle")
G.rt, G.limit = 0, -1 run(1, 0, 25)
ok(called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE") == 0, "no limit on this road: nothing")
-- engine power
cfg.power = "x1.5" G.limit = 0 run(1, 0, 25)
ok(select(2, called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE")).args[2] == 1.5, "engine power x1.5, every frame")
-- leaving the car gives it its own engine back
G.car = nil
run(1)
n, c = called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE")
ok(n == 1 and c.args[1] == "car" and c.args[2] == 1, "the vehicle left behind gets its own engine back")
cfg.power = "Game's own"
-- autodrive
actions["Autodrive: cruise"]() run(1)
ok(notes[#notes] == "Get in a vehicle first", "autodrive on foot")
G.car = "car" run(2)
actions["Autodrive: to the waypoint"]() run(1)
ok(notes[#notes] == "No waypoint set" and called("TASK::TASK_VEHICLE_DRIVE_TO_COORD") == 0, "no waypoint")
G.waypoint = true
actions["Autodrive: to the waypoint"]() run(1)
n, c = called("TASK::TASK_VEHICLE_DRIVE_TO_COORD")
ok(n == 1 and #c.args == 9 and c.args[1] == "me" and c.args[2] == "car" and c.args[3].x == 100 and c.args[4] == 20, "to the waypoint, at the pace chosen")
ok(c.args[5] == 0 and c.args[6] == 0 and c.args[7] == 0 and c.args[8] == 10 and c.args[9] == -1, "exactly ViceMenu's call")
ok(math.type(c.args[5]) == "integer" and math.type(c.args[4]) == "float", "whole numbers and floats where the signature wants them")
G.speed = math.sqrt(401) run(8, 1, 20) clean()  -- the game's driver is left alone
run(1, 1, 20)
ok(called("TASK::TASK_VEHICLE_DRIVE_TO_COORD") == 0, "the task is given once")
G.waypoint = false run(1, 1, 20)
ok(notes[#notes] == "Autodrive: arrived" and called("TASK::CLEAR_PED_TASKS") == 1, "arrived: the wheel is handed back")
cfg.pace = "Fast"
actions["Autodrive: cruise"]() run(1)
n, c = called("TASK::TASK_VEHICLE_DRIVE_WANDER")
ok(n == 1 and c.args[3] == 30 and c.args[4] == 786603 and c.args[5] == false and called("TASK::SET_DRIVE_TASK_CRUISE_SPEED") == 1, "cruising, as ViceMenu's own autodrive")
G.lt = 0.8 run(1)
ok(notes[#notes] == "Autodrive off: you have the wheel" and called("TASK::CLEAR_PED_TASKS") == 1, "braking takes over")
G.lt = 0
-- a passenger: someone else drives
G.car, G.driver = "taxi", "cabbie"
run(30, 1, 20) clean()
ok(called("VEHICLE::SET_VEHICLE_HAS_STRONG_AXLES") == 0, "a taxi is left alone")
G.driver = "me"
-- kinds: a motorcycle only with its switch, at half; a bicycle, a boat never
G.car, G.kind = "bike", "bike" run(30, 1, 20) clean()
ok(logs[#logs] == "vehicle: a motorbike", "a motorbike")
cfg.bikes = true run(2, 1, 20)
ok(near(select(2, called("ENTITY::APPLY_FORCE_TO_ENTITY")).args[3].x, -0.3, 0.01), "motorcycles: half the push")
G.car, G.kind = "bicycle", "bicycle" run(30, 1, 20) clean()
G.car, G.kind, G.limit, G.speed = "boat", "boat", 10, 20 run(30, 1, 20) clean()
ok(logs[#logs] == "vehicle: not a car or motorbike; left to the game" and called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE") == 0, "a boat: no push, no limit")
G.limit, G.speed = 0, math.sqrt(401)
-- a ViceHook without natives by id: bikes by the game's own word, the rest as cars, no limit, and it goes on
G.by_id, G.model_key = false, false
dofile("scripts/betterdriving/main.lua")
G.car, G.kind = "car2", "car" run(40, 1, 20)
ok(called("ENTITY::APPLY_FORCE_TO_ENTITY") == 1, "without natives by id a car is still steadied")
G.limit, G.throttle, G.speed = 20, 0.5, 19.5 run(3, 0, 19.5)
ok(called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE") == 0, "and the speed limit, which cannot be read, is left alone")
local gave_up = 0
for _, l in ipairs(logs) do if l:find("^goes on without") then gave_up = gave_up + 1 end end
ok(gave_up >= 1 and gave_up <= 3, "what is missing is said once each, not every frame")
print(checks .. " checks passed")

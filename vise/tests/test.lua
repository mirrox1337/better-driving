-- Run from the vise folder: lua tests/test.lua
-- The Luau script, which keeps to the part of Luau that is also Lua, against a stub VISE and game: the rules on
-- their own, then whole ticks with every native call recorded.
BETTER_DRIVING_TEST = {}
local checks = 0
local function ok(cond, what) checks = checks + 1 if not cond then error("FAILED: " .. what, 2) end end
local function near(a, b, tol) return math.abs(a - b) <= (tol or 1e-4) end

-- ---- the stub VISE and game --------------------------------------------------------------------------------------
local stored, items, calls, notes, logs, tick = {}, {}, {}, {}, {}, nil
local ME, KEY = 7, "0x1122334455667788"
local G = {car = nil, driver = ME, kind = "car", v = {0, 20, 0}, ahead = {0, 1, 0}, speed = 20, limit = 0, throttle = 0,
  handbrake = 0, wheels = true, hit = false, rain = 0, waypoint = false, lt = 0, rt = 0, keys = {}, fail = {}}
local function car_kind(name)
  local k = ({IS_THIS_MODEL_A_CAR = "car", IS_THIS_MODEL_A_QUADBIKE = "quad", IS_THIS_MODEL_A_BIKE = "bike", IS_THIS_MODEL_A_BICYCLE = "bicycle"})[name]
  if G.kind == "bicycle" then return k == "bike" or k == "bicycle" end
  return k == G.kind
end
local function native(name, sig, ...)
  local a = {...}
  calls[#calls + 1] = {name = name, sig = sig, args = a}
  if G.fail[name] then error("not in this build") end
  local short = name:match("::(.*)")
  if short:find("^IS_THIS_MODEL_A_") then ok(a[1] == KEY, "the model is asked with the whole 64-bit key") return car_kind(short) end
  if name == "PLAYER::PLAYER_PED_ID" then return ME end
  if name == "PED::GET_VEHICLE_PED_IS_USING" then return G.car or 0 end
  if name == "VEHICLE::GET_PED_IN_VEHICLE_SEAT" then return G.driver end
  if name == "ENTITY::GET_ENTITY_MODEL" then return KEY end
  if name == "ENTITY::GET_ENTITY_SPEED" then return G.speed end
  if name == "ENTITY::GET_ENTITY_SPEED_VECTOR" then return G.v[1], G.v[2], G.v[3] end
  if name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return G.ahead[1], G.ahead[2], G.ahead[3] end
  if name == "ENTITY::HAS_ENTITY_COLLIDED_WITH_ANYTHING" then return G.hit end
  if name == "VEHICLE::IS_VEHICLE_ON_ALL_WHEELS" then return G.wheels end
  if name == "VEHICLE::_GET_SEGMENT_SPEED_LIMIT_FOR_VEHICLE" then return G.limit end
  if name == "VEHICLE::_TRY_GET_VEHICLE_CONTROL_INPUT_VALUE" then
    a[3].f[0] = a[2] == 0xEA0151DC and G.throttle or G.handbrake
    return true
  end
  if name == "MISC::GET_RAIN_LEVEL" then return G.rain end
  if name == "MAP::IS_WAYPOINT_ACTIVE" then return G.waypoint end
  if name == "MAP::_GET_WAYPOINT_COORDS" then return 100, 200, 7 end
  return nil  -- the setters
end
buffer = {create = function() return {f = {}} end, writef32 = function(b, at, v) b.f[at] = v end, readf32 = function(b, at) return b.f[at] end}
package.preload.menu_bridge = function()
  local page = {}
  function page:add_toggle(id, label, _, value, fn) items[id] = {label = label, value = value, fn = fn} end
  function page:add_action(id, label, _, fn) items[id] = {label = label, fn = fn} end
  function page:set_label(id, label) items[id].label = label end
  local bridge = {}
  function bridge:add_menu() return page end
  function bridge:sync() end
  function bridge:poll() end
  function bridge:is_dirty() return false end
  return {new = function() return bridge end}
end
vise = {
  native = {call = native, available = function() return true end, handle_valid = function(h) return type(h) == "number" and h ~= 0 end},
  storage = {get = function(k) return stored[k] end, set = function(k, v) stored[k] = v end},
  input = {pad_axis = function(n) return n == "LT" and G.lt or n == "RT" and G.rt or 0 end, is_down = function(k) return G.keys[k] == true end},
  gameui = {notice = function(_, _, text) notes[#notes + 1] = text return #notes end},
  log = function(t) logs[#logs + 1] = t end,
  on_tick = function(fn) tick = fn end,
}
local function load()
  items = {}
  dofile("scripts/better_driving.luau")
end
load()
local B = BETTER_DRIVING_TEST.logic

-- ---- the rules: the same numbers as the PengVIn twin's unit tests ------------------------------------------------
ok(B.assist(2, 1, 0, 5) == 0 and B.assist(2, 2, 1, 0) == 0 and B.assist(2, 2, 1, -5) == 0, "no slide, a standstill or reverse: nothing")
ok(B.assist(1, 1, 2, 5) == 0, "both off: nothing")
ok(B.assist(2, 1, 1, 5) < 0 and B.assist(2, 1, -1, 5) > 0, "the push is against the sideways speed")
ok(near(B.assist(2, 1, 1, 5), -1.5) and near(B.assist(3, 1, 1, 5), -3), "launch: 1.5 and 3 a second of the sideways speed")
ok(near(B.assist(2, 1, 1.8, 5), -2.7), "launch: whole at a slide of 20 degrees")
ok(B.assist(2, 1, 1, 20) == 0, "launch help is gone by 14 m/s")
ok(near(B.assist(1, 2, 1, 20), -0.6) and near(B.assist(1, 3, 1, 20), -1.2), "cornering: 0.6 and 1.2 a second, small slides")
ok(B.assist(1, 3, 10, 20) == 0 and B.assist(1, 2, 1, 5) == 0, "cornering: not a big slide, not below 8 m/s")
for side = -12, 12 do for forward = 1, 40, 3 do
  local a = B.assist(3, 3, side, forward)
  ok(math.abs(a) <= 6 + 1e-9 and a * side <= 0, "never past the ceiling, never with the slide")
end end
ok(B.assist(2, 2, 0 / 0, 5) == 0 and B.assist(2, 2, 1, 1 / 0) == 0, "not a number: nothing")
local side, forward = B.across_along(3, 10, 0, 0, 1, 0)
ok(near(side, 3) and near(forward, 10), "heading north, drifting east: to the right")
side = B.across_along(0, 5, 0, 1, 0, 0)
ok(near(side, -5), "heading east, drifting north: to the left")
ok(B.believable(3, 4, 0, 5) and not B.believable(3, 4, 0, 9) and not B.believable(0 / 0, 0, 0, 5), "within a fifth of the game's speed")
ok(B.wet(0) == 1 and B.wet(1) == 1.5 and B.wet(7) == 1.5 and B.wet(nil) == 1, "rain: up to half as much again")
ok(B.hold(1, 20, 30, 0.5) == 1 and B.hold(2, 20, 30, 0.95) == 1, "limit off, or floored: free")
ok(near(B.hold(2, 20, 18.5, 0.5), 0.5) and B.hold(2, 20, 25, 0.5) == 0.05 and near(B.hold(4, 20, 22.5, 0.5), 0.5), "easing off, the margins")
ok(B.hold(2, 2, 30, 0.5) == 1 and B.hold(2, 90, 30, 0.5) == 1 and B.hold(2, nil, 30, 0.5) == 1, "a limit that cannot be a road's")
ok(B.autodrive(0, 2, true, false, false) == 0 and B.autodrive(1, 1, true, false, false) == 0 and B.autodrive(2, nil, true, true, true) == 0, "no waypoint, asked again, braking")
local sent = {}
ok(B.switch(sent, false, true) == nil and B.switch(sent, true, false) == true and B.switch(sent, true, false) == nil, "a switch is sent once")
ok(B.next({"a", "b"}, "a") == "b" and B.next({"a", "b"}, "b") == "a" and B.next({"a", "b"}, "x") == "a", "the next choice, round")

-- ---- whole ticks -------------------------------------------------------------------------------------------------
local function run(n) for _ = 1, n do calls = {} tick(0.016) end end
local function called(name) local n, last = 0, nil for _, c in ipairs(calls) do if c.name == name then n, last = n + 1, c end end return n, last end
local function clean() ok(called("ENTITY::APPLY_FORCE_TO_ENTITY") == 0, "no push") end
local function logged(t) for _, l in ipairs(logs) do if l == "better_driving: " .. t then return true end end end
local function slide(x) G.v = {x, 20, 0} G.speed = math.sqrt(x * x + 400) end

ok(logs[1] == "better_driving: running 1.7.4 (VISE)", "it says it runs")
run(20)
ok(called("ENTITY::APPLY_FORCE_TO_ENTITY") == 0 and called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE") == 0, "on foot: nothing")
G.car = 42 slide(0) run(1)
ok(logged("vehicle: a car"), "a car, by the whole model key")
local n, c = called("VEHICLE::SET_VEHICLE_HAS_STRONG_AXLES")
ok(n == 1 and c.args[2] == true and called("VEHICLE::SET_VEHICLE_TYRES_CAN_BURST") == 0, "sturdy sent, tyres off by default")
run(10) clean()
ok(called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE") == 0, "the game's own power is never sent")
slide(1) run(1)
n, c = called("ENTITY::APPLY_FORCE_TO_ENTITY")
ok(n == 1 and near(c.args[3], -0.6, 0.01) and c.args[4] == 0 and c.args[2] == 0 and #c.args == 14, "a small slide: 0.6 m/s2 against it, across the vehicle")
ok(c.sig == "h,i32,v3,v3,i32,b,b,b,b,b->" and c.args[10] == true and c.args[11] == false, "the force call's signature and switches")
G.rain = 1 run(1)
ok(near(select(2, called("ENTITY::APPLY_FORCE_TO_ENTITY")).args[3], -0.9, 0.01), "half as much again in a downpour")
G.rain = 0
G.wheels = false run(2) clean() G.wheels = true
G.handbrake = 1 run(2) clean() G.handbrake = 0
G.hit = true run(1) G.hit = false run(20) clean()
run(20)
ok(called("ENTITY::APPLY_FORCE_TO_ENTITY") == 1, "back after half a second of rest")
G.speed = 40 run(2) clean() slide(1)  -- the speed vector does not match the speed: not believed
items.compare.fn() run(2) clean()
ok(notes[#notes] == "Steadying off: the game's own handling", "switched off from the menu, and said")
items.compare.fn() run(1)
ok(called("ENTITY::APPLY_FORCE_TO_ENTITY") == 1, "and on again")
items.on.fn(false) run(2) clean()
ok(stored["better_driving.on"] == false, "a toggle is remembered")
items.on.fn(true)
-- the speed limit, with the throttle from the game or a pad's right trigger (RT, R2)
slide(0) G.speed, G.v, G.limit, G.throttle = 19.5, {0, 19.5, 0}, 20, 0.5 run(1)
n, c = called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE")
ok(n == 1 and near(c.args[2], 0.5 / 3, 0.001), "near the limit on part throttle: eased off")
G.throttle = 0 G.rt = 1 run(1)
n, c = called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE")
ok(n == 1 and c.args[2] == 1, "the pad's right trigger floored: free, its own power sent back once")
run(1)
ok(called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE") == 0, "then nothing more")
G.rt, G.limit = 0, 0
-- choices in the menu
items.power.fn()
ok(items.power.label == "Engine power: x1.25" and stored["better_driving.power"] == "x1.25", "a choice steps on, is shown and remembered")
run(1)
ok(select(2, called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE")).args[2] == 1.25, "engine power x1.25")
G.car = 0 run(1)
n, c = called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE")
ok(n == 1 and c.args[1] == 42 and c.args[2] == 1, "the vehicle left behind gets its own engine back")
items.power.fn() items.power.fn() items.power.fn()
ok(items.power.label == "Engine power: Game's own", "round to the first")
-- autodrive: brake with S, or the left trigger of any pad (LT on Xbox, L2 on PlayStation)
items.autodrive_cruise.fn() run(1)
ok(notes[#notes] == "Get in a vehicle first", "autodrive on foot")
G.car = 42 run(1)
items.autodrive_waypoint.fn() run(1)
ok(notes[#notes] == "No waypoint set", "no waypoint")
G.waypoint = true items.autodrive_waypoint.fn() run(1)
n, c = called("TASK::TASK_VEHICLE_DRIVE_TO_COORD")
ok(n == 1 and c.args[1] == ME and c.args[2] == 42 and c.args[3] == 100 and c.args[6] == 20 and c.args[7] == 0 and c.args[10] == 10 and c.args[11] == -1, "ViceMenu's waypoint call, at the pace")
slide(1) run(5) clean()  -- the game's driver is left alone
ok(called("TASK::TASK_VEHICLE_DRIVE_TO_COORD") == 0, "the task is given once")
G.waypoint = false run(1)
ok(notes[#notes] == "Autodrive: arrived" and called("TASK::CLEAR_PED_TASKS") == 1, "arrived")
items.autodrive_cruise.fn() run(1)
n, c = called("TASK::TASK_VEHICLE_DRIVE_WANDER")
ok(n == 1 and c.args[3] == 20 and c.args[4] == 786603 and c.args[5] == false, "cruising")
G.lt = 0.8 run(1)
ok(notes[#notes] == "Autodrive off: you have the wheel", "the pad's left trigger takes over")
G.lt = 0 items.autodrive_cruise.fn() run(1)
G.keys.S = true run(1) G.keys.S = false
ok(notes[#notes] == "Autodrive off: you have the wheel", "and so does S")
-- someone else drives; motorcycles; a boat
G.car, G.driver = 43, 99 run(10) clean() G.driver = ME
G.car, G.kind = 44, "bike" run(10) clean()
items.bikes.fn(true) run(1)
ok(near(select(2, called("ENTITY::APPLY_FORCE_TO_ENTITY")).args[3], -0.3, 0.01), "motorcycles: half the push")
G.car, G.kind = 45, "bicycle" run(10) clean()
G.car, G.kind, G.limit = 46, "boat", 10 run(10) clean()
ok(called("VEHICLE::SET_VEHICLE_CHEAT_POWER_INCREASE") == 0, "a boat: no push, no limit")
-- remembered settings come back; a bad stored value is not used; a missing native is given up once
stored["better_driving.limit"] = "nonsense"
G.fail["VEHICLE::_GET_SEGMENT_SPEED_LIMIT_FOR_VEHICLE"] = true
load()
ok(items.power.label == "Engine power: Game's own" and items.limit.label == "Follow the speed limit: At the limit" and items.bikes.value == true, "settings back, the bad one at its default")
G.car, G.kind, G.limit, G.speed = 47, "car", 20, 19.5 run(30)
local gave = 0
for _, l in ipairs(logs) do if l:find("goes on without VEHICLE::_GET_SEGMENT") then gave = gave + 1 end end
ok(gave == 1, "a missing native is said once")
print(checks .. " checks passed")

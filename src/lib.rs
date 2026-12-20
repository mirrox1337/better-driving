//! Better Driving for PengVIn: the car the player drives is steadied when it snaps sideways (pulling away hard, or a
//! small slide in a fast corner) by a push against its sideways speed; it keeps the title's own weight, power,
//! gearing and top speed, and a slide the player provokes is left alone. Also: optional engine power, parts that
//! hold together, and a seatbelt. The steadying follows what the Vikings Handling mod describes doing (a push
//! against the slide that fades with speed, out of jumps, reverse and big slides, a pause after an impact), with
//! this mod's own, milder numbers; none of its code.
//! How to read the driver's throttle and handbrake, that the speed vector takes the entity and gives the speed in
//! the world, and that engine power under 1 cuts the engine are facts learnt from Driving Overhaul's source
//! (github.com/atef1995/gta6-driving-overhaul, GPL-3.0); none of its code is here.
//! Everything runs inside the host's fault guard: a fault turns the mod off for the run instead of the game.
//! shortcut: switches set on a vehicle stay on it after the player leaves it (it is not tracked); track the last
//! vehicle if that turns out to matter.

pub mod drivetrain;
pub mod logic;

use std::sync::Mutex;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU32, Ordering};

use logic::{Shared, LEVEL_NAMES, LIMIT_NAMES, PACE, PACE_NAMES, POWER, POWER_NAMES};
use pengvin_mod::actions::ActionId;
use pengvin_mod::{Host, LogLevel, NativeMod, declare_mod};

const GEARBOX_NAMES: [&str; 2] = ["Game's own", "Sport"];

/// The title's memory, for the gearbox.
struct TitleMem(pengvin_mod::hooks::Memory);
impl drivetrain::Mem for TitleMem {
    fn read(&self, at: usize, out: &mut [u8]) -> bool { self.0.read(at, out) }
    // SAFETY: only ever four bytes into a row that was just read and checked to be a gearbox.
    fn write(&self, at: usize, data: &[u8]) -> bool { unsafe { self.0.write(at, data) } }
}

// Native ids for title 1.0.2.1 (PengVIn's native catalogue; argument layouts from ViceHook's table).
const PLAYER_PED_ID: u64 = 0x6471_F11F_F69D_8A77;
const GET_VEHICLE_PED_IS_USING: u64 = 0xE5D1_5782_9F6B_52FE; // (ped, bool) -> vehicle
const GET_ENTITY_COORDS: u64 = 0x6C66_0BB2_5792_A0F9; // (entity, 1) -> where it stands
const GET_PED_IN_VEHICLE_SEAT: u64 = 0x8F49_AC99_44BF_22DD; // (vehicle, seat; -1 the driver's) -> ped, as Villain Wear asks
const GET_ENTITY_MODEL: u64 = 0x6DEF_2C9A_2589_560C; // (entity) -> hash
const IS_THIS_MODEL_A_CAR: u64 = 0x5385_2E42_645E_00E9; // (hash) -> bool
const IS_THIS_MODEL_A_QUADBIKE: u64 = 0xEAFC_EB0E_8164_EABF;
const IS_THIS_MODEL_A_BIKE: u64 = 0xDEDA_3388_8CCE_42E0; // pedal bicycles too, hence the next
const IS_THIS_MODEL_A_BICYCLE: u64 = 0xD7CA_5AE9_D45F_5198;
const GET_RAIN_LEVEL: u64 = 0x3ECF_DDB4_6CE4_A0B3; // () -> float, 0 to 1
const GET_ENTITY_SPEED: u64 = 0x5ACC_207E_0494_5AEF; // (entity) -> float m/s
// (entity, relative) -> the speed across, along and up the entity; unused by anything seen working, so it is checked
// against GET_ENTITY_SPEED before it is believed. Asked for the speed in the world (0), as Driving Overhaul does.
const GET_ENTITY_SPEED_VECTOR: u64 = 0x95BE_623A_0D24_F67E;
const GET_ENTITY_FORWARD_VECTOR: u64 = 0xA44F_6468_DBED_263F;
// (vehicle, which control, out float) -> bool: what the driver asks of the vehicle, pad or keyboard
const TRY_GET_VEHICLE_CONTROL_INPUT_VALUE: u64 = 0x2FB1_02F5_2A8C_C950;
const THROTTLE: u64 = 0xEA01_51DC;
const HANDBRAKE: u64 = 0x281E_61A5;
const HAS_ENTITY_COLLIDED_WITH_ANYTHING: u64 = 0x38B0_6F00_20E7_8AE1;
const IS_VEHICLE_ON_ALL_WHEELS: u64 = 0xD69A_B11F_F2A2_EE6A;
// (entity, type 0: a force, the force, where on the entity, no bone, in the entity's frame, ..., scaled by mass, ...):
// the cells the AirRide Lua mod passes
const APPLY_FORCE_TO_ENTITY: u64 = 0xCCC0_F63B_0EA1_70A2;
const SET_VEHICLE_CHEAT_POWER_INCREASE: u64 = 0xAD41_E5E7_3182_066B; // (vehicle, float): sent every frame by ViceMenu
const SET_VEHICLE_HAS_STRONG_AXLES: u64 = 0x5BA5_5E03_DADD_AC37; // (vehicle, bool)
const SET_VEHICLE_WHEELS_CAN_BREAK: u64 = 0xFD8A_0488_7C6E_C83B;
const SET_VEHICLE_ENGINE_CAN_DEGRADE: u64 = 0x58E3_D977_B71B_3EC8;
const SET_VEHICLE_TYRES_CAN_BURST: u64 = 0xCAEF_901A_142F_5B16;
const SET_PED_CAN_BE_KNOCKED_OFF_VEHICLE: u64 = 0xE4B8_83B7_859A_CA96; // (ped, 1: never, 0: as the game has it)
// Autodrive: the calls, cells and values ViceMenu's own "Auto drive" and "Drive me to the waypoint" use.
const TASK_VEHICLE_DRIVE_WANDER: u64 = 0x62CC_82FF_B7FE_BD6A; // (ped, vehicle, speed, style, 0)
const TASK_VEHICLE_DRIVE_TO_COORD: u64 = 0x9A62_8858_1D5D_55D0; // (ped, vehicle, where, speed, 0, 0, style, stop within, -1)
const SET_DRIVE_TASK_CRUISE_SPEED: u64 = 0x82CE_26F7_A364_7B42; // (ped, speed)
const CLEAR_PED_TASKS: u64 = 0xE950_0D32_1E10_C3ED; // (ped, 1, 0)
const IS_WAYPOINT_ACTIVE: u64 = 0x3954_A11B_DFD4_E440;
const GET_WAYPOINT_COORDS: u64 = 0x3C08_78C4_D64C_F2F8;
const STYLE: u64 = 786_603; // obeys the lights, goes round other cars
// The road's speed limit for a vehicle: the name is PengVIn's, (vehicle, bool) -> float is ViceHook's; nothing seen
// working uses it, so what it gives is logged, and followed only if it can be a road's limit in m/s.
const GET_SEGMENT_SPEED_LIMIT_FOR_VEHICLE: u64 = 0x0E2E_AF35_1DD4_2328;
const ALL: [u64; 29] = [
    GET_ENTITY_COORDS, GET_PED_IN_VEHICLE_SEAT,
    GET_SEGMENT_SPEED_LIMIT_FOR_VEHICLE, GET_ENTITY_FORWARD_VECTOR, TRY_GET_VEHICLE_CONTROL_INPUT_VALUE,
    TASK_VEHICLE_DRIVE_WANDER, TASK_VEHICLE_DRIVE_TO_COORD, SET_DRIVE_TASK_CRUISE_SPEED, CLEAR_PED_TASKS, IS_WAYPOINT_ACTIVE, GET_WAYPOINT_COORDS,
    GET_ENTITY_SPEED_VECTOR, HAS_ENTITY_COLLIDED_WITH_ANYTHING, IS_THIS_MODEL_A_BIKE, IS_THIS_MODEL_A_BICYCLE, GET_RAIN_LEVEL,
    PLAYER_PED_ID, GET_VEHICLE_PED_IS_USING, GET_ENTITY_MODEL, IS_THIS_MODEL_A_CAR, IS_THIS_MODEL_A_QUADBIKE, GET_ENTITY_SPEED,
    IS_VEHICLE_ON_ALL_WHEELS, APPLY_FORCE_TO_ENTITY, SET_VEHICLE_CHEAT_POWER_INCREASE, SET_VEHICLE_HAS_STRONG_AXLES,
    SET_VEHICLE_WHEELS_CAN_BREAK, SET_VEHICLE_ENGINE_CAN_DEGRADE, SET_VEHICLE_TYRES_CAN_BURST,
];
const AFTER_IMPACT: f64 = 0.5; // seconds without steadying after the vehicle hit something
const SLOW_EVERY: f64 = 0.5; // the title's scripts set switches back now and then (ViceMenu resends at this pace too)

/// Where a native writes a result: the title wants it 16-aligned.
#[repr(align(16))]
struct Out([u64; 2]);

#[derive(Default)]
struct State {
    car: Option<(u64, u64)>,
    kind: u8,      // the current vehicle: 1 a car or a quad, 2 a motorcycle, 0 anything else (never steadied)
    id: Option<u32>,            // the current vehicle in the title's pool, for its gearbox
    find_at: f64,               // when to look for it again
    parts: Option<(usize, usize)>, // its gearbox and engine rows, looked up afresh twice a second
    held: Option<(i32, i32)>,   // the gear held and the highest gear it replaced
    held_said: f64,
    shared: Shared,             // what other mods are told, gathered each frame
    pushed_at: f64,             // when the steadying last pushed
    written: Shared,            // what the file says, and when it was written, and how often
    written_at: f64,
    beat: u64,
    box_said: bool,             // this vehicle's gearbox was written to the log
    limit_said: f32,     // the last limit written to the log
    auto: u8,      // autodrive: 0 off, 1 cruising, 2 to the waypoint
    paused: bool,  // what was last said about the action
    helped: u32,   // frames steadied since the last summary, and the strongest push in them
    peak: f32,
    summary_at: f64,
    rest_until: f64, // no steadying before this, after an impact
    frame: u8,     // 0 unknown, 1 the title's speed vector was believed once, 2 it was not (said once)
    powered: bool, // the engine power of the current vehicle was changed
    sturdy: bool,
    tyres: bool,
    belt: bool,
    clock: f64,
    slow_at: f64,
    broken: bool,
    said: bool,
}

struct Driving {
    host: Host,
    state: Mutex<State>,
    ids: [AtomicU32; 13],
    ask: AtomicU8, // the autodrive mode an action asked for; 0 none
    pause: AtomicBool, // steadying switched off by the action, to compare
}

impl Driving {
    fn id(&self, i: usize) -> u32 { self.ids[i].load(Ordering::Relaxed) }

    /// One frame. On the script thread, inside the host's fault guard.
    fn drive(&self, s: &mut State) {
        let (n, cfg) = (self.host.natives(), self.host.config());
        // SAFETY (all calls below): on the title's script thread, with the cells each native takes.
        let call = |hash: u64, args: &[u64]| if n.exists(hash) { unsafe { n.call::<2>(hash, args) } } else { None };
        let yes = |hash: u64, args: &[u64]| call(hash, args).is_some_and(|r| r[0] & 0xFF != 0);
        let set = |hash: u64, e: (u64, u64), v: u64| { call(hash, &[e.0, e.1, v]); };
        let on = cfg.get_bool(self.id(0));
        let Some(me) = call(PLAYER_PED_ID, &[]).map(|r| (r[0], r[1])).filter(|h| (h.0 | h.1) != 0) else { return };
        let car = call(GET_VEHICLE_PED_IS_USING, &[me.0, me.1, 0]).map(|r| (r[0], r[1])).filter(|h| (h.0 | h.1) != 0);
        // only a vehicle the player drives: as a passenger (a taxi) it is someone else's to drive. An empty driver's
        // seat (getting in) or no answer counts as driving.
        let car = car.filter(|c| call(GET_PED_IN_VEHICLE_SEAT, &[c.0, c.1, u64::from(u32::MAX)]).is_none_or(|r| (r[0], r[1]) == me || (r[0] | r[1]) == 0));
        s.shared = Shared { driving: car.is_some(), auto: s.auto, power: 1.0, ..Shared::default() };
        let fresh = car != s.car;
        if fresh {
            if let Some((gearbox, engine)) = s.parts.take() {
                drivetrain::step(&TitleMem(self.host.memory()), gearbox, engine, false, 0.0, &mut s.held); // the gearbox left behind gets its own back
            }
            (s.id, s.held, s.find_at, s.box_said) = (None, None, 0.0, false);
            if let (Some(old), true) = (s.car, s.powered) {
                set(SET_VEHICLE_CHEAT_POWER_INCREASE, old, u64::from(1f32.to_bits())); // the vehicle left behind gets its own engine back
            }
            s.car = car;
            s.powered = false;
            s.kind = car.map_or(0, |c| {
                // the whole 64-bit key: this title's model keys are wider than the 32-bit hash of earlier games, and half of
                // one matches no model, which left every vehicle unrecognised (and every feature off) up to 1.7.0
                let model = call(GET_ENTITY_MODEL, &[c.0, c.1]).map_or(0, |r| r[0]);
                if yes(IS_THIS_MODEL_A_CAR, &[model]) || yes(IS_THIS_MODEL_A_QUADBIKE, &[model]) {
                    1
                } else if yes(IS_THIS_MODEL_A_BIKE, &[model]) && !yes(IS_THIS_MODEL_A_BICYCLE, &[model]) {
                    2
                } else {
                    0
                }
            });
            if car.is_some() {
                self.host.log(LogLevel::Info, ["vehicle: not a car or motorbike; left to the game", "vehicle: a car", "vehicle: a motorbike"][s.kind as usize]);
            }
        }
        let slow = fresh || s.clock >= s.slow_at;
        if slow {
            s.slow_at = s.clock + SLOW_EVERY;
            // the seatbelt belongs to the player, in a vehicle or not
            if let Some(v) = logic::switch(&mut s.belt, on && cfg.get_bool(self.id(5)), true) {
                set(SET_PED_CAN_BE_KNOCKED_OFF_VEHICLE, me, u64::from(v));
            }
        }
        // autodrive: the title's own driver takes the wheel; braking gives it back
        let ask = Some(self.ask.swap(0, Ordering::Relaxed)).filter(|a| *a != 0);
        if ask.is_some() || s.auto != 0 {
            let brake = self.host.input().pad_state(0).is_some_and(|p| p.left_trigger > 0.3);
            let waypoint = yes(IS_WAYPOINT_ACTIVE, &[]);
            let (next, say) = logic::autodrive(s.auto, ask, car.is_some(), brake, waypoint);
            let pace = u64::from(PACE[(cfg.get_choice(self.id(9)) as usize).min(PACE.len() - 1)].to_bits());
            if let (Some(c), true) = (car, next != 0 && (next != s.auto || fresh)) {
                if next == 2 {
                    // exactly ViceMenu's call, which is seen working: the three cells after the speed are 0. Up to 1.7.2
                    // the wander task's style (786603) went into the third, the likely reason the driver seemed confused.
                    let to = call(GET_WAYPOINT_COORDS, &[]).unwrap_or([0; 2]);
                    call(TASK_VEHICLE_DRIVE_TO_COORD, &[me.0, me.1, c.0, c.1, to[0], to[1], pace, 0, 0, 0, u64::from(10f32.to_bits()), u64::from((-1f32).to_bits())]);
                    let xyz = |v: [u64; 2]| [f32::from_bits(v[0] as u32), f32::from_bits((v[0] >> 32) as u32), f32::from_bits(v[1] as u32)];
                    self.host.log(LogLevel::Info, &format!("autodrive to the waypoint at {:.0?}, from {:.0?}", xyz(to), call(GET_ENTITY_COORDS, &[c.0, c.1, 1]).map(xyz)));
                } else {
                    call(TASK_VEHICLE_DRIVE_WANDER, &[me.0, me.1, c.0, c.1, pace, STYLE, 0]);
                    call(SET_DRIVE_TASK_CRUISE_SPEED, &[me.0, me.1, pace]);
                }
            } else if next == 0 && s.auto != 0 && car.is_some() {
                call(CLEAR_PED_TASKS, &[me.0, me.1, 1, 0]); // on foot the task has ended with the vehicle
            }
            s.auto = next;
            s.shared.auto = next;
            if let Some(text) = say {
                self.host.toast(text, 3000);
            }
        }
        let Some(car) = car else { return };
        let f = |hash: u64, args: &[u64]| call(hash, args).map_or(f32::NAN, |r| f32::from_bits(r[0] as u32));
        // what the driver asks of the vehicle; NaN if the title does not say
        let control = |key: u64| {
            let mut out = Out([0; 2]);
            if yes(TRY_GET_VEHICLE_CONTROL_INPUT_VALUE, &[car.0, car.1, key, std::ptr::from_mut(&mut out) as u64]) { f32::from_bits(out.0[0] as u32) } else { f32::NAN }
        };
        // Sport gearbox: cars only, and not while autodrive has the wheel
        let sport = on && s.auto == 0 && s.kind == 1 && cfg.get_choice(self.id(11)) == 1;
        s.shared.sport = sport;
        if sport || s.held.is_some() {
            let mem = TitleMem(self.host.memory());
            if slow {
                if s.id.is_none() && s.clock >= s.find_at {
                    s.find_at = s.clock + 5.0;
                    let at = call(GET_ENTITY_COORDS, &[car.0, car.1, 1]).map(|r| [f32::from_bits(r[0] as u32), f32::from_bits((r[0] >> 32) as u32), f32::from_bits(r[1] as u32)]);
                    s.id = at.and_then(|at| drivetrain::vehicle_id(&mem, self.host.title_base(), at));
                    let found = s.id.and_then(|id| drivetrain::parts(&mem, self.host.title_base(), id)).and_then(|(g, e)| drivetrain::gears(&mem, g, e));
                    if !std::mem::replace(&mut s.box_said, true) {
                        self.host.log(LogLevel::Info, &format!("gearbox: {}", found.map_or_else(|| format!("not found; left to the game ({})", drivetrain::why(&mem, self.host.title_base(), at)), |g| format!("found, gear {} of {} (first is {}), revs {:.2}", g.engaged, g.highest, g.first, g.revs))));
                    }
                }
                s.parts = s.id.and_then(|id| drivetrain::parts(&mem, self.host.title_base(), id));
            }
            if let Some((gearbox, engine)) = s.parts {
                let throttle = control(THROTTLE).max(self.host.input().pad_state(0).map_or(0.0, |p| p.right_trigger));
                let g = drivetrain::step(&mem, gearbox, engine, sport, throttle, &mut s.held);
                s.shared.holding = s.held.is_some();
                if let (Some(g), Some(_)) = (g, s.held) && s.clock >= s.held_said {
                    s.held_said = s.clock + 10.0;
                    self.host.log(LogLevel::Info, &format!("gearbox: holding gear {} at revs {:.2}, throttle {throttle:.2}", g.engaged, g.revs));
                }
            }
        }
        // the speed limit: on part throttle the engine is eased off towards it; floored, it is free. Not while
        // autodrive has the wheel.
        let follow = if on && s.auto == 0 && s.kind != 0 { cfg.get_choice(self.id(10)) as usize } else { 0 };
        let mut share = 1.0;
        if follow > 0 {
            let limit = f(GET_SEGMENT_SPEED_LIMIT_FOR_VEHICLE, &[car.0, car.1, 0]);
            if (limit - s.limit_said).abs() > 0.5 {
                s.limit_said = limit;
                self.host.log(LogLevel::Info, &format!("speed limit here: {limit:.1} (x3.6 = {:.0} km/h), with the other switch {:.1}", limit * 3.6, f(GET_SEGMENT_SPEED_LIMIT_FOR_VEHICLE, &[car.0, car.1, 1])));
            }
            // `max` passes over a NaN: the pad's trigger stands in when the title does not say
            let throttle = control(THROTTLE).max(self.host.input().pad_state(0).map_or(0.0, |p| p.right_trigger));
            share = logic::hold(follow, limit, f(GET_ENTITY_SPEED, &[car.0, car.1]), throttle);
            // what `hold` follows: a limit that can be a road's
            (s.shared.limit, s.shared.limit_ms, s.shared.limiting) = (true, if (5.0..=60.0).contains(&limit) { limit } else { 0.0 }, share < 1.0);
        }
        // engine power: every frame while it differs from the title's own, and back to that once (sending 1 every
        // frame could override a vehicle's own multiplier)
        let power = share * if on { POWER[(cfg.get_choice(self.id(2)) as usize).min(POWER.len() - 1)] } else { 1.0 };
        s.shared.power = if on { POWER[(cfg.get_choice(self.id(2)) as usize).min(POWER.len() - 1)] } else { 1.0 };
        if power != 1.0 || s.powered {
            set(SET_VEHICLE_CHEAT_POWER_INCREASE, car, u64::from(power.to_bits()));
            s.powered = power != 1.0;
        }
        // not while autodrive has the wheel: the title's driver steers by its own model of the car
        // steadying: a push against the sideways speed, across the vehicle, while all wheels are on the road
        let steadied = on && !s.paused && s.auto == 0 && (s.kind == 1 || (s.kind == 2 && cfg.get_bool(self.id(7))));
        let (launch, corner) = if steadied { (cfg.get_choice(self.id(1)) as usize, cfg.get_choice(self.id(6)) as usize) } else { (0, 0) };
        (s.shared.steady, s.shared.steadying) = (launch + corner > 0, launch + corner > 0 && s.clock - s.pushed_at < 0.5);
        if launch + corner > 0 {
            if yes(HAS_ENTITY_COLLIDED_WITH_ANYTHING, &[car.0, car.1]) {
                s.rest_until = s.clock + AFTER_IMPACT;
            }
            let speed = call(GET_ENTITY_SPEED, &[car.0, car.1]).map_or(0.0, |r| f32::from_bits(r[0] as u32));
            let vec = |r: [u64; 2]| [f32::from_bits(r[0] as u32), f32::from_bits((r[0] >> 32) as u32), f32::from_bits(r[1] as u32)];
            let v = call(GET_ENTITY_SPEED_VECTOR, &[car.0, car.1, 0]).map(vec);
            let ahead = call(GET_ENTITY_FORWARD_VECTOR, &[car.0, car.1]).map(vec);
            // a pulled handbrake asks for the slide: never worked against
            if let (Some(v), Some(ahead)) = (v, ahead) && speed > 2.0 && !(control(HANDBRAKE) > 0.1) {
                let (side, forward) = logic::across_along(v, ahead);
                let up = (speed * speed - side * side - forward * forward).max(0.0).sqrt();
                let ok = logic::believable(v[0], v[1], v[2], speed);
                if s.frame == 0 && speed > 8.0 {
                    s.frame = if ok { 1 } else { 2 };
                    self.host.log(LogLevel::Info, &format!("speed across {side:.1}, along {forward:.1}, up {up:.1} against {speed:.1} m/s: {}", if ok { "believed" } else { "not believed; no steadying" }));
                }
                let mut a = if ok && s.clock >= s.rest_until { logic::assist(launch, corner, side, forward) } else { 0.0 };
                if a != 0.0 {
                    if cfg.get_bool(self.id(8)) {
                        a *= logic::wet(call(GET_RAIN_LEVEL, &[]).map_or(0.0, |r| f32::from_bits(r[0] as u32)));
                    }
                    if s.kind == 2 {
                        a *= logic::BIKE_SHARE;
                    }
                }
                if a != 0.0 && yes(IS_VEHICLE_ON_ALL_WHEELS, &[car.0, car.1]) {
                    s.helped += 1;
                    s.pushed_at = s.clock;
                    s.peak = s.peak.max(a.abs());
                    let force = [u64::from(a.to_bits()), 0]; // x | y << 32, then z
                    call(APPLY_FORCE_TO_ENTITY, &[car.0, car.1, 0, force[0], force[1], 0, 0, 0, 1, 0, 1, 1, 1]);
                }
            }
        }
        // once a minute of driving: what the steadying did, for the log
        if s.clock >= s.summary_at {
            s.summary_at = s.clock + 60.0;
            if s.helped > 0 {
                self.host.log(LogLevel::Info, &format!("steadied {} frames in the last minute, strongest push {:.1} m/s2", s.helped, s.peak));
            }
            (s.helped, s.peak) = (0, 0.0);
        }
        if slow {
            if let Some(v) = logic::switch(&mut s.sturdy, on && cfg.get_bool(self.id(3)), fresh) {
                set(SET_VEHICLE_HAS_STRONG_AXLES, car, u64::from(v));
                set(SET_VEHICLE_WHEELS_CAN_BREAK, car, u64::from(!v));
                set(SET_VEHICLE_ENGINE_CAN_DEGRADE, car, u64::from(!v));
            }
            if let Some(v) = logic::switch(&mut s.tyres, on && cfg.get_bool(self.id(4)), fresh) {
                set(SET_VEHICLE_TYRES_CAN_BURST, car, u64::from(!v));
            }
        }
    }
}

impl Driving {
    /// Writes the shared state to `hud-state.txt` in this mod's data folder: when it changed (at most four times a
    /// second) and every two seconds as a sign of life. Written whole to a second file and moved into place, so a
    /// reader never sees half of it. A write that fails is tried again at the next sign of life, silently.
    fn share(&self, s: &mut State) {
        if !self.host.config().get_bool(self.id(12)) {
            return;
        }
        let since = s.clock - s.written_at;
        if !(since >= 2.0 || (since >= 0.25 && s.shared != s.written)) {
            return;
        }
        (s.written, s.written_at, s.beat) = (s.shared.clone(), s.clock, s.beat + 1);
        let dir = std::path::Path::new(self.host.data_dir());
        let (to, part) = (dir.join("hud-state.txt"), dir.join("hud-state.part"));
        if std::fs::write(&part, logic::shared_text(&s.shared, s.beat)).is_ok() {
            let _ = std::fs::rename(&part, &to);
        }
    }
}

impl NativeMod for Driving {
    fn init(host: Host) -> Result<Self, String> {
        Ok(Self { host, state: Mutex::new(State::default()), ids: Default::default(), pause: AtomicBool::new(false), ask: AtomicU8::new(0) })
    }

    fn register(&self, host: Host) -> Result<(), String> {
        let cfg = host.config();
        let ids = [
            cfg.register_bool("on", "Better Driving", "Turns everything below on or off.", true, None, 0),
            cfg.register_choice("launch", "Steady launches", "Catches the tail when you pull away hard. Gone by 50 km/h.", &LEVEL_NAMES, 1, None, 0),
            cfg.register_choice("power", "Engine power", "More pull from the engine of the vehicle you drive.", &POWER_NAMES, 0, None, 0),
            cfg.register_bool("sturdy", "Sturdy vehicle", "Axles hold, wheels stay on and the engine does not wear out.", true, None, 0),
            cfg.register_bool("tyres", "Tyres never burst", "Bullets and kerbs leave the tyres whole.", false, None, 0),
            cfg.register_bool("belt", "Seatbelt", "You are never thrown off a bike or out through the windscreen.", true, None, 0),
            cfg.register_choice("corner", "Steady cornering", "Takes the snap out of small slides in fast corners. A slide you provoke is left alone.", &LEVEL_NAMES, 1, None, 0),
            cfg.register_bool("bikes", "Steady motorcycles too", "Half the push of a car, for motorcycles. Pedal bicycles are left alone.", false, None, 0),
            cfg.register_bool("wet", "More help in the rain", "Up to half as much again on a wet road.", true, None, 0),
            cfg.register_choice("pace", "Autodrive pace", "How fast autodrive cruises: about 55, 70 or 110 km/h. It obeys the lights.", &PACE_NAMES, 1, None, 0),
            cfg.register_choice("limit", "Follow the speed limit", "On part throttle the vehicle holds the road's speed limit. Floor the throttle to go past it.", &LIMIT_NAMES, 1, None, 0),
            cfg.register_choice("gearbox", "Gearbox", "Sport keeps a gear longer on part throttle, where the game's own shifts up early.", &GEARBOX_NAMES, 1, None, 0),
            cfg.register_bool("share", "Tell HUD mods", "Writes what this mod is doing to a small file a speedometer can read (Pulse Dash shows it).", true, None, 0),
        ];
        for (slot, id) in self.ids.iter().zip(ids) {
            slot.store(id.ok_or("a setting could not be registered")?, Ordering::Relaxed);
        }
        let me = std::ptr::from_ref(self) as usize;
        host.actions().action("compare", "Steadying on or off").description("Switches the steadying off and on again, to feel the difference.").on_trigger(on_compare, me).ok_or("the action could not be registered")?;
        host.actions().action("cruise", "Autodrive: cruise").description("The game drives you around. Press again or brake to take over.").on_trigger(on_cruise, me).ok_or("the action could not be registered")?;
        host.actions().action("waypoint", "Autodrive: to the waypoint").description("The game drives you to the map waypoint. Press again or brake to take over.").on_trigger(on_waypoint, me).ok_or("the action could not be registered")?;
        Ok(())
    }

    fn tick(&self, _frame: u32, dt: f64, player_ready: bool) {
        let n = self.host.natives();
        if !player_ready || !n.on_script_thread() {
            return;
        }
        let Ok(mut s) = self.state.lock() else { return };
        if !s.said {
            s.said = true;
            let missing = ALL.iter().chain(&[SET_PED_CAN_BE_KNOCKED_OFF_VEHICLE]).filter(|h| !n.exists(**h)).count();
            self.host.log(LogLevel::Info, &format!("running {}; natives this title lacks: {missing} of {}", env!("CARGO_PKG_VERSION"), ALL.len() + 1));
        }
        if s.broken {
            return;
        }
        s.clock += dt.clamp(0.0, 0.1);
        let paused = self.pause.load(Ordering::Relaxed);
        if paused != s.paused {
            s.paused = paused;
            self.host.toast(if paused { "Steadying off: the game's own handling" } else { "Steadying on" }, 3000);
        }
        let st = &mut *s;
        if let Err((signal, at)) = self.host.memory_ext().run_guarded(|| self.drive(st)) {
            st.broken = true;
            st.shared = Shared::default();
            self.host.log(LogLevel::Warn, &format!("a native faulted (signal {signal} at {at:#x}); Better Driving is off until the next start"));
        }
        self.share(st);
    }
}

/// Runs `f` on the mod an action was registered with.
fn with(user: usize, f: impl FnOnce(&Driving)) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: `user` is the live `Driving` registered in `NativeMod::register`.
        if let Some(m) = unsafe { (user as *const Driving).as_ref() } {
            f(m);
        }
    }));
}
unsafe extern "C" fn on_compare(user: usize, _id: ActionId) {
    with(user, |m| { m.pause.fetch_xor(true, Ordering::Relaxed); }); // said from `tick`, on the script thread
}
unsafe extern "C" fn on_cruise(user: usize, _id: ActionId) {
    with(user, |m| m.ask.store(1, Ordering::Relaxed));
}
unsafe extern "C" fn on_waypoint(user: usize, _id: ActionId) {
    with(user, |m| m.ask.store(2, Ordering::Relaxed));
}

declare_mod!(Driving);

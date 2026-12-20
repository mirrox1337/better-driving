//! The rules, apart from the title so they can be tested.

pub const LEVEL_NAMES: [&str; 3] = ["Off", "Light", "Strong"];
pub const POWER_NAMES: [&str; 4] = ["Game's own", "x1.25", "x1.5", "x2"];
pub const POWER: [f32; 4] = [1.0, 1.25, 1.5, 2.0];

/// Launch help is whole up to this speed (m/s) and gone by `LAUNCH_TO` (50 km/h); cornering help comes in between.
pub const LAUNCH_FROM: f32 = 8.0;
pub const LAUNCH_TO: f32 = 14.0;

/// From 1 at `full` and below to 0 at `none` and above.
fn fade(v: f32, full: f32, none: f32) -> f32 {
    ((none - v) / (none - full)).clamp(0.0, 1.0)
}

/// The sideways push, in m/s2 in the vehicle's own frame (positive: to its right), that takes some of a slide away.
/// `side` and `forward` are the vehicle's speed across and along itself, in m/s.
///
/// It only ever works against the sideways speed, in proportion to it, and never past a ceiling, so the car keeps
/// its weight and still slides: the snap is taken out, not the slide.
/// - Launch: pulling away hard, up to 29 km/h and gone by 50. Works on slides up to 20 degrees, gone by 45.
/// - Cornering: from 29 km/h, whole from 50. Only on small slides: up to 8 degrees, gone by 25, so a slide you
///   provoke (handbrake, lift-off) is yours.
/// Nothing in reverse or at a standstill.
pub fn assist(launch: usize, corner: usize, side: f32, forward: f32) -> f32 {
    if !side.is_finite() || !forward.is_finite() || forward < 0.5 {
        return 0.0;
    }
    let speed = side.hypot(forward);
    let slip = side.abs().atan2(forward).to_degrees();
    // per level: how fast the sideways speed is taken away (1/s), and the ceiling (m/s2)
    let (l_rate, l_most) = [(0.0, 0.0), (1.5, 4.0), (3.0, 6.0)][launch.min(2)];
    let (c_rate, c_most) = [(0.0, 0.0), (0.6, 2.5), (1.2, 4.0)][corner.min(2)];
    let l = (l_rate * side.abs()).min(l_most) * fade(speed, LAUNCH_FROM, LAUNCH_TO) * fade(slip, 20.0, 45.0);
    let c = (c_rate * side.abs()).min(c_most) * (1.0 - fade(speed, LAUNCH_FROM, LAUNCH_TO)) * fade(slip, 8.0, 25.0);
    -side.signum() * l.max(c)
}

pub const PACE_NAMES: [&str; 3] = ["Calm", "Normal", "Fast"];
/// Autodrive's cruising speed in m/s: 54, 72 and 108 km/h. Normal is what ViceMenu's autodrive uses.
pub const PACE: [f32; 3] = [15.0, 20.0, 30.0];

/// Autodrive: 0 off, 1 cruising around, 2 driving to the waypoint.
/// What it becomes this frame, and what to say if it ends. `ask` is the mode an action just asked for (asking for
/// the running mode again turns it off). It ends when the player brakes, leaves the vehicle, or, on the way to
/// the waypoint, when the waypoint is gone (the title removes it on arrival).
pub fn autodrive(mode: u8, ask: Option<u8>, in_vehicle: bool, brake: bool, waypoint: bool) -> (u8, Option<&'static str>) {
    if let Some(a) = ask {
        return match a {
            _ if a == mode => (0, Some("Autodrive off")),
            _ if !in_vehicle => (mode, Some("Get in a vehicle first")),
            2 if !waypoint => (mode, Some("No waypoint set")),
            2 => (2, Some("Autodrive: to the waypoint. Brake to take over")),
            _ => (1, Some("Autodrive: cruising. Brake to take over")),
        };
    }
    match mode {
        0 => (0, None),
        _ if !in_vehicle => (0, None),
        _ if brake => (0, Some("Autodrive off: you have the wheel")),
        2 if !waypoint => (0, Some("Autodrive: arrived")),
        m => (m, None),
    }
}

pub const LIMIT_NAMES: [&str; 4] = ["Off", "At the limit", "Limit +10 %", "Limit +20 %"];
/// The trigger travel from which the throttle counts as floored: the limiter lets go, like a kickdown.
pub const KICKDOWN: f32 = 0.9;

/// The share of its engine power (0 to 1) the vehicle keeps so that it holds the road's speed limit; 1 is free.
/// `limit` is the limit as the title gives it (m/s), `throttle` the driver's throttle from 0 to 1.
/// - Part throttle: full power up to 3 m/s under the limit (plus the setting's margin), then less and less, down to
///   a twentieth at the limit (never nothing: what the title makes of no power at all is not known). The engine is only ever eased off, never the brakes: over the limit the car coasts down.
/// - Floored: free, like a kickdown.
/// - A limit that cannot be a road's (under 18 or over 216 km/h, or no number) is not followed.
pub fn hold(setting: usize, limit: f32, speed: f32, throttle: f32) -> f32 {
    if setting == 0 || throttle >= KICKDOWN || !speed.is_finite() || !limit.is_finite() || !(5.0..=60.0).contains(&limit) {
        return 1.0;
    }
    ((limit * [1.0, 1.0, 1.1, 1.2][setting.min(3)] - speed) / 3.0).clamp(0.05, 1.0)
}

/// The vehicle's speed across itself (positive: to its right) and along itself, from its speed in the world and the
/// way it points.
pub fn across_along(v: [f32; 3], forward: [f32; 3]) -> (f32, f32) {
    let flat = forward[0].hypot(forward[1]).max(1e-3);
    ((v[0] * forward[1] - v[1] * forward[0]) / flat, v[0] * forward[0] + v[1] * forward[1] + v[2] * forward[2])
}

/// What Better Driving tells other mods (a speedometer) about itself, once it is running.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Shared {
    pub driving: bool,   // the player drives a vehicle this mod works on
    pub sport: bool,     // the Sport gearbox is chosen (cars)
    pub holding: bool,   // and it is holding a gear now
    pub limit: bool,     // the speed limit is followed
    pub limit_ms: f32,   // the road's limit in m/s; 0 when there is none to follow here
    pub limiting: bool,  // the engine is being eased off for it now
    pub steady: bool,    // steadying is on for this vehicle
    pub steadying: bool, // and it pushed within the last half second
    pub auto: u8,        // autodrive: 0 off, 1 cruising, 2 to the waypoint
    pub power: f32,      // the engine power chosen, 1 for the title's own
}

/// The shared state as text, version 1: one `key=value` a line. `beat` rises with every write, so a reader can tell
/// a file that is being kept up from one left behind. Keys are only ever added; a reader skips what it does not know.
pub fn shared_text(s: &Shared, beat: u64) -> String {
    let b = u8::from;
    format!(
        "v=1\nbeat={beat}\ndriving={}\ngearbox={}\nholding={}\nlimit={}\nlimit_ms={:.1}\nlimiting={}\nsteady={}\nsteadying={}\nauto={}\npower={:.2}\n",
        b(s.driving), if s.sport { "sport" } else { "game" }, b(s.holding), if s.limit { "on" } else { "off" },
        if s.limit_ms.is_finite() { s.limit_ms } else { 0.0 }, b(s.limiting), if s.steady { "on" } else { "off" }, b(s.steadying), s.auto, s.power,
    )
}

/// How much more help a wet road gets: up to half as much again in a downpour (the title's rain level, 0 to 1).
pub fn wet(rain: f32) -> f32 {
    1.0 + 0.5 * if rain.is_finite() { rain.clamp(0.0, 1.0) } else { 0.0 }
}

/// Motorcycles get half the push of a car: enough to hold a line, not enough to stand the bike up.
pub const BIKE_SHARE: f32 = 0.5;

/// Whether the speed the title gives across and along the vehicle can be believed against its plain speed: the
/// three must make up that speed (within a fifth). If the title's frame is not what this mod expects, nothing is done.
pub fn believable(side: f32, forward: f32, up: f32, speed: f32) -> bool {
    let whole = (side * side + forward * forward + up * up).sqrt();
    whole.is_finite() && speed.is_finite() && (whole - speed).abs() <= 0.2 * speed.max(1.0)
}

/// For a switch the title keeps once set: what to send now, if anything. Nothing while it was never turned on;
/// once on, turning it off is sent too. A new vehicle (`fresh`) gets it again.
pub fn switch(sent: &mut bool, want: bool, fresh: bool) -> Option<bool> {
    if want && (!*sent || fresh) {
        *sent = true;
        return Some(true);
    }
    if !want && *sent {
        *sent = false;
        return Some(false);
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_assist_only_ever_works_against_a_slide() {
        for launch in 0..3 {
            for corner in 0..3 {
                for forward in [0.6f32, 3.0, 8.0, 11.0, 14.0, 30.0, 60.0] {
                    for side in [-12.0f32, -3.0, -0.5, 0.0, 0.5, 3.0, 12.0] {
                        let a = assist(launch, corner, side, forward);
                        assert!(a * side <= 0.0, "pushes against the slide: {a} for {side}");
                        assert!(a.abs() <= 6.0, "never past the ceiling");
                        // within one frame at 30 fps it never turns the slide round
                        assert!((a / 30.0).abs() <= side.abs() + 1e-6, "takes away, never adds: {a} for {side}");
                    }
                }
            }
        }
        assert_eq!(assist(0, 0, 3.0, 20.0), 0.0, "off");
    }

    #[test]
    fn launch_help_fades_by_50_kmh_and_cornering_help_takes_over() {
        assert!((assist(1, 0, 1.0, 5.0) + 1.5).abs() < 1e-4, "launch, light: 1.5 m/s2 per m/s of slide");
        assert!((assist(2, 0, 1.0, 5.0) + 3.0).abs() < 1e-4, "strong: twice that");
        assert_eq!(assist(2, 0, 1.0, 14.0), 0.0, "gone by 50 km/h");
        assert!(assist(2, 0, 1.0, 11.0).abs() < assist(2, 0, 1.0, 5.0).abs() && assist(2, 0, 1.0, 11.0) != 0.0, "fading");
        assert_eq!(assist(0, 2, 0.3, 5.0), 0.0, "no cornering help at town speed");
        assert!((assist(0, 1, 1.0, 30.0) + 0.6).abs() < 1e-4, "cornering, light");
        assert!((assist(0, 2, 1.0, 30.0) + 1.2).abs() < 1e-4, "cornering, strong");
        assert!((assist(1, 0, -1.0, 5.0) - 1.5).abs() < 1e-4, "a slide to the left is pushed to the right");
    }

    #[test]
    fn a_big_slide_and_reverse_are_left_alone() {
        assert_eq!(assist(2, 2, 15.0, 30.0), 0.0, "26 degrees at speed: yours");
        assert!(assist(2, 2, 3.0, 30.0) != 0.0, "a small one is helped");
        assert_eq!(assist(2, 2, 6.0, 5.0), 0.0, "50 degrees pulling away: a spin, not a snap");
        assert!(assist(2, 2, 1.5, 5.0) != 0.0);
        assert_eq!(assist(2, 2, 2.0, -5.0), 0.0, "reverse");
        assert_eq!(assist(2, 2, 2.0, 0.2), 0.0, "standstill");
        assert_eq!(assist(2, 2, f32::NAN, 20.0), 0.0);
        assert!((assist(2, 0, 4.0, 12.0).abs()) <= 6.0 && (assist(1, 0, 4.0, 11.0).abs()) <= 4.0, "ceilings");
    }

    #[test]
    fn a_wet_road_gets_more_help_and_the_push_still_never_turns_a_slide_round() {
        assert_eq!(wet(0.0), 1.0);
        assert!((wet(1.0) - 1.5).abs() < 1e-6 && (wet(9.0) - 1.5).abs() < 1e-6 && wet(f32::NAN) == 1.0 && wet(-3.0) == 1.0);
        for forward in [0.6f32, 5.0, 11.0, 30.0] {
            for side in [-6.0f32, -0.4, 0.4, 6.0] {
                let a = assist(2, 2, side, forward) * wet(1.0);
                assert!(a * side <= 0.0 && (a / 30.0).abs() <= side.abs() + 1e-6 && a.abs() <= 9.0);
            }
        }
    }

    #[test]
    fn autodrive_starts_on_request_and_ends_on_brake_arrival_or_leaving() {
        assert_eq!(autodrive(0, None, true, true, true), (0, None), "off stays off");
        assert_eq!(autodrive(0, Some(1), true, false, false).0, 1);
        assert_eq!(autodrive(0, Some(2), true, false, true).0, 2);
        assert_eq!(autodrive(0, Some(2), true, false, false), (0, Some("No waypoint set")));
        assert_eq!(autodrive(1, Some(2), true, false, false).0, 1, "no waypoint: keeps cruising");
        assert_eq!(autodrive(0, Some(1), false, false, true), (0, Some("Get in a vehicle first")));
        assert_eq!(autodrive(1, Some(1), true, false, true), (0, Some("Autodrive off")), "asked again: off");
        assert_eq!(autodrive(2, Some(1), true, false, true).0, 1, "switches mode");
        assert_eq!(autodrive(1, None, true, false, false), (1, None), "cruising needs no waypoint");
        assert_eq!(autodrive(1, None, true, true, false).0, 0, "brake takes over");
        assert_eq!(autodrive(2, None, true, false, false), (0, Some("Autodrive: arrived")));
        assert_eq!(autodrive(2, None, false, false, true), (0, None), "left the vehicle");
        assert_eq!(autodrive(2, None, true, false, true), (2, None));
    }

    #[test]
    fn the_limit_is_held_on_part_throttle_and_let_go_when_floored() {
        assert_eq!(hold(1, 13.9, 5.0, 0.5), 1.0, "well under a 50 km/h limit: full power");
        assert_eq!(hold(1, 13.9, 13.9, 0.5), 0.05, "at the limit: next to none");
        assert_eq!(hold(1, 13.9, 30.0, 0.5), 0.05, "over it: coasts down");
        for speed in 0..80 {
            let share = hold(1, 13.9, speed as f32, 0.5);
            assert!((0.05..=1.0).contains(&share), "always a share the title can take");
        }
        assert!((hold(1, 13.9, 12.4, 0.5) - 0.5).abs() < 1e-4, "eases off over the last 3 m/s");
        assert_eq!(hold(1, 13.9, 13.9, 0.95), 1.0, "floored: free");
        assert_eq!(hold(0, 13.9, 13.9, 0.5), 1.0, "off");
        assert!((hold(2, 20.0, 20.5, 0.5) - 0.5).abs() < 1e-4 && (hold(3, 20.0, 22.5, 0.5) - 0.5).abs() < 1e-4, "margins");
        for bad in [0.0, 2.0, 80.0, -1.0, f32::NAN, f32::INFINITY] {
            assert_eq!(hold(1, bad, 10.0, 0.5), 1.0, "not a road's limit: {bad}");
        }
        assert_eq!(hold(1, 13.9, f32::NAN, 0.5), 1.0);
    }

    #[test]
    fn speed_across_and_along_come_from_the_world_speed_and_the_heading() {
        let near = |a: (f32, f32), b: (f32, f32)| (a.0 - b.0).abs() < 1e-4 && (a.1 - b.1).abs() < 1e-4;
        assert!(near(across_along([3.0, 10.0, 0.0], [0.0, 1.0, 0.0]), (3.0, 10.0)), "facing north, sliding east: to the right");
        assert!(near(across_along([0.0, -2.0, 0.0], [1.0, 0.0, 0.0]), (2.0, 0.0)), "facing east, moving south: to the right");
        assert!(near(across_along([-5.0, 0.0, 0.0], [1.0, 0.0, 0.0]), (0.0, -5.0)), "reversing");
        assert!(near(across_along([4.0, 4.0, 0.0], [0.70710678, 0.70710678, 0.0]), (0.0, 5.656854)), "straight ahead: no slide");
        assert_eq!(across_along([1.0, 1.0, 0.0], [0.0, 0.0, 1.0]).0.is_finite(), true, "pointing straight up: no division by zero");
    }

    #[test]
    fn the_shared_state_is_plain_lines_a_reader_can_split() {
        let text = shared_text(&Shared { driving: true, sport: true, holding: true, limit: true, limit_ms: 13.89, limiting: false, steady: true, steadying: true, auto: 2, power: 1.25 }, 7);
        assert_eq!(text, "v=1\nbeat=7\ndriving=1\ngearbox=sport\nholding=1\nlimit=on\nlimit_ms=13.9\nlimiting=0\nsteady=on\nsteadying=1\nauto=2\npower=1.25\n");
        let idle = shared_text(&Shared { limit_ms: f32::NAN, power: 1.0, ..Shared::default() }, 0);
        assert_eq!(idle, "v=1\nbeat=0\ndriving=0\ngearbox=game\nholding=0\nlimit=off\nlimit_ms=0.0\nlimiting=0\nsteady=off\nsteadying=0\nauto=0\npower=1.00\n");
        assert!(text.lines().all(|l| l.split_once('=').is_some_and(|(k, v)| !k.is_empty() && !v.is_empty())), "every line is key=value");
    }

    #[test]
    fn the_titles_frame_is_checked_against_the_plain_speed() {
        assert!(believable(1.0, 20.0, 0.2, 20.03));
        assert!(!believable(1.0, 20.0, 0.2, 40.0), "does not add up");
        assert!(!believable(0.0, 0.0, 0.0, 30.0), "all zero while moving");
        assert!(!believable(f32::NAN, 1.0, 0.0, 1.0));
        assert!(believable(0.0, 0.0, 0.0, 0.0));
    }

    #[test]
    fn switch_sends_on_once_per_vehicle_and_off_once() {
        let mut sent = false;
        assert_eq!(switch(&mut sent, false, true), None, "never on: never touched");
        assert_eq!(switch(&mut sent, true, false), Some(true));
        assert_eq!(switch(&mut sent, true, false), None);
        assert_eq!(switch(&mut sent, true, true), Some(true), "a new vehicle gets it again");
        assert_eq!(switch(&mut sent, false, false), Some(false));
        assert_eq!(switch(&mut sent, false, false), None);
    }
}

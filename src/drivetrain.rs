//! The gearbox of the vehicle the player drives, in the title's memory, and the Sport rule that holds a gear.
//! No PengVIn types, so `cargo test` covers it.
//!
//! Finding the vehicle, its gearbox and its engine is SlimSpeedo's reader (the same author's, and seen working in the
//! game). The gearbox's own fields (the gear engaged, the gear wanted, the highest gear allowed, first gear) and the
//! way to hold a gear, by lowering the highest gear allowed to the one engaged, are facts learnt from Driving
//! Overhaul's source (github.com/atef1995/gta6-driving-overhaul, GPL-3.0); none of its code is here.
//! shortcut: the highest gear stays lowered between frames (Driving Overhaul puts it back within the gearbox's own
//! update, from a hook); hook the update if anything else turns out to read it.

/// Title memory. `false` when the bytes cannot be read or written.
pub trait Mem {
    fn read(&self, at: usize, out: &mut [u8]) -> bool;
    fn write(&self, at: usize, data: &[u8]) -> bool;
}

fn bytes<const N: usize>(mem: &impl Mem, at: usize) -> Option<[u8; N]> {
    let mut out = [0u8; N];
    (at >= 0x10000 && at < 0x7FFF_FFFF_0000 && mem.read(at, &mut out)).then_some(out)
}
fn u32_at(mem: &impl Mem, at: usize) -> Option<u32> { bytes(mem, at).map(u32::from_le_bytes) }
fn i32_at(mem: &impl Mem, at: usize) -> Option<i32> { bytes(mem, at).map(i32::from_le_bytes) }
fn f32_at(mem: &impl Mem, at: usize) -> Option<f32> { bytes(mem, at).map(f32::from_le_bytes) }
fn pointer(mem: &impl Mem, at: usize) -> Option<usize> {
    let p = u64::from_le_bytes(bytes(mem, at)?) as usize;
    (p >= 0x10000 && p < 0x7FFF_FFFF_0000 && p % 8 == 0).then_some(p)
}

// Title build 1.0.2.1, from the title's base: the entity pools and the two tables of vehicle parts.
const POOLS: usize = 0x0ABB_E7C0;
const COLS: usize = 0x0ABB_DFE4;
const INDEX: usize = 0x0ABB_DFF0;
const STORE: usize = 0x0ABB_E000;
// In a gearbox row. Driving Overhaul's numbers count from the gearbox its hook is handed, which begins 0x10 into the
// row: seen in the game (a six-speed standing in first read 1 at 0xD4 and 0xDC, 7 gears at 0xE4, 6 at 0xE8, and
// nothing sensible at Driving Overhaul's own numbers). FIRST at 0xF8 follows from the same shift and is checked by
// `gears` before anything is written.
const REDLINE: usize = 0xC8;
const ENGAGED: usize = 0xD4;
const WANTED: usize = 0xDC;
const HIGHEST: usize = 0xE8;
const FIRST: usize = 0xF8;
const SPIN: usize = 0x12C; // in an engine row: radians a second

fn stands(mem: &impl Mem, ent: usize) -> Option<[f32; 3]> {
    let b: [u8; 16] = bytes(mem, ent + 0x70)?;
    let f = |i: usize| f32::from_le_bytes([b[i], b[i + 1], b[i + 2], b[i + 3]]);
    let cell = |i: usize| f32::from(i16::from_le_bytes([b[i], b[i + 1]]));
    Some([f(0) + 32.0 * cell(12), f(4) + 32.0 * cell(14), f(8)])
}
/// The id of the vehicle standing at `at` (the nearest within 2 m, so never a car touching it), from the vehicle
/// pool. A thousand reads: ask seldom.
pub fn vehicle_id(mem: &impl Mem, base: usize, at: [f32; 3]) -> Option<u32> {
    let pool = pointer(mem, base + POOLS + 8 * 2)?; // entity type 2 is vehicles
    let (storage, flags) = (pointer(mem, pool)?, pointer(mem, pool + 0x28)?);
    let (stride, cap, mask) = (u32_at(mem, pool + 8)?, u32_at(mem, pool + 12)?, u32_at(mem, pool + 0x30)?);
    if stride == 0 || stride > 0x10000 {
        return None;
    }
    let found = (0..cap.min(1024) as usize).filter_map(|i| {
        let ent = storage + i * stride as usize;
        let live = u32_at(mem, flags + 4 * i).is_some_and(|f| mask & !f == 0);
        let off = live.then(|| stands(mem, ent)).flatten().map(|p| (0..3).map(|i| (p[i] - at[i]).abs()).fold(0.0, f32::max))?;
        let id = (off < 2.0).then(|| u32_at(mem, ent + 0x9C)).flatten().filter(|id| id & 0x3E_0000 == 0x4_0000)?;
        Some((off, id))
    });
    found.min_by(|a, b| a.0.total_cmp(&b.0)).map(|f| f.1)
}
fn component(mem: &impl Mem, base: usize, id: u32, cols: u32, slot: usize) -> Option<(usize, usize)> {
    let (index, store) = (pointer(mem, base + INDEX)?, pointer(mem, base + STORE)?);
    let row = u16::from_le_bytes(bytes(mem, index + ((id & 0x1_FFFF) as usize * cols as usize + slot) * 2)?);
    let rows = pointer(mem, store + slot * 16)?;
    let size = u64::from_le_bytes(bytes(mem, store + slot * 16 + 8)?) as usize;
    (row != 0xFFFF && size > 0 && size <= 0x10_0000).then_some((rows + row as usize * size, size))
}
/// Where the vehicle's gearbox and engine rows are now, or `None` (a bicycle, a boat, an aircraft).
pub fn parts(mem: &impl Mem, base: usize, id: u32) -> Option<(usize, usize)> {
    let cols = u32_at(mem, base + COLS).filter(|c| (0x1D..=256).contains(c))?;
    match (component(mem, base, id, cols, 0x10)?, component(mem, base, id, cols, 0x12)?) {
        ((g, gs), (e, es)) if gs >= FIRST + 4 && es >= SPIN + 4 => Some((g, e)),
        _ => None,
    }
}

/// Why no gearbox was found for the vehicle at `at`, for the log: the step that failed and what was read there.
pub fn why(mem: &impl Mem, base: usize, at: Option<[f32; 3]>) -> String {
    let Some(at) = at else { return "the title gave no position".to_owned() };
    let Some(id) = vehicle_id(mem, base, at) else { return format!("no vehicle in the pool within 2 m of {at:.1?}") };
    let Some(cols) = u32_at(mem, base + COLS).filter(|c| (0x1D..=256).contains(c)) else { return "the parts tables read wrong".to_owned() };
    let (Some((g, gs)), Some((e, es))) = (component(mem, base, id, cols, 0x10), component(mem, base, id, cols, 0x12)) else {
        return format!("vehicle {id:#x} has no gearbox or no engine row");
    };
    let i = |o: usize| i32_at(mem, g + o).map_or("?".to_owned(), |v| v.to_string());
    format!(
        "vehicle {id:#x}, rows of {gs:#x} and {es:#x} bytes; ints at d4 {}, dc {}, e0 {}, e4 {}, e8 {}, ec {}, f4 {}, f8 {}; redline {:?}, spin {:?}",
        i(0xD4), i(0xDC), i(0xE0), i(0xE4), i(0xE8), i(0xEC), i(0xF4), i(0xF8), f32_at(mem, g + REDLINE), f32_at(mem, e + SPIN),
    )
}

/// What a gearbox says, once it has been checked to look like a gearbox.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Gears {
    pub engaged: i32,
    pub wanted: i32,
    pub highest: i32,
    pub first: i32,
    pub revs: f32, // as a part of the redline
}
pub fn gears(mem: &impl Mem, gearbox: usize, engine: usize) -> Option<Gears> {
    let g = Gears {
        engaged: i32_at(mem, gearbox + ENGAGED)?,
        wanted: i32_at(mem, gearbox + WANTED)?,
        highest: i32_at(mem, gearbox + HIGHEST)?,
        first: i32_at(mem, gearbox + FIRST)?,
        revs: f32_at(mem, engine + SPIN)? * 60.0 / std::f32::consts::TAU / f32_at(mem, gearbox + REDLINE).filter(|r| (1000.0..=20000.0).contains(r))?,
    };
    let gear = |v: i32| (0..=12).contains(&v);
    (gear(g.engaged) && gear(g.wanted) && gear(g.highest) && (0..=3).contains(&g.first) && g.highest >= g.first && (0.0..=3.0).contains(&g.revs)).then_some(g)
}

/// Sport: whether the gear engaged is kept. The gearbox shifts up early on part throttle; this keeps the gear until
/// the revs reach a mark that rises with the throttle: 35 % of the redline with the throttle just open, 85 % floored.
/// Never while a shift is under way or at the limiter, in reverse or neutral, in first (the clutch is pulling away),
/// coasting, or near idle.
pub fn holds(g: &Gears, throttle: f32) -> bool {
    let shifting = g.engaged != g.wanted || g.revs >= 0.95;
    !shifting && g.engaged > g.first && throttle >= 0.08 && g.revs > 0.2 && g.revs < 0.35 + 0.5 * throttle.min(1.0)
}

/// One step for one gearbox. `held` is what was written last and the highest gear it replaced.
/// Holding: the highest gear allowed becomes the gear engaged. Otherwise the title's own highest gear is put back,
/// but only if the row still shows what was written (it is the same gearbox, untouched since).
pub fn step(mem: &impl Mem, gearbox: usize, engine: usize, sport: bool, throttle: f32, held: &mut Option<(i32, i32)>) -> Option<Gears> {
    let g = gears(mem, gearbox, engine);
    let ours = |h: (i32, i32)| g.is_some_and(|g| g.highest == h.0);
    let top = held.filter(|h| ours(*h)).map_or(g.map(|g| g.highest), |h| Some(h.1));
    match (g, top) {
        (Some(g), Some(top)) if sport && holds(&g, throttle) && g.engaged <= top => {
            if g.highest != g.engaged && mem.write(gearbox + HIGHEST, &g.engaged.to_le_bytes()) {
                *held = Some((g.engaged, top));
            }
        }
        _ => {
            if let Some(h) = held.take() && ours(h) {
                mem.write(gearbox + HIGHEST, &h.1.to_le_bytes());
            }
        }
    }
    g
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;
    use std::collections::HashMap;

    struct Fake(RefCell<HashMap<usize, u8>>);
    impl Mem for Fake {
        fn read(&self, at: usize, out: &mut [u8]) -> bool {
            out.iter_mut().enumerate().all(|(i, b)| self.0.borrow().get(&(at + i)).map(|v| *b = *v).is_some())
        }
        fn write(&self, at: usize, data: &[u8]) -> bool {
            self.put(at, data);
            true
        }
    }
    impl Fake {
        fn put(&self, at: usize, bytes: &[u8]) { for (i, b) in bytes.iter().enumerate() { self.0.borrow_mut().insert(at + i, *b); } }
    }
    const BASE: usize = 0x1_0000_0000;
    const BOX: usize = 0x70_0000 + 3 * 0x108;
    const ENGINE: usize = 0x80_0000 + 0x218;
    /// A title with one car at (100, 200, 10), id 0x40005: six gears above first (1), engaged and wanted `gear`.
    fn title(gear: i32, revs: f32) -> Fake {
        let m = Fake(RefCell::new(HashMap::new()));
        let (pool, storage, flags, index, store) = (0x20_0000usize, 0x30_0000usize, 0x40_0000usize, 0x50_0000usize, 0x60_0000usize);
        m.put(BASE + POOLS + 16, &(pool as u64).to_le_bytes());
        m.put(pool, &(storage as u64).to_le_bytes());
        m.put(pool + 8, &0x200u32.to_le_bytes());
        m.put(pool + 12, &4u32.to_le_bytes());
        m.put(pool + 0x28, &(flags as u64).to_le_bytes());
        m.put(pool + 0x30, &1u32.to_le_bytes());
        for i in 0..4 { m.put(flags + 4 * i, &u32::from(i == 2 || i == 1).to_le_bytes()) }
        // slot 1: another car touching ours, 1.5 m away, earlier in the pool
        for (i, v) in [5.5f32, 8.0, 10.0].iter().enumerate() { m.put(storage + 0x200 + 0x70 + 4 * i, &v.to_le_bytes()) }
        m.put(storage + 0x200 + 0x7C, &3i16.to_le_bytes());
        m.put(storage + 0x200 + 0x7E, &6i16.to_le_bytes());
        m.put(storage + 0x200 + 0x9C, &0x4_0009u32.to_le_bytes());
        let ent = storage + 2 * 0x200;
        for (i, v) in [4.0f32, 8.0, 10.0].iter().enumerate() { m.put(ent + 0x70 + 4 * i, &v.to_le_bytes()) }
        m.put(ent + 0x7C, &3i16.to_le_bytes());
        m.put(ent + 0x7E, &6i16.to_le_bytes());
        m.put(ent + 0x9C, &0x4_0005u32.to_le_bytes());
        m.put(BASE + COLS, &0x20u32.to_le_bytes());
        m.put(BASE + INDEX, &(index as u64).to_le_bytes());
        m.put(BASE + STORE, &(store as u64).to_le_bytes());
        for (slot, rows, size, row) in [(0x10usize, 0x70_0000u64, 0x108u64, 3u16), (0x12, 0x80_0000, 0x218, 1)] {
            m.put(index + (5 * 0x20 + slot) * 2, &row.to_le_bytes());
            m.put(store + slot * 16, &rows.to_le_bytes());
            m.put(store + slot * 16 + 8, &size.to_le_bytes());
        }
        m.put(BOX + ENGAGED, &gear.to_le_bytes());
        m.put(BOX + WANTED, &gear.to_le_bytes());
        m.put(BOX + HIGHEST, &6i32.to_le_bytes());
        m.put(BOX + FIRST, &1i32.to_le_bytes());
        m.put(BOX + REDLINE, &6000f32.to_le_bytes());
        m.put(ENGINE + SPIN, &(revs * 6000.0 * std::f32::consts::TAU / 60.0).to_le_bytes());
        m
    }
    fn highest(m: &Fake) -> i32 { i32_at(m, BOX + HIGHEST).unwrap() }

    #[test]
    fn why_names_the_step_that_failed() {
        let m = title(3, 0.5);
        assert_eq!(why(&m, BASE, None), "the title gave no position");
        assert!(why(&m, BASE, Some([0.0, 0.0, 0.0])).starts_with("no vehicle in the pool within 2 m of [0.0, 0.0, 0.0]"));
        let found = why(&m, BASE, Some([100.0, 200.0, 10.0]));
        assert!(found.starts_with("vehicle 0x40005, rows of 0x108 and 0x218 bytes; ints at d4 3, dc 3,"), "{found}");
    }

    #[test]
    fn the_gearbox_is_found_and_read() {
        let m = title(3, 0.5);
        let id = vehicle_id(&m, BASE, [100.0, 200.0, 10.0]).unwrap();
        assert_eq!(id, 0x4_0005, "ours, not the car touching it");
        assert_eq!(vehicle_id(&m, BASE, [101.4, 200.0, 10.0]), Some(0x4_0009), "the nearest");
        assert_eq!(vehicle_id(&m, BASE, [300.0, 200.0, 10.0]), None, "nothing stands there");
        assert_eq!(parts(&m, BASE, id), Some((BOX, ENGINE)));
        let g = gears(&m, BOX, ENGINE).unwrap();
        assert_eq!((g.engaged, g.wanted, g.highest, g.first), (3, 3, 6, 1));
        assert!((g.revs - 0.5).abs() < 1e-3);
        m.put(BOX + HIGHEST, &900i32.to_le_bytes());
        assert_eq!(gears(&m, BOX, ENGINE), None, "not a gearbox: nothing is read from it, or written");
    }

    #[test]
    fn sport_holds_a_gear_until_the_revs_reach_the_mark() {
        let g = |engaged, wanted, revs| Gears { engaged, wanted, highest: 6, first: 1, revs };
        assert!(holds(&g(3, 3, 0.4), 0.5), "half throttle: the mark is 60 %");
        assert!(!holds(&g(3, 3, 0.65), 0.5), "past the mark: the gearbox may shift up");
        assert!(holds(&g(3, 3, 0.8), 1.0) && !holds(&g(3, 3, 0.86), 1.0), "floored: 85 %");
        assert!(!holds(&g(3, 3, 0.4), 0.05), "coasting");
        assert!(!holds(&g(1, 1, 0.4), 0.5), "first gear: pulling away");
        assert!(!holds(&g(0, 0, 0.4), 0.5), "reverse");
        assert!(!holds(&g(3, 4, 0.4), 0.5), "a shift under way");
        assert!(!holds(&g(3, 3, 0.96), 1.0), "at the limiter");
        assert!(!holds(&g(3, 3, 0.15), 0.5), "near idle");
    }

    #[test]
    fn a_held_gear_is_written_and_the_titles_own_is_put_back() {
        let m = title(3, 0.4);
        let mut held = None;
        step(&m, BOX, ENGINE, true, 0.5, &mut held);
        assert_eq!((highest(&m), held), (3, Some((3, 6))), "held: the highest gear is the one engaged");
        step(&m, BOX, ENGINE, true, 0.5, &mut held);
        assert_eq!((highest(&m), held), (3, Some((3, 6))), "still held, and the title's own highest is remembered");
        m.put(ENGINE + SPIN, &(0.7 * 6000.0 * std::f32::consts::TAU / 60.0f32).to_le_bytes());
        step(&m, BOX, ENGINE, true, 0.5, &mut held);
        assert_eq!((highest(&m), held), (6, None), "past the mark: put back");

        step(&m, BOX, ENGINE, false, 0.5, &mut held);
        assert_eq!(highest(&m), 6, "not Sport: never touched");

        let m = title(3, 0.4);
        step(&m, BOX, ENGINE, true, 0.5, &mut held);
        step(&m, BOX, ENGINE, false, 0.5, &mut held);
        assert_eq!((highest(&m), held), (6, None), "Sport turned off: put back");

        step(&m, BOX, ENGINE, true, 0.5, &mut held);
        m.put(BOX + HIGHEST, &5i32.to_le_bytes()); // something else changed the row: it is not ours to put back
        step(&m, BOX, ENGINE, false, 0.5, &mut held);
        assert_eq!((highest(&m), held), (5, None));
    }
}

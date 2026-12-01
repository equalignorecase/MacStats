use crate::metrics::{Cpu, Load, Memory, Network, NetworkTracker, Platform, Swap};
use crate::processes::{ProcessCpu, ProcessMemory, Processes};
use std::collections::VecDeque;

const CAPACITY: usize = 902;

#[repr(C)]
#[derive(Clone, Copy)]
struct Point {
    time: f64,
    value: f64,
}

struct History(VecDeque<Point>);

impl History {
    fn new() -> Self {
        Self(VecDeque::with_capacity(CAPACITY))
    }

    fn mark_gap(&mut self) {
        if let Some(previous) = self.0.back().copied() {
            self.push(Point {
                time: previous.time,
                value: f64::NAN,
            });
        }
    }

    fn add(&mut self, time: f64, value: f64, gap: f64) {
        if self.0.back().is_some_and(|point| time - point.time > gap) {
            self.push(Point {
                time,
                value: f64::NAN,
            });
        }
        self.push(Point { time, value });
    }

    fn push(&mut self, point: Point) {
        if self.0.len() == CAPACITY {
            self.0.pop_front();
        }
        self.0.push_back(point);
    }

    fn copy_to(&self, out: *mut Point, capacity: usize) -> usize {
        let count = self.0.len().min(capacity);
        for (index, point) in self.0.iter().skip(self.0.len() - count).enumerate() {
            // SAFETY: count does not exceed capacity, and each output point is written once.
            unsafe { out.add(index).write(*point) };
        }
        count
    }
}

struct Engine {
    platform: Platform,
    cpu: Cpu,
    cores: Vec<Cpu>,
    values: Vec<f64>,
    network: NetworkTracker,
    cpu_history: History,
    memory_history: History,
    net_down_history: History,
    net_up_history: History,
    processes: Processes,
}

#[repr(C)]
struct Snapshot {
    cpu: Load,
    memory: Memory,
    swap: Swap,
    network: Network,
    loadavg: [f64; 3],
    chip: [u8; 64],
    logical: u32,
    physical: u32,
    cpu_valid: bool,
    memory_valid: bool,
    swap_valid: bool,
    network_valid: bool,
    loadavg_valid: bool,
}

#[unsafe(no_mangle)]
extern "C" fn ms_create() -> *mut Engine {
    Box::into_raw(Box::new(Engine {
        platform: Platform::new(),
        cpu: Cpu::default(),
        cores: Vec::new(),
        values: Vec::new(),
        network: NetworkTracker::default(),
        cpu_history: History::new(),
        memory_history: History::new(),
        net_down_history: History::new(),
        net_up_history: History::new(),
        processes: Processes::default(),
    }))
}

#[unsafe(no_mangle)]
unsafe extern "C" fn ms_destroy(engine: *mut Engine) {
    // SAFETY: The AppKit delegate calls once with its live ms_create pointer.
    drop(unsafe { Box::from_raw(engine) });
}

#[unsafe(no_mangle)]
unsafe extern "C" fn ms_reset(engine: *mut Engine) {
    // SAFETY: All bridge calls are serialized on the main thread and the delegate owns engine.
    let engine = unsafe { &mut *engine };
    engine.cpu = Cpu::default();
    engine.cores.clear();
    engine.values.clear();
    engine.network.reset();
    engine.processes.reset_cpu();
    engine.cpu_history.mark_gap();
    engine.memory_history.mark_gap();
    engine.net_down_history.mark_gap();
    engine.net_up_history.mark_gap();
}

#[allow(clippy::too_many_arguments)]
#[unsafe(no_mangle)]
unsafe extern "C" fn ms_sample(
    engine: *mut Engine,
    cpu: bool,
    memory: bool,
    network: bool,
    cores: bool,
    swap: bool,
    cpu_history: bool,
    memory_history: bool,
    network_history: bool,
    time: f64,
    gap: f64,
    out: *mut Snapshot,
) {
    // SAFETY: The bridge supplies its live engine and an exclusive stack output.
    let engine = unsafe { &mut *engine };
    let mut snapshot = Snapshot {
        // SAFETY: Snapshot consists entirely of numbers, byte arrays, and booleans with valid zero representations.
        ..unsafe { std::mem::zeroed() }
    };
    snapshot.chip = engine.platform.chip;
    if cpu {
        snapshot.logical = engine.platform.logical.unwrap_or(0);
        snapshot.physical = engine.platform.physical.unwrap_or(0);
        if let Some(load) = engine
            .platform
            .aggregate()
            .and_then(|ticks| engine.cpu.sample(ticks))
        {
            snapshot.cpu = load;
            snapshot.cpu_valid = true;
        }
        if let Some(avg) = engine.platform.loadavg() {
            snapshot.loadavg = avg;
            snapshot.loadavg_valid = true;
        }
    } else {
        engine.cpu = Cpu::default();
    }
    engine.values.clear();
    if cpu
        && cores
        && let Some(buffer) = engine.platform.cores()
    {
        let ticks = buffer.ticks();
        if engine.cores.len() != ticks.len() {
            engine.cores.clear();
            engine.cores.resize_with(ticks.len(), Cpu::default);
        }
        engine.values.extend(
            engine
                .cores
                .iter_mut()
                .zip(ticks)
                .map(|(cpu, &ticks)| cpu.sample(ticks).map_or(f64::NAN, |value| value.busy)),
        );
    } else {
        engine.cores.clear();
    }
    if memory && let Some(value) = engine.platform.memory() {
        snapshot.memory = value;
        snapshot.memory_valid = true;
    }
    if memory
        && swap
        && let Some(value) = engine.platform.swap()
    {
        snapshot.swap = value;
        snapshot.swap_valid = true;
    }
    if network {
        if let Some(value) = engine.network.sample(time) {
            snapshot.network = value;
            snapshot.network_valid = true;
        }
    } else {
        engine.network.reset();
    }
    if cpu && cpu_history {
        let value = if snapshot.cpu_valid {
            snapshot.cpu.busy
        } else {
            f64::NAN
        };
        engine.cpu_history.add(time, value, gap);
    } else {
        engine.cpu_history.0.clear();
    }
    if memory && memory_history {
        let value = if snapshot.memory_valid {
            100.0 * snapshot.memory.used as f64 / snapshot.memory.total as f64
        } else {
            f64::NAN
        };
        engine.memory_history.add(time, value, gap);
    } else {
        engine.memory_history.0.clear();
    }
    if network && network_history {
        let (down, up) = if snapshot.network_valid {
            (snapshot.network.down_bps, snapshot.network.up_bps)
        } else {
            (f64::NAN, f64::NAN)
        };
        engine.net_down_history.add(time, down, gap);
        engine.net_up_history.add(time, up, gap);
    } else {
        engine.net_down_history.0.clear();
        engine.net_up_history.0.clear();
    }
    // SAFETY: The C caller supplied an aligned, writable Snapshot.
    unsafe { out.write(snapshot) };
}

#[unsafe(no_mangle)]
unsafe extern "C" fn ms_cores(engine: *mut Engine, values: *mut *const f64) -> usize {
    // SAFETY: The bridge supplies live pointers and consumes the borrowed array before the next sample.
    let engine = unsafe { &*engine };
    unsafe { values.write(engine.values.as_ptr()) };
    engine.values.len()
}

#[unsafe(no_mangle)]
unsafe extern "C" fn ms_processes(engine: *mut Engine, out: *mut *const ProcessMemory) -> usize {
    // SAFETY: AppKit owns the engine and samples and reads the borrowed rows on the main thread.
    let rows = unsafe { &mut *engine }.processes.sample();
    // SAFETY: AppKit supplies a writable pointer and reads the rows until the next process sample.
    unsafe { out.write(rows.as_ptr()) };
    rows.len()
}

#[unsafe(no_mangle)]
unsafe extern "C" fn ms_cpu_processes(
    engine: *mut Engine,
    time: f64,
    out: *mut *const ProcessCpu,
) -> usize {
    // SAFETY: AppKit owns the engine and samples and reads the borrowed rows on the main thread.
    let rows = unsafe { &mut *engine }.processes.sample_cpu(time);
    // SAFETY: AppKit supplies a writable pointer and reads the rows until the next process sample.
    unsafe { out.write(rows.as_ptr()) };
    rows.len()
}

#[unsafe(no_mangle)]
unsafe extern "C" fn ms_reset_cpu_processes(engine: *mut Engine) {
    // SAFETY: AppKit owns the engine on the main thread.
    unsafe { &mut *engine }.processes.reset_cpu();
}

#[unsafe(no_mangle)]
unsafe extern "C" fn ms_history(
    engine: *mut Engine,
    cpu: bool,
    out: *mut Point,
    capacity: usize,
) -> usize {
    // SAFETY: The bridge supplies a live engine and capacity writable points.
    let engine = unsafe { &*engine };
    let history = if cpu {
        &engine.cpu_history
    } else {
        &engine.memory_history
    };
    history.copy_to(out, capacity)
}

#[unsafe(no_mangle)]
unsafe extern "C" fn ms_net_history(
    engine: *mut Engine,
    down: bool,
    out: *mut Point,
    capacity: usize,
) -> usize {
    // SAFETY: The bridge supplies a live engine and capacity writable points.
    let engine = unsafe { &*engine };
    let history = if down {
        &engine.net_down_history
    } else {
        &engine.net_up_history
    };
    history.copy_to(out, capacity)
}

#[unsafe(no_mangle)]
extern "C" fn ms_interval(
    selection: usize,
    adaptive: bool,
    open: bool,
    low_power: bool,
    inactive: bool,
) -> f64 {
    let base = [1.0_f64, 2.0, 3.0, 5.0, 10.0]
        .get(selection)
        .copied()
        .unwrap_or(2.0);
    if !adaptive {
        return base;
    }
    let interval = if open { 1.0 } else { base };
    let minimum = if inactive {
        10.0
    } else if low_power {
        5.0
    } else {
        1.0
    };
    interval.max(minimum)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adaptive_interval_respects_visibility_power_and_session() {
        assert_eq!(ms_interval(1, true, false, false, false), 2.0);
        assert_eq!(ms_interval(1, true, true, false, false), 1.0);
        assert_eq!(ms_interval(1, true, true, true, false), 5.0);
        assert_eq!(ms_interval(1, true, true, false, true), 10.0);
        assert_eq!(ms_interval(2, false, true, true, true), 3.0);
        assert_eq!(ms_interval(99, false, false, false, false), 2.0);
    }

    #[test]
    fn sampling_stops_for_disabled_modules_and_resets_after_sleep() {
        let engine = ms_create();
        let mut snapshot = std::mem::MaybeUninit::<Snapshot>::uninit();
        // SAFETY: The test owns the engine and supplies aligned outputs on one thread.
        unsafe {
            ms_sample(
                engine,
                true,
                true,
                true,
                true,
                true,
                true,
                true,
                true,
                1.0,
                3.0,
                snapshot.as_mut_ptr(),
            );
            let first = snapshot.assume_init_read();
            assert!(!first.cpu_valid);
            assert!(first.memory_valid);
            assert!(first.logical > 0);
            let mut values = std::ptr::null();
            assert!(ms_cores(engine, &mut values) > 0);
            ms_reset(engine);
            let mut points = [Point {
                time: 0.0,
                value: 0.0,
            }; 2];
            assert_eq!(ms_history(engine, false, points.as_mut_ptr(), 2), 2);
            assert!(points[1].value.is_nan());
            ms_sample(
                engine,
                false,
                false,
                false,
                true,
                true,
                true,
                true,
                true,
                2.0,
                3.0,
                snapshot.as_mut_ptr(),
            );
            let disabled = snapshot.assume_init_read();
            assert!(
                !disabled.cpu_valid
                    && !disabled.memory_valid
                    && !disabled.swap_valid
                    && !disabled.network_valid
            );
            assert_eq!(ms_cores(engine, &mut values), 0);
            assert_eq!(ms_history(engine, false, points.as_mut_ptr(), 2), 0);
            assert_eq!(ms_net_history(engine, true, points.as_mut_ptr(), 2), 0);
            ms_destroy(engine);
        }
    }

    #[test]
    fn history_is_bounded_and_records_gaps() {
        let mut history = History::new();
        for tick in 0..1000 {
            history.add(f64::from(tick), 10.0, 2.0);
        }
        history.add(1010.0, 20.0, 2.0);
        assert_eq!(history.0.len(), CAPACITY);
        assert!(history.0[CAPACITY - 2].value.is_nan());
        assert_eq!(history.0[CAPACITY - 1].time, 1010.0);
    }
}

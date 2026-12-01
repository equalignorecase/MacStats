#![allow(deprecated)] // libc's Mach declarations mirror the macOS SDK.
use libc::{
    RUSAGE_INFO_V0, c_int, mach_timebase_info, mach_timebase_info_data_t, proc_listallpids,
    proc_name, proc_pid_rusage, rusage_info_v0,
};
use std::collections::HashMap;
use std::{mem::MaybeUninit, ptr::null_mut};

const NAME_SIZE: usize = 64;

#[repr(C)]
pub struct ProcessMemory {
    pub bytes: u64,
    pub pid: c_int,
    name: [u8; NAME_SIZE],
}

#[repr(C)]
pub struct ProcessCpu {
    pub percent: f64,
    pub pid: c_int,
    name: [u8; NAME_SIZE],
}

#[derive(Default)]
pub struct Processes {
    pids: Vec<c_int>,
    rows: Vec<ProcessMemory>,
    cpu_rows: Vec<ProcessCpu>,
    prev_cpu: HashMap<c_int, u64>,
    prev_cpu_time: Option<f64>,
    timebase: Option<(u64, u64)>,
}

impl Processes {
    fn fill_pids(&mut self) -> usize {
        // SAFETY: A null buffer asks libproc for the estimated PID count.
        let estimate = unsafe { proc_listallpids(null_mut(), 0) };
        if estimate <= 0 {
            return 0;
        }
        let mut capacity = estimate as usize + 32;
        loop {
            let Ok(bytes) = c_int::try_from(capacity * size_of::<c_int>()) else {
                return 0;
            };
            self.pids.resize(capacity, 0);
            // SAFETY: The buffer has exactly bytes writable bytes for PID integers.
            let count = unsafe { proc_listallpids(self.pids.as_mut_ptr().cast(), bytes) };
            if count <= 0 {
                return 0;
            }
            if (count as usize) < capacity {
                return count as usize;
            }
            capacity *= 2;
        }
    }

    pub fn sample(&mut self) -> &[ProcessMemory] {
        self.rows.clear();
        let count = self.fill_pids();
        if count == 0 {
            return &self.rows;
        }
        self.rows.extend(
            self.pids[..count]
                .iter()
                .copied()
                .filter(|&pid| pid > 0)
                .filter_map(read_process),
        );
        self.rows
            .sort_unstable_by_key(|row| (std::cmp::Reverse(row.bytes), row.pid));
        &self.rows
    }

    pub fn reset_cpu(&mut self) {
        self.prev_cpu.clear();
        self.prev_cpu_time = None;
        self.cpu_rows.clear();
    }

    pub fn sample_cpu(&mut self, time: f64) -> &[ProcessCpu] {
        self.cpu_rows.clear();
        let count = self.fill_pids();
        if count == 0 {
            return &self.cpu_rows;
        }

        let (numer, denom) = *self.timebase.get_or_insert_with(|| {
            let mut info = mach_timebase_info_data_t { numer: 1, denom: 1 };
            // SAFETY: mach_timebase_info writes to the valid struct pointer.
            unsafe { mach_timebase_info(&mut info) };
            (u64::from(info.numer.max(1)), u64::from(info.denom.max(1)))
        });

        let dt = self.prev_cpu_time.replace(time).map(|old| time - old);
        let mut next_map = HashMap::with_capacity(count);

        for i in 0..count {
            let pid = self.pids[i];
            if pid <= 0 {
                continue;
            }
            let Some(ticks) = read_cpu_ticks(pid) else {
                continue;
            };
            if let (Some(&old_ticks), Some(elapsed)) = (self.prev_cpu.get(&pid), dt)
                && elapsed > 0.05
                && ticks >= old_ticks
            {
                let delta_ticks = ticks - old_ticks;
                let delta_ns = u128::from(delta_ticks) * u128::from(numer) / u128::from(denom);
                let pct = 100.0 * (delta_ns as f64 / 1_000_000_000.0) / elapsed;
                if pct >= 0.05 {
                    let name = read_name(pid);
                    self.cpu_rows.push(ProcessCpu {
                        percent: pct,
                        pid,
                        name,
                    });
                }
            }
            next_map.insert(pid, ticks);
        }

        self.prev_cpu = next_map;
        self.cpu_rows.sort_unstable_by(|a, b| {
            b.percent
                .total_cmp(&a.percent)
                .then_with(|| a.pid.cmp(&b.pid))
        });
        &self.cpu_rows
    }
}

fn read_name(pid: c_int) -> [u8; NAME_SIZE] {
    let mut name = [0; NAME_SIZE];
    // SAFETY: name is writable and the supplied byte count leaves room for a NUL.
    if unsafe { proc_name(pid, name.as_mut_ptr().cast(), (NAME_SIZE - 1) as u32) } <= 0 {
        name[0] = 0;
    }
    name
}

fn read_cpu_ticks(pid: c_int) -> Option<u64> {
    let mut usage = MaybeUninit::<rusage_info_v0>::uninit();
    // SAFETY: V0 writes the SDK's rusage_info_v0 to the supplied aligned buffer.
    if unsafe { proc_pid_rusage(pid, RUSAGE_INFO_V0, usage.as_mut_ptr().cast()) } != 0 {
        return None;
    }
    // SAFETY: A successful libproc call initialized the V0 structure.
    let u = unsafe { usage.assume_init() };
    Some(u.ri_user_time.saturating_add(u.ri_system_time))
}

fn read_process(pid: c_int) -> Option<ProcessMemory> {
    let mut usage = MaybeUninit::<rusage_info_v0>::uninit();
    // SAFETY: V0 writes the SDK's rusage_info_v0 to the supplied aligned buffer.
    if unsafe { proc_pid_rusage(pid, RUSAGE_INFO_V0, usage.as_mut_ptr().cast()) } != 0 {
        return None;
    }
    // SAFETY: A successful libproc call initialized the V0 structure.
    let bytes = unsafe { usage.assume_init() }.ri_phys_footprint;
    let name = read_name(pid);
    Some(ProcessMemory { bytes, pid, name })
}

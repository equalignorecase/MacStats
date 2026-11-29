use libc::{RUSAGE_INFO_V0, c_int, proc_listallpids, proc_name, proc_pid_rusage, rusage_info_v0};
use std::{mem::MaybeUninit, ptr::null_mut};

const NAME_SIZE: usize = 64;

#[repr(C)]
pub struct ProcessMemory {
    pub bytes: u64,
    pub pid: c_int,
    name: [u8; NAME_SIZE],
}

#[derive(Default)]
pub struct Processes {
    pids: Vec<c_int>,
    rows: Vec<ProcessMemory>,
}

impl Processes {
    pub fn sample(&mut self) -> &[ProcessMemory] {
        self.rows.clear();
        // SAFETY: A null buffer asks libproc for the estimated PID count.
        let estimate = unsafe { proc_listallpids(null_mut(), 0) };
        if estimate <= 0 {
            return &self.rows;
        }

        let mut capacity = estimate as usize + 32;
        // Leave room for processes that appear between the count and the fill.
        let count = loop {
            let Ok(bytes) = c_int::try_from(capacity * size_of::<c_int>()) else {
                return &self.rows;
            };
            self.pids.resize(capacity, 0);
            // SAFETY: The buffer has exactly bytes writable bytes for PID integers.
            let count = unsafe { proc_listallpids(self.pids.as_mut_ptr().cast(), bytes) };
            if count <= 0 {
                return &self.rows;
            }
            if (count as usize) < capacity {
                break count as usize;
            }
            capacity *= 2;
        };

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
}

fn read_process(pid: c_int) -> Option<ProcessMemory> {
    let mut usage = MaybeUninit::<rusage_info_v0>::uninit();
    // SAFETY: V0 writes the SDK's rusage_info_v0 to the supplied aligned buffer.
    if unsafe { proc_pid_rusage(pid, RUSAGE_INFO_V0, usage.as_mut_ptr().cast()) } != 0 {
        return None;
    }
    // SAFETY: A successful libproc call initialized the V0 structure.
    let bytes = unsafe { usage.assume_init() }.ri_phys_footprint;
    let mut name = [0; NAME_SIZE];
    // SAFETY: name is writable and the supplied byte count leaves room for a NUL.
    if unsafe { proc_name(pid, name.as_mut_ptr().cast(), (NAME_SIZE - 1) as u32) } <= 0 {
        name[0] = 0;
    }
    Some(ProcessMemory { bytes, pid, name })
}

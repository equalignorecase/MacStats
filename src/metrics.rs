#![allow(deprecated)] // libc's Mach declarations mirror the macOS SDK.
use libc::*;
use std::mem::{offset_of, size_of};

unsafe extern "C" {
    fn mach_port_deallocate(task: mach_port_t, name: mach_port_t) -> kern_return_t;
}

#[derive(Default)]
pub struct Cpu(Option<[u32; 4]>);

#[derive(Clone, Copy)]
#[repr(C)]
pub struct Load {
    pub busy: f64,
    pub user: f64,
    pub system: f64,
    pub idle: f64,
}

impl Cpu {
    pub fn sample(&mut self, ticks: [u32; 4]) -> Option<Load> {
        let old = self.0.replace(ticks)?;
        let mut delta = [0; 4];
        for i in 0..4 {
            delta[i] = ticks[i].wrapping_sub(old[i]);
            // A displacement over half the counter range is treated as a reset.
            if delta[i] > i32::MAX as u32 {
                return None;
            }
        }
        let [user, system, idle, nice] = delta.map(f64::from);
        let total = user + system + idle + nice;
        (total > 0.0).then(|| Load {
            busy: 100.0 * (user + system + nice) / total,
            user: 100.0 * (user + nice) / total,
            system: 100.0 * system / total,
            idle: 100.0 * idle / total,
        })
    }
}

#[repr(C)]
pub struct Memory {
    pub total: u64,
    pub used: u64,
    pub free: u64,
    pub wired: u64,
    pub compressed: u64,
    pub purgeable: u64,
    pub anonymous: u64,
    pub file_backed: u64,
}

impl Memory {
    pub fn from_pages(total: u64, page: u64, pages: [u32; 6]) -> Option<Self> {
        let [free, speculative, wired, compressed, purgeable, anonymous] = pages.map(u64::from);
        let used = (wired + compressed + anonymous.saturating_sub(purgeable)).checked_mul(page)?;
        if total == 0 || page == 0 || used > total {
            return None;
        }
        Some(Self {
            total,
            used,
            free: free.checked_sub(speculative)?.checked_mul(page)?,
            wired: wired.checked_mul(page)?,
            compressed: compressed.checked_mul(page)?,
            purgeable: purgeable.checked_mul(page)?,
            anonymous: anonymous.checked_mul(page)?,
            file_backed: 0,
        })
    }
}

pub struct Platform {
    host: mach_port_t,
    total: Option<u64>,
    page: Option<u64>,
    pub logical: Option<u32>,
    pub physical: Option<u32>,
}

#[repr(C)]
pub struct Swap {
    pub total: u64,
    pub used: u64,
    pub available: u64,
}

// SAFETY: Each caller supplies the SDK's integer-only representation for its key.
unsafe fn read_sysctl<T>(name: &std::ffi::CStr) -> Option<T> {
    let mut value = std::mem::MaybeUninit::<T>::uninit();
    let mut length = size_of::<T>();
    // SAFETY: The writable buffer has exactly length bytes and this is a read-only sysctl.
    let code = unsafe {
        sysctlbyname(
            name.as_ptr(),
            value.as_mut_ptr().cast(),
            &mut length,
            std::ptr::null_mut(),
            0,
        )
    };
    // SAFETY: Successful exact-size calls populated the SDK representation.
    (code == 0 && length == size_of::<T>()).then(|| unsafe { value.assume_init() })
}

impl Platform {
    pub fn new() -> Self {
        // SAFETY: No pointer arguments. The returned host send right is owned by Platform.
        let host = unsafe { mach_host_self() };
        // SAFETY: These keys return the SDK integer types used below.
        unsafe {
            Self {
                host,
                total: read_sysctl(c"hw.memsize"),
                page: read_sysctl::<u32>(c"hw.pagesize").map(u64::from),
                logical: read_sysctl(c"hw.logicalcpu"),
                physical: read_sysctl(c"hw.physicalcpu"),
            }
        }
    }

    pub fn aggregate(&self) -> Option<[u32; 4]> {
        let mut ticks = [0u32; 4];
        let mut count = HOST_CPU_LOAD_INFO_COUNT;
        // SAFETY: ticks is aligned and has space for all four SDK counters.
        let code = unsafe {
            host_statistics(
                self.host,
                HOST_CPU_LOAD_INFO,
                ticks.as_mut_ptr().cast(),
                &mut count,
            )
        };
        (code == KERN_SUCCESS && count == HOST_CPU_LOAD_INFO_COUNT).then_some(ticks)
    }

    pub fn cores(&self) -> Option<CoreBuffer> {
        let (mut cores, mut count, mut pointer) = (0, 0, std::ptr::null_mut());
        // SAFETY: All output pointers refer to live locals of the SDK types.
        let code = unsafe {
            host_processor_info(
                self.host,
                PROCESSOR_CPU_LOAD_INFO,
                &mut cores,
                &mut pointer,
                &mut count,
            )
        };
        if code != KERN_SUCCESS || pointer.is_null() {
            return None;
        }
        let buffer = CoreBuffer {
            pointer: pointer.cast(),
            count: count as usize,
        };
        (cores > 0 && cores.checked_mul(4) == Some(count)).then_some(buffer)
    }

    pub fn memory(&self) -> Option<Memory> {
        let (total, page) = (self.total?, self.page?);
        // SAFETY: The SDK structure contains only integers, for which zero is valid.
        let mut raw: vm_statistics64 = unsafe { std::mem::zeroed() };
        // Request the revision-one prefix that contains every field we use.
        const WORDS: u32 =
            (offset_of!(vm_statistics64, swapped_count) / size_of::<integer_t>()) as u32;
        let mut count = WORDS;
        // SAFETY: The SDK structure is writable and accommodates the supplied capacity.
        let code = unsafe {
            host_statistics64(
                self.host,
                HOST_VM_INFO64,
                (&mut raw as *mut vm_statistics64).cast(),
                &mut count,
            )
        };
        if code != KERN_SUCCESS || count != WORDS {
            return None;
        }
        let mut memory = Memory::from_pages(
            total,
            page,
            [
                raw.free_count,
                raw.speculative_count,
                raw.wire_count,
                raw.compressor_page_count,
                raw.purgeable_count,
                raw.internal_page_count,
            ],
        )?;
        memory.file_backed = u64::from(raw.external_page_count).checked_mul(page)?;
        Some(memory)
    }

    pub fn swap(&self) -> Option<Swap> {
        // SAFETY: xsw_usage is the SDK representation returned by vm.swapusage.
        let raw: xsw_usage = unsafe { read_sysctl(c"vm.swapusage") }?;
        (raw.xsu_used <= raw.xsu_total && raw.xsu_avail <= raw.xsu_total).then_some(Swap {
            total: raw.xsu_total,
            used: raw.xsu_used,
            available: raw.xsu_avail,
        })
    }
}

impl Drop for Platform {
    fn drop(&mut self) {
        // SAFETY: Platform owns this send right in the current task.
        let result = unsafe { mach_port_deallocate(mach_task_self(), self.host) };
        if result != KERN_SUCCESS {
            eprintln!("Macstats could not release its host port ({result})");
        }
    }
}

pub struct CoreBuffer {
    pointer: *mut [u32; 4],
    count: usize,
}

impl CoreBuffer {
    pub fn ticks(&self) -> &[[u32; 4]] {
        // SAFETY: A successful Mach reply owns an aligned array of count integers.
        // The constructor checked divisibility and the slice cannot outlive the guard.
        unsafe { std::slice::from_raw_parts(self.pointer, self.count / 4) }
    }
}

impl Drop for CoreBuffer {
    fn drop(&mut self) {
        // SAFETY: This is the address and byte length of the out-of-line Mach reply.
        let result = unsafe {
            vm_deallocate(
                mach_task_self(),
                self.pointer as usize,
                self.count * size_of::<u32>(),
            )
        };
        if result != KERN_SUCCESS {
            eprintln!("Macstats could not release a processor sample ({result})");
        }
    }
}

#![allow(deprecated)] // libc's Mach declarations mirror the macOS SDK.
use libc::*;
use std::collections::HashMap;
use std::ffi::CStr;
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

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Network {
    pub down_bps: f64,
    pub up_bps: f64,
    pub total_down: u64,
    pub total_up: u64,
    pub interface: [u8; 16],
    pub local_ip: [u8; 46],
}

impl Default for Network {
    fn default() -> Self {
        Self {
            down_bps: 0.0,
            up_bps: 0.0,
            total_down: 0,
            total_up: 0,
            interface: [0; 16],
            local_ip: [0; 46],
        }
    }
}

#[derive(Default)]
pub struct NetworkTracker {
    prev: HashMap<String, (u32, u32)>,
    prev_time: Option<f64>,
    total_down: u64,
    total_up: u64,
}

impl NetworkTracker {
    pub fn reset(&mut self) {
        self.prev.clear();
        self.prev_time = None;
    }

    pub fn sample(&mut self, time: f64) -> Option<Network> {
        let mut addrs: *mut ifaddrs = std::ptr::null_mut();
        // SAFETY: getifaddrs allocates a linked list of interface addresses owned until freeifaddrs.
        if unsafe { getifaddrs(&mut addrs) } != 0 || addrs.is_null() {
            return None;
        }

        let mut counters: Vec<(String, u32, u32)> = Vec::new();
        let mut active_iface = String::new();
        let mut active_ip = String::new();

        let mut cur = addrs;
        while !cur.is_null() {
            // SAFETY: cur is a valid node in the getifaddrs list.
            let ifa = unsafe { &*cur };
            cur = ifa.ifa_next;
            let flags = ifa.ifa_flags as i32;
            if (flags & IFF_UP) == 0 || (flags & IFF_LOOPBACK) != 0 || ifa.ifa_addr.is_null() {
                continue;
            }
            if ifa.ifa_name.is_null() {
                continue;
            }
            // SAFETY: ifa_name is a NUL-terminated C string.
            let Ok(name) = unsafe { CStr::from_ptr(ifa.ifa_name) }.to_str() else {
                continue;
            };
            // Track primary network interfaces (en* = Wi-Fi/Ethernet)
            if !name.starts_with("en") {
                continue;
            }
            // SAFETY: ifa_addr is non-null.
            let family = i32::from(unsafe { (*ifa.ifa_addr).sa_family });
            if family == AF_LINK && !ifa.ifa_data.is_null() {
                // SAFETY: On macOS AF_LINK nodes carry if_data in ifa_data.
                let data = unsafe { &*(ifa.ifa_data as *const if_data) };
                counters.push((name.to_string(), data.ifi_ibytes, data.ifi_obytes));
            } else if family == AF_INET && active_ip.is_empty() {
                // SAFETY: AF_INET addresses are sockaddr_in.
                let sin = unsafe { &*(ifa.ifa_addr as *const sockaddr_in) };
                let addr = std::net::Ipv4Addr::from(u32::from_be(sin.sin_addr.s_addr));
                let ip = addr.to_string();
                if !ip.starts_with("169.254.") {
                    active_iface = name.to_string();
                    active_ip = ip;
                }
            }
        }
        // SAFETY: Free the list allocated by getifaddrs.
        unsafe { freeifaddrs(addrs) };

        let mut delta_rx: u64 = 0;
        let mut delta_tx: u64 = 0;
        let has_baseline = self.prev_time.is_some();

        for (name, rx, tx) in counters {
            if let Some(&(old_rx, old_tx)) = self.prev.get(&name) {
                delta_rx = delta_rx.saturating_add(u64::from(rx.wrapping_sub(old_rx)));
                delta_tx = delta_tx.saturating_add(u64::from(tx.wrapping_sub(old_tx)));
            }
            self.prev.insert(name, (rx, tx));
        }

        let dt = self.prev_time.replace(time).map(|old| time - old);
        let (down_bps, up_bps) = match (has_baseline, dt) {
            (true, Some(elapsed)) if elapsed > 0.05 => {
                self.total_down = self.total_down.saturating_add(delta_rx);
                self.total_up = self.total_up.saturating_add(delta_tx);
                (delta_rx as f64 / elapsed, delta_tx as f64 / elapsed)
            }
            _ => (0.0, 0.0),
        };

        let mut net = Network {
            down_bps,
            up_bps,
            total_down: self.total_down,
            total_up: self.total_up,
            interface: [0; 16],
            local_ip: [0; 46],
        };
        copy_cstr(&active_iface, &mut net.interface);
        copy_cstr(&active_ip, &mut net.local_ip);
        Some(net)
    }
}

fn copy_cstr(src: &str, dst: &mut [u8]) {
    if dst.is_empty() {
        return;
    }
    let bytes = src.as_bytes();
    let len = bytes.len().min(dst.len() - 1);
    dst[..len].copy_from_slice(&bytes[..len]);
    dst[len] = 0;
}

pub struct Platform {
    host: mach_port_t,
    total: Option<u64>,
    page: Option<u64>,
    pub logical: Option<u32>,
    pub physical: Option<u32>,
    pub chip: [u8; 64],
}

#[repr(C)]
pub struct Swap {
    pub total: u64,
    pub used: u64,
    pub available: u64,
}

// SAFETY: Each caller supplies the SDK's integer-only representation for its key.
unsafe fn read_sysctl<T>(name: &CStr) -> Option<T> {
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

fn read_sysctl_string(name: &CStr, out: &mut [u8]) {
    let mut length = out.len().saturating_sub(1);
    if length == 0 {
        return;
    }
    // SAFETY: out is writable for length bytes and sysctlbyname is read-only.
    let code = unsafe {
        sysctlbyname(
            name.as_ptr(),
            out.as_mut_ptr().cast(),
            &mut length,
            std::ptr::null_mut(),
            0,
        )
    };
    if code == 0 && length < out.len() {
        out[length] = 0;
    } else {
        out[0] = 0;
    }
}

impl Platform {
    pub fn new() -> Self {
        // SAFETY: No pointer arguments. The returned host send right is owned by Platform.
        let host = unsafe { mach_host_self() };
        let mut chip = [0u8; 64];
        read_sysctl_string(c"machdep.cpu.brand_string", &mut chip);
        // SAFETY: These keys return the SDK integer types used below.
        unsafe {
            Self {
                host,
                total: read_sysctl(c"hw.memsize"),
                page: read_sysctl::<u32>(c"hw.pagesize").map(u64::from),
                logical: read_sysctl(c"hw.logicalcpu"),
                physical: read_sysctl(c"hw.physicalcpu"),
                chip,
            }
        }
    }

    pub fn loadavg(&self) -> Option<[f64; 3]> {
        let mut avg = [0.0_f64; 3];
        // SAFETY: avg has space for 3 doubles.
        let count = unsafe { getloadavg(avg.as_mut_ptr(), 3) };
        (count == 3).then_some(avg)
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

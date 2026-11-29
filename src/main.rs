mod engine;
mod metrics;
mod processes;

unsafe extern "C" {
    fn ms_install();
}

fn main() {
    let Some(main_thread) = objc2::MainThreadMarker::new() else {
        return;
    };
    objc2::rc::autoreleasepool(|_| {
        let app = objc2_app_kit::NSApplication::sharedApplication(main_thread);
        // SAFETY: AppKit has been initialized and this call runs on the main thread.
        unsafe { ms_install() };
        app.run();
    });
}

#[cfg(test)]
mod tests {
    use super::metrics::{Cpu, Memory, Platform};

    #[test]
    fn cpu_requires_a_baseline_and_handles_wrap_and_reset() {
        let mut cpu = Cpu::default();
        assert!(cpu.sample([u32::MAX - 1, 2, 8, 0]).is_none());
        let load = cpu.sample([1, 3, 12, 0]).unwrap();
        assert_eq!(load.busy, 50.0);
        assert_eq!(load.idle, 50.0);
        assert!(cpu.sample([0, 0, 0, 0]).is_none());
        assert!(cpu.sample([0, 0, 0, 0]).is_none());
    }

    #[test]
    fn memory_uses_native_page_size_and_excludes_speculation_from_free() {
        let memory = Memory::from_pages(1 << 30, 16384, [10, 2, 3, 4, 5, 20]).unwrap();
        assert_eq!(memory.free, 8 * 16384);
        assert_eq!(memory.used, (3 + 4 + 20 - 5) * 16384);
    }

    #[test]
    fn live_kernel_metrics_have_valid_shapes() {
        let platform = Platform::new();
        assert!(platform.aggregate().is_some());
        assert!(!platform.cores().unwrap().ticks().is_empty());
        let memory = platform.memory().unwrap();
        assert!(memory.used <= memory.total);
        assert!(platform.logical.unwrap() > 0);
    }
}

#[cfg(test)]
#[test]
fn live_process_memory_includes_self_and_is_sorted() {
    let mut processes = processes::Processes::default();
    let rows = processes.sample();
    let own_pid = std::process::id() as i32;
    assert!(rows.iter().any(|row| row.pid == own_pid && row.bytes > 0));
    assert!(rows.windows(2).all(|rows| rows[0].bytes >= rows[1].bytes));
}

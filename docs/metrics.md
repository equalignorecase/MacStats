# Metric definitions

## CPU

The menu bar uses `host_statistics(HOST_CPU_LOAD_INFO)`. Logical-core details use `host_processor_info(PROCESSOR_CPU_LOAD_INFO)`. Each series needs two valid samples. Percentage divides the delta of user, system, and nice counters by the delta of all four states. The user breakdown includes nice time. An em dash represents a missing overall reading. A missing core reading leaves its bar blank.

Counter arithmetic is modulo 2³². A wrapped delta above half the counter range is rejected as a likely reset. A reset that lands within that range cannot always be distinguished from a genuine wrap. Zero-delta samples are unavailable. Sleep resets CPU baselines. Logical and physical counts come from `hw.logicalcpu` and `hw.physicalcpu`.

## Memory

| Display | Definition |
| --- | --- |
| Total | `hw.memsize` |
| Used | Wired + physical compressor pages + max(anonymous − purgeable, 0) |
| Percentage | Used divided by total |
| Free | `free_count − speculative_count` |
| Wired | `wire_count` |
| Compressed | Physical pages occupied by the compressor, `compressor_page_count` |
| Anonymous | Pageable anonymous pages, `internal_page_count` |
| File-backed | `external_page_count`, a broad file-backed category that can include reclaimable pages |
| Purgeable | `purgeable_count` |
| Swap | `vm.swapusage` allocated, used, and available byte counts |

Page counts come from `host_statistics64(HOST_VM_INFO64)` and are converted using `hw.pagesize`. The XNU free counter includes speculative pages. The breakdown contains overlapping categories and is unsuitable as a stacked total. The used formula is a working-set estimate. Exact Activity Monitor accounting and separate App Memory are unavailable in this build.

Pressure reflects the most recent native dispatch memory-pressure event. It starts as Unknown and returns to Unknown after monitoring is suspended. Coalesced events are shown with the most severe delivered state. Swap is sampled when its detail is visible, at most every ten seconds after opening.

References are the SDK headers and [Apple XNU VM counters](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/vm_statistics.h).


## Process memory

The Memory popover lists readable processes by physical footprint, largest first.
Each row shows the process name, PID, and the footprint reported by
`proc_pid_rusage` in MiB or GiB. Processes that exit during collection or whose
footprint is unavailable are omitted. Process sampling runs on the visible
popover's refresh schedule and stops when it closes or Memory is disabled.

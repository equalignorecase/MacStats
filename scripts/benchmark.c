#include <libproc.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc != 4) return 2;
    int pid = atoi(argv[1]), duration = atoi(argv[2]), interval = atoi(argv[3]);
    if (pid <= 1 || duration <= 0 || interval <= 0 || duration % interval) return 2;
    mach_timebase_info_data_t base;
    if (mach_timebase_info(&base) != 0) return 1;
    puts("elapsed_seconds,physical_bytes,cpu_percent,wakeups_delta");
    fflush(stdout);
    struct rusage_info_v4 previous = {0};
    uint64_t start = mach_absolute_time(), last = start;
    for (int i = 0; i <= duration / interval; i++) {
        struct rusage_info_v4 now = {0};
        if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&now) != 0) {
            perror("proc_pid_rusage");
            return 1;
        }
        uint64_t stamp = mach_absolute_time();
        if (i) {
            double ns = (double)(stamp - last) * base.numer / base.denom;
            double elapsed = (double)(stamp - start) * base.numer / base.denom / 1e9;
            double cpu = 100 * (now.ri_user_time + now.ri_system_time -
                                previous.ri_user_time - previous.ri_system_time) / ns;
            printf("%.3f,%llu,%.6f,%llu\n", elapsed, now.ri_phys_footprint, cpu,
                   now.ri_pkg_idle_wkups - previous.ri_pkg_idle_wkups);
            fflush(stdout);
        }
        previous = now;
        last = stamp;
        if (i < duration / interval) sleep((unsigned)interval);
    }
}

#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

typedef struct { double busy, user, system, idle; } Load;
typedef struct {
    uint64_t total, used, free, wired, compressed, purgeable, anonymous, fileBacked;
} Memory;
typedef struct { uint64_t total, used, available; } Swap;
typedef struct {
    double downBps, upBps;
    uint64_t totalDown, totalUp;
    char interface[16];
    char localIp[46];
} Network;
typedef struct {
    Load cpu;
    Memory memory;
    Swap swap;
    Network network;
    double loadavg[3];
    char chip[64];
    uint32_t logical, physical;
    bool cpuValid, memoryValid, swapValid, networkValid, loadavgValid;
} Snapshot;
typedef struct { double time, value; } MSPoint;
typedef struct { uint64_t bytes; int32_t pid; char name[64]; } MSProcessMemory;
typedef struct { double percent; int32_t pid; char name[64]; } MSProcessCpu;

void *ms_create(void);
void ms_destroy(void *engine);
void ms_reset(void *engine);
void ms_sample(void *engine, bool cpu, bool memory, bool network, bool cores, bool swap,
               bool cpuHistory, bool memoryHistory, bool networkHistory,
               double time, double gap, Snapshot *out);
size_t ms_cores(void *engine, const double **values);
size_t ms_processes(void *engine, const MSProcessMemory **rows);
size_t ms_cpu_processes(void *engine, double time, const MSProcessCpu **rows);
void ms_reset_cpu_processes(void *engine);
size_t ms_history(void *engine, bool cpu, MSPoint *out, size_t capacity);
size_t ms_net_history(void *engine, bool down, MSPoint *out, size_t capacity);
double ms_interval(size_t selection, bool adaptive, bool open, bool lowPower, bool inactive);
void ms_install(void);

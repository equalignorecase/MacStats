#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

typedef struct { double busy, user, system, idle; } Load;
typedef struct {
    uint64_t total, used, free, wired, compressed, purgeable, anonymous, fileBacked;
} Memory;
typedef struct { uint64_t total, used, available; } Swap;
typedef struct {
    Load cpu;
    Memory memory;
    Swap swap;
    uint32_t logical, physical;
    bool cpuValid, memoryValid, swapValid;
} Snapshot;
typedef struct { double time, value; } MSPoint;
typedef struct { uint64_t bytes; int32_t pid; char name[64]; } MSProcessMemory;

void *ms_create(void);
void ms_destroy(void *engine);
void ms_reset(void *engine);
void ms_sample(void *engine, bool cpu, bool memory, bool cores, bool swap,
               bool cpuHistory, bool memoryHistory, double time, double gap, Snapshot *out);
size_t ms_cores(void *engine, const double **values);
size_t ms_processes(void *engine, const MSProcessMemory **rows);
size_t ms_history(void *engine, bool cpu, MSPoint *out, size_t capacity);
double ms_interval(size_t selection, bool adaptive, bool open, bool lowPower, bool inactive);
void ms_install(void);

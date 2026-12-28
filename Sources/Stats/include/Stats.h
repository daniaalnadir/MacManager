#include <stdint.h>
typedef struct {
    int pid, parent, system;
    uint64_t start, cpu, memory, resident, read, written, performance;
    char name[33];
} Usage;
int processes(Usage *buffer, int capacity, int *missing, int *missingCount);
typedef struct { uint32_t busy, idle; uint64_t used, wired, compressed, swap; } SystemUsage;
SystemUsage systemUsage(void);
int ownedExecutable(int pid, char *buffer, int size);
int matchesProcess(int pid, uint64_t start);
typedef struct { uint32_t busy, idle; } CoreTicks;
int readCoreTicks(CoreTicks *ticks, int capacity);
void readCoreTypes(uint8_t *types, int capacity);
int inspectTask(int pid, uint64_t start, char *path, int size, uint64_t *started, int *threads);

#include <dispatch/dispatch.h>
#include "Stats.h"
#include <libproc.h>
#include <mach/mach.h>
#include <sys/resource.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/sysctl.h>

int ownedExecutable(int pid, char *buffer, int size) {
    struct proc_bsdshortinfo b;
    if (pid <= 1 || pid == getpid() ||
        proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &b, sizeof b) != sizeof b ||
        b.pbsi_uid != getuid() || b.pbsi_ruid != getuid() || b.pbsi_uid < 500)
        return 0;
    return proc_pidpath(pid, buffer, size);
}

static void readProcess(int pid, Usage *u) {
    u->pid = 0;
    if (pid <= 0) return;
    struct rusage_info_v6 r = {0};
    uint64_t performance = UINT64_MAX;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&r) == 0) {
        performance = r.ri_user_ptime + r.ri_system_ptime;
    } else if (proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&r)) {
        return;
    }
    // The full BSD record includes the display name as well as the parent
    // and owner, avoiding a separate proc_name call for each task.
    struct proc_bsdinfo b;
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, sizeof b) != sizeof b) {
        return;
    }
    *u = (Usage){pid, b.pbi_ppid, b.pbi_uid < 500, r.ri_proc_start_abstime,
        r.ri_user_time + r.ri_system_time, r.ri_phys_footprint, r.ri_resident_size,
        r.ri_diskio_bytesread, r.ri_diskio_byteswritten, performance, {0}};
    if (b.pbi_name[0]) {
        memcpy(u->name, b.pbi_name, sizeof b.pbi_name);
    } else {
        memcpy(u->name, b.pbi_comm, sizeof b.pbi_comm);
    }
}

typedef struct {
    Usage *buffer;
    int *ids;
    size_t count;
    size_t lanes;
} ProcessBatch;

static void readChunk(void *context, size_t lane) {
    ProcessBatch *batch = context;
    size_t end = batch->count * (lane + 1) / batch->lanes;
    for (size_t i = batch->count * lane / batch->lanes; i < end; i++)
        readProcess(batch->ids[i], &batch->buffer[i]);
}

int processes(Usage *buffer, int capacity, int *missing, int *missingCount) {
    *missingCount = 0;
    // Reuse the caller's scratch space. Each lane writes to disjoint slots.
    int n = proc_listallpids(missing, capacity * sizeof(int));
    if (n <= 0) return 0;
    if (n > capacity) n = capacity;
    ProcessBatch batch = {buffer, missing, n, n >= 512 ? 4 : 1};
    dispatch_apply_f(batch.lanes, DISPATCH_APPLY_AUTO, &batch, readChunk);

    // Workers have joined. Compact each output in place without changing PID order.
    int count = 0;
    for (int i = 0; i < n; i++) {
        if (buffer[i].pid > 0) {
            if (count != i) buffer[count] = buffer[i];
            count++;
        } else if (missing[i] > 0) {
            missing[(*missingCount)++] = missing[i];
        }
    }
    return count;
}

SystemUsage systemUsage(void) {
    host_t host = mach_host_self();
    host_cpu_load_info_data_t c = {0};
    mach_msg_type_number_t n = HOST_CPU_LOAD_INFO_COUNT;
    host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&c, &n);
    vm_statistics64_data_t v = {0};
    n = HOST_VM_INFO64_COUNT;
    host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&v, &n);
    mach_port_deallocate(mach_task_self(), host);
    struct xsw_usage swap = {0};
    size_t size = sizeof swap;
    int ok = sysctlbyname("vm.swapusage", &swap, &size, NULL, 0);
    return (SystemUsage){c.cpu_ticks[0]+c.cpu_ticks[1]+c.cpu_ticks[3], c.cpu_ticks[2],
        ((uint64_t)v.internal_page_count + v.wire_count + v.compressor_page_count - v.purgeable_count) * vm_page_size,
        (uint64_t)v.wire_count * vm_page_size,
        (uint64_t)v.compressor_page_count * vm_page_size, ok == 0 ? swap.xsu_used : UINT64_MAX};
}
int matchesProcess(int pid, uint64_t start) {
    struct rusage_info_v2 r;
    return proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&r) == 0 && r.ri_proc_start_abstime == start;
}

#include <IOKit/IOKitLib.h>
#include <CoreFoundation/CoreFoundation.h>

int readCoreTicks(CoreTicks *ticks, int capacity) {
    natural_t count = 0;
    mach_msg_type_number_t size = 0;
    processor_info_array_t info = NULL;
    host_t host = mach_host_self();
    kern_return_t status = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &size);
    mach_port_deallocate(mach_task_self(), host);
    if (status != KERN_SUCCESS) return 0;
    processor_cpu_load_info_t load = (processor_cpu_load_info_t)info;
    int n = count <= capacity ? (int)count : 0;
    for (int i = 0; i < n; i++) {
        natural_t *t = load[i].cpu_ticks;
        ticks[i] = (CoreTicks){t[CPU_STATE_USER]+t[CPU_STATE_SYSTEM]+t[CPU_STATE_NICE], t[CPU_STATE_IDLE]};
    }
    vm_deallocate(mach_task_self(), (vm_address_t)info, size * sizeof(integer_t));
    return n;
}

// Physical CPU numbers may have gaps. Index by the logical ID used by Mach.
void readCoreTypes(uint8_t *types, int capacity) {
    io_registry_entry_t cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus");
    if (!cpus) return;
    io_iterator_t it;
    if (IORegistryEntryGetChildIterator(cpus, kIODeviceTreePlane, &it) == KERN_SUCCESS) {
        io_registry_entry_t entry;
        while ((entry = IOIteratorNext(it))) {
            CFTypeRef id = IORegistryEntryCreateCFProperty(entry, CFSTR("logical-cpu-id"), NULL, 0);
            CFTypeRef type = IORegistryEntryCreateCFProperty(entry, CFSTR("cluster-type"), NULL, 0);
            int index;
            if (id && type && CFGetTypeID(id) == CFNumberGetTypeID() &&
                CFNumberGetValue(id, kCFNumberIntType, &index) && index >= 0 && index < capacity &&
                CFGetTypeID(type) == CFDataGetTypeID() && CFDataGetLength(type) > 0)
                types[index] = CFDataGetBytePtr(type)[0];
            if (id) CFRelease(id);
            if (type) CFRelease(type);
            IOObjectRelease(entry);
        }
        IOObjectRelease(it);
    }
    IOObjectRelease(cpus);
}

int inspectTask(int pid, uint64_t start, char *path, int size, uint64_t *started, int *threads) {
    struct proc_taskallinfo info;
    if (!start || !matchesProcess(pid, start) ||
        proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, sizeof info) != sizeof info) return 0;
    if (proc_pidpath(pid, path, size) <= 0) path[0] = 0;
    *started = info.pbsd.pbi_start_tvsec;
    *threads = info.ptinfo.pti_threadnum;
    return matchesProcess(pid, start);
}

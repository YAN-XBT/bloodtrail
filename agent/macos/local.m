#include <mach/mach.h>
#include <stdint.h>
#include <sys/sysctl.h>

// Short samples can see identical cached HOST_CPU_LOAD_INFO totals. Read each
// processor's counters instead, and add in 64 bits before computing deltas.
int bt_ticks(uint64_t *total, uint64_t *idle) {
    natural_t cores = 0;
    processor_info_array_t info = NULL;
    mach_msg_type_number_t n = 0;
    mach_port_t host = mach_host_self();
    kern_return_t rc = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cores, &info, &n);
    mach_port_deallocate(mach_task_self(), host);
    if (rc != KERN_SUCCESS) return 0;
    *idle = *total = 0;
    for (unsigned i = 0; i < n; i++) {
        *total += (uint32_t)info[i];
        if (i % CPU_STATE_MAX == CPU_STATE_IDLE) *idle += (uint32_t)info[i];
    }
    vm_deallocate(mach_task_self(), (vm_address_t)info, n * sizeof(*info));
    return cores > 0 && n == cores * CPU_STATE_MAX;
}

int bt_pressure(void) {
    int level = 0;
    size_t n = sizeof level;
    return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &n, NULL, 0) ? 0 : level;
}

int64_t bt_swap(void) {
    struct xsw_usage usage;
    size_t n = sizeof usage;
    return sysctlbyname("vm.swapusage", &usage, &n, NULL, 0) ? -1 : (int64_t)usage.xsu_used;
}

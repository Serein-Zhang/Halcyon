#define _DARWIN_C_SOURCE

#include <errno.h>
#include <inttypes.h>
#include <limits.h>
#include <locale.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sysexits.h>
#include <time.h>

#include <libproc.h>
#include <mach/mach_time.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <sys/types.h>

#define DEFAULT_DURATION_MS UINT64_C(1000)
#define MAX_DURATION_MS UINT64_C(3600000)
#define NANOSECONDS_PER_MILLISECOND UINT64_C(1000000)
#define NANOSECONDS_PER_SECOND UINT64_C(1000000000)
#define MICROSECONDS_PER_SECOND UINT64_C(1000000)

struct process_identity {
    pid_t pid;
    uint64_t start_seconds;
    uint64_t start_microseconds;
};

struct process_snapshot {
    struct process_identity identity;
    struct proc_taskinfo task;
    struct rusage_info_v2 usage;
    uint64_t monotonic_nanoseconds;
};

static void print_usage(FILE *stream) {
    fprintf(stream,
            "Usage: measure-idle-process PID [--duration-ms N] "
            "[--start-time SEC USEC]\n"
            "  PID                 positive process ID\n"
            "  --duration-ms N     measurement sleep in milliseconds (1..%" PRIu64 ")\n"
            "  --start-time SEC USEC\n"
            "                      require this process start identity; SEC/USEC come from a prior CSV row\n",
            MAX_DURATION_MS);
}

static bool parse_unsigned(const char *text, uint64_t *value) {
    if (text == NULL || text[0] == '\0') {
        return false;
    }
    for (const unsigned char *cursor = (const unsigned char *)text; *cursor != '\0'; cursor++) {
        if (*cursor < '0' || *cursor > '9') {
            return false;
        }
    }

    errno = 0;
    char *end = NULL;
    unsigned long long parsed = strtoull(text, &end, 10);
    if (errno == ERANGE || end == text || *end != '\0') {
        return false;
    }
    *value = (uint64_t)parsed;
    return true;
}

static bool same_identity(const struct process_identity *left,
                          const struct process_identity *right) {
    return left->pid == right->pid
        && left->start_seconds == right->start_seconds
        && left->start_microseconds == right->start_microseconds;
}

static int read_identity(pid_t pid, struct process_identity *identity) {
    struct proc_bsdinfo info = {0};
    int result = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, (int)sizeof(info));
    if (result != (int)sizeof(info)) {
        if (result >= 0) {
            errno = EIO;
        }
        return -1;
    }
    if (info.pbi_pid != (uint32_t)pid || info.pbi_start_tvusec >= MICROSECONDS_PER_SECOND) {
        errno = ESRCH;
        return -1;
    }

    identity->pid = pid;
    identity->start_seconds = info.pbi_start_tvsec;
    identity->start_microseconds = info.pbi_start_tvusec;
    return 0;
}

static int monotonic_nanoseconds(uint64_t *nanoseconds) {
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) {
        return -1;
    }
    if (now.tv_sec < 0 || (uint64_t)now.tv_sec > UINT64_MAX / NANOSECONDS_PER_SECOND
        || now.tv_nsec < 0 || now.tv_nsec >= (long)NANOSECONDS_PER_SECOND) {
        errno = EOVERFLOW;
        return -1;
    }

    uint64_t seconds = (uint64_t)now.tv_sec;
    uint64_t base = seconds * NANOSECONDS_PER_SECOND;
    if ((uint64_t)now.tv_nsec > UINT64_MAX - base) {
        errno = EOVERFLOW;
        return -1;
    }
    *nanoseconds = base + (uint64_t)now.tv_nsec;
    return 0;
}

static int take_snapshot(pid_t pid, const struct process_identity *expected_identity,
                         struct process_snapshot *snapshot) {
    struct process_identity before;
    if (read_identity(pid, &before) != 0) {
        return -1;
    }
    if (expected_identity != NULL && !same_identity(&before, expected_identity)) {
        errno = ESTALE;
        return -1;
    }

    struct proc_taskinfo task = {0};
    int task_result = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, (int)sizeof(task));
    if (task_result != (int)sizeof(task)) {
        if (task_result >= 0) {
            errno = EIO;
        }
        return -1;
    }

    struct rusage_info_v2 usage = {0};
    if (proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&usage) != 0) {
        return -1;
    }

    struct process_identity after;
    if (read_identity(pid, &after) != 0) {
        return -1;
    }
    if (!same_identity(&before, &after)) {
        errno = ESTALE;
        return -1;
    }
    if (monotonic_nanoseconds(&snapshot->monotonic_nanoseconds) != 0) {
        return -1;
    }

    snapshot->identity = before;
    snapshot->task = task;
    snapshot->usage = usage;
    return 0;
}

static int sleep_nanoseconds(uint64_t duration) {
    struct timespec request = {
        .tv_sec = (time_t)(duration / NANOSECONDS_PER_SECOND),
        .tv_nsec = (long)(duration % NANOSECONDS_PER_SECOND),
    };
    while (nanosleep(&request, &request) != 0) {
        if (errno != EINTR) {
            return -1;
        }
    }
    return 0;
}

static bool counter_delta(uint64_t start, uint64_t end, uint64_t *delta) {
    if (end < start) {
        return false;
    }
    *delta = end - start;
    return true;
}

static int report_error(const char *operation) {
    int saved_errno = errno;
    fprintf(stderr, "measure-idle-process: %s: %s\n", operation, strerror(saved_errno));
    return EX_OSERR;
}

int main(int argc, char **argv) {
    setlocale(LC_NUMERIC, "C");
    if (argc == 2 && strcmp(argv[1], "--help") == 0) {
        print_usage(stdout);
        return EX_OK;
    }
    if (argc < 2) {
        print_usage(stderr);
        return EX_USAGE;
    }

    uint64_t parsed_pid = 0;
    if (!parse_unsigned(argv[1], &parsed_pid) || parsed_pid == 0 || parsed_pid > INT_MAX) {
        fprintf(stderr, "measure-idle-process: PID must be a positive integer no greater than %d\n",
                INT_MAX);
        print_usage(stderr);
        return EX_USAGE;
    }
    pid_t pid = (pid_t)parsed_pid;

    uint64_t duration_ms = DEFAULT_DURATION_MS;
    struct process_identity expected_identity = {.pid = pid};
    bool has_expected_identity = false;
    for (int index = 2; index < argc; index++) {
        if (strcmp(argv[index], "--duration-ms") == 0) {
            if (index + 1 >= argc || !parse_unsigned(argv[++index], &duration_ms)
                || duration_ms == 0 || duration_ms > MAX_DURATION_MS) {
                fprintf(stderr, "measure-idle-process: invalid --duration-ms value\n");
                print_usage(stderr);
                return EX_USAGE;
            }
        } else if (strcmp(argv[index], "--start-time") == 0) {
            if (has_expected_identity || index + 2 >= argc
                || !parse_unsigned(argv[index + 1], &expected_identity.start_seconds)
                || !parse_unsigned(argv[index + 2], &expected_identity.start_microseconds)
                || expected_identity.start_microseconds >= MICROSECONDS_PER_SECOND) {
                fprintf(stderr, "measure-idle-process: invalid --start-time identity\n");
                print_usage(stderr);
                return EX_USAGE;
            }
            has_expected_identity = true;
            index += 2;
        } else {
            fprintf(stderr, "measure-idle-process: unexpected argument: %s\n", argv[index]);
            print_usage(stderr);
            return EX_USAGE;
        }
    }

    struct process_snapshot start = {0};
    const struct process_identity *expected = has_expected_identity ? &expected_identity : NULL;
    if (take_snapshot(pid, expected, &start) != 0) {
        return report_error("initial process snapshot (check PID, permissions, and start identity)");
    }
    if (sleep_nanoseconds(duration_ms * NANOSECONDS_PER_MILLISECOND) != 0) {
        return report_error("nanosleep");
    }

    struct process_snapshot end = {0};
    if (take_snapshot(pid, &start.identity, &end) != 0) {
        return report_error("final process snapshot (process may have exited or PID was reused)");
    }
    if (end.monotonic_nanoseconds <= start.monotonic_nanoseconds) {
        fprintf(stderr, "measure-idle-process: non-positive elapsed measurement time\n");
        return EX_SOFTWARE;
    }

    uint64_t user_cpu_ticks = 0;
    uint64_t system_cpu_ticks = 0;
    uint64_t interrupt_wakeups = 0;
    uint64_t platform_idle_wakeups = 0;
    uint64_t disk_bytes_written = 0;
    if (!counter_delta(start.usage.ri_user_time, end.usage.ri_user_time, &user_cpu_ticks)
        || !counter_delta(start.usage.ri_system_time, end.usage.ri_system_time, &system_cpu_ticks)
        || system_cpu_ticks > UINT64_MAX - user_cpu_ticks
        || !counter_delta(start.usage.ri_interrupt_wkups, end.usage.ri_interrupt_wkups,
                          &interrupt_wakeups)
        || !counter_delta(start.usage.ri_pkg_idle_wkups, end.usage.ri_pkg_idle_wkups,
                          &platform_idle_wakeups)
        || !counter_delta(start.usage.ri_diskio_byteswritten, end.usage.ri_diskio_byteswritten,
                          &disk_bytes_written)) {
        fprintf(stderr, "measure-idle-process: a cumulative counter decreased or overflowed\n");
        return EX_DATAERR;
    }
    // The rusage CPU counters are Mach absolute-time ticks, not nanoseconds.
    mach_timebase_info_data_t timebase = {0};
    if (mach_timebase_info(&timebase) != KERN_SUCCESS || timebase.numer == 0 || timebase.denom == 0) {
        fprintf(stderr, "measure-idle-process: Mach timebase is unavailable\n");
        return EX_OSERR;
    }
    long double total_cpu_nanoseconds = (long double)(user_cpu_ticks + system_cpu_ticks)
        * (long double)timebase.numer / (long double)timebase.denom;
    uint64_t elapsed_nanoseconds = end.monotonic_nanoseconds - start.monotonic_nanoseconds;
    long double cpu_percent = 100.0L * (long double)total_cpu_nanoseconds
        / (long double)elapsed_nanoseconds;
    long double actual_duration_ms = (long double)elapsed_nanoseconds
        / (long double)NANOSECONDS_PER_MILLISECOND;

    printf("pid,start_time_sec,start_time_usec,actual_duration_ms,cpu_percent_one_logical_core,"
           "interrupt_wakeups_delta,platform_idle_wakeups_delta,rss_end_bytes,"
           "diskio_byteswritten_delta\n");
    printf("%d,%" PRIu64 ",%" PRIu64 ",%.3Lf,%.6Lf,%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 "\n",
           (int)pid, start.identity.start_seconds, start.identity.start_microseconds,
           actual_duration_ms, cpu_percent, interrupt_wakeups, platform_idle_wakeups,
           end.task.pti_resident_size, disk_bytes_written);
    return EX_OK;
}
#include "sensors.h"
#include <IOKit/IOKitLib.h>
#include <libkern/OSThermalNotification.h>
#include <math.h>
#include <notify.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <string.h>
#include <time.h>

// Apple does not document the format of these messages: it comes from the free fan control tools.
typedef struct { uint8_t major, minor, build, reserved; uint16_t release; } version_t;
typedef struct { uint16_t version, length; uint32_t cpu, gpu, memory; } limits_t;
typedef struct { uint32_t size, type; uint8_t attributes; } info_t;
typedef struct {
    uint32_t key;
    version_t version;
    limits_t limits;
    info_t info;
    uint8_t result, status, command;
    uint32_t index;
    uint8_t bytes[32];
} message_t;

enum { SERVICE = 2, READ_VALUE = 5, READ_INFO = 9 };

static io_connect_t connection;

static void open_connection(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return;
    if (IOServiceOpen(service, mach_task_self(), 0, &connection) != KERN_SUCCESS) connection = 0;
    IOObjectRelease(service);
}

static int call(const message_t *in, message_t *out) {
    size_t size = sizeof *out;
    return IOConnectCallStructMethod(connection, SERVICE, in, sizeof *in, out, &size) == KERN_SUCCESS && !out->result;
}

double sensor_value(const char *name) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, open_connection);
    if (!connection || strlen(name) != 4) return NAN;

    message_t in = {0}, info = {0}, out = {0};
    in.key = (uint32_t)name[0] << 24 | (uint32_t)name[1] << 16 | (uint32_t)name[2] << 8 | (uint32_t)name[3];
    in.command = READ_INFO;
    if (!call(&in, &info)) return NAN;
    in.info.size = info.info.size;
    in.command = READ_VALUE;
    if (!call(&in, &out)) return NAN;

    if (info.info.type == 'flt ') {
        float value;
        memcpy(&value, out.bytes, sizeof value);
        return value;
    }
    return info.info.type == 'ui8 ' ? out.bytes[0] : NAN;
}

static double thread_time(void) {
    struct timespec time;
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time);
    return time.tv_sec + time.tv_nsec / 1e9;
}

typedef struct { size_t slow_cores; double best; } measure_t;

static void *measure(void *argument) {
    measure_t *result = argument;
    const double start = thread_time();
    // A resting Mac needs some tens of milliseconds to reach its full speed: keep the best measure.
    while (thread_time() - start < 0.05) {
        size_t before = 0, after = 0;
        unsigned long sum = 1, step = 3, rounds = 5000;
        pthread_cpu_number_np(&before);
        double time = thread_time();
        // Each addition waits for the previous one, so a core does exactly one per tick.
        __asm__ volatile("1:\n.rept 100\nadd %0, %0, %1\n.endr\nsubs %2, %2, #1\nb.ne 1b\n"
                         : "+r"(sum), "+r"(step), "+r"(rounds)::"cc");
        time = thread_time() - time;
        pthread_cpu_number_np(&after);
        // The efficient cores have the first numbers.
        if (before == after && before >= result->slow_cores && time > 0) result->best = fmax(result->best, 5000 * 100 / time / 1e9);
    }
    return NULL;
}

double fast_core_speed(int slow_cores) {
    measure_t result = {.slow_cores = (size_t)slow_cores, .best = 0};
    pthread_attr_t attributes;
    pthread_t thread;
    pthread_attr_init(&attributes);
    pthread_attr_set_qos_class_np(&attributes, QOS_CLASS_USER_INTERACTIVE, 0);
    if (pthread_create(&thread, &attributes, measure, &result) == 0) pthread_join(thread, NULL);
    pthread_attr_destroy(&attributes);
    return result.best > 0 ? result.best : NAN;
}

static int heat_token = NOTIFY_TOKEN_INVALID;

static void watch_heat(void) {
    if (notify_register_check(kOSThermalNotificationPressureLevelName, &heat_token) != NOTIFY_STATUS_OK) heat_token = NOTIFY_TOKEN_INVALID;
}

int heat_level(void) {
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, watch_heat);
    uint64_t level = 0;
    if (heat_token == NOTIFY_TOKEN_INVALID || notify_get_state(heat_token, &level) != NOTIFY_STATUS_OK) return -1;
    return (int)level;
}

#include "furi_hal_crash_record.h"

#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include <esp_attr.h>
#include <esp_system.h>
#include <esp_private/panic_internal.h>

#define CRASH_RECORD_MAGIC 0x43525348u /* "CRSH" */

typedef struct {
    uint32_t magic;
    uint32_t has_panic;
    uint32_t exception;
    uint32_t pc;
    int32_t core;
    char reason[40];
    char message[64];
    char task[20];
} CrashRecord;

static RTC_NOINIT_ATTR CrashRecord s_record;

static const char* s_reset_reason = "unknown";
static bool s_was_crash = false;
static char s_text[176] = "";

static void crash_record_begin(void) {
    if(s_record.magic != CRASH_RECORD_MAGIC) {
        memset(&s_record, 0, sizeof(s_record));
        s_record.magic = CRASH_RECORD_MAGIC;
    }
}

static void crash_copy(char* dst, size_t size, const char* src) {
    if(!src) {
        dst[0] = '\0';
        return;
    }
    size_t i = 0;
    for(; i + 1 < size && src[i]; i++) {
        char c = src[i];
        dst[i] = (c == '\r' || c == '\n') ? ' ' : c;
    }
    dst[i] = '\0';
}

void furi_hal_crash_record_message(const char* message, const char* task) {
    crash_record_begin();
    crash_copy(s_record.message, sizeof(s_record.message), message);
    crash_copy(s_record.task, sizeof(s_record.task), task);
}

/* Linked with -Wl,--wrap=esp_panic_handler (see CMakeLists.txt): runs for every
 * panic (exceptions, abort(), interrupt watchdog, ...) before IDF prints and
 * reboots. Keep it tiny and allocation-free. */
void __real_esp_panic_handler(panic_info_t* info);

void __wrap_esp_panic_handler(panic_info_t* info) {
    if(info) {
        crash_record_begin();
        s_record.has_panic = 1;
        s_record.exception = (uint32_t)info->exception;
        s_record.pc = (uint32_t)(uintptr_t)info->addr;
        s_record.core = info->core;
        crash_copy(s_record.reason, sizeof(s_record.reason), info->reason);
    }
    __real_esp_panic_handler(info);
}

static const char* reset_reason_name(esp_reset_reason_t r) {
    switch(r) {
    case ESP_RST_POWERON:
        return "power_on";
    case ESP_RST_EXT:
        return "external";
    case ESP_RST_SW:
        return "software";
    case ESP_RST_PANIC:
        return "panic";
    case ESP_RST_INT_WDT:
        return "interrupt_wdt";
    case ESP_RST_TASK_WDT:
        return "task_wdt";
    case ESP_RST_WDT:
        return "watchdog";
    case ESP_RST_DEEPSLEEP:
        return "deep_sleep";
    case ESP_RST_BROWNOUT:
        return "brownout";
    case ESP_RST_SDIO:
        return "sdio";
    case ESP_RST_USB:
        return "usb";
    case ESP_RST_JTAG:
        return "jtag";
    default:
        return "unknown";
    }
}

static const char* exception_name(uint32_t e) {
    switch(e) {
    case PANIC_EXCEPTION_DEBUG:
        return "debug";
    case PANIC_EXCEPTION_IWDT:
        return "interrupt_wdt";
    case PANIC_EXCEPTION_TWDT:
        return "task_wdt";
    case PANIC_EXCEPTION_ABORT:
        return "abort";
    case PANIC_EXCEPTION_FAULT:
        return "fault";
    default:
        return "?";
    }
}

void furi_hal_crash_record_init(void) {
    const esp_reset_reason_t reason = esp_reset_reason();
    s_reset_reason = reset_reason_name(reason);
    s_was_crash = reason == ESP_RST_PANIC || reason == ESP_RST_INT_WDT ||
                  reason == ESP_RST_TASK_WDT || reason == ESP_RST_WDT ||
                  reason == ESP_RST_BROWNOUT;

    if(s_was_crash && s_record.magic == CRASH_RECORD_MAGIC) {
        size_t n = 0;
        if(s_record.message[0]) {
            s_record.message[sizeof(s_record.message) - 1] = '\0';
            s_record.task[sizeof(s_record.task) - 1] = '\0';
            n += snprintf(
                s_text + n,
                sizeof(s_text) - n,
                "%s [%s]",
                s_record.message,
                s_record.task[0] ? s_record.task : "?");
        }
        if(s_record.has_panic && n < sizeof(s_text)) {
            s_record.reason[sizeof(s_record.reason) - 1] = '\0';
            n += snprintf(
                s_text + n,
                sizeof(s_text) - n,
                "%s%s pc=0x%08lx core=%ld%s%s",
                n ? "; " : "",
                exception_name(s_record.exception),
                (unsigned long)s_record.pc,
                (long)s_record.core,
                s_record.reason[0] ? " " : "",
                s_record.reason);
        }
    }
    if(s_was_crash && !s_text[0]) {
        snprintf(s_text, sizeof(s_text), "%s", s_reset_reason);
    }

    /* Start this run with a clean record. */
    memset(&s_record, 0, sizeof(s_record));
}

const char* furi_hal_crash_record_reset_reason(void) {
    return s_reset_reason;
}

bool furi_hal_crash_record_was_crash(void) {
    return s_was_crash;
}

const char* furi_hal_crash_record_text(void) {
    return s_text;
}

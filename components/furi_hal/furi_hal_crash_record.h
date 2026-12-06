#pragma once

/**
 * Crash record — survives the reset after a crash so the next host session can
 * see what happened.
 *
 * While the qFlipper composite owns the USB PHY the USB-Serial-JTAG console is
 * gone, so panic output and furi_crash messages vanish: the device "just
 * reboots". This module keeps the essentials (furi_crash message + task, the
 * panic type and PC) in RTC no-init RAM, snapshots them at boot and exposes
 * them through device info (firmware_esp32_reset_reason / _crash), where
 * ESP32 Port Studio picks them up.
 */

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Called from furi_crash before abort(): message + current task name. */
void furi_hal_crash_record_message(const char* message, const char* task);

/** Boot: take over the record of the previous run (if the last reset was a
 *  crash) and clear it. Call once, early. */
void furi_hal_crash_record_init(void);

/** Reset reason of this boot as a short text (e.g. "panic", "task_wdt"). */
const char* furi_hal_crash_record_reset_reason(void);

/** True if the last reset was a crash/watchdog. */
bool furi_hal_crash_record_was_crash(void);

/** One-line description of the last crash ("" if none). */
const char* furi_hal_crash_record_text(void);

#ifdef __cplusplus
}
#endif

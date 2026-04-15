/**
 * \file   uimon.c
 * \brief  Vixer built-in monitor UI stub.
 *
 * The VICE built-in monitor is not exposed through the Vixer UI at this
 * stage; these stubs satisfy the linker while keeping the monitor
 * non-functional.
 */

#include "vice.h"

#include <stdio.h>

#include "console.h"
#include "log.h"
#include "uimon.h"

static console_t _console_log = { 1024, 1024, 0, 0, NULL };

console_t *uimon_window_open(bool display_now)
{
    (void)display_now;
    return uimon_window_resume();
}

console_t *uimon_window_resume(void)
{
    return &_console_log;
}

void uimon_window_suspend(void)
{
}

int uimon_out(const char *buffer)
{
    log_message(LOG_DEFAULT, "Monitor: %s", buffer);
    return 0;
}

int uimon_petscii_out(const char *buffer, int num)
{
    (void)num;
    log_message(LOG_DEFAULT, "Monitor (PETSCII): %s", buffer);
    return 0;
}

int uimon_petscii_upper_out(const char *buffer, int num)
{
    (void)num;
    log_message(LOG_DEFAULT, "Monitor (PETSCII/Upper): %s", buffer);
    return 0;
}

int uimon_scrcode_out(const char *buffer, int num)
{
    (void)num;
    log_message(LOG_DEFAULT, "Monitor (SCRCODE): %s", buffer);
    return 0;
}

int uimon_scrcode_upper_out(const char *buffer, int num)
{
    (void)num;
    log_message(LOG_DEFAULT, "Monitor (SCRCODE/Upper): %s", buffer);
    return 0;
}

void uimon_window_close(void)
{
}

void uimon_notify_change(void)
{
}

void uimon_set_interface(struct monitor_interface_s **interf, int i)
{
    (void)interf; (void)i;
}

char *uimon_get_in(char **ppchCommandLine, const char *prompt)
{
    (void)ppchCommandLine; (void)prompt;
    return NULL;
}

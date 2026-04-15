/**
 * \file   ui.c
 * \brief  Vixer UI arch stubs — implements uiapi.h for the Cocoa layer
 *
 * Most of these are thin shims.  The real behaviour (drive LEDs,
 * error dialogs, status bar text) is forwarded to Objective-C via the
 * vixer_ui_* hooks that VICEEmulator registers at startup.
 */

#include "vice.h"

#include <stdio.h>
#include <stdarg.h>
#include <string.h>

#include "archdep.h"
#include "cmdline.h"
#include "drive.h"
#include "interrupt.h"
#include "kbd.h"
#include "lib.h"
#include "log.h"
#include "machine.h"
#include "resources.h"
#include "util.h"
#include "videoarch.h"
#include "vsync.h"
#include "vsyncapi.h"
#include "uiapi.h"
#include "ui.h"
#include "fullscreen.h"

/* -------------------------------------------------------------------------
 * Function pointers registered by VICEEmulator
 * ---------------------------------------------------------------------- */

/** Called when VICE wants to update the drive LED / track display. */
static void (*s_driveStatusCallback)(int state, int *ledColors) = NULL;

/** Called when VICE wants to show a status-bar message. */
static void (*s_statusTextCallback)(const char *text) = NULL;

/** Called when VICE encounters a CPU JAM (crash). Returns the action. */
static int  (*s_jamCallback)(const char *msg) = NULL;

void vixer_ui_set_drive_status_callback(void (*cb)(int state, int *ledColors))
{
    s_driveStatusCallback = cb;
}

void vixer_ui_set_status_text_callback(void (*cb)(const char *text))
{
    s_statusTextCallback = cb;
}

void vixer_ui_set_jam_callback(int (*cb)(const char *msg))
{
    s_jamCallback = cb;
}

/* -------------------------------------------------------------------------
 * uiapi.h interface
 * ---------------------------------------------------------------------- */

static const cmdline_option_t cmdline_options_common[] = {
    CMDLINE_LIST_END
};

static int is_paused = 0;

void fullscreen_capability(struct cap_fullscreen_s *cap_fullscreen) {}

int ui_cmdline_options_init(void)
{
    return cmdline_register_options(cmdline_options_common);
}

void ui_init_with_args(int *argc, char **argv)
{
    log_verbose(LOG_DEFAULT, "Vixer: ui_init_with_args");
}

int ui_init(void)
{
    log_verbose(LOG_DEFAULT, "Vixer: ui_init");
    return 0;
}

int ui_init_finalize(void)
{
    return 0;
}

void ui_shutdown(void)
{
}

int ui_resources_init(void)
{
    return 0;
}

void ui_resources_shutdown(void)
{
}

void ui_message(const char *format, ...)
{
    va_list ap;
    va_start(ap, format);
    char buf[512];
    vsnprintf(buf, sizeof(buf), format, ap);
    va_end(ap);
    log_message(LOG_DEFAULT, "UI message: %s", buf);
    if (s_statusTextCallback) {
        s_statusTextCallback(buf);
    }
}

void ui_error(const char *format, ...)
{
    va_list ap;
    va_start(ap, format);
    char buf[512];
    vsnprintf(buf, sizeof(buf), format, ap);
    va_end(ap);
    log_error(LOG_DEFAULT, "%s", buf);
    if (s_statusTextCallback) {
        s_statusTextCallback(buf);
    }
}

void ui_display_statustext(const char *text, bool fadeout)
{
    (void)fadeout;
    if (s_statusTextCallback) {
        s_statusTextCallback(text);
    }
}

char *ui_get_file(const char *format, ...)
{
    /* Should not be called during normal emulation. */
    return NULL;
}

void ui_enable_drive_status(ui_drive_enable_t state, int *drive_led_color)
{
    if (s_driveStatusCallback) {
        s_driveStatusCallback((int)state, drive_led_color);
    }
}

void ui_display_drive_track(unsigned int drive_number,
                            unsigned int drive_base,
                            unsigned int half_track_number,
                            unsigned int disk_side)
{
    /* Handled by uistatusbar if desired. */
}

void ui_display_drive_led(unsigned int drive_number,
                          unsigned int drive_base,
                          unsigned int led_pwm1,
                          unsigned int led_pwm2)
{
    /* Forward to status-bar layer if needed. */
}

void ui_display_tape_control_status(int port, int control)
{
}

void ui_display_tape_counter(int port, int counter)
{
}

void ui_display_tape_motor_status(int port, int motor)
{
}

void ui_display_recording(int recording_status)
{
}

void ui_display_playback(int playback_status, char *version)
{
}

void ui_display_event_time(unsigned int current, unsigned int total)
{
}

void ui_display_volume(int vol)
{
}

void ui_display_joyport(uint16_t *joyport)
{
}

void ui_display_reset(int device, int mode)
{
}

ui_jam_action_t ui_jam_dialog(const char *format, ...)
{
    va_list ap;
    va_start(ap, format);
    char buf[512];
    vsnprintf(buf, sizeof(buf), format, ap);
    va_end(ap);
    log_error(LOG_DEFAULT, "CPU JAM: %s", buf);

    if (s_jamCallback) {
        return (ui_jam_action_t)s_jamCallback(buf);
    }

    /* Default: reset the CPU */
    return UI_JAM_RESET_CPU;
}

ui_extendimage_action_t ui_extend_image_dialog(void)
{
    return UI_EXTEND_IMAGE_NEVER;
}

int ui_emulation_is_paused(void)
{
    return is_paused;
}

void ui_pause_enable(void)
{
    is_paused = 1;
}

void ui_pause_disable(void)
{
    is_paused = 0;
}

void ui_pause_toggle(void)
{
    if (ui_pause_active()) {
        ui_pause_disable();
    } else {
        ui_pause_enable();
    }
}

void ui_update_lightpen(void)
{
}

void ui_check_mouse_cursor(void)
{
}

int ui_is_fullscreen(void)
{
    return 0;
}

void ui_fullscreen_toggle(int canvas_nr)
{
}

void ui_set_handle_dropped_files_func(int (*func)(const char *))
{
}

void ui_set_tape_status_widget_factory(void *factory)
{
}

void recalc_palette_from_uiwidget(const char *chip)
{
}

/* -------------------------------------------------------------------------
 * Additional UI arch stubs (headless / ui_action system)
 * ---------------------------------------------------------------------- */

/** Called when VICE wants to bring the emulator window to the foreground. */
void arch_ui_activate(void)
{
}

/** Flush any pending UI events; we use the input queue elsewhere. */
void ui_dispatch_events(void)
{
}

/** Return the pause state. */
int ui_pause_active(void)
{
    return is_paused;
}

/**
 * Yield the VICE mainlock for one ~1/60 s slice while paused.
 * Returns true if still paused (keep looping), false to resume.
 *
 * The actual pause loop lives in vsyncarch_postsync(); this function is
 * kept as a stub for callers in the VICE monitor code.
 */
bool ui_pause_loop_iteration(void)
{
    return (bool)is_paused;
}

/** Return the active video canvas (NULL for headless/Cocoa layer). */
struct video_canvas_s *ui_get_active_canvas(void)
{
    return NULL;
}

/* --- ui_action stubs (joystick code calls these) --- */

const char *ui_action_get_name(int action)
{
    return "";
}

int ui_action_get_id(const char *name)
{
    return 0;
}

void ui_action_trigger(int action)
{
}

/**
 * \file   uistatusbar.c
 * \brief  Vixer statusbar API stubs.
 *
 * Drive LED, tape counter, and playback status are all surfaced to the
 * Vixer UI through the callback hooks registered in ui.c.  These
 * functions are no-ops that satisfy the VICE linker requirements.
 *
 * NOTE: Functions that are already implemented in ui.c (statustext, drive
 * enable/led/track, playback, recording, event time, volume, joyport,
 * tape counter/motor/control, reset) are NOT duplicated here.
 */

#include "vice.h"

#include <stdio.h>
#include <stdbool.h>
#include <stdint.h>

#include "uiapi.h"
#include "uistatusbar.h"

void ui_set_tape_status(int port, int tape_status)
{
    (void)port; (void)tape_status;
}

void ui_display_tape_current_image(int port, const char *image)
{
    (void)port; (void)image;
}

void ui_display_drive_current_image(unsigned int unit_number,
                                    unsigned int drive_number,
                                    const char *image)
{
    (void)unit_number; (void)drive_number; (void)image;
}


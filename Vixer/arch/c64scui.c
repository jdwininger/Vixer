/**
 * \file   c64scui.c
 * \brief  Vixer C64SC-specific UI entry points (stubs).
 *
 * x64sc is the "super-cycle-accurate" C64; these functions mirror the
 * headless counterparts and are called by the VICE core.
 */

#include "vice.h"

#include <stdio.h>

#include "ui.h"
#include "c64ui.h"

int c64scui_init_early(void)
{
    return 0;
}

int c64scui_init(void)
{
    return 0;
}

void c64scui_shutdown(void)
{
}

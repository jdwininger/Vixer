/**
 * \file   mousedrv.c
 * \brief  Vixer mouse driver stub.
 *
 * Mouse input is handled via the Cocoa event pipeline (VICEInputController);
 * the low-level VICE mouse driver API requires no implementation here.
 */

#include "vice.h"

#include <stdio.h>

#include "vsyncapi.h"
#include "mouse.h"
#include "mousedrv.h"

void mousedrv_init(void)
{
}

void mousedrv_mouse_changed(void)
{
}

int mousedrv_resources_init(const mouse_func_t *funcs)
{
    (void)funcs;
    return 0;
}

int mousedrv_cmdline_options_init(void)
{
    return 0;
}

/**
 * \file   c64ui.c
 * \brief  Vixer C64-specific UI entry points (stubs).
 *
 * The actual UI is handled by the Cocoa layer; VICE only needs these
 * symbols to exist.
 */

#include "vice.h"

#include <stdio.h>

#include "ui.h"
#include "c64ui.h"

int c64ui_init_early(void)
{
    return 0;
}

int c64ui_init(void)
{
    return 0;
}

void c64ui_shutdown(void)
{
}

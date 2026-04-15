/**
 * \file   archdep.h
 * \brief  Vixer platform-specific definitions
 *
 * Mirrors the headless archdep.h with macOS-appropriate defaults.
 */

#ifndef VICE_ARCHDEP_H
#define VICE_ARCHDEP_H

#include "vice.h"
#include "sound.h"

/* Video chip scaling defaults */
#define ARCHDEP_VICII_DSIZE   1
#define ARCHDEP_VICII_DSCAN   1
#define ARCHDEP_VDC_DSIZE     1
#define ARCHDEP_VDC_DSCAN     1
#define ARCHDEP_VIC_DSIZE     1
#define ARCHDEP_VIC_DSCAN     1
#define ARCHDEP_CRTC_DSIZE    1
#define ARCHDEP_CRTC_DSCAN    1
#define ARCHDEP_TED_DSIZE     1
#define ARCHDEP_TED_DSCAN     1

#define ARCHDEP_KEYBOARD_SYM_NONE       0

/** Use the system (CoreAudio) sound output by default. */
#define ARCHDEP_SOUND_OUTPUT_MODE       SOUND_OUTPUT_SYSTEM

/** Allow the monitor in a separate window. */
#define ARCHDEP_SEPERATE_MONITOR_WINDOW

/** Mouse grab is off by default. */
#define ARCHDEP_MOUSE_ENABLE_DEFAULT    0

/** Show the status bar by default. */
#define ARCHDEP_SHOW_STATUSBAR_FACTORY  1

#ifdef UNIX_COMPILE
#include "archdep_unix.h"
#endif

/* Set the main thread for macOS thread-sensitive APIs. */
extern void vice_macos_set_main_thread(void);
extern void vice_macos_set_vice_thread_priority(int warp_enabled);

#endif /* VICE_ARCHDEP_H */

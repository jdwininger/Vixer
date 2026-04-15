/**
 * \file   vsyncarch.c
 * \brief  Vixer vertical-sync / frame-pacing arch layer
 *
 * vsyncarch_presync  — called by VICE before every rendered frame.
 *                      The Cocoa input controller queues events into
 *                      VICEInputQueue (a simple lock-free ring); we
 *                      drain that queue here on the VICE thread so
 *                      that keyboard_key_pressed/released and
 *                      joystick_set_value_absolute are always called
 *                      from the correct thread.
 *
 * vsyncarch_postsync — called after every rendered frame; handles
 *                      pending pause and frame-advance.
 */

#include "vice.h"

#include "joystick.h"
#include "kbdbuf.h"
#include "mainlock.h"
#include "ui.h"
#include "vsyncapi.h"
#include "videoarch.h"
#include "vsync.h"

/* Defined in VICEInputQueue.c -- our lock-free input event pump */
extern void vixer_drain_input_queue(void);

static int pause_pending = 0;

/* -------------------------------------------------------------------------
 * Required vsyncapi.h interface
 * ---------------------------------------------------------------------- */

void vsyncarch_presync(void)
{
    /* Drain the Cocoa → VICE input event queue (keyboard / joystick). */
    vixer_drain_input_queue();

    /* Flush any buffered BASIC keystrokes (e.g. from paste). */
    ui_update_lightpen();
    joystick();
}

void vsyncarch_postsync(void)
{
    if (pause_pending) {
        ui_pause_enable();
        pause_pending = 0;
    }

    /*
     * Yield once per frame so the UI thread can acquire the mainlock.
     *
     * The VICE thread holds the mainlock continuously.  mainlock_obtain()
     * on the UI thread sets s_ui_waiting and then waits on s_vice_yielded,
     * which is only signalled from mainlock_yield_begin().  Without this
     * unconditional yield the UI thread blocks forever whenever it calls
     * mainlock_obtain() during normal (non-paused) emulation (e.g. when
     * autostartURL:error: or setWarpEnabled: are called on a reused
     * emulator while VICE is running its main loop).
     *
     * If nobody is waiting this is a cheap lock/unlock pair (~1 µs).
     */
    mainlock_yield();

    /*
     * Pause loop — runs while is_paused is non-zero.
     *
     * We are currently on the VICE thread inside vsync_do_vsync(), holding
     * the mainlock.  mainlock_yield_and_sleep() releases the mainlock for
     * ~1/60 s, giving the UI thread a guaranteed window to call
     * ui_pause_disable() via togglePause (which itself uses mainlock_obtain
     * to serialise safely).  The condition-variable mainlock in vicemain.c
     * ensures the UI thread cannot be starved by the real-time VICE thread.
     *
     * While paused the VICE CPU does not advance (we never return from
     * vsync_do_vsync until unpaused), so no frames are rendered and no
     * C64 audio is generated.  The CoreAudio driver simply drains whatever
     * is left in its ring buffer and then produces silence — no explicit
     * sound_suspend() call is needed, which avoids a potential hang in
     * AudioOutputUnitStop().
     */
    while (ui_pause_active()) {
        vsync_suspend_speed_eval();
        mainlock_yield_and_sleep(tick_per_second() / 60);
    }
}

void vsyncarch_advance_frame(void)
{
    ui_pause_disable();
    pause_pending = 1;
}

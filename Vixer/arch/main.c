/**
 * \file   main.c
 * \brief  Vixer VICE entry/exit point.
 *
 * Provides main_exit() which the VICE core calls when exiting cleanly.
 * We do NOT provide main() — the Cocoa app's NSApplicationMain is the
 * process entry point; VICEEmulator calls vice_run_main() which wraps
 * main_program() in a setjmp so that main_exit() can longjmp out of the
 * CPU loop before machine_shutdown() tears down CIA/VIC-II state.
 */

#include "vice.h"

#include <setjmp.h>

#include "log.h"
#include "machine.h"
#include "main.h"

/* Exposed to VICEEmulator.mm via extern declaration. */
jmp_buf vice_exit_jmpbuf;

/**
 * Wrapper called by VICEEmulator instead of main_program().
 * Sets up the longjmp landing pad so main_exit() can escape
 * maincpu_mainloop without executing any more CPU cycles.
 */
int vice_run_main(int argc, char **argv)
{
    if (setjmp(vice_exit_jmpbuf) == 0) {
        return main_program(argc, argv);
    }
    /* Arrived here via longjmp from main_exit() — CPU loop is done. */
    return 0;
}

/**
 * Called by VICE's maincpu trap when we want to shut down.
 * longjmp() back to vice_run_main() so that maincpu_mainloop() is
 * abandoned *before* machine_shutdown() frees CIA/VIC-II state.
 * machine_shutdown() is then called by VICEEmulator after vice_run_main()
 * returns.
 */
void main_exit(void)
{
    log_message(LOG_DEFAULT, "\nExiting...");
    longjmp(vice_exit_jmpbuf, 1);
}

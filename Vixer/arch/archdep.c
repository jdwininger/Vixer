/**
 * \file   archdep.c
 * \brief  Vixer arch-dependent init/shutdown — wraps the headless implementation.
 *
 * We re-use VICE's shared Unix archdep helpers verbatim; this file simply
 * provides the two entry-points the VICE core calls.
 */

#include "vice.h"

#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <signal.h>

#include "archdep.h"
#include "archdep_default_logger.h"
#include "lib.h"
#include "log.h"

static char *argv0 = NULL;

static void sigint_exit(int sig)
{
    (void)sig;
    archdep_vice_exit(0);
}

int archdep_init(int *argc, char **argv)
{
    signal(SIGINT, sigint_exit);

    argv0 = lib_strdup(argv[0]);
    archdep_program_path_set_argv0(argv[0]);

    archdep_create_user_cache_dir();
    archdep_create_user_config_dir();

    log_early_init(*argc, argv);

    return 0;
}

/* Thread lifecycle hooks — no-ops on macOS outside of GTK3 builds. */
void archdep_thread_init(void)     { }
void archdep_thread_shutdown(void) { }
void archdep_set_main_thread(void) { }
void archdep_set_vice_thread(void) { }

void archdep_shutdown(void)
{
    archdep_program_path_free();
    archdep_program_name_free();
    archdep_boot_path_free();
    archdep_home_path_free();
    archdep_user_cache_path_free();
    archdep_user_config_path_free();
    archdep_default_sysfile_pathlist_free();

    if (argv0 != NULL) {
        lib_free(argv0);
        argv0 = NULL;
    }

    archdep_network_shutdown();
}

/*
 * Override the shared Unix implementation so VICE never tries to replace
 * terminaltxt with a potentially-NULL nocolortxt when logging inside the
 * app bundle (where stdout is never a real tty).  Returning 1 tells
 * log.c that stdout is always a terminal, keeping terminaltxt valid.
 */
int archdep_default_logger(const char *level_string, const char *txt)
{
    (void)level_string;
    (void)txt;
    return 0;
}

int archdep_default_logger_is_terminal(void)
{
    return 1;
}

/**
 * \file   vicemain.c
 * \brief  Vixer arch: mainlock and lib debug pinpoint stubs.
 *
 * libvice_x64sc.a was built with --enable-headlessui which does NOT define
 * USE_VICE_THREAD, so mainlock.o in the archive contains only empty stubs.
 * This file provides real pthread-based implementations that are compiled
 * directly into the Xcode target, overriding the empty library versions.
 *
 * In Debug builds, Xcode defines DEBUG=1 which causes lib.h to activate
 * LIB_DEBUG_PINPOINT, redefining lib_malloc → lib_malloc_pinpoint etc.
 * Those *_pinpoint symbols are not in the non-debug library, so they are
 * provided here.
 */

#include "vice.h"

#include <assert.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "archdep_tick.h"
#include "lib.h"

/* -------------------------------------------------------------------------
 * mainlock — real pthread implementation.
 *
 * mainlock.o in libvice_x64sc.a is empty because configure did not define
 * USE_VICE_THREAD.  We provide the real functions here.
 * ---------------------------------------------------------------------- */

#ifdef USE_VICE_THREAD

/*
 * Proper GTK3-style mainlock with condition-variable handshake.
 *
 * Problem with a plain mutex: the VICE thread runs at real-time priority
 * (via vice_macos_set_vice_thread_priority).  When it releases the mutex
 * briefly in mainlock_yield_and_sleep(), it wakes from tick_sleep() and
 * immediately tries pthread_mutex_lock() again — at real-time priority it
 * wins the race every time, permanently starving the main (UI) thread.
 *
 * Fix: add an internal coordination mutex + two condition variables so that:
 *   - mainlock_obtain() registers "UI is waiting"
 *   - mainlock_yield_begin() sees the flag, wakes the UI thread, and then
 *     WAITS for the UI thread to confirm it has the main lock before the
 *     VICE thread tries to re-acquire it.
 * This guarantees the UI thread gets the lock every time it asks for it,
 * regardless of thread priorities.
 */

static pthread_mutex_t  s_main_lock     = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t  s_coord         = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t   s_vice_yielded  = PTHREAD_COND_INITIALIZER;
static pthread_cond_t   s_ui_has_lock   = PTHREAD_COND_INITIALIZER;
static bool             s_ui_waiting    = false;
static pthread_t        s_vice_thread_id = 0;

void mainlock_init(void)
{
    /* Initialised via static initialisers above. */
}

void mainlock_set_vice_thread(void)
{
    s_vice_thread_id = pthread_self();
    pthread_mutex_lock(&s_main_lock);
}

bool mainlock_is_vice_thread(void)
{
    return s_vice_thread_id != 0 &&
           pthread_equal(pthread_self(), s_vice_thread_id);
}

void mainlock_initiate_shutdown(void)
{
    /* Nothing needed; VICE exits via main_exit(). */
}

/*
 * Release the main lock and, if the UI thread is waiting, hand it the lock
 * and wait for acknowledgement before returning.  This prevents the VICE
 * thread (which runs at real-time priority) from immediately re-grabbing
 * the mutex before the normal-priority UI thread has a chance.
 */
void mainlock_yield_begin(void)
{
    if (!mainlock_is_vice_thread()) return;

    pthread_mutex_unlock(&s_main_lock);

    pthread_mutex_lock(&s_coord);
    if (s_ui_waiting) {
        /* Signal the UI thread that the main lock is now free. */
        pthread_cond_signal(&s_vice_yielded);
        /* Wait until the UI thread confirms it has taken the lock.
         * We must not try to re-acquire s_main_lock until the UI is done. */
        pthread_cond_wait(&s_ui_has_lock, &s_coord);
    }
    pthread_mutex_unlock(&s_coord);
}

void mainlock_yield_end(void)
{
    if (!mainlock_is_vice_thread()) return;
    pthread_mutex_lock(&s_main_lock);
}

void mainlock_yield(void)
{
    mainlock_yield_begin();
    mainlock_yield_end();
}

void mainlock_yield_and_sleep(tick_t ticks)
{
    if (!mainlock_is_vice_thread()) return;

    mainlock_yield_begin();
    tick_sleep(ticks);
    mainlock_yield_end();
}

/*
 * UI thread: acquire the main lock.
 * Registers intent, then waits for the VICE thread to yield via
 * mainlock_yield_begin().  Once signalled, grabs the lock and
 * acknowledges to VICE so it knows not to race us.
 */
void mainlock_obtain(void)
{
    if (mainlock_is_vice_thread()) return;

    pthread_mutex_lock(&s_coord);
    s_ui_waiting = true;

    /* Spin until we can take s_main_lock, waiting for VICE to yield. */
    while (pthread_mutex_trylock(&s_main_lock) != 0) {
        pthread_cond_wait(&s_vice_yielded, &s_coord);
    }

    s_ui_waiting = false;
    /* Acknowledge to VICE thread that we now hold the lock. */
    pthread_cond_signal(&s_ui_has_lock);
    pthread_mutex_unlock(&s_coord);
}

void mainlock_release(void)
{
    if (mainlock_is_vice_thread()) return;
    pthread_mutex_unlock(&s_main_lock);
}

#endif /* USE_VICE_THREAD */

/* -------------------------------------------------------------------------
 * lib debug pinpoint wrappers — needed when DEBUG is set (lib.h enables
 * LIB_DEBUG_PINPOINT which replaces lib_malloc/lib_strdup/lib_free with
 * *_pinpoint variants that carry caller info).
 * ---------------------------------------------------------------------- */

#ifdef LIB_DEBUG_PINPOINT

void *lib_malloc_pinpoint(size_t size, const char *name, unsigned int line)
{
    (void)name; (void)line;
    void *p = malloc(size);
    assert(p != NULL);
    return p;
}

void lib_free_pinpoint(void *p, const char *name, unsigned int line)
{
    (void)name; (void)line;
    free(p);
}

char *lib_strdup_pinpoint(const char *str, const char *name, unsigned int line)
{
    (void)name; (void)line;
    if (!str) return NULL;
    size_t len = strlen(str) + 1;
    char *copy = malloc(len);
    assert(copy != NULL);
    memcpy(copy, str, len);
    return copy;
}

#endif /* LIB_DEBUG_PINPOINT */

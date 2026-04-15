/**
 * \file   VICEInputQueue.c
 * \brief  Thread-safe input event queue implementation
 *
 * Fixed-size ring buffer.  The Cocoa thread writes via atomic
 * increment of the write index; the VICE thread reads and advances
 * the read index.  No mutexes — single-producer / single-consumer.
 */

#include "VICEInputQueue.h"

#include "keyboard.h"
#include "joystick.h"

#include <stdatomic.h>
#include <string.h>

#define QUEUE_CAPACITY 256

static VICEInputEvent  s_events[QUEUE_CAPACITY];
static _Atomic int     s_writeIdx = 0;
static          int    s_readIdx  = 0;   /* only written by VICE thread */

/* ---------------------------------------------------------------------- */

static void enqueue(const VICEInputEvent *ev)
{
    int w = atomic_load_explicit(&s_writeIdx, memory_order_relaxed);
    int next = (w + 1) % QUEUE_CAPACITY;

    /* Drop silently if full (should never happen at 256 slots / frame). */
    if (next == s_readIdx) {
        return;
    }

    s_events[w] = *ev;
    atomic_store_explicit(&s_writeIdx, next, memory_order_release);
}

/* ---------------------------------------------------------------------- */

void vixer_enqueue_key_matrix(int row, int col, int pressed)
{
    VICEInputEvent ev;
    ev.type = VIXER_EVENT_KEY_MATRIX;
    ev.data.matrix.row     = (int8_t)row;
    ev.data.matrix.col     = (int8_t)col;
    ev.data.matrix.pressed = (int8_t)pressed;
    enqueue(&ev);
}

void vixer_enqueue_joy_set(unsigned int port, uint16_t value)
{
    VICEInputEvent ev;
    ev.type = VIXER_EVENT_JOY_SET;
    ev.data.joy.port  = port;
    ev.data.joy.value = value;
    enqueue(&ev);
}

void vixer_drain_input_queue(void)
{
    int w = atomic_load_explicit(&s_writeIdx, memory_order_acquire);

    while (s_readIdx != w) {
        VICEInputEvent *ev = &s_events[s_readIdx];

        switch (ev->type) {
            case VIXER_EVENT_KEY_MATRIX:
                keyboard_set_keyarr(ev->data.matrix.row,
                                    ev->data.matrix.col,
                                    ev->data.matrix.pressed);
                break;
            case VIXER_EVENT_JOY_SET:
                joystick_set_value_absolute(ev->data.joy.port, ev->data.joy.value);
                break;
        }

        s_readIdx = (s_readIdx + 1) % QUEUE_CAPACITY;
    }
}

void vixer_clear_input_queue(void)
{
    int w = atomic_load_explicit(&s_writeIdx, memory_order_acquire);
    s_readIdx = w;
}

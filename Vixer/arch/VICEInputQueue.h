/**
 * \file   VICEInputQueue.h
 * \brief  Thread-safe input event queue: Cocoa → VICE thread
 *
 * The Cocoa main thread enqueues keyboard and joystick events via
 * vixer_enqueue_*.  On each vsync presync, the VICE thread drains
 * the queue via vixer_drain_input_queue(), calling the appropriate
 * VICE API functions.
 *
 * The queue is a simple fixed-capacity ring buffer protected by an
 * OSAtomic spinlock (lock-free for the common case).
 */

#ifndef VIXER_INPUT_QUEUE_H
#define VIXER_INPUT_QUEUE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    VIXER_EVENT_KEY_MATRIX   = 0,   /**< keyboard_set_keyarr(row, col, pressed) */
    VIXER_EVENT_JOY_SET      = 1,   /**< joystick_set_value_absolute */
} VICEInputEventType;

typedef struct {
    VICEInputEventType type;
    union {
        struct { int8_t row; int8_t col; int8_t pressed; } matrix; /**< KEY_MATRIX */
        struct { unsigned int port; uint16_t value; } joy;         /**< JOY_SET */
    } data;
} VICEInputEvent;

/**
 * Enqueue a direct C64 keyboard matrix event.
 * row/col are the C64 matrix coordinates; pressed=1 for key-down, 0 for key-up.
 * Called from the Cocoa main thread.
 */
void vixer_enqueue_key_matrix(int row, int col, int pressed);

/** Enqueue an absolute joystick value (called from Cocoa main thread). */
void vixer_enqueue_joy_set(unsigned int port, uint16_t value);

/** Drain all pending events into the VICE core (called from VICE thread). */
void vixer_drain_input_queue(void);

/** Discard all pending events (called on reset / window close). */
void vixer_clear_input_queue(void);

#ifdef __cplusplus
}
#endif

#endif /* VIXER_INPUT_QUEUE_H */

/**
 * \file   kbd.c
 * \brief  Vixer keyboard: macOS virtual keycodes → C64 keyboard matrix
 *
 * VICE is built with --enable-headlessui, so keymap_init() is a no-op
 * and the keyconvmap (used by keyboard_key_pressed) is never loaded.
 * We bypass that layer entirely and call keyboard_set_keyarr(row,col,val)
 * directly via the input queue.
 *
 * The C64 keyboard matrix (from data/C64/gtk3_sym.vkm):
 *   Row 0: DEL  RETURN  CRSR-RIGHT  F7   F1   F3   F5   CRSR-DOWN
 *   Row 1: 3    W       A           4    Z    S    E    LSHIFT
 *   Row 2: 5    R       D           6    C    F    T    X
 *   Row 3: 7    Y       G           8    B    H    U    V
 *   Row 4: 9    I       J           0    M    K    O    N
 *   Row 5: +    P       L           -    .    :    @    ,
 *   Row 6: £    *       ;           HOME RSHFT =   ↑    /
 *   Row 7: 1    ←       CTRL        2    SPC  CBM  Q    RUN/STOP
 *
 * CRSR-LEFT  = CRSR-RIGHT + LSHIFT (synthetic)
 * CRSR-UP    = CRSR-DOWN  + LSHIFT (synthetic)
 * F2/F4/F6/F8 = F1/F3/F5/F7 + LSHIFT (synthetic)
 */

#include "vice.h"
#include "kbd.h"
#include "keyboard.h"
#include "VICEInputQueue.h"

#include <Carbon/Carbon.h>  /* kVK_* constants */

/* C64 keyboard matrix row / column for each C64 key */
#define C64_ROW_DEL         0
#define C64_COL_DEL         0
#define C64_ROW_RETURN      0
#define C64_COL_RETURN      1
#define C64_ROW_CRSR_RIGHT  0
#define C64_COL_CRSR_RIGHT  2
#define C64_ROW_F7          0
#define C64_COL_F7          3
#define C64_ROW_F1          0
#define C64_COL_F1          4
#define C64_ROW_F3          0
#define C64_COL_F3          5
#define C64_ROW_F5          0
#define C64_COL_F5          6
#define C64_ROW_CRSR_DOWN   0
#define C64_COL_CRSR_DOWN   7

#define C64_ROW_LSHIFT      1
#define C64_COL_LSHIFT      7

#define C64_ROW_RSHIFT      6
#define C64_COL_RSHIFT      4

#define C64_ROW_CTRL        7
#define C64_COL_CTRL        2

#define C64_ROW_CBM         7
#define C64_COL_CBM         5

#define C64_ROW_SPACE       7
#define C64_COL_SPACE       4

#define C64_ROW_RUNSTOP     7
#define C64_COL_RUNSTOP     7

#define C64_ROW_HOME        6
#define C64_COL_HOME        3

/* --------------------------------------------------------------------------
 * Key entry: macOS virtual keycode → C64 matrix (row, col)
 * synthetic_shift:
 *   0  = no shift manipulation (pass host shift through)
 *   1  = force C64 LSHIFT before this key (CRSR-LEFT, F2, etc.)
 * --------------------------------------------------------------------------*/

typedef struct {
    unsigned short vk;
    int8_t row;
    int8_t col;
    int8_t synthetic_shift;
} VixerMatrixEntry;

/* --------------------------------------------------------------------------
 * Deshift table — US QWERTY physical Shift+key combos that produce a
 * character whose C64 position differs from what host-shift would give.
 *
 * When the host shift is down and the matching vk fires, we temporarily
 * release C64 shift, press the C64 key at (row,col), then restore shift.
 *
 * GTK VICE handles this by working at the keysym level (sees "asterisk"
 * not "8"); we replicate that logic here at the physical key level.
 *
 * US QWERTY mapping mismatches fixed by this table:
 *   Shift+8  → * (asterisk)  — C64 * is unshifted row 6 col 1
 *   Shift+=  → + (plus)      — C64 + is unshifted row 5 col 0
 *   Shift+2  → @ (at)        — C64 @ is unshifted row 5 col 6
 *   Shift+;  → : (colon)     — C64 : is unshifted row 5 col 5
 * --------------------------------------------------------------------------*/

typedef struct {
    unsigned short vk;
    int8_t row, col;
} VixerDeshiftEntry;

static const VixerDeshiftEntry s_deshift[] = {
    { kVK_ANSI_8,         6, 1 },  /* Shift+8  → C64 * (row 6 col 1) */
    { kVK_ANSI_Equal,     5, 0 },  /* Shift+=  → C64 + (row 5 col 0) */
    { kVK_ANSI_2,         5, 6 },  /* Shift+2  → C64 @ (row 5 col 6) */
    { kVK_ANSI_Semicolon, 5, 5 },  /* Shift+;  → C64 : (row 5 col 5) */
    { 0xFFFF,            -1,-1 }   /* sentinel */
};

static const VixerDeshiftEntry *find_deshift_entry(unsigned short vk)
{
    for (const VixerDeshiftEntry *e = s_deshift; e->vk != 0xFFFF; ++e)
        if (e->vk == vk) return e;
    return NULL;
}

/* Track which host shift keys are physically held, so we can restore them
   after a deshift key is released. */
static int s_lshift_down = 0;
static int s_rshift_down = 0;

/* Per-keycode flag: was this key last pressed via the deshift path? (vk < 128) */
static uint8_t s_deshifted[128];

/* Was the last ' press done as Shift+' → " (C64 row 7 col 3) rather than ' (row 3 col 0)? */
static int s_quote_as_dquote = 0;

static const VixerMatrixEntry s_matrix[] = {
    /* Letters */
    { kVK_ANSI_A, 1, 2, 0 }, { kVK_ANSI_B, 3, 4, 0 }, { kVK_ANSI_C, 2, 4, 0 },
    { kVK_ANSI_D, 2, 2, 0 }, { kVK_ANSI_E, 1, 6, 0 }, { kVK_ANSI_F, 2, 5, 0 },
    { kVK_ANSI_G, 3, 2, 0 }, { kVK_ANSI_H, 3, 5, 0 }, { kVK_ANSI_I, 4, 1, 0 },
    { kVK_ANSI_J, 4, 2, 0 }, { kVK_ANSI_K, 4, 5, 0 }, { kVK_ANSI_L, 5, 2, 0 },
    { kVK_ANSI_M, 4, 4, 0 }, { kVK_ANSI_N, 4, 7, 0 }, { kVK_ANSI_O, 4, 6, 0 },
    { kVK_ANSI_P, 5, 1, 0 }, { kVK_ANSI_Q, 7, 6, 0 }, { kVK_ANSI_R, 2, 1, 0 },
    { kVK_ANSI_S, 1, 5, 0 }, { kVK_ANSI_T, 2, 6, 0 }, { kVK_ANSI_U, 3, 6, 0 },
    { kVK_ANSI_V, 3, 7, 0 }, { kVK_ANSI_W, 1, 1, 0 }, { kVK_ANSI_X, 2, 7, 0 },
    { kVK_ANSI_Y, 3, 1, 0 }, { kVK_ANSI_Z, 1, 4, 0 },

    /* Digits */
    { kVK_ANSI_0, 4, 3, 0 }, { kVK_ANSI_1, 7, 0, 0 }, { kVK_ANSI_2, 7, 3, 0 },
    { kVK_ANSI_3, 1, 0, 0 }, { kVK_ANSI_4, 1, 3, 0 }, { kVK_ANSI_5, 2, 0, 0 },
    { kVK_ANSI_6, 2, 3, 0 }, { kVK_ANSI_7, 3, 0, 0 }, { kVK_ANSI_8, 3, 3, 0 },
    { kVK_ANSI_9, 4, 0, 0 },

    /* Special/navigation */
    { kVK_Return,           C64_ROW_RETURN,      C64_COL_RETURN,      0 },
    { kVK_ANSI_KeypadEnter, C64_ROW_RETURN,      C64_COL_RETURN,      0 },
    { kVK_Delete,           C64_ROW_DEL,         C64_COL_DEL,         0 },  /* INST/DEL */
    { kVK_ForwardDelete,    C64_ROW_DEL,         C64_COL_DEL,         1 },  /* INSERT = DEL+SHIFT */
    { kVK_Space,            C64_ROW_SPACE,       C64_COL_SPACE,       0 },
    { kVK_Escape,           C64_ROW_RUNSTOP,     C64_COL_RUNSTOP,     0 },  /* RUN/STOP */
    { kVK_Home,             C64_ROW_HOME,        C64_COL_HOME,        0 },  /* CLR/HOME */

    /* Function keys — F2/F4/F6/F8 are F1/F3/F5/F7 + synthetic shift */
    { kVK_F1, C64_ROW_F1, C64_COL_F1, 0 },
    { kVK_F2, C64_ROW_F1, C64_COL_F1, 1 },
    { kVK_F3, C64_ROW_F3, C64_COL_F3, 0 },
    { kVK_F4, C64_ROW_F3, C64_COL_F3, 1 },
    { kVK_F5, C64_ROW_F5, C64_COL_F5, 0 },
    { kVK_F6, C64_ROW_F5, C64_COL_F5, 1 },
    { kVK_F7, C64_ROW_F7, C64_COL_F7, 0 },
    { kVK_F8, C64_ROW_F7, C64_COL_F7, 1 },

    /* Cursor keys — Left/Up need synthetic LSHIFT */
    { kVK_RightArrow, C64_ROW_CRSR_RIGHT, C64_COL_CRSR_RIGHT, 0 },
    { kVK_LeftArrow,  C64_ROW_CRSR_RIGHT, C64_COL_CRSR_RIGHT, 1 },
    { kVK_DownArrow,  C64_ROW_CRSR_DOWN,  C64_COL_CRSR_DOWN,  0 },
    { kVK_UpArrow,    C64_ROW_CRSR_DOWN,  C64_COL_CRSR_DOWN,  1 },

    /* Punctuation */
    { kVK_ANSI_Minus,        5, 3, 0 },  /* -       → C64 -      */
    { kVK_ANSI_Equal,        6, 5, 0 },  /* =       → C64 =      */
    { kVK_ANSI_LeftBracket,  5, 5, 0 },  /* [       → C64 : (unshifted); Shift+[ handled by deshift if needed */
    { kVK_ANSI_RightBracket, 6, 2, 0 },  /* ]       → C64 ;      */
    { kVK_ANSI_Semicolon,    6, 2, 0 },  /* ;       → C64 ;      */
    { kVK_ANSI_Comma,        5, 7, 0 },  /* ,       → C64 ,      */
    { kVK_ANSI_Period,       5, 4, 0 },  /* .       → C64 .      */
    { kVK_ANSI_Slash,        6, 7, 0 },  /* /       → C64 /      */
    { kVK_ANSI_Backslash,    6, 0, 0 },  /* \       → C64 £      */
    { kVK_ANSI_Grave,        7, 1, 0 },  /* `       → C64 ← arrow-left */
    /* ' (apostrophe): C64 ' is Shift+7 on the C64 keyboard (row 3 col 0 + LSHIFT) */
    { kVK_ANSI_Quote,        3, 0, 1 },  /* '       → C64 ' (Shift+7); Shift+' → same */

    /* Modifier keys */
    { kVK_Shift,        C64_ROW_LSHIFT, C64_COL_LSHIFT, 0 },
    { kVK_RightShift,   C64_ROW_RSHIFT, C64_COL_RSHIFT, 0 },
    { kVK_Control,      C64_ROW_CTRL,   C64_COL_CTRL,   0 },
    { kVK_RightControl, C64_ROW_CTRL,   C64_COL_CTRL,   0 },
    { kVK_Command,      C64_ROW_CBM,    C64_COL_CBM,    0 },  /* Left ⌘ = CBM key */

    { 0xFFFF, -1, -1, 0 }   /* sentinel */
};

/*
 * Look up a macOS virtual keycode in the matrix table.
 * Returns the matching entry, or NULL if the key has no C64 mapping.
 */
static const VixerMatrixEntry *find_entry(unsigned short vk)
{
    for (const VixerMatrixEntry *e = s_matrix; e->vk != 0xFFFF; ++e) {
        if (e->vk == vk) return e;
    }
    return NULL;
}

/*
 * Send a C64 keyboard matrix event, optionally managing a synthetic
 * LSHIFT press/release around it (for CRSR-LEFT, CRSR-UP, F2, F4, F6, F8,
 * INSERT, and anything else that needs a forced shift on the C64 side
 * regardless of the host shift state).
 *
 * When pressed=1 and synthetic_shift=1:
 *   1. Press C64 LSHIFT
 *   2. Press the key
 * When pressed=0 and synthetic_shift=1:
 *   1. Release the key
 *   2. Release C64 LSHIFT
 */
void vixer_enqueue_c64_key(unsigned short macKeyCode, int pressed)
{
    /* Track host shift keys so deshift logic knows what to restore. */
    if (macKeyCode == kVK_Shift)       s_lshift_down = pressed;
    if (macKeyCode == kVK_RightShift)  s_rshift_down = pressed;

    const VixerMatrixEntry *e = find_entry(macKeyCode);
    if (!e) return;

    /* Special case: Shift+' → C64 " (Shift+2, row 7 col 3)
       Unshifted '   → C64 '  (synthetic Shift+7, handled by synthetic_shift below)
       C64 LSHIFT is already active because kVK_Shift was processed above. */
    if (macKeyCode == kVK_ANSI_Quote) {
        if (pressed) {
            if (s_lshift_down || s_rshift_down) {
                /* Host shift is held: route to C64 2 key — C64 shift already active → " */
                vixer_enqueue_key_matrix(7, 3, 1);
                s_quote_as_dquote = 1;
            } else {
                /* No host shift: synthetic Shift+7 → C64 ' */
                vixer_enqueue_key_matrix(C64_ROW_LSHIFT, C64_COL_LSHIFT, 1);
                vixer_enqueue_key_matrix(3, 0, 1);
                s_quote_as_dquote = 0;
            }
        } else {
            if (s_quote_as_dquote) {
                vixer_enqueue_key_matrix(7, 3, 0);
                s_quote_as_dquote = 0;
            } else {
                vixer_enqueue_key_matrix(3, 0, 0);
                vixer_enqueue_key_matrix(C64_ROW_LSHIFT, C64_COL_LSHIFT, 0);
            }
        }
        return;
    }

    if (e->synthetic_shift) {
        /* synthetic_shift: force C64 LSHIFT around this key regardless of
           host shift state (used for CRSR-LEFT, CRSR-UP, F2, F4, F6, F8,
           INSERT, and the apostrophe → C64-' mapping). */
        if (pressed) {
            vixer_enqueue_key_matrix(C64_ROW_LSHIFT, C64_COL_LSHIFT, 1);
            vixer_enqueue_key_matrix(e->row, e->col, 1);
        } else {
            vixer_enqueue_key_matrix(e->row, e->col, 0);
            vixer_enqueue_key_matrix(C64_ROW_LSHIFT, C64_COL_LSHIFT, 0);
        }
        return;
    }

    /* Deshift: host-shift is held, but this key maps to an unshifted C64
       key at a different matrix position (e.g. Shift+8 → C64 * not C64 '(').
       Release C64 shifts, press the C64 key, then restore shifts on release. */
    if (pressed && (s_lshift_down || s_rshift_down) && macKeyCode < 128) {
        const VixerDeshiftEntry *d = find_deshift_entry(macKeyCode);
        if (d) {
            if (s_lshift_down) vixer_enqueue_key_matrix(C64_ROW_LSHIFT, C64_COL_LSHIFT, 0);
            if (s_rshift_down) vixer_enqueue_key_matrix(C64_ROW_RSHIFT, C64_COL_RSHIFT, 0);
            vixer_enqueue_key_matrix(d->row, d->col, 1);
            s_deshifted[macKeyCode] = 1;
            return;
        }
    }
    if (!pressed && macKeyCode < 128 && s_deshifted[macKeyCode]) {
        const VixerDeshiftEntry *d = find_deshift_entry(macKeyCode);
        s_deshifted[macKeyCode] = 0;
        if (d) {
            vixer_enqueue_key_matrix(d->row, d->col, 0);
            /* Restore whichever host shift keys are still held. */
            if (s_lshift_down) vixer_enqueue_key_matrix(C64_ROW_LSHIFT, C64_COL_LSHIFT, 1);
            if (s_rshift_down) vixer_enqueue_key_matrix(C64_ROW_RSHIFT, C64_COL_RSHIFT, 1);
        }
        return;
    }

    /* Normal pass-through. */
    vixer_enqueue_key_matrix(e->row, e->col, pressed);
}

/* Required stubs */
int kbd_arch_init(void) { return 0; }
signed long kbd_arch_keyname_to_keynum(char *keyname) { (void)keyname; return 0; }
const char *kbd_arch_keynum_to_keyname(signed long keynum) { (void)keynum; return ""; }
void kbd_arch_set_hotkey(int id, int sym, int mod) { (void)id; (void)sym; (void)mod; }
void kbd_initialize_numpad_joykeys(int *joykeys) { (void)joykeys; }


/**
 * \file   kbd.h
 * \brief  Vixer keyboard arch header
 */

#ifndef VIXER_KBD_H
#define VIXER_KBD_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Translate a macOS virtual keycode (NSEvent.keyCode) into C64 matrix
 * event(s) and enqueue them.  pressed=1 for key-down, 0 for key-up.
 * Keys that require a synthetic LSHIFT (CRSR-LEFT, CRSR-UP, F2, F4,
 * F6, F8, INSERT) automatically enqueue the shift event too.
 */
void vixer_enqueue_c64_key(unsigned short macKeyCode, int pressed);

/* Required by VICE build system */
int kbd_arch_init(void);
signed long kbd_arch_keyname_to_keynum(char *keyname);
const char *kbd_arch_keynum_to_keyname(signed long keynum);
void kbd_arch_set_hotkey(int id, int sym, int mod);

#ifdef __cplusplus
}
#endif

#endif /* VIXER_KBD_H */

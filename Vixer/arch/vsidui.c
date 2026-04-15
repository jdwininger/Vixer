/**
 * \file   vsidui.c
 * \brief  Vixer VSID (SID player) UI stubs.
 *
 * VSID is a separate "machine" in VICE; Vixer targets standard C64 (x64sc).
 * All vsid_ui_* symbols are stubs that satisfy the linker.
 */

#include "vice.h"

#include <stdio.h>
#include <stdint.h>

#include "ui.h"
#include "hvsc.h"
#include "vsidui.h"

void vsid_ui_close(void)             { hvsc_exit(); }
void vsid_ui_display_author(const char *a)         { (void)a; }
void vsid_ui_display_copyright(const char *c)      { (void)c; }
void vsid_ui_display_irqtype(const char *i)        { (void)i; }
void vsid_ui_display_name(const char *n)           { (void)n; }
void vsid_ui_display_nr_of_tunes(int c)            { (void)c; }
void vsid_ui_display_sid_model(int m)              { (void)m; }
void vsid_ui_display_sync(int s)                   { (void)s; }
void vsid_ui_display_time(unsigned int d)          { (void)d; }
void vsid_ui_display_tune_nr(int n)                { (void)n; }
void vsid_ui_setdrv(char *t)                       { (void)t; }
void vsid_ui_set_default_tune(int n)               { (void)n; }
void vsid_ui_set_driver_addr(uint16_t a)           { (void)a; }
void vsid_ui_set_load_addr(uint16_t a)             { (void)a; }
void vsid_ui_set_init_addr(uint16_t a)             { (void)a; }
void vsid_ui_set_play_addr(uint16_t a)             { (void)a; }
void vsid_ui_set_data_size(uint16_t s)             { (void)s; }
int  vsid_ui_init(void)                            { return 0; }

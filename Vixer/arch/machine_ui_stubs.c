/**
 * \file   machine_ui_stubs.c
 * \brief  UI stubs for all VICE machines other than C64/C64SC.
 *
 * Vixer targets x64sc only. The VICE arch library includes UI init symbols
 * for every supported machine; these stubs satisfy the linker.
 */

#include "vice.h"

#include <stdio.h>

#include "ui.h"

/* --- C64 DTV ----------------------------------------------------------- */
#include "c64ui.h"
int  c64dtvui_init_early(void) { return 0; }
int  c64dtvui_init(void)       { return 0; }
void c64dtvui_shutdown(void)   {}

/* --- SCPU64 (SuperCPU) ------------------------------------------------- */
int  scpu64ui_init_early(void) { return 0; }
int  scpu64ui_init(void)       { return 0; }
void scpu64ui_shutdown(void)   {}

/* --- C128 -------------------------------------------------------------- */
#include "c128ui.h"
int  c128ui_init_early(void)   { return 0; }
int  c128ui_init(void)         { return 0; }
void c128ui_shutdown(void)     {}

/* --- VIC-20 ------------------------------------------------------------- */
#include "vic20ui.h"
int  vic20ui_init_early(void)  { return 0; }
int  vic20ui_init(void)        { return 0; }
void vic20ui_shutdown(void)    {}

/* --- PET --------------------------------------------------------------- */
#include "petui.h"
int  petui_init_early(void)    { return 0; }
int  petui_init(void)          { return 0; }
void petui_shutdown(void)      {}

/* --- Plus/4 ------------------------------------------------------------- */
#include "plus4ui.h"
int  plus4ui_init_early(void)  { return 0; }
int  plus4ui_init(void)        { return 0; }
void plus4ui_shutdown(void)    {}

/* --- CBM-II (CBM 5x0 / 6x0/7x0) --------------------------------------- */
#include "cbm2ui.h"
int  cbm2ui_init_early(void)   { return 0; }
int  cbm2ui_init(void)         { return 0; }
void cbm2ui_shutdown(void)     {}

int  cbm5x0ui_init_early(void) { return 0; }
int  cbm5x0ui_init(void)       { return 0; }
void cbm5x0ui_shutdown(void)   {}

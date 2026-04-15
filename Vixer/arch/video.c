/**
 * \file   video.c
 * \brief  Vixer Cocoa/Metal video canvas implementation
 *
 * Implements the VICE video arch API.  Each frame, video_canvas_refresh
 * converts the 8-bpp palette-indexed draw_buffer to a 32-bpp RGBA buffer
 * and delivers it to VICEEmulator via the canvas's frameCallback.
 *
 * All functions are called from the VICE emulation thread.
 */

#include "vice.h"

#include <stdlib.h>
#include <string.h>

#include "cmdline.h"
#include "lib.h"
#include "log.h"
#include "machine.h"
#include "palette.h"
#include "resources.h"
#include "video.h"
#include "videoarch.h"


/* -------------------------------------------------------------------------
 * Command-line options / resources (none needed at this layer)
 * ---------------------------------------------------------------------- */

static const cmdline_option_t cmdline_options[] = {
    CMDLINE_LIST_END
};

static const resource_int_t resources_int[] = {
    RESOURCE_INT_LIST_END
};


/* -------------------------------------------------------------------------
 * VICE video arch API
 * ---------------------------------------------------------------------- */

/** Return the currently active video chip (always VIC-II for C64). */
int video_arch_get_active_chip(void)
{
    return VIDEO_CHIP_VICII;
}

/** Called by the VICE core when a new canvas is being set up. */
void video_arch_canvas_init(struct video_canvas_s *canvas)
{
    canvas->rgbaBuffer     = NULL;
    canvas->rgbaBufferSize = 0;
    canvas->frameCallback  = NULL;
    canvas->callbackContext = NULL;
}

int video_arch_cmdline_options_init(void)
{
    if (machine_class != VICE_MACHINE_VSID) {
        return cmdline_register_options(cmdline_options);
    }
    return 0;
}

int video_arch_resources_init(void)
{
    if (machine_class != VICE_MACHINE_VSID) {
        return resources_register_int(resources_int);
    }
    return 0;
}

void video_arch_resources_shutdown(void)
{
}

/**
 * Called by the VICE core to create the display canvas.
 *
 * \p width and \p height are the requested raster size; we copy them back
 * unchanged since we let Metal scale on the GPU side.
 */
video_canvas_t *video_canvas_create(video_canvas_t *canvas,
                                    unsigned int *width,
                                    unsigned int *height,
                                    int mapped)
{
    (void)mapped;

    video_arch_canvas_init(canvas);
    canvas->videoconfig->rendermode = VIDEO_RENDER_PAL_NTSC_1X1;
    video_canvas_set_palette(canvas, canvas->palette);

    canvas->created = 1;

    // Notify the ObjC++ layer — this sets the frame callback on the canvas.
    vixer_emulator_canvas_created(canvas);
    return canvas;
}

/**
 * Called by the VICE core when the canvas dimensions change at runtime
 * (e.g. border mode toggles).  We free the scratch buffer so it is
 * reallocated at the correct size on the next refresh.
 */
void video_canvas_resize(video_canvas_t *canvas, char resize_canvas)
{
    (void)resize_canvas;

    lib_free(canvas->rgbaBuffer);
    canvas->rgbaBuffer     = NULL;
    canvas->rgbaBufferSize = 0;
}

/**
 * Called every frame by the VICE core with the blit region.
 *
 * Steps:
 *  1. Ensure the RGBA scratch buffer is large enough.
 *  2. Call video_canvas_render() to palette-convert to RGBA.
 *  3. Invoke frameCallback so VICEEmulator can upload to Metal.
 */
void video_canvas_refresh(video_canvas_t *canvas,
                          unsigned int xs, unsigned int ys,
                          unsigned int xi, unsigned int yi,
                          unsigned int w,  unsigned int h)
{
    if (!canvas || !canvas->created || !canvas->frameCallback) {
        return;
    }

    /* Guard: the draw buffer pixel data may not exist yet (e.g. during
       the first video_canvas_refresh_all from raster_realize). */
    if (!canvas->draw_buffer || !canvas->draw_buffer->draw_buffer) {
        return;
    }

    if (w == 0 || h == 0) {
        return;
    }

    unsigned int required = w * h * 4;
    if (canvas->rgbaBufferSize < required) {
        lib_free(canvas->rgbaBuffer);
        canvas->rgbaBuffer     = (uint8_t *)lib_malloc(required);
        canvas->rgbaBufferSize = required;
    }

    /* Convert the palette-indexed draw_buffer region to 32-bpp RGBA.
       xi/yi are destination offsets within the output buffer.  We always
       render with xi=0, yi=0 so that the image starts at byte 0 of
       rgbaBuffer, matching what we upload to the Metal texture. */
    video_canvas_render(canvas,
                        canvas->rgbaBuffer,
                        (int)w, (int)h,
                        (int)xs, (int)ys,
                        0, 0,
                        (int)(w * 4));

    canvas->frameCallback(canvas->callbackContext,
                          canvas->rgbaBuffer,
                          w,
                          h);
}

void video_canvas_destroy(video_canvas_t *canvas)
{
    if (canvas) {
        lib_free(canvas->rgbaBuffer);
        canvas->rgbaBuffer     = NULL;
        canvas->rgbaBufferSize = 0;
    }
}

/* -------------------------------------------------------------------------
 * Additional video arch stubs
 * ---------------------------------------------------------------------- */

/**
 * Called by the VICE core to ask whether the canvas can be resized.
 * We always allow it (Metal handles any resolution).
 */
char video_canvas_can_resize(video_canvas_t *canvas)
{
    (void)canvas;
    return 1;
}

/**
 * Called after the palette is computed to let the arch update its
 * colour-conversion tables.  The headless render path doesn't need a
 * hardware palette, so this is a no-op.
 */
int video_canvas_set_palette(struct video_canvas_s *canvas,
                              struct palette_s *palette)
{
    if (!canvas || !palette) return -1;
    canvas->palette = palette;

    /* Translate the VICE palette into physical 32-bit RGBA colors.
       Mirrors the GTK3 opengl_renderer approach: R in byte 0,
       G in byte 1, B in byte 2, A=0xff in byte 3 (RGBA8 little-endian).
       This matches the MTLPixelFormatRGBA8Unorm texture we upload to. */
    video_render_color_tables_t *ct = &canvas->videoconfig->color_tables;
    for (int i = 0; i < palette->num_entries; i++) {
        palette_entry_t *c = &palette->entries[i];
        uint32_t rgba = (uint32_t)c->red
                      | ((uint32_t)c->green << 8)
                      | ((uint32_t)c->blue  << 16)
                      | (0xffU               << 24);
        video_render_setphysicalcolor(canvas->videoconfig, i, rgba, 32);
    }

    /* Raw RGB lookup tables for the PAL/NTSC renderer. */
    for (int i = 0; i < 256; i++) {
        video_render_setrawrgb(ct, i, i, (uint32_t)i << 8, (uint32_t)i << 16);
    }
    video_render_setrawalpha(ct, 0xffU << 24);

    video_render_initraw(canvas->videoconfig);
    return 0;
}

/** Called during machine_shutdown to tear down the video subsystem. */
void video_shutdown(void)
{
}

/** Called from machine_init to initialise the video subsystem. */
int video_init(void)
{
    return 0;
}

/* vicii non-sc stub — viciisc does not use this code path */
uint8_t vicii_read_phi1_lowlevel(void)
{
    return 0;
}

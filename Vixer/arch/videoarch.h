/**
 * \file   videoarch.h
 * \brief  Vixer (Cocoa/Metal) video canvas definition
 *
 * Extends the generic VICE video_canvas_s with a pointer to the
 * Cocoa-side frame-delivery callback used by VICEEmulator.
 */

#ifndef VICE_VIDEOARCH_H
#define VICE_VIDEOARCH_H

#include "video.h"
/* tick_t is defined in archdep_tick.h (via arch/shared), included here so
 * that the video_canvas_t struct compiles without requiring callers to
 * pre-include archdep.h. */
#include "archdep_tick.h"

/**
 * Frame-ready callback type.
 *
 * Called from the VICE thread each time a completed RGBA frame is
 * available.  \p context is the opaque pointer stored in
 * video_canvas_t.callbackContext (typically a bridged VICEEmulator*).
 * \p rgbaBytes points to a width*height*4 byte RGBA buffer that is
 * only valid for the duration of the call.
 */
typedef void (*VICEFrameReadyCallback)(void *context,
                                       const uint8_t *rgbaBytes,
                                       unsigned int width,
                                       unsigned int height);

typedef struct video_canvas_s {

    /** \brief Nonzero once the canvas has been fully realised. */
    unsigned int created;

    /** \brief Rendering configuration as seen by the emulator core. */
    struct video_render_config_s *videoconfig;

    /** \brief Tracks CRT type changes. */
    int crt_type;

    /** \brief Drawing buffer as seen by the emulator core. */
    struct draw_buffer_s *draw_buffer;

    /** \brief Display window as seen by the emulator core. */
    struct viewport_s *viewport;

    /** \brief Machine screen geometry as seen by the emulator core. */
    struct geometry_s *geometry;

    /** \brief Color palette for palette → RGBA conversion. */
    struct palette_s *palette;

    /** \brief Used to limit frame rate under warp. */
    tick_t warp_next_render_tick;

    /* ------------------------------------------------------------------ */
    /* Vixer extensions                                                     */

    /** \brief  RGBA scratch buffer; allocated lazily in video_canvas_refresh. */
    uint8_t *rgbaBuffer;

    /** \brief  Size of rgbaBuffer in bytes (width * height * 4). */
    unsigned int rgbaBufferSize;

    /** \brief  Called each frame with the converted RGBA image. */
    VICEFrameReadyCallback frameCallback;

    /** \brief  Opaque pointer forwarded to frameCallback (bridged VICEEmulator*). */
    void *callbackContext;

} video_canvas_t;

typedef struct vice_renderer_backend_s {
} vice_renderer_backend_t;

/**
 * Called by video_canvas_create once the canvas is ready.
 * Implemented in VICEEmulator.mm; declared here so the plain-C video.c
 * can call it without including any ObjC headers.
 */
extern void vixer_emulator_canvas_created(struct video_canvas_s *canvas);

#endif /* VICE_VIDEOARCH_H */

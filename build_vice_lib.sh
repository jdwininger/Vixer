#!/bin/bash
# build_vice_lib.sh
#
# Configures and builds VICE 3.10 as a static library for use by the Vixer
# Xcode project.  Run this from the workspace root (alongside vice-3.10/).
#
# Output: libvice_x64sc.a  (workspace root)
#
# The library contains every VICE object needed to run x64sc EXCEPT the
# arch layer (arch/headless/).  Vixer/arch/ provides those symbols instead.
#
# Usage:
#   ./build_vice_lib.sh [--force-reconfigure]
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
VICE_SRC="${SCRIPT_DIR}/vice-3.10"
OUTPUT="${SCRIPT_DIR}/libvice_x64sc.a"
WORK_DIR="${SCRIPT_DIR}/.vice_objects"

# ---------------------------------------------------------------------------
# Use the Command Line Tools make instead of the Xcode shim, so that
# recursive $(MAKE) invocations use a path without spaces.
# ---------------------------------------------------------------------------
CLT_MAKE="/Library/Developer/CommandLineTools/usr/bin/make"
if [ -x "${CLT_MAKE}" ]; then
    export MAKE="${CLT_MAKE}"
    MAKE_CMD="${CLT_MAKE}"
else
    MAKE_CMD="make"
fi

# ---------------------------------------------------------------------------
# Detect architecture
# ---------------------------------------------------------------------------
ARCH="$(uname -m)"
if [ "${ARCH}" = "arm64" ]; then
    TARGET_ARCH="arm64"
    MIN_OS="14.0"
else
    TARGET_ARCH="x86_64"
    MIN_OS="14.0"
fi

CFLAGS_ARCH="-arch ${TARGET_ARCH} -mmacosx-version-min=${MIN_OS}"
CXXFLAGS_ARCH="-arch ${TARGET_ARCH} -mmacosx-version-min=${MIN_OS}"

# ---------------------------------------------------------------------------
# Step 1: Configure if needed (or if --force-reconfigure was passed)
# ---------------------------------------------------------------------------
RECONFIGURE=0
if [ "${1:-}" = "--force-reconfigure" ]; then
    RECONFIGURE=1
fi

cd "${VICE_SRC}"

if [ ! -f src/config.h ] || [ "${RECONFIGURE}" = "1" ]; then
    echo "==> Configuring VICE..."
    ./configure \
        --enable-headlessui \
        --without-alsa \
        --without-pulse \
        --without-sdlsound \
        --without-oss \
        --disable-nls \
        --disable-pdf-docs \
        --disable-html-docs \
        --with-resid \
        --with-fastsid \
        --disable-debug \
        --enable-x64sc \
        --without-libcurl \
        CC=clang \
        CXX=clang++ \
        CFLAGS="-O2 ${CFLAGS_ARCH}" \
        CXXFLAGS="-O2 ${CXXFLAGS_ARCH}" \
        2>&1
fi

# ---------------------------------------------------------------------------
# Step 2: Build each library subdirectory (skip arch/headless — Vixer
#         provides those symbols; skip tools/buildtools)
# ---------------------------------------------------------------------------
echo "==> Building VICE library subdirectories..."

# arch/shared must come first (archdep helpers, CoreAudio sound driver)
SHARED_DIRS="arch/shared arch/shared/sounddrv arch/shared/hotkeys"

# Core library directories needed by x64sc
# NOTE: Only viciisc (not vicii) is used by x64sc — exclude vicii to avoid
# duplicate symbol conflicts with viciisc objects.
CORE_DIRS="resid joyport drive vdrive fsdevice diskimage iecbus serial \
           parallel tape imagecontents fileio video raster viciisc \
           gfxoutputdrv printerdrv rs232drv samplerdrv sid monitor core \
           userport tapeport diag c64 lib lib/libzmbv hvsc datasette"

for subdir in ${SHARED_DIRS} ${CORE_DIRS}; do
    dir="src/${subdir}"
    if [ -d "${dir}" ] && [ -f "${dir}/Makefile" ]; then
        echo "  making ${subdir}..."
        "${MAKE_CMD}" -C "${dir}" --no-print-directory -j"$(sysctl -n hw.ncpu)" 2>&1 \
            | grep -v "^make\[" || true
    fi
done

# ---------------------------------------------------------------------------
# Step 3: Build the top-level src/*.o (base_sources) without final linking.
#         We override PROGRAMS to prevent the link step.
# ---------------------------------------------------------------------------
echo "==> Building top-level VICE source objects..."
"${MAKE_CMD}" -C src --no-print-directory -j"$(sysctl -n hw.ncpu)" \
    x64sc_OBJECTS="" PROGRAMS="" AM_LDFLAGS="" \
    $("${MAKE_CMD}" -C src -npq 2>/dev/null | grep "^[a-zA-Z_].*\.o:" \
      | grep -v "arch\|tools\|buildtools" \
      | cut -d: -f1 | tr '\n' ' ') 2>/dev/null || true

# Compile top-level sources directly (robust fallback)
echo "==> Compiling top-level VICE base sources..."
VICE_CFLAGS=$("${MAKE_CMD}" -C src -p 2>/dev/null | grep "^CFLAGS\s*=" | head -1 \
    | sed 's/^CFLAGS\s*=\s*//' || true)
if [ -z "${VICE_CFLAGS}" ]; then
    # Fallback: build manually using a known-good set of flags
    INCLUDE_DIRS=""
    for d in src src/c64 src/viciisc src/drive src/tape src/diskimage \
              src/sid src/monitor src/core src/raster src/video \
              src/arch/shared; do
        INCLUDE_DIRS="${INCLUDE_DIRS} -I${d}"
    done
    HAVE_CONFIG="-DHAVE_CONFIG_H"

    for src_file in src/*.c; do
        obj_file="${src_file%.c}.o"
        if [ ! -f "${obj_file}" ]; then
            clang -c -O2 ${CFLAGS_ARCH} ${HAVE_CONFIG} \
                -I. -Isrc ${INCLUDE_DIRS} \
                -o "${obj_file}" "${src_file}" 2>/dev/null || true
        fi
    done
fi

# ---------------------------------------------------------------------------
# Step 4: Combine all object files into a single static archive
# ---------------------------------------------------------------------------
echo "==> Combining into ${OUTPUT}..."

rm -rf "${WORK_DIR}"
mkdir -p "${WORK_DIR}"

# ---------------------------------------------------------------------------
# Step 4: Combine all object files into a single static archive
#
# Use an explicit whitelist of libraries that x64sc actually links against
# (derived from x64sc_libs in src/Makefile.am) to avoid pulling in objects
# from other emulator variants (c64dtv, c128, vsid, etc.) which would clash
# with the x64sc-specific objects.
# ---------------------------------------------------------------------------
echo "==> Combining into ${OUTPUT}..."

rm -rf "${WORK_DIR}"
mkdir -p "${WORK_DIR}"

SRC="${VICE_SRC}/src"

# Explicit list of .a files that make up the x64sc link (order mirrors Makefile.am).
# Header: arch/shared libraries
# Core emulation
# c64-specific (sc variants only — NOT libc64.a which has c128/dtv c64mem)
# VIC-II: viciisc only (NOT libvicii.a to avoid duplicate symbols)
# All other subsystems
X64SC_LIBS="
    ${SRC}/arch/shared/libarchdep.a
    ${SRC}/arch/shared/sounddrv/libsounddrv.a
    ${SRC}/tapeport/libtapeport.a
    ${SRC}/c64/libc64sc.a
    ${SRC}/c64/libc64scstubs.a
    ${SRC}/c64/cart/libc64cart.a
    ${SRC}/c64/cart/libc64cartsystem.a
    ${SRC}/c64/cart/libc64commoncart.a
    ${SRC}/datasette/libdatasette.a
    ${SRC}/drive/iec/libdriveiec.a
    ${SRC}/drive/iecieee/libdriveiecieee.a
    ${SRC}/drive/iec/c64exp/libdriveiecc64exp.a
    ${SRC}/drive/ieee/libdriveieee.a
    ${SRC}/drive/libdrive.a
    ${SRC}/drive/tcbm/libdrivetcbm.a
    ${SRC}/lib/p64/libp64.a
    ${SRC}/iecbus/libiecbus.a
    ${SRC}/parallel/libparallel.a
    ${SRC}/vdrive/libvdrive.a
    ${SRC}/sid/libsid.a
    ${SRC}/monitor/libmonitor.a
    ${SRC}/joyport/libjoyport.a
    ${SRC}/samplerdrv/libsamplerdrv.a
    ${SRC}/arch/shared/mididrv/libmididrv.a
    ${SRC}/arch/shared/socketdrv/libsocketdrv.a
    ${SRC}/arch/shared/hwsiddrv/libhwsiddrv.a
    ${SRC}/gfxoutputdrv/libgfxoutputdrv.a
    ${SRC}/printerdrv/libprinterdrv.a
    ${SRC}/diskimage/libdiskimage.a
    ${SRC}/fsdevice/libfsdevice.a
    ${SRC}/tape/libtape.a
    ${SRC}/fileio/libfileio.a
    ${SRC}/serial/libserial.a
    ${SRC}/core/libcore.a
    ${SRC}/core/rtc/librtc.a
    ${SRC}/rs232drv/librs232drv.a
    ${SRC}/viciisc/libviciisc.a
    ${SRC}/raster/libraster.a
    ${SRC}/userport/libuserport.a
    ${SRC}/diag/libdiag.a
    ${SRC}/video/libvideo.a
    ${SRC}/imagecontents/libimagecontents.a
    ${SRC}/resid/libresid.a
    ${SRC}/hvsc/libhvsc.a
    ${SRC}/lib/libzmbv/libzmbv.a
    ${SRC}/lib/linenoise-ng/liblinenoiseng.a
    ${SRC}/lib/md5/libmd5.a
"

# Extract each .a archive into its own subdirectory; rename to include index
# prefix to guarantee unique member names in the final archive.
IDX=0
for archive in ${X64SC_LIBS}; do
    [ -f "${archive}" ] || continue
    IDX=$((IDX + 1))
    subdir="${WORK_DIR}/lib_${IDX}"
    mkdir -p "${subdir}"
    (cd "${subdir}" && ar x "${archive}" 2>/dev/null) || true
    for obj in "${subdir}"/*.o; do
        [ -f "${obj}" ] || continue
        base="$(basename "${obj}")"
        mv "${obj}" "${subdir}/lib${IDX}_${base}"
    done
done

# Extract only the objects from libvicii.a that are NOT in libviciisc.a.
# These fill in functions like vicii_clock_read_stretch, vicii_badline_check_state etc.
# that are needed by the c64 core but not provided by the cycle-exact viciisc module.
VICII_ONLY_OBJS="vicii-badline.o vicii-clock-stretch.o vicii-sprites.o vicii-stubs.o"
VICII_SUBDIR="${WORK_DIR}/vicii_complement"
mkdir -p "${VICII_SUBDIR}"
for obj in ${VICII_ONLY_OBJS}; do
    libvicii="${SRC}/vicii/libvicii.a"
    if [ -f "${libvicii}" ]; then
        (cd "${VICII_SUBDIR}" && ar x "${libvicii}" "${obj}" 2>/dev/null) || true
        [ -f "${VICII_SUBDIR}/${obj}" ] && mv "${VICII_SUBDIR}/${obj}" "${VICII_SUBDIR}/viciicmpl_${obj}"
    fi
done

# Copy top-level base_sources .o files with a "toplevel_" prefix.
# Exclude c1541-stubs.o and c1541.o — those are for the standalone c1541 tool,
# not for the emulator, and they define conflicting stubs.
TOPLEVEL="${WORK_DIR}/toplevel"
mkdir -p "${TOPLEVEL}"
for obj in "${VICE_SRC}/src"/*.o; do
    [ -f "${obj}" ] || continue
    base="$(basename "${obj}")"
    case "${base}" in
        c1541*.o) continue ;;  # c1541 tool — not needed in emulator
    esac
    cp "${obj}" "${TOPLEVEL}/toplevel_${base}"
done

# Count all objects
OBJ_COUNT=$(find "${WORK_DIR}" -name "*.o" | wc -l | tr -d ' ')
echo "  ${OBJ_COUNT} objects found"

if [ "${OBJ_COUNT}" -gt "0" ]; then
    # Build archive; use null-delimited xargs to handle paths with spaces.
    # Create fresh archive with first batch, then append remaining batches.
    rm -f "${OUTPUT}"
    find "${WORK_DIR}" -name "*.o" -print0 | \
        xargs -0 -n 200 sh -c \
        'if [ -f "'"${OUTPUT}"'" ]; then ar r "'"${OUTPUT}"'" "$@"; else ar rcs "'"${OUTPUT}"'" "$@"; fi' _
    echo "==> Created ${OUTPUT}"
    echo "    Size: $(du -sh "${OUTPUT}" | cut -f1)"
else
    echo "ERROR: No object files found — check build output above." >&2
    exit 1
fi

cd "${SCRIPT_DIR}"
rm -rf "${WORK_DIR}"

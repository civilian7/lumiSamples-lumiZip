/* PPMd as 7z has it (variant H). libarchive unpacks it, but not when a filter for programs is behind it. Its own model is
 * used here: that is in the static library, but not in the library's interface. */
#include <basetsd.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/types.h>
typedef SSIZE_T ssize_t;
#define __LIBARCHIVE_BUILD 1
#include "archive_ppmd7_private.h"

#define API __declspec(dllexport)
#define BUFFER_SIZE (1 << 16)

/* bytes read (0 = the end, < 0 = failed) */
typedef int64_t(__stdcall *ReadFn)(void *ctx, void *buffer, int64_t size);

typedef struct {
    IByteIn in; /* the first: the library gives it back to ReadByte */
    ReadFn read;
    void *ctx;
    CPpmd7 model;
    CPpmd7z_RangeDec range;
    size_t next, limit;
    int started, failed;
    uint8_t buffer[BUFFER_SIZE];
} Ppmd;

static Byte ReadByte(void *p) {
    Ppmd *d = p;
    if (d->next == d->limit) {
        int64_t n = d->failed ? -1 : d->read(d->ctx, d->buffer, BUFFER_SIZE);
        if (n <= 0) {
            d->failed = 1;
            return 0;
        }
        d->next = 0;
        d->limit = (size_t)n;
    }
    return d->buffer[d->next++];
}

/* NULL: nonsense, or not enough memory */
API void *__stdcall LaPpmdOpen(ReadFn read, void *ctx, int32_t order, uint32_t memory) {
    Ppmd *d;
    if (order < PPMD7_MIN_ORDER || order > PPMD7_MAX_ORDER || memory < PPMD7_MIN_MEM_SIZE ||
        memory > PPMD7_MAX_MEM_SIZE)
        return NULL;
    d = calloc(1, sizeof(*d));
    if (!d) return NULL;
    d->in.Read = ReadByte;
    d->read = read;
    d->ctx = ctx;
    __archive_ppmd7_functions.Ppmd7_Construct(&d->model);
    if (!__archive_ppmd7_functions.Ppmd7_Alloc(&d->model, memory)) {
        free(d);
        return NULL;
    }
    __archive_ppmd7_functions.Ppmd7_Init(&d->model, (unsigned)order);
    __archive_ppmd7_functions.Ppmd7z_RangeDec_CreateVTable(&d->range);
    d->range.Stream = &d->in;
    return d;
}

/* the bytes unpacked: size, or fewer at an end mark; -1 = damaged, or the data ended too early */
API int32_t __stdcall LaPpmdRead(void *context, uint8_t *out, int32_t size) {
    Ppmd *d = context;
    int32_t i;
    if (!d->started) {
        d->started = 1;
        if (!__archive_ppmd7_functions.Ppmd7z_RangeDec_Init(&d->range)) d->failed = 1;
    }
    for (i = 0; i < size; i++) {
        int symbol;
        if (d->failed) return -1;
        symbol = __archive_ppmd7_functions.Ppmd7_DecodeSymbol(&d->model, &d->range.p);
        if (symbol == -1) return i;
        if (symbol < 0 || d->failed) return -1;
        out[i] = (uint8_t)symbol;
    }
    return size;
}

API void __stdcall LaPpmdClose(void *context) {
    Ppmd *d = context;
    if (!d) return;
    __archive_ppmd7_functions.Ppmd7_Free(&d->model);
    free(d);
}

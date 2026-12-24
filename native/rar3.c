/* The packing of RAR 2.9 to 4 (format version 29), for solid archives: libarchive unpacks each file by itself only. LZ
 * with four Huffman codes, PPMd (variant H; libarchive's model is used), and filters. A filter is a program for a small
 * virtual machine; RAR's own ones are known by their size and checksum and done here in C, others are refused.
 *
 * In a solid archive a file goes on where the one before it ended: the window, the code tables, the last distances, the
 * PPMd model and the known filters stay. The bits of each file begin anew. */
#include <basetsd.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
typedef SSIZE_T ssize_t;
#define __LIBARCHIVE_BUILD 1
#include "archive_ppmd7_private.h"
#include <zlib.h>

#define API __declspec(dllexport)
#define INPUT_SIZE (1 << 16)

enum {
    WINDOW = 1 << 22,
    MASK = WINDOW - 1,
    LONGEST = 300, /* more than one step of the decoder writes */
    MAIN_CODES = 299,
    DISTANCE_CODES = 60,
    LOW_CODES = 17,
    LENGTH_CODES = 28,
    ALL_CODES = MAIN_CODES + DISTANCE_CODES + LOW_CODES + LENGTH_CODES,
    LEVEL_CODES = 20,
    LONGEST_CODE = 15,
    QUICK_BITS = 10,
    FILTER_MEMORY = 0x3C000, /* what a filter may work on */
    MOST_PROGRAMS = 1024,
    MOST_PENDING = 8192,
};

/* bytes read (0 = the end, < 0 = failed) */
typedef int64_t(__stdcall *ReadFn)(void *ctx, void *buffer, int64_t size);

typedef struct {
    uint32_t limit[LONGEST_CODE + 1]; /* the first code that is longer, as 15 bits */
    uint16_t first[LONGEST_CODE + 1]; /* place of the first symbol of a length */
    uint16_t symbols[MAIN_CODES];
    uint16_t quick[1 << QUICK_BITS]; /* symbol * 16 + length; 0: look further */
} Codes;

enum Kind { F_OTHER, F_DELTA, F_E8, F_E8E9, F_RGB, F_AUDIO, F_ITANIUM };

typedef struct {
    enum Kind kind;
    uint32_t length; /* of the last block: the next one may leave it out */
} Program;

typedef struct {
    enum Kind kind;
    int64_t start;
    uint32_t length;
    uint32_t r[7];
} Filter;

typedef struct {
    IByteIn in; /* the first: the library gives it back to PpmdByte */
    ReadFn read;
    void *ctx;
    /* bits: the next one is the highest */
    uint64_t bits;
    int count, missing; /* missing: how many of them are made up, behind the end */
    size_t next, limit;
    int ended, failed, broken, unsupported;

    CPpmd7 model;
    CPpmd7z_RangeDec range;
    int hasModel, ppmd, escape;

    uint8_t lengths[ALL_CODES];
    Codes main, distance, low, length;
    int tablesRead;
    uint32_t last[4], lastLength, lastLow;
    int lowRepeats;

    Program programs[MOST_PROGRAMS];
    int programCount, lastProgram;
    Filter *pending; /* of this file, in order */
    int pendingFirst, pendingCount;

    int64_t written, given; /* since the group began */
    int64_t start, size;    /* of the file that is being unpacked */
    int fileEnded;          /* its end mark was read */
    const uint8_t *ready;   /* what a filter made */
    uint32_t readyCount;
    uint8_t *window;
    uint8_t memory[FILTER_MEMORY + 16];
    uint8_t input[INPUT_SIZE];
} Rar;

/* ---- bits ---- */

static int NextInput(Rar *d) {
    if (d->next == d->limit) {
        int64_t n = 0;
        if (!d->ended) n = d->read(d->ctx, d->input, INPUT_SIZE);
        if (n <= 0) {
            d->ended = 1;
            if (n < 0) d->failed = 1;
            return -1;
        }
        d->next = 0;
        d->limit = (size_t)n;
    }
    return d->input[d->next++];
}

static void Fill(Rar *d) {
    while (d->count <= 56) {
        int b = NextInput(d);
        if (b < 0) {
            d->missing += 8;
            b = 0;
        }
        d->bits |= (uint64_t)b << (56 - d->count);
        d->count += 8;
    }
}

static __forceinline uint32_t Peek(Rar *d, int n) {
    if (d->count < n) Fill(d);
    return (uint32_t)(d->bits >> (64 - n));
}

static __forceinline void Drop(Rar *d, int n) {
    d->bits <<= n;
    d->count -= n;
    if (d->count < d->missing) d->failed = 1;
}

/* 1 to 32 */
static uint32_t Bits(Rar *d, int n) {
    uint32_t value = Peek(d, n);
    Drop(d, n);
    return value;
}

static void Align(Rar *d) {
    int n = d->count & 7;
    if (n) Drop(d, n);
}

/* ---- codes ---- */

static int MakeCodes(Codes *c, const uint8_t *lengths, int size) {
    uint32_t counts[LONGEST_CODE + 1] = {0}, code = 0;
    uint16_t place[LONGEST_CODE + 1];
    int i, n, used = 0;
    for (i = 0; i < size; i++) counts[lengths[i]]++;
    counts[0] = 0;
    memset(c->quick, 0, sizeof(c->quick));
    c->limit[0] = 0;
    for (n = 1; n <= LONGEST_CODE; n++) {
        c->first[n] = place[n] = (uint16_t)used;
        used += counts[n];
        code += counts[n] << (LONGEST_CODE - n);
        if (code > 1u << LONGEST_CODE) return 0;
        c->limit[n] = code;
    }
    for (i = 0; i < size; i++)
        if (lengths[i]) c->symbols[place[lengths[i]]++] = (uint16_t)i;
    for (n = 1; n <= QUICK_BITS; n++) {
        uint32_t from = c->limit[n - 1] >> (LONGEST_CODE - QUICK_BITS), each = 1u << (QUICK_BITS - n), j;
        for (i = 0; i < (int)counts[n]; i++)
            for (j = 0; j < each; j++) c->quick[from++] = (uint16_t)(c->symbols[c->first[n] + i] << 4 | n);
    }
    return 1;
}

static __forceinline int Decode(Rar *d, const Codes *c) {
    uint32_t value = Peek(d, LONGEST_CODE);
    uint32_t quick = c->quick[value >> (LONGEST_CODE - QUICK_BITS)];
    int n;
    if (quick) {
        Drop(d, quick & 15);
        return quick >> 4;
    }
    for (n = 1; n <= LONGEST_CODE; n++)
        if (value < c->limit[n]) {
            Drop(d, n);
            return c->symbols[c->first[n] + ((value - c->limit[n - 1]) >> (LONGEST_CODE - n))];
        }
    d->failed = 1;
    return -1;
}

static Byte PpmdByte(void *p) {
    Rar *d = p;
    return (Byte)Bits(d, 8);
}

/* the head of a block. The tables count as read only for LZ: behind PPMd the next file has a head of its own */
static int ReadTables(Rar *d) {
    uint8_t levels[LEVEL_CODES];
    Codes *c = &d->main;
    int i, n;
    d->tablesRead = 0;
    Align(d);
    d->ppmd = Bits(d, 1);
    if (d->ppmd) {
        int flags = Bits(d, 7), memory = 0;
        if (flags & 0x20) memory = Bits(d, 8) + 1;
        if (flags & 0x40) d->model.InitEsc = d->escape = Bits(d, 8);
        if (d->failed) return 0;
        if (flags & 0x20) {
            int order = (flags & 0x1F) + 1;
            if (order > 16) order = 16 + (order - 16) * 3;
            if (order < PPMD7_MIN_ORDER) return 0;
            d->hasModel = 0;
            if (!__archive_ppmd7_functions.Ppmd7_Alloc(&d->model, (UInt32)memory << 20)) return 0;
            if (!__archive_ppmd7_functions.PpmdRAR_RangeDec_Init(&d->range)) return 0;
            __archive_ppmd7_functions.Ppmd7_Init(&d->model, order);
            d->hasModel = 1;
            return !d->failed;
        }
        return d->hasModel && __archive_ppmd7_functions.PpmdRAR_RangeDec_Init(&d->range) && !d->failed;
    }

    d->lastLow = 0;
    d->lowRepeats = 0;
    /* else the lengths are told as differences to those before */
    if (!Bits(d, 1)) memset(d->lengths, 0, sizeof(d->lengths));
    for (i = 0; i < LEVEL_CODES;) {
        levels[i++] = (uint8_t)Bits(d, 4);
        if (levels[i - 1] == 15 && (n = Bits(d, 4)) != 0)
            for (i--, n += 2; n > 0 && i < LEVEL_CODES; n--) levels[i++] = 0;
    }
    if (d->failed || !MakeCodes(c, levels, LEVEL_CODES)) return 0;
    for (i = 0; i < ALL_CODES;) {
        int symbol = Decode(d, c), value = 0;
        if (d->failed) return 0;
        if (symbol < 16) {
            d->lengths[i] = (d->lengths[i] + symbol) & 15;
            i++;
            continue;
        }
        n = symbol & 1 ? Bits(d, 7) + 11 : Bits(d, 3) + 3;
        if (symbol < 18) {
            if (i == 0) return 0;
            value = d->lengths[i - 1];
        }
        for (; n > 0 && i < ALL_CODES; n--) d->lengths[i++] = (uint8_t)value;
    }
    if (d->failed || !MakeCodes(&d->main, d->lengths, MAIN_CODES) ||
        !MakeCodes(&d->distance, d->lengths + MAIN_CODES, DISTANCE_CODES) ||
        !MakeCodes(&d->low, d->lengths + MAIN_CODES + DISTANCE_CODES, LOW_CODES) ||
        !MakeCodes(&d->length, d->lengths + MAIN_CODES + DISTANCE_CODES + LOW_CODES, LENGTH_CODES))
        return 0;
    d->tablesRead = 1;
    return 1;
}

/* ---- filters ---- */

typedef struct {
    const uint8_t *data;
    size_t size, bit;
    int failed;
} Small;

static uint32_t SmallBits(Small *s, int n) {
    uint32_t value = 0;
    for (; n > 0; n--, s->bit++) {
        if (s->bit >> 3 >= s->size) {
            s->failed = 1;
            return 0;
        }
        value = value << 1 | (s->data[s->bit >> 3] >> (7 - (s->bit & 7)) & 1);
    }
    return value;
}

static uint32_t SmallNumber(Small *s) {
    uint32_t value;
    switch (SmallBits(s, 2)) {
    case 0: return SmallBits(s, 4);
    case 1:
        value = SmallBits(s, 8);
        return value >= 16 ? value : 0xFFFFFF00 | value << 4 | SmallBits(s, 4);
    case 2: return SmallBits(s, 16);
    default: return SmallBits(s, 32);
    }
}

static enum Kind KindOf(const uint8_t *code, uint32_t size) {
    static const struct {
        uint32_t size, crc;
        enum Kind kind;
    } known[] = {{29, 0x0E06077D, F_DELTA}, {53, 0xAD576887, F_E8},     {57, 0x3CD7E57E, F_E8E9},
                 {149, 0x1C2C5DC8, F_RGB},  {216, 0xBC85E701, F_AUDIO}, {120, 0x3769893F, F_ITANIUM}};
    uint32_t crc = (uint32_t)crc32(0, code, size);
    int i;
    for (i = 0; i < 6; i++)
        if (known[i].size == size && known[i].crc == crc) return known[i].kind;
    return F_OTHER;
}

/* the filter in data, for a block that is still to come */
static int AddFilter(Rar *d, int flags, const uint8_t *data, size_t size) {
    Small s = {data, size, 0, 0};
    Filter f;
    Program *p;
    int number = d->lastProgram, i;
    memset(&f, 0, sizeof(f));
    if (flags & 0x80) {
        uint32_t n = SmallNumber(&s);
        if (n == 0) {
            d->programCount = 0;
            d->pendingFirst = d->pendingCount = 0;
        } else
            n--;
        if (n > (uint32_t)d->programCount) return 0;
        number = (int)n;
    }
    if (number > d->programCount || number >= MOST_PROGRAMS) return 0;
    d->lastProgram = number;
    p = &d->programs[number];
    f.start = SmallNumber(&s);
    if (flags & 0x40) f.start += 258;
    if (f.start >= WINDOW) return 0;
    f.start += d->written;
    if (flags & 0x20)
        f.length = SmallNumber(&s);
    else
        f.length = number < d->programCount ? p->length : 0;
    f.r[4] = f.length;
    if (flags & 0x10) {
        int mask = SmallBits(&s, 7);
        for (i = 0; i < 7; i++)
            if (mask & (1 << i)) f.r[i] = SmallNumber(&s);
    }
    if (number == d->programCount) {
        uint32_t length = SmallNumber(&s), n;
        uint8_t *code, sum = 0;
        if (s.failed || length == 0 || length > size) return 0;
        code = malloc(length);
        if (!code) return 0;
        for (n = 0; n < length; n++) {
            code[n] = (uint8_t)SmallBits(&s, 8);
            sum ^= code[n];
        }
        if (!s.failed && sum == 0) p->kind = KindOf(code, length);
        free(code);
        if (s.failed || sum != 0) return 0;
        d->programCount++;
    }
    p->length = f.length;
    f.kind = p->kind;
    /* data for the program (flag 8): the known ones take none */
    if (s.failed) return 0;
    if (f.kind == F_OTHER) {
        d->unsupported = 1;
        return 0;
    }
    if (f.length == 0) return 1;
    if (f.length > FILTER_MEMORY || f.r[4] != f.length) return 0;
    if (d->pendingFirst > 0 && d->pendingFirst == d->pendingCount) d->pendingFirst = d->pendingCount = 0;
    if (d->pendingCount == MOST_PENDING) {
        memmove(d->pending, d->pending + d->pendingFirst, (d->pendingCount - d->pendingFirst) * sizeof(Filter));
        d->pendingCount -= d->pendingFirst;
        d->pendingFirst = 0;
        if (d->pendingCount == MOST_PENDING) return 0;
    }
    if (d->pendingCount > d->pendingFirst) {
        /* one behind the other, or on the very same block */
        const Filter *before = &d->pending[d->pendingCount - 1];
        if (f.start < before->start + before->length && (f.start != before->start || f.length != before->length))
            return 0;
    }
    d->pending[d->pendingCount++] = f;
    return 1;
}

static int ReadFilter(Rar *d) {
    uint8_t *data;
    int flags, size, i, done;
#define ONE (d->ppmd ? __archive_ppmd7_functions.Ppmd7_DecodeSymbol(&d->model, &d->range.p) : (int)Bits(d, 8))
    if ((flags = ONE) < 0) return 0;
    size = (flags & 7) + 1;
    if (size == 7) {
        if ((i = ONE) < 0) return 0;
        size = i + 7;
    } else if (size == 8) {
        if ((i = ONE) < 0) return 0;
        size = i << 8;
        if ((i = ONE) < 0) return 0;
        size |= i;
    }
    if (d->failed || !size) return 0;
    data = malloc(size);
    if (!data) return 0;
    for (i = 0; i < size; i++) {
        int b = ONE;
        if (b < 0 || d->failed) break;
        data[i] = (uint8_t)b;
    }
    done = i == size && AddFilter(d, flags, data, size);
    free(data);
    return done;
#undef ONE
}

static uint32_t Get32(const uint8_t *p) {
    uint32_t value;
    memcpy(&value, p, 4);
    return value;
}

/* channels lie one behind the other, as differences */
static int Delta(const uint8_t *in, uint8_t *out, uint32_t size, uint32_t channels) {
    uint32_t i, j;
    if (channels == 0) return 0;
    for (i = 0; i < channels && i < size; i++) {
        uint8_t last = 0;
        for (j = i; j < size; j += channels) out[j] = last -= *in++;
    }
    return 1;
}

/* targets of calls (and jumps) back to relative ones */
static void Jumps(uint8_t *data, uint32_t size, uint32_t place, int jumps) {
    const uint32_t whole = 1 << 24;
    uint32_t i;
    if (size < 5) return;
    for (i = 0; i <= size - 5; i++)
        if (data[i] == 0xE8 || (jumps && data[i] == 0xE9)) {
            uint32_t at = place + i + 1, target = Get32(data + i + 1), value = target;
            if (target & 0x80000000) {
                if (!((target + at) & 0x80000000)) value = target + whole;
            } else if (target < whole)
                value = target - at;
            memcpy(data + i + 1, &value, 4);
            i += 4;
        }
}

/* branches of IA-64 programs: 16 bytes hold three instructions of 41 bits behind 5 bits that tell their kinds */
static void Itanium(uint8_t *data, uint32_t size, uint32_t place) {
    static const uint8_t branches[16] = {4, 4, 6, 6, 0, 0, 7, 7, 4, 4, 0, 0, 4, 4, 0, 0};
    uint32_t i;
    place >>= 4;
    for (i = 0; i + 21 < size; i += 16, place++) {
        uint8_t *p = data + i;
        int kind = (p[0] & 31) - 16, slot;
        if (kind < 0) continue;
        for (slot = 0; slot < 3; slot++) {
            int at = slot * 41 + 5;
            uint8_t *q = p + (at + 13) / 8;
            int shift = (at + 13) % 8;
            uint32_t value, target;
            if (!(branches[kind] >> slot & 1)) continue;
            if (((p[(at + 37) / 8] | p[(at + 37) / 8 + 1] << 8) >> (at + 37) % 8 & 15) != 5) continue;
            value = Get32(q);
            target = ((value >> shift) - place) & 0xFFFFF;
            value = (value & ~((uint32_t)0xFFFFF << shift)) | target << shift;
            memcpy(q, &value, 4);
        }
    }
}

/* pictures: each colour is told from its neighbours to the left, above, and above left; red and blue lack the green */
static int Rgb(const uint8_t *in, uint8_t *out, uint32_t size, uint32_t stride, uint32_t red) {
    uint32_t i, j;
    if (size < 3 || stride < 3 || stride > size || red > 2) return 0;
    for (i = 0; i < 3; i++) {
        int left = 0;
        for (j = i; j < size; j += 3) {
            int guess = left;
            if (j >= stride) {
                int above = out[j - stride + 3], corner = out[j - stride];
                int a = abs(above - corner), b = abs(left - corner), c = abs(above + left - 2 * corner);
                if (a > b || a > c) guess = b <= c ? above : corner;
            }
            out[j] = (uint8_t)(guess - *in++);
            left = out[j];
        }
    }
    for (i = red; i + 2 < size; i += 3) {
        out[i] += out[i + 1];
        out[i + 2] += out[i + 1];
    }
    return 1;
}

/* sound: a guess from the last differences, whose weights learn */
static int Audio(const uint8_t *in, uint8_t *out, uint32_t size, uint32_t channels) {
    uint32_t i, j;
    if (channels == 0) return 0;
    for (i = 0; i < channels && i < size; i++) {
        int weight[3] = {0}, step[3] = {0}, lastStep = 0, last = 0;
        uint32_t errors[7] = {0}, count = 0;
        for (j = i; j < size; j += channels) {
            int read = (int8_t)*in++, wide = read * 8, k, best = 0;
            step[2] = step[1];
            step[1] = lastStep - step[0];
            step[0] = lastStep;
            k = (8 * last + weight[0] * step[0] + weight[1] * step[1] + weight[2] * step[2]) >> 3;
            k = (uint8_t)(k - read);
            lastStep = (int8_t)(k - last);
            out[j] = (uint8_t)(last = k);
            errors[0] += abs(wide);
            for (k = 0; k < 3; k++) {
                errors[2 * k + 1] += abs(wide - step[k]);
                errors[2 * k + 2] += abs(wide + step[k]);
            }
            if ((count++ & 31) != 0) continue;
            for (k = 1; k < 7; k++)
                if (errors[k] < errors[best]) best = k;
            memset(errors, 0, sizeof(errors));
            if (best) {
                int *w = &weight[(best - 1) / 2];
                if (best & 1) {
                    if (*w >= -16) --*w;
                } else if (*w < 16)
                    ++*w;
            }
        }
    }
    return 1;
}

/* the block at d->given is complete: every filter on it, one after the other */
static int RunFilters(Rar *d) {
    const Filter *f = &d->pending[d->pendingFirst];
    uint32_t size = f->length, at = (uint32_t)d->given & MASK, place = (uint32_t)(d->given - d->start);
    uint32_t head = size < WINDOW - at ? size : WINDOW - at;
    int64_t start = f->start;
    memcpy(d->memory, d->window + at, head);
    memcpy(d->memory + head, d->window, size - head);
    d->ready = d->memory;
    for (; d->pendingFirst < d->pendingCount; d->pendingFirst++) {
        uint8_t *out = d->memory + size;
        int done = 1;
        f = &d->pending[d->pendingFirst];
        if (f->start != start) break;
        if (f->kind == F_E8 || f->kind == F_E8E9)
            Jumps(d->memory, size, place, f->kind == F_E8E9);
        else if (f->kind == F_ITANIUM)
            Itanium(d->memory, size, place);
        else {
            if (size > FILTER_MEMORY / 2) return 0;
            done = f->kind == F_DELTA ? Delta(d->memory, out, size, f->r[0])
                   : f->kind == F_RGB ? Rgb(d->memory, out, size, f->r[0], f->r[1])
                                      : Audio(d->memory, out, size, f->r[0]);
            memcpy(d->memory, out, size);
        }
        if (!done) return 0;
    }
    d->readyCount = size;
    return 1;
}

/* ---- unpacking ---- */

static __forceinline void Put(Rar *d, int value) { d->window[d->written++ & MASK] = (uint8_t)value; }

static void Copy(Rar *d, uint32_t distance, uint32_t length) {
    uint32_t to = (uint32_t)d->written & MASK, from = (uint32_t)(d->written - distance) & MASK;
    if (distance > d->written || distance > WINDOW) {
        d->failed = 1;
        return;
    }
    d->written += length;
    if (to < WINDOW - LONGEST && from < WINDOW - LONGEST) {
        uint8_t *w = d->window;
        for (; length > 0; length--) w[to++] = w[from++];
        return;
    }
    for (; length > 0; length--) d->window[to++ & MASK] = d->window[from++ & MASK];
}

static void StepPpmd(Rar *d) {
    int i, code, symbol = __archive_ppmd7_functions.Ppmd7_DecodeSymbol(&d->model, &d->range.p), length, distance = 0;
#define NEXT __archive_ppmd7_functions.Ppmd7_DecodeSymbol(&d->model, &d->range.p)
    if (symbol < 0) {
        d->failed = 1;
        return;
    }
    if (symbol != d->escape) {
        Put(d, symbol);
        return;
    }
    /* once it has failed the model must not be used any more */
    switch (code = NEXT) {
    case 0:
        if (!ReadTables(d)) d->failed = 1;
        return;
    case 2: d->fileEnded = 1; return;
    case 3:
        if (!ReadFilter(d)) d->failed = 1;
        return;
    case 4:
        for (i = 0; i < 3; i++) {
            if ((symbol = NEXT) < 0) {
                d->failed = 1;
                return;
            }
            distance = distance << 8 | (symbol & 255);
        }
        if ((length = NEXT) < 0)
            d->failed = 1;
        else
            Copy(d, distance + 2, length + 32);
        return;
    case 5:
        if ((length = NEXT) < 0)
            d->failed = 1;
        else
            Copy(d, 1, length + 4);
        return;
    default:
        /* the escape itself */
        if (code < 0)
            d->failed = 1;
        else
            Put(d, symbol);
    }
#undef NEXT
}

static const uint8_t lengthBase[LENGTH_CODES] = {0,  1,  2,  3,  4,  5,  6,  7,  8,  10,  12,  14,  16,  20,
                                                 24, 28, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224};
static const uint8_t lengthBits[LENGTH_CODES] = {0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2,
                                                 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5};
static const uint8_t distanceBits[DISTANCE_CODES] = {
    0,  0,  0,  0,  1,  1,  2,  2,  3,  3,  4,  4,  5,  5,  6,  6,  7,  7,  8,  8,  9,  9,  10, 10, 11, 11, 12, 12, 13, 13,
    14, 14, 15, 15, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 18, 18, 18, 18, 18, 18, 18, 18, 18, 18, 18, 18};
static uint32_t distanceBase[DISTANCE_CODES];

static void StepLz(Rar *d) {
    static const uint8_t nearBase[8] = {0, 4, 8, 16, 32, 64, 128, 192}, nearBits[8] = {2, 2, 3, 4, 5, 6, 6, 6};
    int symbol = Decode(d, &d->main), i;
    uint32_t distance, length;
    if (d->failed) return;
    if (symbol < 256) {
        Put(d, symbol);
        return;
    }
    if (symbol == 256) {
        /* 1: a new block of this file; 0: its end, and whether the next one has tables of its own */
        if (Bits(d, 1)) {
            if (!ReadTables(d)) d->failed = 1;
            return;
        }
        d->tablesRead = !Bits(d, 1);
        d->fileEnded = 1;
        return;
    }
    if (symbol == 257) {
        if (!ReadFilter(d)) d->failed = 1;
        return;
    }
    if (symbol == 258) {
        if (d->lastLength) Copy(d, d->last[0], d->lastLength);
        return;
    }
    if (symbol < 263) {
        i = symbol - 259;
        distance = d->last[i];
        symbol = Decode(d, &d->length);
        if (d->failed) return;
        length = lengthBase[symbol] + 2;
        if (lengthBits[symbol]) length += Bits(d, lengthBits[symbol]);
    } else if (symbol < 271) {
        i = 3;
        distance = nearBase[symbol - 263] + 1 + Bits(d, nearBits[symbol - 263]);
        length = 2;
    } else {
        i = 3;
        symbol -= 271;
        length = lengthBase[symbol] + 3;
        if (lengthBits[symbol]) length += Bits(d, lengthBits[symbol]);
        symbol = Decode(d, &d->distance);
        if (d->failed) return;
        distance = distanceBase[symbol] + 1;
        if (symbol < 10) {
            if (distanceBits[symbol]) distance += Bits(d, distanceBits[symbol]);
        } else {
            /* the lowest four bits have a code of their own */
            if (distanceBits[symbol] > 4) distance += Bits(d, distanceBits[symbol] - 4) << 4;
            if (d->lowRepeats > 0)
                d->lowRepeats--;
            else {
                symbol = Decode(d, &d->low);
                if (d->failed) return;
                if (symbol == 16)
                    d->lowRepeats = 15;
                else
                    d->lastLow = symbol;
            }
            distance += d->lastLow;
        }
        if (distance >= 0x2000) length++;
        if (distance >= 0x40000) length++;
    }
    for (; i > 0; i--) d->last[i] = d->last[i - 1];
    d->last[0] = distance;
    d->lastLength = length;
    Copy(d, distance, length);
}

/* ---- for the program ---- */

API void __stdcall LaRarClose(void *context) {
    Rar *d = context;
    if (!d) return;
    __archive_ppmd7_functions.Ppmd7_Free(&d->model);
    free(d->pending);
    free(d->window);
    free(d);
}

/* NULL: not enough memory */
API void *__stdcall LaRarOpen(ReadFn read, void *ctx) {
    Rar *d = calloc(1, sizeof(Rar));
    uint32_t base = 0;
    int i;
    if (!d) return NULL;
    for (i = 0; i < DISTANCE_CODES; i++) {
        distanceBase[i] = base;
        base += 1u << distanceBits[i];
    }
    d->in.Read = PpmdByte;
    d->read = read;
    d->ctx = ctx;
    d->escape = 2;
    d->window = calloc(1, WINDOW);
    d->pending = malloc(MOST_PENDING * sizeof(Filter));
    __archive_ppmd7_functions.Ppmd7_Construct(&d->model);
    __archive_ppmd7_functions.PpmdRAR_RangeDec_CreateVTable(&d->range);
    d->range.Stream = &d->in;
    if (d->window && d->pending) return d;
    LaRarClose(d);
    return NULL;
}

/* a file begins, whose packed bytes read gives from now on. solid: it goes on from the one before, which must have been
 * read to its end */
API void __stdcall LaRarStart(void *context, int64_t size, int32_t solid) {
    Rar *d = context;
    /* nothing can be made of what is behind a damaged one */
    int broken = solid && d->broken;
    d->bits = 0;
    d->count = d->missing = 0;
    d->next = d->limit = 0;
    d->ended = d->failed = d->unsupported = 0;
    d->pendingFirst = d->pendingCount = 0;
    d->readyCount = 0;
    d->fileEnded = 0;
    if (!solid) {
        d->tablesRead = 0;
        d->hasModel = 0;
        d->ppmd = 0;
        d->escape = 2;
        memset(d->lengths, 0, sizeof(d->lengths));
        memset(d->last, 0, sizeof(d->last));
        d->lastLength = 0;
        d->programCount = d->lastProgram = 0;
        d->written = 0;
    }
    d->given = d->start = d->written;
    d->size = size;
    d->broken = broken;
    if (broken || (!d->tablesRead && !ReadTables(d))) d->failed = 1;
}

/* the bytes unpacked, 0 = the end; -1 = damaged, -2 = a filter that is not known. The end is told only when the file's
 * end mark has been read: it says how the next one begins */
API int32_t __stdcall LaRarRead(void *context, uint8_t *out, int32_t size) {
    Rar *d = context;
    int32_t done = 0;
    while (done < size) {
        int64_t left = d->start + d->size - d->given, plain;
        const Filter *f = d->pendingFirst < d->pendingCount ? &d->pending[d->pendingFirst] : NULL;
        if (d->readyCount) {
            uint32_t n = d->readyCount;
            if ((int64_t)n > left) n = (uint32_t)left;
            if (n > (uint32_t)(size - done)) n = size - done;
            if (n == 0) {
                d->readyCount = 0;
                continue;
            }
            memcpy(out + done, d->ready, n);
            d->ready += n;
            d->readyCount -= n;
            d->given += n;
            done += n;
            continue;
        }
        if (left <= 0) {
            if (d->fileEnded || done) break;
            /* what is behind the last byte: the end mark. Some files have none */
            while (!d->fileEnded && !d->failed && d->written <= d->start + d->size)
                if (d->ppmd)
                    StepPpmd(d);
                else
                    StepLz(d);
            if (d->failed && d->ppmd) d->hasModel = 0;
            if (!d->fileEnded) {
                d->written = d->start + d->size;
                d->fileEnded = 1;
            }
            d->failed = 0;
            break;
        }
        if (d->failed) d->broken = 1;
        if (d->failed) return done ? done : d->unsupported ? -2 : -1;
        plain = d->written;
        if (f && f->start < plain) plain = f->start;
        plain -= d->given;
        if (f && plain < 0) return -1;
        if (f && plain == 0 && f->start == d->given && d->written >= f->start + f->length) {
            if (!RunFilters(d)) {
                d->failed = 1;
                return done ? done : -1;
            }
            continue;
        }
        if (plain > 0) {
            uint32_t at = (uint32_t)d->given & MASK;
            if (plain > left) plain = left;
            if (plain > size - done) plain = size - done;
            if (plain > WINDOW - at) plain = WINDOW - at;
            memcpy(out + done, d->window + at, (size_t)plain);
            d->given += plain;
            done += (int32_t)plain;
            continue;
        }
        /* everything is given out: some more, up to what the window holds beside a block for a filter */
        if (d->fileEnded) return done ? done : -1;
        {
            int64_t enough = d->given + (1 << 16);
            if (f && f->start + f->length > enough) enough = f->start + f->length;
            while (d->written < enough && !d->fileEnded && !d->failed)
                if (d->ppmd)
                    StepPpmd(d);
                else
                    StepLz(d);
        }
    }
    return done;
}

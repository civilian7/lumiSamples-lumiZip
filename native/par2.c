/* What recovery files (PAR2) need fast: products in GF(2^16), MD5, and looking for blocks that are not where they were. */
#include <immintrin.h>
#include <intrin.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define API __declspec(dllexport)

/* ---- target += factor * source, over words of 16 bits; polynomial 0x1100B */

static int has_avx2(void) {
    static int known = -1;
    if (known < 0) {
        int r[4], yes = 0;
        __cpuid(r, 0);
        if (r[0] >= 7) {
            __cpuid(r, 1);
            /* the system keeps the wide registers */
            if ((r[2] & (1 << 27)) && (r[2] & (1 << 28)) && (_xgetbv(0) & 6) == 6) {
                __cpuidex(r, 7, 0);
                yes = (r[1] >> 5) & 1;
            }
        }
        known = yes;
    }
    return known;
}

/* a word is four digits of 4 bits, whose products are looked up: 32 at once */
static size_t add_avx2(uint8_t *target, const uint8_t *source, size_t size, uint8_t t[4][2][16]) {
    __m256i low[4], high[4], digit = _mm256_set1_epi8(15), byte = _mm256_set1_epi16(255);
    size_t i;
    int k;
    for (k = 0; k < 4; k++) {
        low[k] = _mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i *)t[k][0]));
        high[k] = _mm256_broadcastsi128_si256(_mm_loadu_si128((const __m128i *)t[k][1]));
    }
    for (i = 0; i + 64 <= size; i += 64) {
        __m256i a = _mm256_loadu_si256((const __m256i *)(source + i));
        __m256i b = _mm256_loadu_si256((const __m256i *)(source + i + 32));
        __m256i l = _mm256_packus_epi16(_mm256_and_si256(a, byte), _mm256_and_si256(b, byte));
        __m256i h = _mm256_packus_epi16(_mm256_srli_epi16(a, 8), _mm256_srli_epi16(b, 8));
        __m256i d0 = _mm256_and_si256(l, digit), d1 = _mm256_and_si256(_mm256_srli_epi16(l, 4), digit);
        __m256i d2 = _mm256_and_si256(h, digit), d3 = _mm256_and_si256(_mm256_srli_epi16(h, 4), digit);
        __m256i rl = _mm256_xor_si256(_mm256_xor_si256(_mm256_shuffle_epi8(low[0], d0), _mm256_shuffle_epi8(low[1], d1)),
                                      _mm256_xor_si256(_mm256_shuffle_epi8(low[2], d2), _mm256_shuffle_epi8(low[3], d3)));
        __m256i rh = _mm256_xor_si256(_mm256_xor_si256(_mm256_shuffle_epi8(high[0], d0), _mm256_shuffle_epi8(high[1], d1)),
                                      _mm256_xor_si256(_mm256_shuffle_epi8(high[2], d2), _mm256_shuffle_epi8(high[3], d3)));
        a = _mm256_xor_si256(_mm256_loadu_si256((const __m256i *)(target + i)), _mm256_unpacklo_epi8(rl, rh));
        b = _mm256_xor_si256(_mm256_loadu_si256((const __m256i *)(target + i + 32)), _mm256_unpackhi_epi8(rl, rh));
        _mm256_storeu_si256((__m256i *)(target + i), a);
        _mm256_storeu_si256((__m256i *)(target + i + 32), b);
    }
    _mm256_zeroupper();
    return i;
}

/* size: even */
API void __stdcall LaParAdd(uint8_t *target, const uint8_t *source, int64_t size, uint32_t factor) {
    uint8_t t[4][2][16];
    size_t i = 0, n = (size_t)size;
    int k, d;
    if (!factor) return;
    for (k = 0; k < 4; k++)
    {
        /* the factor times 1, 2, 4, 8 of this digit; the other products are sums of them */
        uint32_t p[16] = {0};
        for (d = 1; d < 16; d <<= 1) {
            int j;
            for (j = 0; j < d; j++) p[d + j] = p[j] ^ factor;
            factor <<= 1;
            if (factor & 0x10000) factor ^= 0x1100B;
        }
        for (d = 0; d < 16; d++) {
            t[k][0][d] = (uint8_t)p[d];
            t[k][1][d] = (uint8_t)(p[d] >> 8);
        }
    }
    if (has_avx2()) i = add_avx2(target, source, n, t);
    for (; i + 2 <= n; i += 2) {
        int l = source[i], h = source[i + 1];
        target[i] ^= t[0][0][l & 15] ^ t[1][0][l >> 4] ^ t[2][0][h & 15] ^ t[3][0][h >> 4];
        target[i + 1] ^= t[0][1][l & 15] ^ t[1][1][l >> 4] ^ t[2][1][h & 15] ^ t[3][1][h >> 4];
    }
}

/* ---- MD5 (RFC 1321) */

typedef struct {
    uint32_t s[4];
    uint64_t size;
    uint8_t rest[64];
} Md5;

static void md5_blocks(uint32_t *s, const uint8_t *p, size_t count) {
    static const uint32_t K[64] = {
        0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
        0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
        0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
        0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
        0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
        0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
        0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
        0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391};
    uint32_t a = s[0], b = s[1], c = s[2], d = s[3];
#define STEP(f, a, b, c, d, x, i, r) a = b + _rotl(a + (f) + x + K[i], r);
#define F(b, c, d) (d ^ (b & (c ^ d)))
#define G(b, c, d) ((d & b) + (~d & c))
#define H(b, c, d) (b ^ c ^ d)
#define I(b, c, d) (c ^ (b | ~d))
#define FOUR(f, i, w0, w1, w2, w3, r0, r1, r2, r3)       \
    STEP(f(b, c, d), a, b, c, d, w[w0], i, r0)           \
    STEP(f(a, b, c), d, a, b, c, w[w1], i + 1, r1)       \
    STEP(f(d, a, b), c, d, a, b, w[w2], i + 2, r2)       \
    STEP(f(c, d, a), b, c, d, a, w[w3], i + 3, r3)
    for (; count; count--, p += 64) {
        const uint32_t *w = (const uint32_t *)p;
        uint32_t a0 = a, b0 = b, c0 = c, d0 = d;
        FOUR(F, 0, 0, 1, 2, 3, 7, 12, 17, 22) FOUR(F, 4, 4, 5, 6, 7, 7, 12, 17, 22)
        FOUR(F, 8, 8, 9, 10, 11, 7, 12, 17, 22) FOUR(F, 12, 12, 13, 14, 15, 7, 12, 17, 22)
        FOUR(G, 16, 1, 6, 11, 0, 5, 9, 14, 20) FOUR(G, 20, 5, 10, 15, 4, 5, 9, 14, 20)
        FOUR(G, 24, 9, 14, 3, 8, 5, 9, 14, 20) FOUR(G, 28, 13, 2, 7, 12, 5, 9, 14, 20)
        FOUR(H, 32, 5, 8, 11, 14, 4, 11, 16, 23) FOUR(H, 36, 1, 4, 7, 10, 4, 11, 16, 23)
        FOUR(H, 40, 13, 0, 3, 6, 4, 11, 16, 23) FOUR(H, 44, 9, 12, 15, 2, 4, 11, 16, 23)
        FOUR(I, 48, 0, 7, 14, 5, 6, 10, 15, 21) FOUR(I, 52, 12, 3, 10, 1, 6, 10, 15, 21)
        FOUR(I, 56, 8, 15, 6, 13, 6, 10, 15, 21) FOUR(I, 60, 4, 11, 2, 9, 6, 10, 15, 21)
        a += a0; b += b0; c += c0; d += d0;
    }
    s[0] = a; s[1] = b; s[2] = c; s[3] = d;
}

/* context: 88 bytes */
API void __stdcall LaMd5Start(Md5 *m) {
    m->s[0] = 0x67452301; m->s[1] = 0xefcdab89; m->s[2] = 0x98badcfe; m->s[3] = 0x10325476;
    m->size = 0;
}

API void __stdcall LaMd5Add(Md5 *m, const uint8_t *p, int64_t size) {
    size_t n = (size_t)size, have = (size_t)(m->size & 63);
    m->size += n;
    if (have) {
        size_t part = 64 - have < n ? 64 - have : n;
        memcpy(m->rest + have, p, part);
        p += part; n -= part;
        if (have + part < 64) return;
        md5_blocks(m->s, m->rest, 1);
    }
    md5_blocks(m->s, p, n / 64);
    memcpy(m->rest, p + n / 64 * 64, n & 63);
}

API void __stdcall LaMd5End(Md5 *m, uint8_t *digest) {
    uint8_t tail[128] = {0x80};
    uint64_t bits = m->size * 8;
    size_t have = (size_t)(m->size & 63), pad = have < 56 ? 56 - have : 120 - have;
    memcpy(tail + pad, &bits, 8);
    LaMd5Add(m, tail, pad + 8);
    memcpy(digest, m->s, 16);
}

/* ---- where in the data is something with one of these CRCs */

typedef struct {
    int64_t window;
    uint32_t in[256], out[256], fix;
    int32_t count;
    uint32_t *crcs;
    uint8_t seen[1 << 17];
} Search;

static int by_number(const void *a, const void *b) {
    uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;
    return x < y ? -1 : x > y;
}

API void *__stdcall LaParSearchOpen(int64_t window, const uint32_t *crcs, int32_t count) {
    Search *s = calloc(1, sizeof(*s));
    uint32_t bit[8], c;
    int i, k;
    int64_t n;
    if (!s) return NULL;
    s->crcs = malloc((size_t)count * 4 + 4);
    if (!s->crcs) {
        free(s);
        return NULL;
    }
    for (i = 0; i < 256; i++) {
        c = i;
        for (k = 0; k < 8; k++) c = c & 1 ? c >> 1 ^ 0xEDB88320 : c >> 1;
        s->in[i] = c;
    }
    /* what a byte leaves behind once the window has gone by, and what the start value does */
    for (i = 0; i < 8; i++) bit[i] = s->in[1 << i];
    c = 0xFFFFFFFF;
    for (n = 0; n < window; n++) {
        for (i = 0; i < 8; i++) bit[i] = bit[i] >> 8 ^ s->in[bit[i] & 255];
        c = c >> 8 ^ s->in[c & 255];
    }
    s->fix = ~c;
    for (i = 0; i < 256; i++)
        for (k = 0; k < 8; k++)
            if (i >> k & 1) s->out[i] ^= bit[k];
    s->window = window;
    s->count = count;
    for (i = 0; i < count; i++) {
        c = crcs[i] ^ s->fix;
        s->crcs[i] = c;
        s->seen[(c & 0xFFFFF) >> 3] |= 1 << (c & 7);
    }
    qsort(s->crcs, count, 4, by_number);
    return s;
}

/* the first place from which a window has one of the CRCs; -1: none. crc: which one.
 * limit: it stops there, so that the caller can see whether to go on (-2) */
API int64_t __stdcall LaParSearchNext(Search *s, const uint8_t *data, int64_t size, int64_t from, int64_t limit, uint32_t *crc) {
    uint32_t c = 0;
    int64_t i;
    if (from < 0 || size - from < s->window) return -1;
    for (i = from; i < from + s->window; i++) c = c >> 8 ^ s->in[(c ^ data[i]) & 255];
    for (;;) {
        if (s->seen[(c & 0xFFFFF) >> 3] >> (c & 7) & 1 && bsearch(&c, s->crcs, s->count, 4, by_number)) {
            *crc = c ^ s->fix;
            return from;
        }
        if (from + s->window >= size) return -1;
        if (from - limit >= 0) return -2;
        c = c >> 8 ^ s->in[(c ^ data[from + s->window]) & 255] ^ s->out[data[from]];
        from++;
    }
}

API void __stdcall LaParSearchClose(Search *s) {
    if (!s) return;
    free(s->crcs);
    free(s);
}

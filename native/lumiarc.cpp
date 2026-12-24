#define LIBARCHIVE_STATIC
#include "lumiarc.h"

#include <archive.h>
#include <archive_entry.h>
#include <clocale>
#include <lzma.h>
#include <new>
#include <string>
#include <vector>
#include <windows.h>
#include <zlib.h>
#include <zstd.h>

namespace {

struct Handle {
    archive *a = nullptr;
    archive_entry *entry = nullptr; /* writing: reused */
    bool writing = false;
    LaReadFn read = nullptr;
    LaSeekFn seek = nullptr;
    LaWriteFn write = nullptr;
    void *ctx = nullptr;
    std::vector<unsigned char> buffer;
    std::wstring name, link, text;
};

std::wstring Widen(const char *text) {
    if (!text) return L"";
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, nullptr, 0);
    UINT page = n > 0 ? CP_UTF8 : CP_ACP;
    if (n <= 0) n = MultiByteToWideChar(page, 0, text, -1, nullptr, 0);
    std::wstring wide(n > 0 ? n : 1, L'\0');
    MultiByteToWideChar(page, 0, text, -1, &wide[0], n);
    wide.resize(wcslen(wide.c_str()));
    return wide;
}

/* Some programs leave the structure version of an ISO's volume descriptors 0 where the standard has 1. libarchive takes
 * the whole image for something else then. */
void MendIso(unsigned char *data, int64_t at, int64_t size) {
    const int64_t sector = 2048, first = 16, last = 24, version = 881;
    for (int64_t s = first * sector; s < last * sector; s += sector) {
        if (s < at || s + sector > at + size) continue;
        unsigned char *p = data + (s - at);
        if ((p[0] == 1 || p[0] == 2) && memcmp(p + 1, "CD001\1", 6) == 0 && p[version] == 0) p[version] = 1;
    }
}

la_ssize_t OnRead(archive *a, void *data, const void **out) {
    Handle *h = static_cast<Handle *>(data);
    int64_t at = h->seek(h->ctx, 0, SEEK_CUR);
    int64_t n = h->read(h->ctx, h->buffer.data(), (int64_t)h->buffer.size());
    if (n < 0) {
        archive_set_error(a, ARCHIVE_FATAL, "read failed or cancelled");
        return ARCHIVE_FATAL;
    }
    if (at >= 0 && at < 24 * 2048) MendIso(h->buffer.data(), at, n);
    *out = h->buffer.data();
    return (la_ssize_t)n;
}

la_int64_t OnSeek(archive *, void *data, la_int64_t offset, int whence) {
    Handle *h = static_cast<Handle *>(data);
    int64_t at = h->seek(h->ctx, offset, whence);
    return at < 0 ? ARCHIVE_FATAL : at;
}

la_int64_t OnSkip(archive *, void *data, la_int64_t request) {
    Handle *h = static_cast<Handle *>(data);
    int64_t before = h->seek(h->ctx, 0, SEEK_CUR);
    int64_t end = h->seek(h->ctx, 0, SEEK_END);
    if (before < 0 || end < 0) return 0;
    int64_t target = before + request > end ? end : before + request;
    int64_t after = h->seek(h->ctx, target, SEEK_SET);
    return after < 0 ? 0 : after - before;
}

la_ssize_t OnWrite(archive *a, void *data, const void *buffer, size_t size) {
    Handle *h = static_cast<Handle *>(data);
    int64_t n = h->write(h->ctx, buffer, (int64_t)size);
    if (n < 0) {
        archive_set_error(a, ARCHIVE_FATAL, "write failed or cancelled");
        return -1;
    }
    return (la_ssize_t)n;
}

/* libarchive takes names through the C library's code page; its own ("C") has ASCII only, and an entry with another
 * name is left out without a word. The number is needed: libarchive reads it out of the locale's name. */
struct Utf8Names {
    Utf8Names() { setlocale(LC_CTYPE, ".65001"); }
} utf8Names;

} // namespace

LA_API void *__stdcall LaOpenRead(LaReadFn read, LaSeekFn seek, void *ctx, const char *charset, int32_t raw) {
    Handle *h = new Handle;
    h->read = read;
    h->seek = seek;
    h->ctx = ctx;
    h->buffer.resize(1 << 18);
    h->a = archive_read_new();
    /* not all it knows: the old ones are left out, and those that start other programs. .rpm is cpio, .deb is ar */
    archive_read_support_filter_gzip(h->a);
    archive_read_support_filter_bzip2(h->a);
    archive_read_support_filter_xz(h->a);
    archive_read_support_filter_zstd(h->a);
    archive_read_support_filter_rpm(h->a);
    if (raw) {
        archive_read_support_format_raw(h->a);
    } else {
        archive_read_support_format_7zip(h->a);
        archive_read_support_format_ar(h->a);
        archive_read_support_format_cab(h->a);
        archive_read_support_format_cpio(h->a);
        archive_read_support_format_empty(h->a);
        archive_read_support_format_iso9660(h->a);
        archive_read_support_format_rar(h->a);
        archive_read_support_format_rar5(h->a);
        archive_read_support_format_tar(h->a);
        archive_read_support_format_zip(h->a);
    }
    if (charset && *charset) archive_read_set_options(h->a, (std::string("hdrcharset=") + charset).c_str());
    archive_read_set_read_callback(h->a, OnRead);
    archive_read_set_seek_callback(h->a, OnSeek);
    archive_read_set_skip_callback(h->a, OnSkip);
    archive_read_set_callback_data(h->a, h);
    archive_read_open1(h->a); /* a failure is told by LaNext and LaError */
    return h;
}

LA_API int32_t __stdcall LaNext(void *handle, LaEntry *out) {
    Handle *h = static_cast<Handle *>(handle);
    archive_entry *e = nullptr;
    int r = archive_read_next_header(h->a, &e);
    if (r == ARCHIVE_EOF) return 0;
    if (r < ARCHIVE_WARN) return -1;

    const wchar_t *wide = archive_entry_pathname_w(e);
    h->name = wide ? wide : L"";
    const char *raw = archive_entry_pathname(e);
    if (!raw) raw = archive_entry_pathname_utf8(e);
    out->name = wide ? h->name.c_str() : nullptr;
    out->rawName = raw;

    const wchar_t *hard = archive_entry_hardlink_w(e);
    const wchar_t *soft = archive_entry_symlink_w(e);
    h->link = hard ? hard : soft ? soft : L"";
    out->linkTarget = hard || soft ? h->link.c_str() : nullptr;

    int type = archive_entry_filetype(e);
    out->kind = hard              ? LA_HARDLINK
                : type == AE_IFDIR ? LA_FOLDER
                : type == AE_IFLNK ? LA_SYMLINK
                : type == AE_IFREG || type == 0 ? LA_FILE
                                                : LA_OTHER;
    out->size = archive_entry_size_is_set(e) ? archive_entry_size(e) : -1;
    out->modified = archive_entry_mtime_is_set(e) ? archive_entry_mtime(e) : INT64_MIN;
    out->encrypted = archive_entry_is_encrypted(e) ? 1 : 0;
    out->attributes = 0;
    return 1;
}

LA_API int64_t __stdcall LaRead(void *handle, void *buffer, int64_t size) {
    Handle *h = static_cast<Handle *>(handle);
    la_ssize_t n = archive_read_data(h->a, buffer, (size_t)size);
    return n < 0 ? -1 : (int64_t)n;
}

LA_API const wchar_t *__stdcall LaFormatName(void *handle) {
    Handle *h = static_cast<Handle *>(handle);
    std::string name = archive_format_name(h->a) ? archive_format_name(h->a) : "";
    for (int i = 0; i < archive_filter_count(h->a) - 1; i++)
        name = name + " + " + archive_filter_name(h->a, i);
    h->text = Widen(name.c_str());
    return h->text.c_str();
}

LA_API void *__stdcall LaOpenWrite(LaWriteFn write, void *ctx, int32_t format, int32_t filter, int32_t level,
                                   int32_t threads) {
    Handle *h = new Handle;
    h->writing = true;
    h->write = write;
    h->ctx = ctx;
    h->a = archive_write_new();
    std::string at = std::to_string(level);
    switch (format) {
    case LA_7Z:
        archive_write_set_format_7zip(h->a);
        archive_write_set_options(h->a, level == 0 ? "7zip:compression=store" : "7zip:compression=lzma2");
        if (level > 0) archive_write_set_options(h->a, ("7zip:compression-level=" + at).c_str());
        break;
    case LA_ISO: archive_write_set_format_iso9660(h->a); break;
    case LA_RAW: archive_write_set_format_raw(h->a); break;
    default: archive_write_set_format_pax_restricted(h->a); break;
    }
    const char *module = nullptr;
    switch (filter) {
    case LA_GZIP: archive_write_add_filter_gzip(h->a); module = "gzip"; break;
    case LA_XZ: archive_write_add_filter_xz(h->a); module = "xz"; break;
    case LA_ZSTD: archive_write_add_filter_zstd(h->a); module = "zstd"; break;
    }
    if (module) {
        archive_write_set_options(h->a, (std::string(module) + ":compression-level=" + at).c_str());
        if (filter != LA_GZIP) /* not every build has threads: refusing them is no error */
            archive_write_set_options(h->a, (std::string(module) + ":threads=" + std::to_string(threads)).c_str());
    }
    archive_write_set_options(h->a, "hdrcharset=UTF-8");
    /* no padding of the last block: a single compressed file or a 7z must end where it ends */
    archive_write_set_bytes_in_last_block(h->a, 1);
    h->entry = archive_entry_new();
    if (archive_write_open2(h->a, h, nullptr, OnWrite, nullptr, nullptr) != ARCHIVE_OK) return h;
    return h;
}

LA_API int32_t __stdcall LaBegin(void *handle, const wchar_t *name, int64_t size, int64_t modified, int32_t kind) {
    Handle *h = static_cast<Handle *>(handle);
    archive_entry_clear(h->entry);
    archive_entry_copy_pathname_w(h->entry, name);
    archive_entry_set_filetype(h->entry, kind == LA_FOLDER ? AE_IFDIR : AE_IFREG);
    archive_entry_set_perm(h->entry, kind == LA_FOLDER ? 0755 : 0644);
    archive_entry_set_size(h->entry, kind == LA_FOLDER ? 0 : size);
    if (modified != INT64_MIN) archive_entry_set_mtime(h->entry, modified, 0);
    return archive_write_header(h->a, h->entry) < ARCHIVE_WARN ? -1 : 0;
}

LA_API int64_t __stdcall LaWrite(void *handle, const void *buffer, int64_t size) {
    Handle *h = static_cast<Handle *>(handle);
    la_ssize_t n = archive_write_data(h->a, buffer, (size_t)size);
    return n < 0 ? -1 : (int64_t)n;
}

LA_API int32_t __stdcall LaFinish(void *handle) {
    Handle *h = static_cast<Handle *>(handle);
    return archive_write_close(h->a) < ARCHIVE_WARN ? -1 : 0;
}

LA_API const wchar_t *__stdcall LaError(void *handle) {
    Handle *h = static_cast<Handle *>(handle);
    const char *text = archive_error_string(h->a);
    int code = archive_errno(h->a);
    h->text = text ? Widen(text) : code ? L"error " + std::to_wstring(code) : L"";
    return h->text.c_str();
}

LA_API void __stdcall LaClose(void *handle) {
    Handle *h = static_cast<Handle *>(handle);
    if (!h) return;
    if (h->writing) {
        archive_write_fail(h->a); /* closed already: no effect; else nothing more is written */
        archive_write_free(h->a);
        archive_entry_free(h->entry);
    } else
        archive_read_free(h->a);
    delete h;
}

/* zlib-ng for the ZIP engine: raw deflate, and the streams are the caller's (zlib 1.3 layout) */
LA_API int32_t __stdcall LaInflateInit(z_stream *s) { return inflateInit2(s, -15); }
LA_API int32_t __stdcall LaInflate(z_stream *s, int32_t flush) { return inflate(s, flush); }
LA_API int32_t __stdcall LaInflateReset(z_stream *s) { return inflateReset(s); }
LA_API int32_t __stdcall LaInflateEnd(z_stream *s) { return inflateEnd(s); }
LA_API int32_t __stdcall LaDeflateInit(z_stream *s, int32_t level) {
    return deflateInit2(s, level, Z_DEFLATED, -15, 9, Z_DEFAULT_STRATEGY);
}
LA_API int32_t __stdcall LaDeflateReset(z_stream *s) { return deflateReset(s); }
LA_API int32_t __stdcall LaDeflateDictionary(z_stream *s, const uint8_t *data, uint32_t size) {
    return deflateSetDictionary(s, data, size);
}
LA_API int64_t __stdcall LaDeflateBound(z_stream *s, uint32_t size) { return (int64_t)deflateBound(s, size); }
LA_API int32_t __stdcall LaDeflate(z_stream *s, int32_t flush) { return deflate(s, flush); }
LA_API int32_t __stdcall LaDeflateEnd(z_stream *s) { return deflateEnd(s); }
LA_API uint32_t __stdcall LaCrc32(uint32_t crc, const uint8_t *data, uint32_t size) {
    return (uint32_t)crc32(crc, data, size);
}

/* Zstandard for the ZIP engine (method 93): one frame at a time, and a stream for what other programs made */
LA_API void *__stdcall LaZstdOpen(int32_t writing) {
    return writing ? (void *)ZSTD_createCCtx() : (void *)ZSTD_createDCtx();
}
LA_API void __stdcall LaZstdClose(void *context, int32_t writing) {
    if (writing)
        ZSTD_freeCCtx((ZSTD_CCtx *)context);
    else
        ZSTD_freeDCtx((ZSTD_DCtx *)context);
}
LA_API int64_t __stdcall LaZstdBound(int64_t size) { return (int64_t)ZSTD_compressBound((size_t)size); }
/* the size of the result, -1: failed */
LA_API int64_t __stdcall LaZstdCompress(void *context, void *out, int64_t outSize, const void *in, int64_t inSize,
                                        int32_t level) {
    size_t n = ZSTD_compressCCtx((ZSTD_CCtx *)context, out, (size_t)outSize, in, (size_t)inSize, level);
    return ZSTD_isError(n) ? -1 : (int64_t)n;
}
LA_API int64_t __stdcall LaZstdDecompress(void *context, void *out, int64_t outSize, const void *in, int64_t inSize) {
    size_t n = ZSTD_decompressDCtx((ZSTD_DCtx *)context, out, (size_t)outSize, in, (size_t)inSize);
    return ZSTD_isError(n) ? -1 : (int64_t)n;
}
/* inUsed, outUsed: how far it came. 0: at the end of a frame, 1: goes on, -1: failed */
LA_API int32_t __stdcall LaZstdStep(void *context, void *out, int64_t outSize, int64_t *outUsed, const void *in,
                                    int64_t inSize, int64_t *inUsed) {
    ZSTD_outBuffer o = {out, (size_t)outSize, 0};
    ZSTD_inBuffer i = {in, (size_t)inSize, 0};
    size_t n = ZSTD_decompressStream((ZSTD_DCtx *)context, &o, &i);
    *outUsed = (int64_t)o.pos;
    *inUsed = (int64_t)i.pos;
    return ZSTD_isError(n) ? -1 : n == 0 ? 0 : 1;
}

/* LZMA2 for the .7z and .xz lumiZip packs on every core: one raw stream at a time, made in steps so that the caller can
 * stop. Without anything before it a stream starts with a reset of the dictionary, with it only the coder's state is
 * reset. So streams that follow each other are one ordinary stream when the end mark (one byte 0) between them is left
 * out. */
namespace {
struct Lzma2 {
    lzma_stream stream = LZMA_STREAM_INIT;
    lzma_options_lzma options;
    lzma_filter chain[2];
    /* the presets of xz, which is what libarchive uses too */
    bool Set(int32_t level, uint32_t dictionary) {
        if (lzma_lzma_preset(&options, (uint32_t)level)) return false;
        options.dict_size = dictionary;
        chain[0] = {LZMA_FILTER_LZMA2, &options};
        chain[1] = {LZMA_VLI_UNKNOWN, nullptr};
        return true;
    }
};
} // namespace

LA_API void *__stdcall LaLzma2Open(void) { return new (std::nothrow) Lzma2; }
LA_API void __stdcall LaLzma2Close(void *context) {
    Lzma2 *c = static_cast<Lzma2 *>(context);
    if (!c) return;
    lzma_end(&c->stream);
    delete c;
}
LA_API int64_t __stdcall LaLzma2Memory(int32_t level, uint32_t dictionary) {
    Lzma2 c;
    if (!c.Set(level, dictionary)) return -1;
    return (int64_t)lzma_raw_encoder_memusage(c.chain); /* UINT64_MAX: -1 */
}
LA_API int32_t __stdcall LaLzma2Start(void *context, int32_t level, uint32_t dictionary, const void *before,
                                      int64_t beforeSize) {
    Lzma2 *c = static_cast<Lzma2 *>(context);
    if (!c->Set(level, dictionary)) return -1;
    c->options.preset_dict = (const uint8_t *)before; /* read by the call only */
    c->options.preset_dict_size = (uint32_t)beforeSize;
    lzma_ret r = lzma_raw_encoder(&c->stream, c->chain); /* what the stream before allocated is used again */
    return r == LZMA_OK ? 0 : r == LZMA_MEM_ERROR ? -2 : -1;
}
LA_API int32_t __stdcall LaLzma2Step(void *context, void *out, int64_t outSize, int64_t *outUsed, const void *in,
                                     int64_t inSize, int64_t *inUsed, int32_t last) {
    lzma_stream *s = &static_cast<Lzma2 *>(context)->stream;
    s->next_in = (const uint8_t *)in;
    s->avail_in = (size_t)inSize;
    s->next_out = (uint8_t *)out;
    s->avail_out = (size_t)outSize;
    lzma_ret r = lzma_code(s, last ? LZMA_FINISH : LZMA_RUN);
    *inUsed = inSize - (int64_t)s->avail_in;
    *outUsed = outSize - (int64_t)s->avail_out;
    return r == LZMA_STREAM_END ? 0 : r == LZMA_OK || r == LZMA_BUF_ERROR ? 1 : -1;
}

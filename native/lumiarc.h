/* lumiarc.dll - the archive formats lumiZip does not write itself (7z, tar, iso, rar, cab, lzh ...), over libarchive.
 *
 * Everything goes through callbacks, so the caller owns the files: split volumes, progress and cancelling are the
 * caller's. A handle belongs to one thread at a time; different handles may be used side by side. */
#pragma once

#include <stdint.h>

#define LA_API extern "C" __declspec(dllexport)

/* bytes read (0 = the end, < 0 = failed or cancelled) */
typedef int64_t(__stdcall *LaReadFn)(void *ctx, void *buffer, int64_t size);
/* the new position from the start, < 0 = failed */
typedef int64_t(__stdcall *LaSeekFn)(void *ctx, int64_t offset, int32_t origin);
/* bytes taken, < 0 = failed or cancelled */
typedef int64_t(__stdcall *LaWriteFn)(void *ctx, const void *buffer, int64_t size);

enum LaFormat { LA_7Z = 1, LA_TAR = 2, LA_ISO = 3, LA_RAW = 4 };
enum LaFilter { LA_NONE = 0, LA_GZIP = 1, LA_XZ = 2, LA_ZSTD = 3 };
enum LaKind { LA_FILE = 0, LA_FOLDER = 1, LA_SYMLINK = 2, LA_HARDLINK = 3, LA_OTHER = 4 };

struct LaEntry {
    const wchar_t *name;       /* NULL: only rawName could be read */
    const char *rawName;       /* as stored, or converted by the C library */
    const wchar_t *linkTarget; /* links only, else NULL */
    int64_t size;              /* -1: not known before reading */
    int64_t modified;          /* seconds since 1970 (UTC), INT64_MIN: none */
    int32_t kind;
    int32_t encrypted;
    uint32_t attributes; /* DOS attributes, 0 when the format has none */
};

LA_API void *__stdcall LaOpenRead(LaReadFn read, LaSeekFn seek, void *ctx, const char *charset, int32_t raw);
LA_API int32_t __stdcall LaNext(void *handle, LaEntry *entry); /* 1 = an entry, 0 = the end, < 0 = failed */
LA_API int64_t __stdcall LaRead(void *handle, void *buffer, int64_t size);
LA_API const wchar_t *__stdcall LaFormatName(void *handle);

LA_API void *__stdcall LaOpenWrite(LaWriteFn write, void *ctx, int32_t format, int32_t filter, int32_t level,
                                   int32_t threads);
LA_API int32_t __stdcall LaBegin(void *handle, const wchar_t *name, int64_t size, int64_t modified, int32_t kind);
LA_API int64_t __stdcall LaWrite(void *handle, const void *buffer, int64_t size);
LA_API int32_t __stdcall LaFinish(void *handle);

LA_API const wchar_t *__stdcall LaError(void *handle);
LA_API void __stdcall LaClose(void *handle);

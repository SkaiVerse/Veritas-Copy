// Linux-only test adapter for the raw DEFLATE operation used by ZipArchiveReader.
// Apple builds use the system Compression framework directly.
#include <zlib.h>
#include <limits.h>
#define COMPRESSION_ZLIB 0x205
static inline size_t compression_decode_buffer(unsigned char *dst, size_t capacity,
    const unsigned char *src, size_t count, void *scratch, int algorithm) {
    if (algorithm != COMPRESSION_ZLIB || count > UINT_MAX || capacity > UINT_MAX) return 0;
    z_stream stream = {0};
    stream.next_in = (Bytef *)src;
    stream.avail_in = (uInt)count;
    stream.next_out = dst;
    stream.avail_out = (uInt)capacity;
    if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) return 0;
    int status = inflate(&stream, Z_FINISH);
    inflateEnd(&stream);
    return status == Z_STREAM_END ? stream.total_out : 0;
}

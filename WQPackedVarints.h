// Conservative display hint for an otherwise untyped Protobuf LEN payload.
// Do not use this to identify a file, infer field names or choose a signed type.
#pragma once
#include <stdint.h>
#include <stddef.h>

static inline size_t WQPackedVarintCount(const uint8_t *p, size_t size, size_t budget)
{
    // Limit speculative work independently of the surrounding message parser.
    if (!p || size < 6 || size > 32768) return 0;
    size_t count = 0, small = 0;
    uint32_t controls = 0;
    for (size_t i = 0; i < size; ) {
        unsigned v = p[i++];
        if (v & 128) {
            // Only canonical one- and two-byte values. Longer integers need
            // a schema, as do short, uniform, or mostly printable runs.
            if (i == size || !p[i] || p[i] >= 128) return 0;
            v = (v & 127) | ((unsigned)p[i++] << 7);
        }
        if (++count > budget || count > 16384) return 0;
        if (v < 32 && v) controls |= UINT32_C(1) << v;
        if (v < 256) small++;
    }
    if (count < 6 || small * 4 < count * 3) return 0;
    controls &= controls - 1;
    return (controls & (controls - 1)) ? count : 0;
}

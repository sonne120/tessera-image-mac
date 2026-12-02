#include "TransformOperation.h"
#include "PixelHelpers.h"
#include <cstring>

TransformOperation::TransformOperation(Kind kind_) : kind(kind_) {}

void TransformOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
    if (!src || !src->data || src->width <= 0 || src->height <= 0 || !dst) return;

    const int w = src->width;
    const int h = src->height;
    const int c = src->channels;
    const bool swaps = kind == Kind::Rotate90 || kind == Kind::Rotate270;
    const int outW = swaps ? h : w;
    const int outH = swaps ? w : h;
    if (!ip::allocateOutput(dst, outW, outH, c)) return;

    for (int y = 0; y < outH; ++y) {
        for (int x = 0; x < outW; ++x) {
            int sx = x;
            int sy = y;
            switch (kind) {
            case Kind::Rotate90:       sx = y;         sy = h - 1 - x; break;
            case Kind::Rotate180:      sx = w - 1 - x; sy = h - 1 - y; break;
            case Kind::Rotate270:      sx = w - 1 - y; sy = x;         break;
            case Kind::FlipHorizontal: sx = w - 1 - x;                 break;
            case Kind::FlipVertical:                   sy = h - 1 - y; break;
            }
            std::memcpy(dst->data + (static_cast<size_t>(y) * outW + x) * c,
                        src->data + (static_cast<size_t>(sy) * w + sx) * c,
                        static_cast<size_t>(c));
        }
    }
}

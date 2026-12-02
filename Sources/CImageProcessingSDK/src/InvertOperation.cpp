// Replaced by ColorMatrixOperation: this filter is now the matrix
// ColorMatrixOperation::invert(), multiplied with every pixel of a tile.
// The old InvertOperation is kept below, commented out, for reference.

// #include "InvertOperation.h"
// #include "PixelHelpers.h"
//
// void InvertOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
//     if (!src || !src->data || src->width <= 0 || src->height <= 0 || !dst) return;
//
//     const int w = src->width;
//     const int h = src->height;
//     const int c = src->channels;
//     if (!ip::allocateOutput(dst, w, h, c)) return;
//
//     const int color = ip::colorChannels(c);
//     for (int i = 0; i < w * h; ++i) {
//         const unsigned char* sp = src->data + i * c;
//         unsigned char* dp = dst->data + i * c;
//         for (int ch = 0; ch < color; ++ch) dp[ch] = static_cast<unsigned char>(255 - sp[ch]);
//         for (int ch = color; ch < c; ++ch) dp[ch] = sp[ch];
//     }
// }

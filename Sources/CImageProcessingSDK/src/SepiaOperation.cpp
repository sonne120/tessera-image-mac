// Replaced by ColorMatrixOperation: this filter is now the matrix
// ColorMatrixOperation::sepia(), multiplied with every pixel of a tile.
// The old SepiaOperation is kept below, commented out, for reference.

// #include "SepiaOperation.h"
// #include "PixelHelpers.h"
// #include <cstring>
//
// void SepiaOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
//     if (!src || !src->data || src->width <= 0 || src->height <= 0 || !dst) return;
//
//     const int w = src->width;
//     const int h = src->height;
//     const int c = src->channels;
//     if (!ip::allocateOutput(dst, w, h, c)) return;
//
//     if (c < 3) {
//         std::memcpy(dst->data, src->data, static_cast<size_t>(w) * h * c);
//         return;
//     }
//
//     for (int i = 0; i < w * h; ++i) {
//         const unsigned char* sp = src->data + i * c;
//         unsigned char* dp = dst->data + i * c;
//         const int r = sp[0], g = sp[1], b = sp[2];
//
//         dp[0] = ip::clampToByte((402 * r + 787 * g + 194 * b + 512) >> 10);
//         dp[1] = ip::clampToByte((357 * r + 702 * g + 172 * b + 512) >> 10);
//         dp[2] = ip::clampToByte((279 * r + 547 * g + 134 * b + 512) >> 10);
//         for (int ch = 3; ch < c; ++ch) dp[ch] = sp[ch];
//     }
// }

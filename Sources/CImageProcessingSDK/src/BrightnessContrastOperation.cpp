// Replaced by ColorMatrixOperation: this filter is now the matrix
// ColorMatrixOperation::brightnessContrast(brightness, contrast), multiplied with every pixel of a tile.
// The old BrightnessContrastOperation is kept below, commented out, for reference.

// #include "BrightnessContrastOperation.h"
// #include "PixelHelpers.h"
// #include <cmath>
//
// BrightnessContrastOperation::BrightnessContrastOperation(int brightness_, double contrast_)
//     : brightness(brightness_), contrast(contrast_ < 0 ? 0 : contrast_) {}
//
// void BrightnessContrastOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
//     if (!src || !src->data || src->width <= 0 || src->height <= 0 || !dst) return;
//
//     const int w = src->width;
//     const int h = src->height;
//     const int c = src->channels;
//     if (!ip::allocateOutput(dst, w, h, c)) return;
//
//     unsigned char curve[256];
//     for (int value = 0; value < 256; ++value) {
//         const double out = (value - 128) * contrast + 128 + brightness;
//         curve[value] = ip::clampToByte(static_cast<int>(std::lround(out)));
//     }
//
//     const int color = ip::colorChannels(c);
//     for (int i = 0; i < w * h; ++i) {
//         const unsigned char* sp = src->data + i * c;
//         unsigned char* dp = dst->data + i * c;
//         for (int ch = 0; ch < color; ++ch) dp[ch] = curve[sp[ch]];
//         for (int ch = color; ch < c; ++ch) dp[ch] = sp[ch];
//     }
// }

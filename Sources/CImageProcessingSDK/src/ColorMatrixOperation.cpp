#include "ColorMatrixOperation.h"
#include "PixelHelpers.h"
#include <algorithm>
#include <cmath>

namespace {
    const int kShift = 16;
    const double kOne = 65536.0;
}

ColorMatrixOperation::ColorMatrixOperation(const ColorMatrix& matrix) {
    for (int row = 0; row < 3; ++row) {
        for (int col = 0; col < 4; ++col) {
            weights[row][col] = std::llround(matrix[row * 4 + col] * kOne);
        }
        weights[row][3] += int64_t(1) << (kShift - 1);
    }
}

void ColorMatrixOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
    if (!src || !src->data || src->width <= 0 || src->height <= 0 || !dst) return;

    const int w = src->width;
    const int h = src->height;
    const int c = src->channels;
    if (!ip::allocateOutput(dst, w, h, c)) return;

    const int color = ip::colorChannels(c);
    for (int i = 0; i < w * h; ++i) {
        const unsigned char* sp = src->data + i * c;
        unsigned char* dp = dst->data + i * c;

        const int64_t pixel[3] = {
            sp[0],
            color == 3 ? sp[1] : sp[0],
            color == 3 ? sp[2] : sp[0]
        };

        for (int row = 0; row < color; ++row) {
            const int64_t* m = weights[row];
            const int64_t sum = m[0] * pixel[0] + m[1] * pixel[1] + m[2] * pixel[2] + m[3];
            dp[row] = ip::clampToByte(static_cast<int>(sum >> kShift));
        }
        for (int ch = color; ch < c; ++ch) dp[ch] = sp[ch];
    }
}

ColorMatrix ColorMatrixOperation::identity() {
    return {1, 0, 0, 0,
            0, 1, 0, 0,
            0, 0, 1, 0};
}

ColorMatrix ColorMatrixOperation::grayscale() {
    const double r = 77.0 / 256.0;
    const double g = 150.0 / 256.0;
    const double b = 29.0 / 256.0;
    return {r, g, b, -0.5,
            r, g, b, -0.5,
            r, g, b, -0.5};
}

ColorMatrix ColorMatrixOperation::invert() {
    return {-1, 0, 0, 255,
            0, -1, 0, 255,
            0, 0, -1, 255};
}

ColorMatrix ColorMatrixOperation::sepia() {
    return {0.393, 0.769, 0.189, 0,
            0.349, 0.686, 0.168, 0,
            0.272, 0.534, 0.131, 0};
}

ColorMatrix ColorMatrixOperation::brightnessContrast(int brightness, double contrast) {
    const double scale = contrast < 0 ? 0 : contrast;
    const double offset = 128.0 * (1.0 - scale) + brightness;
    return {scale, 0, 0, offset,
            0, scale, 0, offset,
            0, 0, scale, offset};
}

ColorMatrix ColorMatrixOperation::tint(int red, int green, int blue, double amount) {
    const double a = std::clamp(amount, 0.0, 1.0);
    const double keep = 1.0 - a;
    const double r = std::clamp(red, 0, 255);
    const double g = std::clamp(green, 0, 255);
    const double b = std::clamp(blue, 0, 255);
    return {keep, 0, 0, a * r,
            0, keep, 0, a * g,
            0, 0, keep, a * b};
}

ColorMatrix ColorMatrixOperation::multiply(const ColorMatrix& second, const ColorMatrix& first) {
    ColorMatrix out{};
    for (int row = 0; row < 3; ++row) {
        for (int col = 0; col < 4; ++col) {
            double sum = col == 3 ? second[row * 4 + 3] : 0;
            for (int k = 0; k < 3; ++k) sum += second[row * 4 + k] * first[k * 4 + col];
            out[row * 4 + col] = sum;
        }
    }
    return out;
}

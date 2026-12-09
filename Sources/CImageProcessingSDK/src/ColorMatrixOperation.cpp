#include "ColorMatrixOperation.h"
#include "PixelHelpers.h"
#include <algorithm>
#include <atomic>
#include <cmath>

#if defined(__ARM_NEON) || defined(__aarch64__)
#include <arm_neon.h>
#endif

namespace ip {
    extern std::atomic<bool> g_simd_enabled;
}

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
    int i = 0;
    const int total = w * h;

#if defined(__ARM_NEON) || defined(__aarch64__)
    const bool fitsInt32 = [&] {
        for (int r = 0; r < 3; ++r)
            for (int col = 0; col < 4; ++col)
                if (std::abs(weights[r][col]) > (int64_t(1) << 21)) return false;
        return true;
    }();

    if (c == 4 && color == 3 && fitsInt32 && ip::g_simd_enabled.load(std::memory_order_acquire)) {
        const int32x4_t w00 = vdupq_n_s32(static_cast<int32_t>(weights[0][0]));
        const int32x4_t w01 = vdupq_n_s32(static_cast<int32_t>(weights[0][1]));
        const int32x4_t w02 = vdupq_n_s32(static_cast<int32_t>(weights[0][2]));
        const int32x4_t w03 = vdupq_n_s32(static_cast<int32_t>(weights[0][3]));

        const int32x4_t w10 = vdupq_n_s32(static_cast<int32_t>(weights[1][0]));
        const int32x4_t w11 = vdupq_n_s32(static_cast<int32_t>(weights[1][1]));
        const int32x4_t w12 = vdupq_n_s32(static_cast<int32_t>(weights[1][2]));
        const int32x4_t w13 = vdupq_n_s32(static_cast<int32_t>(weights[1][3]));

        const int32x4_t w20 = vdupq_n_s32(static_cast<int32_t>(weights[2][0]));
        const int32x4_t w21 = vdupq_n_s32(static_cast<int32_t>(weights[2][1]));
        const int32x4_t w22 = vdupq_n_s32(static_cast<int32_t>(weights[2][2]));
        const int32x4_t w23 = vdupq_n_s32(static_cast<int32_t>(weights[2][3]));

        const int32x4_t vZero = vdupq_n_s32(0);
        const int32x4_t vMax = vdupq_n_s32(255);

        for (; i + 8 <= total; i += 8) {
            const uint8x8x4_t px = vld4_u8(src->data + i * 4);
            const uint16x8_t r16 = vmovl_u8(px.val[0]);
            const uint16x8_t g16 = vmovl_u8(px.val[1]);
            const uint16x8_t b16 = vmovl_u8(px.val[2]);

            auto processHalf = [&](int32x4_t r, int32x4_t g, int32x4_t b,
                                   int32x4_t& outR, int32x4_t& outG, int32x4_t& outB) {
                int32x4_t sr = vmlaq_s32(vmlaq_s32(vmlaq_s32(w03, w00, r), w01, g), w02, b);
                int32x4_t sg = vmlaq_s32(vmlaq_s32(vmlaq_s32(w13, w10, r), w11, g), w12, b);
                int32x4_t sb = vmlaq_s32(vmlaq_s32(vmlaq_s32(w23, w20, r), w21, g), w22, b);

                outR = vminq_s32(vmaxq_s32(vshrq_n_s32(sr, 16), vZero), vMax);
                outG = vminq_s32(vmaxq_s32(vshrq_n_s32(sg, 16), vZero), vMax);
                outB = vminq_s32(vmaxq_s32(vshrq_n_s32(sb, 16), vZero), vMax);
            };

            int32x4_t rLo, gLo, bLo, rHi, gHi, bHi;
            processHalf(vreinterpretq_s32_u32(vmovl_u16(vget_low_u16(r16))),
                        vreinterpretq_s32_u32(vmovl_u16(vget_low_u16(g16))),
                        vreinterpretq_s32_u32(vmovl_u16(vget_low_u16(b16))),
                        rLo, gLo, bLo);
            processHalf(vreinterpretq_s32_u32(vmovl_u16(vget_high_u16(r16))),
                        vreinterpretq_s32_u32(vmovl_u16(vget_high_u16(g16))),
                        vreinterpretq_s32_u32(vmovl_u16(vget_high_u16(b16))),
                        rHi, gHi, bHi);

            uint8x8x4_t outPx;
            outPx.val[0] = vqmovun_s16(vcombine_s16(vqmovn_s32(rLo), vqmovn_s32(rHi)));
            outPx.val[1] = vqmovun_s16(vcombine_s16(vqmovn_s32(gLo), vqmovn_s32(gHi)));
            outPx.val[2] = vqmovun_s16(vcombine_s16(vqmovn_s32(bLo), vqmovn_s32(bHi)));
            outPx.val[3] = px.val[3];
            vst4_u8(dst->data + i * 4, outPx);
        }
    }
#endif

    for (; i < total; ++i) {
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

// Levels without gamma is a straight line per channel, so it fits the matrix:
// out = (in - black) * 255 / (white - black).
ColorMatrix ColorMatrixOperation::levels(int blackPoint, int whitePoint) {
    const int bp = std::clamp(blackPoint, 0, 254);
    const int wp = std::clamp(whitePoint, bp + 1, 255);
    const double scale = 255.0 / static_cast<double>(wp - bp);
    const double offset = -bp * scale;
    return {scale, 0, 0, offset,
            0, scale, 0, offset,
            0, 0, scale, offset};
}

ColorMatrix ColorMatrixOperation::hueSaturation(double hueDegrees, double saturation) {
    const double s = std::clamp(saturation, 0.0, 3.0);
    const double lr = 0.2126;
    const double lg = 0.7152;
    const double lb = 0.0722;
    const double invS = 1.0 - s;
    const ColorMatrix satMat = {
        invS * lr + s, invS * lg,     invS * lb,     0,
        invS * lr,     invS * lg + s, invS * lb,     0,
        invS * lr,     invS * lg,     invS * lb + s, 0
    };

    const double rad = hueDegrees * (3.14159265358979323846 / 180.0);
    const double c = std::cos(rad);
    const double sn = std::sin(rad);
    const ColorMatrix hueMat = {
        0.213 + 0.787 * c - 0.213 * sn, 0.715 - 0.715 * c - 0.715 * sn, 0.072 - 0.072 * c + 0.928 * sn, 0,
        0.213 - 0.213 * c + 0.143 * sn, 0.715 + 0.285 * c + 0.140 * sn, 0.072 - 0.072 * c - 0.283 * sn, 0,
        0.213 - 0.213 * c - 0.787 * sn, 0.715 - 0.715 * c + 0.715 * sn, 0.072 + 0.928 * c + 0.072 * sn, 0
    };

    return multiply(hueMat, satMat);
}

ColorMatrix ColorMatrixOperation::multiply(const ColorMatrix& second, const ColorMatrix& first) {
    ColorMatrix out{};

    // Old loop order (row -> col -> k), kept commented for investigation:
    // for (int row = 0; row < 3; ++row) {
    //     for (int col = 0; col < 4; ++col) {
    //         double sum = col == 3 ? second[row * 4 + 3] : 0;
    //         for (int k = 0; k < 3; ++k) sum += second[row * 4 + k] * first[k * 4 + col];
    //         out[row * 4 + col] = sum;
    //     }
    // }

#if defined(__ARM_NEON) || defined(__aarch64__)
    if (ip::g_simd_enabled.load(std::memory_order_acquire)) {
        const float64x2_t f0_lo = vld1q_f64(&first[0]);
        const float64x2_t f0_hi = vld1q_f64(&first[2]);
        const float64x2_t f1_lo = vld1q_f64(&first[4]);
        const float64x2_t f1_hi = vld1q_f64(&first[6]);
        const float64x2_t f2_lo = vld1q_f64(&first[8]);
        const float64x2_t f2_hi = vld1q_f64(&first[10]);

        for (int row = 0; row < 3; ++row) {
            const float64x2_t s0 = vdupq_n_f64(second[row * 4 + 0]);
            const float64x2_t s1 = vdupq_n_f64(second[row * 4 + 1]);
            const float64x2_t s2 = vdupq_n_f64(second[row * 4 + 2]);

            float64x2_t acc_lo = vmulq_f64(s0, f0_lo);
            float64x2_t acc_hi = vmulq_f64(s0, f0_hi);
            acc_lo = vfmaq_f64(acc_lo, s1, f1_lo);
            acc_hi = vfmaq_f64(acc_hi, s1, f1_hi);
            acc_lo = vfmaq_f64(acc_lo, s2, f2_lo);
            acc_hi = vfmaq_f64(acc_hi, s2, f2_hi);

            const float64x2_t offset = {0.0, second[row * 4 + 3]};
            acc_hi = vaddq_f64(acc_hi, offset);

            vst1q_f64(&out[row * 4 + 0], acc_lo);
            vst1q_f64(&out[row * 4 + 2], acc_hi);
        }
        return out;
    }
#endif

    // Cache-friendly C/C++ row-major loop order: row -> k -> col
    for (int row = 0; row < 3; ++row) {
        out[row * 4 + 3] = second[row * 4 + 3];
        for (int k = 0; k < 3; ++k) {
            const double s = second[row * 4 + k];
            for (int col = 0; col < 4; ++col) {
                out[row * 4 + col] += s * first[k * 4 + col];
            }
        }
    }
    return out;
}

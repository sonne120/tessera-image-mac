#include "NewOperations.h"
#include "PixelHelpers.h"
#include <algorithm>
#include <cmath>
#include <vector>

// --- GaussianBlurOperation ---

GaussianBlurOperation::GaussianBlurOperation(double sigma_) : sigma(std::max(0.1, sigma_)) {}

int GaussianBlurOperation::haloForSigma(double s) {
    return std::max(1, static_cast<int>(std::ceil(std::max(0.1, s) * 2.5)));
}

void GaussianBlurOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
    if (!src || !src->data || src->width <= 0 || src->height <= 0 || !dst) return;

    const int w = src->width;
    const int h = src->height;
    const int c = src->channels;
    if (!ip::allocateOutput(dst, w, h, c)) return;

    const int r = haloForSigma(sigma);
    std::vector<double> kernel(2 * r + 1);
    double sum = 0.0;
    const double invTwoSigmaSq = 1.0 / (2.0 * sigma * sigma);
    for (int i = -r; i <= r; ++i) {
        const double v = std::exp(-(i * i) * invTwoSigmaSq);
        kernel[i + r] = v;
        sum += v;
    }
    for (double& v : kernel) v /= sum;

    std::vector<unsigned char> tmp(static_cast<size_t>(w) * h * c);
    const int color = ip::colorChannels(c);

    // Horizontal pass
    for (int y = 0; y < h; ++y) {
        const unsigned char* inRow = src->data + static_cast<size_t>(y) * w * c;
        unsigned char* outRow = tmp.data() + static_cast<size_t>(y) * w * c;
        for (int x = 0; x < w; ++x) {
            double acc[3] = {0, 0, 0};
            for (int k = -r; k <= r; ++k) {
                const int sx = std::clamp(x + k, 0, w - 1);
                const double wgt = kernel[k + r];
                const unsigned char* p = inRow + sx * c;
                for (int ch = 0; ch < color; ++ch) {
                    acc[ch] += p[ch] * wgt;
                }
            }
            unsigned char* dp = outRow + x * c;
            for (int ch = 0; ch < color; ++ch) {
                dp[ch] = ip::clampToByte(static_cast<int>(std::lround(acc[ch])));
            }
            for (int ch = color; ch < c; ++ch) dp[ch] = inRow[x * c + ch];
        }
    }

    // Vertical pass
    for (int y = 0; y < h; ++y) {
        unsigned char* outRow = dst->data + static_cast<size_t>(y) * w * c;
        for (int x = 0; x < w; ++x) {
            double acc[3] = {0, 0, 0};
            for (int k = -r; k <= r; ++k) {
                const int sy = std::clamp(y + k, 0, h - 1);
                const double wgt = kernel[k + r];
                const unsigned char* p = tmp.data() + (static_cast<size_t>(sy) * w + x) * c;
                for (int ch = 0; ch < color; ++ch) {
                    acc[ch] += p[ch] * wgt;
                }
            }
            unsigned char* dp = outRow + x * c;
            for (int ch = 0; ch < color; ++ch) {
                dp[ch] = ip::clampToByte(static_cast<int>(std::lround(acc[ch])));
            }
            for (int ch = color; ch < c; ++ch) dp[ch] = tmp[(static_cast<size_t>(y) * w + x) * c + ch];
        }
    }
}

// --- BilateralOperation ---

BilateralOperation::BilateralOperation(double spatialSigma_, double rangeSigma_)
    : spatialSigma(std::clamp(spatialSigma_, 0.5, 16.0))
    , rangeSigma(std::clamp(rangeSigma_, 1.0, 200.0))
    , radius(haloForSigma(spatialSigma_))
{
    const double invSpatial = -1.0 / (2.0 * spatialSigma * spatialSigma);
    const double invRangeL1 = -1.0 / (6.0 * rangeSigma * rangeSigma);

    const int side = 2 * radius + 1;
    spatialWeights1D.resize(static_cast<size_t>(side));
    for (int d = -radius; d <= radius; ++d) {
        spatialWeights1D[d + radius] = static_cast<float>(std::exp((d * d) * invSpatial));
    }

    // ~3 KB L1-resident LUT indexed by L1 color distance |dR| + |dG| + |dB| in [0, 765]
    for (int l1 = 0; l1 <= 765; ++l1) {
        rangeLutL1[l1] = static_cast<float>(std::exp((l1 * l1) * invRangeL1));
    }
}

int BilateralOperation::haloForSigma(double s) {
    return std::max(1, static_cast<int>(std::ceil(std::clamp(s, 0.5, 16.0) * 1.5)));
}

/*
// Old 2D non-separable BilateralOperation (with 762 KB distSq LUT), kept for investigation:
void BilateralOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
    ...
    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            ...
            for (int dy = -r; dy <= r; ++dy) {
                const int sy = std::clamp(y + dy, 0, h - 1);
                for (int dx = -r; dx <= r; ++dx) {
                    const int sx = std::clamp(x + dx, 0, w - 1);
                    ...
                    const int distSq = d0 * d0 + d1 * d1 + d2 * d2;
                    const float wgt = spatialRow[dx + r] * rLut[distSq];
                    ...
                }
            }
        }
    }
}
*/

void BilateralOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
    if (!src || !src->data || src->width <= 0 || src->height <= 0 || !dst) return;

    const int w = src->width;
    const int h = src->height;
    const int c = src->channels;
    if (!ip::allocateOutput(dst, w, h, c)) return;

    const int r = radius;
    const int color = ip::colorChannels(c);
    const float* spW = spatialWeights1D.data();
    const float* rLut = rangeLutL1.data();

    std::vector<unsigned char> tmp(static_cast<size_t>(w) * h * c);

    // 1. Horizontal 1D bilateral pass (src -> tmp)
    for (int y = 0; y < h; ++y) {
        const unsigned char* inRow = src->data + static_cast<size_t>(y) * w * c;
        unsigned char* outRow = tmp.data() + static_cast<size_t>(y) * w * c;

        const int leftEnd = std::min(r, w);
        const int rightStart = std::max(leftEnd, w - r);

        auto horizPixel = [&](int x, bool checkBounds) {
            const unsigned char* center = inRow + x * c;
            unsigned char* dp = outRow + x * c;
            const int c0 = center[0];
            const int c1 = color == 3 ? center[1] : c0;
            const int c2 = color == 3 ? center[2] : c0;

            float acc0 = 0.0f, acc1 = 0.0f, acc2 = 0.0f, weightSum = 0.0f;
            for (int dx = -r; dx <= r; ++dx) {
                const int sx = checkBounds ? std::clamp(x + dx, 0, w - 1) : (x + dx);
                const unsigned char* nb = inRow + sx * c;
                const int n0 = nb[0];
                const int n1 = color == 3 ? nb[1] : n0;
                const int n2 = color == 3 ? nb[2] : n0;
                const int l1 = std::abs(n0 - c0) + std::abs(n1 - c1) + std::abs(n2 - c2);
                const float wgt = spW[dx + r] * rLut[l1];
                weightSum += wgt;
                acc0 += n0 * wgt;
                acc1 += n1 * wgt;
                acc2 += n2 * wgt;
            }
            const float invW = 1.0f / weightSum;
            dp[0] = ip::clampToByte(static_cast<int>(std::lround(acc0 * invW)));
            if (color == 3) {
                dp[1] = ip::clampToByte(static_cast<int>(std::lround(acc1 * invW)));
                dp[2] = ip::clampToByte(static_cast<int>(std::lround(acc2 * invW)));
            }
            for (int ch = color; ch < c; ++ch) dp[ch] = center[ch];
        };

        for (int x = 0; x < leftEnd; ++x) horizPixel(x, true);
        for (int x = leftEnd; x < rightStart; ++x) horizPixel(x, false); // interior: no std::clamp
        for (int x = rightStart; x < w; ++x) horizPixel(x, true);
    }

    // 2. Vertical 1D bilateral pass (tmp -> dst)
    const int rowStride = w * c;
    const int topEnd = std::min(r, h);
    const int bottomStart = std::max(topEnd, h - r);

    auto vertRow = [&](int y, bool checkBounds) {
        const unsigned char* inCenterRow = tmp.data() + static_cast<size_t>(y) * rowStride;
        unsigned char* outRow = dst->data + static_cast<size_t>(y) * rowStride;

        for (int x = 0; x < w; ++x) {
            const unsigned char* center = inCenterRow + x * c;
            unsigned char* dp = outRow + x * c;
            const int c0 = center[0];
            const int c1 = color == 3 ? center[1] : c0;
            const int c2 = color == 3 ? center[2] : c0;

            float acc0 = 0.0f, acc1 = 0.0f, acc2 = 0.0f, weightSum = 0.0f;
            for (int dy = -r; dy <= r; ++dy) {
                const int sy = checkBounds ? std::clamp(y + dy, 0, h - 1) : (y + dy);
                const unsigned char* nb = tmp.data() + static_cast<size_t>(sy) * rowStride + x * c;
                const int n0 = nb[0];
                const int n1 = color == 3 ? nb[1] : n0;
                const int n2 = color == 3 ? nb[2] : n0;
                const int l1 = std::abs(n0 - c0) + std::abs(n1 - c1) + std::abs(n2 - c2);
                const float wgt = spW[dy + r] * rLut[l1];
                weightSum += wgt;
                acc0 += n0 * wgt;
                acc1 += n1 * wgt;
                acc2 += n2 * wgt;
            }
            const float invW = 1.0f / weightSum;
            dp[0] = ip::clampToByte(static_cast<int>(std::lround(acc0 * invW)));
            if (color == 3) {
                dp[1] = ip::clampToByte(static_cast<int>(std::lround(acc1 * invW)));
                dp[2] = ip::clampToByte(static_cast<int>(std::lround(acc2 * invW)));
            }
            for (int ch = color; ch < c; ++ch) dp[ch] = center[ch];
        }
    };

    for (int y = 0; y < topEnd; ++y) vertRow(y, true);
    for (int y = topEnd; y < bottomStart; ++y) vertRow(y, false); // interior: no std::clamp
    for (int y = bottomStart; y < h; ++y) vertRow(y, true);
}

// --- LevelsGammaOperation ---

LevelsGammaOperation::LevelsGammaOperation(int blackPoint, int whitePoint, double gamma) {
    const int bp = std::clamp(blackPoint, 0, 254);
    const int wp = std::clamp(whitePoint, bp + 1, 255);
    const double g = std::clamp(gamma, 0.1, 5.0);
    const double invGamma = 1.0 / g;
    const double span = static_cast<double>(wp - bp);

    for (int i = 0; i < 256; ++i) {
        const double t = std::clamp((i - bp) / span, 0.0, 1.0);
        const double corrected = std::pow(t, invGamma) * 255.0;
        lut[i] = ip::clampToByte(static_cast<int>(std::lround(corrected)));
    }
}

void LevelsGammaOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
    if (!src || !src->data || src->width <= 0 || src->height <= 0 || !dst) return;
    const int w = src->width;
    const int h = src->height;
    const int c = src->channels;
    if (!ip::allocateOutput(dst, w, h, c)) return;

    const int color = ip::colorChannels(c);
    const size_t pixels = static_cast<size_t>(w) * h;
    for (size_t i = 0; i < pixels; ++i) {
        const unsigned char* sp = src->data + i * c;
        unsigned char* dp = dst->data + i * c;
        for (int ch = 0; ch < color; ++ch) dp[ch] = lut[sp[ch]];
        for (int ch = color; ch < c; ++ch) dp[ch] = sp[ch];
    }
}

// --- VignetteOperation ---

VignetteOperation::VignetteOperation(double strength_, double radius_, int offsetX_, int offsetY_, int fullW_, int fullH_)
    : strength(std::clamp(strength_, 0.0, 1.0))
    , radius(std::clamp(radius_, 0.1, 1.5))
    , offsetX(offsetX_)
    , offsetY(offsetY_)
    , fullW(std::max(1, fullW_))
    , fullH(std::max(1, fullH_)) {}

void VignetteOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
    if (!src || !src->data || src->width <= 0 || src->height <= 0 || !dst) return;
    const int w = src->width;
    const int h = src->height;
    const int c = src->channels;
    if (!ip::allocateOutput(dst, w, h, c)) return;

    const int color = ip::colorChannels(c);
    const double cx = fullW * 0.5;
    const double cy = fullH * 0.5;
    const double invHalfDiag = 1.0 / std::max(1.0, std::hypot(cx, cy));

    for (int y = 0; y < h; ++y) {
        const double dy = (offsetY + y) - cy;
        for (int x = 0; x < w; ++x) {
            const double dx = (offsetX + x) - cx;
            const double dist = std::hypot(dx, dy) * invHalfDiag;
            const double t = std::clamp((dist - radius * 0.5) / std::max(0.15, 1.0 - radius * 0.5), 0.0, 1.0);
            const double smooth = t * t * (3.0 - 2.0 * t);
            const double factor = 1.0 - strength * smooth;

            const unsigned char* sp = src->data + (static_cast<size_t>(y) * w + x) * c;
            unsigned char* dp = dst->data + (static_cast<size_t>(y) * w + x) * c;
            for (int ch = 0; ch < color; ++ch) {
                dp[ch] = ip::clampToByte(static_cast<int>(std::lround(sp[ch] * factor)));
            }
            for (int ch = color; ch < c; ++ch) dp[ch] = sp[ch];
        }
    }
}

// --- FilmGrainOperation ---

namespace {
inline uint32_t hash2d(uint32_t x, uint32_t y, uint32_t seed) {
    uint32_t h = x * 374761393u + y * 668265263u + seed * 1442695041u;
    h = (h ^ (h >> 13)) * 1274126177u;
    return h ^ (h >> 16);
}
}

FilmGrainOperation::FilmGrainOperation(double amount_, uint32_t seed_, int offsetX_, int offsetY_)
    : amount(std::clamp(amount_, 0.0, 1.0))
    , seed(seed_)
    , offsetX(offsetX_)
    , offsetY(offsetY_) {}

void FilmGrainOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
    if (!src || !src->data || src->width <= 0 || src->height <= 0 || !dst) return;
    const int w = src->width;
    const int h = src->height;
    const int c = src->channels;
    if (!ip::allocateOutput(dst, w, h, c)) return;

    const int color = ip::colorChannels(c);
    const double scale = amount * 64.0;

    for (int y = 0; y < h; ++y) {
        const uint32_t gy = static_cast<uint32_t>(offsetY + y);
        for (int x = 0; x < w; ++x) {
            const uint32_t gx = static_cast<uint32_t>(offsetX + x);
            const uint32_t hval = hash2d(gx, gy, seed);
            // Convert top 16 bits to [-1.0, 1.0]
            const double norm = (static_cast<double>(hval >> 16) / 32767.5) - 1.0;
            const int delta = static_cast<int>(std::lround(norm * scale));

            const unsigned char* sp = src->data + (static_cast<size_t>(y) * w + x) * c;
            unsigned char* dp = dst->data + (static_cast<size_t>(y) * w + x) * c;
            for (int ch = 0; ch < color; ++ch) {
                dp[ch] = ip::clampToByte(static_cast<int>(sp[ch]) + delta);
            }
            for (int ch = color; ch < c; ++ch) dp[ch] = sp[ch];
        }
    }
}

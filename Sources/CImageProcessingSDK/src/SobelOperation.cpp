#include "SobelOperation.h"
#include "PixelHelpers.h"
#include <algorithm>
#include <cmath>
#include <vector>

void SobelOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
    if (!src || !src->data || src->width <= 0 || src->height <= 0 || !dst) return;

    const int w = src->width;
    const int h = src->height;
    const int c = src->channels;
    if (!ip::allocateOutput(dst, w, h, c)) return;

    std::vector<int> luma(static_cast<size_t>(w) * h);
    for (int i = 0; i < w * h; ++i) {
        const unsigned char* sp = src->data + i * c;
        luma[i] = c >= 3 ? (77 * sp[0] + 150 * sp[1] + 29 * sp[2]) >> 8 : sp[0];
    }

    const int color = ip::colorChannels(c);
    for (int y = 0; y < h; ++y) {
        const int* above = luma.data() + std::max(y - 1, 0) * w;
        const int* row = luma.data() + y * w;
        const int* below = luma.data() + std::min(y + 1, h - 1) * w;

        for (int x = 0; x < w; ++x) {
            const int l = std::max(x - 1, 0);
            const int r = std::min(x + 1, w - 1);

            const int gx = (above[r] + 2 * row[r] + below[r]) - (above[l] + 2 * row[l] + below[l]);
            const int gy = (below[l] + 2 * below[x] + below[r]) - (above[l] + 2 * above[x] + above[r]);
            const unsigned char edge = ip::clampToByte(
                static_cast<int>(std::lround(std::sqrt(static_cast<double>(gx * gx + gy * gy)))));

            const unsigned char* sp = src->data + (y * w + x) * c;
            unsigned char* dp = dst->data + (y * w + x) * c;
            for (int ch = 0; ch < color; ++ch) dp[ch] = edge;
            for (int ch = color; ch < c; ++ch) dp[ch] = sp[ch];
        }
    }
}

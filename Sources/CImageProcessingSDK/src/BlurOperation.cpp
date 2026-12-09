#include "BlurOperation.h"
#include "ImageProcessor.h"
#include <cstdlib>
#include <cstring>
#include <vector>
#include <algorithm>


BlurOperation::BlurOperation(int r) : radius(r) {}


void BlurOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
    applyCancelable(src, dst, nullptr);
}

bool BlurOperation::applyCancelable(const SDK_Image_t* src, SDK_Image_t* dst, const ipsdk_cancel* cancel) const {
    if (!src || !src->data || src->width <= 0 || src->height <= 0 || !dst) return false;

    const auto is_cancelled = [cancel] {
        return cancel && cancel->requested.load(std::memory_order_acquire);
    };
    if (is_cancelled()) return false;

    const int w = src->width;
    const int h = src->height;
    const int c = src->channels;
    const int r = radius;
    const int size = w * h * c;

    // Temporary buffer
    std::vector<unsigned char> tmp(size);

    auto blur = [&](const unsigned char* in, unsigned char* out,
                    int len, int lines, int stride, int line_stride) -> bool {
        for (int line = 0; line < lines; ++line) {
            if ((line & 15) == 0 && is_cancelled()) return false;

            int sums[4] = {0};
            int count = 0;

            const unsigned char* in_line = in + line * line_stride;
            unsigned char* out_line = out + line * line_stride;

            // Initialize window
            int initial_r = std::min(r, len - 1);
            for (int i = 0; i <= initial_r; ++i) {
                for (int ch = 0; ch < c; ++ch) sums[ch] += in_line[i * stride + ch];
                count++;
            }

            // Slide window across the line
            for (int i = 0; i < len; ++i) {
                for (int ch = 0; ch < c; ++ch) out_line[i * stride + ch] = sums[ch] / count;

                int edge_next = i + r + 1;
                int edge_prev = i - r;

                if (edge_next < len) {
                    for (int ch = 0; ch < c; ++ch) sums[ch] += in_line[edge_next * stride + ch];
                    count++;
                }
                if (edge_prev >= 0) {
                    for (int ch = 0; ch < c; ++ch) sums[ch] -= in_line[edge_prev * stride + ch];
                    count--;
                }
            }
        }
        return true;
    };

    // horizontal blur
    if (!blur(src->data, tmp.data(), w, h, c, w * c)) return false;

    unsigned char* out_buf = static_cast<unsigned char*>(std::malloc(size));
    if (!out_buf) return false;

    // vertical blur
    if (!blur(tmp.data(), out_buf, h, w, w * c, c)) {
        std::free(out_buf);
        return false;
    }

    dst->width = w;
    dst->height = h;
    dst->channels = c;
    if (dst->data) std::free(dst->data);
    dst->data = out_buf;
    return true;
}


#include "CropOperation.h"
#include "PixelHelpers.h"
#include <cstring>

CropOperation::CropOperation(int x_, int y_, int width_, int height_)
    : x(x_), y(y_), width(width_), height(height_) {}

void CropOperation::apply(const SDK_Image_t* src, SDK_Image_t* dst) const {
    if (!src || !src->data || src->width <= 0 || src->height <= 0 || !dst) return;
    if (x < 0 || y < 0 || width <= 0 || height <= 0) return;
    if (x > src->width - width || y > src->height - height) return;

    const int c = src->channels;
    if (!ip::allocateOutput(dst, width, height, c)) return;

    const size_t rowBytes = static_cast<size_t>(width) * c;
    for (int row = 0; row < height; ++row) {
        const unsigned char* from = src->data + (static_cast<size_t>(y + row) * src->width + x) * c;
        std::memcpy(dst->data + row * rowBytes, from, rowBytes);
    }
}

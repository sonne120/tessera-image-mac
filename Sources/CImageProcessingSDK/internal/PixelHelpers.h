#pragma once
#include <cstdlib>
#include "ImageProcessingSDK.h"

namespace ip {

inline bool allocateOutput(SDK_Image_t* dst, int width, int height, int channels) {
    if (dst->data) std::free(dst->data);
    dst->width = width;
    dst->height = height;
    dst->channels = channels;
    dst->data = static_cast<unsigned char*>(
        std::malloc(static_cast<size_t>(width) * height * channels));
    return dst->data != nullptr;
}

inline int colorChannels(int channels) {
    return channels >= 3 ? 3 : 1;
}

inline unsigned char clampToByte(int value) {
    return static_cast<unsigned char>(value < 0 ? 0 : (value > 255 ? 255 : value));
}

}

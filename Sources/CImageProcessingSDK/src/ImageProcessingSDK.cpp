#include "ImageProcessingSDK.h"
#include "ImageProcessor.h"
#include "BlurOperation.h"
#include "ResizeOperation.h"
#include "TransformOperation.h"
#include "CropOperation.h"
#include <cstdlib>
#include <memory>
#include <algorithm>
#include <exception>
#include <new>

namespace {
    std::unique_ptr<ip::ImageProcessor>& get_processor() {
        static std::unique_ptr<ip::ImageProcessor> processor = std::make_unique<ip::ImageProcessor>();
        return processor;
    }
}

extern "C" {
void ipsdk_init_image(SDK_Image_t* img) {
    if (!img) return;
    img->width = 0;
    img->height = 0;
    img->channels = 0;
    img->data = nullptr;
}

void ipsdk_free_image(SDK_Image_t* img) {
    if (img) {
        std::free(img->data);

        img->data = nullptr;
        img->width = 0;
        img->height = 0;
        img->channels = 0;
    }
}

int ipsdk_blur_direct(const SDK_Image_t* src, SDK_Image_t* dst, int radius) {
    if (!src || !dst || !src->data) return -1;

    try {
        BlurOperation op(radius);
        op.apply(src, dst);
        return 0;
    } catch (...) {
        return -1;
    }
}

int ipsdk_resize_direct(const SDK_Image_t* src, SDK_Image_t* dst, int new_w, int new_h) {
    if (!src || !dst || !src->data) return -1;

    try {
        ResizeOperation op(new_w, new_h);
        op.apply(src, dst);
        return 0;
    } catch (...) {
        return -1;
    }
}

}

namespace {
    template <typename Call>
    int run_tiled(SDK_Image_t* image, Call call) {
        if (!image || !image->data) return -1;

        try {
            return call(*get_processor()) ? 0 : IPSDK_CANCELLED;
        } catch (...) {
            return -1;
        }
    }
}

extern "C" {
int ipsdk_process_blur_ex(SDK_Image_t* image, int radius, int rows, int cols,
                          const ipsdk_progress_t* progress) {
    return run_tiled(image, [&](ip::ImageProcessor& p) { return p.processBlur(image, radius, rows, cols, progress); });
}

int ipsdk_process_resize_ex(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress) {
    return run_tiled(image, [&](ip::ImageProcessor& p) { return p.processResize(image, rows, cols, progress); });
}

int ipsdk_process_resize_to_ex(SDK_Image_t* image, int width, int height, int rows, int cols,
                               const ipsdk_progress_t* progress) {
    if (width <= 0 || height <= 0 || rows <= 0 || cols <= 0) return -1;
    if (width < cols || height < rows) return -1;
    return run_tiled(image, [&](ip::ImageProcessor& p) {
        return p.processResizeTo(image, width, height, rows, cols, progress);
    });
}

int ipsdk_process_resize_to(SDK_Image_t* image, int width, int height, int rows, int cols) {
    return ipsdk_process_resize_to_ex(image, width, height, rows, cols, nullptr);
}

int ipsdk_process_grayscale_ex(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress) {
    return run_tiled(image, [&](ip::ImageProcessor& p) { return p.processGrayscale(image, rows, cols, progress); });
}

int ipsdk_process_sharpen_ex(SDK_Image_t* image, double amount, double sigma, int threshold,
                             int rows, int cols, const ipsdk_progress_t* progress) {
    return run_tiled(image, [&](ip::ImageProcessor& p) {
        return p.processSharpen(image, amount, sigma, threshold, rows, cols, progress);
    });
}

int ipsdk_process_composite_ex(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress) {
    return run_tiled(image, [&](ip::ImageProcessor& p) { return p.process(image, rows, cols, progress); });
}

int ipsdk_process_color_matrix_ex(SDK_Image_t* image, const double matrix[12], int rows, int cols,
                                  const ipsdk_progress_t* progress) {
    if (!matrix) return -1;
    ColorMatrix m;
    std::copy(matrix, matrix + 12, m.begin());
    return run_tiled(image, [&](ip::ImageProcessor& p) { return p.processColorMatrix(image, m, rows, cols, progress); });
}

int ipsdk_process_color_matrix(SDK_Image_t* image, const double matrix[12], int rows, int cols) {
    return ipsdk_process_color_matrix_ex(image, matrix, rows, cols, nullptr);
}

int ipsdk_process_brightness_contrast_ex(SDK_Image_t* image, int brightness, double contrast,
                                         int rows, int cols, const ipsdk_progress_t* progress) {
    const ColorMatrix m = ColorMatrixOperation::brightnessContrast(brightness, contrast);
    return ipsdk_process_color_matrix_ex(image, m.data(), rows, cols, progress);
}

int ipsdk_process_invert_ex(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress) {
    const ColorMatrix m = ColorMatrixOperation::invert();
    return ipsdk_process_color_matrix_ex(image, m.data(), rows, cols, progress);
}

int ipsdk_process_sepia_ex(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress) {
    const ColorMatrix m = ColorMatrixOperation::sepia();
    return ipsdk_process_color_matrix_ex(image, m.data(), rows, cols, progress);
}

int ipsdk_process_tint_ex(SDK_Image_t* image, int red, int green, int blue, double amount,
                          int rows, int cols, const ipsdk_progress_t* progress) {
    const ColorMatrix m = ColorMatrixOperation::tint(red, green, blue, amount);
    return ipsdk_process_color_matrix_ex(image, m.data(), rows, cols, progress);
}

void ipsdk_color_matrix_identity(double matrix[12]) {
    if (!matrix) return;
    const ColorMatrix m = ColorMatrixOperation::identity();
    std::copy(m.begin(), m.end(), matrix);
}

void ipsdk_color_matrix_grayscale(double matrix[12]) {
    if (!matrix) return;
    const ColorMatrix m = ColorMatrixOperation::grayscale();
    std::copy(m.begin(), m.end(), matrix);
}

void ipsdk_color_matrix_invert(double matrix[12]) {
    if (!matrix) return;
    const ColorMatrix m = ColorMatrixOperation::invert();
    std::copy(m.begin(), m.end(), matrix);
}

void ipsdk_color_matrix_sepia(double matrix[12]) {
    if (!matrix) return;
    const ColorMatrix m = ColorMatrixOperation::sepia();
    std::copy(m.begin(), m.end(), matrix);
}

void ipsdk_color_matrix_brightness_contrast(double matrix[12], int brightness, double contrast) {
    if (!matrix) return;
    const ColorMatrix m = ColorMatrixOperation::brightnessContrast(brightness, contrast);
    std::copy(m.begin(), m.end(), matrix);
}

void ipsdk_color_matrix_tint(double matrix[12], int red, int green, int blue, double amount) {
    if (!matrix) return;
    const ColorMatrix m = ColorMatrixOperation::tint(red, green, blue, amount);
    std::copy(m.begin(), m.end(), matrix);
}

void ipsdk_color_matrix_multiply(const double second[12], const double first[12], double result[12]) {
    if (!second || !first || !result) return;
    ColorMatrix a, b;
    std::copy(second, second + 12, a.begin());
    std::copy(first, first + 12, b.begin());
    const ColorMatrix m = ColorMatrixOperation::multiply(a, b);
    std::copy(m.begin(), m.end(), result);
}

int ipsdk_process_sobel_ex(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress) {
    return run_tiled(image, [&](ip::ImageProcessor& p) { return p.processSobel(image, rows, cols, progress); });
}

int ipsdk_process_brightness_contrast(SDK_Image_t* image, int brightness, double contrast, int rows, int cols) {
    return ipsdk_process_brightness_contrast_ex(image, brightness, contrast, rows, cols, nullptr);
}

int ipsdk_process_invert(SDK_Image_t* image, int rows, int cols) {
    return ipsdk_process_invert_ex(image, rows, cols, nullptr);
}

int ipsdk_process_sepia(SDK_Image_t* image, int rows, int cols) {
    return ipsdk_process_sepia_ex(image, rows, cols, nullptr);
}

int ipsdk_process_sobel(SDK_Image_t* image, int rows, int cols) {
    return ipsdk_process_sobel_ex(image, rows, cols, nullptr);
}

int ipsdk_process_tint(SDK_Image_t* image, int red, int green, int blue, double amount, int rows, int cols) {
    return ipsdk_process_tint_ex(image, red, green, blue, amount, rows, cols, nullptr);
}

int ipsdk_crop_direct(const SDK_Image_t* src, SDK_Image_t* dst, int x, int y, int width, int height) {
    if (!src || !dst || !src->data || src->width <= 0 || src->height <= 0) return -1;
    if (x < 0 || y < 0 || width <= 0 || height <= 0) return -1;
    if (x > src->width - width || y > src->height - height) return -1;

    try {
        CropOperation op(x, y, width, height);
        op.apply(src, dst);
        return dst->data ? 0 : -1;
    } catch (...) {
        return -1;
    }
}

int ipsdk_transform_direct(const SDK_Image_t* src, SDK_Image_t* dst, int transform) {
    if (!src || !dst || !src->data) return -1;
    if (transform < IPSDK_ROTATE_90 || transform > IPSDK_FLIP_VERTICAL) return -1;

    try {
        TransformOperation op(static_cast<TransformOperation::Kind>(transform));
        op.apply(src, dst);
        return dst->data ? 0 : -1;
    } catch (...) {
        return -1;
    }
}

int ipsdk_process_blur(SDK_Image_t* image, int radius, int rows, int cols) {
    return ipsdk_process_blur_ex(image, radius, rows, cols, nullptr);
}

int ipsdk_process_resize(SDK_Image_t* image, int rows, int cols) {
    return ipsdk_process_resize_ex(image, rows, cols, nullptr);
}

int ipsdk_process_grayscale(SDK_Image_t* image, int rows, int cols) {
    return ipsdk_process_grayscale_ex(image, rows, cols, nullptr);
}

int ipsdk_process_sharpen(SDK_Image_t* image, double amount, double sigma, int threshold, int rows, int cols) {
    return ipsdk_process_sharpen_ex(image, amount, sigma, threshold, rows, cols, nullptr);
}

int ipsdk_process_composite(SDK_Image_t* image, int rows, int cols) {
    return ipsdk_process_composite_ex(image, rows, cols, nullptr);
}

ipsdk_cancel_t* ipsdk_cancel_create(void) {
    return new (std::nothrow) ipsdk_cancel;
}

void ipsdk_cancel_request(ipsdk_cancel_t* cancel) {
    if (cancel) cancel->requested.store(true, std::memory_order_release);
}

int ipsdk_cancel_requested(const ipsdk_cancel_t* cancel) {
    return (cancel && cancel->requested.load(std::memory_order_acquire)) ? 1 : 0;
}

void ipsdk_cancel_destroy(ipsdk_cancel_t* cancel) {
    delete cancel;
}

int ipsdk_worker_count(void) {
    try {
        return get_processor()->workerCount();
    } catch (...) {
        return 0;
    }
}

}

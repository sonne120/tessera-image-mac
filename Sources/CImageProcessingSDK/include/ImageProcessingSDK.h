#pragma once
#include <stdint.h>
#ifdef __cplusplus

extern "C" {
#endif

typedef struct {
    int width;
    int height;
    int channels;
    unsigned char* data;
} SDK_Image_t;

void ipsdk_init_image(SDK_Image_t* img);
void ipsdk_free_image(SDK_Image_t* img);

int ipsdk_blur_direct(const SDK_Image_t* src, SDK_Image_t* dst, int radius);
int ipsdk_resize_direct(const SDK_Image_t* src, SDK_Image_t* dst, int new_w, int new_h);

int ipsdk_process_blur(SDK_Image_t* image, int radius, int rows, int cols);

int ipsdk_process_resize(SDK_Image_t* image, int rows, int cols);

int ipsdk_process_resize_to(SDK_Image_t* image, int width, int height, int rows, int cols);

int ipsdk_process_grayscale(SDK_Image_t* image, int rows, int cols);

int ipsdk_process_sharpen(SDK_Image_t* image, double amount, double sigma, int threshold, int rows, int cols);

int ipsdk_process_brightness_contrast(SDK_Image_t* image, int brightness, double contrast, int rows, int cols);

int ipsdk_process_invert(SDK_Image_t* image, int rows, int cols);

int ipsdk_process_sepia(SDK_Image_t* image, int rows, int cols);

int ipsdk_process_sobel(SDK_Image_t* image, int rows, int cols);

int ipsdk_process_tint(SDK_Image_t* image, int red, int green, int blue, double amount, int rows, int cols);

int ipsdk_process_color_matrix(SDK_Image_t* image, const double matrix[12], int rows, int cols);

void ipsdk_color_matrix_identity(double matrix[12]);
void ipsdk_color_matrix_grayscale(double matrix[12]);
void ipsdk_color_matrix_invert(double matrix[12]);
void ipsdk_color_matrix_sepia(double matrix[12]);
void ipsdk_color_matrix_brightness_contrast(double matrix[12], int brightness, double contrast);
void ipsdk_color_matrix_tint(double matrix[12], int red, int green, int blue, double amount);
void ipsdk_color_matrix_hue_saturation(double matrix[12], double hue_degrees, double saturation);
void ipsdk_color_matrix_levels(double matrix[12], int black_point, int white_point);
void ipsdk_color_matrix_multiply(const double second[12], const double first[12], double result[12]);

enum {
    IPSDK_ROTATE_90 = 0,
    IPSDK_ROTATE_180 = 1,
    IPSDK_ROTATE_270 = 2,
    IPSDK_FLIP_HORIZONTAL = 3,
    IPSDK_FLIP_VERTICAL = 4
};
int ipsdk_transform_direct(const SDK_Image_t* src, SDK_Image_t* dst, int transform);

int ipsdk_crop_direct(const SDK_Image_t* src, SDK_Image_t* dst, int x, int y, int width, int height);

enum {
    IPSDK_TILE_STARTED = 0,
    IPSDK_TILE_FINISHED = 1
};

enum { IPSDK_CANCELLED = 1 };

typedef struct {
    int tile;
    int phase;
    int worker;
    int x, y, width, height;
    int out_x, out_y;
    int out_width, out_height;
    int channels;
    const unsigned char* pixels;
} ipsdk_tile_event_t;

typedef void (*ipsdk_tile_callback_t)(const ipsdk_tile_event_t* event, void* context);

typedef struct ipsdk_cancel ipsdk_cancel_t;

ipsdk_cancel_t* ipsdk_cancel_create(void);
void ipsdk_cancel_request(ipsdk_cancel_t* cancel);
int ipsdk_cancel_requested(const ipsdk_cancel_t* cancel);
void ipsdk_cancel_destroy(ipsdk_cancel_t* cancel);

typedef struct {
    ipsdk_tile_callback_t on_tile;
    void* context;
    ipsdk_cancel_t* cancel;
} ipsdk_progress_t;

int ipsdk_blur_direct_ex(const SDK_Image_t* src, SDK_Image_t* dst, int radius,
                         const ipsdk_progress_t* progress);
int ipsdk_resize_direct_ex(const SDK_Image_t* src, SDK_Image_t* dst, int new_w, int new_h,
                           const ipsdk_progress_t* progress);
int ipsdk_transform_direct_ex(const SDK_Image_t* src, SDK_Image_t* dst, int transform,
                              const ipsdk_progress_t* progress);
int ipsdk_crop_direct_ex(const SDK_Image_t* src, SDK_Image_t* dst, int x, int y, int width, int height,
                         const ipsdk_progress_t* progress);

int ipsdk_process_blur_ex(SDK_Image_t* image, int radius, int rows, int cols,
                          const ipsdk_progress_t* progress);
int ipsdk_process_blur_seamless_ex(SDK_Image_t* image, int radius, int rows, int cols,
                                   const ipsdk_progress_t* progress);
int ipsdk_process_resize_ex(SDK_Image_t* image, int rows, int cols,
                            const ipsdk_progress_t* progress);
int ipsdk_process_resize_to_ex(SDK_Image_t* image, int width, int height, int rows, int cols,
                               const ipsdk_progress_t* progress);
int ipsdk_process_grayscale_ex(SDK_Image_t* image, int rows, int cols,
                               const ipsdk_progress_t* progress);
int ipsdk_process_sharpen_ex(SDK_Image_t* image, double amount, double sigma, int threshold,
                             int rows, int cols, const ipsdk_progress_t* progress);
int ipsdk_process_sharpen_seamless_ex(SDK_Image_t* image, double amount, double sigma, int threshold,
                                      int rows, int cols, const ipsdk_progress_t* progress);
int ipsdk_process_brightness_contrast_ex(SDK_Image_t* image, int brightness, double contrast,
                                         int rows, int cols, const ipsdk_progress_t* progress);
int ipsdk_process_invert_ex(SDK_Image_t* image, int rows, int cols,
                            const ipsdk_progress_t* progress);
int ipsdk_process_sepia_ex(SDK_Image_t* image, int rows, int cols,
                           const ipsdk_progress_t* progress);
int ipsdk_process_sobel_ex(SDK_Image_t* image, int rows, int cols,
                           const ipsdk_progress_t* progress);
int ipsdk_process_sobel_seamless_ex(SDK_Image_t* image, int rows, int cols,
                                    const ipsdk_progress_t* progress);
int ipsdk_process_tint_ex(SDK_Image_t* image, int red, int green, int blue, double amount,
                          int rows, int cols, const ipsdk_progress_t* progress);
int ipsdk_process_color_matrix_ex(SDK_Image_t* image, const double matrix[12], int rows, int cols,
                                  const ipsdk_progress_t* progress);
int ipsdk_process_color_matrix_blur_ex(SDK_Image_t* image, const double matrix[12], int radius,
                                       int rows, int cols, const ipsdk_progress_t* progress);
/* One tiled pass: colour matrix, then a gamma table, then an optional seamless box blur (blur_radius 0 = none). */
int ipsdk_process_color_matrix_gamma_ex(SDK_Image_t* image, const double matrix[12], double gamma, int blur_radius,
                                        int rows, int cols, const ipsdk_progress_t* progress);

int ipsdk_process_hue_saturation_ex(SDK_Image_t* image, double hue_degrees, double saturation,
                                    int rows, int cols, const ipsdk_progress_t* progress);
int ipsdk_process_gaussian_blur_ex(SDK_Image_t* image, double sigma, int rows, int cols,
                                   const ipsdk_progress_t* progress);
int ipsdk_process_bilateral_ex(SDK_Image_t* image, double spatial_sigma, double range_sigma,
                               int rows, int cols, const ipsdk_progress_t* progress);
int ipsdk_process_levels_gamma_ex(SDK_Image_t* image, int black_point, int white_point, double gamma,
                                  int rows, int cols, const ipsdk_progress_t* progress);
int ipsdk_process_vignette_ex(SDK_Image_t* image, double strength, double radius,
                              int rows, int cols, const ipsdk_progress_t* progress);
int ipsdk_process_film_grain_ex(SDK_Image_t* image, double amount, uint32_t seed,
                                int rows, int cols, const ipsdk_progress_t* progress);

typedef struct {
    uint32_t red[256];
    uint32_t green[256];
    uint32_t blue[256];
    uint32_t luma[256];
    uint64_t pixel_count;
} ipsdk_histogram_t;

int ipsdk_compute_histogram(const SDK_Image_t* image, int rows, int cols,
                            ipsdk_histogram_t* out, const ipsdk_progress_t* progress);

int ipsdk_worker_count(void);

void ipsdk_set_simd_enabled(int enabled);
int ipsdk_get_simd_enabled(void);

#ifdef __cplusplus
}
#endif
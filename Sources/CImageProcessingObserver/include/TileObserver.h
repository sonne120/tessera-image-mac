#pragma once

#include <stdint.h>
#include "ImageProcessingSDK.h"

#ifdef __cplusplus
extern "C" {
#endif

enum {
    IPOBS_TILE_STARTED = 0,
    IPOBS_TILE_FINISHED = 1
};

enum { IPOBS_CANCELLED = 1 };

typedef struct {
    int tile;
    int phase;
    int x, y;
    int width, height;
    int worker;
    uint64_t thread_id;
    uint64_t nanoseconds;

    int out_x, out_y;
    int out_width, out_height;
    int channels;
    const unsigned char* pixels;
} ipobs_event_t;

typedef int (*ipobs_callback_t)(const ipobs_event_t* event, void* context);

int ipobs_worker_count(void);

enum {
    IPOBS_STATE_PLANNED = 0,
    IPOBS_STATE_DONE = 1,
    IPOBS_STATE_SKIPPED = 2
};

typedef struct {
    int tile;
    int state;
    int x, y, width, height;
    int out_x, out_y;
    int out_width, out_height;
    int worker;
    uint64_t thread_id;
    uint64_t start_ns;
    uint64_t end_ns;
    uint64_t duration_ns;
} ipobs_tile_t;

typedef struct {
    int rows, cols;
    int tiles;
    int workers_total;
    int workers_used;
    int finished;
    uint64_t first_start_ns;
    uint64_t last_end_ns;
    uint64_t elapsed_ns;
    uint64_t work_ns;
    double workers_busy;
} ipobs_summary_t;

typedef struct {
    ipobs_tile_t* tiles;
    int capacity;
    int count;
    ipobs_summary_t summary;
} ipobs_report_t;

int ipobs_plan(int width, int height, int rows, int cols,
               int target_width, int target_height,
               ipobs_tile_t* tiles, int capacity, ipobs_summary_t* summary);

int ipobs_process_blur(SDK_Image_t* image, int radius, int rows, int cols,
                       ipobs_callback_t callback, void* context, ipobs_report_t* report);
int ipobs_process_blur_seamless(SDK_Image_t* image, int radius, int rows, int cols,
                                ipobs_callback_t callback, void* context, ipobs_report_t* report);
int ipobs_process_resize(SDK_Image_t* image, int rows, int cols,
                         ipobs_callback_t callback, void* context, ipobs_report_t* report);
int ipobs_process_resize_to(SDK_Image_t* image, int width, int height, int rows, int cols,
                            ipobs_callback_t callback, void* context, ipobs_report_t* report);
int ipobs_process_grayscale(SDK_Image_t* image, int rows, int cols,
                            ipobs_callback_t callback, void* context, ipobs_report_t* report);
int ipobs_process_sharpen(SDK_Image_t* image, double amount, double sigma, int threshold,
                          int rows, int cols, ipobs_callback_t callback, void* context,
                          ipobs_report_t* report);
int ipobs_process_sharpen_seamless(SDK_Image_t* image, double amount, double sigma, int threshold,
                                   int rows, int cols, ipobs_callback_t callback, void* context,
                                   ipobs_report_t* report);

int ipobs_process_brightness_contrast(SDK_Image_t* image, int brightness, double contrast,
                                      int rows, int cols, ipobs_callback_t callback, void* context,
                                      ipobs_report_t* report);
int ipobs_process_invert(SDK_Image_t* image, int rows, int cols,
                         ipobs_callback_t callback, void* context, ipobs_report_t* report);
int ipobs_process_sepia(SDK_Image_t* image, int rows, int cols,
                        ipobs_callback_t callback, void* context, ipobs_report_t* report);
int ipobs_process_sobel(SDK_Image_t* image, int rows, int cols,
                        ipobs_callback_t callback, void* context, ipobs_report_t* report);
int ipobs_process_sobel_seamless(SDK_Image_t* image, int rows, int cols,
                                 ipobs_callback_t callback, void* context, ipobs_report_t* report);
int ipobs_process_tint(SDK_Image_t* image, int red, int green, int blue, double amount,
                       int rows, int cols, ipobs_callback_t callback, void* context,
                       ipobs_report_t* report);
int ipobs_process_color_matrix(SDK_Image_t* image, const double matrix[12], int rows, int cols,
                               ipobs_callback_t callback, void* context, ipobs_report_t* report);
int ipobs_process_color_matrix_blur(SDK_Image_t* image, const double matrix[12], int radius, int rows, int cols,
                                    ipobs_callback_t callback, void* context, ipobs_report_t* report);
int ipobs_process_color_matrix_gamma(SDK_Image_t* image, const double matrix[12], double gamma, int blur_radius,
                                     int rows, int cols, ipobs_callback_t callback, void* context,
                                     ipobs_report_t* report);
int ipobs_process_hue_saturation(SDK_Image_t* image, double hue_degrees, double saturation,
                                 int rows, int cols, ipobs_callback_t callback, void* context,
                                 ipobs_report_t* report);
int ipobs_process_gaussian_blur(SDK_Image_t* image, double sigma, int rows, int cols,
                                ipobs_callback_t callback, void* context, ipobs_report_t* report);
int ipobs_process_bilateral(SDK_Image_t* image, double spatial_sigma, double range_sigma,
                            int rows, int cols, ipobs_callback_t callback, void* context,
                            ipobs_report_t* report);
int ipobs_process_levels_gamma(SDK_Image_t* image, int black_point, int white_point, double gamma,
                               int rows, int cols, ipobs_callback_t callback, void* context,
                               ipobs_report_t* report);
int ipobs_process_vignette(SDK_Image_t* image, double strength, double radius,
                           int rows, int cols, ipobs_callback_t callback, void* context,
                           ipobs_report_t* report);
int ipobs_process_film_grain(SDK_Image_t* image, double amount, uint32_t seed,
                             int rows, int cols, ipobs_callback_t callback, void* context,
                             ipobs_report_t* report);

int ipobs_blur_direct(const SDK_Image_t* src, SDK_Image_t* dst, int radius, ipobs_report_t* report);
int ipobs_resize_direct(const SDK_Image_t* src, SDK_Image_t* dst, int new_w, int new_h,
                        ipobs_report_t* report);
int ipobs_transform_direct(const SDK_Image_t* src, SDK_Image_t* dst, int transform,
                           ipobs_report_t* report);
int ipobs_crop_direct(const SDK_Image_t* src, SDK_Image_t* dst, int x, int y, int width, int height,
                      ipobs_report_t* report);

enum {
    IPOBS_OP_BLUR = 0,
    IPOBS_OP_RESIZE = 1,
    IPOBS_OP_GRAYSCALE = 2,
    IPOBS_OP_SHARPEN = 3,
    IPOBS_OP_BRIGHTNESS_CONTRAST = 5,
    IPOBS_OP_INVERT = 6,
    IPOBS_OP_SEPIA = 7,
    IPOBS_OP_SOBEL = 8,
    IPOBS_OP_TINT = 9
};

typedef struct {
    int operation;
    int radius;
    double amount, sigma;
    int threshold;
    int brightness;
    double contrast;
    int red, green, blue;
    double tint_amount;
} ipobs_bench_op_t;

enum {
    IPOBS_BENCH_WAITING = 0,
    IPOBS_BENCH_DONE = 1,
    IPOBS_BENCH_FAILED = -1
};

typedef struct {
    int rows, cols;

    int status;
    int runs;
    uint64_t best_ns;
    double workers_busy;
    double speedup;
    double relative;
    int is_fastest;
} ipobs_bench_row_t;

typedef int (*ipobs_bench_callback_t)(const ipobs_bench_row_t* rows, int count,
                                      int finished_row, void* context);

int ipobs_benchmark(const SDK_Image_t* image, const ipobs_bench_op_t* op,
                    ipobs_bench_row_t* rows, int count, int repeats,
                    ipobs_bench_callback_t callback, void* context);

#ifdef __cplusplus
}
#endif

#include "TileObserver.h"

#include "ImageProcessor.h"

#include <chrono>
#include <cstdlib>
#include <cstring>
#include <pthread.h>
#include <unordered_set>
#include <vector>

namespace {

template <typename Tag, typename Tag::type Member>
struct Expose {
    friend typename Tag::type get(Tag) { return Member; }
};

struct SplitRegions {
    using type = std::vector<ip::ImageRegion> (ip::ImageProcessor::*)(const SDK_Image_t*, int, int) const;
    friend type get(SplitRegions);
};

template struct Expose<SplitRegions, &ip::ImageProcessor::splitIntoRegions>;

std::vector<ip::Rect> split(int width, int height, int rows, int cols) {
    static const ip::ImageProcessor planner(1);
    static unsigned char nothing = 0;

    SDK_Image_t probe;
    probe.width = width;
    probe.height = height;
    probe.channels = 0;
    probe.data = &nothing;

    std::vector<ip::Rect> rects;
    for (const ip::ImageRegion& region : (planner.*get(SplitRegions{}))(&probe, rows, cols)) {
        rects.push_back(region.rect);
    }
    return rects;
}

uint64_t currentThreadID() {
    uint64_t id = 0;
    pthread_threadid_np(nullptr, &id);
    return id;
}

void summarize(const ipobs_tile_t* tiles, int count, int rows, int cols, int workersTotal,
               ipobs_summary_t* summary) {
    if (!summary) return;

    std::unordered_set<int> used;
    summary->rows = rows;
    summary->cols = cols;
    summary->tiles = rows * cols;
    summary->workers_total = workersTotal;
    summary->finished = 0;
    summary->first_start_ns = 0;
    summary->last_end_ns = 0;
    summary->elapsed_ns = 0;
    summary->work_ns = 0;
    summary->workers_busy = 0;

    for (int i = 0; i < count; ++i) {
        const ipobs_tile_t& tile = tiles[i];
        if (tile.worker >= 0) used.insert(tile.worker);
        if (tile.state != IPOBS_STATE_DONE) continue;

        if (summary->finished == 0 || tile.start_ns < summary->first_start_ns) summary->first_start_ns = tile.start_ns;
        if (tile.end_ns > summary->last_end_ns) summary->last_end_ns = tile.end_ns;
        summary->work_ns += tile.duration_ns;
        ++summary->finished;
    }

    summary->workers_used = static_cast<int>(used.size());
    if (summary->last_end_ns > summary->first_start_ns) {
        summary->workers_busy = static_cast<double>(summary->work_ns)
            / static_cast<double>(summary->last_end_ns - summary->first_start_ns);
    }
}

ipobs_tile_t plannedTile(int index, const ip::Rect& source, const ip::Rect& output, int workers) {
    ipobs_tile_t tile;
    tile.tile = index;
    tile.state = IPOBS_STATE_PLANNED;
    tile.x = source.x;
    tile.y = source.y;
    tile.width = source.width;
    tile.height = source.height;
    tile.out_x = output.x;
    tile.out_y = output.y;
    tile.out_width = output.width;
    tile.out_height = output.height;
    tile.worker = workers > 0 ? index % workers : 0;
    tile.thread_id = 0;
    tile.start_ns = 0;
    tile.end_ns = 0;
    tile.duration_ns = 0;
    return tile;
}

std::vector<ipobs_tile_t> planTiles(int width, int height, int rows, int cols,
                                    int targetW, int targetH, int workers) {
    const int outW = targetW > 0 ? targetW : width;
    const int outH = targetH > 0 ? targetH : height;
    const std::vector<ip::Rect> source = split(width, height, rows, cols);
    const std::vector<ip::Rect> output = (outW == width && outH == height)
        ? source : split(outW, outH, rows, cols);

    std::vector<ipobs_tile_t> records;
    if (source.size() != output.size()) return records;
    records.reserve(source.size());
    for (size_t i = 0; i < source.size(); ++i) {
        records.push_back(plannedTile(static_cast<int>(i), source[i], output[i], workers));
    }
    return records;
}

struct Session {
    ipobs_callback_t callback = nullptr;
    void* context = nullptr;
    ipsdk_cancel_t* cancel = nullptr;
    std::chrono::steady_clock::time_point start;
    std::vector<ipobs_tile_t> records;

    uint64_t now() const {
        return static_cast<uint64_t>(
            std::chrono::duration_cast<std::chrono::nanoseconds>(
                std::chrono::steady_clock::now() - start).count());
    }
};

void onTile(const ipsdk_tile_event_t* tile, void* context) {
    Session& session = *static_cast<Session*>(context);
    if (tile->tile < 0 || static_cast<size_t>(tile->tile) >= session.records.size()) return;
    ipobs_tile_t& record = session.records[static_cast<size_t>(tile->tile)];

    const uint64_t nanoseconds = session.now();
    if (tile->phase == IPSDK_TILE_STARTED) {
        record.worker = tile->worker;
        record.thread_id = currentThreadID();
        record.start_ns = nanoseconds;
    } else {
        record.end_ns = nanoseconds;
        record.duration_ns = record.end_ns - record.start_ns;
        record.out_width = tile->out_width;
        record.out_height = tile->out_height;
        record.state = IPOBS_STATE_DONE;
    }

    if (!session.callback) return;

    ipobs_event_t event;
    event.tile = tile->tile;
    event.phase = tile->phase == IPSDK_TILE_STARTED ? IPOBS_TILE_STARTED : IPOBS_TILE_FINISHED;
    event.x = tile->x;
    event.y = tile->y;
    event.width = tile->width;
    event.height = tile->height;
    event.worker = tile->worker;
    event.thread_id = record.thread_id;
    event.nanoseconds = nanoseconds;
    event.out_x = tile->out_x;
    event.out_y = tile->out_y;
    event.out_width = tile->out_width;
    event.out_height = tile->out_height;
    event.channels = tile->channels;
    event.pixels = tile->pixels;

    if (session.callback(&event, session.context) != 0 && tile->phase == IPSDK_TILE_STARTED) {
        ipsdk_cancel_request(session.cancel);
    }
}

template <typename Process>
int run(SDK_Image_t* image, int rows, int cols, int targetW, int targetH,
        ipobs_callback_t callback, void* context, ipobs_report_t* report, Process process) {
    if (report) report->count = 0;
    if (!image || !image->data || rows <= 0 || cols <= 0) return -1;

    try {
        const int workers = ipsdk_worker_count();

        Session session;
        session.callback = callback;
        session.context = context;
        session.records = planTiles(image->width, image->height, rows, cols, targetW, targetH, workers);

        struct Flag {
            ipsdk_cancel_t* value = ipsdk_cancel_create();
            ~Flag() { ipsdk_cancel_destroy(value); }
        } flag;
        if (!flag.value) return -1;
        session.cancel = flag.value;

        ipsdk_progress_t progress;
        progress.on_tile = onTile;
        progress.context = &session;
        progress.cancel = flag.value;

        session.start = std::chrono::steady_clock::now();
        const int status = process(&progress);
        const uint64_t elapsed = session.now();
        if (status < 0) return status;

        std::vector<ipobs_tile_t>& records = session.records;
        if (status == IPSDK_CANCELLED) {
            for (ipobs_tile_t& record : records) {
                if (record.state != IPOBS_STATE_DONE) record.state = IPOBS_STATE_SKIPPED;
            }
        }
        if (report) {
            for (size_t i = 0; i < records.size() && static_cast<int>(i) < report->capacity; ++i) {
                if (report->tiles) report->tiles[report->count++] = records[i];
            }
            summarize(records.data(), static_cast<int>(records.size()), rows, cols, workers, &report->summary);
            report->summary.elapsed_ns = elapsed;
        }
        return status == IPSDK_CANCELLED ? IPOBS_CANCELLED : 0;
    } catch (...) {
        return -1;
    }
}

template <typename Call>
int runDirect(const SDK_Image_t* src, SDK_Image_t* dst, ipobs_report_t* report, Call call) {
    if (report) report->count = 0;
    if (!src || !dst) return -1;

    const auto start = std::chrono::steady_clock::now();
    const int status = call();
    const uint64_t elapsed = static_cast<uint64_t>(
        std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - start).count());

    if (report) {
        ipobs_tile_t tile = plannedTile(0, ip::Rect(0, 0, src->width, src->height),
                                        ip::Rect(0, 0, dst->width, dst->height), 0);
        tile.worker = -1;
        tile.thread_id = currentThreadID();
        tile.end_ns = elapsed;
        tile.duration_ns = elapsed;
        tile.state = status == 0 ? IPOBS_STATE_DONE : IPOBS_STATE_PLANNED;
        if (report->tiles && report->capacity > 0) report->tiles[report->count++] = tile;
        summarize(&tile, 1, 1, 1, ipobs_worker_count(), &report->summary);
        report->summary.elapsed_ns = elapsed;
    }
    return status;
}

int benchmarkRun(const SDK_Image_t* image, const ipobs_bench_op_t& op, int rows, int cols,
                 ipobs_summary_t* summary) {
    ipobs_report_t report;
    report.tiles = nullptr;
    report.capacity = 0;
    report.count = 0;

    int status = -1;
    if (rows == 0 && cols == 0) {
        SDK_Image_t out;
        ipsdk_init_image(&out);
        if (op.operation == IPOBS_OP_BLUR) {
            status = ipobs_blur_direct(image, &out, op.radius, &report);
        } else if (op.operation == IPOBS_OP_RESIZE) {
            status = ipobs_resize_direct(image, &out, 300, 300, &report);
        }
        ipsdk_free_image(&out);
        if (status == 0) report.summary.workers_busy = 1;
    } else {
        const size_t bytes = static_cast<size_t>(image->width) * image->height * image->channels;
        SDK_Image_t copy = *image;
        copy.data = static_cast<unsigned char*>(std::malloc(bytes));
        if (!copy.data) return -1;
        std::memcpy(copy.data, image->data, bytes);

        switch (op.operation) {
        case IPOBS_OP_BLUR:
            status = ipobs_process_blur(&copy, op.radius, rows, cols, nullptr, nullptr, &report);
            break;
        case IPOBS_OP_RESIZE:
            status = ipobs_process_resize(&copy, rows, cols, nullptr, nullptr, &report);
            break;
        case IPOBS_OP_GRAYSCALE:
            status = ipobs_process_grayscale(&copy, rows, cols, nullptr, nullptr, &report);
            break;
        case IPOBS_OP_SHARPEN:
            status = ipobs_process_sharpen(&copy, op.amount, op.sigma, op.threshold, rows, cols,
                                           nullptr, nullptr, &report);
            break;
        case IPOBS_OP_BRIGHTNESS_CONTRAST:
            status = ipobs_process_brightness_contrast(&copy, op.brightness, op.contrast, rows, cols,
                                                       nullptr, nullptr, &report);
            break;
        case IPOBS_OP_INVERT:
            status = ipobs_process_invert(&copy, rows, cols, nullptr, nullptr, &report);
            break;
        case IPOBS_OP_SEPIA:
            status = ipobs_process_sepia(&copy, rows, cols, nullptr, nullptr, &report);
            break;
        case IPOBS_OP_SOBEL:
            status = ipobs_process_sobel(&copy, rows, cols, nullptr, nullptr, &report);
            break;
        case IPOBS_OP_TINT:
            status = ipobs_process_tint(&copy, op.red, op.green, op.blue, op.tint_amount,
                                        rows, cols, nullptr, nullptr, &report);
            break;
        default:
            break;
        }
        ipsdk_free_image(&copy);
    }

    if (status == 0) *summary = report.summary;
    return status;
}

bool benchmarkRowIsRunnable(const SDK_Image_t* image, const ipobs_bench_op_t& op, const ipobs_bench_row_t& row) {
    const bool resizes = op.operation == IPOBS_OP_RESIZE;
    if (row.rows == 0 && row.cols == 0) {
        return op.operation == IPOBS_OP_BLUR || op.operation == IPOBS_OP_RESIZE;
    }
    if (row.rows <= 0 || row.cols <= 0) return false;
    if (resizes && (image->width < row.cols || image->height < row.rows)) return false;
    return true;
}

void benchmarkCompare(ipobs_bench_row_t* rows, int count) {
    uint64_t baseline = 0;
    uint64_t slowest = 0;
    int fastest = -1;
    for (int i = 0; i < count; ++i) {
        const ipobs_bench_row_t& row = rows[i];
        if (row.runs == 0) continue;
        if (row.rows == 1 && row.cols == 1) baseline = row.best_ns;
        if (row.best_ns > slowest) slowest = row.best_ns;
        const bool tiled = row.rows > 0 && row.cols > 0;
        if (tiled && (fastest < 0 || row.best_ns < rows[fastest].best_ns)) fastest = i;
    }
    for (int i = 0; i < count; ++i) {
        ipobs_bench_row_t& row = rows[i];
        const bool timed = row.runs > 0 && row.best_ns > 0;
        row.speedup = (timed && baseline > 0) ? static_cast<double>(baseline) / row.best_ns : 0;
        row.relative = (timed && slowest > 0) ? static_cast<double>(row.best_ns) / slowest : 0;
        row.is_fastest = i == fastest ? 1 : 0;
    }
}

}

extern "C" {
int ipobs_worker_count(void) {
    return ipsdk_worker_count();
}

int ipobs_plan(int width, int height, int rows, int cols,
               int target_width, int target_height,
               ipobs_tile_t* tiles, int capacity, ipobs_summary_t* summary) {
    if (width <= 0 || height <= 0 || rows <= 0 || cols <= 0) return -1;

    try {
        const int workers = ipsdk_worker_count();
        const std::vector<ipobs_tile_t> records =
            planTiles(width, height, rows, cols, target_width, target_height, workers);
        if (records.empty()) return -1;

        if (tiles) {
            for (size_t i = 0; i < records.size() && static_cast<int>(i) < capacity; ++i) tiles[i] = records[i];
        }
        summarize(records.data(), static_cast<int>(records.size()), rows, cols, workers, summary);
        return static_cast<int>(records.size());
    } catch (...) {
        return -1;
    }
}

int ipobs_benchmark(const SDK_Image_t* image, const ipobs_bench_op_t* op,
                    ipobs_bench_row_t* rows, int count, int repeats,
                    ipobs_bench_callback_t callback, void* context) {
    if (!image || !image->data || image->width <= 0 || image->height <= 0 || image->channels <= 0
        || !op || !rows || count <= 0 || repeats <= 0) {
        return -1;
    }

    for (int i = 0; i < count; ++i) {
        rows[i].status = IPOBS_BENCH_WAITING;
        rows[i].runs = 0;
        rows[i].best_ns = 0;
        rows[i].workers_busy = 0;
        rows[i].speedup = 0;
        rows[i].relative = 0;
        rows[i].is_fastest = 0;
    }

    for (int i = 0; i < count; ++i) {
        ipobs_bench_row_t& row = rows[i];
        bool failed = !benchmarkRowIsRunnable(image, *op, row);

        for (int run = 0; run < repeats && !failed; ++run) {
            ipobs_summary_t summary;
            if (benchmarkRun(image, *op, row.rows, row.cols, &summary) != 0) {
                failed = true;
                break;
            }
            if (row.runs == 0 || summary.elapsed_ns < row.best_ns) {
                row.best_ns = summary.elapsed_ns;
                row.workers_busy = summary.workers_busy;
            }
            ++row.runs;

            const bool last = run + 1 == repeats;
            if (last) row.status = IPOBS_BENCH_DONE;
            benchmarkCompare(rows, count);
            if (callback && callback(rows, count, last ? i : -1, context) != 0) return IPOBS_CANCELLED;
        }

        if (failed) {
            row.status = IPOBS_BENCH_FAILED;
            row.runs = 0;
            row.best_ns = 0;
            benchmarkCompare(rows, count);
            if (callback && callback(rows, count, i, context) != 0) return IPOBS_CANCELLED;
        }
    }
    return 0;
}

int ipobs_blur_direct(const SDK_Image_t* src, SDK_Image_t* dst, int radius, ipobs_report_t* report) {
    return runDirect(src, dst, report, [&] { return ipsdk_blur_direct(src, dst, radius); });
}

int ipobs_resize_direct(const SDK_Image_t* src, SDK_Image_t* dst, int new_w, int new_h,
                        ipobs_report_t* report) {
    return runDirect(src, dst, report, [&] { return ipsdk_resize_direct(src, dst, new_w, new_h); });
}

int ipobs_crop_direct(const SDK_Image_t* src, SDK_Image_t* dst, int x, int y, int width, int height,
                      ipobs_report_t* report) {
    return runDirect(src, dst, report, [&] { return ipsdk_crop_direct(src, dst, x, y, width, height); });
}

int ipobs_transform_direct(const SDK_Image_t* src, SDK_Image_t* dst, int transform,
                           ipobs_report_t* report) {
    return runDirect(src, dst, report, [&] { return ipsdk_transform_direct(src, dst, transform); });
}

int ipobs_process_brightness_contrast(SDK_Image_t* image, int brightness, double contrast,
                                      int rows, int cols, ipobs_callback_t callback, void* context,
                                      ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_brightness_contrast_ex(image, brightness, contrast, rows, cols, progress);
    });
}

int ipobs_process_invert(SDK_Image_t* image, int rows, int cols,
                         ipobs_callback_t callback, void* context, ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_invert_ex(image, rows, cols, progress);
    });
}

int ipobs_process_sepia(SDK_Image_t* image, int rows, int cols,
                        ipobs_callback_t callback, void* context, ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_sepia_ex(image, rows, cols, progress);
    });
}

int ipobs_process_blur_seamless(SDK_Image_t* image, int radius, int rows, int cols,
                                ipobs_callback_t callback, void* context, ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_blur_seamless_ex(image, radius, rows, cols, progress);
    });
}

int ipobs_process_sharpen_seamless(SDK_Image_t* image, double amount, double sigma, int threshold,
                                   int rows, int cols, ipobs_callback_t callback, void* context,
                                   ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_sharpen_seamless_ex(image, amount, sigma, threshold, rows, cols, progress);
    });
}

int ipobs_process_sobel_seamless(SDK_Image_t* image, int rows, int cols,
                                 ipobs_callback_t callback, void* context, ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_sobel_seamless_ex(image, rows, cols, progress);
    });
}

int ipobs_process_color_matrix(SDK_Image_t* image, const double matrix[12], int rows, int cols,
                               ipobs_callback_t callback, void* context, ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_color_matrix_ex(image, matrix, rows, cols, progress);
    });
}

int ipobs_process_color_matrix_blur(SDK_Image_t* image, const double matrix[12], int radius, int rows, int cols,
                                    ipobs_callback_t callback, void* context, ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_color_matrix_blur_ex(image, matrix, radius, rows, cols, progress);
    });
}

int ipobs_process_color_matrix_gamma(SDK_Image_t* image, const double matrix[12], double gamma, int blur_radius,
                                     int rows, int cols, ipobs_callback_t callback, void* context,
                                     ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_color_matrix_gamma_ex(image, matrix, gamma, blur_radius, rows, cols, progress);
    });
}

int ipobs_process_hue_saturation(SDK_Image_t* image, double hue_degrees, double saturation,
                                 int rows, int cols, ipobs_callback_t callback, void* context,
                                 ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_hue_saturation_ex(image, hue_degrees, saturation, rows, cols, progress);
    });
}

int ipobs_process_gaussian_blur(SDK_Image_t* image, double sigma, int rows, int cols,
                                ipobs_callback_t callback, void* context, ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_gaussian_blur_ex(image, sigma, rows, cols, progress);
    });
}

int ipobs_process_bilateral(SDK_Image_t* image, double spatial_sigma, double range_sigma,
                            int rows, int cols, ipobs_callback_t callback, void* context,
                            ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_bilateral_ex(image, spatial_sigma, range_sigma, rows, cols, progress);
    });
}

int ipobs_process_levels_gamma(SDK_Image_t* image, int black_point, int white_point, double gamma,
                               int rows, int cols, ipobs_callback_t callback, void* context,
                               ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_levels_gamma_ex(image, black_point, white_point, gamma, rows, cols, progress);
    });
}

int ipobs_process_vignette(SDK_Image_t* image, double strength, double radius,
                           int rows, int cols, ipobs_callback_t callback, void* context,
                           ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_vignette_ex(image, strength, radius, rows, cols, progress);
    });
}

int ipobs_process_film_grain(SDK_Image_t* image, double amount, uint32_t seed,
                             int rows, int cols, ipobs_callback_t callback, void* context,
                             ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_film_grain_ex(image, amount, seed, rows, cols, progress);
    });
}

int ipobs_process_sobel(SDK_Image_t* image, int rows, int cols,
                        ipobs_callback_t callback, void* context, ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_sobel_ex(image, rows, cols, progress);
    });
}

int ipobs_process_tint(SDK_Image_t* image, int red, int green, int blue, double amount,
                       int rows, int cols, ipobs_callback_t callback, void* context,
                       ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_tint_ex(image, red, green, blue, amount, rows, cols, progress);
    });
}

int ipobs_process_blur(SDK_Image_t* image, int radius, int rows, int cols,
                       ipobs_callback_t callback, void* context, ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_blur_ex(image, radius, rows, cols, progress);
    });
}

int ipobs_process_resize(SDK_Image_t* image, int rows, int cols,
                         ipobs_callback_t callback, void* context, ipobs_report_t* report) {
    return run(image, rows, cols, 300, 300, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_resize_ex(image, rows, cols, progress);
    });
}

int ipobs_process_resize_to(SDK_Image_t* image, int width, int height, int rows, int cols,
                            ipobs_callback_t callback, void* context, ipobs_report_t* report) {
    if (width <= 0 || height <= 0) return -1;
    return run(image, rows, cols, width, height, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_resize_to_ex(image, width, height, rows, cols, progress);
    });
}

int ipobs_process_grayscale(SDK_Image_t* image, int rows, int cols,
                            ipobs_callback_t callback, void* context, ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_grayscale_ex(image, rows, cols, progress);
    });
}

int ipobs_process_sharpen(SDK_Image_t* image, double amount, double sigma, int threshold,
                          int rows, int cols, ipobs_callback_t callback, void* context,
                          ipobs_report_t* report) {
    return run(image, rows, cols, 0, 0, callback, context, report, [&](const ipsdk_progress_t* progress) {
        return ipsdk_process_sharpen_ex(image, amount, sigma, threshold, rows, cols, progress);
    });
}

}

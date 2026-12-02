#pragma once

#include <vector>
#include <thread>
#include <atomic>
#include <random>
#include <algorithm>
#include <memory>
#include <functional>
#include <cstdlib>
#include <cstring>
#include "ImageProcessingSDK.h"
#include "IOperation.h"
#include "ColorMatrixOperation.h"
#include "SpscRingBuffer.h"

struct ipsdk_cancel {
    std::atomic<bool> requested{false};
};

namespace ip {
// Qt-independent rectangle structure
struct Rect {
    int x;
    int y;
    int width;
    int height;

    Rect() : x(0), y(0), width(0), height(0) {}
    Rect(int x_, int y_, int w_, int h_) : x(x_), y(y_), width(w_), height(h_) {}
};

struct ImageRegion {
    int id;
    int parentImageId;
    Rect rect;
    std::vector<uint8_t> pixelData;
    int width;
    int height;
    int channels;
};

class CompositeTask {
public:
    ImageRegion region;
    std::vector<std::shared_ptr<IOperation>> pipeline;
    std::shared_ptr<std::atomic<size_t>> globalCounter;
    // Destination slot in the orchestrator's results[] vector. The task is
    // copied by value into the worker's ring buffer, so the processed pixels
    // must be written back here for reassembleImage() to find them.
    ImageRegion* output = nullptr;
    ipsdk_progress_t progress{nullptr, nullptr, nullptr};
    int worker = 0;

    bool cancelled() const {
        return progress.cancel && progress.cancel->requested.load(std::memory_order_acquire);
    }

    void notify(int phase, const SDK_Image_t* result) const {
        if (!progress.on_tile) return;

        ipsdk_tile_event_t event;
        event.tile = region.id;
        event.phase = phase;
        event.worker = worker;
        event.x = region.rect.x;
        event.y = region.rect.y;
        event.width = region.rect.width;
        event.height = region.rect.height;
        event.out_x = output ? output->rect.x : region.rect.x;
        event.out_y = output ? output->rect.y : region.rect.y;
        event.out_width = result ? result->width : 0;
        event.out_height = result ? result->height : 0;
        event.channels = result ? result->channels : 0;
        event.pixels = result ? result->data : nullptr;
        progress.on_tile(&event, progress.context);
    }

    void execute() {
        if (pipeline.empty() || cancelled()) {
            if (globalCounter) globalCounter->fetch_sub(1, std::memory_order_acq_rel);
            return;
        }

        notify(IPSDK_TILE_STARTED, nullptr);
        if (cancelled()) {
            if (globalCounter) globalCounter->fetch_sub(1, std::memory_order_acq_rel);
            return;
        }

        SDK_Image_t current_buffer;
        ipsdk_init_image(&current_buffer);
        current_buffer.width = region.width;
        current_buffer.height = region.height;
        current_buffer.channels = region.channels;
        int size = region.width * region.height * region.channels;
        current_buffer.data = (unsigned char*)std::malloc(size);
        std::memcpy(current_buffer.data, region.pixelData.data(), size);

        SDK_Image_t next_buffer;
        ipsdk_init_image(&next_buffer);

        bool stopped = false;
        for (auto& op : pipeline) {
            if (cancelled()) {
                stopped = true;
                break;
            }
            op->apply(&current_buffer, &next_buffer);

            SDK_Image_t temp = current_buffer;
            current_buffer = next_buffer;
            next_buffer = temp;
        }

        if (!stopped && current_buffer.data && current_buffer.width > 0 && current_buffer.height > 0) {
            int out_size = current_buffer.width * current_buffer.height * current_buffer.channels;

            ImageRegion* dst = output ? output : &region;
            dst->pixelData.assign(current_buffer.data, current_buffer.data + out_size);
            dst->width = current_buffer.width;
            dst->height = current_buffer.height;
            dst->channels = current_buffer.channels;
            notify(IPSDK_TILE_FINISHED, &current_buffer);
        }

        ipsdk_free_image(&current_buffer);
        ipsdk_free_image(&next_buffer);

        if (globalCounter) {
            globalCounter->fetch_sub(1, std::memory_order_acq_rel);
        }
    }
};

class ImageProcessor {
public:
    ImageProcessor(int numWorkers = 0);
    ~ImageProcessor();

    // Composite operation: Blur -> Resize
    bool process(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress = nullptr);

    // Single operations
    bool processBlur(SDK_Image_t* image, int radius, int rows, int cols,
                     const ipsdk_progress_t* progress = nullptr);
    bool processResize(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress = nullptr);
    bool processResizeTo(SDK_Image_t* image, int width, int height, int rows, int cols,
                         const ipsdk_progress_t* progress = nullptr);
    bool processGrayscale(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress = nullptr);
    bool processSharpen(SDK_Image_t* image, double amount, double sigma, int threshold, int rows, int cols,
                        const ipsdk_progress_t* progress = nullptr);

    bool processColorMatrix(SDK_Image_t* image, const ColorMatrix& matrix, int rows, int cols,
                            const ipsdk_progress_t* progress = nullptr);
    bool processSobel(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress = nullptr);

    int workerCount() const { return numWorkers; }

private:
    using PipelineBuilder = std::function<void(CompositeTask&, ImageRegion&, int, int)>;

    bool executeParallelPipeline(SDK_Image_t* image, int rows, int cols, const PipelineBuilder& buildPipeline,
                                 int targetW = 0, int targetH = 0, const ipsdk_progress_t* progress = nullptr);
    std::vector<ImageRegion> splitIntoRegions(const SDK_Image_t* source, int rows, int cols) const;
    void reassembleImage(SDK_Image_t* image, const std::vector<ImageRegion>& results, int targetWidth, int targetHeight) const;
    void workerLoop(int workerId);

    void wake(int workerId);

    std::unique_ptr<SpscRingBuffer<CompositeTask, 64>[]> buffers;
    std::vector<std::thread> workers;
    std::atomic<bool> isRunning;
    int numWorkers;
    struct Signal {
        std::atomic<uint32_t> pushed{0};
    };
    std::unique_ptr<Signal[]> signals;
};

}

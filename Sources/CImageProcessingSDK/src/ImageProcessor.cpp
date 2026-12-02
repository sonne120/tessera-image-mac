#include "ImageProcessor.h"
#include "BlurOperation.h"
#include "ResizeOperation.h"
#include "SharpenOperation.h"
#include "SobelOperation.h"
#include <iostream>
#include <cstring>

namespace ip {
ImageProcessor::ImageProcessor(int numWorkers_) : isRunning(true) {
    if (numWorkers_ <= 0) {
        numWorkers = std::thread::hardware_concurrency();
    } else {
        numWorkers = numWorkers_;
    }

    buffers = std::make_unique<SpscRingBuffer<CompositeTask, 64>[]>(numWorkers);
    signals = std::make_unique<Signal[]>(numWorkers);

    for (int i = 0; i < numWorkers; ++i) {
        workers.emplace_back(&ImageProcessor::workerLoop, this, i);
    }
}

ImageProcessor::~ImageProcessor() {
    isRunning.store(false, std::memory_order_relaxed);
    for (int i = 0; i < numWorkers; ++i) wake(i);
    for (auto& w : workers) {
        if (w.joinable()) {
            w.join();
        }
    }
}

std::vector<ImageRegion>
ImageProcessor::splitIntoRegions(const SDK_Image_t* source, int rows, int cols) const
{
    std::vector<ImageRegion> regions;
    if (!source || !source->data || source->width <= 0 || source->height <= 0 || rows <= 0 || cols <= 0)
        return regions;

    const int w = source->width;
    const int h = source->height;
    const int channels = source->channels;
    const int baseW = w / cols;
    const int baseH = h / rows;

    int currentId = 0;
    regions.reserve(rows * cols);

    for (int r = 0; r < rows; ++r) {
        for (int c = 0; c < cols; ++c) {
            const int x = c * baseW;
            const int y = r * baseH;
            const int regionW = (c == cols - 1) ? (w - x) : baseW;
            const int regionH = (r == rows - 1) ? (h - y) : baseH;

            ImageRegion reg;
            reg.id = currentId++;
            reg.parentImageId = 1;
            reg.rect = Rect(x, y, regionW, regionH);
            reg.width = regionW;
            reg.height = regionH;
            reg.channels = channels;

            size_t regionBytes = regionW * regionH * channels;
            reg.pixelData.resize(regionBytes);

            for (int row = 0; row < regionH; ++row) {
                const unsigned char* srcRow = source->data + ((y + row) * w + x) * channels;
                unsigned char* dstRow = reg.pixelData.data() + row * regionW * channels;
                std::memcpy(dstRow, srcRow, regionW * channels);
            }

            regions.push_back(std::move(reg));
        }
    }

    return regions;
}

// void ImageProcessor::workerLoop(int workerId) {
//     CompositeTask task;
//     while (isRunning.load(std::memory_order_relaxed)) {
//         if (buffers[workerId].pop(task)) {
//             task.execute();
//         } else {
//             std::this_thread::yield();
//         }
//     }
// }
void ImageProcessor::wake(int workerId) {
    std::atomic<uint32_t>& pushed = signals[workerId].pushed;
    pushed.fetch_add(1, std::memory_order_release);
    pushed.notify_one();
}

void ImageProcessor::workerLoop(int workerId) {
    std::atomic<uint32_t>& pushed = signals[workerId].pushed;
    CompositeTask task;
    int idle = 0;
    for (;;) {
        const uint32_t seen = pushed.load(std::memory_order_acquire);   // 1: Remember the current push count
        if (!isRunning.load(std::memory_order_relaxed)) break;          // 2: Exit if the processor is no longer running

        if (buffers[workerId].pop(task)) {                              // 3: Execute a task if available
            task.execute();
            idle = 0;
            continue;
        }
        if (++idle < 2000) {
            std::this_thread::yield();
            continue;
        }
        pushed.wait(seen);                                              // 4: Wait for a new task to be pushed if idle
        idle = 0;
    }
}

bool ImageProcessor::executeParallelPipeline(SDK_Image_t* image, int rows, int cols, const PipelineBuilder& buildPipeline,
                                             int targetW, int targetH, const ipsdk_progress_t* progress) {
    if (!image || !image->data || image->width <= 0 || image->height <= 0) return true;

    const ipsdk_cancel_t* cancel = progress ? progress->cancel : nullptr;
    const auto cancelled = [cancel] {
        return cancel && cancel->requested.load(std::memory_order_acquire);
    };

    const int outW = (targetW > 0) ? targetW : image->width;
    const int outH = (targetH > 0) ? targetH : image->height;

    auto regions = splitIntoRegions(image, rows, cols);
    auto counter = std::make_shared<std::atomic<size_t>>(regions.size());
    std::vector<ImageRegion> results(regions.size());

    const int baseW = outW / cols;
    const int baseH = outH / rows;

    for (size_t i = 0; i < regions.size(); ++i) {
        if (cancelled()) {
            counter->fetch_sub(regions.size() - i, std::memory_order_acq_rel);
            break;
        }

        const int r = static_cast<int>(i) / cols;
        const int c = static_cast<int>(i) % cols;

        const int x = c * baseW;
        const int y = r * baseH;
        const int cellW = (c == cols - 1) ? (outW - x) : baseW;
        const int cellH = (r == rows - 1) ? (outH - y) : baseH;

        results[i].id = regions[i].id;
        results[i].parentImageId = regions[i].parentImageId;
        results[i].rect = Rect(x, y, cellW, cellH);

        CompositeTask task;
        task.region = std::move(regions[i]);

        buildPipeline(task, results[i], cellW, cellH);

        task.globalCounter = counter;
        task.output = &results[i];

        size_t targetWorker = i % numWorkers;
        task.worker = static_cast<int>(targetWorker);
        if (progress) task.progress = *progress;

        while (!buffers[targetWorker].push(task)) {
            std::this_thread::yield();
        }
        wake(static_cast<int>(targetWorker));
    }

    while (counter->load(std::memory_order_acquire) > 0) {
        std::this_thread::yield();
    }

    if (cancelled()) return false;

    reassembleImage(image, results, outW, outH);
    return true;
}

bool ImageProcessor::process(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress) {
    // 300x300 target with Blur(20) and Resize
    return executeParallelPipeline(image, rows, cols,
        [](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(std::make_shared<BlurOperation>(20));
            task.pipeline.push_back(std::make_shared<ResizeOperation>(w, h));
        }, 300, 300, progress);
}

bool ImageProcessor::processBlur(SDK_Image_t* image, int radius, int rows, int cols, const ipsdk_progress_t* progress) {
    if (!image) return true;
    return executeParallelPipeline(image, rows, cols,
        [radius](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(std::make_shared<BlurOperation>(radius));
        }, 0, 0, progress);
}

bool ImageProcessor::processResize(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress) {
    return executeParallelPipeline(image, rows, cols,
        [](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(std::make_shared<ResizeOperation>(w, h));
        }, 300, 300, progress);
}

bool ImageProcessor::processResizeTo(SDK_Image_t* image, int width, int height, int rows, int cols,
                                     const ipsdk_progress_t* progress) {
    return executeParallelPipeline(image, rows, cols,
        [](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(std::make_shared<ResizeOperation>(w, h));
        }, width, height, progress);
}

bool ImageProcessor::processGrayscale(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress) {
    return processColorMatrix(image, ColorMatrixOperation::grayscale(), rows, cols, progress);
}

bool ImageProcessor::processSharpen(SDK_Image_t* image, double amount, double sigma, int threshold,
                                    int rows, int cols, const ipsdk_progress_t* progress) {
    return executeParallelPipeline(image, rows, cols,
        [amount, sigma, threshold](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(std::make_shared<SharpenOperation>(amount, sigma, threshold));
        }, 0, 0, progress);
}

bool ImageProcessor::processColorMatrix(SDK_Image_t* image, const ColorMatrix& matrix, int rows, int cols,
                                        const ipsdk_progress_t* progress) {
    auto operation = std::make_shared<ColorMatrixOperation>(matrix);
    return executeParallelPipeline(image, rows, cols,
        [operation](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(operation);
        }, 0, 0, progress);
}

bool ImageProcessor::processSobel(SDK_Image_t* image, int rows, int cols, const ipsdk_progress_t* progress) {
    return executeParallelPipeline(image, rows, cols,
        [](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(std::make_shared<SobelOperation>());
        }, 0, 0, progress);
}

void ImageProcessor::reassembleImage(SDK_Image_t* image, const std::vector<ImageRegion>& results, int targetWidth, int targetHeight) const {
    if (!image || results.empty()) return;

    const int channels = image->channels;
    std::vector<unsigned char> finalBuffer(targetWidth * targetHeight * channels, 0);

    for (const auto& reg : results) {
        if (!reg.pixelData.empty() && reg.width > 0 && reg.height > 0) {
            for (int row = 0; row < reg.height; ++row) {
                int dstY = reg.rect.y + row;
                if (dstY >= targetHeight) continue;

                const unsigned char* srcRow = reg.pixelData.data() + row * reg.width * channels;
                unsigned char* dstRow = finalBuffer.data() + (dstY * targetWidth + reg.rect.x) * channels;

                int copyWidth = std::min(reg.width, targetWidth - reg.rect.x);

                if (copyWidth > 0) {
                    std::memcpy(dstRow, srcRow, copyWidth * channels);
                }
            }
        }
    }

    // Replace original image data with final result
    std::free(image->data);
    image->width = targetWidth;
    image->height = targetHeight;
    image->channels = channels;

    int sz = targetWidth * targetHeight * channels;
    image->data = static_cast<unsigned char*>(std::malloc(sz));
    std::memcpy(image->data, finalBuffer.data(), sz);
}

}

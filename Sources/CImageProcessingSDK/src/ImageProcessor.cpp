#include "ImageProcessor.h"
#include "BlurOperation.h"
#include "NewOperations.h"
#include "ResizeOperation.h"
#include "SharpenOperation.h"
#include "SobelOperation.h"
#include <iostream>
#include <cstring>
#include <cmath>

namespace ip {
ImageProcessor::ImageProcessor(int numWorkers_) : isRunning(true) {
    if (numWorkers_ <= 0) {
        numWorkers = std::thread::hardware_concurrency();
    } else {
        numWorkers = numWorkers_;
    }

    buffers = std::make_unique<SpscRingBuffer<CompositeTask, 1024>[]>(numWorkers);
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
    std::vector<Rect> unused;
    return splitIntoRegionsWithHalo(source, rows, cols, 0, unused);
}

std::vector<ImageRegion>
ImageProcessor::splitIntoRegionsWithHalo(const SDK_Image_t* source, int rows, int cols, int halo,
                                         std::vector<Rect>& cropRects) const
{
    std::vector<ImageRegion> regions;
    cropRects.clear();
    if (!source || !source->data || source->width <= 0 || source->height <= 0 || rows <= 0 || cols <= 0)
        return regions;

    const int w = source->width;
    const int h = source->height;
    const int channels = source->channels;
    const int baseW = w / cols;
    const int baseH = h / rows;
    const int pad = std::max(0, halo);

    int currentId = 0;
    regions.reserve(rows * cols);
    if (pad > 0) cropRects.reserve(rows * cols);

    for (int r = 0; r < rows; ++r) {
        for (int c = 0; c < cols; ++c) {
            const int x = c * baseW;
            const int y = r * baseH;
            const int regionW = (c == cols - 1) ? (w - x) : baseW;
            const int regionH = (r == rows - 1) ? (h - y) : baseH;

            const int inX = (pad > 0) ? std::max(0, x - pad) : x;
            const int inY = (pad > 0) ? std::max(0, y - pad) : y;
            const int inX2 = (pad > 0) ? std::min(w, x + regionW + pad) : (x + regionW);
            const int inY2 = (pad > 0) ? std::min(h, y + regionH + pad) : (y + regionH);
            const int inW = inX2 - inX;
            const int inH = inY2 - inY;

            ImageRegion reg;
            reg.id = currentId++;
            reg.parentImageId = 1;
            reg.rect = Rect(x, y, regionW, regionH);
            reg.width = inW;
            reg.height = inH;
            reg.channels = channels;

            if (pad > 0) {
                cropRects.emplace_back(x - inX, y - inY, regionW, regionH);
            }

            size_t regionBytes = static_cast<size_t>(inW) * inH * channels;
            reg.pixelData.resize(regionBytes);

            for (int row = 0; row < inH; ++row) {
                const unsigned char* srcRow = source->data + ((inY + row) * w + inX) * channels;
                unsigned char* dstRow = reg.pixelData.data() + static_cast<size_t>(row) * inW * channels;
                std::memcpy(dstRow, srcRow, static_cast<size_t>(inW) * channels);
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
                                             int targetW, int targetH, const ipsdk_progress_t* progress,
                                             int halo) {
    if (!image || !image->data || image->width <= 0 || image->height <= 0) return true;

    const ipsdk_cancel_t* cancel = progress ? progress->cancel : nullptr;
    const auto cancelled = [cancel] {
        return cancel && cancel->requested.load(std::memory_order_acquire);
    };

    const int outW = (targetW > 0) ? targetW : image->width;
    const int outH = (targetH > 0) ? targetH : image->height;

    std::vector<Rect> cropRects;
    auto regions = (halo > 0)
        ? splitIntoRegionsWithHalo(image, rows, cols, halo, cropRects)
        : splitIntoRegions(image, rows, cols);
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
        if (halo > 0 && i < cropRects.size()) {
            task.cropX = cropRects[i].x;
            task.cropY = cropRects[i].y;
            task.cropW = cropRects[i].width;
            task.cropH = cropRects[i].height;
        }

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

bool ImageProcessor::processBlur(SDK_Image_t* image, int radius, int rows, int cols,
                                 const ipsdk_progress_t* progress, bool seamless) {
    if (!image) return true;
    const int halo = seamless ? std::max(0, radius) : 0;
    return executeParallelPipeline(image, rows, cols,
        [radius](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(std::make_shared<BlurOperation>(radius));
        }, 0, 0, progress, halo);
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
                                    int rows, int cols, const ipsdk_progress_t* progress, bool seamless) {
    const int halo = seamless ? std::max(1, static_cast<int>(std::ceil(std::max(0.1, sigma) * 3.0))) : 0;
    return executeParallelPipeline(image, rows, cols,
        [amount, sigma, threshold](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(std::make_shared<SharpenOperation>(amount, sigma, threshold));
        }, 0, 0, progress, halo);
}

bool ImageProcessor::processColorMatrix(SDK_Image_t* image, const ColorMatrix& matrix, int rows, int cols,
                                        const ipsdk_progress_t* progress) {
    auto operation = std::make_shared<ColorMatrixOperation>(matrix);
    return executeParallelPipeline(image, rows, cols,
        [operation](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(operation);
        }, 0, 0, progress);
}

bool ImageProcessor::processColorMatrixBlur(SDK_Image_t* image, const ColorMatrix& matrix, int radius,
                                            int rows, int cols, const ipsdk_progress_t* progress) {
    auto colorOp = std::make_shared<ColorMatrixOperation>(matrix);
    auto blurOp = std::make_shared<BlurOperation>(radius);
    const int halo = std::max(0, radius);
    return executeParallelPipeline(image, rows, cols,
        [colorOp, blurOp](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(colorOp);
            task.pipeline.push_back(blurOp);
        }, 0, 0, progress, halo);
}

bool ImageProcessor::processColorMatrixGamma(SDK_Image_t* image, const ColorMatrix& matrix, double gamma, int blurRadius,
                                             int rows, int cols, const ipsdk_progress_t* progress) {
    auto colorOp = std::make_shared<ColorMatrixOperation>(matrix);
    // Gamma is not linear, so it cannot be folded into the matrix; it runs as a 256-entry table on the same tile.
    auto gammaOp = std::make_shared<LevelsGammaOperation>(0, 255, gamma);
    std::shared_ptr<BlurOperation> blurOp;
    if (blurRadius > 0) blurOp = std::make_shared<BlurOperation>(blurRadius);
    const int halo = std::max(0, blurRadius);
    return executeParallelPipeline(image, rows, cols,
        [colorOp, gammaOp, blurOp](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(colorOp);
            task.pipeline.push_back(gammaOp);
            if (blurOp) task.pipeline.push_back(blurOp);
        }, 0, 0, progress, halo);
}

bool ImageProcessor::processSobel(SDK_Image_t* image, int rows, int cols,
                                  const ipsdk_progress_t* progress, bool seamless) {
    const int halo = seamless ? 1 : 0;
    return executeParallelPipeline(image, rows, cols,
        [](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(std::make_shared<SobelOperation>());
        }, 0, 0, progress, halo);
}

bool ImageProcessor::processGaussianBlur(SDK_Image_t* image, double sigma, int rows, int cols,
                                         const ipsdk_progress_t* progress, bool seamless) {
    const int halo = seamless ? GaussianBlurOperation::haloForSigma(sigma) : 0;
    auto op = std::make_shared<GaussianBlurOperation>(sigma);
    return executeParallelPipeline(image, rows, cols,
        [op](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(op);
        }, 0, 0, progress, halo);
}

bool ImageProcessor::processBilateral(SDK_Image_t* image, double spatialSigma, double rangeSigma, int rows, int cols,
                                      const ipsdk_progress_t* progress, bool seamless) {
    const int halo = seamless ? BilateralOperation::haloForSigma(spatialSigma) : 0;
    auto op = std::make_shared<BilateralOperation>(spatialSigma, rangeSigma);
    return executeParallelPipeline(image, rows, cols,
        [op](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(op);
        }, 0, 0, progress, halo);
}

bool ImageProcessor::processLevelsGamma(SDK_Image_t* image, int blackPoint, int whitePoint, double gamma,
                                        int rows, int cols, const ipsdk_progress_t* progress) {
    auto op = std::make_shared<LevelsGammaOperation>(blackPoint, whitePoint, gamma);
    return executeParallelPipeline(image, rows, cols,
        [op](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(op);
        }, 0, 0, progress);
}

bool ImageProcessor::processVignette(SDK_Image_t* image, double strength, double radius, int rows, int cols,
                                     const ipsdk_progress_t* progress) {
    if (!image) return true;
    const int fullW = image->width;
    const int fullH = image->height;
    return executeParallelPipeline(image, rows, cols,
        [strength, radius, fullW, fullH](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(std::make_shared<VignetteOperation>(
                strength, radius, task.region.rect.x, task.region.rect.y, fullW, fullH));
        }, 0, 0, progress);
}

bool ImageProcessor::processFilmGrain(SDK_Image_t* image, double amount, uint32_t seed, int rows, int cols,
                                      const ipsdk_progress_t* progress) {
    return executeParallelPipeline(image, rows, cols,
        [amount, seed](CompositeTask& task, ImageRegion& res, int w, int h) {
            task.pipeline.push_back(std::make_shared<FilmGrainOperation>(
                amount, seed, task.region.rect.x, task.region.rect.y));
        }, 0, 0, progress);
}

namespace {
class HistogramTileOperation : public IOperation {
    ipsdk_histogram_t* slot;
public:
    explicit HistogramTileOperation(ipsdk_histogram_t* s) : slot(s) {}
    void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override {
        if (!src || !src->data || !slot) return;
        std::memset(slot, 0, sizeof(*slot));
        const int w = src->width;
        const int h = src->height;
        const int c = src->channels;
        const size_t pixels = static_cast<size_t>(w) * h;
        slot->pixel_count = pixels;
        for (size_t i = 0; i < pixels; ++i) {
            const unsigned char* p = src->data + i * c;
            const unsigned char r = p[0];
            const unsigned char g = c >= 3 ? p[1] : p[0];
            const unsigned char b = c >= 3 ? p[2] : p[0];
            const unsigned char luma = static_cast<unsigned char>((77u * r + 150u * g + 29u * b + 128u) >> 8);
            slot->red[r]++;
            slot->green[g]++;
            slot->blue[b]++;
            slot->luma[luma]++;
        }
        // Leave dst untouched (empty) so CompositeTask doesn't copy pixels unnecessarily
        (void)dst;
    }
};
}

bool ImageProcessor::computeHistogram(const SDK_Image_t* image, int rows, int cols,
                                      ipsdk_histogram_t* out, const ipsdk_progress_t* progress) {
    if (!image || !image->data || image->width <= 0 || image->height <= 0 || !out) return false;
    std::memset(out, 0, sizeof(*out));

    const ipsdk_cancel_t* cancel = progress ? progress->cancel : nullptr;
    const auto cancelled = [cancel] {
        return cancel && cancel->requested.load(std::memory_order_acquire);
    };

    auto regions = splitIntoRegions(image, rows, cols);
    std::vector<ipsdk_histogram_t> partials(regions.size());
    auto counter = std::make_shared<std::atomic<size_t>>(regions.size());

    for (size_t i = 0; i < regions.size(); ++i) {
        if (cancelled()) {
            counter->fetch_sub(regions.size() - i, std::memory_order_acq_rel);
            break;
        }
        CompositeTask task;
        task.region = std::move(regions[i]);
        task.pipeline.push_back(std::make_shared<HistogramTileOperation>(&partials[i]));
        task.globalCounter = counter;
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

    for (const auto& part : partials) {
        out->pixel_count += part.pixel_count;
        for (int b = 0; b < 256; ++b) {
            out->red[b] += part.red[b];
            out->green[b] += part.green[b];
            out->blue[b] += part.blue[b];
            out->luma[b] += part.luma[b];
        }
    }
    return true;
}

void ImageProcessor::reassembleImage(SDK_Image_t* image, const std::vector<ImageRegion>& results, int targetWidth, int targetHeight) const {
    if (!image || results.empty()) return;

    const int channels = image->channels;
    const bool sameSize = (targetWidth == image->width && targetHeight == image->height && image->data != nullptr);
    unsigned char* finalData = sameSize
        ? image->data
        : static_cast<unsigned char*>(std::calloc(static_cast<size_t>(targetWidth) * targetHeight * channels, 1));
    if (!finalData) return;

    for (const auto& reg : results) {
        if (!reg.pixelData.empty() && reg.width > 0 && reg.height > 0) {
            for (int row = 0; row < reg.height; ++row) {
                int dstY = reg.rect.y + row;
                if (dstY >= targetHeight) continue;

                const unsigned char* srcRow = reg.pixelData.data() + row * reg.width * channels;
                unsigned char* dstRow = finalData + (dstY * targetWidth + reg.rect.x) * channels;

                int copyWidth = std::min(reg.width, targetWidth - reg.rect.x);

                if (copyWidth > 0) {
                    std::memcpy(dstRow, srcRow, copyWidth * channels);
                }
            }
        }
    }

    if (!sameSize) {
        std::free(image->data);
        image->width = targetWidth;
        image->height = targetHeight;
        image->channels = channels;
        image->data = finalData;
    }
}

}

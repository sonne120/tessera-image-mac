# image-processing-sdk-mac

Tessera is a native macOS SwiftUI client for
[ImageProcessingSDK](https://github.com/sonne120/ImageProcessingSDK). It does
what the Qt `ClientApp` does (blur, resize, grayscale, sharpen, composite) by
calling the same C++ code with the same arguments, behind a SwiftUI interface.

![Tessera processing an image across 12 workers in a tabbed window](img/img_1.png)

## How it works

Tessera splits the work between a **native C++ engine** and a **Swift / SwiftUI macOS layer**:

- **Native C++ side (`CImageProcessingSDK` & `CImageProcessingObserver`)**
  - `CImageProcessingSDK` receives an 8-bit RGBA `SDK_Image_t`, splits it into a `rows × cols` grid of `ImageRegion` tiles (`splitIntoRegions`), and dispatches `CompositeTask`s round-robin into per-worker lock-free `SpscRingBuffer` queues.
  - Worker threads run the operation pipeline per tile (`Blur`, `Resize`, `Sharpen`, `ColorMatrix` for grayscale/invert/sepia/brightness-contrast, `Sobel`), or run whole-image direct calls (`ipsdk_blur_direct`, `ipsdk_resize_direct`, `ipsdk_transform_direct`), then reassemble the finished tiles (`reassembleImage`). Idle workers block in `std::atomic::wait` instead of spinning.
  - `ipsdk_process_*_ex` adds per-tile `IPSDK_TILE_STARTED` / `IPSDK_TILE_FINISHED` callbacks and an atomic cancel flag (`ipsdk_cancel_t`). `CImageProcessingObserver` sits on top of those calls to record nanosecond timestamps and thread IDs, expose the SDK's tile split (`ipobs_plan`), and run multi-grid benchmarks (`ipobs_benchmark`).

- **Swift side (`ImageProcessingKit` & `Tessera`)**
  - `ImageProcessingKit` is a Foundation-only Swift wrapper over the C APIs. It copies `PixelBuffer` bytes into `malloc`-backed `SDK_Image_t` structs on a serial queue (matching the SDK's single-producer queues), streams `TileEvent` updates back to Swift, and forwards `Task` cancellation to the C layer.
  - `Tessera` is the SwiftUI macOS app. `ImageCodec` decodes images concurrently via `ImageIO` and `Accelerate` (`vImage`) into straight 8-bit RGBA and applies EXIF orientation. `AppModel` (`@MainActor`) manages multiple `DocumentTab`s in one window—each with its own `HistoryStep` stack, zoom, and before/after compare state—and drives live/replayed `TilePlayback` on `CanvasView`.

## Build and run

Requires macOS 14 and Xcode 15 or newer (or the matching command line tools).
There are no other dependencies: the SDK sources are compiled by SwiftPM, and
Qt is not needed.

```bash
./build.sh --run      # builds dist/Tessera.app and opens it
./build.sh --test     # unit tests
swift run Tessera     # run without making a bundle
open Package.swift    # or work on it in Xcode
```

## What maps to what

Every function of the SDK's C API is reachable from the app. The rows follow the order of the
filter cards in the inspector.

| Tessera                  | Qt client button             | SDK call                                                     |
|--------------------------|------------------------------|--------------------------------------------------------------|
| Color Tint               | none (new in this copy)      | `ipsdk_process_tint(img, red, green, blue, amount, 1, 1)`, or the grid with "Use the tile grid" |
| Crop                     | none (new in this copy)      | `ipsdk_crop_direct(src, dst, x, y, width, height)`           |
| Blur, Tiled              | Apply Blur (r=20)            | `ipsdk_process_blur(img, radius, rows, cols)`                |
| Blur, Direct             | none                         | `ipsdk_blur_direct(src, dst, radius)`                        |
| Resize, Tiled · N tiles  | Apply Resize (300x300)       | `ipsdk_process_resize_to(img, cols * tile, rows * tile, rows, cols)`; the Qt client's fixed 300 × 300 is `ipsdk_process_resize` |
| Resize, Custom size      | none                         | `ipsdk_resize_direct(src, dst, width, height)`               |
| Grayscale                | Apply Grayscale              | `ipsdk_process_grayscale(img, rows, cols)`                   |
| Sharpen                  | Apply Sharpen                | `ipsdk_process_sharpen(img, amount, radius, threshold, 1, 1)`|
| Sharpen, "Use the tile grid" | none                     | `ipsdk_process_sharpen(img, amount, radius, threshold, rows, cols)` |
| Composite                | Apply Composite: Blur→Resize | `ipsdk_process_composite(img, rows, cols)`                   |
| Brightness / Contrast    | none (new in this copy)      | `ipsdk_process_brightness_contrast(img, brightness, contrast, rows, cols)` |
| Invert                   | none (new in this copy)      | `ipsdk_process_invert(img, rows, cols)`                      |
| Sepia                    | none (new in this copy)      | `ipsdk_process_sepia(img, rows, cols)`                       |
| Sobel                    | none (new in this copy)      | `ipsdk_process_sobel(img, 1, 1)`, or the grid with "Use the tile grid" |
| Rotate / Flip            | none (new in this copy)      | `ipsdk_transform_direct(src, dst, transform)`                |

Defaults are the Qt client's: a 4 × 8 grid, blur radius 20, sharpen
2.2 / 6.0 / 12 on the whole image. As in the Qt client, every filter is applied
to the current result, and pixels go to the SDK as 8-bit RGBA with straight
alpha (`QImage::Format_RGBA8888`).

Added on top of the Qt client:

- the tile grid is adjustable (1 to 16 rows and columns), which the C API
  allows and the Qt client fixes at 4 × 8
- the two direct calls: a blur without tile seams and a resize to any size
- five more filters, added to the SDK copy: brightness / contrast, invert,
  sepia, Sobel edges, and rotate / flip
- multiple open images in tabs within one window (multi-file Open, drag and
  drop, `⌘W`, `⇧⌘[` / `⇧⌘]`)
- the tiles at work, drawn progressively, with cancel; see below
- a benchmark over tile grids
- idle workers sleep instead of keeping every core busy
- a before/after curtain, zoom, and "Original" to compare with the source
- drag and drop, export to PNG / JPEG / TIFF
- undo, redo and a clickable history strip under the image with the time
  each SDK call took; it can be hidden (⌘Y)
- a blur radius slider
- EXIF orientation is applied on load

## Looking at the image

- **Zoom**: ⌘+ and ⌘−, pinch, or the toolbar. ⌘0 fits the image to the window,
  ⌥⌘0 shows one point per pixel. Zoomed in, scroll to pan. From 300 % up the
  pixels are drawn unsmoothed.
- **Compare** (⇧⌘B): a curtain over the image, the original to its left and
  the current step to its right. Drag anywhere on the image to move it.
- **Original** (⌘B) swaps the whole image for the original.

## Watching the tiles

While a filter runs, the canvas shows what the SDK's worker pool is doing with
each tile: dimmed while the tile waits in a worker's queue, lit in the worker's
colour while it is processed, replaced by its own finished pixels when it is
done. The result builds up tile by tile; it does not wait for the SDK to put
the image back together. The row of squares under the image has one square per
worker, lit while that worker has a tile in hand.

**Cancel** (Esc, ⌘. or the button under the image) stops a running filter.
Tiles that have not started are skipped, a tile in progress stops before its
next operation, and the SDK returns without reassembling, leaving the image
exactly as it was. Direct calls and a one-tile sharpen cannot be stopped
part-way.

Most calls take a few milliseconds, too quick to see. Those are replayed
straight afterwards from the recorded start and end time of every tile,
stretched to about a second and a half; the caption says how much slower than
real time that is. Click the canvas to skip. Calls longer than 0.6 s are shown
live only.

- "Workers" in the toolbar (⌥⌘G) turns the animation off and on.
- "Replay" (⌘R) plays the current step again.
- "Tiles" (⌘G) shows the finished step as a map: every tile in the colour of
  the worker that ran it, with the time it took. On the original image it
  previews the grid set in the inspector and the worker each tile will go to,
  and follows the Rows and Columns sliders.

**Benchmark** (⇧⌘K) runs one operation on the current image over nine grids
from 1 × 1 to 16 × 16, plus the direct call where the SDK has one, five times
each, and lists the best time, the speedup against one tile, and how many
workers were busy on average. "Use" sets the inspector's grid to the quickest.
The image is not changed.

Progress and cancellation are part of the SDK copy in this repository (they
are not upstream; see "Changes to the SDK" below). The `ipsdk_process_*_ex`
calls take an `ipsdk_progress_t` with two things in it:

- a tile callback, called on the worker thread when a tile starts and when it
  finishes, the second time with the tile's finished pixels;
- a cancel flag, an atomic bool behind `ipsdk_cancel_t`, that any thread may
  set. Tiles that have not started are skipped, a tile in progress stops
  before its next operation, and the call returns `IPSDK_CANCELLED` with the
  image left as it was.

The timings are measured, not simulated. `CImageProcessingObserver` sits on
top of those calls and adds what the SDK does not report: it takes the time
and the thread id in the tile callback and builds the per-tile records and the
summary. The app makes its tiled calls through this bridge. The tests check
that it gives the same bytes as `ipsdk_process_*`.

Everything the app shows about tiles is worked out in that C++ bridge, not in
Swift:

- **Where the tiles are.** `ipobs_plan` calls the SDK's own
  `ImageProcessor::splitIntoRegions` (on a probe image with no pixel data) and
  returns each tile's rectangle in the source and in the output image. During
  a call the rectangles are the ones the SDK actually used.
- **Which worker gets a tile**, and how many workers get one at all (the
  "workers busy" line in the Tiles card).
- **How long each tile took**: start, end and duration are taken and
  subtracted on the worker thread.
- **The totals**: tiles finished, summed work, the span from first start to
  last end, and the average number of busy workers the benchmark lists.

- **How long a call took.** An observed call is timed inside the bridge, from
  before the split to after the reassembly.
- **The benchmark.** `ipobs_benchmark` runs the whole table: it copies the
  image for every run, repeats each grid, keeps the best time, and works out
  the speedup against 1 × 1, each row's share of the slowest time (the bar
  length) and which grid is the fastest. It reports after every run and can be
  stopped between runs.

Swift receives these as `TilePlan`, `TileRun`, `TileSummary` and
`BenchmarkEntry`, scales the rectangles to the view and formats the numbers.

## Changes to the SDK

The previous (original) SDK is
[sonne120/ImageProcessingSDK](https://github.com/sonne120/ImageProcessingSDK),

The copy under `Sources/CImageProcessingSDK` improves on that version in
three ways:

- **Sleeping workers.** Upstream, a worker that finds its queue empty calls
  `yield()` and looks again, which keeps every core at 100 %. Here it spins
  briefly and then blocks in `std::atomic::wait` until the next push. This
  needs C++20.
- **More operations.** `ColorMatrixOperation` multiplies every pixel's
  `[R, G, B, 1]` by a 3 x 4 matrix and runs on every tile
  (`ipsdk_process_color_matrix`). Grayscale, invert, sepia and brightness /
  contrast are matrices for it (`ipsdk_color_matrix_*`), and `ipsdk_color_matrix_multiply`
  combines two of them into one pass. `SobelOperation` is tiled as well
  (`ipsdk_process_sobel`). `TransformOperation` rotates by quarter turns and
  flips; it moves pixels across the whole image, so it is one direct call,
  `ipsdk_transform_direct`. `CropOperation` cuts a rectangle out of the
  image, also as a direct call, `ipsdk_crop_direct`. The tiled calls each
  have an `_ex` variant.
  Upstream's `GrayscaleOperation` is removed; the grayscale matrix gives the
  same bytes, which the golden-hash test checks.
- **Progress and cancel.** `ipsdk_process_*_ex`, `ipsdk_progress_t`,
  `ipsdk_cancel_*` and `ipsdk_worker_count`, described above. The original
  `ipsdk_process_*` calls are unchanged in behaviour and output.

## License

The source code is published in this repository for reference and review only. No permission is granted to copy, modify, redistribute, or sell  image-processing-sdk-mac or any part of it, in source or binary form, without the written consent of the author.


[![Build](https://github.com/sonne120/tessera-image-mac/actions/workflows/build-dmg.yml/badge.svg)](https://github.com/sonne120/tessera-image-mac/actions/workflows/build-dmg.yml)
[![Release](https://img.shields.io/github/v/release/sonne120/tessera-image-mac?include_prereleases&label=release)](https://github.com/sonne120/tessera-image-mac/releases)
![Release date](https://img.shields.io/github/release-date/sonne120/tessera-image-mac)
![License](https://img.shields.io/github/license/sonne120/tessera-image-mac)

[![Download](https://img.shields.io/badge/download-latest%20DMG-2ea44f?logo=apple&logoColor=white)](https://github.com/sonne120/tessera-image-mac/releases/latest)
[![Last build](https://img.shields.io/badge/download-last%20build-blue?logo=githubactions&logoColor=white)](https://nightly.link/sonne120/tessera-image-mac/workflows/build-dmg/main/ARTIFACT_NAME.zip)
[![Downloads](https://img.shields.io/github/downloads/sonne120/tessera-image-mac/total?label=downloads)](https://github.com/sonne120/tessera-image-mac/releases)
![Downloads latest](https://img.shields.io/github/downloads/sonne120/tessera-image-mac/latest/total?label=latest%20release)

![Stars](https://img.shields.io/github/stars/sonne120/tessera-image-mac?style=flat&logo=github)
![Last commit](https://img.shields.io/github/last-commit/sonne120/tessera-image-mac)
![Commit activity](https://img.shields.io/github/commit-activity/m/sonne120/tessera-image-mac)
![Code size](https://img.shields.io/github/languages/code-size/sonne120/tessera-image-mac)

![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey?logo=apple)
![Swift](https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white)
![C++](https://img.shields.io/badge/C%2B%2B-20-00599C?logo=cplusplus&logoColor=white)

# tessera-image-mac

> Native macOS image editor that shows its own thread pool at work: a SwiftUI
> front end over a C++20 tiled, lock-free processing engine.

tessera-image-mac cuts an image into a grid of tiles, hands the tiles to a pool of worker
threads through per-worker lock-free SPSC queues, and draws every tile on the
canvas as it is queued, picked up and finished. Timings are measured on the
worker threads, not simulated, and a built-in benchmark finds the fastest grid
for the current image.

![Blur on a 5616 × 3744 image, 4 × 8 tiles, each tile lit in its worker's colour](img/img_2.png)

## Highlights

- **Tiled parallel engine in C++20**: `rows × cols` tiles, one SPSC ring buffer
  per worker, round-robin dispatch, idle workers parked in `std::atomic::wait`.
- **Progress and cooperative cancel** across a plain C ABI: a per-tile callback
  and one atomic flag, forwarded from Swift `Task` cancellation.
- **Measured, not simulated**: start, end and thread id of every tile are taken
  on the worker thread and replayed on the canvas.
- **Benchmark over nine grids** from 1 × 1 to 16 × 16, with speedup against a
  single tile and the average number of busy workers.
- **Filters**: box and Gaussian blur, bilateral, sharpen, Sobel, vignette, film
  grain, resize, crop, rotate / flip, levels / gamma, and colour filters
  (grayscale, invert, sepia, tint, brightness / contrast, hue / saturation)
  expressed as one 3 × 4 colour matrix.
- **Stacks and presets**: a Color Stack that merges any number of colour layers
  into a single pass, an FX Stack that chains effects, seven built-in presets,
  your own presets, and batch processing of a folder.
- **No third-party dependencies**: SwiftPM compiles the C++ sources; only
  system frameworks (`ImageIO`, `Accelerate`) are used.
- **74 tests**, including golden hashes that pin the output byte for byte.

## Architecture

```
┌──────────────────────────────────────────────────────────────────────┐
│ Tessera  ·  SwiftUI app, @MainActor AppModel                         │
│ tabs · history / undo · canvas · inspector · benchmark sheet         │
└──────────────────────────────────────────────────────────────────────┘
             │ async calls                        ▲ TileEvent stream
             ▼                                    │ TilePlan · TileRun · TileSummary
┌──────────────────────────────────────────────────────────────────────┐
│ ImageProcessingKit  ·  Foundation-only Swift wrapper                 │
│ PixelBuffer ─▶ SDK_Image_t on a serial queue (the single producer)   │
│ Task cancellation ─▶ ipsdk_cancel_request                            │
└──────────────────────────────────────────────────────────────────────┘
             │ C ABI                              ▲
             ▼                                    │
┌──────────────────────────────────────────────────────────────────────┐
│ CImageProcessingObserver  ·  C++                                     │
│ ipobs_plan        tile rectangles from the engine's own split        │
│ tile callback     nanosecond timestamps + thread id per tile         │
│ ipobs_benchmark   grids × repeats, best time, speedup                │
└──────────────────────────────────────────────────────────────────────┘
             │ ipsdk_process_*_ex(image, …, progress)
             ▼
┌──────────────────────────────────────────────────────────────────────┐
│ CImageProcessingSDK  ·  C++20 engine                                 │
│                                                                      │
│  splitIntoRegions(rows, cols)                                        │
│             │ CompositeTask per tile, round-robin                    │
│             ▼                                                        │
│  ┌───────────┐ ┌───────────┐ ┌───────────┐       ┌───────────┐       │
│  │ SPSC ring │ │ SPSC ring │ │ SPSC ring │  ...  │ SPSC ring │       │
│  └───────────┘ └───────────┘ └───────────┘       └───────────┘       │
│        │             │             │                   │             │
│        ▼             ▼             ▼                   ▼             │
│  ┌───────────┐ ┌───────────┐ ┌───────────┐       ┌───────────┐       │
│  │ Worker 0  │ │ Worker 1  │ │ Worker 2  │  ...  │ Worker N  │       │
│  │ op chain  │ │ op chain  │ │ op chain  │       │ op chain  │       │
│  └───────────┘ └───────────┘ └───────────┘       └───────────┘       │
│        │             │             │                   │             │
│        └─────────────┴──────┬──────┴───────────────────┘             │
│                             ▼                                        │
│  reassembleImage()  ·  skipped when the call was cancelled           │
└──────────────────────────────────────────────────────────────────────┘
```

Four SwiftPM targets, one direction of dependencies:

| Target                     | Language | Role                                                        |
|----------------------------|----------|-------------------------------------------------------------|
| `CImageProcessingSDK`      | C++20    | The engine: tile split, worker pool, operations, C API      |
| `CImageProcessingObserver` | C++20    | Timing, tile plan and benchmark on top of the C API         |
| `ImageProcessingKit`       | Swift    | Typed wrapper: `PixelBuffer`, `ImageFilter`, async calls    |
| `Tessera`                  | SwiftUI  | The app: documents, canvas, inspector, history, benchmark   |

## Design decisions

- **One SPSC queue per worker instead of one shared MPMC queue.** There is
  exactly one producer (the dispatching thread), so each queue has a single
  writer and a single reader and needs no CAS loop. The Swift wrapper keeps
  that invariant by submitting from a serial queue.
- **Workers sleep.** A worker that finds its queue empty spins briefly, then
  blocks in `std::atomic::wait` until the next push. An idle app uses no CPU.
- **A C ABI as the only boundary.** Swift never sees C++ types. Progress is a
  function pointer plus context; cancel is an opaque handle around an atomic
  flag that any thread may set.
- **Colour filters are one operation.** `ColorMatrixOperation` multiplies each
  pixel's `[R, G, B, 1]` by a 3 × 4 matrix. Grayscale, invert, sepia, tint,
  brightness / contrast, hue / saturation and levels (black and white point)
  are matrices, and `ipsdk_color_matrix_multiply` folds any number of them
  into one pass.
- **What is not linear rides along on the same tile.** Gamma cannot be written
  as a matrix, so `ipsdk_process_color_matrix_gamma_ex` runs the matrix, then a
  256-entry gamma table, then an optional box blur on each tile: still one
  tiled pass. Effects such as bilateral or sharpen cannot be merged at all, so
  the FX Stack runs them one pass each and says so.
- **Seamless tiles by halo.** Filters that read neighbouring pixels get tiles
  padded by the filter's radius and cropped back afterwards, so the tiled
  result matches the whole-image one byte for byte.
- **The bilateral filter is separable.** A horizontal and a vertical 1D pass
  replace the `(2r + 1)²` window. This is an approximation of the true 2D
  bilateral, close on ordinary photos and visibly different on heavy noise.
- **Everything shown about tiles is computed in C++.** Rectangles come from the
  engine's own `splitIntoRegions`; durations are subtracted on the worker
  thread. Swift only scales rectangles to the view and formats numbers.

### Limitations

- Dispatch is round-robin with no work stealing, so a grid with uneven tile
  cost leaves some workers idle while others still have work queued.
- The original tiled blur, sharpen and Sobel calls treat each tile on its own,
  which changes pixels along tile borders. The `_seamless_ex` calls and the
  direct calls have no seams.
- In the Color Stack, values are clamped to 0–255 once, after all layers, not
  after each one. In blown-out areas the result can differ slightly from the
  same filters applied one by one.
- Direct calls (`*_direct`) and a one-tile sharpen cannot be cancelled
  part-way.
- Pixels are copied once on the way into the engine (`PixelBuffer` to a
  `malloc`-backed `SDK_Image_t`).

## Performance

Blur, radius 20, 5616 × 3744 px, best of five runs:

| Grid    | Tiles | Time, ms | Speedup vs 1 × 1 | Workers busy (avg) |
|---------|------:|---------:|-----------------:|-------------------:|
| 1 × 1   |     1 |          |             1.0× |                    |
| 2 × 2   |     4 |          |                  |                    |
| 4 × 8   |    32 |          |                  |                    |
| 8 × 8   |    64 |          |                  |                    |
| 16 × 16 |   256 |          |                  |                    |
| direct  |     — |          |                  |                    |

The same table is produced inside the app for any image and operation.

## Build and run

Requires macOS 14 and Xcode 15 or newer (or the matching command line tools).

```bash
./build.sh --run      # builds dist/tessera-image-mac.app and opens it
./build.sh --test     # unit tests
swift run Tessera     # run without making a bundle
open Package.swift    # or work on it in Xcode
```

A ready DMG is attached to every
[release](https://github.com/sonne120/tessera-image-mac/releases). The bundle
is ad-hoc signed, so the first launch needs right-click → Open.

## Using the app

![Colour tint on a 7 × 7 grid, replayed tile by tile](img/img_3.png)

While a filter runs, each tile is dimmed while it waits in a worker's queue,
lit in the worker's colour while it is processed, and replaced by its finished
pixels when it is done. Calls that finish in a few milliseconds are replayed
afterwards from the recorded timestamps, slowed down; the caption says by how
much. Calls longer than 0.6 s are shown live.

### Inspector

The panel on the right keeps three things in view on every tab: **Live
preview**, the **NEON** switch (SIMD for colour matrix operations) and the
**Grid** used by every tiled filter. The app starts on 8 × 8; click the grid
to change rows and columns or open the benchmark.

| Tab     | What it holds                                                          |
|---------|------------------------------------------------------------------------|
| Presets | Presets & Batch, Color Stack, FX Stack                                 |
| Color   | Brightness / Contrast, Hue / Saturation, Levels / Gamma, Tint, Grayscale, Sepia, Invert |
| FX      | Blur, Gaussian Blur, Bilateral, Sharpen, Sobel, Vignette, Film Grain   |
| Image   | Crop, Resize, Rotate / Flip                                            |

The menu bar mirrors the tabs: **Presets**, **Color**, **Filter**, **Image**,
plus **Engine** (SIMD, benchmark, replay, cancel) and tab switching under
**Window**. Filter menu items show the values they are about to apply.

### Presets, Color Stack and FX Stack

- **Presets** are saved chains of filters. Seven are built in (Warm Vintage,
  High-Contrast B&W, Soft Portrait, Edge Blueprint, Vivid Pop, Dreamy Glow,
  Cool Matte) and each lists its steps. Save your own from the current
  history or from the FX Stack. **Batch** runs the history or a preset over
  every image in a folder.
- **Color Stack** merges the ticked colour layers into one matrix and runs a
  single pass, however many layers there are. The Levels layer adds its black
  and white point to the matrix; its gamma, and the optional blur, run after
  the matrix in the same pass.
- **FX Stack** runs the ticked effects one after another, in the order you
  tick them, with the values from the FX tab: one pass and one history step
  per effect.

### Cancel and undo

**Cancel** (Esc or ⌘.) is on screen for as long as something is running, and
always means "do not apply this change". It works while tiles are being
computed and while they are being replayed, for single filters, presets, the
FX Stack, batch runs and comparisons. In a preset or FX Stack the steps that
already finished stay in the history. **Skip** ends only the replay and keeps
the result.

After a change, a badge offers **Undo** for a few seconds; after a preset or
FX Stack it offers **Undo all** for the whole chain. Every step is also in the
history strip, where any earlier state is one click away.


Also: several images in tabs, drag and drop, recent files on the empty canvas
and under File → Open Recent, one-click rotate / flip / crop in the status
bar, a live histogram, EXIF orientation on load, export to PNG, JPEG, TIFF
and HEIC.

## C API

Every tiled call has a plain form and an `_ex` form that takes progress and
cancel:

```c
SDK_Image_t img = /* 8-bit RGBA, straight alpha */;

ipsdk_cancel_t* cancel = ipsdk_cancel_create();
ipsdk_progress_t progress = { on_tile, context, cancel };

int rc = ipsdk_process_blur_ex(&img, /*radius*/ 20, /*rows*/ 4, /*cols*/ 8, &progress);
if (rc == IPSDK_CANCELLED) { /* image is left exactly as it was */ }

ipsdk_cancel_destroy(cancel);
```

`on_tile` is called on the worker thread with `IPSDK_TILE_STARTED` and then
`IPSDK_TILE_FINISHED`, the second time with the tile's finished pixels.

| Group            | Calls                                                                                     |
|------------------|-------------------------------------------------------------------------------------------|
| Tiled            | `ipsdk_process_blur`, `_resize`, `_resize_to`, `_sharpen`, `_sobel`                       |
| Tiled, seamless  | `ipsdk_process_blur_seamless_ex`, `_sharpen_seamless_ex`, `_sobel_seamless_ex`, `_gaussian_blur_ex`, `_bilateral_ex` |
| Tiled, per pixel | `ipsdk_process_levels_gamma_ex`, `_vignette_ex`, `_film_grain_ex`                         |
| Colour, tiled    | `ipsdk_process_grayscale`, `_invert`, `_sepia`, `_tint`, `_brightness_contrast`, `_hue_saturation_ex`, `_color_matrix` |
| Colour, fused    | `ipsdk_process_color_matrix_blur_ex`, `ipsdk_process_color_matrix_gamma_ex`               |
| Whole image      | `ipsdk_blur_direct`, `ipsdk_resize_direct`, `ipsdk_transform_direct`, `ipsdk_crop_direct` |
| Matrices         | `ipsdk_color_matrix_*` (including `_levels`), `ipsdk_color_matrix_multiply`               |
| Control          | `ipsdk_cancel_*`, `ipsdk_worker_count`, `ipsdk_set_simd_enabled`, `ipsdk_compute_histogram` |

The full list is in
[`ImageProcessingSDK.h`](Sources/CImageProcessingSDK/include/ImageProcessingSDK.h).

## Tests

```bash
./build.sh --test
```

- **Golden hashes**: blur, resize, grayscale and sharpen must give
  the same bytes as the reference output, on repeated calls and through the
  observed (`_ex`) path.
- **Colour matrix**: named filters equal their matrices; two multiplied
  matrices equal two passes; per-pixel filters do not depend on the grid.
- **Fused passes**: matrix + blur and matrix + gamma (+ blur) equal the same
  steps run one by one; the levels matrix stays within one level of the
  levels filter.
- **New operations**: Sobel, Gaussian blur, bilateral, levels / gamma,
  vignette, film grain, rotate / flip, crop, tiled resize, parameter
  validation; seamless tiled output equals the whole-image output.
- **Progress**: the trace describes every tile, and the tile plan follows the
  engine's split.

CI runs the tests and builds the app on every push and pull request, and
publishes a DMG for `v*` tags.

## Relation to ImageProcessingSDK

The engine started as
[sonne120/ImageProcessingSDK](https://github.com/sonne120/ImageProcessingSDK),
a C++ library with a Qt client. The copy in `Sources/CImageProcessingSDK`
differs in three ways:

- workers block in `std::atomic::wait` when idle (upstream spins on `yield()`);
- progress callbacks, cancel and `ipsdk_worker_count` are new;
- the colour matrix, Sobel, Gaussian blur, bilateral, levels / gamma, vignette,
  film grain, crop and rotate / flip operations, the seamless (halo) tiled
  calls and the fused colour passes are new.

The original `ipsdk_process_*` calls keep their behaviour and output, which the
golden tests check. The app's blur and sharpen defaults match the Qt client (blur
radius 20, sharpen 2.2 / 6.0 / 12); the app starts on an 8 × 8 grid, while the
SDK default stays 4 × 8.

## License

The source code is published for reference and review only. No permission is
granted to copy, modify, redistribute or sell tessera-image-mac or any part of it, in
source or binary form, without the written consent of the author.

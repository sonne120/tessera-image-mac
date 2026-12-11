[![Build](https://github.com/sonne120/tessera-image-mac/actions/workflows/build-dmg.yml/badge.svg)](https://github.com/sonne120/tessera-image-mac/actions/workflows/build-dmg.yml)
[![Download](https://img.shields.io/github/v/release/sonne120/tessera-image-mac?label=download&logo=apple&logoColor=white&color=2ea44f)](https://github.com/sonne120/tessera-image-mac/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/sonne120/tessera-image-mac/total?label=%E2%86%93)](https://github.com/sonne120/tessera-image-mac/releases)
![macOS](https://img.shields.io/badge/macOS-14%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-5.9-F05138)
![C++](https://img.shields.io/badge/C%2B%2B-20-00599C)

# tessera-image-mac

> Native macOS image editor that shows its own thread pool at work: a SwiftUI
> front end over a C++20 tiled, lock-free processing engine.

The image is cut into a grid of tiles, the tiles go to worker threads through
per-worker lock-free queues, and every tile is drawn on the canvas as it is
queued, picked up and finished. Timings are measured on the worker threads,
and a built-in benchmark finds the fastest grid for the current image.

> [!IMPORTANT]
> **Installing from the DMG?** The app is ad-hoc signed and not notarized, so
> macOS blocks the first launch. After dragging it to **Applications**, run
> this once in Terminal (and again after installing a newer DMG):
>
> ```sh
> xattr -dr com.apple.quarantine /Applications/tessera-image-mac.app
> open /Applications/tessera-image-mac.app
> ```

![Blur on a 5616 × 3744 image, 8 × 8 tiles, each tile lit in its worker's colour](img/img_1.png)

## Highlights

- **Tiled parallel engine in C++20**: one SPSC ring buffer per worker,
  round-robin dispatch, idle workers parked in `std::atomic::wait`.
- **Progress and cancel across a plain C ABI**, forwarded from Swift `Task`
  cancellation; per-tile start, end and thread id are measured, not simulated.
- **Filters**: box and Gaussian blur, bilateral, sharpen, Sobel, vignette, film
  grain, levels / gamma, resize, crop, rotate / flip, and colour filters
  expressed as one 3 × 4 matrix.
- **Stacks and presets**: Color Stack (any number of colour layers in one
  pass), FX Stack (effects chained), seven built-in presets, batch processing.
- **Benchmark over nine grids**, 1 × 1 to 16 × 16, with speedup and busy workers.
- **No third-party dependencies**, 74 tests with byte-exact golden hashes.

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

- **One SPSC queue per worker**, not a shared MPMC queue: there is exactly one
  producer, so no CAS loop is needed.
- **Colour filters are one matrix.** Layers are multiplied together first, so
  six layers cost one pass. Gamma and an optional blur are not linear; they
  run after the matrix on the same tile, still in one tiled pass.
- **Seamless tiles by halo.** Filters that read neighbours get padded tiles,
  so tiled output equals whole-image output byte for byte.
- **Limits**: no work stealing; the bilateral filter is a separable
  approximation; the Color Stack clamps once, after all layers.

## Build and run

Requires macOS 14 and Xcode 15 or newer (or the command line tools).

```bash
./build.sh --run      # builds dist/tessera-image-mac.app and opens it
./build.sh --test     # unit tests
swift run Tessera     # run without making a bundle
```

A ready DMG is attached to every
[release](https://github.com/sonne120/tessera-image-mac/releases).

## Using the app

While a filter runs, each tile is dimmed while queued, lit in its worker's
colour while processed, and replaced by its finished pixels. Calls shorter
than 0.6 s are replayed afterwards, slowed down.

The inspector keeps **Live preview**, **NEON** and the tile **Grid** (8 × 8 by
default) visible on every tab:

| Tab     | What it holds                                                        |
|---------|----------------------------------------------------------------------|
| Presets | Presets & Batch, Color Stack, FX Stack                               |
| Color   | Brightness / Contrast, Hue / Saturation, Levels / Gamma, Tint, Grayscale, Sepia, Invert |
| FX      | Blur, Gaussian Blur, Bilateral, Sharpen, Sobel, Vignette, Film Grain |
| Image   | Crop, Resize, Rotate / Flip                                          |

- **Presets** are saved chains of filters; **Batch** runs one over a folder.
- **Color Stack** merges the ticked colour layers into a single pass.
- **FX Stack** runs the ticked effects in order, one pass and one history step each.
- **Cancel** (Esc or ⌘.) is always on screen while something runs and means
  "do not apply this change". **Undo** / **Undo all** is offered after a change.

## Relation to ImageProcessingSDK

The engine started as
[sonne120/ImageProcessingSDK](https://github.com/sonne120/ImageProcessingSDK),
a C++ library with a Qt client. This copy adds sleeping workers, progress and
cancel, the colour matrix, the newer filters and the seamless tiled calls. The
original `ipsdk_process_*` calls keep their output, which the golden tests check.

## License

The source code is published for reference and review only. No permission is
granted to copy, modify, redistribute or sell tessera-image-mac or any part of it, in
source or binary form, without the written consent of the author.

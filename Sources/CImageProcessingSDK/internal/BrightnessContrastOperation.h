// Replaced by ColorMatrixOperation: this filter is now the matrix
// ColorMatrixOperation::brightnessContrast(brightness, contrast), multiplied with every pixel of a tile.
// The old BrightnessContrastOperation is kept below, commented out, for reference.

// #pragma once
// #include "IOperation.h"
//
// class BrightnessContrastOperation : public IOperation {
// private:
//     int    brightness;
//     double contrast;
// public:
//     BrightnessContrastOperation(int brightness, double contrast);
//     void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override;
// };

// Replaced by ColorMatrixOperation: this filter is now the matrix
// ColorMatrixOperation::grayscale(), multiplied with every pixel of a tile.
// The old GrayscaleOperation is kept below, commented out, for reference.

// #pragma once
// #include "IOperation.h"
//
// class GrayscaleOperation : public IOperation {
// public:
//     GrayscaleOperation() = default;
//     void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override;
// };

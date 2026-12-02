// Replaced by ColorMatrixOperation: this filter is now the matrix
// ColorMatrixOperation::invert(), multiplied with every pixel of a tile.
// The old InvertOperation is kept below, commented out, for reference.

// #pragma once
// #include "IOperation.h"
//
// class InvertOperation : public IOperation {
// public:
//     InvertOperation() = default;
//     void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override;
// };

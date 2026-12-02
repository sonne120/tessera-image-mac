#pragma once
#include "IOperation.h"

class TransformOperation : public IOperation {
public:
    enum class Kind {
        Rotate90 = 0,
        Rotate180 = 1,
        Rotate270 = 2,
        FlipHorizontal = 3,
        FlipVertical = 4
    };

    explicit TransformOperation(Kind kind);
    void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override;

private:
    Kind kind;
};

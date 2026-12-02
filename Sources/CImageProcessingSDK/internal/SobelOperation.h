#pragma once
#include "IOperation.h"

class SobelOperation : public IOperation {
public:
    SobelOperation() = default;
    void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override;
};

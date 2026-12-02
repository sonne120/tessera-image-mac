#pragma once
#include "IOperation.h"

class CropOperation : public IOperation {
private:
    int x;
    int y;
    int width;
    int height;
public:
    CropOperation(int x, int y, int width, int height);
    void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override;
};

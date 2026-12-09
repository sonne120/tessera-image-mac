#pragma once
#include "IOperation.h"

struct ipsdk_cancel;

class BlurOperation : public IOperation {
private:
    int radius;
public:
    explicit BlurOperation(int r);
    void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override;
    bool applyCancelable(const SDK_Image_t* src, SDK_Image_t* dst, const ipsdk_cancel* cancel) const;
};

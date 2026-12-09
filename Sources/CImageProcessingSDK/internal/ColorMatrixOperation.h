#pragma once
#include <array>
#include <cstdint>
#include "IOperation.h"

using ColorMatrix = std::array<double, 12>;

class ColorMatrixOperation : public IOperation {
public:
    explicit ColorMatrixOperation(const ColorMatrix& matrix);
    void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override;

    static ColorMatrix identity();
    static ColorMatrix grayscale();
    static ColorMatrix invert();
    static ColorMatrix sepia();
    static ColorMatrix brightnessContrast(int brightness, double contrast);
    static ColorMatrix tint(int red, int green, int blue, double amount);
    static ColorMatrix hueSaturation(double hueDegrees, double saturation);
    static ColorMatrix levels(int blackPoint, int whitePoint);
    static ColorMatrix multiply(const ColorMatrix& second, const ColorMatrix& first);

private:
    int64_t weights[3][4];
};

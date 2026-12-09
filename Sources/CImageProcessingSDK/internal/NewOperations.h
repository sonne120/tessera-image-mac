#pragma once
#include "IOperation.h"
#include <array>
#include <cstdint>
#include <vector>

class GaussianBlurOperation : public IOperation {
    double sigma;
public:
    explicit GaussianBlurOperation(double sigma);
    void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override;
    static int haloForSigma(double sigma);
};

class BilateralOperation : public IOperation {
    double spatialSigma;
    double rangeSigma;
    int radius;
    std::vector<float> spatialWeights1D;
    std::array<float, 766> rangeLutL1; // ~3 KB: fits completely inside L1d cache
public:
    BilateralOperation(double spatialSigma, double rangeSigma);
    void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override;
    static int haloForSigma(double spatialSigma);
};

class LevelsGammaOperation : public IOperation {
    std::array<unsigned char, 256> lut;
public:
    LevelsGammaOperation(int blackPoint, int whitePoint, double gamma);
    void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override;
};

class VignetteOperation : public IOperation {
    double strength;
    double radius;
    int offsetX;
    int offsetY;
    int fullW;
    int fullH;
public:
    VignetteOperation(double strength, double radius, int offsetX, int offsetY, int fullW, int fullH);
    void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override;
};

class FilmGrainOperation : public IOperation {
    double amount;
    uint32_t seed;
    int offsetX;
    int offsetY;
public:
    FilmGrainOperation(double amount, uint32_t seed, int offsetX, int offsetY);
    void apply(const SDK_Image_t* src, SDK_Image_t* dst) const override;
};

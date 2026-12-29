// SPDX-License-Identifier: Apache-2.0
#pragma once

#include "CameraPolicy.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <span>
#include <array>

namespace camera_policy {

    // CPU still-image processing only. Natural is a passthrough unless optional
    // chroma noise reduction is chosen. No claim of sensor colour calibration.
    inline int luma(const uint8_t *p) {
        return (77 * int(p[0]) + 150 * int(p[1]) + 29 * int(p[2]) + 128) >> 8;
    }

    inline bool validRgbx(std::size_t length, std::size_t stride, Resolution size) {
        if (size.width <= 0 || size.height <= 0 || size.width > 4080 || size.height > 3072)
            return false;
        const std::size_t row = std::size_t(size.width) * 4;
        return stride >= row && length >= row &&
            (size.height == 1 || stride <= (length - row) / std::size_t(size.height - 1));
    }

    // Input and output must be separate RGBX buffers; no in-place dependency on
    // processing order. Respect padding, preserve the X byte, and bound memory
    // and work to D01's standard sizes. A five-tap chroma filter preserves luma,
    // excludes dissimilar neighbours, and never crosses a strong colour edge.
    inline bool processRgbx(Sensor sensor, PhotoStyle style, bool noiseReduction,
                            std::span<const uint8_t> source, std::size_t sourceStride,
                            std::span<uint8_t> result, std::size_t resultStride, Resolution size) {
        if (!standardPhotoSize(sensor, size) || !validRgbx(source.size(), sourceStride, size) ||
            !validRgbx(result.size(), resultStride, size) || source.data() == result.data())
            return false;
        const std::size_t rowBytes = std::size_t(size.width) * 4;
        if (!noiseReduction && style == PhotoStyle::Natural) {
            for (int y = 0; y < size.height; ++y)
                std::copy_n(source.data() + std::size_t(y) * sourceStride, rowBytes,
                            result.data() + std::size_t(y) * resultStride);
            return true;
        }
        // Reuse a rolling three-row luminance cache instead of recalculating
        // four neighbouring pixels for every output pixel. Bounded to 12 KiB
        // for the validated standard modes; no heap allocation.
        std::array<std::array<uint8_t, 4080>, 3> lum{};
        const auto                               fill = [&](int y) {
            auto       &row = lum[y % 3];
            const auto *p   = source.data() + std::size_t(y) * sourceStride;
            for (int x = 0; x < size.width; ++x)
                row[x] = uint8_t(luma(p + std::size_t(x) * 4));
        };
        fill(0);
        if (noiseReduction && size.height > 1)
            fill(1);
        for (int y = 0; y < size.height; ++y) {
            if (!noiseReduction && y > 0)
                fill(y);
            if (noiseReduction && y > 0 && y + 1 < size.height)
                fill(y + 1);
            const auto *row    = source.data() + std::size_t(y) * sourceStride;
            auto       *outRow = result.data() + std::size_t(y) * resultStride;
            for (int x = 0; x < size.width; ++x) {
                const auto *p   = row + std::size_t(x) * 4;
                auto       *out = outRow + std::size_t(x) * 4;
                const int   yy  = lum[y % 3][x];
                int         chroma[3]{int(p[0]) - yy, int(p[1]) - yy, int(p[2]) - yy};
                int         sums[3]{chroma[0], chroma[1], chroma[2]};
                int         count = 1;
                if (noiseReduction) {
                    const auto neighbour = [&](int nx, int ny) {
                        const auto *n =
                            source.data() + std::size_t(ny) * sourceStride + std::size_t(nx) * 4;
                        const int yn = lum[ny % 3][nx];
                        if (std::abs(yn - yy) > 12)
                            return;
                        const int nc[]{int(n[0]) - yn, int(n[1]) - yn, int(n[2]) - yn};
                        for (int c = 0; c < 3; ++c) {
                            if (std::abs(nc[c] - chroma[c]) > 24)
                                return;
                        }
                        for (int c = 0; c < 3; ++c)
                            sums[c] += nc[c];
                        ++count;
                    };
                    if (x > 0)
                        neighbour(x - 1, y);
                    if (x + 1 < size.width)
                        neighbour(x + 1, y);
                    if (y > 0)
                        neighbour(x, y - 1);
                    if (y + 1 < size.height)
                        neighbour(x, y + 1);
                }
                for (int c = 0; c < 3; ++c) {
                    int value = chroma[c];
                    if (noiseReduction) {
                        const int average = sums[c] / count;
                        // Stronger chroma smoothing in shadows only, and only
                        // where at least two neighbours survived edge rejection.
                        // Natural with K off remains an exact passthrough.
                        value = yy < 64 && count >= 3 ? (value + 3 * average) / 4 :
                                                        (value + average) / 2;
                    }
                    if (style == PhotoStyle::Vivid)
                        value = value * 115 / 100;
                    out[c] = uint8_t(std::clamp(yy + value, 0, 255));
                }
                out[3] = p[3];
            }
        }
        return true;
    }

} // namespace camera_policy

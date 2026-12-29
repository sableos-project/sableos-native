// SPDX-License-Identifier: Apache-2.0
#pragma once

#include "CameraPolicy.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <span>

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
        for (int y = 0; y < size.height; ++y) {
            for (int x = 0; x < size.width; ++x) {
                const auto *p = source.data() + std::size_t(y) * sourceStride + std::size_t(x) * 4;
                auto *out     = result.data() + std::size_t(y) * resultStride + std::size_t(x) * 4;
                if (!noiseReduction && style == PhotoStyle::Natural) {
                    std::copy_n(p, 4, out);
                    continue;
                }
                const int yy = luma(p);
                int       sums[3]{int(p[0]) - yy, int(p[1]) - yy, int(p[2]) - yy};
                int       count = 1;
                if (noiseReduction) {
                    const int dx[]{-1, 1, 0, 0};
                    const int dy[]{0, 0, -1, 1};
                    for (int i = 0; i < 4; ++i) {
                        const int nx = x + dx[i], ny = y + dy[i];
                        if (nx < 0 || ny < 0 || nx >= size.width || ny >= size.height)
                            continue;
                        const auto *n =
                            source.data() + std::size_t(ny) * sourceStride + std::size_t(nx) * 4;
                        const int yn = luma(n);
                        if (std::abs(yn - yy) > 12)
                            continue;
                        bool near = true;
                        for (int c = 0; c < 3; ++c)
                            near = near && std::abs((int(n[c]) - yn) - (int(p[c]) - yy)) <= 24;
                        if (!near)
                            continue;
                        for (int c = 0; c < 3; ++c)
                            sums[c] += int(n[c]) - yn;
                        ++count;
                    }
                }
                for (int c = 0; c < 3; ++c) {
                    int chroma = int(p[c]) - yy;
                    if (noiseReduction)
                        chroma = (chroma + sums[c] / count) / 2;
                    if (style == PhotoStyle::Vivid)
                        chroma = chroma * 115 / 100;
                    out[c] = uint8_t(std::clamp(yy + chroma, 0, 255));
                }
                out[3] = p[3];
            }
        }
        return true;
    }

} // namespace camera_policy

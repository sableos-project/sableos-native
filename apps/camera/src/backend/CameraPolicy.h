// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <cstdint>
#include <string_view>

namespace camera_policy {

    enum class Backend {
        Generic,
        Q25,
        Titan2,
        Pixel7
    };
    enum class Sensor {
        Unqualified,
        S5KJN1,
        IMX111
    };
    enum class PhotoStyle {
        Natural,
        Vivid
    };

    struct Resolution {
        int width;
        int height;
    };

    constexpr bool containsCompatible(std::string_view compatible, std::string_view target) {
        // Device tree compatible is a list of NUL-terminated strings, not a
        // textual substring. Do not infer identity from the shared MT6789 SoC.
        while (!compatible.empty()) {
            const auto end = compatible.find('\0');
            if (end == std::string_view::npos)
                return false;
            if (compatible.substr(0, end) == target)
                return true;
            compatible.remove_prefix(end + 1);
        }
        return false;
    }

    constexpr Backend identifyBackend(std::string_view compatible) {
        if (containsCompatible(compatible, "zinwa,q25"))
            return Backend::Q25;
        if (containsCompatible(compatible, "unihertz,titan2"))
            return Backend::Titan2;
        if (containsCompatible(compatible, "google,panther"))
            return Backend::Pixel7;
        return Backend::Generic;
    }

    constexpr std::string_view backendName(Backend backend) {
        switch (backend) {
            case Backend::Q25: return "zinwa-q25";
            case Backend::Titan2: return "unihertz-titan2";
            case Backend::Pixel7: return "google-pixel7";
            default: return "generic";
        }
    }

    constexpr Sensor identifyQ25Sensor(Backend backend, std::string_view model, bool rear,
                                       bool front) {
        if (backend != Backend::Q25)
            return Sensor::Unqualified;
        if (rear && model == "s5kjn1")
            return Sensor::S5KJN1;
        if (front && model == "imx111")
            return Sensor::IMX111;
        return Sensor::Unqualified;
    }

    constexpr bool supportsPhotoProcessing(Sensor sensor) {
        return sensor == Sensor::S5KJN1 || sensor == Sensor::IMX111;
    }

    constexpr Resolution standardLimit(Sensor sensor) {
        // Only established binned/rear and full/front modes, never the unbinned
        // 50 MP mode (D02). Actual supported sizes also undergo libcamera validation.
        switch (sensor) {
            case Sensor::S5KJN1: return {4080, 3072};
            case Sensor::IMX111: return {3280, 2464};
            default: return {0, 0};
        }
    }

    constexpr bool standardPhotoSize(Sensor sensor, Resolution size) {
        const auto limit = standardLimit(sensor);
        return size.width > 0 && size.height > 0 && size.width <= limit.width &&
            size.height <= limit.height;
    }

    constexpr bool standardStillSize(Sensor sensor, Resolution size) {
        // Binned/full photo aspect; square is cropped from this image. Permit
        // sensor alignment (the 4080x3072 mode is slightly narrower than 4:3).
        if (!standardPhotoSize(sensor, size))
            return false;
        const auto delta = 3 * size.width - 4 * size.height;
        return 20 * (delta < 0 ? -delta : delta) <= 4 * size.height;
    }

    constexpr PhotoStyle photoStyle(int value) {
        return value == int(PhotoStyle::Vivid) ? PhotoStyle::Vivid : PhotoStyle::Natural;
    }

    constexpr bool processPhoto(Sensor sensor, PhotoStyle style, bool noiseReduction) {
        return supportsPhotoProcessing(sensor) && (style == PhotoStyle::Vivid || noiseReduction);
    }

} // namespace camera_policy

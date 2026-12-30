// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <cstdint>
#include <cmath>
#include <algorithm>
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

    enum class VideoFormat {
        Auto,
        Landscape,
        Portrait
    };

    constexpr VideoFormat videoFormat(Backend backend, int requested) {
        if (backend == Backend::Q25) {
            if (requested == int(VideoFormat::Landscape))
                return VideoFormat::Landscape;
            if (requested == int(VideoFormat::Portrait))
                return VideoFormat::Portrait;
        }
        return VideoFormat::Auto;
    }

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

    // Q25 metadata may lag the trigger request, and Idle is not a terminal
    // focus outcome. A scan followed by a terminal state, or a terminal
    // after three completions, is accepted; the controller bounds the wait.
    constexpr bool focusComplete(bool terminal, bool sawScan, int frames) {
        return terminal && (sawScan || frames >= 3);
    }

    inline bool stableChannels(double exposure, double previousExposure, bool hasGains, double red,
                               double blue, double previousRed, double previousBlue,
                               double tolerance) {
        const auto near = [tolerance](double a, double b) {
            return std::isfinite(a) && std::isfinite(b) &&
                std::abs(a - b) <= tolerance * std::max(std::abs(a), std::abs(b));
        };
        const bool ae = std::isfinite(exposure) && exposure > 0;
        const bool awb =
            hasGains && std::isfinite(red) && std::isfinite(blue) && red > 0 && blue > 0;
        return (ae || awb) && (!ae || near(exposure, previousExposure)) &&
            (!awb || (near(red, previousRed) && near(blue, previousBlue)));
    }

    struct PhotoCrop {
        int x;
        int y;
        int width;
        int height;
    };

    // Crop in sensor coordinates; the MP4 display rotation is applied afterwards.
    // Preserve the exact selected aspect and even dimensions for H.264.
    constexpr PhotoCrop videoCrop(Resolution size, int rotation, VideoFormat format) {
        if (size.width <= 0 || size.height <= 0 || rotation % 90 != 0)
            return {};
        if (format == VideoFormat::Auto) {
            const int width  = size.width & ~1;
            const int height = size.height & ~1;
            return {(size.width - width) / 2, (size.height - height) / 2, width, height};
        }
        const bool sideways = rotation % 180 != 0;
        const bool wide     = (format == VideoFormat::Landscape) != sideways;
        const int  rw       = wide ? 16 : 9;
        const int  rh       = wide ? 9 : 16;
        const int  scale    = std::min(size.width / rw, size.height / rh) & ~1;
        const int  width    = rw * scale;
        const int  height   = rh * scale;
        return {(size.width - width) / 2, (size.height - height) / 2, width, height};
    }

    inline PhotoCrop videoZoomCrop(PhotoCrop crop, double zoom) {
        if (crop.width <= 0 || crop.height <= 0 || !std::isfinite(zoom) || zoom <= 1)
            return crop;
        const int width  = std::max(1, int(crop.width / zoom));
        const int height = std::max(1, int(crop.height / zoom));
        return {crop.x + (crop.width - width) / 2, crop.y + (crop.height - height) / 2, width,
                height};
    }

    // Same MCU alignment and central framing as D01's encoder. Share it
    // across the early processing crop and the JPEG path.
    inline PhotoCrop jpegCrop(Resolution size, bool square, double zoom) {
        if (size.width <= 0 || size.height <= 0 || !std::isfinite(zoom) || zoom < 1)
            return {};
        const int side   = int(std::min(size.width, size.height) / zoom) & ~15;
        const int width  = square ? side : int(size.width / zoom) & ~15;
        const int height = square ? side : int(size.height / zoom) & ~15;
        return {(size.width - width) / 2, (size.height - height) / 2, width, height};
    }

    constexpr PhotoStyle photoStyle(int value) {
        return value == int(PhotoStyle::Vivid) ? PhotoStyle::Vivid : PhotoStyle::Natural;
    }

    constexpr bool processPhoto(Sensor sensor, PhotoStyle style, bool noiseReduction) {
        return supportsPhotoProcessing(sensor) && (style == PhotoStyle::Vivid || noiseReduction);
    }

} // namespace camera_policy

// SPDX-License-Identifier: Apache-2.0
#include "../../src/backend/CameraPolicy.h"
#include "../../src/backend/Q25PhotoProcessing.h"
#include "../../src/backend/QrPayload.h"

#include <array>
#include <cstdlib>
#include <iostream>
#include <limits>
#include <string_view>
#include <vector>

using namespace camera_policy;
using namespace std::string_view_literals;

#define CHECK(expression)                                                                          \
    do {                                                                                           \
        if (!(expression)) {                                                                       \
            std::cerr << "FAIL line " << __LINE__ << ": " << #expression << '\n';                  \
            return EXIT_FAILURE;                                                                   \
        }                                                                                          \
    } while (false)

int main() {
    CHECK(identifyBackend("mediatek,mt6789\0zinwa,q25\0"sv) == Backend::Q25);
    CHECK(identifyBackend("zinwa,q25\0mediatek,mt6789\0"sv) == Backend::Q25);
    CHECK(identifyBackend("zinwa,q250\0"sv) == Backend::Generic);
    CHECK(identifyBackend("zinwa,q25"sv) == Backend::Generic);
    CHECK(identifyBackend("mediatek,mt6789\0"sv) == Backend::Generic);
    CHECK(identifyBackend("unihertz,titan2\0"sv) == Backend::Titan2);
    CHECK(identifyBackend("google,panther\0"sv) == Backend::Pixel7);
    CHECK(identifyBackend(""sv) == Backend::Generic);
    CHECK(backendName(Backend::Q25) == "zinwa-q25");
    CHECK(backendName(Backend::Titan2) == "unihertz-titan2");
    CHECK(backendName(Backend::Pixel7) == "google-pixel7");
    CHECK(backendName(Backend::Generic) == "generic");
    CHECK(identifyQ25Sensor(Backend::Q25, "s5kjn1", true, false) == Sensor::S5KJN1);
    CHECK(identifyQ25Sensor(Backend::Q25, "imx111", false, true) == Sensor::IMX111);
    CHECK(identifyQ25Sensor(Backend::Q25, "s5kjn1", false, true) == Sensor::Unqualified);
    CHECK(identifyQ25Sensor(Backend::Q25, "imx111", true, false) == Sensor::Unqualified);
    CHECK(identifyQ25Sensor(Backend::Q25, "unknown", true, false) == Sensor::Unqualified);
    for (auto backend : {Backend::Generic, Backend::Titan2, Backend::Pixel7})
        CHECK(identifyQ25Sensor(backend, "s5kjn1", true, false) == Sensor::Unqualified);
    CHECK(standardStillSize(Sensor::S5KJN1, {4080, 3072}));
    CHECK(standardStillSize(Sensor::IMX111, {3280, 2464}));
    CHECK(!standardStillSize(Sensor::S5KJN1, {8160, 6144}));
    CHECK(!standardStillSize(Sensor::S5KJN1, {1920, 1080}));
    CHECK(!standardStillSize(Sensor::IMX111, {4080, 3072}));
    CHECK(!standardStillSize(Sensor::IMX111, {0, 0}));
    CHECK(!standardStillSize(Sensor::Unqualified, {640, 480}));
    CHECK(videoFormat(Backend::Q25, 1) == VideoFormat::Landscape);
    CHECK(videoFormat(Backend::Q25, 2) == VideoFormat::Portrait);
    CHECK(videoFormat(Backend::Q25, -1) == VideoFormat::Auto);
    for (auto backend : {Backend::Generic, Backend::Titan2, Backend::Pixel7}) {
        CHECK(videoFormat(backend, 1) == VideoFormat::Auto);
        CHECK(videoFormat(backend, 2) == VideoFormat::Auto);
    }
    for (int turn : {0, 90, 180, 270}) {
        for (auto mode : {VideoFormat::Landscape, VideoFormat::Portrait, VideoFormat::Auto}) {
            const auto crop = videoCrop({1280, 720}, turn, mode);
            CHECK(crop.width > 0 && crop.height > 0);
            CHECK(crop.width % 2 == 0 && crop.height % 2 == 0);
            CHECK(crop.x >= 0 && crop.y >= 0 && crop.x + crop.width <= 1280 &&
                  crop.y + crop.height <= 720);
            CHECK(2 * crop.x + crop.width == 1280 && 2 * crop.y + crop.height == 720);
            const int displayedWidth  = turn % 180 == 0 ? crop.width : crop.height;
            const int displayedHeight = turn % 180 == 0 ? crop.height : crop.width;
            if (mode == VideoFormat::Landscape)
                CHECK(displayedWidth * 9 == displayedHeight * 16);
            else if (mode == VideoFormat::Portrait)
                CHECK(displayedWidth * 16 == displayedHeight * 9);
            else
                CHECK(crop.width == 1280 && crop.height == 720);
        }
    }
    const auto uprightLandscape = videoCrop({1280, 720}, 90, VideoFormat::Landscape);
    CHECK(uprightLandscape.width == 396 && uprightLandscape.height == 704);
    const auto zoomedVideo = videoZoomCrop(uprightLandscape, 2);
    CHECK(zoomedVideo.width == 198 && zoomedVideo.height == 352);
    CHECK(zoomedVideo.x >= uprightLandscape.x && zoomedVideo.y >= uprightLandscape.y);
    CHECK(videoZoomCrop(uprightLandscape, std::numeric_limits<double>::infinity()).width ==
          uprightLandscape.width);
    CHECK(videoCrop({0, 720}, 90, VideoFormat::Landscape).width == 0);
    CHECK(videoCrop({1280, 720}, 45, VideoFormat::Landscape).width == 0);
    const auto frontVideo = videoCrop({1280, 960}, 90, VideoFormat::Landscape);
    CHECK(frontVideo.width == 540 && frontVideo.height == 960);
    CHECK(photoStyle(-1) == PhotoStyle::Natural);
    CHECK(photoStyle(1) == PhotoStyle::Vivid);
    CHECK(!processPhoto(Sensor::S5KJN1, PhotoStyle::Natural, false));
    CHECK(processPhoto(Sensor::IMX111, PhotoStyle::Natural, true));
    CHECK(processPhoto(Sensor::S5KJN1, PhotoStyle::Vivid, false));
    CHECK(!processPhoto(Sensor::Unqualified, PhotoStyle::Vivid, true));

    // Padded 3x2 RGBX buffer: two neighbouring mild chroma variations,
    // black/white and a hard saturation edge.
    std::array<uint8_t, 32> input{120, 100, 100, 9, 108, 106, 100, 8, 255, 0, 0, 7, 99, 99, 99, 99,
                                  100, 100, 100, 6, 255, 255, 255, 5, 0,   0, 0, 4, 98, 98, 98, 98};
    std::array<uint8_t, 32> out{};
    out.fill(42);
    CHECK(processRgbx(Sensor::S5KJN1, PhotoStyle::Natural, false, input, 16, out, 16, {3, 2}));
    for (int y = 0; y < 2; ++y) {
        for (int x = 0; x < 12; ++x)
            CHECK(input[y * 16 + x] == out[y * 16 + x]);
        for (int x = 12; x < 16; ++x)
            CHECK(out[y * 16 + x] == 42);
    }
    CHECK(processRgbx(Sensor::IMX111, PhotoStyle::Vivid, false, input, 16, out, 16, {3, 2}));
    CHECK(out[0] - out[1] > input[0] - input[1]);
    CHECK(out[3] == 9);
    CHECK(out[16] == 100 && out[17] == 100 && out[18] == 100);
    CHECK(processRgbx(Sensor::S5KJN1, PhotoStyle::Natural, true, input, 16, out, 16, {3, 2}));
    CHECK(out[0] - out[1] < input[0] - input[1]);
    CHECK(out[8] == 255 && out[9] == 0 && out[10] == 0);
    CHECK(out[20] == 255 && out[24] == 0);
    CHECK(out[3] == 9 && out[19] == 6);
    CHECK(std::abs(luma(out.data()) - luma(input.data())) <= 2);
    CHECK(processRgbx(Sensor::IMX111, PhotoStyle::Vivid, true, input, 16, out, 16, {3, 2}));
    CHECK(!processRgbx(Sensor::Unqualified, PhotoStyle::Natural, true, input, 16, out, 16, {3, 2}));
    CHECK(!processRgbx(Sensor::IMX111, PhotoStyle::Natural, true, input, 11, out, 16, {3, 2}));
    CHECK(!processRgbx(Sensor::IMX111, PhotoStyle::Natural, true, input, 16, out, 11, {3, 2}));
    CHECK(!processRgbx(Sensor::IMX111, PhotoStyle::Natural, true, input, 16, input, 16, {3, 2}));
    CHECK(!validRgbx(3, 4, {1, 1}));
    CHECK(validRgbx(4, 4, {1, 1}));
    CHECK(!validRgbx(4, 4, {4081, 1}));
    CHECK(!validRgbx(4, 4, {0, 1}));
    CHECK(!validRgbx(32, std::numeric_limits<std::size_t>::max(), {3, 2}));
    CHECK(!focusComplete(false, true, 3));
    CHECK(!focusComplete(true, false, 2));
    CHECK(focusComplete(true, false, 3));
    CHECK(focusComplete(true, true, 1));
    CHECK(stableChannels(100, 101, false, 0, 0, 0, 0, 0.04));
    CHECK(stableChannels(0, 0, true, 1, 2, 1.01, 2.02, 0.04));
    CHECK(!stableChannels(100, 50, false, 0, 0, 0, 0, 0.04));
    CHECK(!stableChannels(0, 0, true, 1, 2, 1, 1, 0.04));
    CHECK(!stableChannels(0, 0, false, 0, 0, 0, 0, 0.04));
    CHECK(!stableChannels(std::numeric_limits<double>::quiet_NaN(), 100, false, 0, 0, 0, 0, 0.04));
    const auto rearCrop = jpegCrop({4076, 3072}, false, 1);
    CHECK(rearCrop.width == 4064 && rearCrop.height == 3072 && rearCrop.x == 6);
    const auto squareCrop = jpegCrop({4076, 3072}, true, 1);
    CHECK(squareCrop.width == 3072 && squareCrop.height == 3072 && squareCrop.x == 502);
    const auto frontCrop = jpegCrop({3276, 2464}, false, 1);
    CHECK(frontCrop.width == 3264 && frontCrop.height == 2464);
    const auto zoomCrop = jpegCrop({4076, 3072}, true, 2);
    CHECK(zoomCrop.width == 1536 && zoomCrop.height == 1536);
    CHECK(jpegCrop({0, 100}, false, 1).width == 0);
    CHECK(jpegCrop({100, 100}, false, std::numeric_limits<double>::infinity()).width == 0);
    CHECK(jpegCrop({100, 100}, false, 0).width == 0);
    CHECK(wifiQr("WIFI:T:WPA;S:Test;P:example;;"));
    CHECK(wifiQr("wifi:S:Test;;"));
    CHECK(contactQr("BEGIN:VCARD\nFN:Test\nEND:VCARD"));
    CHECK(!contactQr("XBEGIN:VCARD"));
    CHECK(webQrCandidate("HTTPS://example.org/path"));
    CHECK(webQrCandidate("http://example.org"));
    CHECK(!webQrCandidate("file:///etc/passwd"));
    CHECK(!webQrCandidate("javascript:alert(1)"));
    CHECK(!webQrCandidate("https://example.org\nother"));
    CHECK(!webQrCandidate("https://example.org\\other"));
    CHECK(!boundedQr("test\0other"sv));
    CHECK(!boundedQr(""));
    CHECK(!boundedQr(std::string(4097, 'x')));
    CHECK(boundedQr(std::string(4096, 'x')));

    // Repeated rows cross both the rolling cache boundary and edge rejection.
    const Resolution     tiny{7, 5};
    const std::size_t    stride = 32;
    std::vector<uint8_t> dark(stride * tiny.height, 123);
    std::vector<uint8_t> filtered(dark.size(), 99);
    for (int y = 0; y < tiny.height; ++y) {
        for (int x = 0; x < tiny.width; ++x) {
            auto *pixel = dark.data() + y * stride + x * 4;
            pixel[0]    = 32 + (x % 2) * 10;
            pixel[1]    = 35;
            pixel[2]    = 35;
            pixel[3]    = uint8_t(y + 1);
        }
    }
    CHECK(processRgbx(Sensor::S5KJN1, PhotoStyle::Natural, true, dark, stride, filtered, stride,
                      tiny));
    for (int y = 0; y < tiny.height; ++y) {
        for (int x = 0; x < tiny.width; ++x) {
            const auto i = y * stride + x * 4;
            CHECK(std::abs(luma(dark.data() + i) - luma(filtered.data() + i)) <= 2);
            CHECK(filtered[i + 3] == dark[i + 3]);
        }
        CHECK(filtered[y * stride + 31] == 99);
    }
    CHECK(std::abs(int(filtered[4]) - int(filtered[0])) < 10);

    std::cout << "PASS: backend identity, sensor isolation, still/video modes, RGBX processing and "
                 "bounds\n";
    return EXIT_SUCCESS;
}

// SPDX-License-Identifier: Apache-2.0
#include "../../src/backend/CameraPolicy.h"
#include "../../src/backend/Q25PhotoProcessing.h"

#include <array>
#include <cstdlib>
#include <iostream>
#include <limits>
#include <string_view>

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
    std::cout
        << "PASS: backend identity, sensor isolation, still modes, RGBX processing and bounds\n";
    return EXIT_SUCCESS;
}

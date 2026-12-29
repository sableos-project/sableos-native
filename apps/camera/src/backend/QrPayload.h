// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <cstddef>
#include <string_view>

namespace camera_policy {

    constexpr std::size_t maxQrBytes = 4096;

    constexpr bool        startsWithAscii(std::string_view value, std::string_view prefix) {
        if (value.size() < prefix.size())
            return false;
        for (std::size_t i = 0; i < prefix.size(); ++i) {
            char c = value[i];
            if (c >= 'A' && c <= 'Z')
                c = char(c + ('a' - 'A'));
            if (c != prefix[i])
                return false;
        }
        return true;
    }

    constexpr bool boundedQr(std::string_view value) {
        return !value.empty() && value.size() <= maxQrBytes &&
            value.find('\0') == std::string_view::npos;
    }

    constexpr bool wifiQr(std::string_view value) {
        return boundedQr(value) && startsWithAscii(value, "wifi:");
    }

    constexpr bool contactQr(std::string_view value) {
        return boundedQr(value) && startsWithAscii(value, "begin:vcard");
    }

    // Only candidates: the application must additionally validate the parsed
    // URL, a real host, no credentials and no controls before enabling Open.
    constexpr bool webQrCandidate(std::string_view value) {
        if (!boundedQr(value) ||
            !(startsWithAscii(value, "https://") || startsWithAscii(value, "http://")))
            return false;
        for (unsigned char c : value) {
            if (c <= 32 || c == 127 || c == '\\')
                return false;
        }
        return true;
    }

} // namespace camera_policy

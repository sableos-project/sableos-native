// sable-face-frames: the front camera's pictures for face unlock, on standard
// output until that closes. Before each picture stands a line with its width
// and height; then come its pixels, upright, a byte each of red, green and blue.
//
// SPDX-License-Identifier: Apache-2.0
#include <algorithm>
#include <condition_variable>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include <linux/dma-buf.h>
#include <signal.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

#include <libcamera/camera.h>
#include <libcamera/camera_manager.h>
#include <libcamera/control_ids.h>
#include <libcamera/formats.h>
#include <libcamera/framebuffer_allocator.h>
#include <libcamera/property_ids.h>
#include <libcamera/request.h>
#include <libcamera/stream.h>

using namespace libcamera;

namespace {

    // The longer side of what is given out.
    constexpr unsigned      kLongest = 480;
    constexpr Size          kWanted{1280, 960};

    std::mutex              g_lock;
    std::condition_variable g_ready;
    std::deque<Request *>   g_done;

    void                    completed(Request *request) {
        if (request->status() == Request::RequestCancelled)
            return;
        const std::lock_guard<std::mutex> locked(g_lock);
        g_done.push_back(request);
        g_ready.notify_one();
    }

    [[noreturn]] void fail(const char *what) {
        fprintf(stderr, "sable-face-frames: %s\n", what);
        _exit(1);
    }

    void sync(int fd, bool start) {
        dma_buf_sync of{__u64((start ? DMA_BUF_SYNC_START : DMA_BUF_SYNC_END) | DMA_BUF_SYNC_READ)};
        ioctl(fd, DMA_BUF_IOCTL_SYNC, &of);
    }

    int degreesOf(Orientation orientation) {
        switch (orientation) {
            case Orientation::Rotate90:
            case Orientation::Rotate90Mirror: return 90;
            case Orientation::Rotate180:
            case Orientation::Rotate180Mirror: return 180;
            case Orientation::Rotate270:
            case Orientation::Rotate270Mirror: return 270;
            default: return 0;
        }
    }

    std::shared_ptr<Camera> frontOf(const CameraManager &manager) {
        for (const std::shared_ptr<Camera> &camera : manager.cameras()) {
            const auto location = camera->properties().get(properties::Location);
            if (location && *location == properties::LocationFront)
                return camera;
        }
        return nullptr;
    }

    uint8_t clamped(int value) {
        return uint8_t(std::clamp(value, 0, 255));
    }

    // One picture of a camera, made smaller by averaging step by step blocks and
    // turned upright.
    class Shrinker {
      public:
        Shrinker(const StreamConfiguration &stream, int degrees)
            : m_nv12(stream.pixelFormat == formats::NV12)
            , m_stride(stream.stride)
            , m_lines(stream.size.height)
            , m_degrees(degrees) {
            m_step = std::max(
                1U, (std::max(stream.size.width, stream.size.height) + kLongest - 1) / kLongest);
            m_across = stream.size.width / m_step;
            m_down   = stream.size.height / m_step;
        }
        unsigned width() const {
            return m_degrees % 180 ? m_down : m_across;
        }
        unsigned height() const {
            return m_degrees % 180 ? m_across : m_down;
        }

        void shrink(const uint8_t *from, std::vector<uint8_t> &to) const {
            to.resize(size_t(m_across) * m_down * 3);
            for (unsigned y = 0; y < m_down; ++y) {
                for (unsigned x = 0; x < m_across; ++x) {
                    uint8_t *pixel = to.data() + 3 * place(x, y);
                    if (m_nv12)
                        fromNv12(from, x * m_step, y * m_step, pixel);
                    else
                        fromRgbx(from, x * m_step, y * m_step, pixel);
                }
            }
        }

      private:
        size_t place(unsigned x, unsigned y) const {
            switch (m_degrees) {
                case 90: return size_t(x) * m_down + (m_down - 1 - y);
                case 180: return size_t(m_down - 1 - y) * m_across + (m_across - 1 - x);
                case 270: return size_t(m_across - 1 - x) * m_down + y;
                default: return size_t(y) * m_across + x;
            }
        }

        void fromRgbx(const uint8_t *from, unsigned x, unsigned y, uint8_t *pixel) const {
            unsigned sums[3] = {};
            for (unsigned j = 0; j < m_step; ++j) {
                const uint8_t *row = from + size_t(y + j) * m_stride + size_t(x) * 4;
                for (unsigned i = 0; i < m_step; ++i, row += 4) {
                    for (int c = 0; c < 3; ++c)
                        sums[c] += row[c];
                }
            }
            for (int c = 0; c < 3; ++c)
                pixel[c] = uint8_t(sums[c] / (m_step * m_step));
        }

        // BT.601, full range, as the Camera app takes it.
        void fromNv12(const uint8_t *from, unsigned x, unsigned y, uint8_t *pixel) const {
            unsigned sum = 0;
            for (unsigned j = 0; j < m_step; ++j) {
                const uint8_t *row = from + size_t(y + j) * m_stride + x;
                for (unsigned i = 0; i < m_step; ++i)
                    sum += row[i];
            }
            const int      light = int(sum / (m_step * m_step)) << 10;
            const uint8_t *chroma =
                from + size_t(m_stride) * m_lines + size_t(y / 2) * m_stride + (x & ~1U);
            const int u = chroma[0] - 128, v = chroma[1] - 128;
            pixel[0] = clamped((light + 1436 * v) >> 10);
            pixel[1] = clamped((light - 352 * u - 731 * v) >> 10);
            pixel[2] = clamped((light + 1815 * u) >> 10);
        }

        bool     m_nv12;
        unsigned m_stride, m_lines;
        int      m_degrees;
        unsigned m_step, m_across, m_down;
    };

    bool put(const void *data, size_t length) {
        const auto *at = static_cast<const uint8_t *>(data);
        while (length > 0) {
            const ssize_t n = write(STDOUT_FILENO, at, length);
            if (n <= 0)
                return false;
            at += n;
            length -= size_t(n);
        }
        return true;
    }

} // namespace

int main() {
    signal(SIGPIPE, SIG_IGN);
    CameraManager manager;
    if (manager.start() < 0)
        fail("libcamera does not start");
    const std::shared_ptr<Camera> camera = frontOf(manager);
    if (!camera)
        fail("no front camera");
    if (camera->acquire() < 0)
        fail("the camera is in use");
    const std::unique_ptr<CameraConfiguration> config =
        camera->generateConfiguration({StreamRole::Viewfinder});
    if (!config || config->empty())
        fail("the camera has no pictures to show");
    StreamConfiguration &stream = config->at(0);
    stream.pixelFormat          = formats::XBGR8888;
    stream.size                 = kWanted;
    if (config->validate() == CameraConfiguration::Invalid ||
        (stream.pixelFormat != formats::XBGR8888 && stream.pixelFormat != formats::NV12) ||
        camera->configure(config.get()) < 0)
        fail("the camera does not take the settings");

    FrameBufferAllocator allocator(camera);
    if (allocator.allocate(stream.stream()) < 0)
        fail("no memory for the pictures");
    std::map<const FrameBuffer *, const uint8_t *> pictures;
    std::vector<std::unique_ptr<Request>>          requests;
    for (const std::unique_ptr<FrameBuffer> &buffer : allocator.buffers(stream.stream())) {
        const FrameBuffer::Plane &first = buffer->planes().front(), &last = buffer->planes().back();
        void                     *data =
            mmap(nullptr, last.offset + last.length, PROT_READ, MAP_SHARED, first.fd.get(), 0);
        if (data == MAP_FAILED)
            fail("the pictures cannot be read");
        pictures[buffer.get()]           = static_cast<const uint8_t *>(data) + first.offset;
        std::unique_ptr<Request> request = camera->createRequest();
        request->addBuffer(stream.stream(), buffer.get());
        requests.push_back(std::move(request));
    }
    camera->requestCompleted.connect(completed);
    if (camera->start() < 0)
        fail("the camera does not start");
    for (const std::unique_ptr<Request> &request : requests)
        camera->queueRequest(request.get());

    const Shrinker    shrinker(stream, degreesOf(config->orientation));
    const std::string heading =
        std::to_string(shrinker.width()) + " " + std::to_string(shrinker.height()) + "\n";
    std::vector<uint8_t> picture;
    for (bool wanted = true; wanted;) {
        std::deque<Request *> done;
        {
            std::unique_lock<std::mutex> locked(g_lock);
            if (!g_ready.wait_for(locked, std::chrono::seconds(4), [] { return !g_done.empty(); }))
                fail("no pictures from the camera");
            done.swap(g_done);
        }
        // Only the newest: who reads them takes longer than the camera.
        Request           *newest = done.back();
        const FrameBuffer *buffer = newest->buffers().begin()->second;
        if (buffer->metadata().status == FrameMetadata::FrameSuccess) {
            const int fd = buffer->planes().front().fd.get();
            sync(fd, true);
            shrinker.shrink(pictures.at(buffer), picture);
            sync(fd, false);
            wanted = put(heading.data(), heading.size()) && put(picture.data(), picture.size());
        }
        for (Request *request : done) {
            request->reuse(Request::ReuseBuffers);
            camera->queueRequest(request);
        }
    }
    camera->stop();
    requests.clear();
    allocator.free(stream.stream());
    camera->release();
    return 0;
}

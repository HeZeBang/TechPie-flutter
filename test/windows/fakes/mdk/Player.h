#pragma once

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <functional>
#include <mutex>
#include <vector>

namespace mdk {

constexpr double TimestampEOS = -1e30;

enum class State { Paused, Playing };
enum class SeekFlag : int64_t { FromStart = 1, Frame = 2, KeyFrame = 4 };

class VideoFrame {
public:
    explicit VideoFrame(double seconds) : seconds_(seconds) {}
    explicit operator bool() const { return true; }
    int width() const { return 640; }
    int height() const { return 360; }
    double timestamp() const { return seconds_; }

private:
    double seconds_;
};

struct MediaInfo {
    int64_t start_time = 0;
};

class Player {
public:
    explicit Player(int64_t start = 0) { media_.start_time = start; }

    template<class Frame>
    Player& onFrame(const std::function<int(Frame&, int)>& callback) {
        std::lock_guard<std::mutex> lock(mutex_);
        callback_ = callback;
        return *this;
    }

    const MediaInfo& mediaInfo() const { return media_; }
    // Installed before preview construction. MDK can block or call back
    // synchronously while a renderer is acquiring or releasing a frame.
    std::function<void()> beforeState;
    std::function<void(double)> onEnqueue;
    State state() const {
        if (beforeState) beforeState();
        std::lock_guard<std::mutex> lock(mutex_);
        ++stateChecks_;
        changed_.notify_all();
        return state_.load();
    }
    void setState(State state) { state_.store(state); }

    void emitFrame(double seconds) {
        std::function<int(VideoFrame&, int)> callback;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            callback = callback_;
        }
        if (callback) {
            VideoFrame frame(seconds);
            callback(frame, 0);
        }
    }

    void enqueue(const VideoFrame& frame) {
        if (onEnqueue) onEnqueue(frame.timestamp());
        std::lock_guard<std::mutex> lock(mutex_);
        frames_.push_back(frame.timestamp());
        changed_.notify_all();
    }

    bool waitForFrames(size_t count, std::chrono::milliseconds timeout) {
        std::unique_lock<std::mutex> lock(mutex_);
        return changed_.wait_for(lock, timeout, [&] { return frames_.size() >= count; });
    }

    bool waitForStateCheck(std::chrono::milliseconds timeout) {
        std::unique_lock<std::mutex> lock(mutex_);
        return changed_.wait_for(lock, timeout, [&] { return stateChecks_ > 0; });
    }

    std::vector<double> frames() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return frames_;
    }

private:
    MediaInfo media_;
    std::atomic<State> state_{State::Paused};
    mutable std::mutex mutex_;
    mutable std::condition_variable changed_;
    mutable int stateChecks_ = 0;
    std::function<int(VideoFrame&, int)> callback_;
    std::vector<double> frames_;
};

}  // namespace mdk

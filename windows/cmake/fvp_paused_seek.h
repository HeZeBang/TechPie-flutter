#pragma once

#include <mdk/Player.h>

#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <functional>
#include <limits>
#include <map>
#include <memory>
#include <mutex>
#include <thread>

// MDK can decode a paused seek frame without delivering it to the renderer.
// Retain the frame until MDK reports the seek result, then enqueue it once.
class FvpPausedSeekPreview {
    struct Seek {
        int64_t result = -1;
        int64_t frameTime = -1;
        std::shared_ptr<mdk::VideoFrame> frame;
    };

    struct State {
        std::mutex mutex;
        std::condition_variable changed;
        uint64_t generation = 0;
        uint64_t textureGeneration = 0;
        bool textureReady = false;
        bool closing = false;
        // Requests can overlap. Only a successful result supersedes older
        // requests; MDK may reject a new seek while the previous one runs.
        std::map<uint64_t, Seek> seeks;
    };

public:
    explicit FvpPausedSeekPreview(mdk::Player& player)
        : player_(player), state_(std::make_shared<State>()) {
        const std::weak_ptr<State> weak = state_;
        player_.onFrame<mdk::VideoFrame>([weak](mdk::VideoFrame& frame, int) {
            if (!frame || frame.width() <= 0 || frame.height() <= 0) return 0;
            const double seconds = frame.timestamp();
            if (seconds == mdk::TimestampEOS || !std::isfinite(seconds)) return 0;
            const auto state = weak.lock();
            if (!state) return 0;
            std::lock_guard<std::mutex> lock(state->mutex);
            if (state->seeks.empty() || state->closing || !state->textureReady) return 0;
            const double milliseconds = seconds * 1000.0;
            if (!std::isfinite(milliseconds) || milliseconds < 0 ||
                milliseconds >= static_cast<double>((std::numeric_limits<int64_t>::max)())) {
                return 0;
            }
            const int64_t time = static_cast<int64_t>(std::llround(milliseconds));
            std::shared_ptr<mdk::VideoFrame> decoded;
            for (auto& entry : state->seeks) {
                auto& seek = entry.second;
                if (seek.result >= 0 && !matches(time, seek.result)) continue;
                if (!decoded) decoded = std::make_shared<mdk::VideoFrame>(frame);
                seek.frame = decoded;
                seek.frameTime = time;
            }
            state->changed.notify_one();
            return 0;
        });
        worker_ = std::thread([this] { run(); });
    }

    FvpPausedSeekPreview(const FvpPausedSeekPreview&) = delete;
    FvpPausedSeekPreview& operator=(const FvpPausedSeekPreview&) = delete;

    ~FvpPausedSeekPreview() { close(); }

    void setTextureReady(bool ready, uint64_t generation) {
        std::lock_guard<std::mutex> lock(state_->mutex);
        if (state_->closing || generation < state_->textureGeneration) return;
        if (!ready || generation != state_->textureGeneration) state_->seeks.clear();
        state_->textureGeneration = generation;
        state_->textureReady = ready;
    }

    std::function<void(int64_t)> begin(int64_t target, int64_t flags) {
        std::lock_guard<std::mutex> lock(state_->mutex);
        const auto fromStart = static_cast<int64_t>(mdk::SeekFlag::FromStart);
        const auto byFrame = static_cast<int64_t>(mdk::SeekFlag::Frame);
        const auto keyFrame = static_cast<int64_t>(mdk::SeekFlag::KeyFrame);
        if (state_->closing || !state_->textureReady || target < 0 ||
            !(flags & fromStart) || (flags & (byFrame | keyFrame))) {
            state_->seeks.clear();
            return {};
        }
        const uint64_t generation = ++state_->generation;
        state_->seeks.emplace(generation, Seek{});
        const std::weak_ptr<State> weak = state_;
        return [weak, generation](int64_t result) {
            const auto state = weak.lock();
            if (!state) return;
            std::lock_guard<std::mutex> lock(state->mutex);
            const auto found = state->seeks.find(generation);
            if (found == state->seeks.end() || found->second.result >= 0) return;
            if (result < 0) {
                state->seeks.erase(found);
            } else {
                state->seeks.erase(state->seeks.begin(), found);
                auto& seek = found->second;
                seek.result = result;
                if (seek.frame && !matches(seek.frameTime, result)) seek.frame.reset();
            }
            state->changed.notify_one();
        };
    }

    void close() {
        {
            std::lock_guard<std::mutex> lock(state_->mutex);
            if (state_->closing) return;
            state_->closing = true;
            state_->seeks.clear();
        }
        state_->changed.notify_one();
        player_.onFrame<mdk::VideoFrame>(nullptr);
        if (worker_.joinable()) worker_.join();
    }

private:
    static uint64_t distance(int64_t a, int64_t b) {
        return a >= b ? static_cast<uint64_t>(a) - static_cast<uint64_t>(b)
                      : static_cast<uint64_t>(b) - static_cast<uint64_t>(a);
    }

    static bool matches(int64_t frameTime, int64_t result) {
        // MDK reports the absolute frame PTS, not position() relative to media start.
        return distance(frameTime, result) <= 1;
    }

    bool readyLocked() const {
        if (state_->seeks.empty()) return false;
        const auto& latest = state_->seeks.rbegin()->second;
        return latest.result >= 0 && latest.frame;
    }

    void run() {
        std::unique_lock<std::mutex> lock(state_->mutex);
        for (;;) {
            state_->changed.wait(lock, [this] { return state_->closing || readyLocked(); });
            if (state_->closing) return;
            // This worker is the only submitter. MDK can synchronously invoke
            // render and frame callbacks from either call below. Never make
            // the platform thread or those callbacks wait on a submission.
            const auto request = state_->seeks.rbegin()->first;
            const auto texture = state_->textureGeneration;
            lock.unlock();
            const bool paused = player_.state() == mdk::State::Paused;
            lock.lock();
            if (state_->closing) return;
            if (texture != state_->textureGeneration || !readyLocked() ||
                request != state_->seeks.rbegin()->first) continue;
            auto frame = std::move(state_->seeks.rbegin()->second.frame);
            state_->seeks.clear();
            lock.unlock();
            if (paused) player_.enqueue(*frame);
            frame.reset();
            lock.lock();
        }
    }

    mdk::Player& player_;
    std::shared_ptr<State> state_;
    std::thread worker_;
};

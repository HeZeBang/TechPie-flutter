#pragma once

#include <mdk/Player.h>

#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <functional>
#include <limits>
#include <memory>
#include <mutex>
#include <thread>

// MDK can decode a paused seek frame without delivering it to the renderer.
// Retain the frame until MDK reports the seek result, then enqueue it once.
class FvpPausedSeekPreview {
    struct State {
        std::mutex mutex;
        std::condition_variable changed;
        uint64_t generation = 0;
        uint64_t textureGeneration = 0;
        int64_t result = -1;
        int64_t frameTime = -1;
        bool textureReady = false;
        bool active = false;
        bool complete = false;
        bool closing = false;
        std::unique_ptr<mdk::VideoFrame> frame;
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
            if (!state->active || state->closing || !state->textureReady) return 0;
            const double milliseconds = seconds * 1000.0;
            if (!std::isfinite(milliseconds) || milliseconds < 0 ||
                milliseconds >= static_cast<double>((std::numeric_limits<int64_t>::max)())) {
                return 0;
            }
            const int64_t time = static_cast<int64_t>(std::llround(milliseconds));
            if (state->complete && !matches(time, *state)) return 0;
            // An older seek can deliver a frame after a new seek starts. The
            // latest decoded frame can be farther from the requested time,
            // so match it against the actual result rather than proximity.
            state->frame = std::make_unique<mdk::VideoFrame>(frame);
            state->frameTime = time;
            state->changed.notify_one();
            return 0;
        });
        worker_ = std::thread([this] { run(); });
    }

    FvpPausedSeekPreview(const FvpPausedSeekPreview&) = delete;
    FvpPausedSeekPreview& operator=(const FvpPausedSeekPreview&) = delete;

    ~FvpPausedSeekPreview() { close(); }

    void setTextureReady(bool ready, uint64_t generation) {
        std::lock_guard<std::mutex> submitting(submitMutex_);
        std::lock_guard<std::mutex> lock(state_->mutex);
        if (state_->closing || generation < state_->textureGeneration) return;
        state_->textureGeneration = generation;
        state_->textureReady = ready;
        if (!ready) resetLocked();
    }

    std::function<void(int64_t)> begin(int64_t target, int64_t flags) {
        std::lock_guard<std::mutex> submitting(submitMutex_);
        std::lock_guard<std::mutex> lock(state_->mutex);
        resetLocked();
        const auto fromStart = static_cast<int64_t>(mdk::SeekFlag::FromStart);
        const auto byFrame = static_cast<int64_t>(mdk::SeekFlag::Frame);
        const auto keyFrame = static_cast<int64_t>(mdk::SeekFlag::KeyFrame);
        if (state_->closing || !state_->textureReady || target < 0 ||
            !(flags & fromStart) || (flags & (byFrame | keyFrame))) {
            return {};
        }
        state_->active = true;
        const uint64_t generation = state_->generation;
        const std::weak_ptr<State> weak = state_;
        return [weak, generation](int64_t result) {
            const auto state = weak.lock();
            if (!state) return;
            std::lock_guard<std::mutex> lock(state->mutex);
            if (state->closing || !state->active || state->generation != generation) return;
            if (result < 0) {
                state->active = false;
                state->frame.reset();
                return;
            }
            state->result = result;
            state->complete = true;
            if (state->frame && !matches(state->frameTime, *state)) {
                state->frame.reset();
            }
            state->changed.notify_one();
        };
    }

    void close() {
        {
            std::lock_guard<std::mutex> submitting(submitMutex_);
            std::lock_guard<std::mutex> lock(state_->mutex);
            if (state_->closing) return;
            state_->closing = true;
            resetLocked();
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

    static bool matches(int64_t frameTime, const State& state) {
        // MDK reports the absolute frame PTS, not position() relative to media start.
        return state.result >= 0 && distance(frameTime, state.result) <= 1;
    }

    void resetLocked() {
        ++state_->generation;
        state_->active = false;
        state_->complete = false;
        state_->result = -1;
        state_->frameTime = -1;
        state_->frame.reset();
    }

    void run() {
        std::unique_lock<std::mutex> lock(state_->mutex);
        for (;;) {
            state_->changed.wait(lock, [this] {
                return state_->closing ||
                       (state_->textureReady && state_->active && state_->complete &&
                        state_->frame && matches(state_->frameTime, *state_));
            });
            if (state_->closing) return;
            const uint64_t generation = state_->generation;
            lock.unlock();
            {
                std::lock_guard<std::mutex> submitting(submitMutex_);
                std::unique_ptr<mdk::VideoFrame> frame;
                {
                    std::lock_guard<std::mutex> stateLock(state_->mutex);
                    if (!state_->closing && state_->textureReady && state_->active &&
                        state_->generation == generation && state_->complete && state_->frame &&
                        matches(state_->frameTime, *state_)) {
                        frame = std::move(state_->frame);
                        state_->active = false;
                    }
                }
                if (frame && player_.state() == mdk::State::Paused) player_.enqueue(*frame);
            }
            lock.lock();
        }
    }

    mdk::Player& player_;
    std::shared_ptr<State> state_;
    std::mutex submitMutex_;
    std::thread worker_;
};

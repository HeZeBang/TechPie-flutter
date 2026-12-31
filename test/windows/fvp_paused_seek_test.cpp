// From a Visual C++ developer shell at the repository root:
// cl /EHsc /std:c++17 /W4 /WX /Itest/windows/fakes test/windows/fvp_paused_seek_test.cpp
// This exercises the production helper without a GPU or network connection.
#include "../../windows/cmake/fvp_paused_seek.h"

#include <chrono>
#include <cstdlib>
#include <future>
#include <iostream>

using namespace std::chrono_literals;

namespace {

constexpr int64_t fromStart = static_cast<int64_t>(mdk::SeekFlag::FromStart);

void require(bool condition, const char* message) {
    if (!condition) {
        std::cerr << message << std::endl;
        std::exit(1);
    }
}

void frameAfterTimestampGap() {
    mdk::Player player;
    FvpPausedSeekPreview preview(player);
    preview.setTextureReady(true, 1);
    const auto completed = preview.begin(8484, fromStart);
    require(static_cast<bool>(completed), "seek should have a completion handler");

    // A variable-rate stream can have no frames between 7.95 s and 10.05 s.
    // MDK reports 10.05 s as the successful result of a seek to 8.484 s.
    player.emitFrame(10.05);
    completed(10050);
    require(player.waitForFrames(1, 1s), "seek result after a timestamp gap was not displayed");
    require(player.frames().front() == 10.05, "wrong frame after timestamp gap");
}

void latestSeekWins() {
    mdk::Player player;
    FvpPausedSeekPreview preview(player);
    preview.setTextureReady(true, 1);
    const auto first = preview.begin(1000, fromStart);
    player.emitFrame(1.0);
    const auto second = preview.begin(8484, fromStart);
    player.emitFrame(10.05);
    first(1000);
    second(10050);
    require(player.waitForFrames(1, 1s), "latest seek frame was not displayed");
    const auto frames = player.frames();
    require(frames.size() == 1 && frames.front() == 10.05, "an outdated seek was displayed");
}

void cancelledFollowupKeepsAcceptedSeek() {
    mdk::Player player;
    FvpPausedSeekPreview preview(player);
    preview.setTextureReady(true, 1);
    const auto accepted = preview.begin(2000, fromStart);
    const auto cancelled = preview.begin(3000, fromStart);
    cancelled(-2);
    player.emitFrame(2.0);
    accepted(2000);
    require(player.waitForFrames(1, 1s), "a cancelled seek discarded the accepted preview");
    require(player.frames().front() == 2.0, "wrong frame after cancelled seek");
}

void rejectedFollowupRestoresPendingFrame() {
    mdk::Player player;
    FvpPausedSeekPreview preview(player);
    preview.setTextureReady(true, 1);
    const auto first = preview.begin(4000, fromStart);
    player.emitFrame(4.0);
    const auto second = preview.begin(5000, fromStart);
    first(4000);
    require(!player.waitForFrames(1, 100ms), "preview shown before newer seek settled");
    second(-2);
    require(player.waitForFrames(1, 1s), "accepted frame was not restored");
    require(player.frames().front() == 4.0, "wrong restored frame");
}

void laterFrameWinsEvenWhenOldFrameIsCloser() {
    mdk::Player player;
    FvpPausedSeekPreview preview(player);
    preview.setTextureReady(true, 1);
    const auto old = preview.begin(2200, fromStart);
    const auto current = preview.begin(2210, fromStart);
    player.emitFrame(2.2);
    old(2200);
    player.emitFrame(2.233333);
    current(2233);
    require(player.waitForFrames(1, 1s), "latest seek frame was discarded for an older frame");
    require(player.frames().front() == 2.233333, "an older seek frame was displayed");
}

void resultBeforeFrame() {
    mdk::Player player;
    FvpPausedSeekPreview preview(player);
    preview.setTextureReady(true, 1);
    const auto completed = preview.begin(6000, fromStart);
    completed(6000);
    player.emitFrame(5.95);
    require(!player.waitForFrames(1, 100ms), "frame did not match the seek result");
    player.emitFrame(6.0);
    require(player.waitForFrames(1, 1s), "frame arriving after seek result was not displayed");
    require(player.frames().front() == 6.0, "wrong frame after seek result");
}

void nonzeroMediaStart() {
    mdk::Player player(321186);
    FvpPausedSeekPreview preview(player);
    preview.setTextureReady(true, 1);
    const auto completed = preview.begin(8484, fromStart);
    player.emitFrame(329.7);
    completed(329700);
    require(player.waitForFrames(1, 1s), "absolute seek result did not match the video timestamp");
    require(player.frames().front() == 329.7, "wrong frame for media with a nonzero start");
}

void absoluteTimestampIsNotConfusedWithRelativePosition() {
    mdk::Player player(5000);
    FvpPausedSeekPreview preview(player);
    preview.setTextureReady(true, 1);
    const auto completed = preview.begin(5000, fromStart);
    completed(10000);
    // This frame's relative position is 10 s, but its absolute PTS is 15 s.
    player.emitFrame(15.0);
    require(!player.waitForFrames(1, 100ms), "relative position matched an absolute seek result");
    player.emitFrame(10.0);
    require(player.waitForFrames(1, 1s), "absolute seek result did not match the target frame");
    require(player.frames().front() == 10.0, "wrong frame for absolute seek result");
}

void failedSeekDoesNotDisplayFrame() {
    mdk::Player player;
    FvpPausedSeekPreview preview(player);
    preview.setTextureReady(true, 1);
    const auto completed = preview.begin(1000, fromStart);
    player.emitFrame(1.0);
    completed(-4);
    require(!player.waitForFrames(1, 100ms), "failed seek displayed a frame");
}

void pauseWhileSeekIsPending() {
    mdk::Player player;
    player.setState(mdk::State::Playing);
    FvpPausedSeekPreview preview(player);
    preview.setTextureReady(true, 1);
    const auto completed = preview.begin(1000, fromStart);
    player.emitFrame(1.0);
    player.setState(mdk::State::Paused);
    completed(1000);
    require(player.waitForFrames(1, 1s), "seek during the transition to paused was not displayed");
}

void playingSeekDoesNotEnqueuePreview() {
    mdk::Player player;
    player.setState(mdk::State::Playing);
    FvpPausedSeekPreview preview(player);
    preview.setTextureReady(true, 1);
    const auto completed = preview.begin(1000, fromStart);
    player.emitFrame(1.0);
    completed(1000);
    require(player.waitForStateCheck(1s), "playing seek preview was not processed");
    require(!player.waitForFrames(1, 100ms), "playing seek unexpectedly enqueued a paused preview");
}

void textureReleaseCancelsPendingFrame() {
    mdk::Player player;
    FvpPausedSeekPreview preview(player);
    preview.setTextureReady(true, 1);
    const auto old = preview.begin(1000, fromStart);
    player.emitFrame(1.0);
    preview.setTextureReady(false, 2);
    old(1000);
    require(!player.waitForFrames(1, 100ms), "released texture received an old frame");

    preview.setTextureReady(true, 3);
    const auto current = preview.begin(2000, fromStart);
    player.emitFrame(2.0);
    current(2000);
    require(player.waitForFrames(1, 1s), "new texture did not receive its frame");
    require(player.frames().front() == 2.0, "new texture received an old frame");
}

void blockedRendererDoesNotBlockAdmission() {
    mdk::Player player;
    std::promise<void> entered;
    std::promise<void> release;
    auto unblock = release.get_future().share();
    player.onEnqueue = [&](double time) {
        if (time != 1.0) return;
        entered.set_value();
        unblock.wait();
    };
    FvpPausedSeekPreview preview(player);
    preview.setTextureReady(true, 1);
    auto first = preview.begin(1000, fromStart);
    player.emitFrame(1);
    first(1000);
    require(entered.get_future().wait_for(1s) == std::future_status::ready, "enqueue not reached");
    auto next = std::async(std::launch::async, [&] {
        auto second = preview.begin(2000, fromStart);
        player.emitFrame(2);
        second(2000);
    });
    const bool responsive = next.wait_for(500ms) == std::future_status::ready;
    release.set_value();
    next.get();
    require(responsive, "window thread waited for enqueue");
    require(player.waitForFrames(2, 1s), "new seek did not replace the in-flight frame");
    require(player.frames().back() == 2, "renderer finished on the old frame");
}

void supersededFrameWhileCheckingState() {
    mdk::Player player;
    FvpPausedSeekPreview* current = nullptr;
    bool firstCheck = true;
    player.beforeState = [&] {
        if (!firstCheck) return;
        firstCheck = false;
        auto second = current->begin(2000, fromStart);
        player.emitFrame(2);
        second(2000);
    };
    FvpPausedSeekPreview preview(player);
    current = &preview;
    preview.setTextureReady(true, 1);
    auto first = preview.begin(1000, fromStart);
    player.emitFrame(1);
    first(1000);
    require(player.waitForFrames(1, 1s), "reentrant state check deadlocked");
    require(player.frames() == std::vector<double>{2}, "stale frame enqueued after a newer seek");
}

void closeDuringReentrantSubmission() {
    mdk::Player player;
    FvpPausedSeekPreview* current = nullptr;
    std::promise<void> entered;
    std::promise<void> release;
    auto unblock = release.get_future().share();
    player.onEnqueue = [&](double) {
        current->setTextureReady(false, 2);
        entered.set_value();
        unblock.wait();
    };
    FvpPausedSeekPreview preview(player);
    current = &preview;
    preview.setTextureReady(true, 1);
    auto first = preview.begin(1000, fromStart);
    player.emitFrame(1);
    first(1000);
    require(entered.get_future().wait_for(1s) == std::future_status::ready, "texture change deadlocked");
    auto closing = std::async(std::launch::async, [&] { preview.close(); });
    require(closing.wait_for(50ms) == std::future_status::timeout, "close lost worker ownership");
    release.set_value();
    require(closing.wait_for(1s) == std::future_status::ready, "close failed to drain");
    closing.get();
    preview.setTextureReady(true, 3);
    require(!preview.begin(2000, fromStart), "closed preview accepted work");
}

}  // namespace

int main() {
    blockedRendererDoesNotBlockAdmission();
    supersededFrameWhileCheckingState();
    closeDuringReentrantSubmission();
    frameAfterTimestampGap();
    latestSeekWins();
    cancelledFollowupKeepsAcceptedSeek();
    rejectedFollowupRestoresPendingFrame();
    laterFrameWinsEvenWhenOldFrameIsCloser();
    resultBeforeFrame();
    nonzeroMediaStart();
    absoluteTimestampIsNotConfusedWithRelativePosition();
    failedSeekDoesNotDisplayFrame();
    pauseWhileSeekIsPending();
    playingSeekDoesNotEnqueuePreview();
    textureReleaseCancelsPendingFrame();
    std::cout << "Paused seek preview tests passed" << std::endl;
}

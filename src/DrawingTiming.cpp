#include "DrawingTiming.h"

#include <algorithm>
#include <cmath>

static int firstFrameOfDrawing(int frame, int longestRepeat, const ClipInspector& clip) {
    int first = frame;
    while (frame - first < longestRepeat && clip.showSameDrawing(first - 1, frame)) --first;
    return first;
}

static int firstFrameOfNextDrawing(int frame, int longestRepeat, const ClipInspector& clip) {
    int next = frame + 1;
    while (next - frame <= longestRepeat && clip.showSameDrawing(frame, next)) ++next;
    return next;
}

DrawingPair locateDrawings(double position, int longestRepeat, const ClipInspector& clip) {
    const int frame = static_cast<int>(std::floor(position));
    const DrawingPair hold{frame, frame, 0};

    const int first = firstFrameOfDrawing(frame, longestRepeat, clip);
    const int second = firstFrameOfNextDrawing(frame, longestRepeat, clip);
    const bool isLongPause = second - first > longestRepeat;
    if (isLongPause || !clip.exists(second) || clip.areTooDifferent(frame, second)) return hold;

    return {first, second, static_cast<float>((position - first) / (second - first))};
}

static double clipStart(double firstAvailableFrame) {
    return std::max(firstAvailableFrame, 0.0);
}

double slowedPosition(double time, double firstAvailableFrame, double speed) {
    const double start = clipStart(firstAvailableFrame);
    return start + (time - start) * speed;
}

double numberedPosition(double frameNumber, double firstAvailableFrame, double lastAvailableFrame) {
    return std::min(clipStart(firstAvailableFrame) + frameNumber, lastAvailableFrame);
}

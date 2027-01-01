#pragma once

#include <functional>

struct DrawingPair {
    int first;
    int second;
    float phase;
};

struct ClipInspector {
    std::function<bool(int frame)> exists;
    std::function<bool(int left, int right)> showSameDrawing;
    std::function<bool(int left, int right)> areTooDifferent;
};

DrawingPair locateDrawings(double position, int longestRepeat, const ClipInspector& clip);

double slowedPosition(double time, double firstAvailableFrame, double speed);

double numberedPosition(double frameNumber, double firstAvailableFrame, double lastAvailableFrame);

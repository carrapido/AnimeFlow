#include "../src/DrawingTiming.h"

#include <cmath>
#include <cstdio>
#include <string>

static ClipInspector inspect(const std::string& drawings, int cutBefore = -1) {
    auto exists = [drawings](int frame) { return frame >= 0 && frame < static_cast<int>(drawings.size()); };
    return {
        exists,
        [=](int left, int right) { return exists(left) && exists(right) && drawings[left] == drawings[right]; },
        [=](int, int right) { return right == cutBefore; },
    };
}

static bool expect(const char* rule, DrawingPair actual, DrawingPair expected) {
    bool passed = actual.first == expected.first && actual.second == expected.second && std::fabs(actual.phase - expected.phase) < 1e-5f;
    printf("%s %s: %d -> %d at %.3f\n", passed ? "PASS" : "FAIL", rule, actual.first, actual.second, actual.phase);
    return passed;
}

static bool expectPosition(const char* rule, double actual, double expected) {
    bool passed = std::fabs(actual - expected) < 1e-9;
    printf("%s %s: %.2f\n", passed ? "PASS" : "FAIL", rule, actual);
    return passed;
}

int main() {
    bool passed = true;
    passed &= expect("spreads motion over a drawing held three frames", locateDrawings(1, 4, inspect("AAABBB")), {0, 3, 1 / 3.f});
    passed &= expect("keeps the first frame of a drawing untouched", locateDrawings(3, 4, inspect("AAABBBCCC")), {3, 6, 0});
    passed &= expect("handles mixed cadence", locateDrawings(4, 4, inspect("AAABBC")), {3, 5, 0.5f});
    passed &= expect("keeps animation on ones untouched", locateDrawings(1, 4, inspect("ABC")), {1, 2, 0});
    passed &= expect("interpolates between frames in slow motion", locateDrawings(1.5, 4, inspect("ABC")), {1, 2, 0.5f});
    passed &= expect("holds at a scene cut", locateDrawings(1, 4, inspect("AAABBB", 3)), {1, 1, 0});
    passed &= expect("holds a long pause near its start", locateDrawings(1, 4, inspect("AAAAAAAAB")), {1, 1, 0});
    passed &= expect("holds a long pause near its end", locateDrawings(7, 4, inspect("AAAAAAAAB")), {7, 7, 0});
    passed &= expect("holds the last drawing", locateDrawings(4, 4, inspect("AAABBB")), {4, 4, 0});
    passed &= expectPosition("slow motion starts at the trim point, not at the file start", slowedPosition(10, -140, 0.5), 5);
    passed &= expectPosition("slow motion starts at the first frame of an untrimmed clip", slowedPosition(10, 0, 0.5), 5);
    passed &= expectPosition("slow motion follows hosts that count from the timeline", slowedPosition(86410, 86400, 0.5), 86405);
    passed &= expectPosition("normal speed keeps the time", slowedPosition(10, -140, 1), 10);
    passed &= expectPosition("frame numbers count from the trim point", numberedPosition(10, -140, 99), 10);
    passed &= expectPosition("frame numbers follow hosts that count from the timeline", numberedPosition(10, 86400, 86495), 86410);
    passed &= expectPosition("frame numbers accept positions between frames", numberedPosition(10.5, -140, 99), 10.5);
    passed &= expectPosition("frame numbers past the end stay on the last frame", numberedPosition(500, -140, 99), 99);
    return passed ? 0 : 1;
}

#import "../src/FrameComparator.h"

#include <cstdio>
#include <functional>
#include <random>

static const NSUInteger kWidth = 1920;
static const NSUInteger kHeight = 1080;

static id<MTLBuffer> paint(id<MTLDevice> device, unsigned seed, float grain, int shift, float background) {
    std::mt19937 random(seed);
    std::normal_distribution<float> noise(0, grain);
    id<MTLBuffer> buffer = [device newBufferWithLength:kWidth * kHeight * 4 * sizeof(float) options:MTLResourceStorageModeShared];
    float *pixels = static_cast<float *>(buffer.contents);
    for (NSUInteger row = 0; row < kHeight; row++) {
        for (NSUInteger column = 0; column < kWidth; column++) {
            const bool insideMouth = row > 500 && row < 580 && column > 900u + shift && column < 1000u + shift;
            const float value = (insideMouth ? 0.1f : background) + noise(random);
            float *pixel = pixels + (row * kWidth + column) * 4;
            pixel[0] = pixel[1] = pixel[2] = value;
            pixel[3] = 1;
        }
    }
    return buffer;
}

static bool expect(const char *rule, bool passed) {
    printf("%s %s\n", passed ? "PASS" : "FAIL", rule);
    return passed;
}

int main() {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        id<MTLCommandQueue> queue = [device newCommandQueue];
        NSError *error = nil;
        FrameComparator *comparator = [[FrameComparator alloc] initWithDevice:device error:&error];
        if (!comparator) {
            printf("FAIL comparator: %s\n", error.localizedDescription.UTF8String);
            return 1;
        }
        const float grain = 6 / 255.f;
        auto compare = [&](id<MTLBuffer> first, id<MTLBuffer> second) { return [comparator compare:first with:second width:kWidth height:kHeight queue:queue]; };
        const FrameDifference repeated = compare(paint(device, 1, grain, 0, 0.7f), paint(device, 2, grain, 0, 0.7f));
        const FrameDifference mouthMoved = compare(paint(device, 1, grain, 0, 0.7f), paint(device, 2, grain, 12, 0.7f));
        const FrameDifference newScene = compare(paint(device, 1, grain, 0, 0.7f), paint(device, 2, grain, 0, 0.3f));
        printf("repeated %.4f, mouth %.4f, scene %.4f\n", repeated.movement, mouthMoved.movement, newScene.average);

        bool passed = expect("a drawing repeated under new grain is the same drawing", repeated.movement < kSameDrawingMovement);
        passed &= expect("a small mouth movement is a new drawing", mouthMoved.movement > kSameDrawingMovement);
        passed &= expect("a small movement is not a scene cut", mouthMoved.average < kSceneCutAverage);
        passed &= expect("a new scene is a scene cut", newScene.average > kSceneCutAverage);
        return passed ? 0 : 1;
    }
}

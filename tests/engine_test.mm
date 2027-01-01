#import "../src/RifeEngine.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <vector>

static const NSUInteger kWidth = 128;
static const NSUInteger kHeight = 64;
static const float kTolerance = 0.0001f;

static std::vector<float> readColor(NSString *name) {
    NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithFormat:@"tests/golden/%@.f32", name]];
    const float *values = static_cast<const float *>(data.bytes);
    return std::vector<float>(values, values + data.length / sizeof(float));
}

static id<MTLBuffer> frameFromColor(id<MTLDevice> device, const std::vector<float> &color, BOOL bottomUp) {
    id<MTLBuffer> buffer = [device newBufferWithLength:kWidth * kHeight * 4 * sizeof(float) options:MTLResourceStorageModeShared];
    float *pixels = static_cast<float *>(buffer.contents);
    for (NSUInteger row = 0; row < kHeight; row++) {
        NSUInteger target = bottomUp ? kHeight - 1 - row : row;
        for (NSUInteger column = 0; column < kWidth; column++) {
            for (NSUInteger channel = 0; channel < 3; channel++)
                pixels[(target * kWidth + column) * 4 + channel] = color[(row * kWidth + column) * 3 + channel];
            pixels[(target * kWidth + column) * 4 + 3] = 1;
        }
    }
    return buffer;
}

static float largestError(id<MTLBuffer> actual, id<MTLBuffer> expected) {
    const float *left = static_cast<const float *>(actual.contents);
    const float *right = static_cast<const float *>(expected.contents);
    float largest = 0;
    for (NSUInteger index = 0; index < kWidth * kHeight * 4; index++) {
        float error = std::fabs(left[index] - right[index]);
        if (!std::isfinite(error)) return INFINITY;
        largest = std::max(largest, error);
    }
    return largest;
}

static bool matchesReference(RifeEngine *engine, id<MTLCommandQueue> queue, BOOL bottomUp, BOOL largeMotion) {
    id<MTLDevice> device = queue.device;
    id<MTLBuffer> output = [device newBufferWithLength:kWidth * kHeight * 4 * sizeof(float) options:MTLResourceStorageModeShared];
    [engine interpolateFrom:frameFromColor(device, readColor(@"first"), bottomUp)
                         to:frameFromColor(device, readColor(@"second"), bottomUp)
                      phase:0.3f
                       into:output
                      width:kWidth
                     height:kHeight
                   bottomUp:bottomUp
                  largeMotion:largeMotion
                      queue:queue];
    float error = largestError(output, frameFromColor(device, readColor(largeMotion ? @"expected_large" : @"expected"), bottomUp));
    bool passed = error <= kTolerance;
    printf("%s bottomUp=%d largeMotion=%d largest error %.9f (limit %.4f)\n", passed ? "PASS" : "FAIL", bottomUp, largeMotion, error, kTolerance);
    return passed;
}

int main() {
    @autoreleasepool {
        NSError *error = nil;
        RifeEngine *engine = [[RifeEngine alloc] initWithModelFolder:[NSURL fileURLWithPath:@"models"] error:&error];
        if (!engine) {
            printf("FAIL model: %s\n", error.localizedDescription.UTF8String);
            return 1;
        }
        id<MTLCommandQueue> queue = [MTLCreateSystemDefaultDevice() newCommandQueue];
        bool passed = matchesReference(engine, queue, NO, NO);
        passed &= matchesReference(engine, queue, YES, NO);
        passed &= matchesReference(engine, queue, NO, YES);
        return passed ? 0 : 1;
    }
}

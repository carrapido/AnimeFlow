#include <algorithm>
#include <cmath>
#include <cstdio>
#include <vector>

#import "../src/FlowRenderer.h"

static const NSUInteger kChannels = 4;
static const float kWhite = 65535;

static double option(NSString *name, double fallback) {
    NSString *prefix = [name stringByAppendingString:@"="];
    for (NSString *argument in NSProcessInfo.processInfo.arguments)
        if ([argument hasPrefix:prefix]) return [argument substringFromIndex:prefix.length].doubleValue;
    return fallback;
}

static FlowSettings settingsFromOptions() {
    FlowSettings settings;
    settings.longestRepeat = static_cast<int>(option(@"longestRepeat", settings.longestRepeat));
    settings.repeatTolerance = static_cast<float>(option(@"repeatTolerance", settings.repeatTolerance));
    settings.cutThreshold = static_cast<float>(option(@"holdAbove", settings.cutThreshold * 100) / 100);
    settings.largeMotion = option(@"largeMotion", 0) != 0;
    return settings;
}

int main() {
    @autoreleasepool {
        NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
        if (arguments.count < 5) {
            fprintf(stderr, "usage: render_clip model input.rgba64 width height [speed=100] [longestRepeat=4] [repeatTolerance=1] [holdAbove=9] [largeMotion=0] > output.rgba64\n");
            return 2;
        }
        const FrameFormat format{static_cast<NSUInteger>(arguments[3].integerValue), static_cast<NSUInteger>(arguments[4].integerValue), false};
        const NSUInteger samples = format.width * format.height * kChannels;
        NSData *clip = [NSData dataWithContentsOfFile:arguments[2] options:NSDataReadingMappedAlways error:nil];
        const int frameCount = static_cast<int>(clip.length / (samples * sizeof(uint16_t)));
        const double speed = option(@"speed", 100) / 100;
        const FlowSettings settings = settingsFromOptions();

        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        id<MTLCommandQueue> queue = [device newCommandQueue];
        NSError *error = nil;
        FlowRenderer *renderer = [[FlowRenderer alloc] initWithModelFolder:[NSURL fileURLWithPath:arguments[1]] device:device error:&error];
        if (!renderer || frameCount == 0) {
            fprintf(stderr, "could not start: %s\n", error.localizedDescription.UTF8String);
            return 1;
        }
        FrameSource source = [=](int frame) -> id<MTLBuffer> {
            if (frame < 0 || frame >= frameCount) return nil;
            const uint16_t *values = static_cast<const uint16_t *>(clip.bytes) + frame * samples;
            id<MTLBuffer> buffer = [device newBufferWithLength:samples * sizeof(float) options:MTLResourceStorageModeShared];
            std::transform(values, values + samples, static_cast<float *>(buffer.contents), [](uint16_t value) { return value / kWhite; });
            return buffer;
        };
        id<MTLBuffer> output = [device newBufferWithLength:samples * sizeof(float) options:MTLResourceStorageModeShared];
        std::vector<uint16_t> encoded(samples);
        for (int frame = 0; frame * speed < frameCount; frame++) {
            @autoreleasepool {
                NSDate *start = [NSDate date];
                const DrawingPair pair = [renderer renderPosition:frame * speed source:source settings:settings format:format into:output queue:queue];
                fprintf(stderr, "%d: %d -> %d at %.2f (%.2f s)\n", frame, pair.first, pair.second, pair.phase, -start.timeIntervalSinceNow);
                const float *pixels = static_cast<const float *>(output.contents);
                std::transform(pixels, pixels + samples, encoded.begin(), [](float value) { return std::lround(std::clamp(value, 0.f, 1.f) * kWhite); });
                fwrite(encoded.data(), sizeof(uint16_t), samples, stdout);
            }
        }
        return 0;
    }
}

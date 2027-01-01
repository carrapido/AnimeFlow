#pragma once

#import <Metal/Metal.h>

#include <functional>

#include "DrawingTiming.h"
#import "FrameComparator.h"

struct FlowSettings {
    int longestRepeat = 4;
    float repeatTolerance = 1;
    float cutThreshold = kSceneCutAverage;
    bool largeMotion = false;
};

struct FrameFormat {
    NSUInteger width;
    NSUInteger height;
    bool bottomUp;
};

using FrameSource = std::function<id<MTLBuffer>(int frame)>;

@interface FlowRenderer : NSObject

- (instancetype)initWithModelFolder:(NSURL *)folder device:(id<MTLDevice>)device error:(NSError **)error;

- (DrawingPair)renderPosition:(double)position
                       source:(const FrameSource &)source
                     settings:(const FlowSettings &)settings
                       format:(FrameFormat)format
                         into:(id<MTLBuffer>)output
                        queue:(id<MTLCommandQueue>)queue;

@end

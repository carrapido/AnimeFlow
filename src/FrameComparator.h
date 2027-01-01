#pragma once

#import <Metal/Metal.h>

struct FrameDifference {
    float average;
    float movement;
};

static const float kSameDrawingMovement = 2 / 255.f;
static const float kSceneCutAverage = 0.09f;

@interface FrameComparator : NSObject

- (instancetype)initWithDevice:(id<MTLDevice>)device error:(NSError **)error;

- (FrameDifference)compare:(id<MTLBuffer>)first
                      with:(id<MTLBuffer>)second
                     width:(NSUInteger)width
                    height:(NSUInteger)height
                     queue:(id<MTLCommandQueue>)queue;

@end

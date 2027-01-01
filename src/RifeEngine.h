#pragma once

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

@interface RifeEngine : NSObject

- (instancetype)initWithModelFolder:(NSURL *)folder error:(NSError **)error;

- (void)interpolateFrom:(id<MTLBuffer>)first
                     to:(id<MTLBuffer>)second
                  phase:(float)phase
                   into:(id<MTLBuffer>)output
                  width:(NSUInteger)width
                 height:(NSUInteger)height
               bottomUp:(BOOL)bottomUp
            largeMotion:(BOOL)largeMotion
                  queue:(id<MTLCommandQueue>)queue;

@end

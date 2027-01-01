#import "FrameComparator.h"

#include <algorithm>
#include <functional>
#include <numeric>

static const NSUInteger kBlocksPerHeight = 45;
static const NSUInteger kIgnoredBlocks = 3;

static NSString *const kKernelSource = @R"(
#include <metal_stdlib>
using namespace metal;

kernel void averageBlockDifference(const device float4 *first [[buffer(0)]],
                                   const device float4 *second [[buffer(1)]],
                                   device float *differences [[buffer(2)]],
                                   constant uint2 &frameSize [[buffer(3)]],
                                   constant uint &blockSize [[buffer(4)]],
                                   uint2 block [[thread_position_in_grid]],
                                   uint2 blockCount [[threads_per_grid]]) {
    const float3 luma = float3(0.2126, 0.7152, 0.0722);
    const uint2 origin = block * blockSize;
    const uint2 end = min(origin + blockSize, frameSize);
    float total = 0;
    for (uint row = origin.y; row < end.y; row++) {
        for (uint column = origin.x; column < end.x; column++) {
            const uint pixel = row * frameSize.x + column;
            total += dot(first[pixel].rgb - second[pixel].rgb, luma);
        }
    }
    const uint2 size = end - origin;
    differences[block.y * blockCount.x + block.x] = abs(total) / float(size.x * size.y);
}
)";

@implementation FrameComparator {
    id<MTLComputePipelineState> _pipeline;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device error:(NSError **)error {
    if (!(self = [super init])) return nil;
    id<MTLLibrary> library = [device newLibraryWithSource:kKernelSource options:nil error:error];
    id<MTLFunction> kernel = [library newFunctionWithName:@"averageBlockDifference"];
    if (!kernel) return nil;
    _pipeline = [device newComputePipelineStateWithFunction:kernel error:error];
    return _pipeline ? self : nil;
}

- (FrameDifference)compare:(id<MTLBuffer>)first
                      with:(id<MTLBuffer>)second
                     width:(NSUInteger)width
                    height:(NSUInteger)height
                     queue:(id<MTLCommandQueue>)queue {
    const uint32_t blockSize = static_cast<uint32_t>(std::max<NSUInteger>(1, height / kBlocksPerHeight));
    const uint32_t frameSize[2] = {static_cast<uint32_t>(width), static_cast<uint32_t>(height)};
    const MTLSize grid = MTLSizeMake((width + blockSize - 1) / blockSize, (height + blockSize - 1) / blockSize, 1);
    const NSUInteger blockCount = grid.width * grid.height;
    id<MTLBuffer> differences = [queue.device newBufferWithLength:blockCount * sizeof(float) options:MTLResourceStorageModeShared];

    id<MTLCommandBuffer> commands = [queue commandBuffer];
    id<MTLComputeCommandEncoder> encoder = [commands computeCommandEncoder];
    [encoder setComputePipelineState:_pipeline];
    [encoder setBuffer:first offset:0 atIndex:0];
    [encoder setBuffer:second offset:0 atIndex:1];
    [encoder setBuffer:differences offset:0 atIndex:2];
    [encoder setBytes:frameSize length:sizeof(frameSize) atIndex:3];
    [encoder setBytes:&blockSize length:sizeof(blockSize) atIndex:4];
    [encoder dispatchThreads:grid threadsPerThreadgroup:MTLSizeMake(_pipeline.threadExecutionWidth, 1, 1)];
    [encoder endEncoding];
    [commands commit];
    [commands waitUntilCompleted];

    return [self summarize:static_cast<float *>(differences.contents) count:blockCount];
}

- (FrameDifference)summarize:(float *)differences count:(NSUInteger)count {
    FrameDifference summary{std::accumulate(differences, differences + count, 0.f) / count, 0};
    float *ranked = differences + std::min(kIgnoredBlocks, count - 1);
    std::nth_element(differences, ranked, differences + count, std::greater<float>());
    summary.movement = *ranked;
    return summary;
}

@end

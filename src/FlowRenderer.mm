#import "FlowRenderer.h"

#include <unordered_map>

#import "RifeEngine.h"

static const float kUntouchedPhase = 0.001f;

@implementation FlowRenderer {
    RifeEngine *_engine;
    FrameComparator *_comparator;
}

- (instancetype)initWithModelFolder:(NSURL *)folder device:(id<MTLDevice>)device error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _engine = [[RifeEngine alloc] initWithModelFolder:folder error:error];
    if (!_engine) return nil;
    _comparator = [[FrameComparator alloc] initWithDevice:device error:error];
    return _comparator ? self : nil;
}

- (DrawingPair)renderPosition:(double)position
                       source:(const FrameSource &)source
                     settings:(const FlowSettings &)settings
                       format:(FrameFormat)format
                         into:(id<MTLBuffer>)output
                        queue:(id<MTLCommandQueue>)queue {
    std::unordered_map<int, id<MTLBuffer>> loaded;
    FrameSource load = [&](int frame) {
        auto found = loaded.find(frame);
        return found != loaded.end() ? found->second : loaded[frame] = source(frame);
    };
    const DrawingPair pair = locateDrawings(position, settings.longestRepeat, [self inspectorFor:load settings:settings format:format queue:queue]);
    if (pair.phase < kUntouchedPhase) {
        [self copy:load(pair.first) into:output format:format queue:queue];
    } else {
        [_engine interpolateFrom:load(pair.first)
                              to:load(pair.second)
                           phase:pair.phase
                            into:output
                           width:format.width
                          height:format.height
                        bottomUp:format.bottomUp
                     largeMotion:settings.largeMotion
                           queue:queue];
    }
    return pair;
}

- (ClipInspector)inspectorFor:(const FrameSource &)load settings:(const FlowSettings &)settings format:(FrameFormat)format queue:(id<MTLCommandQueue>)queue {
    const float sameDrawingMovement = kSameDrawingMovement * settings.repeatTolerance;
    FrameComparator *comparator = _comparator;
    auto compare = [=](int left, int right) {
        return [comparator compare:load(left) with:load(right) width:format.width height:format.height queue:queue];
    };
    return {
        [=](int frame) { return load(frame) != nil; },
        [=](int left, int right) {
            return load(left) && load(right) && compare(left, right).movement <= sameDrawingMovement;
        },
        [=, limit = settings.cutThreshold](int left, int right) { return compare(left, right).average > limit; },
    };
}

- (void)copy:(id<MTLBuffer>)frame into:(id<MTLBuffer>)output format:(FrameFormat)format queue:(id<MTLCommandQueue>)queue {
    id<MTLCommandBuffer> commands = [queue commandBuffer];
    id<MTLBlitCommandEncoder> encoder = [commands blitCommandEncoder];
    [encoder copyFromBuffer:frame sourceOffset:0 toBuffer:output destinationOffset:0 size:format.width * format.height * 4 * sizeof(float)];
    [encoder endEncoding];
    [commands commit];
    [commands waitUntilCompleted];
}

@end

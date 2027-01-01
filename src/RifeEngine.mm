#import "RifeEngine.h"

#import <MetalPerformanceShadersGraph/MetalPerformanceShadersGraph.h>

static const NSUInteger kSizeMultiple = 64;
static const NSUInteger kResidualLayers = 8;
static const MPSGraphTensorNamedDataLayout kLayout = MPSGraphTensorNamedDataLayoutNCHW;

static NSUInteger roundUp(NSUInteger value) {
    return (value + kSizeMultiple - 1) / kSizeMultiple * kSizeMultiple;
}

@interface RifeWeights : NSObject
- (instancetype)initWithFolder:(NSURL *)folder error:(NSError **)error;
- (NSArray<NSNumber *> *)shapeOf:(NSString *)name;
- (NSData *)dataOf:(NSString *)name;
@end

@implementation RifeWeights {
    NSDictionary *_manifest;
    NSData *_values;
}

- (instancetype)initWithFolder:(NSURL *)folder error:(NSError **)error {
    if (!(self = [super init])) return nil;
    NSData *manifest = [NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"weights.json"] options:0 error:error];
    if (!manifest) return nil;
    _manifest = [NSJSONSerialization JSONObjectWithData:manifest options:0 error:error];
    _values = [NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"weights.bin"] options:NSDataReadingMappedIfSafe error:error];
    return _manifest && _values ? self : nil;
}

- (NSArray<NSNumber *> *)shapeOf:(NSString *)name {
    return _manifest[name][@"shape"];
}

- (NSData *)dataOf:(NSString *)name {
    NSUInteger length = sizeof(float);
    for (NSNumber *dimension in [self shapeOf:name]) length *= dimension.unsignedIntegerValue;
    return [_values subdataWithRange:NSMakeRange([_manifest[name][@"offset"] unsignedIntegerValue], length)];
}

@end

@interface RifeGraph : NSObject
@property(nonatomic, readonly) MPSGraph *graph;
@property(nonatomic, readonly) MPSGraphTensor *first;
@property(nonatomic, readonly) MPSGraphTensor *second;
@property(nonatomic, readonly) MPSGraphTensor *phase;
@property(nonatomic, readonly) MPSGraphTensor *output;
@end

@implementation RifeGraph {
    RifeWeights *_weights;
    NSUInteger _reduction;
    NSUInteger _paddedWidth;
    NSUInteger _paddedHeight;
}

- (instancetype)initWithWeights:(RifeWeights *)weights
                          width:(NSUInteger)width
                         height:(NSUInteger)height
                       bottomUp:(BOOL)bottomUp
                      largeMotion:(BOOL)largeMotion {
    if (!(self = [super init])) return nil;
    _weights = weights;
    _graph = [MPSGraph new];
    _reduction = largeMotion ? 2 : 1;
    _paddedWidth = roundUp(width);
    _paddedHeight = roundUp(height);

    MPSShape *frameShape = @[ @1, @(height), @(width), @4 ];
    _first = [_graph placeholderWithShape:frameShape dataType:MPSDataTypeFloat32 name:@"first"];
    _second = [_graph placeholderWithShape:frameShape dataType:MPSDataTypeFloat32 name:@"second"];
    _phase = [_graph placeholderWithShape:@[ @1 ] dataType:MPSDataTypeFloat32 name:@"phase"];

    MPSGraphTensor *color = [self blendFrom:[self networkImage:_first bottomUp:bottomUp] to:[self networkImage:_second bottomUp:bottomUp]];
    _output = [self frameFromColor:color width:width height:height bottomUp:bottomUp];
    return self;
}

- (MPSGraphTensor *)networkImage:(MPSGraphTensor *)frame bottomUp:(BOOL)bottomUp {
    MPSGraphTensor *color = [_graph sliceTensor:frame dimension:3 start:0 length:3 name:nil];
    if (bottomUp) color = [_graph reverseTensor:color axes:@[ @1 ] name:nil];
    color = [_graph clampWithTensor:color
                     minValueTensor:[_graph constantWithScalar:0 dataType:MPSDataTypeFloat32]
                     maxValueTensor:[_graph constantWithScalar:1 dataType:MPSDataTypeFloat32]
                               name:nil];
    color = [_graph transposeTensor:color permutation:@[ @0, @3, @1, @2 ] name:nil];
    NSUInteger bottom = _paddedHeight - frame.shape[1].unsignedIntegerValue;
    NSUInteger right = _paddedWidth - frame.shape[2].unsignedIntegerValue;
    return [_graph padTensor:color
             withPaddingMode:MPSGraphPaddingModeClampToEdge
                 leftPadding:@[ @0, @0, @0, @0 ]
                rightPadding:@[ @0, @0, @(bottom), @(right) ]
               constantValue:0
                        name:nil];
}

- (MPSGraphTensor *)frameFromColor:(MPSGraphTensor *)color width:(NSUInteger)width height:(NSUInteger)height bottomUp:(BOOL)bottomUp {
    color = [_graph sliceTensor:color dimension:2 start:0 length:height name:nil];
    color = [_graph sliceTensor:color dimension:3 start:0 length:width name:nil];
    color = [_graph transposeTensor:color permutation:@[ @0, @2, @3, @1 ] name:nil];
    if (bottomUp) color = [_graph reverseTensor:color axes:@[ @1 ] name:nil];
    MPSGraphTensor *alpha = [_graph sliceTensor:_first dimension:3 start:3 length:1 name:nil];
    return [_graph concatTensors:@[ color, alpha ] dimension:3 name:@"output"];
}

- (MPSGraphTensor *)constant:(NSString *)name {
    return [_graph constantWithData:[_weights dataOf:name] shape:[_weights shapeOf:name] dataType:MPSDataTypeFloat32];
}

- (MPSGraphTensor *)scale:(MPSGraphTensor *)tensor by:(double)factor {
    return [_graph multiplicationWithPrimaryTensor:tensor secondaryTensor:[_graph constantWithScalar:factor dataType:tensor.dataType] name:nil];
}

- (MPSGraphTensor *)activate:(MPSGraphTensor *)tensor {
    return [_graph leakyReLUWithTensor:tensor alpha:0.2 name:nil];
}

- (MPSGraphConvolution2DOpDescriptor *)convolutionWithStride:(NSUInteger)stride {
    return [MPSGraphConvolution2DOpDescriptor descriptorWithStrideInX:stride
                                                            strideInY:stride
                                                      dilationRateInX:1
                                                      dilationRateInY:1
                                                               groups:1
                                                          paddingLeft:1
                                                         paddingRight:1
                                                           paddingTop:1
                                                        paddingBottom:1
                                                         paddingStyle:MPSGraphPaddingStyleExplicit
                                                           dataLayout:kLayout
                                                        weightsLayout:MPSGraphTensorNamedDataLayoutOIHW];
}

- (MPSGraphTensor *)addBiasOf:(NSString *)name to:(MPSGraphTensor *)tensor {
    MPSGraphTensor *bias = [_graph reshapeTensor:[self constant:[name stringByAppendingString:@".bias"]] withShape:@[ @1, @-1, @1, @1 ] name:nil];
    return [_graph additionWithPrimaryTensor:tensor secondaryTensor:bias name:nil];
}

- (MPSGraphTensor *)convolve:(MPSGraphTensor *)tensor layer:(NSString *)name stride:(NSUInteger)stride {
    MPSGraphTensor *result = [_graph convolution2DWithSourceTensor:tensor
                                                     weightsTensor:[self constant:[name stringByAppendingString:@".weight"]]
                                                        descriptor:[self convolutionWithStride:stride]
                                                              name:nil];
    return [self addBiasOf:name to:result];
}

- (MPSGraphTensor *)upsample:(MPSGraphTensor *)tensor layer:(NSString *)name {
    NSString *weightName = [name stringByAppendingString:@".weight"];
    MPSShape *shape = @[ @1, [_weights shapeOf:weightName][1], @(tensor.shape[2].unsignedIntegerValue * 2), @(tensor.shape[3].unsignedIntegerValue * 2) ];
    MPSGraphTensor *result = [_graph convolutionTranspose2DWithSourceTensor:tensor
                                                              weightsTensor:[self constant:weightName]
                                                                outputShape:shape
                                                                 descriptor:[self convolutionWithStride:2]
                                                                       name:nil];
    return [self addBiasOf:name to:result];
}

- (MPSGraphTensor *)resize:(MPSGraphTensor *)tensor toFraction:(NSUInteger)fraction {
    if (tensor.shape[2].unsignedIntegerValue == _paddedHeight / fraction) return tensor;
    return [_graph resizeTensor:tensor
                           size:@[ @(_paddedHeight / fraction), @(_paddedWidth / fraction) ]
                           mode:MPSGraphResizeBilinear
                   centerResult:YES
                   alignCorners:NO
                         layout:kLayout
                           name:nil];
}

- (MPSGraphTensor *)warp:(MPSGraphTensor *)source flow:(MPSGraphTensor *)flow channel:(NSUInteger)channel {
    MPSGraphTensor *offsets = [_graph sliceTensor:flow dimension:1 start:channel length:2 name:nil];
    offsets = [_graph transposeTensor:offsets permutation:@[ @0, @2, @3, @1 ] name:nil];
    MPSGraphTensor *columns = [_graph coordinateAlongAxis:2 withShape:@[ @1, @(_paddedHeight), @(_paddedWidth), @1 ] name:nil];
    MPSGraphTensor *rows = [_graph coordinateAlongAxis:1 withShape:@[ @1, @(_paddedHeight), @(_paddedWidth), @1 ] name:nil];
    MPSGraphTensor *grid = [_graph castTensor:[_graph concatTensors:@[ columns, rows ] dimension:3 name:nil] toType:MPSDataTypeFloat32 name:nil];
    MPSGraphTensor *positions = [_graph additionWithPrimaryTensor:grid secondaryTensor:offsets name:nil];
    return [_graph sampleGridWithSourceTensor:source
                             coordinateTensor:positions
                                       layout:kLayout
                         normalizeCoordinates:NO
                          relativeCoordinates:NO
                                 alignCorners:YES
                                  paddingMode:MPSGraphPaddingModeClampToEdge
                                 samplingMode:MPSGraphResizeBilinear
                                constantValue:0
                                         name:nil];
}

- (MPSGraphTensor *)encode:(MPSGraphTensor *)image {
    MPSGraphTensor *features = image;
    features = [self activate:[self convolve:features layer:@"encode.cnn0" stride:2]];
    features = [self activate:[self convolve:features layer:@"encode.cnn1" stride:1]];
    features = [self activate:[self convolve:features layer:@"encode.cnn2" stride:1]];
    return [self upsample:features layer:@"encode.cnn3"];
}

- (MPSGraphTensor *)residual:(MPSGraphTensor *)tensor layer:(NSString *)name {
    MPSGraphTensor *change = [self convolve:tensor layer:[name stringByAppendingString:@".conv"] stride:1];
    change = [_graph multiplicationWithPrimaryTensor:change secondaryTensor:[self constant:[name stringByAppendingString:@".beta"]] name:nil];
    return [self activate:[_graph additionWithPrimaryTensor:change secondaryTensor:tensor name:nil]];
}

- (MPSGraphTensor *)estimate:(NSArray<MPSGraphTensor *> *)inputs flow:(MPSGraphTensor *)flow block:(NSUInteger)index fraction:(NSUInteger)fraction {
    MPSGraphTensor *features = [self resize:[_graph concatTensors:inputs dimension:1 name:nil] toFraction:fraction];
    if (flow) {
        MPSGraphTensor *reduced = [self scale:[self resize:flow toFraction:fraction] by:1.0 / fraction];
        features = [_graph concatTensors:@[ features, reduced ] dimension:1 name:nil];
    }
    NSString *block = [NSString stringWithFormat:@"block%lu", index];
    features = [self activate:[self convolve:features layer:[block stringByAppendingString:@".conv0.0.0"] stride:2]];
    features = [self activate:[self convolve:features layer:[block stringByAppendingString:@".conv0.1.0"] stride:2]];
    for (NSUInteger layer = 0; layer < kResidualLayers; layer++) {
        features = [self residual:features layer:[NSString stringWithFormat:@"%@.convblock.%lu", block, layer]];
    }
    features = [self upsample:features layer:[block stringByAppendingString:@".lastconv.0"]];
    features = [_graph depthToSpace2DTensor:features widthAxis:3 heightAxis:2 depthAxis:1 blockSize:2 usePixelShuffleOrder:YES name:nil];
    return [self resize:features toFraction:1];
}

- (MPSGraphTensor *)phasePlane {
    MPSGraphTensor *value = [_graph reshapeTensor:_phase withShape:@[ @1, @1, @1, @1 ] name:nil];
    return [_graph broadcastTensor:value toShape:@[ @1, @1, @(_paddedHeight), @(_paddedWidth) ] name:nil];
}

- (MPSGraphTensor *)blendFrom:(MPSGraphTensor *)first to:(MPSGraphTensor *)second {
    MPSGraphTensor *firstFeatures = [self encode:first];
    MPSGraphTensor *secondFeatures = [self encode:second];
    MPSGraphTensor *phase = [self phasePlane];
    MPSGraphTensor *flow = nil;
    MPSGraphTensor *mask = nil;
    NSArray<NSNumber *> *fractions = @[ @8, @4, @2, @1 ];
    for (NSUInteger index = 0; index < fractions.count; index++) {
        NSUInteger fraction = fractions[index].unsignedIntegerValue * _reduction;
        NSArray *inputs = flow ? @[
            [self warp:first flow:flow channel:0], [self warp:second flow:flow channel:2],
            [self warp:firstFeatures flow:flow channel:0], [self warp:secondFeatures flow:flow channel:2], phase, mask
        ] : @[ first, second, firstFeatures, secondFeatures, phase ];
        MPSGraphTensor *estimate = [self estimate:inputs flow:flow block:index fraction:fraction];
        MPSGraphTensor *change = [self scale:[_graph sliceTensor:estimate dimension:1 start:0 length:4 name:nil] by:fraction];
        flow = flow ? [_graph additionWithPrimaryTensor:flow secondaryTensor:change name:nil] : change;
        mask = [_graph sliceTensor:estimate dimension:1 start:4 length:1 name:nil];
    }
    MPSGraphTensor *weight = [_graph sigmoidWithTensor:mask name:nil];
    MPSGraphTensor *remainder = [_graph subtractionWithPrimaryTensor:[_graph constantWithScalar:1 dataType:MPSDataTypeFloat32] secondaryTensor:weight name:nil];
    return [_graph additionWithPrimaryTensor:[_graph multiplicationWithPrimaryTensor:[self warp:first flow:flow channel:0] secondaryTensor:weight name:nil]
                             secondaryTensor:[_graph multiplicationWithPrimaryTensor:[self warp:second flow:flow channel:2] secondaryTensor:remainder name:nil]
                                        name:nil];
}

@end

@implementation RifeEngine {
    RifeWeights *_weights;
    NSMutableDictionary<NSString *, RifeGraph *> *_graphs;
}

- (instancetype)initWithModelFolder:(NSURL *)folder error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _weights = [[RifeWeights alloc] initWithFolder:folder error:error];
    _graphs = [NSMutableDictionary new];
    return _weights ? self : nil;
}

- (RifeGraph *)graphForWidth:(NSUInteger)width height:(NSUInteger)height bottomUp:(BOOL)bottomUp largeMotion:(BOOL)largeMotion {
    NSString *key = [NSString stringWithFormat:@"%lux%lu-%d-%d", width, height, bottomUp, largeMotion];
    @synchronized(self) {
        if (!_graphs[key]) _graphs[key] = [[RifeGraph alloc] initWithWeights:_weights width:width height:height bottomUp:bottomUp largeMotion:largeMotion];
        return _graphs[key];
    }
}

- (void)interpolateFrom:(id<MTLBuffer>)first
                     to:(id<MTLBuffer>)second
                  phase:(float)phase
                   into:(id<MTLBuffer>)output
                  width:(NSUInteger)width
                 height:(NSUInteger)height
               bottomUp:(BOOL)bottomUp
              largeMotion:(BOOL)largeMotion
                  queue:(id<MTLCommandQueue>)queue {
    @autoreleasepool {
        RifeGraph *graph = [self graphForWidth:width height:height bottomUp:bottomUp largeMotion:largeMotion];
        MPSGraphTensorData * (^frame)(id<MTLBuffer>) = ^(id<MTLBuffer> buffer) {
            return [[MPSGraphTensorData alloc] initWithMTLBuffer:buffer shape:graph.first.shape dataType:MPSDataTypeFloat32];
        };
        id<MTLBuffer> phaseBuffer = [queue.device newBufferWithBytes:&phase length:sizeof(phase) options:MTLResourceStorageModeShared];
        MPSGraphTensorData *phaseData = [[MPSGraphTensorData alloc] initWithMTLBuffer:phaseBuffer shape:@[ @1 ] dataType:MPSDataTypeFloat32];
        [graph.graph runWithMTLCommandQueue:queue
                                      feeds:@{ graph.first : frame(first), graph.second : frame(second), graph.phase : phaseData }
                           targetOperations:nil
                          resultsDictionary:@{ graph.output : frame(output) }];
    }
}

@end

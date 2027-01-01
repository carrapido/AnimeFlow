#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#include <cmath>
#include <cstring>
#include <memory>
#include <vector>

#include "ofxsImageEffect.h"

#include "DrawingTiming.h"
#import "FlowRenderer.h"

static const char* const kPluginName = "AnimeFlow";
static const char* const kPluginGrouping = "AnimeFlow";
static const char* const kPluginIdentifier = "com.crpd.AnimeFlow";
static const char* const kPluginDescription = "Smooths held anime drawings with the RIFE 4.14 network, running on Metal.";

static const char* const kTimeRemap = "timeRemap";
static const char* const kSpeed = "speed";
static const char* const kFrameNumber = "frameNumber";
static const char* const kLongestRepeat = "longestRepeat";
static const char* const kRepeatTolerance = "repeatTolerance";
static const char* const kHoldAbove = "holdAbove";
static const char* const kLargeMotion = "largeMotion";

enum TimeRemap { kBySpeed, kByFrameNumber };

static FlowRenderer* sharedRenderer(id<MTLDevice> device) {
    static FlowRenderer* renderer;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL* resources = [NSBundle bundleForClass:FlowRenderer.class].resourceURL;
        NSError* error = nil;
        renderer = [[FlowRenderer alloc] initWithModelFolder:[resources URLByAppendingPathComponent:@"model"] device:device error:&error];
        if (!renderer) NSLog(@"AnimeFlow could not load its model: %@", error);
    });
    return renderer;
}

static FrameFormat formatOf(const OFX::Image& image) {
    const OfxRectI bounds = image.getBounds();
    return {static_cast<NSUInteger>(bounds.x2 - bounds.x1), static_cast<NSUInteger>(bounds.y2 - bounds.y1), true};
}

static size_t byteLength(const FrameFormat& format) {
    return format.width * format.height * 4 * sizeof(float);
}

class AnimeFlowEffect : public OFX::ImageEffect {
public:
    explicit AnimeFlowEffect(OfxImageEffectHandle handle)
        : ImageEffect(handle),
          _output(fetchClip(kOfxImageEffectOutputClipName)),
          _source(fetchClip(kOfxImageEffectSimpleSourceClipName)),
          _timeRemap(fetchChoiceParam(kTimeRemap)),
          _speed(fetchDoubleParam(kSpeed)),
          _frameNumber(fetchDoubleParam(kFrameNumber)),
          _longestRepeat(fetchIntParam(kLongestRepeat)),
          _repeatTolerance(fetchDoubleParam(kRepeatTolerance)),
          _holdAbove(fetchDoubleParam(kHoldAbove)),
          _largeMotion(fetchBooleanParam(kLargeMotion)) {
        enableChosenTimeControl();
    }

    void changedParam(const OFX::InstanceChangedArgs&, const std::string& name) override {
        if (name == kTimeRemap) enableChosenTimeControl();
    }

    void getFramesNeeded(const OFX::FramesNeededArguments& arguments, OFX::FramesNeededSetter& frames) override {
        const double position = sourcePosition(arguments.time);
        const int reach = _longestRepeat->getValueAtTime(arguments.time) + 1;
        const OfxRangeD range = {std::floor(position) - reach, std::floor(position) + reach};
        frames.setFramesNeeded(*_source, range);
    }

    void render(const OFX::RenderArguments& arguments) override {
        @autoreleasepool {
            std::unique_ptr<OFX::Image> output(_output->fetchImage(arguments.time));
            if (!output || output->getPixelDepth() != OFX::eBitDepthFloat || output->getPixelComponents() != OFX::ePixelComponentRGBA)
                OFX::throwSuiteStatusException(kOfxStatErrUnsupported);
            arguments.isEnabledMetalRender ? renderOnHostQueue(arguments, *output) : renderFromMemory(arguments, *output);
        }
    }

private:
    void enableChosenTimeControl() {
        const bool byFrameNumber = isRemappedByFrameNumber();
        _speed->setEnabled(!byFrameNumber);
        _frameNumber->setEnabled(byFrameNumber);
    }

    bool isRemappedByFrameNumber() const {
        int choice = kBySpeed;
        _timeRemap->getValue(choice);
        return choice == kByFrameNumber;
    }

    double sourcePosition(double time) const {
        const OfxRangeD available = _source->getFrameRange();
        if (isRemappedByFrameNumber()) return numberedPosition(_frameNumber->getValueAtTime(time), available.min, available.max);
        return slowedPosition(time, available.min, _speed->getValueAtTime(time) / 100);
    }

    FlowSettings settingsAt(double time) const {
        FlowSettings settings;
        settings.longestRepeat = _longestRepeat->getValueAtTime(time);
        settings.repeatTolerance = static_cast<float>(_repeatTolerance->getValueAtTime(time));
        settings.cutThreshold = static_cast<float>(_holdAbove->getValueAtTime(time) / 100);
        settings.largeMotion = _largeMotion->getValueAtTime(time);
        return settings;
    }

    std::unique_ptr<OFX::Image> fetchSource(int frame, const FrameFormat& format) const {
        std::unique_ptr<OFX::Image> image(_source->fetchImage(frame));
        if (!image || !image->getPixelData()) return nullptr;
        const FrameFormat actual = formatOf(*image);
        return actual.width == format.width && actual.height == format.height ? std::move(image) : nullptr;
    }

    void renderOnHostQueue(const OFX::RenderArguments& arguments, OFX::Image& output) {
        id<MTLCommandQueue> queue = (__bridge id<MTLCommandQueue>)arguments.pMetalCmdQ;
        const FrameFormat format = formatOf(output);
        std::vector<std::unique_ptr<OFX::Image>> images;
        FrameSource source = [&](int frame) -> id<MTLBuffer> {
            std::unique_ptr<OFX::Image> image = fetchSource(frame, format);
            if (!image) return nil;
            images.push_back(std::move(image));
            return (__bridge id<MTLBuffer>)images.back()->getPixelData();
        };
        renderWith(queue, source, format, (__bridge id<MTLBuffer>)output.getPixelData(), arguments.time);
    }

    void renderFromMemory(const OFX::RenderArguments& arguments, OFX::Image& output) {
        static id<MTLCommandQueue> queue = [MTLCreateSystemDefaultDevice() newCommandQueue];
        const FrameFormat format = formatOf(output);
        FrameSource source = [&](int frame) -> id<MTLBuffer> {
            std::unique_ptr<OFX::Image> image = fetchSource(frame, format);
            if (!image) return nil;
            return [queue.device newBufferWithBytes:image->getPixelData() length:byteLength(format) options:MTLResourceStorageModeShared];
        };
        id<MTLBuffer> result = [queue.device newBufferWithLength:byteLength(format) options:MTLResourceStorageModeShared];
        renderWith(queue, source, format, result, arguments.time);
        std::memcpy(output.getPixelData(), result.contents, byteLength(format));
    }

    void renderWith(id<MTLCommandQueue> queue, const FrameSource& source, const FrameFormat& format, id<MTLBuffer> output, double time) {
        FlowRenderer* renderer = sharedRenderer(queue.device);
        const double position = sourcePosition(time);
        if (!renderer || !source(static_cast<int>(std::floor(position)))) OFX::throwSuiteStatusException(kOfxStatFailed);
        [renderer renderPosition:position source:source settings:settingsAt(time) format:format into:output queue:queue];
    }

    OFX::Clip* _output;
    OFX::Clip* _source;
    OFX::ChoiceParam* _timeRemap;
    OFX::DoubleParam* _speed;
    OFX::DoubleParam* _frameNumber;
    OFX::IntParam* _longestRepeat;
    OFX::DoubleParam* _repeatTolerance;
    OFX::DoubleParam* _holdAbove;
    OFX::BooleanParam* _largeMotion;
};

class AnimeFlowFactory : public OFX::PluginFactoryHelper<AnimeFlowFactory> {
public:
    AnimeFlowFactory() : PluginFactoryHelper(kPluginIdentifier, 1, 1) {}

    void describe(OFX::ImageEffectDescriptor& effect) override {
        effect.setLabels(kPluginName, kPluginName, kPluginName);
        effect.setPluginGrouping(kPluginGrouping);
        effect.setPluginDescription(kPluginDescription);
        effect.addSupportedContext(OFX::eContextFilter);
        effect.addSupportedContext(OFX::eContextGeneral);
        effect.addSupportedBitDepth(OFX::eBitDepthFloat);
        effect.setSingleInstance(false);
        effect.setHostFrameThreading(false);
        effect.setSupportsMultiResolution(false);
        effect.setSupportsTiles(false);
        effect.setTemporalClipAccess(true);
        effect.setRenderTwiceAlways(false);
        effect.setSupportsMultipleClipPARs(false);
        effect.setSupportsMetalRender(true);
        effect.setNoSpatialAwareness(false);
    }

    void describeInContext(OFX::ImageEffectDescriptor& effect, OFX::ContextEnum) override {
        describeClip(effect, kOfxImageEffectSimpleSourceClipName)->setTemporalClipAccess(true);
        describeClip(effect, kOfxImageEffectOutputClipName);

        OFX::PageParamDescriptor* page = effect.definePageParam("Controls");
        page->addChild(*describeTimeRemap(effect));
        page->addChild(*describeSlider(effect, kSpeed, "Speed %", "Playback speed. 50 is half speed.", 100, 1, 100));
        page->addChild(*describeFrameNumber(effect));
        page->addChild(*describeRepeat(effect));
        page->addChild(*describeSlider(effect, kRepeatTolerance, "Repeat Tolerance", "Raise it when film grain hides repeated drawings.", 1, 0.1, 5));
        page->addChild(*describeSlider(effect, kHoldAbove, "Hold Above %", "Keeps the drawing when the change is larger than this, as in scene cuts.", kSceneCutAverage * 100, 1, 50));
        page->addChild(*describeLargeMotion(effect));
    }

    OFX::ImageEffect* createInstance(OfxImageEffectHandle handle, OFX::ContextEnum) override { return new AnimeFlowEffect(handle); }

private:
    OFX::ClipDescriptor* describeClip(OFX::ImageEffectDescriptor& effect, const char* name) {
        OFX::ClipDescriptor* clip = effect.defineClip(name);
        clip->addSupportedComponent(OFX::ePixelComponentRGBA);
        clip->setSupportsTiles(false);
        return clip;
    }

    OFX::ChoiceParamDescriptor* describeTimeRemap(OFX::ImageEffectDescriptor& effect) {
        OFX::ChoiceParamDescriptor* menu = effect.defineChoiceParam(kTimeRemap);
        menu->setLabels("Time Remap", "Time Remap", "Time Remap");
        menu->setHint("Speed plays the clip at a constant rate. Frame Number shows the source frame you choose, so you can keyframe it.");
        menu->appendOption("Speed");
        menu->appendOption("Frame Number");
        menu->setDefault(kBySpeed);
        menu->setAnimates(false);
        return menu;
    }

    OFX::DoubleParamDescriptor* describeSlider(OFX::ImageEffectDescriptor& effect, const char* name, const char* label, const char* hint, double value, double lowest, double highest) {
        OFX::DoubleParamDescriptor* slider = effect.defineDoubleParam(name);
        slider->setLabels(label, label, label);
        slider->setHint(hint);
        slider->setDefault(value);
        slider->setRange(lowest, highest);
        slider->setDisplayRange(lowest, highest);
        return slider;
    }

    OFX::DoubleParamDescriptor* describeFrameNumber(OFX::ImageEffectDescriptor& effect) {
        OFX::DoubleParamDescriptor* slider = describeSlider(effect, kFrameNumber, "Frame", "Source frame to show, counted from the start of the clip. 10.5 is halfway between frames 10 and 11.", 0, 0, 100000);
        slider->setDisplayRange(0, 240);
        return slider;
    }

    OFX::IntParamDescriptor* describeRepeat(OFX::ImageEffectDescriptor& effect) {
        OFX::IntParamDescriptor* slider = effect.defineIntParam(kLongestRepeat);
        slider->setLabels("Longest Repeat", "Longest Repeat", "Longest Repeat");
        slider->setHint("Drawings held for more frames than this stay still.");
        slider->setDefault(4);
        slider->setRange(1, 12);
        slider->setDisplayRange(1, 12);
        return slider;
    }

    OFX::BooleanParamDescriptor* describeLargeMotion(OFX::ImageEffectDescriptor& effect) {
        OFX::BooleanParamDescriptor* toggle = effect.defineBooleanParam(kLargeMotion);
        toggle->setLabels("Large Motion", "Large Motion", "Large Motion");
        toggle->setHint("Analyses the frame at half scale, which can follow wider movements.");
        toggle->setDefault(false);
        return toggle;
    }
};

void OFX::Plugin::getPluginIDs(OFX::PluginFactoryArray& factories) {
    static AnimeFlowFactory factory;
    factories.push_back(&factory);
}

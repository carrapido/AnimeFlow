export DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
SDK := $(DEVELOPER_DIR)/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk
CXX := xcrun clang++
CXXFLAGS := -std=c++17 -fobjc-arc -O2 -Wall -isysroot $(SDK) -mmacosx-version-min=14.0
OFX := /Library/Application\ Support/Blackmagic\ Design/DaVinci\ Resolve/Developer/OpenFX
OFX_INCLUDES := -I$(OFX)/OpenFX-1.4/include -I$(OFX)/Support/include
OFX_SOURCES := Core ImageEffect Interact Log MultiThread Params Property PropertyValidation
OFX_OBJECTS := $(OFX_SOURCES:%=build/ofxs%.o)
RENDERER := src/RifeEngine.mm src/FrameComparator.mm src/FlowRenderer.mm src/DrawingTiming.cpp
BUNDLE := build/AnimeFlow.ofx.bundle
FRAMEWORKS := -framework Foundation -framework Metal -framework MetalPerformanceShaders -framework MetalPerformanceShadersGraph

all: plugin

test: plugin build/timing_test build/comparator_test build/engine_test build/bundle_test
	./build/timing_test
	./build/comparator_test
	./build/engine_test
	./build/bundle_test

build/timing_test: src/DrawingTiming.cpp src/DrawingTiming.h tests/timing_test.cpp
	mkdir -p build
	$(CXX) $(CXXFLAGS) src/DrawingTiming.cpp tests/timing_test.cpp -o $@

build/bundle_test: tests/bundle_test.mm
	mkdir -p build
	$(CXX) $(CXXFLAGS) $(OFX_INCLUDES) -framework Foundation tests/bundle_test.mm -o $@

build/comparator_test: src/FrameComparator.mm src/FrameComparator.h tests/comparator_test.mm
	mkdir -p build
	$(CXX) $(CXXFLAGS) $(FRAMEWORKS) src/FrameComparator.mm tests/comparator_test.mm -o $@

build/engine_test: src/RifeEngine.mm src/RifeEngine.h tests/engine_test.mm
	mkdir -p build
	$(CXX) $(CXXFLAGS) $(FRAMEWORKS) src/RifeEngine.mm tests/engine_test.mm -o $@


build/render_clip: $(wildcard src/*) tools/render_clip.mm
	mkdir -p build
	$(CXX) $(CXXFLAGS) $(FRAMEWORKS) $(RENDERER) tools/render_clip.mm -o $@

build/ofxs%.o:
	mkdir -p build
	$(CXX) -std=c++14 -O2 -w -isysroot $(SDK) -mmacosx-version-min=14.0 -fvisibility=hidden $(OFX_INCLUDES) -c $(OFX)/Support/Library/ofxs$*.cpp -o $@

plugin: $(OFX_OBJECTS) $(wildcard src/*) Info.plist
	mkdir -p $(BUNDLE)/Contents/MacOS $(BUNDLE)/Contents/Resources/model
	$(CXX) $(CXXFLAGS) -fvisibility=hidden -bundle $(OFX_INCLUDES) $(FRAMEWORKS) $(RENDERER) src/AnimeFlowPlugin.mm $(OFX_OBJECTS) -o $(BUNDLE)/Contents/MacOS/AnimeFlow.ofx
	cp Info.plist $(BUNDLE)/Contents/Info.plist
	cp models/weights.bin models/weights.json $(BUNDLE)/Contents/Resources/model/
	cp third_party/rife/LICENSE $(BUNDLE)/Contents/Resources/RIFE-LICENSE.txt
	cp third_party/openfx/LICENSE $(BUNDLE)/Contents/Resources/OpenFX-LICENSE.txt
	codesign --force --sign - $(BUNDLE)

clean:
	rm -rf build

.PHONY: all test plugin clean

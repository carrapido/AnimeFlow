#import <Foundation/Foundation.h>

#include <cstdio>
#include <cstring>
#include <dlfcn.h>

#include "ofxCore.h"

int main() {
    @autoreleasepool {
        void *library = dlopen("build/AnimeFlow.ofx.bundle/Contents/MacOS/AnimeFlow.ofx", RTLD_NOW | RTLD_LOCAL);
        if (!library) {
            printf("FAIL the plugin loads: %s\n", dlerror());
            return 1;
        }
        auto count = reinterpret_cast<int (*)()>(dlsym(library, "OfxGetNumberOfPlugins"));
        auto plugin = reinterpret_cast<OfxPlugin *(*)(int)>(dlsym(library, "OfxGetPlugin"));
        const bool identified = count() == 1 && std::strcmp(plugin(0)->pluginIdentifier, "com.crpd.AnimeFlow") == 0;
        printf("%s the bundle exposes AnimeFlow\n", identified ? "PASS" : "FAIL");
        NSURL *model = [[NSBundle bundleForClass:NSClassFromString(@"FlowRenderer")].resourceURL URLByAppendingPathComponent:@"model/weights.bin"];
        const bool found = [model checkResourceIsReachableAndReturnError:nil];
        printf("%s the plugin finds its model inside the bundle\n", found ? "PASS" : "FAIL");
        return identified && found ? 0 : 1;
    }
}

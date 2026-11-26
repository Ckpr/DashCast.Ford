#import "LocalAudioControl.h"
#import <TargetConditionals.h>
#import <objc/message.h>
#include <math.h>
#include <stdbool.h>
#include <string.h>

static BOOL VolumeFailure(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"TDSCarKit.LocalAudio" code:1
        userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}

static id VolumeController(void) {
    Class cls = NSClassFromString(@"AVSystemController");
    if (!cls) {
        for (NSString *path in @[@"/System/Library/PrivateFrameworks/Celestial.framework",
                                @"/System/Library/PrivateFrameworks/MediaExperience.framework",
                                @"/System/Library/Frameworks/AVFAudio.framework"]) {
            [[NSBundle bundleWithPath:path] load];
            cls = NSClassFromString(@"AVSystemController");
            if (cls) break;
        }
    }
    SEL shared = NSSelectorFromString(@"sharedAVSystemController");
    NSMethodSignature *signature = [cls methodSignatureForSelector:shared];
    if (!cls || ![cls respondsToSelector:shared] || signature.numberOfArguments != 2 ||
        strcmp(signature.methodReturnType, @encode(id)) != 0) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(cls, shared);
}

static BOOL HasVolumeMethod(id object, SEL selector, const char *valueType) {
    NSMethodSignature *signature = [object methodSignatureForSelector:selector];
    if (![object respondsToSelector:selector] || signature.numberOfArguments != 4) return NO;
    const char *result = signature.methodReturnType;
    return (strcmp(result, @encode(bool)) == 0 || strcmp(result, @encode(BOOL)) == 0) &&
        strcmp([signature getArgumentTypeAtIndex:2], valueType) == 0 &&
        [signature getArgumentTypeAtIndex:3][0] == '@';
}

@implementation LocalAudioControl
+ (BOOL)readVolume:(float *)volume error:(NSError **)error {
#if TARGET_OS_MACCATALYST || TARGET_OS_SIMULATOR || TARGET_OS_OSX
    return VolumeFailure(error, @"本机媒体音量控制需要真实 iPhone。");
#else
    @try {
        id controller = VolumeController();
        SEL selector = NSSelectorFromString(@"getVolume:forCategory:");
        if (!controller || !HasVolumeMethod(controller, selector, @encode(float *)))
            return VolumeFailure(error, @"当前 iOS 未提供可用的本机媒体音量读取接口。");
        float value = 0;
        bool success = ((bool (*)(id, SEL, float *, id))objc_msgSend)(controller, selector, &value, @"Audio/Video");
        if (!success || !isfinite(value) || value < 0 || value > 1)
            return VolumeFailure(error, @"系统未返回有效的媒体音量。");
        if (volume) *volume = value;
        return YES;
    } @catch (NSException *exception) {
        return VolumeFailure(error, @"本机媒体音量读取接口调用失败。");
    }
#endif
}
+ (BOOL)setVolume:(float)volume error:(NSError **)error {
    if (!isfinite(volume) || volume < 0 || volume > 1) return VolumeFailure(error, @"媒体音量必须在 0～1 之间。");
#if TARGET_OS_MACCATALYST || TARGET_OS_SIMULATOR || TARGET_OS_OSX
    return VolumeFailure(error, @"本机媒体音量控制需要真实 iPhone。");
#else
    @try {
        id controller = VolumeController();
        SEL selector = NSSelectorFromString(@"setVolumeTo:forCategory:");
        if (!controller || !HasVolumeMethod(controller, selector, @encode(float)))
            return VolumeFailure(error, @"当前 iOS 未提供可用的本机媒体音量设置接口。");
        bool success = ((bool (*)(id, SEL, float, id))objc_msgSend)(controller, selector, volume, @"Audio/Video");
        return success ? YES : VolumeFailure(error, @"系统拒绝了本机媒体音量请求。");
    } @catch (NSException *exception) {
        return VolumeFailure(error, @"本机媒体音量设置接口调用失败。");
    }
#endif
}
@end

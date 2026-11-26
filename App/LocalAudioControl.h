#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
/// 个人签名版本的本机媒体音量桥接；运行时检查接口，不改变音频输出路由。
@interface LocalAudioControl : NSObject
+ (BOOL)readVolume:(float *)volume error:(NSError * _Nullable * _Nullable)error;
+ (BOOL)setVolume:(float)volume error:(NSError * _Nullable * _Nullable)error;
@end
NS_ASSUME_NONNULL_END

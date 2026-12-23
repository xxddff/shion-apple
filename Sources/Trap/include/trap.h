#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
/// 跑一段代码。抛了 ObjC 异常就返回说明，没抛返回 nil。
NSString *_Nullable TrapRun(void (NS_NOESCAPE ^block)(void));
NS_ASSUME_NONNULL_END

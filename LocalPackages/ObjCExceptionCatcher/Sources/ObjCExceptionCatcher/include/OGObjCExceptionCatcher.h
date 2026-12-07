#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The error domain of an Objective-C exception caught by `OGObjCExceptionCatcher`.
FOUNDATION_EXPORT NSErrorDomain const OGObjCExceptionErrorDomain;
/// `userInfo` key: the exception's `name`.
FOUNDATION_EXPORT NSString * const OGObjCExceptionNameKey;
/// `userInfo` key: the exception's `reason`, when it has one.
FOUNDATION_EXPORT NSString * const OGObjCExceptionReasonKey;

/// Runs a block and reports an Objective-C exception raised inside it as an error.
///
/// Swift sees `try OGObjCExceptionCatcher.perform { … }`. Use it only around a single framework
/// call that is documented (or known) to raise for a refused request, never around Swift code:
/// unwinding through Swift frames skips their cleanup.
@interface OGObjCExceptionCatcher : NSObject

+ (BOOL)performBlock:(NS_NOESCAPE void (^)(void))block
               error:(NSError * _Nullable * _Nullable)error NS_SWIFT_NAME(perform(_:));

@end

NS_ASSUME_NONNULL_END

#import "OGObjCExceptionCatcher.h"

NSErrorDomain const OGObjCExceptionErrorDomain = @"OGObjCExceptionErrorDomain";
NSString * const OGObjCExceptionNameKey = @"OGObjCExceptionName";
NSString * const OGObjCExceptionReasonKey = @"OGObjCExceptionReason";

@implementation OGObjCExceptionCatcher

+ (BOOL)performBlock:(NS_NOESCAPE void (^)(void))block error:(NSError **)error {
    @try {
        block();
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            NSMutableDictionary *info = [NSMutableDictionary dictionary];
            info[OGObjCExceptionNameKey] = exception.name;
            if (exception.reason) {
                info[OGObjCExceptionReasonKey] = exception.reason;
                info[NSLocalizedDescriptionKey] = exception.reason;
            }
            *error = [NSError errorWithDomain:OGObjCExceptionErrorDomain code:1 userInfo:info];
        }
        return NO;
    }
}

@end

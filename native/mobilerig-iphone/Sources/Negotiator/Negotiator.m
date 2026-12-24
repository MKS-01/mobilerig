#import "Negotiator.h"
#import <dlfcn.h>

// Read from the class itself with the Objective-C runtime. Each error must be given a place: Apple's code writes
// it without looking.
@protocol AppleNegotiator
- (nullable id)initWithMode:(NSInteger)mode options:(NSDictionary *)options error:(NSError **)error;
- (nullable id)initWithOffer:(NSData *)offer options:(NSDictionary *)options error:(NSError **)error;
- (nullable NSData *)offer;
- (nullable NSData *)answer;
- (BOOL)setAnswer:(NSData *)answer withError:(NSError **)error;
- (nullable NSDictionary *)generateMediaStreamInitOptionsWithError:(NSError **)error;
- (nullable id)generateMediaStreamConfigurationWithError:(NSError **)error;
@end

// AVCMediaStreamNegotiatorSettingsCoreDeviceScreenSharing.
static const NSInteger coreDeviceScreenSharing = 5;

static Class negotiatorClass(void) {
    static Class found;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/AVConference.framework/AVConference", RTLD_NOW);
        Class type = NSClassFromString(@"AVCMediaStreamNegotiator");
        for (NSString *name in @[
                 @"initWithMode:options:error:", @"initWithOffer:options:error:", @"offer", @"answer", @"setAnswer:withError:",
                 @"generateMediaStreamInitOptionsWithError:", @"generateMediaStreamConfigurationWithError:"
             ]) {
            if (![type instancesRespondToSelector:NSSelectorFromString(name)]) return;
        }
        found = type;
    });
    return found;
}

@implementation Negotiator {
    id<AppleNegotiator> _apple;
}

+ (Negotiator *)make {
    Class type = negotiatorClass();
    if (!type) return nil;
    Negotiator *made = [[super alloc] init];
    NSError *error;
    made->_apple = [(id<AppleNegotiator>)[type alloc] initWithMode:coreDeviceScreenSharing options:@{} error:&error];
    made->_offer = [made->_apple offer];
    made->_options = [made->_apple generateMediaStreamInitOptionsWithError:&error];
    return made->_offer && made->_options ? made : nil;
}

- (BOOL)accept:(NSData *)answer {
    NSError *error;
    @try {
        if (![_apple setAnswer:answer withError:&error]) return NO;
        id config = [_apple generateMediaStreamConfigurationWithError:&error];
        if (!config) return NO;
        _macSource = [[config valueForKey:@"localSSRC"] unsignedIntValue];
        _phoneSource = [[config valueForKey:@"remoteSSRC"] unsignedIntValue];
        _payload = [[config valueForKey:@"rxPayloadType"] unsignedCharValue];
        _hasLongTermReferences = [[config valueForKeyPath:@"video.ltrpEnabled"] boolValue];
        return YES;
    } @catch (NSException *exception) {
        // A key this macOS no longer has.
        return NO;
    }
}

+ (NSData *)answerTo:(NSData *)offer {
    NSError *error;
    id<AppleNegotiator> phone = [(id<AppleNegotiator>)[negotiatorClass() alloc] initWithOffer:offer options:@{} error:&error];
    return [phone answer];
}

@end

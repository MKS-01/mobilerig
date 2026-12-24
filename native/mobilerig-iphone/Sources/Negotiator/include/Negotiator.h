#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// macOS's own media negotiator (AVConference, private), for a screen that CoreDevice shares. It writes the
/// offer and reads the phone's answer, so no byte of either is ours.
@interface Negotiator : NSObject

/// Nil when this macOS has no such negotiator.
+ (nullable Negotiator *)make;
- (instancetype)init NS_UNAVAILABLE;

@property (readonly) NSData *offer;
/// What the phone needs besides the offer.
@property (readonly) NSDictionary<NSString *, id> *options;

/// False for an answer that does not fit the offer. The numbers below are known once this is true.
- (BOOL)accept:(NSData *)answer;

@property (readonly) uint32_t macSource;
@property (readonly) uint32_t phoneSource;
@property (readonly) uint8_t payload;
/// Long-term reference pictures, which need acknowledging.
@property (readonly) BOOL hasLongTermReferences;

/// What a phone would answer: for the tests, which have none.
+ (nullable NSData *)answerTo:(NSData *)offer NS_SWIFT_NAME(answer(to:));

@end

NS_ASSUME_NONNULL_END

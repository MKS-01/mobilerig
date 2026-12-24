#import "SimBridge.h"

#import <IOKit/IOCFSerialize.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <objc/message.h>
#import <stdatomic.h>
#import <xpc/xpc.h>

// The private calls used, declared by hand. Checked against Xcode 27.1.
@interface NSObject (LSPrivate)
+ (id)sharedServiceContextForDeveloperDir:(NSString *)dir error:(NSError **)error;
- (id)defaultDeviceSetWithError:(NSError **)error;
- (NSArray *)devices;
- (NSUUID *)UDID;
- (id)io;
- (NSArray *)ioPorts;
- (id)descriptor;
- (unsigned short)displayClass;
- (IOSurface *)framebufferSurface;
- (id)screenProperties;
- (mach_port_t)lookup:(NSString *)name error:(NSError **)error;
- (void)registerCallbackWithUUID:(NSUUID *)uuid
        ioSurfacesChangeCallback:(void (^)(IOSurface *, IOSurface *))callback;
- (void)registerCallbackWithUUID:(NSUUID *)uuid
        damageRectanglesCallback:(void (^)(NSArray *))callback;
- (instancetype)initWithDevice:(id)device error:(NSError **)error;
- (void)sendWithMessage:(void *)message
           freeWhenDone:(BOOL)free
        completionQueue:(dispatch_queue_t)queue
             completion:(void (^)(NSError *))completion;
@end

// Argument order read from SimulatorKit's code. NULL means the event was dropped: a drag
// within 16 ms of the last one.
typedef void *(*TouchMessage)(CGPoint *one, CGPoint *two, uint32_t target, NSUInteger eventType,
                              uint64_t edge, CGSize size);
typedef void *(*ButtonMessage)(uint32_t button, uint32_t direction, uint32_t target);
typedef void *(*KeyMessage)(uint32_t usage, uint32_t direction);

static const uint32_t kTargetScreen = 0x32;
static const uint32_t kTargetButtons = 0x33;
static const uint32_t kButtonHome = 0x0;
static const uint32_t kDown = 1;
static const uint32_t kUp = 2;

static NSError *fail(NSString *text) {
    return [NSError errorWithDomain:@"mobilerig" code:1 userInfo:@{NSLocalizedDescriptionKey : text}];
}

static uint32_t screenID(id display) {
    if (![display respondsToSelector:@selector(screenProperties)]) return 0;
    id props = [display screenProperties];
    SEL sel = NSSelectorFromString(@"screenID");
    if (![props respondsToSelector:sel]) return 0;
    return ((uint32_t (*)(id, SEL))objc_msgSend)(props, sel);
}

static void sendEvent(xpc_connection_t link, const char *type, xpc_object_t payload) {
    xpc_object_t message = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_string(message, "messageType", type);
    xpc_dictionary_set_value(message, "payload", payload);
    xpc_connection_send_message(link, message);
}

@implementation LSSimulator {
    id _device;
    NSArray *_displays;
    id _hid;
    /// The other screens' touches. Only the cover's go by `_hid`.
    xpc_connection_t _digitizer;
    atomic_bool _digitizerEnded;
    /// Where the finger went down: it is lifted there, also after a fold.
    NSInteger _touched;
    dispatch_queue_t _hidQueue;
    TouchMessage _touch;
    ButtonMessage _button;
    KeyMessage _key;
}

+ (instancetype)openUDID:(NSString *)udid developerDir:(NSString *)dir error:(NSError **)error {
    NSString *kit = [[dir stringByDeletingLastPathComponent]
        stringByAppendingPathComponent:@"SharedFrameworks/SimulatorKit.framework/SimulatorKit"];
    void *core = dlopen(
        "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator", RTLD_NOW);
    void *sk = dlopen(kit.fileSystemRepresentation, RTLD_NOW);
    if (!core || !sk) {
        if (error) *error = fail(@"Xcode's simulator frameworks did not load");
        return nil;
    }
    Class context = NSClassFromString(@"SimServiceContext");
    if (![context respondsToSelector:@selector(sharedServiceContextForDeveloperDir:error:)]) {
        if (error) *error = fail(@"this Xcode's CoreSimulator is not one mobilerigd knows");
        return nil;
    }
    id set = [[context sharedServiceContextForDeveloperDir:dir error:error]
        defaultDeviceSetWithError:error];
    if (!set) return nil;

    LSSimulator *me = [LSSimulator new];
    for (id device in [set devices]) {
        if ([[[device UDID] UUIDString] isEqualToString:udid]) me->_device = device;
    }
    if (!me->_device) {
        if (error) *error = fail(@"no such simulator");
        return nil;
    }
    NSMutableArray *displays = [NSMutableArray array];
    for (id port in [[me->_device io] ioPorts]) {
        id d = [port descriptor];
        if (![d respondsToSelector:@selector(framebufferSurface)]) continue;
        if (![d respondsToSelector:@selector(state)]) continue;
        id state = ((id(*)(id, SEL))objc_msgSend)(d, @selector(state));
        // Class 0 is a built-in screen; the others are external displays and CarPlay.
        if ([state respondsToSelector:@selector(displayClass)] && [state displayClass] == 0) [displays addObject:d];
    }
    [displays sortUsingComparator:^(id a, id b) { return [@(screenID(a)) compare:@(screenID(b))]; }];
    me->_displays = displays;
    if (!displays.count) {
        if (error) *error = fail(@"the simulator has no screen yet");
        return nil;
    }

    me->_touch = (TouchMessage)dlsym(sk, "IndigoHIDMessageForMouseNSEvent");
    me->_button = (ButtonMessage)dlsym(sk, "IndigoHIDMessageForButton");
    me->_key = (KeyMessage)dlsym(sk, "IndigoHIDMessageForKeyboardArbitrary");
    Class client = NSClassFromString(@"SimulatorKit.SimDeviceLegacyHIDClient");
    if (!me->_touch || !me->_button || !me->_key || !client) {
        if (error) *error = fail(@"this Xcode's SimulatorKit is not one mobilerigd knows");
        return nil;
    }
    me->_hid = [[client alloc] initWithDevice:me->_device error:error];
    if (!me->_hid) return nil;
    me->_hidQueue = dispatch_queue_create("mobilerig.hid", DISPATCH_QUEUE_SERIAL);
    return me;
}

- (void)startOnQueue:(dispatch_queue_t)queue
           onSurface:(void (^)(NSInteger, IOSurface *))onSurface
            onDamage:(void (^)(NSInteger))onDamage {
    [_displays enumerateObjectsUsingBlock:^(id display, NSUInteger i, BOOL *stop) {
        NSInteger screen = (NSInteger)i;
        [display registerCallbackWithUUID:[NSUUID UUID]
                 ioSurfacesChangeCallback:^(IOSurface *surface, IOSurface *masked) {
                     if (surface) dispatch_async(queue, ^{ onSurface(screen, surface); });
                 }];
        [display registerCallbackWithUUID:[NSUUID UUID]
                 damageRectanglesCallback:^(NSArray *rects) {
                     dispatch_async(queue, ^{ onDamage(screen); });
                 }];
        IOSurface *now = [display framebufferSurface];
        if (now) dispatch_async(queue, ^{ onSurface(screen, now); });
    }];
}

- (NSInteger)screens {
    return (NSInteger)_displays.count;
}

- (NSInteger)uiOrientation {
    id display = _displays[self.shown];
    if (![display respondsToSelector:@selector(screenProperties)]) return 0;
    id props = [display screenProperties];
    SEL sel = NSSelectorFromString(@"uiOrientation");
    if (![props respondsToSelector:sel]) return 0;
    return ((unsigned int (*)(id, SEL))objc_msgSend)(props, sel);
}

- (void)send:(void *)message {
    if (!message) return;
    [_hid sendWithMessage:message
             freeWhenDone:YES
          completionQueue:_hidQueue
               completion:^(NSError *error) {
                   if (error) fprintf(stderr, "input was not delivered\n");
               }];
}

- (void)touch:(LSTouchPhase)phase x:(double)x y:(double)y {
    static const NSUInteger types[] = {1, 6, 2};  // NSEventType left mouse down, dragged, up
    if (phase == LSTouchDown) _touched = self.shown;
    if (_touched > 0) {
        [self touchOther:phase x:x y:y];
        return;
    }
    CGPoint p = CGPointMake(x, y);
    [self send:_touch(&p, NULL, kTargetScreen, types[phase], 0, CGSizeMake(1, 1))];
}

// The address `_hid` uses is the cover's, and a wrong one ends the simulator's input service. So the other
// screens take CoreDevice's own touch message, which names the screen by its number.
- (void)touchOther:(LSTouchPhase)phase x:(double)x y:(double)y {
    // A link that ended is made again, but not in the middle of a touch.
    if (phase == LSTouchDown && (!_digitizer || atomic_load(&_digitizerEnded))) {
        if (_digitizer) xpc_connection_cancel(_digitizer);
        atomic_store(&_digitizerEnded, false);
        _digitizer = [self connectTo:@"digitizer" ended:^{ atomic_store(&self->_digitizerEnded, true); }];
    }
    if (!_digitizer) return;
    xpc_object_t point = xpc_dictionary_create(NULL, NULL, 0), payload = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_double(point, "x", x);
    xpc_dictionary_set_double(point, "y", y);
    xpc_dictionary_set_value(payload, "pointOne", point);
    xpc_dictionary_set_uint64(payload, "eventType", (uint64_t)phase);  // start, position, end
    xpc_dictionary_set_uint64(payload, "edge", 0);
    xpc_dictionary_set_uint64(payload, "target", screenID(_displays[_touched]));
    sendEvent(_digitizer, "IndigoDigitizerEvent", payload);
}

- (BOOL)setHinge:(double)degrees {
    if (_displays.count < 2) return NO;
    // What Xcode's own fold slider sends; iOS's locationd turns it into the hinge's angle.
    return [self control:@"hinge-slider-control" type:@"range" value:@(degrees)];
}

/// One of the controls Xcode has over a foldable's motion sensors.
- (BOOL)control:(NSString *)source type:(NSString *)type value:(id)value {
    xpc_connection_t hinge = [self connectTo:@"vendordefined" ended:^{}];
    if (!hinge) return NO;
    NSDictionary *slider = @{
        @"provider" : @"com.apple.Virtualization.VirtualMachines",
        @"source" : source,
        @"type" : type,
        @"value" : value,
    };
    NSData *data = CFBridgingRelease(IOCFSerialize((__bridge CFTypeRef)slider, kIOCFSerializeToBinary));
    if (!data) return NO;
    xpc_object_t payload = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_uint64(payload, "usagePage", 0xff61);
    xpc_dictionary_set_uint64(payload, "usage", 0x5b);
    xpc_dictionary_set_uint64(payload, "version", 0);
    xpc_dictionary_set_data(payload, "data", data.bytes, data.length);
    sendEvent(hinge, "IndigoVendorDefinedEvent", payload);
    // What was set stays when the link goes; the link must outlive the event's way through iOS.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), _hidQueue, ^{ xpc_connection_cancel(hinge); });
    return YES;
}

/// A link to one of CoreDevice's input services inside the simulator, or nil.
- (xpc_connection_t)connectTo:(NSString *)service ended:(void (^)(void))ended {
    static xpc_endpoint_t (*endpoint)(mach_port_t);
    static void (*simToHost)(xpc_connection_t);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        endpoint = dlsym(RTLD_DEFAULT, "xpc_endpoint_create_mach_port_4sim");
        simToHost = dlsym(RTLD_DEFAULT, "xpc_connection_enable_sim2host_4sim");
    });
    if (!endpoint || !simToHost || ![_device respondsToSelector:@selector(lookup:error:)]) return nil;
    NSString *name = [@"com.apple.coredevice.feature.remote.hid." stringByAppendingString:service];
    mach_port_t port = [_device lookup:name error:nil];
    if (port == MACH_PORT_NULL) return nil;
    xpc_endpoint_t end = endpoint(port);
    if (!end) return nil;
    xpc_connection_t link = xpc_connection_create_from_endpoint(end);
    // Without this every message is dropped, and nothing says so.
    simToHost(link);
    xpc_connection_set_event_handler(link, ^(xpc_object_t event) {
        if (xpc_get_type(event) == XPC_TYPE_ERROR) ended();
    });
    xpc_connection_resume(link);
    return link;
}

- (void)keyUsage:(uint32_t)usage down:(BOOL)down {
    [self send:_key(usage, down ? kDown : kUp)];
}

- (void)homeDown:(BOOL)down {
    [self send:_button(kButtonHome, down ? kDown : kUp, kTargetButtons)];
}

- (BOOL)setDeviceOrientation:(uint32_t)orientation {
    // A foldable takes its orientation from its motion sensors, and ignores the GSEvent below.
    if (_displays.count > 1) {
        NSString *name = orientation == 3 ? @"landscape-left" : orientation == 4 ? @"landscape-right" : @"portrait";
        return [self control:@"orientation-picker-control" type:@"enum" value:name];
    }
    // A GSEvent to SpringBoard's workspace port: what Simulator.app's Rotate menu sends.
    if (![_device respondsToSelector:@selector(lookup:error:)]) return NO;
    mach_port_t port = [_device lookup:@"PurpleWorkspacePort" error:nil];
    if (port == MACH_PORT_NULL) return NO;
    _Alignas(8) uint8_t buf[112] = {0};
    mach_msg_header_t *h = (mach_msg_header_t *)buf;
    h->msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_COPY_SEND, 0);
    h->msgh_size = 108;
    h->msgh_remote_port = port;
    h->msgh_id = 0x7B;
    *(uint32_t *)(buf + 0x18) = 50 | 0x20000;  // device orientation changed, sent by the host
    *(uint32_t *)(buf + 0x48) = 4;             // bytes of record data that follow
    *(uint32_t *)(buf + 0x4C) = orientation;
    kern_return_t kr = mach_msg(h, MACH_SEND_MSG | MACH_SEND_TIMEOUT, h->msgh_size, 0,
                                MACH_PORT_NULL, 500, MACH_PORT_NULL);
    mach_port_deallocate(mach_task_self(), port);
    return kr == KERN_SUCCESS;
}

@end

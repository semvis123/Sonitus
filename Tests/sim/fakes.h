// Fake headphones and the Control Center objects that show them, shared by the simulator tests.
// Everything apart from the headphones themselves is Apple's code.
#import <Foundation/Foundation.h>
#import <ExternalAccessory/ExternalAccessory.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

@interface AVOutputDevice : NSObject
- (id)availableBluetoothListeningModes;
- (id)currentBluetoothListeningMode;
- (BOOL)setCurrentBluetoothListeningMode:(id)mode error:(id *)error;
@end

static NSString *const kNormal = @"AVOutputDeviceBluetoothListeningModeNormal";
static NSString *const kNC = @"AVOutputDeviceBluetoothListeningModeActiveNoiseCancellation";
static NSString *const kTransparency = @"AVOutputDeviceBluetoothListeningModeAudioTransparency";

static NSString *protocolName;
static NSInputStream *headphonesEnd;
static BOOL slowHeadphones;   // no room for a command until the headphones have read what is already there
static const uint8_t kFiller = 0xff;
static int fillerBytes;

// ---- fake headphones ----
static id fakeName(id self, SEL _cmd) { return objc_getAssociatedObject(self, "name"); }
static id fakeID(id self, SEL _cmd) { return @"AA:BB:CC:DD:EE:FF-tacl"; }
static id fakeMac(id self, SEL _cmd) { return @"AA:BB:CC:DD:EE:FF"; }
static id fakeProtocols(id self, SEL _cmd) { return @[ protocolName ]; }
static void ignoreSetter(id self, SEL _cmd, id value) {}
static void noDealloc(id self, SEL _cmd) {}

static id fakeAccessory;
static BOOL hookRanOnMainThread;
static id connectedAccessories(id self, SEL _cmd) { hookRanOnMainThread = NSThread.isMainThread; return @[ fakeAccessory ]; }

static id sessionInit(id self, SEL _cmd, EAAccessory *accessory, NSString *protocol) {
	CFReadStreamRef r1, r2; CFWriteStreamRef w1, w2;
	CFStreamCreateBoundPair(NULL, &r1, &w1, slowHeadphones ? 64 : 4096);   // tweak -> headphones
	CFStreamCreateBoundPair(NULL, &r2, &w2, 4096);   // headphones -> tweak
	headphonesEnd = (__bridge_transfer NSInputStream *)r1;
	[headphonesEnd open];
	if (slowHeadphones) {
		CFWriteStreamOpen(w1);
		for (fillerBytes = 0; CFWriteStreamCanAcceptBytes(w1); fillerBytes++) CFWriteStreamWrite(w1, &kFiller, 1);
	}
	objc_setAssociatedObject(self, "out", (__bridge_transfer id)w1, OBJC_ASSOCIATION_RETAIN);
	objc_setAssociatedObject(self, "in", (__bridge_transfer id)r2, OBJC_ASSOCIATION_RETAIN);
	objc_setAssociatedObject(self, "keep", (__bridge_transfer id)w2, OBJC_ASSOCIATION_RETAIN);
	return self;
}
static id sessionIn(id self, SEL _cmd) { return objc_getAssociatedObject(self, "in"); }
static id sessionOut(id self, SEL _cmd) { return objc_getAssociatedObject(self, "out"); }

static Class fakeClass(const char *superName, NSDictionary<NSString *, NSValue *> *methods) {
	Class super_ = objc_getClass(superName);
	NSString *name = [NSString stringWithFormat:@"Fake%s", superName];
	Class c = objc_getClass(name.UTF8String);
	if (!c) {
		c = objc_allocateClassPair(super_, name.UTF8String, 0);
		// key-value coding only accepts getters with the right signature
		for (NSString *sel in methods) class_addMethod(c, NSSelectorFromString(sel), (IMP)methods[sel].pointerValue, [sel hasSuffix:@":"] ? "v@:@" : "@@:");
		class_addMethod(c, sel_registerName("dealloc"), (IMP)noDealloc, "v@:");
		objc_registerClassPair(c);
	}
	return c;
}
static id subclassInstance(const char *superName, NSDictionary<NSString *, NSValue *> *methods) {
	return (__bridge_transfer id)(__bridge void *)class_createInstance(fakeClass(superName, methods), 0);
}
#define IMPV(f) [NSValue valueWithPointer:(void *)f]

// [[cls alloc] init...] with the ownership rules of init, which can return another object or nil
static id create(const char *cls, const char *init, id a, id b) {
	Class c = objc_getClass(cls);
	if (![c instancesRespondToSelector:sel_registerName(init)]) { NSLog(@"-[%s %s] does not exist", cls, init); return nil; }
	void *raw = (__bridge_retained void *)[c alloc];
	return (__bridge_transfer id)((void *(*)(void *, SEL, void *, void *))objc_msgSend)(raw, sel_registerName(init), (__bridge void *)a, (__bridge void *)b);
}

static BOOL sameObject(id self, SEL _cmd, id other) { return self == other; }

// a real AVOutputDevice backed by Apple's local device, that calls itself something else
static AVOutputDevice *device(NSString *name) {
	Class c = fakeClass("AVOutputDevice", @{ @"name": IMPV(fakeName), @"ID": IMPV(fakeID) });
	class_addMethod(c, @selector(isEqual:), (IMP)sameObject, "B@:@");
	id impl = [objc_getClass("AVLocalOutputDeviceImpl") new], d = nil;
	for (NSString *init in @[ @"initWithOutputDeviceImpl:commChannelManager:", @"initWithOutputDeviceImpl:" ]) {
		if (impl && !d && [c instancesRespondToSelector:NSSelectorFromString(init)]) d = create(class_getName(c), init.UTF8String, impl, nil);
	}
	if (!d) { NSLog(@"no way to initialise AVOutputDevice, using an empty one"); d = (__bridge_transfer id)(__bridge void *)class_createInstance(c, 0); }
	objc_setAssociatedObject(d, "name", name, OBJC_ASSOCIATION_RETAIN);
	CFBridgingRetain(d);
	return d;
}

static int spaceEvents;
static void (*originalHandleEvent)(id, SEL, NSStream *, NSStreamEvent);
static void handleEvent(id self, SEL _cmd, NSStream *stream, NSStreamEvent event) {
	if (event == NSStreamEventHasSpaceAvailable) spaceEvents++;
	originalHandleEvent(self, _cmd, stream, event);
}

static void connectFakeAccessory(void) {
	if (Method m = class_getInstanceMethod(objc_getClass("SessionController"), @selector(stream:handleEvent:))) *(IMP *)&originalHandleEvent = method_setImplementation(m, (IMP)handleEvent);
	fakeAccessory = subclassInstance("EAAccessory", @{ @"macAddress": IMPV(fakeMac), @"protocolStrings": IMPV(fakeProtocols), @"setDelegate:": IMPV(ignoreSetter) });
	CFBridgingRetain(fakeAccessory);
	method_setImplementation(class_getInstanceMethod(objc_getClass("EAAccessoryManager"), @selector(connectedAccessories)), (IMP)connectedAccessories);
	Class es = objc_getClass("EASession");
	method_setImplementation(class_getInstanceMethod(es, @selector(initWithAccessory:forProtocol:)), (IMP)sessionInit);
	method_setImplementation(class_getInstanceMethod(es, @selector(inputStream)), (IMP)sessionIn);
	method_setImplementation(class_getInstanceMethod(es, @selector(outputStream)), (IMP)sessionOut);
}

// everything that arrives, including what follows shortly after the first bytes
static NSString *received(NSTimeInterval timeout) {
	NSMutableString *hex = [NSMutableString string];
	NSDate *end = [NSDate dateWithTimeIntervalSinceNow:timeout];
	BOOL started = NO;
	while (end.timeIntervalSinceNow > 0) {
		[[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
		while (headphonesEnd.hasBytesAvailable) {
			uint8_t buf[64]; NSInteger n = [headphonesEnd read:buf maxLength:sizeof(buf)];
			if (n <= 0) break;
			for (NSInteger i = 0; i < n; i++) if (buf[i] != kFiller) [hex appendFormat:@"%02x", buf[i]];
		}
		if (hex.length && !started) { started = YES; end = [NSDate dateWithTimeIntervalSinceNow:0.15]; }
	}
	return hex;
}

static id send(id target, const char *sel) {
	SEL s = sel_registerName(sel);
	return [target respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(target, s) : nil;
}
// Stands in where the simulator has no audio context: answers nil / 0 to everything a real one can be asked
@interface EmptyContext : NSObject
@end
@implementation EmptyContext
- (NSMethodSignature *)methodSignatureForSelector:(SEL)sel { return [super methodSignatureForSelector:sel] ?: [objc_getClass("AVOutputContext") instanceMethodSignatureForSelector:sel]; }
- (void)forwardInvocation:(NSInvocation *)invocation {
	uint8_t zero[64] = {};
	if (invocation.methodSignature.methodReturnLength) [invocation setReturnValue:zero];
}
@end

// ---- the system's route controller, with our headphones as the current output ----
static id fakeRoute, fakeAsset;
static id currentRoute(id self, SEL _cmd) { return fakeRoute; }
static id currentAsset(id self, SEL _cmd) { return fakeAsset; }
static id nothing(id self, SEL _cmd) { return nil; }

static id routeController(AVOutputDevice *avDevice) {
	for (NSString *path in @[ @"/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", @"/System/Library/Frameworks/MediaPlayer.framework/MediaPlayer",
		@"/System/Library/PrivateFrameworks/MediaControls.framework/MediaControls" ]) {
		if (!dlopen(path.UTF8String, RTLD_NOW)) NSLog(@"could not load %@: %s", path, dlerror());
	}
	const char *cls = "MRAVConcreteOutputDevice";
	Class mrClass = objc_getClass(cls);
	id mrDevice = nil;
	if ([mrClass instancesRespondToSelector:sel_registerName("initWithAVOutputDevice:outputContext:")]) {   // newer iOS insists on a context
		id context = nil;
		for (NSString *shared in @[ @"sharedSystemAudioContext", @"outputContext", @"auxiliaryOutputContext", @"sharedAudioPresentationOutputContext", @"iTunesAudioContext" ]) {
			if ((context = send(objc_getClass("AVOutputContext"), shared.UTF8String))) { NSLog(@"using +[AVOutputContext %@]", shared); break; }
		}
		if (!context) context = create("AVOutputContext", "init", nil, nil);
		if (!context) context = [EmptyContext new];
		NSLog(@"output context %@", context);
		CFBridgingRetain(context);
		mrDevice = create(cls, "initWithAVOutputDevice:outputContext:", avDevice, context);
	} else {
		for (NSString *init in @[ @"initWithAVOutputDevice:", @"initWithAVOutputDevice:sourceInfo:" ]) {
			if (!mrDevice && [mrClass instancesRespondToSelector:NSSelectorFromString(init)]) mrDevice = create(cls, init.UTF8String, avDevice, nil);
		}
	}
	if (!mrDevice) {
		unsigned count = 0;
		Method *methods = class_copyMethodList(mrClass, &count);
		for (unsigned i = 0; i < count; i++) if (strstr(sel_getName(method_getName(methods[i])), "init")) NSLog(@"%s has %s", cls, sel_getName(method_getName(methods[i])));
		return nil;
	}
	fakeRoute = create("MPAVOutputDeviceRoute", "initWithOutputDevices:", @[ mrDevice ], nil);
	fakeAsset = create("MRUOutputDeviceAsset", "initWithOutputDeviceRoute:", fakeRoute, nil);
	NSLog(@"device %@, route %@, asset %@", mrDevice, fakeRoute, fakeAsset);

	Class c = objc_allocateClassPair(objc_getClass("MRUSystemOutputDeviceRouteController"), "FakeRouteController", 0);
	for (NSString *sel in @[ @"primaryOutputDeviceRoute", @"systemOutputDeviceRoute" ]) class_addMethod(c, NSSelectorFromString(sel), (IMP)currentRoute, "@@:");
	for (NSString *sel in @[ @"primaryOutputDeviceAsset", @"systemOutputDeviceAsset", @"systemOutputDeviceAssetWithInCall" ]) class_addMethod(c, NSSelectorFromString(sel), (IMP)currentAsset, "@@:");
	for (NSString *sel in @[ @"secondaryOutputDeviceRoute", @"secondaryOutputDeviceAsset", @"updateOutputDevices", @"routeDidChangeNotification" ]) class_addMethod(c, NSSelectorFromString(sel), (IMP)nothing, "@@:");
	objc_registerClassPair(c);
	return [c new];
}

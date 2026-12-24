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
	CFStreamCreateBoundPair(NULL, &r1, &w1, 4096);   // tweak -> headphones
	CFStreamCreateBoundPair(NULL, &r2, &w2, 4096);   // headphones -> tweak
	headphonesEnd = (__bridge_transfer NSInputStream *)r1;
	[headphonesEnd open];
	objc_setAssociatedObject(self, "out", (__bridge_transfer id)w1, OBJC_ASSOCIATION_RETAIN);
	objc_setAssociatedObject(self, "in", (__bridge_transfer id)r2, OBJC_ASSOCIATION_RETAIN);
	objc_setAssociatedObject(self, "keep", (__bridge_transfer id)w2, OBJC_ASSOCIATION_RETAIN);
	return self;
}
static id sessionIn(id self, SEL _cmd) { return objc_getAssociatedObject(self, "in"); }
static id sessionOut(id self, SEL _cmd) { return objc_getAssociatedObject(self, "out"); }

static id subclassInstance(const char *superName, NSDictionary<NSString *, NSValue *> *methods) {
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
	return (__bridge_transfer id)(__bridge void *)class_createInstance(c, 0);
}
#define IMPV(f) [NSValue valueWithPointer:(void *)f]

static AVOutputDevice *device(NSString *name) {
	id d = subclassInstance("AVOutputDevice", @{ @"name": IMPV(fakeName), @"ID": IMPV(fakeID) });
	objc_setAssociatedObject(d, "name", name, OBJC_ASSOCIATION_RETAIN);
	CFBridgingRetain(d);
	return d;
}

static void connectFakeAccessory(void) {
	fakeAccessory = subclassInstance("EAAccessory", @{ @"macAddress": IMPV(fakeMac), @"protocolStrings": IMPV(fakeProtocols), @"setDelegate:": IMPV(ignoreSetter) });
	CFBridgingRetain(fakeAccessory);
	method_setImplementation(class_getInstanceMethod(objc_getClass("EAAccessoryManager"), @selector(connectedAccessories)), (IMP)connectedAccessories);
	Class es = objc_getClass("EASession");
	method_setImplementation(class_getInstanceMethod(es, @selector(initWithAccessory:forProtocol:)), (IMP)sessionInit);
	method_setImplementation(class_getInstanceMethod(es, @selector(inputStream)), (IMP)sessionIn);
	method_setImplementation(class_getInstanceMethod(es, @selector(outputStream)), (IMP)sessionOut);
}

static NSString *received(NSTimeInterval timeout) {
	NSMutableString *hex = [NSMutableString string];
	NSDate *end = [NSDate dateWithTimeIntervalSinceNow:timeout];
	while (end.timeIntervalSinceNow > 0 && !hex.length) {
		[[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
		while (headphonesEnd.hasBytesAvailable) {
			uint8_t buf[64]; NSInteger n = [headphonesEnd read:buf maxLength:sizeof(buf)];
			if (n <= 0) break;
			for (NSInteger i = 0; i < n; i++) [hex appendFormat:@"%02x", buf[i]];
		}
	}
	return hex;
}

static id send(id target, const char *sel) {
	SEL s = sel_registerName(sel);
	return [target respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(target, s) : nil;
}
static id sendWith(id target, const char *sel, id arg) { return ((id (*)(id, SEL, id))objc_msgSend)(target, sel_registerName(sel), arg); }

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
	Class mrClass = objc_getClass("MRAVConcreteOutputDevice");
	SEL withContext = sel_registerName("initWithAVOutputDevice:outputContext:"), withoutContext = sel_registerName("initWithAVOutputDevice:");
	id mrDevice = nil;
	if ([mrClass instancesRespondToSelector:withContext]) {   // newer iOS insists on a context
		id context = nil;
		for (NSString *shared in @[ @"sharedSystemAudioContext", @"outputContext", @"auxiliaryOutputContext", @"sharedAudioPresentationOutputContext", @"iTunesAudioContext" ]) {
			if ((context = send(objc_getClass("AVOutputContext"), shared.UTF8String))) { NSLog(@"using -[AVOutputContext %@]", shared); break; }
		}
		if (!context) CFBridgingRetain(context = subclassInstance("AVOutputContext", @{}));
		mrDevice = ((id (*)(id, SEL, id, id))objc_msgSend)([mrClass alloc], withContext, avDevice, context);
	} else if ([mrClass instancesRespondToSelector:withoutContext]) {
		mrDevice = ((id (*)(id, SEL, id))objc_msgSend)([mrClass alloc], withoutContext, avDevice);
	} else {
		unsigned count = 0;
		Method *methods = class_copyMethodList(mrClass, &count);
		for (unsigned i = 0; i < count; i++) if (strstr(sel_getName(method_getName(methods[i])), "init")) NSLog(@"MRAVConcreteOutputDevice has %s", sel_getName(method_getName(methods[i])));
	}
	fakeRoute = sendWith([objc_getClass("MPAVOutputDeviceRoute") alloc], "initWithOutputDevices:", mrDevice ? @[ mrDevice ] : @[]);
	fakeAsset = sendWith([objc_getClass("MRUOutputDeviceAsset") alloc], "initWithOutputDeviceRoute:", fakeRoute);

	Class c = objc_allocateClassPair(objc_getClass("MRUSystemOutputDeviceRouteController"), "FakeRouteController", 0);
	for (NSString *sel in @[ @"primaryOutputDeviceRoute", @"systemOutputDeviceRoute" ]) class_addMethod(c, NSSelectorFromString(sel), (IMP)currentRoute, "@@:");
	for (NSString *sel in @[ @"primaryOutputDeviceAsset", @"systemOutputDeviceAsset", @"systemOutputDeviceAssetWithInCall" ]) class_addMethod(c, NSSelectorFromString(sel), (IMP)currentAsset, "@@:");
	for (NSString *sel in @[ @"secondaryOutputDeviceRoute", @"secondaryOutputDeviceAsset", @"updateOutputDevices", @"routeDidChangeNotification" ]) class_addMethod(c, NSSelectorFromString(sel), (IMP)nothing, "@@:");
	objc_registerClassPair(c);
	return [c new];
}

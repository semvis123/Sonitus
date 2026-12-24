// Runs inside an iOS Simulator runtime with the real tweak dylib loaded.
// The system classes (AVOutputDevice, EAAccessoryManager) are Apple's; only the headphones are fake:
// a stub accessory whose EASession streams end in a buffer we can inspect.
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

static int failures = 0;
#define EXPECT(cond, ...) do { BOOL ok = (cond); if (!ok) failures++; printf("%s  %s\n", ok ? "ok  " : "FAIL", [NSString stringWithFormat:__VA_ARGS__].UTF8String); } while (0)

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
static id connectedAccessories(id self, SEL _cmd) { return @[ fakeAccessory ]; }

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
	Class c = objc_allocateClassPair(super_, [NSString stringWithFormat:@"Fake%s", superName].UTF8String, 0) ?: objc_getClass([NSString stringWithFormat:@"Fake%s", superName].UTF8String);
	for (NSString *sel in methods) class_addMethod(c, NSSelectorFromString(sel), (IMP)methods[sel].pointerValue, "@@:@");
	class_addMethod(c, sel_registerName("dealloc"), (IMP)noDealloc, "v@:");
	return (__bridge_transfer id)(__bridge void *)class_createInstance(c, 0);
}
#define IMPV(f) [NSValue valueWithPointer:(void *)f]

static AVOutputDevice *device(NSString *name) {
	id d = subclassInstance("AVOutputDevice", @{ @"name": IMPV(fakeName), @"ID": IMPV(fakeID) });
	objc_setAssociatedObject(d, "name", name, OBJC_ASSOCIATION_RETAIN);
	CFBridgingRetain(d);
	return d;
}

// ---- Control Center's own logic, fed with our device ----
// Answers with the route it was given and nil / 0 to everything else MediaControls asks for.
@interface FakeRouteController : NSObject
@property (nonatomic, strong) id primaryOutputDeviceRoute;
@end
@implementation FakeRouteController
- (void)addObserver:(id)observer {}
- (void)add:(id)observer {}
- (void)removeObserver:(id)observer {}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)sel {
	return [super methodSignatureForSelector:sel] ?: [objc_getClass("MRUSystemOutputDeviceRouteController") instanceMethodSignatureForSelector:sel];
}
- (void)forwardInvocation:(NSInvocation *)invocation {
	uint8_t zero[64] = {};
	if (invocation.methodSignature.methodReturnLength) [invocation setReturnValue:zero];
	printf("      (MediaControls asked the route controller for %s)\n", sel_getName(invocation.selector));
}
@end

static id controlCenterModes(AVOutputDevice *avDevice, id *current) {
	dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
	dlopen("/System/Library/Frameworks/MediaPlayer.framework/MediaPlayer", RTLD_NOW);
	if (!dlopen("/System/Library/PrivateFrameworks/MediaControls.framework/MediaControls", RTLD_NOW)) printf("      %s\n", dlerror());
	typedef id (*Init)(id, SEL, id);
	Init init = (Init)objc_msgSend;
	id mrDevice = ((id (*)(id, SEL, id, id))objc_msgSend)([objc_getClass("MRAVConcreteOutputDevice") alloc], sel_registerName("initWithAVOutputDevice:outputContext:"), avDevice, nil);
	id route = init([objc_getClass("MPAVOutputDeviceRoute") alloc], sel_registerName("initWithOutputDevices:"), mrDevice ? @[ mrDevice ] : @[]);
	FakeRouteController *routes = [FakeRouteController new];
	routes.primaryOutputDeviceRoute = route;
	id controller = init([objc_getClass("MRUListeningModeController") alloc], sel_registerName("initWithOutputDeviceRouteController:"), routes);
	[[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2]];
	printf("      device %s, route %s, controller %s\n", [mrDevice description].UTF8String, [route description].UTF8String, [controller description].UTF8String);
	*current = [controller valueForKey:@"primaryListeningMode"];
	return [controller valueForKey:@"availablePrimaryListeningModes"];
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

static void closeSession(void) {
	id c = [objc_getClass("SessionController") performSelector:@selector(sharedController)];
	[c performSelector:@selector(closeSession)];
	headphonesEnd = nil;
}

int main(int argc, char **argv) {
	@autoreleasepool {
		printf("%s\n", NSProcessInfo.processInfo.operatingSystemVersionString.UTF8String);
		if (!dlopen(argv[1], RTLD_NOW)) { printf("FAIL  tweak did not load: %s\n", dlerror()); return 1; }

		Class dev = objc_getClass("AVOutputDevice");
		Dl_info info = {};
		dladdr((void *)class_getMethodImplementation(dev, @selector(availableBluetoothListeningModes)), &info);
		EXPECT(info.dli_fname && strstr(info.dli_fname, "Sonitus"), @"AVOutputDevice is hooked (class from %s, method from %s)", class_getImageName(dev) ?: "?", info.dli_fname ?: "?");

		AVOutputDevice *ours = device(@"WH-1000XM3");
		EXPECT([[ours availableBluetoothListeningModes] isEqual:(@[kNormal, kNC, kTransparency])], @"selected headphones offer Off / NC / Transparency");
		EXPECT([[ours currentBluetoothListeningMode] isEqual:kNormal], @"current mode starts at Off");

		id current = nil;
		NSArray *offered = controlCenterModes(ours, &current);
		EXPECT([[NSSet setWithArray:offered ?: @[]] isEqual:([NSSet setWithObjects:kNormal, kNC, kTransparency, nil])], @"Control Center offers all three modes: %@", [offered componentsJoinedByString:@", "]);
		EXPECT([current isEqual:kNormal], @"Control Center shows Off as current: %@", current);

		fakeAccessory = subclassInstance("EAAccessory", @{ @"macAddress": IMPV(fakeMac), @"protocolStrings": IMPV(fakeProtocols), @"setDelegate:": IMPV(ignoreSetter) });
		CFBridgingRetain(fakeAccessory);
		method_setImplementation(class_getInstanceMethod(objc_getClass("EAAccessoryManager"), @selector(connectedAccessories)), (IMP)connectedAccessories);
		Class es = objc_getClass("EASession");
		method_setImplementation(class_getInstanceMethod(es, @selector(initWithAccessory:forProtocol:)), (IMP)sessionInit);
		method_setImplementation(class_getInstanceMethod(es, @selector(inputStream)), (IMP)sessionIn);
		method_setImplementation(class_getInstanceMethod(es, @selector(outputStream)), (IMP)sessionOut);

		// frame = 3e | payload | checksum | 3c. Byte 2 is a sequence bit, so the Sony frames are compared without it and the checksum.
		struct { NSString *protocol, *mode, *match; } cases[] = {
			{ @"com.bose.bmap",  kNC,           @"^0106020101$" },
			{ @"com.bose.bmap",  kNormal,       @"^0106020100$" },
			{ @"com.bose.bmap",  kTransparency, @"^0106020103$" },
			{ @"com.bose.bmap2", kNC,           @"^010502020001$" },
			{ @"jp.co.sony.songpal.mdr.link",  kNC,           @"^3e0c0[01]000000086802110202010000..3c$" },
			{ @"jp.co.sony.songpal.mdr.link",  kNormal,       @"^3e0c0[01]0000000868020002.*3c$" },
			{ @"jp.co.sony.songpal.mdr.link2", kTransparency, @"^3e0c0[01]00000008681501010102.*3c$" },
		};
		for (BOOL background = NO, done = NO; !done; done = background, background = YES) {
			for (auto &c : cases) {
				protocolName = c.protocol;
				__block BOOL accepted = NO;
				if (background) {
					dispatch_semaphore_t done = dispatch_semaphore_create(0);
					dispatch_async(dispatch_queue_create("caller", NULL), ^{ accepted = [ours setCurrentBluetoothListeningMode:c.mode error:nil]; dispatch_semaphore_signal(done); });
					dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
				} else {
					accepted = [ours setCurrentBluetoothListeningMode:c.mode error:nil];
				}
				NSString *hex = received(3);
				BOOL match = [hex rangeOfString:c.match options:NSRegularExpressionSearch].location != NSNotFound;
				EXPECT(accepted && match, @"%@ caller, %@, %@ -> %@", background ? @"background" : @"main", c.protocol, [c.mode substringFromIndex:35], hex.length ? hex : @"nothing arrived");
				EXPECT([[ours currentBluetoothListeningMode] isEqual:c.mode], @"  current mode follows");
				closeSession();
			}
		}
		printf("%d failure(s)\n", failures);
	}
	return failures ? 1 : 0;
}

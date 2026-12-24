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
static NSMutableData *arrivedData;        // what the headphones received
static BOOL slowHeadphones;               // ready for a command only some time after the connection opened
static int hookCalls, spaceEvents;

// The output stream of a connected accessory, with the behaviour NSStream documents: it tells its delegate on the
// run loop it was scheduled in when it has space, and again after every write.
@interface HeadphonesStream : NSObject
@end
@implementation HeadphonesStream { __weak id<NSStreamDelegate> _to; CFRunLoopRef _loop; BOOL _space, _closed; }
- (void)setDelegate:(id<NSStreamDelegate>)delegate { _to = delegate; }
- (id<NSStreamDelegate>)delegate { return _to; }
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode { _loop = (CFRunLoopRef)CFRetain(loop.getCFRunLoop); }
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode { }
- (void)open {
	if (!slowHeadphones) { [self ready]; return; }
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_global_queue(0, 0), ^{ [self ready]; });
}
- (void)ready {
	@synchronized (self) { _space = !_closed; }
	if (!_loop) return;
	CFRunLoopPerformBlock(_loop, kCFRunLoopDefaultMode, ^{
		if (self->_closed) return;
		spaceEvents++;
		[self->_to stream:(NSStream *)self handleEvent:NSStreamEventHasSpaceAvailable];
	});
	CFRunLoopWakeUp(_loop);
}
- (void)close { @synchronized (self) { _closed = YES; _space = NO; } }
- (NSStreamStatus)streamStatus { return _closed ? NSStreamStatusClosed : NSStreamStatusOpen; }
- (BOOL)hasSpaceAvailable { @synchronized (self) { return _space; } }
- (NSInteger)write:(const uint8_t *)bytes maxLength:(NSUInteger)length {
	@synchronized (arrivedData) { [arrivedData appendBytes:bytes length:length]; }
	[self ready];
	return length;
}
@end

// ---- fake headphones ----
static id fakeName(id self, SEL _cmd) { return objc_getAssociatedObject(self, "name"); }
static id fakeID(id self, SEL _cmd) { return @"AA:BB:CC:DD:EE:FF-tacl"; }
static id fakeMac(id self, SEL _cmd) { return @"AA:BB:CC:DD:EE:FF"; }
static id fakeProtocols(id self, SEL _cmd) { return @[ protocolName ]; }
static BOOL headphonesConnected = YES;
static BOOL fakeConnected(id self, SEL _cmd) { return headphonesConnected; }
static void ignoreSetter(id self, SEL _cmd, id value) {}
static void noDealloc(id self, SEL _cmd) {}

static id fakeAccessory;
static BOOL hookRanOnMainThread, noAccessories;
static id connectedAccessories(id self, SEL _cmd) { hookCalls++; hookRanOnMainThread = NSThread.isMainThread; return noAccessories ? @[] : @[ fakeAccessory ]; }

static id sessionInit(id self, SEL _cmd, EAAccessory *accessory, NSString *protocol) {
	arrivedData = [NSMutableData data];
	objc_setAssociatedObject(self, "out", [HeadphonesStream new], OBJC_ASSOCIATION_RETAIN);
	objc_setAssociatedObject(self, "in", [NSInputStream inputStreamWithData:[NSData data]], OBJC_ASSOCIATION_RETAIN);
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

// answers nil / 0 to what another class can be asked
static NSMethodSignature *borrowedSignature(id self, SEL _cmd, SEL sel) {
	Class c = object_getClass(self);
	return [c instanceMethodSignatureForSelector:sel] ?: [objc_getAssociatedObject(c, "like") instanceMethodSignatureForSelector:sel];
}
static void answerZero(id self, SEL _cmd, NSInvocation *invocation) {
	uint8_t zero[64] = {};
	if (invocation.methodSignature.methodReturnLength) [invocation setReturnValue:zero];
}
static id newLike(const char *superName, const char *like) {
	NSString *name = [NSString stringWithFormat:@"Quiet%s", like];
	Class c = objc_getClass(name.UTF8String);
	if (!c && objc_getClass(superName)) {
		c = objc_allocateClassPair(objc_getClass(superName), name.UTF8String, 0);
		class_addMethod(c, @selector(methodSignatureForSelector:), (IMP)borrowedSignature, "@@::");
		class_addMethod(c, @selector(forwardInvocation:), (IMP)answerZero, "v@:@");
		objc_registerClassPair(c);
		objc_setAssociatedObject(c, "like", objc_getClass(like), OBJC_ASSOCIATION_ASSIGN);
	}
	return [c new];
}

static long long bluetooth(id self, SEL _cmd) { return 1; }
static BOOL sameObject(id self, SEL _cmd, id other) { return self == other; }

// a real AVOutputDevice backed by Apple's local device, that says it is a Bluetooth device with another name
static AVOutputDevice *device(NSString *name) {
	Class c = fakeClass("AVOutputDevice", @{ @"name": IMPV(fakeName), @"ID": IMPV(fakeID) });
	class_addMethod(c, @selector(isEqual:), (IMP)sameObject, "B@:@");
	class_addMethod(c, sel_registerName("deviceType"), (IMP)bluetooth, "q@:");
	id impl = newLike("AVLocalOutputDeviceImpl", "AVFigRouteDescriptorOutputDeviceImpl"), d = nil;
	for (NSString *init in @[ @"initWithOutputDeviceImpl:commChannelManager:", @"initWithOutputDeviceImpl:" ]) {
		if (impl && !d && [c instancesRespondToSelector:NSSelectorFromString(init)]) d = create(class_getName(c), init.UTF8String, impl, nil);
	}
	if (!d) { NSLog(@"no way to initialise AVOutputDevice, using an empty one"); d = (__bridge_transfer id)(__bridge void *)class_createInstance(c, 0); }
	objc_setAssociatedObject(d, "name", name, OBJC_ASSOCIATION_RETAIN);
	CFBridgingRetain(d);
	return d;
}

// follows a mode change through Apple's layers down to the hook
static void trace(const char *cls, const char *sel) {
	Method m = class_getInstanceMethod(objc_getClass(cls), sel_registerName(sel));
	if (!m) { NSLog(@"trace: no -[%s %s]", cls, sel); return; }
	BOOL (*original)(id, SEL, id, id *) = (BOOL (*)(id, SEL, id, id *))method_getImplementation(m);
	class_replaceMethod(objc_getClass(cls), sel_registerName(sel), imp_implementationWithBlock(^BOOL(id me, id mode, id *error) {
		BOOL done = original(me, sel_registerName(sel), mode, error);
		NSLog(@"trace: -[%s %s] %@ -> %d", cls, sel, mode, done);
		return done;
	}), method_getTypeEncoding(m));
}

// Apple looks headphones up by ID among the current audio outputs, which a simulator doesn't have. The same goes for
// the endpoint that does so: note which one handles the change
static NSArray *connectedOutputs;
static id currentOutputs(id self, SEL _cmd) { return connectedOutputs; }
static void connectOutput(id mrDevice) {
	connectedOutputs = @[ mrDevice ];
	for (NSString *cls in @[ @"MRAVOutputContext", @"MRAVConcreteOutputContext", @"MRAVOutputContextEndpoint" ]) {
		for (NSString *sel in @[ @"outputDevices", @"outputDevicesSnapshot", @"concreteOutputDevices" ]) {
			Class c = NSClassFromString(cls);
			if (class_getInstanceMethod(c, NSSelectorFromString(sel))) class_replaceMethod(c, NSSelectorFromString(sel), (IMP)currentOutputs, "@@:");
		}
	}
	SEL set = sel_registerName("setListeningMode:outputDeviceUID:queue:completion:");
	for (NSString *cls in @[ @"MRAVEndpoint", @"MRAVOutputContextEndpoint" ]) {
		Class c = NSClassFromString(cls);
		Method m = class_getInstanceMethod(c, set);
		if (!m || (c != objc_getClass("MRAVEndpoint") && m == class_getInstanceMethod(class_getSuperclass(c), set))) continue;
		void (*original)(id, SEL, id, id, id, id) = (void (*)(id, SEL, id, id, id, id))method_getImplementation(m);
		method_setImplementation(m, imp_implementationWithBlock(^(id me, id mode, id uid, id queue, id completion) {
			NSLog(@"trace: -[%@ setListeningMode:outputDeviceUID:] in %@, for %@", cls, [me class], uid);
			original(me, set, mode, uid, queue, completion);
		}));
	}
}

// passes everything on to Apple's route or device object, and writes down what was asked
@interface Spy : NSProxy
@end
@implementation Spy { id _real; }
+ (id)keep:(id)object {
	static NSMutableArray *all;
	if (!all) all = [NSMutableArray new];
	@synchronized (all) { [all addObject:object]; }
	return object;
}
+ (id)on:(id)real {
	Spy *spy = [Spy alloc];
	spy->_real = real;
	return [self keep:spy];
}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)sel { return [_real methodSignatureForSelector:sel]; }
- (void)forwardInvocation:(NSInvocation *)invocation {
	[invocation invokeWithTarget:_real];
	const char *type = invocation.methodSignature.methodReturnType;
	NSString *answer = @"";
	// Apple hands the device to its C functions as a plain pointer
	if (type[0] == '@' || (type[0] == '^' && invocation.selector == sel_registerName("logicalLeaderOutputDevice"))) {
		__unsafe_unretained id result = nil;
		[invocation getReturnValue:&result];
		answer = [NSString stringWithFormat:@" = %.90s", [result description].UTF8String ?: "nil"];
		if ([NSStringFromClass([result class]) hasPrefix:@"MRAV"]) { __unsafe_unretained id spy = [Spy on:result]; [invocation setReturnValue:&spy]; }
		if ([result isKindOfClass:NSArray.class] && [NSStringFromClass([[result firstObject] class]) hasPrefix:@"MRAV"]) {
			NSMutableArray *spies = [NSMutableArray array];
			for (id device in result) [spies addObject:[Spy on:device]];
			__unsafe_unretained id list = [Spy keep:spies];
			[invocation setReturnValue:&list];
		}
	} else if (type[0] == 'B' || type[0] == 'c') {
		BOOL result = NO;
		[invocation getReturnValue:&result];
		answer = result ? @" = yes" : @" = no";
	}
	NSLog(@"trace: -[%@ %@]%@", object_getClass(_real), NSStringFromSelector(invocation.selector), answer);
}
@end

static void connectFakeAccessory(void) {
	fakeAccessory = subclassInstance("EAAccessory", @{ @"macAddress": IMPV(fakeMac), @"protocolStrings": IMPV(fakeProtocols), @"setDelegate:": IMPV(ignoreSetter), @"isConnected": IMPV(fakeConnected) });
	CFBridgingRetain(fakeAccessory);
	method_setImplementation(class_getInstanceMethod(objc_getClass("EAAccessoryManager"), @selector(connectedAccessories)), (IMP)connectedAccessories);
	Class es = objc_getClass("EASession");
	method_setImplementation(class_getInstanceMethod(es, @selector(initWithAccessory:forProtocol:)), (IMP)sessionInit);
	method_setImplementation(class_getInstanceMethod(es, @selector(inputStream)), (IMP)sessionIn);
	method_setImplementation(class_getInstanceMethod(es, @selector(outputStream)), (IMP)sessionOut);
}

// everything that arrives, including what follows shortly after the first bytes
static NSString *received(NSTimeInterval timeout) {
	NSDate *end = [NSDate dateWithTimeIntervalSinceNow:timeout];
	BOOL started = NO;
	NSData *data = nil;
	while (end.timeIntervalSinceNow > 0) {
		[[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
		@synchronized (arrivedData) { data = [arrivedData copy]; }
		if (data.length && !started) { started = YES; end = [NSDate dateWithTimeIntervalSinceNow:0.15]; }
	}
	NSMutableString *hex = [NSMutableString string];
	for (NSUInteger i = 0; i < data.length; i++) [hex appendFormat:@"%02x", ((const uint8_t *)data.bytes)[i]];
	return hex;
}

static id send(id target, const char *sel) {
	SEL s = sel_registerName(sel);
	return [target respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(target, s) : nil;
}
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
		if (!context) context = newLike("NSObject", "AVOutputContext");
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
	connectOutput(mrDevice);
	fakeRoute = create("MPAVOutputDeviceRoute", "initWithOutputDevices:", @[ mrDevice ], nil);
	fakeAsset = create("MRUOutputDeviceAsset", "initWithOutputDeviceRoute:", fakeRoute, nil);
	trace("MRAVConcreteOutputDevice", "setCurrentBluetoothListeningMode:error:");
	NSLog(@"device %@, route %@, asset %@", mrDevice, fakeRoute, fakeAsset);

	Class c = objc_allocateClassPair(objc_getClass("MRUSystemOutputDeviceRouteController"), "FakeRouteController", 0);
	for (NSString *sel in @[ @"primaryOutputDeviceRoute", @"systemOutputDeviceRoute" ]) class_addMethod(c, NSSelectorFromString(sel), (IMP)currentRoute, "@@:");
	for (NSString *sel in @[ @"primaryOutputDeviceAsset", @"systemOutputDeviceAsset", @"systemOutputDeviceAssetWithInCall" ]) class_addMethod(c, NSSelectorFromString(sel), (IMP)currentAsset, "@@:");
	for (NSString *sel in @[ @"secondaryOutputDeviceRoute", @"secondaryOutputDeviceAsset", @"updateOutputDevices", @"routeDidChangeNotification" ]) class_addMethod(c, NSSelectorFromString(sel), (IMP)nothing, "@@:");
	objc_registerClassPair(c);
	return [c new];
}

// Runs inside the simulator's SpringBoard, like the tweak on a device: connects the fake headphones, opens the real
// Control Center, expands the volume module and switches modes with Apple's noise control button.
#import <UIKit/UIKit.h>
#import "fakes.h"
#import <mach/mach_time.h>

static void report(NSString *line) {
	FILE *log = fopen(DIR "/cc.log", "a");
	if (log) { fprintf(log, "%s\n", line.UTF8String); fclose(log); }
}
#define REPORT(...) report([NSString stringWithFormat:__VA_ARGS__])
#define EXPECT(cond, ...) REPORT(@"%@ %@", (cond) ? @"ok  " : @"FAIL", [NSString stringWithFormat:__VA_ARGS__])

static id value(id object, NSString *key) {
	@try { return [object valueForKey:key]; } @catch (NSException *e) { REPORT(@"no %@ on %@", key, [object class]); return nil; }
}
static void after(double seconds, void (^block)(void)) { [NSTimer scheduledTimerWithTimeInterval:seconds repeats:NO block:^(NSTimer *timer) { block(); }]; }

// run.sh takes the picture and says when it has
static void picture(NSString *name, void (^next)(void)) {
	[name writeToFile:@DIR "/cc.picture" atomically:YES encoding:NSUTF8StringEncoding error:nil];
	[NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
		if ([NSFileManager.defaultManager fileExistsAtPath:@DIR "/cc.picture"]) return;
		[timer invalidate];
		next();
	}];
}
static void done(void) { REPORT(@"done"); }

static void controllers(UIViewController *controller, NSMutableArray *found) {
	if (!controller || [found containsObject:controller]) return;
	[found addObject:controller];
	for (UIViewController *child in controller.childViewControllers) controllers(child, found);
	controllers(controller.presentedViewController, found);
}
static void owners(UIView *view, NSMutableArray *found) {
	if ([view.nextResponder isKindOfClass:UIViewController.class] && ![found containsObject:view.nextResponder]) [found addObject:view.nextResponder];
	for (UIView *child in view.subviews) owners(child, found);
}
static NSArray<UIViewController *> *onScreen(NSString *cls) {
	NSMutableArray *found = [NSMutableArray array], *result = [NSMutableArray array];
	for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
		if ([scene isKindOfClass:UIWindowScene.class]) for (UIWindow *window in ((UIWindowScene *)scene).windows) controllers(window.rootViewController, found);
	}
	id shared = value(send(objc_getClass("SBControlCenterController"), "sharedInstance"), @"viewController") ?: value(value(send(objc_getClass("SBControlCenterCoordinator"), "sharedInstance"), @"embeddedDisplayControlCenterController"), @"viewController");
	controllers(shared, found);
	owners([shared view], found);
	for (id controller in found) if ([controller isKindOfClass:NSClassFromString(cls)]) [result addObject:controller];
	return result;
}
static NSArray<UIView *> *views(UIView *root, NSString *cls) {
	NSMutableArray<UIView *> *all = [NSMutableArray arrayWithObject:root], *result = [NSMutableArray array];
	for (NSUInteger i = 0; i < all.count; i++) {
		[all addObjectsFromArray:all[i].subviews];
		if ([all[i] isKindOfClass:NSClassFromString(cls)]) [result addObject:all[i]];
	}
	return result;
}

// a finger on the screen: the event the touch screen would deliver to the window
static void finger(UIWindow *window, CGPoint point, BOOL down) {
	typedef void *Event;
	static void *kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW), *services = dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_NOW);
	static auto makeHand = (Event (*)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, Boolean, Boolean, uint32_t))dlsym(kit, "IOHIDEventCreateDigitizerEvent");
	static auto makeFinger = (Event (*)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, Boolean, Boolean, uint32_t))dlsym(kit, "IOHIDEventCreateDigitizerFingerEvent");
	static auto append = (void (*)(Event, Event, uint32_t))dlsym(kit, "IOHIDEventAppendEvent");
	static auto setInteger = (void (*)(Event, uint32_t, long))dlsym(kit, "IOHIDEventSetIntegerValue");
	static auto setTarget = (void (*)(Event, uint32_t, uint8_t, uint8_t, CFStringRef, double, float))dlsym(services, "BKSHIDEventSetDigitizerInfo");
	SEL enqueue = sel_registerName("_enqueueHIDEvent:"), context = sel_registerName("_contextId");
	if (!makeHand || !makeFinger || !append || !setInteger || !setTarget || ![UIApplication.sharedApplication respondsToSelector:enqueue]) { REPORT(@"FAIL can't make touches: %p %p %p %p %p", makeHand, makeFinger, append, setInteger, setTarget); return; }
	uint64_t now = mach_absolute_time();
	Event hand = makeHand(NULL, now, 3, 0, 0, 2, 0, 0, 0, 0, 0, 0, false, down, 0), tip = makeFinger(NULL, now, 1, 2, 3, point.x, point.y, 0, 0, 0, down, down, 0);
	setInteger(hand, 0xb0019, 1);   // on the built-in display
	setInteger(tip, 0xb0019, 1);
	append(hand, tip, 0);
	setTarget(hand, ((uint32_t (*)(id, SEL))objc_msgSend)(window, context), 0, 0, NULL, 0, 0);
	((void (*)(id, SEL, Event))objc_msgSend)(UIApplication.sharedApplication, enqueue, hand);
	CFRelease(tip);
	CFRelease(hand);
}

// taps the middle of a control's 54 points wide circle, its title is below that. Only if nothing happens its action is called directly
static void tap(UIControl *control, NSString *name, BOOL (^worked)(void), void (^next)(void)) {
	UIWindow *window = control.window;
	CGPoint point = [control convertPoint:CGPointMake(CGRectGetMidX(control.bounds), 27) toView:nil];
	REPORT(@"   before tapping %@: hits %@", name, [[window hitTest:point withEvent:nil] class]);
	finger(window, point, YES);
	after(0.12, ^{ finger(window, point, NO); });
	after(3, ^{
		BOOL touched = worked();
		EXPECT(touched, @"a finger tap at %@ on %@ works", NSStringFromCGPoint(point), name);
		if (touched) { next(); return; }
		for (UIView *view = control; view; view = view.superview) REPORT(@"   %@ %@ interaction %d enabled %d alpha %g hidden %d", view.class, NSStringFromCGRect(view.frame), view.userInteractionEnabled, [view isKindOfClass:UIControl.class] ? ((UIControl *)view).enabled : 1, view.alpha, view.hidden);
		REPORT(@"   gestures %@, hits %@", control.gestureRecognizers, [window hitTest:point withEvent:nil]);
		[control sendActionsForControlEvents:UIControlEventTouchUpInside];
		after(3, next);
	});
}

static NSString *sent(void) {
	NSMutableString *hex = [NSMutableString string];
	@synchronized (arrivedData) { for (NSUInteger i = 0; i < arrivedData.length; i++) [hex appendFormat:@"%02x", ((const uint8_t *)arrivedData.bytes)[i]]; }
	return hex;
}

static void choose(UIControl *button, NSArray<NSString *> *modes, NSUInteger index) {
	if (index == modes.count) { done(); return; }
	NSString *mode = modes[index];
	NSArray *titles = [value(button, @"options") valueForKey:@"title"];
	NSArray<UIControl *> *choices = value(button, @"buttons");
	NSUInteger place = [titles indexOfObject:mode];
	EXPECT(place < choices.count, @"%@ is one of %@", mode, [titles componentsJoinedByString:@" / "]);
	if (place >= choices.count) { done(); return; }
	hookCalls = 0;
	@synchronized (arrivedData) { arrivedData.length = 0; }
	tap(choices[place], mode, ^BOOL { return sent().length > 0; }, ^{
		NSString *match = @{ @"Transparency": @"^3e0c0[01]000000086802110200010014..3c$", @"Noise Cancellation": @"^3e0c0[01]000000086802110202010000..3c$" }[mode] ?: @"^3e0c0[01]000000086802000200010014..3c$", *hex = sent();
		EXPECT([hex rangeOfString:match options:NSRegularExpressionSearch].location != NSNotFound, @"choosing %@ sent %@ (hook called %d times)", mode, hex.length ? hex : @"nothing", hookCalls);
		picture([@"cc-" stringByAppendingString:[mode stringByReplacingOccurrencesOfString:@" " withString:@"-"]], ^{ choose(button, modes, index + 1); });
	});
}

static void operate(void) {
	UIViewController *background = onScreen(@"MRUVolumeBackgroundViewController").firstObject;
	UIControl *button = value(background.view, @"primaryListeningModeButton");
	EXPECT(button && !button.hidden && button.alpha > 0 && button.window, @"the noise control button is visible");
	picture(@"cc-volume", ^{
		if (!button.window) { done(); return; }
		tap(button, @"the noise control button", ^BOOL { return [value(button, @"expanded") boolValue]; }, ^{
			EXPECT([value(button, @"expanded") boolValue], @"it opens the modes");
			picture(@"cc-modes", ^{ choose(button, @[ @"Transparency", @"Noise Cancellation", @"Off" ], 0); });
		});
	});
}

// what Apple's route controller tells its observers when headphones connect
static void announce(id container) {
	id background = value(container, @"backgroundViewController"), module = [background respondsToSelector:sel_registerName("audioModuleController")] ? value(background, @"audioModuleController") : nil;
	id routes = value(module ?: background, @"outputDeviceRouteController");
	NSArray *observers = [value(routes, @"observers") allObjects];
	for (NSString *name in @[ @"systemOutputDeviceRouteControllerDidUpdateOutputDevices:", @"systemOutputDeviceRouteControllerDidUpdateOutputDeviceProperties:" ]) {
		for (id observer in observers) if ([observer respondsToSelector:NSSelectorFromString(name)]) ((void (*)(id, SEL, id))objc_msgSend)(observer, NSSelectorFromString(name), routes);
	}
	id modes = module ? value(module, @"listeningModeController") : nil;
	REPORT(@"told %@ about the headphones, route %@, modes %@", [[observers valueForKey:@"class"] componentsJoinedByString:@", "], value(routes, @"primaryOutputDeviceRoute"), modes ? value(modes, @"availablePrimaryListeningModes") : @"-");
}

static void expand(void) {
	NSArray *modules = onScreen(@"CCUIContentModuleContainerViewController");
	id repository = send(objc_getClass("CCSModuleRepository"), "sharedInstance"), settings = send(objc_getClass("CCSModuleSettingsProvider"), "sharedProvider");
	REPORT(@"repository %@, loadable: %@", repository, [[value(repository, @"loadableModuleIdentifiers") allObjects] componentsJoinedByString:@", "]);
	for (NSString *key in @[ @"orderedFixedModuleIdentifiers", @"orderedUserEnabledModuleIdentifiers" ]) REPORT(@"%@: %@", key, [value(settings, key) componentsJoinedByString:@", "]);
	id manager = value(onScreen(@"CCUIMainViewController").firstObject, @"moduleInstanceManager");
	if (manager) REPORT(@"instances: %@, loadable %@", value(manager, @"moduleInstances"), value(manager, @"loadableModuleIdentifiers"));
	REPORT(@"controllers: %@", [[[NSSet setWithArray:[onScreen(@"UIViewController") valueForKey:@"class"]] allObjects] componentsJoinedByString:@", "]);
	REPORT(@"modules: %@", [[modules valueForKey:@"moduleIdentifier"] componentsJoinedByString:@", "]);
	picture(@"cc-open", ^{
		id audio = nil;
		for (id module in modules) if ([value(module, @"moduleIdentifier") isEqual:@"com.apple.mediaremote.controlcenter.audio"]) audio = module;
		EXPECT(audio, @"Control Center has the volume module");
		if (!audio) { done(); return; }
		announce(audio);
		((void (*)(id, SEL))objc_msgSend)(audio, sel_registerName("expandModule"));
		after(3, ^{ operate(); });
	});
}

static void open(void) {
	id center = send(objc_getClass("SBControlCenterController"), "sharedInstance") ?: send(objc_getClass("SBControlCenterCoordinator"), "sharedInstance");
	REPORT(@"Control Center %@, embedded %@", center, [center respondsToSelector:sel_registerName("embeddedDisplayControlCenterController")] ? value(center, @"embeddedDisplayControlCenterController") : @"-");
	SEL can = sel_registerName("canBePresented");
	if ([center respondsToSelector:can]) REPORT(@"can be presented: %d", ((BOOL (*)(id, SEL))objc_msgSend)(center, can));
	SEL present = sel_registerName("presentAnimated:");
	if (![center respondsToSelector:present]) {
		REPORT(@"FAIL nothing to open");
		unsigned count = 0;
		for (NSString *name in @[ @"SBControlCenterController", @"SBControlCenterCoordinator" ]) {
			for (Class c in @[ NSClassFromString(name) ?: NSObject.class, object_getClass(NSClassFromString(name) ?: NSObject.class) ]) {
				Method *methods = c == NSObject.class ? NULL : class_copyMethodList(c, &count);
				for (unsigned i = 0; methods && i < count; i++) if (strcasestr(sel_getName(method_getName(methods[i])), "present") || strcasestr(sel_getName(method_getName(methods[i])), "shared")) REPORT(@"   %@ %s", name, sel_getName(method_getName(methods[i])));
			}
		}
		done();
		return;
	}
	((void (*)(id, SEL, BOOL))objc_msgSend)(center, present, YES);
	after(3, ^{ expand(); });
}

static void start(void) {
	REPORT(@"starting on iOS %@", UIDevice.currentDevice.systemVersion);
	protocolName = @"jp.co.sony.songpal.mdr.link";
	connectFakeAccessory();
	routeController(device(@"WH-1000XM3"));
	// Control Center makes its own route controller, show our headphones in that one
	Class c = objc_getClass("MRUSystemOutputDeviceRouteController");
	for (NSString *sel in @[ @"primaryOutputDeviceRoute", @"systemOutputDeviceRoute" ]) if (class_getInstanceMethod(c, NSSelectorFromString(sel))) class_replaceMethod(c, NSSelectorFromString(sel), (IMP)currentRoute, "@@:");
	for (NSString *sel in @[ @"primaryOutputDeviceAsset", @"systemOutputDeviceAsset", @"systemOutputDeviceAssetWithInCall" ]) if (class_getInstanceMethod(c, NSSelectorFromString(sel))) class_replaceMethod(c, NSSelectorFromString(sel), (IMP)currentAsset, "@@:");
	for (NSString *sel in @[ @"secondaryOutputDeviceRoute", @"secondaryOutputDeviceAsset", @"updateOutputDevices" ]) if (class_getInstanceMethod(c, NSSelectorFromString(sel))) class_replaceMethod(c, NSSelectorFromString(sel), (IMP)nothing, "@@:");
	REPORT(@"headphones %@", fakeRoute);
	open();
}

// Control Center drops the modules whose hardware the simulator doesn't have. Keep the ones that can do without
static NSArray *wanted;
static NSString *names(id modules) {
	id list = [modules isKindOfClass:NSDictionary.class] ? [modules allValues] : modules;
	if (![list respondsToSelector:@selector(countByEnumeratingWithState:objects:count:)]) return [NSString stringWithFormat:@"%@", modules];
	NSMutableArray *found = [NSMutableArray array];
	for (id module in list) [found addObject:[[module description] containsString:@"<"] && [module respondsToSelector:sel_registerName("moduleIdentifier")] ? value(module, @"moduleIdentifier") : module];
	return [NSString stringWithFormat:@"%@ of %lu: %@", [modules class], (unsigned long)found.count, [found componentsJoinedByString:@", "]];
}
static id keep(id all, id kept) {
	if ([all isKindOfClass:NSDictionary.class]) {
		NSMutableDictionary *result = [kept mutableCopy] ?: [NSMutableDictionary dictionary];
		for (id key in all) if ([wanted containsObject:value(all[key], @"moduleIdentifier")]) result[key] = all[key];
		return result;
	}
	if (![all isKindOfClass:NSSet.class] && ![all isKindOfClass:NSArray.class]) return kept;
	id result = [kept mutableCopy] ?: [all isKindOfClass:NSSet.class] ? (id)[NSMutableSet set] : (id)[NSMutableArray array];
	for (id module in all) if ([wanted containsObject:value(module, @"moduleIdentifier")] && ![result containsObject:module]) [result addObject:module];
	return result;
}
// the simulator's own list is empty although the bundles are there
static NSArray *modulesOnDisk(void) {
	NSMutableArray *found = [NSMutableArray array];
	NSURL *folder = [NSURL fileURLWithPath:[(NSProcessInfo.processInfo.environment[@"IPHONE_SIMULATOR_ROOT"] ?: @"") stringByAppendingPathComponent:@"System/Library/ControlCenter/Bundles"]];
	Class metadata = objc_getClass("CCSModuleMetadata");
	SEL make = sel_registerName("metadataForBundleAtURL:");
	for (NSURL *url in [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil options:0 error:nil]) {
		NSString *identifier = [NSBundle bundleWithURL:url].bundleIdentifier;
		id module = [metadata respondsToSelector:make] ? ((id (*)(id, SEL, id))objc_msgSend)(metadata, make, url) : nil;
		SEL init = sel_registerName("_initWithModuleIdentifier:supportedDeviceFamilies:requiredDeviceCapabilities:requiredDeviceIncapabilities:associatedBundleIdentifier:associatedBundleMinimumVersion:visibilityPreference:moduleBundleURL:");
		if (!module && [wanted containsObject:identifier] && [metadata instancesRespondToSelector:init]) {
			void *raw = (__bridge_retained void *)[metadata alloc];
			NSSet *none = [NSSet set], *families = [NSSet setWithObjects:@1, @2, nil];
			module = (__bridge_transfer id)((void *(*)(void *, SEL, id, id, id, id, id, id, unsigned long long, id))objc_msgSend)(raw, init, identifier, families, none, none, nil, nil, 0, url);
		}
		if ([wanted containsObject:identifier]) REPORT(@"   %@ %@ -> %@", url.lastPathComponent, identifier, [module class]);
		if (module && [wanted containsObject:identifier]) [found addObject:module];
	}
	unsigned count = 0;
	Method *methods = class_copyMethodList(metadata, &count);
	if (!found.count) for (unsigned i = 0; i < count; i++) REPORT(@"   metadata has %s", sel_getName(method_getName(methods[i])));
	return found;
}

static void letModulesThrough(void) {
	wanted = @[ @"com.apple.mediaremote.controlcenter.audio", @"com.apple.mediaremote.controlcenter.nowplaying", @"com.apple.control-center.DisplayModule", @"com.apple.control-center.OrientationLockModule",
		@"com.apple.control-center.MuteModule", @"com.apple.mobiletimer.controlcenter.timer", @"com.apple.control-center.CalculatorModule" ];
	Class c = objc_getClass("CCSModuleRepository");
	NSURL *audio = [NSURL fileURLWithPath:[(NSProcessInfo.processInfo.environment[@"IPHONE_SIMULATOR_ROOT"] ?: @"") stringByAppendingPathComponent:@"System/Library/ControlCenter/Bundles/MediaControlsAudioModule.bundle"]];
	NSDictionary *info = [NSBundle bundleWithURL:audio].infoDictionary;
	REPORT(@"volume module %@: %@ families %@ needs %@ version %@", audio.path, info[@"CFBundleIdentifier"], info[@"UIDeviceFamily"], info[@"UIRequiredDeviceCapabilities"], info[@"CCRequiredDeviceCapabilities"]);
	for (NSString *name in @[ @"_deviceFamily", @"_defaultModuleIdentifierAllowedList", @"_defaultModuleDirectories" ]) REPORT(@"%@: %@", name, names(send((id)c, name.UTF8String)));
	unsigned count = 0;
	Method *methods = class_copyMethodList(c, &count);
	for (unsigned i = 0; i < count; i++) {
		Method m = methods[i];
		SEL sel = method_getName(m);
		NSString *name = NSStringFromSelector(sel);
		if ([name containsString:@"ilter"] && method_getNumberOfArguments(m) == 3) {
			id (*original)(id, SEL, id) = (id (*)(id, SEL, id))method_getImplementation(m);
			method_setImplementation(m, imp_implementationWithBlock(^id(id me, id all) {
				id kept = original(me, sel, all), result = keep(all, kept);
				REPORT(@"%@\n   from %@\n   to %@\n   with ours %@", name, names(all), names(kept), names(result));
				return result;
			}));
		} else if ([name isEqual:@"_queue_loadAllModuleMetadata"]) {
			id (*original)(id, SEL) = (id (*)(id, SEL))method_getImplementation(m);
			method_setImplementation(m, imp_implementationWithBlock(^id(id me) {
				id all = original(me, sel);
				if ([all count]) { REPORT(@"%@: %@", name, names(all)); return all; }
				return modulesOnDisk();
			}));
		}
	}
}

// the simulator saved an empty layout when it started without modules
static void forgetLayout(void) {
	NSFileManager *files = NSFileManager.defaultManager;
	NSString *library = [NSHomeDirectory() stringByAppendingPathComponent:@"Library"];
	if (![library containsString:@"CoreSimulator/Devices/"]) { REPORT(@"FAIL not in a simulator's folder: %@", library); return; }
	for (NSString *name in [files subpathsAtPath:library]) {
		NSString *path = [library stringByAppendingPathComponent:name], *last = name.lastPathComponent;
		BOOL folder = NO;
		if (![files fileExistsAtPath:path isDirectory:&folder] || folder) continue;
		if (![name containsString:@"ControlCenter/"] && ![last containsString:@"ControlCenter"] && ![name hasPrefix:@"SpringBoard/"]) continue;
		BOOL layout = [name containsString:@"ControlCenter/"] || ([last containsString:@"ControlCenter"] && [last hasSuffix:@".plist"] && ![name containsString:@"Preferences/"]);
		REPORT(@"file %@ %@%@", name, [files attributesOfItemAtPath:path error:nil][NSFileSize], layout ? @", removed" : @"");
		if (!layout) continue;
		REPORT(@"%@", [NSDictionary dictionaryWithContentsOfFile:path]);
		[files removeItemAtPath:path error:nil];
	}
}

static void uncaught(NSException *e) { REPORT(@"FAIL exception: %@\n%@", e.reason, [e.callStackSymbols componentsJoinedByString:@"\n"]); }

__attribute__((constructor)) static void load(void) {
	NSSetUncaughtExceptionHandler(uncaught);
	dlopen("/System/Library/PrivateFrameworks/ControlCenterServices.framework/ControlCenterServices", RTLD_NOW);
	letModulesThrough();
	forgetLayout();
	if (!dlopen(DIR "/Sonitus.dylib", RTLD_NOW)) REPORT(@"FAIL tweak did not load: %s", dlerror());
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ after(0, ^{ start(); }); });
}

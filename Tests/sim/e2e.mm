// Runs inside an iOS Simulator runtime with the real tweak dylib loaded.
#import "fakes.h"
#import "soundcore.h"
#import <notify.h>
#include <initializer_list>

// what the Settings app does while a slider is dragged
static NSInteger ambientLevel = 20;
static NSInteger (*integerForKey)(id, SEL, NSString *);
static NSInteger changedLevel(id self, SEL _cmd, NSString *key) { return [key isEqual:@"SonyASMValue"] ? ambientLevel : integerForKey(self, _cmd, key); }
static NSString *afterDragging(void) {
	@synchronized (arrivedData) { [arrivedData setLength:0]; }
	for (int level : { 2, 5, 7 }) {
		ambientLevel = level;
		notify_post("com.semvis.sonituspreferences/SonyOptions");
		[[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
	}
	[[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.2]];
	return received(0.1);
}

static int failures = 0;
#define EXPECT(cond, ...) do { BOOL ok = (cond); if (!ok) failures++; printf("%s  %s\n", ok ? "ok  " : "FAIL", [NSString stringWithFormat:__VA_ARGS__].UTF8String); } while (0)

static void closeSession(void) {
	id c = [objc_getClass("SessionController") performSelector:@selector(sharedController)];
	[c performSelector:@selector(closeSession)];
	arrivedData = nil;
}

int main(int argc, char **argv) {
	@autoreleasepool {
		setvbuf(stdout, NULL, _IONBF, 0);
		printf("%s\n", NSProcessInfo.processInfo.operatingSystemVersionString.UTF8String);
		if (getenv("PRELOAD")) dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_NOW);
		if (!dlopen(argv[1], RTLD_NOW)) { printf("FAIL  tweak did not load: %s\n", dlerror()); return 1; }

		Class dev = objc_getClass("AVOutputDevice");
		if (!dev) { printf("FAIL  AVOutputDevice was not loaded when the tweak was injected, so nothing is hooked\n"); return 1; }
		Dl_info info = {};
		dladdr((void *)class_getMethodImplementation(dev, @selector(availableBluetoothListeningModes)), &info);
		EXPECT(info.dli_fname && strstr(info.dli_fname, "Sonitus"), @"AVOutputDevice is hooked (class from %s, method from %s)", class_getImageName(dev) ?: "?", info.dli_fname ?: "?");

		AVOutputDevice *ours = device(@"WH-1000XM3");
		EXPECT([[ours availableBluetoothListeningModes] isEqual:(@[kNormal, kNC, kTransparency])], @"selected headphones offer Off / NC / Transparency");
		EXPECT([[ours currentBluetoothListeningMode] isEqual:kNormal], @"current mode starts at Off");

		connectFakeAccessory();

		// frame = 3e | payload | checksum | 3c. Byte 2 is a sequence bit, so the Sony frames are compared without it and the checksum.
		struct { NSString *protocol, *mode, *match; } cases[] = {
			{ @"com.bose.bmap",  kNC,           @"^0106020101$" },
			{ @"com.bose.bmap",  kNormal,       @"^0106020100$" },
			{ @"com.bose.bmap",  kTransparency, @"^0106020103$" },
			{ @"com.bose.bmap2", kNC,           @"^010502020001$" },
			{ @"jp.co.sony.songpal.mdr.link",  kNC,           @"^3e0c0[01]000000086802110202010000..3c$" },
			{ @"jp.co.sony.songpal.mdr.link",  kNormal,       @"^3e0c0[01]000000086802000200010014..3c$" },
			{ @"jp.co.sony.songpal.mdr.link2", kTransparency, @"^3e0c0[01]000000086815010101020014..3c$" },
		};
		const int rounds = 8;
		for (int variant = 0; variant < 4; variant++) {
			BOOL background = variant & 1;
			slowHeadphones = variant & 2;
			for (auto &c : cases) {
				protocolName = c.protocol;
				NSCountedSet *arrived = [NSCountedSet set];
				BOOL good = YES;
				spaceEvents = 0;
				int tries = slowHeadphones ? rounds / 2 : rounds;
				for (int i = 0; i < tries; i++) {
					__block BOOL accepted = NO;
					if (background) {
						dispatch_semaphore_t called = dispatch_semaphore_create(0);
						dispatch_async(dispatch_queue_create("caller", NULL), ^{ accepted = [ours setCurrentBluetoothListeningMode:c.mode error:nil]; dispatch_semaphore_signal(called); });
						dispatch_semaphore_wait(called, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
					} else {
						accepted = [ours setCurrentBluetoothListeningMode:c.mode error:nil];
					}
					NSString *hex = received(1);
					good = good && accepted && [hex rangeOfString:c.match options:NSRegularExpressionSearch].location != NSNotFound && [[ours currentBluetoothListeningMode] isEqual:c.mode];
					[arrived addObject:hex.length ? hex : @"nothing arrived"];
					closeSession();
				}
				NSMutableArray *summary = [NSMutableArray array];
				for (NSString *hex in arrived) [summary addObject:[NSString stringWithFormat:@"%lux %@", (unsigned long)[arrived countForObject:hex], hex]];
				EXPECT(good, @"%@ caller, %@, %@, %@ -> %@ (%d ready events)", background ? @"background" : @"main", slowHeadphones ? @"slow headphones" : @"ready headphones",
					c.protocol, [c.mode substringFromIndex:36], [summary componentsJoinedByString:@", "], spaceEvents);
			}
		}
		slowHeadphones = NO;

		// Sony settings
		Method getter = class_getInstanceMethod(objc_getClass("HBPreferences"), @selector(integerForKey:));
		integerForKey = (NSInteger (*)(id, SEL, NSString *))method_getImplementation(getter);
		class_replaceMethod(objc_getClass("HBPreferences"), @selector(integerForKey:), (IMP)changedLevel, method_getTypeEncoding(getter));
		protocolName = @"jp.co.sony.songpal.mdr.link";
		[ours setCurrentBluetoothListeningMode:kTransparency error:nil];
		received(1);
		NSString *dragged = afterDragging();
		EXPECT([dragged rangeOfString:@"^3e0c0[01]000000086802110200010007..3c$" options:NSRegularExpressionSearch].location != NSNotFound, @"dragging the Sony slider to 7 sends that level once -> %@", dragged.length ? dragged : @"nothing arrived");
		headphonesConnected = NO;
		dragged = afterDragging();
		EXPECT(!dragged.length, @"nothing is sent after the headphones disconnected -> %@", dragged);
		headphonesConnected = YES;
		[ours setCurrentBluetoothListeningMode:kNormal error:nil];
		received(1);
		dragged = afterDragging();
		EXPECT(!dragged.length, @"nothing is sent while the mode is Off -> %@", dragged);
		closeSession();

		// Soundcore, over Bluetooth LE
		protocolName = @"com.example.other";
		noAccessories = YES;
		connectFakeSoundcore();
		soundcoreInRange = NO;
		[ours setCurrentBluetoothListeningMode:kNC error:nil];
		[[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2]];
		EXPECT(scanning, @"first tap: searches for Soundcore headphones");
		[[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:15]];
		EXPECT(!scanning, @"stops searching when there are none");
		soundcoreInRange = YES;
		struct { NSString *mode, *end; } taps[] = { { kTransparency, @"08ee00000006810e00010001008d" }, { kNC, @"08ee00000006810e00000001008c" }, { kNormal, @"08ee00000006810e00020001008e" } };
		for (auto &tap : taps) {
			NSString *hex = soundcoreReceived(^{ [ours setCurrentBluetoothListeningMode:tap.mode error:nil]; });
			EXPECT([hex hasSuffix:tap.end] && [hex componentsSeparatedByString:@"810e"].count == 2, @"Soundcore %@ -> %@", [tap.mode substringFromIndex:36], hex.length ? hex : @"nothing arrived");
		}
		EXPECT(!scanning, @"not searching any more");
		noAccessories = NO;

		// The code behind Control Center's noise control button
		@try {
			protocolName = @"com.bose.bmap";
			[ours setCurrentBluetoothListeningMode:kNormal error:nil];
			received(4);
			closeSession();
			id route = routeController(ours);
			if (!objc_getClass("MRUListeningModeController")) {
				printf("--    this iOS has no separate noise control class, its volume screen is tested by the app\n%d failure(s)\n", failures);
				return failures ? 1 : 0;
			}
			// from the object Control Center creates, which also connects the service that decides whether Off is allowed
			id module = objc_getClass("MRUAudioModuleController") ? create("MRUAudioModuleController", "initWithOutputDeviceRouteController:", route, nil) : nil;
			id controller = send(module, "listeningModeController") ?: create("MRUListeningModeController", "initWithOutputDeviceRouteController:", route, nil);
			id service = send(controller, "hearingServiceController");
			SEL offAllowed = sel_registerName("primaryListeningModeOffAllowed"), update = sel_registerName("systemOutputDeviceRouteControllerDidUpdateOutputDevices:");
			[[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2]];
			// what the system does when headphones connect
			for (id observer in service ? @[ service, controller ] : @[ controller ]) {
				if ([observer respondsToSelector:update]) ((void (*)(id, SEL, id))objc_msgSend)(observer, update, route);
			}
			[[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];
			printf("      module %s, hearing service %s, Off allowed: %s\n", [module description].UTF8String ?: "none", [service description].UTF8String ?: "none",
				[service respondsToSelector:offAllowed] ? (((BOOL (*)(id, SEL))objc_msgSend)(service, offAllowed) ? "yes" : "no") : "not asked on this iOS");
			// a list and a string, or one object that describes both, depending on the version
			NSString *shown = [NSString stringWithFormat:@"available: %@, current: %@", [send(controller, "availablePrimaryListeningModes") componentsJoinedByString:@" "], send(controller, "primaryListeningMode")];
			BOOL all = [shown containsString:kNormal] && [shown containsString:kNC] && [shown containsString:kTransparency];
			EXPECT(all, @"Control Center offers all three modes: %@", shown);
			EXPECT([shown containsString:[@"current: " stringByAppendingString:kNormal]], @"Control Center shows Off as current");

			struct { NSString *mode, *match; } switches[] = { { kNC, @"^0106020101$" }, { kTransparency, @"^0106020103$" }, { kNormal, @"^0106020100$" } };
			for (auto &c : switches) {
				protocolName = @"com.bose.bmap";
				hookCalls = 0;
				((void (*)(id, SEL, id, id))objc_msgSend)(controller, sel_registerName("setPrimaryListeningMode:completion:"), c.mode, ^{});
				NSString *hex = received(4);
				EXPECT([hex rangeOfString:c.match options:NSRegularExpressionSearch].location != NSNotFound, @"Control Center switches to %@ -> %@ (hook called %d times, last on the %@ thread)",
					[c.mode substringFromIndex:36], hex.length ? hex : @"nothing arrived", hookCalls, hookRanOnMainThread ? @"main" : @"background");
				closeSession();
			}
			// and once more, writing down which of Apple's methods carry the change
			fakeRoute = [Spy on:fakeRoute];
			((void (*)(id, SEL, id, id))objc_msgSend)(controller, sel_registerName("setPrimaryListeningMode:completion:"), kNC, ^{ NSLog(@"trace: completed"); });
			received(3);
		} @catch (NSException *e) { EXPECT(NO, @"Control Center code threw %@", e.reason); }

		printf("%d failure(s)\n", failures);
	}
	return failures ? 1 : 0;
}

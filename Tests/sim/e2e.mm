// Runs inside an iOS Simulator runtime with the real tweak dylib loaded.
#import "fakes.h"

static int failures = 0;
#define EXPECT(cond, ...) do { BOOL ok = (cond); if (!ok) failures++; printf("%s  %s\n", ok ? "ok  " : "FAIL", [NSString stringWithFormat:__VA_ARGS__].UTF8String); } while (0)

static void closeSession(void) {
	id c = [objc_getClass("SessionController") performSelector:@selector(sharedController)];
	[c performSelector:@selector(closeSession)];
	headphonesEnd = nil;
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
			id controller = sendWith([objc_getClass("MRUListeningModeController") alloc], "initWithOutputDeviceRouteController:", route);
			[[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2]];
			NSArray *offered = send(controller, "availablePrimaryListeningModes");
			EXPECT([[NSSet setWithArray:offered ?: @[]] isEqual:([NSSet setWithObjects:kNormal, kNC, kTransparency, nil])], @"Control Center offers all three modes: %@", [offered componentsJoinedByString:@", "]);
			EXPECT([send(controller, "primaryListeningMode") isEqual:kNormal], @"Control Center shows Off as current: %@", send(controller, "primaryListeningMode"));

			struct { NSString *mode, *match; } switches[] = { { kNC, @"^0106020101$" }, { kTransparency, @"^0106020103$" }, { kNormal, @"^0106020100$" } };
			for (auto &c : switches) {
				protocolName = @"com.bose.bmap";
				((void (*)(id, SEL, id, id))objc_msgSend)(controller, sel_registerName("setPrimaryListeningMode:completion:"), c.mode, ^{});
				NSString *hex = received(4);
				EXPECT([hex rangeOfString:c.match options:NSRegularExpressionSearch].location != NSNotFound, @"Control Center switches to %@ -> %@ (called on the %@ thread)",
					[c.mode substringFromIndex:35], hex.length ? hex : @"nothing arrived", hookRanOnMainThread ? @"main" : @"background");
				closeSession();
			}
		} @catch (NSException *e) { EXPECT(NO, @"Control Center code threw %@", e.reason); }

		printf("%d failure(s)\n", failures);
	}
	return failures ? 1 : 0;
}

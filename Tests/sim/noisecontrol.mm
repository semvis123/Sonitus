// Shows Apple's own Control Center volume screen, with its noise control button, for the fake headphones
// and operates that button. STEP says how far to go before the screenshot: button, modes, or a mode name.
// The screen is hosted by this app instead of SpringBoard.
#import <UIKit/UIKit.h>
#import "fakes.h"

#define REPORT(...) NSLog(@"NOISE %@", [NSString stringWithFormat:__VA_ARGS__])
#define EXPECT(cond, ...) REPORT(@"%@ %@", (cond) ? @"ok  " : @"FAIL", [NSString stringWithFormat:__VA_ARGS__])

static id value(id object, NSString *key) {
	@try { return [object valueForKey:key]; } @catch (NSException *e) { REPORT(@"no %@ on %@", key, [object class]); return nil; }
}

static void labels(UIView *view, NSMutableArray *found) {
	if ([view isKindOfClass:UILabel.class] && [(UILabel *)view text].length && !view.hidden && view.alpha > 0) [found addObject:[(UILabel *)view text]];
	for (UIView *child in view.subviews) labels(child, found);
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation AppDelegate
@end

// iOS 27 refuses to launch apps without a scene delegate
@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UIViewController *volume, *background;
@end

@implementation SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
	protocolName = @"jp.co.sony.songpal.mdr.link";
	connectFakeAccessory();
	id route = routeController(device(@"WH-1000XM3")), audioController = nil;
	if (objc_getClass("MRUAudioModuleController")) {
		audioController = create("MRUAudioModuleController", "initWithOutputDeviceRouteController:", route, nil);
		self.background = create("MRUVolumeBackgroundViewController", "initWithAudioModuleController:", audioController, nil);
		self.volume = create("MRUVolumeViewController", "initWithAudioModuleController:", audioController, nil);
	} else {   // iOS 15
		self.background = create("MRUVolumeBackgroundViewController", "initWithOutputDeviceRouteController:", route, nil);
		self.volume = create("MRUVolumeViewController", "initWithVolumeController:", [objc_getClass("MRUSystemVolumeController") new], nil);
	}
	REPORT(@"audio %@, background %@, volume %@", audioController, self.background, self.volume);

	if (!self.background || !self.volume) { REPORT(@"FAIL Apple's volume screen could not be created"); return; }

	self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
	self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
	UIViewController *root = [UIViewController new];
	self.window.rootViewController = root;
	[self.window makeKeyAndVisible];

	CAGradientLayer *wallpaper = [CAGradientLayer layer];
	wallpaper.frame = root.view.bounds;
	wallpaper.colors = @[ (id)[UIColor colorWithRed:0.05 green:0.35 blue:0.45 alpha:1].CGColor, (id)[UIColor colorWithRed:0.02 green:0.05 blue:0.08 alpha:1].CGColor ];
	[root.view.layer addSublayer:wallpaper];
	UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
	blur.frame = root.view.bounds;
	[root.view addSubview:blur];

	[root addChildViewController:self.background];
	self.background.view.frame = root.view.bounds;
	[root.view addSubview:self.background.view];
	[self.background didMoveToParentViewController:root];

	CGFloat width = [value(self.volume, @"preferredExpandedContentWidth") doubleValue] ?: 130, height = [value(self.volume, @"preferredExpandedContentHeight") doubleValue] ?: 360;
	[root addChildViewController:self.volume];
	for (NSString *name in @[ @"willTransitionToExpandedContentMode:", @"didTransitionToExpandedContentMode:" ]) {
		SEL sel = NSSelectorFromString(name);
		if ([self.volume respondsToSelector:sel]) ((void (*)(id, SEL, BOOL))objc_msgSend)(self.volume, sel, YES);
	}
	self.volume.view.frame = CGRectMake((root.view.bounds.size.width - width) / 2, (root.view.bounds.size.height - height) / 2, width, height);
	[root.view addSubview:self.volume.view];
	[self.volume didMoveToParentViewController:root];
	@try {
		if ([self.volume.view respondsToSelector:sel_registerName("setExpanded:")]) ((void (*)(id, SEL, BOOL))objc_msgSend)(self.volume.view, sel_registerName("setExpanded:"), YES);
		[self.volume.view setNeedsLayout];
		[self.volume.view layoutIfNeeded];
	} @catch (NSException *e) {
		REPORT(@"leaving out the volume slider: %@", e.reason);
		[self.volume.view removeFromSuperview];
		[self.volume removeFromParentViewController];
	}

	[self start];
}

// everything on screen, and where Apple's code gets its icons from
- (void)dump {
	NSMutableString *text = [NSMutableString string];
	for (NSString *name in @[ @"MRUVolumeBackgroundViewController", @"MRUVolumeBackgroundView", @"MRUVolumeViewController", @"MRUVolumeView", @"MRUOutputDeviceAssetView", @"MediaControlsExpandableButton" ]) {
		unsigned count = 0;
		Method *methods = class_copyMethodList(NSClassFromString(name), &count);
		for (unsigned i = 0; i < count; i++) if (strcasestr(sel_getName(method_getName(methods[i])), "styl") || strcasestr(sel_getName(method_getName(methods[i])), "module")) [text appendFormat:@"method -[%@ %s]\n", name, sel_getName(method_getName(methods[i]))];
	}
	// load one of Apple's icons the way its own view does, to see the error
	NSString *framework = [NSBundle bundleForClass:NSClassFromString(@"MRUVolumeView")].bundlePath;
	for (NSString *name in @[ @"ListeningModeOff.ca", @"VolumeSemibold.ca", @"Volume.ca" ]) {
		NSString *path = [framework stringByAppendingPathComponent:name];
		[text appendFormat:@"icon %@: %@\n", path, [NSFileManager.defaultManager subpathsAtPath:path]];
		for (NSString *type in @[ @"com.apple.coreanimation-bundle", @"com.apple.coreanimation-archive", @"com.apple.coreanimation-xml" ]) {
			NSError *error = nil;
			id package = nil;
			@try {
				package = ((id (*)(id, SEL, id, id, id, NSError **))objc_msgSend)(NSClassFromString(@"CAPackage"), sel_registerName("packageWithContentsOfURL:type:options:error:"), [NSURL fileURLWithPath:path], type, nil, &error);
			} @catch (NSException *e) { [text appendFormat:@"icon threw %@\n", e]; }
			[text appendFormat:@"icon as %@: %@ root %@ error %@\n", type, package, value(package, @"rootLayer"), error];
		}
	}
	[text appendFormat:@"volume expanded %@ wide %@ high %@ module class %@\n", value(self.volume.view, @"expanded"), value(self.volume, @"preferredExpandedContentWidth"), value(self.volume, @"preferredExpandedContentHeight"), objc_getClass("MediaControlsAudioModule")];
	NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:self.window];
	for (NSUInteger i = 0; i < views.count; i++) {
		UIView *view = views[i];
		[views addObjectsFromArray:view.subviews];
		if ([view isKindOfClass:NSClassFromString(@"CCUICAPackageView")]) [text appendFormat:@"package %p of %@: %@ %@ url %@\n", view, view.superview.class, value(view, @"package"), value(view, @"packageDescription"), value(value(view, @"packageDescription"), @"packageURL")];
		if ([view isKindOfClass:NSClassFromString(@"MRUAssetView")]) {
			id asset = value(view, @"asset");
			[text appendFormat:@"asset %p of %@: %@ package %@ symbol %@ image %@\n", view, view.superview.class, asset, value(asset, @"packageAsset"), value(asset, @"symbolName"), value(asset, @"image")];
		}
	}
	[text appendString:((NSString *(*)(id, SEL))objc_msgSend)(self.window, sel_registerName("recursiveDescription"))];
	[text writeToFile:[NSProcessInfo.processInfo.environment[@"DUMP"] stringByAppendingFormat:@"-%@.txt", NSProcessInfo.processInfo.environment[@"STEP"]] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

- (void)start {
	[self after:3 run:^{ [self operate:NSProcessInfo.processInfo.environment[@"STEP"] ?: @"button"]; }];
}

// a timer and not the main queue: received() spins the run loop, which must stay able to drain that queue
- (void)after:(double)seconds run:(void (^)(void))block { [NSTimer scheduledTimerWithTimeInterval:seconds repeats:NO block:^(NSTimer *timer) { block(); }]; }

- (void)describe:(UIView *)view as:(NSString *)name {
	NSMutableArray *found = [NSMutableArray array];
	labels(view, found);
	REPORT(@"%@: %@ frame %@, text: %@", name, view.class, NSStringFromCGRect([view convertRect:view.bounds toView:nil]), [found componentsJoinedByString:@" | "]);
}

// runs the actions a tap would run. Where hit testing ends up is only reported: this app is not Control Center
- (void)tap:(UIControl *)control in:(UIView *)owner name:(NSString *)name {
	CGPoint middle = CGPointMake(CGRectGetMidX(control.bounds), CGRectGetMidY(control.bounds));
	UIView *hit = [self.window hitTest:[control convertPoint:middle toView:nil] withEvent:nil];
	REPORT(@"     hit testing %@ finds %@ (interaction %d enabled %d alpha %.1f)", name, hit.class, control.userInteractionEnabled, control.enabled, control.alpha);
	REPORT(@"     %@ handles touches with %@", name, [[control.allTargets.allObjects valueForKey:@"class"] componentsJoinedByString:@", "]);
	if (control.allTargets.count) [control sendActionsForControlEvents:UIControlEventTouchUpInside];
	else if ([owner respondsToSelector:sel_registerName("didTapButton:")]) ((void (*)(id, SEL, id))objc_msgSend)(owner, sel_registerName("didTapButton:"), control);
}

- (void)operate:(NSString *)step {
	UIControl *button = value(self.background.view, @"primaryListeningModeButton");
	EXPECT(button && !button.hidden && button.alpha > 0 && button.window && button.bounds.size.width > 0, @"the noise control button is visible");
	[self describe:self.background.view as:@"screen"];
	if (!button || [step isEqual:@"button"]) { [self dump]; REPORT(@"done"); return; }

	[self tap:button in:button name:@"noise control button"];
	[self after:2 run:^{
		EXPECT([value(button, @"expanded") boolValue], @"tapping it opens the modes");
		[self describe:button as:@"modes"];
		NSArray<UIControl *> *choices = value(button, @"buttons");
		EXPECT(choices.count == 3, @"there are %lu modes", (unsigned long)choices.count);
		if ([step isEqual:@"modes"]) { [self dump]; REPORT(@"done"); return; }

		NSArray *options = value(button, @"options");
		NSUInteger index = [[options valueForKey:@"title"] indexOfObjectPassingTest:^BOOL(NSString *title, NSUInteger i, BOOL *stop) { return [title isKindOfClass:NSString.class] && [title.lowercaseString containsString:step.lowercaseString]; }];
		EXPECT(index < choices.count, @"found the %@ option in %@", step, [[options valueForKey:@"title"] componentsJoinedByString:@" / "]);
		if (index >= choices.count) { REPORT(@"done"); return; }
		hookCalls = 0;
		[self tap:choices[index] in:button name:step];
		NSString *hex = received(4);
		NSString *match = [step isEqual:@"Transparency"] ? @"^3e0c0[01]000000086802110200010014..3c$" : @"^3e0c0[01]000000086802110202010000..3c$";
		EXPECT([hex rangeOfString:match options:NSRegularExpressionSearch].location != NSNotFound, @"choosing %@ sent %@ to the headphones (hook called %d times, last on the %@ thread)", step, hex.length ? hex : @"nothing", hookCalls, hookRanOnMainThread ? @"main" : @"background");
		[self describe:button as:@"after choosing"];
		REPORT(@"done");
	}];
}
@end

// Apple's checks that only SpringBoard loads these frameworks
@interface Lenient : NSAssertionHandler
@end
@implementation Lenient
- (void)handleFailureInMethod:(SEL)sel object:(id)object file:(NSString *)file lineNumber:(NSInteger)line description:(NSString *)format, ... { REPORT(@"ignored assertion: %@", format); }
- (void)handleFailureInFunction:(NSString *)name file:(NSString *)file lineNumber:(NSInteger)line description:(NSString *)format, ... { REPORT(@"ignored assertion: %@", format); }
@end

// how far the volume slider is pulled past its end, needs the real Control Center on iOS 26+
static double notStretched(id self, SEL _cmd) { return 0; }

static void uncaught(NSException *e) { REPORT(@"FAIL exception: %@", e.reason); }

int main(int argc, char **argv) {
	@autoreleasepool {
		NSSetUncaughtExceptionHandler(uncaught);
		NSThread.currentThread.threadDictionary[NSAssertionHandlerKey] = [Lenient new];
		// the Control Center module that owns this screen, brings in everything the screen needs
		if (!dlopen("/System/Library/ControlCenter/Bundles/MediaControlsAudioModule.bundle/MediaControlsAudioModule", RTLD_NOW)) REPORT(@"audio module: %s", dlerror());
		dlopen("/System/Library/PrivateFrameworks/ControlCenterUI.framework/ControlCenterUI", RTLD_NOW);
		dlopen("/System/Library/PrivateFrameworks/MediaControls.framework/MediaControls", RTLD_NOW);
		if (@available(iOS 26, *)) {
			Method stretch = class_getInstanceMethod(objc_getClass("CCUIBaseSliderView"), sel_registerName("_effectiveStretchAmount"));
			if (stretch) method_setImplementation(stretch, (IMP)notStretched);
		}
		NSString *tweak = [NSBundle.mainBundle pathForResource:@"Sonitus" ofType:@"dylib"];
		if (!dlopen(tweak.UTF8String, RTLD_NOW)) REPORT(@"FAIL tweak did not load: %s", dlerror());
		return UIApplicationMain(argc, argv, nil, @"AppDelegate");
	}
}

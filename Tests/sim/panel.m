// Hosts the real Sonitus preference bundle on top of the system's Preferences framework.
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>

// Cephei asks dpkg about the installed package, which a simulator doesn't have: answer from the package's own control file
static NSDictionary *controlFields(id self, SEL _cmd, NSArray *names, NSString *package) {
	NSMutableDictionary *fields = [NSMutableDictionary dictionary];
	NSString *control = [NSString stringWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"control" ofType:nil] encoding:NSUTF8StringEncoding error:nil];
	for (NSString *line in [control componentsSeparatedByString:@"\n"]) {
		NSRange colon = [line rangeOfString:@": "];
		if (colon.location != NSNotFound && [names containsObject:[line substringToIndex:colon.location]]) fields[[line substringToIndex:colon.location]] = [line substringFromIndex:NSMaxRange(colon)];
	}
	return fields;
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation AppDelegate
@end

// iOS 27 refuses to launch apps without a scene delegate
@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
	NSBundle *bundle = [NSBundle bundleWithPath:[NSBundle.mainBundle pathForResource:@"sonitusPreferences" ofType:@"bundle"]];
	NSError *error;
	if (![bundle loadAndReturnError:&error]) { NSLog(@"PANEL could not load: %@", error); exit(1); }
	Method getFields = class_getClassMethod(NSClassFromString(@"HBPackageUtils"), NSSelectorFromString(@"getFields:forPackage:"));
	if (getFields) method_setImplementation(getFields, (IMP)controlFields); else NSLog(@"PANEL no HBPackageUtils");
	NSString *page = NSProcessInfo.processInfo.environment[@"PAGE"];
	UIViewController *root = [[bundle principalClass] new];
	UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:root];
	if (page && ![root isKindOfClass:NSClassFromString(page)]) [navigation pushViewController:[NSClassFromString(page) new] animated:NO];
	self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
	// Settings is a split view too, which on an iPhone puts this navigation controller inside another one
	UISplitViewController *split = [UISplitViewController new];
	split.viewControllers = @[ [[UINavigationController alloc] initWithRootViewController:[UIViewController new]], navigation ];
	self.window.rootViewController = split;
	[self.window makeKeyAndVisible];
	NSLog(@"PANEL loaded %@ in %@ in %@", navigation.topViewController, navigation, navigation.navigationController);
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self printText:self.window]; });
}

// what is on screen, as text
- (void)printText:(UIView *)view {
	if ([view isKindOfClass:UILabel.class] && [(UILabel *)view text].length) NSLog(@"PANEL text: %@", [(UILabel *)view text]);
	if ([view isKindOfClass:UISwitch.class]) NSLog(@"PANEL switch: %@", [(UISwitch *)view isOn] ? @"on" : @"off");
	if ([view isKindOfClass:UISlider.class]) NSLog(@"PANEL slider: %g", [(UISlider *)view value]);
	if ([view isKindOfClass:NSClassFromString(@"PackageNameHeaderCell")]) {
		CGRect frame = [view convertRect:view.bounds toView:nil];
		BOOL full = frame.origin.x == 0 && frame.size.width == self.window.bounds.size.width;
		NSLog(@"PANEL %@ header %@ in a window of %g wide", full ? @"ok  " : @"FAIL", NSStringFromCGRect(frame), self.window.bounds.size.width);
	}
	for (UIView *child in view.subviews) [self printText:child];
}
@end

int main(int argc, char **argv) {
	@autoreleasepool {
		dlopen("/System/Library/PrivateFrameworks/Preferences.framework/Preferences", RTLD_NOW);
		return UIApplicationMain(argc, argv, nil, @"AppDelegate");
	}
}

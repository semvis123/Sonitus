// Hosts the real Sonitus preference bundle on top of the system's Preferences framework.
#import <UIKit/UIKit.h>
#import <dlfcn.h>

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
	NSBundle *bundle = [NSBundle bundleWithPath:[NSBundle.mainBundle pathForResource:@"sonitusPreferences" ofType:@"bundle"]];
	NSError *error;
	if (![bundle loadAndReturnError:&error]) { NSLog(@"PANEL could not load: %@", error); exit(1); }
	NSString *page = NSProcessInfo.processInfo.environment[@"PAGE"];
	UIViewController *root = [[bundle principalClass] new];
	UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:root];
	if (page && ![root isKindOfClass:NSClassFromString(page)]) [navigation pushViewController:[NSClassFromString(page) new] animated:NO];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
	self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
#pragma clang diagnostic pop
	self.window.rootViewController = navigation;
	[self.window makeKeyAndVisible];
	NSLog(@"PANEL loaded %@", navigation.topViewController);
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self printText:self.window]; });
	return YES;
}

// what is on screen, as text
- (void)printText:(UIView *)view {
	if ([view isKindOfClass:UILabel.class] && [(UILabel *)view text].length) NSLog(@"PANEL text: %@", [(UILabel *)view text]);
	if ([view isKindOfClass:UISwitch.class]) NSLog(@"PANEL switch: %@", [(UISwitch *)view isOn] ? @"on" : @"off");
	if ([view isKindOfClass:UISlider.class]) NSLog(@"PANEL slider: %g", [(UISlider *)view value]);
	for (UIView *child in view.subviews) [self printText:child];
}
@end

int main(int argc, char **argv) {
	@autoreleasepool {
		dlopen("/System/Library/PrivateFrameworks/Preferences.framework/Preferences", RTLD_NOW);
		return UIApplicationMain(argc, argv, nil, @"AppDelegate");
	}
}

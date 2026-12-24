// Hosts the real Sonitus preference bundle on top of the system's Preferences framework.
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>

#import <objc/message.h>
#import <notify.h>

@interface SonitusTestDevice : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) BOOL connected;
@end
@implementation SonitusTestDevice
@end

// the simulator has no Bluetooth: made-up paired headphones
@interface SonitusTestBluetooth : NSObject
@end
@implementation SonitusTestBluetooth
- (NSArray *)pairedDevices {
	NSMutableArray *devices = [NSMutableArray array];
	if ([NSProcessInfo.processInfo.environment[@"PAGE"] isEqualToString:@"unpaired"]) return devices;
	for (NSString *name in @[ @"Bose QC 35 II", @"WH-1000XM3", @"Soundcore Life Q30" ]) {
		SonitusTestDevice *device = [SonitusTestDevice new];
		device.name = name; device.connected = [name hasPrefix:@"WH"];
		[devices addObject:device];
	}
	return devices;
}
@end
static id testBluetooth(id self, SEL _cmd) { static id shared; return shared = shared ?: [SonitusTestBluetooth new]; }

@interface NSObject (Settings)
- (id)specifierForID:(NSString *)identifier;
- (NSIndexPath *)indexPathForSpecifier:(id)specifier;
- (id)readPreferenceValue:(id)specifier;
- (NSArray *)specifiers;
- (UIControl *)control;
@end

#define CHECK(condition, ...) NSLog(@"PANEL %@ %@", (condition) ? @"ok  " : @"FAIL", [NSString stringWithFormat:__VA_ARGS__])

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
	method_setImplementation(class_getClassMethod(NSClassFromString(@"BluetoothManager"), NSSelectorFromString(@"sharedInstance")), (IMP)testBluetooth);
	UIViewController *root = [[bundle principalClass] new];
	UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:root];
	self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
	// Settings is a split view too, which on an iPhone puts this navigation controller inside another one
	UISplitViewController *split = [UISplitViewController new];
	split.viewControllers = @[ [[UINavigationController alloc] initWithRootViewController:[UIViewController new]], navigation ];
	self.window.rootViewController = split;
	[self.window makeKeyAndVisible];
	NSLog(@"PANEL loaded %@", root);
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self use:navigation page:NSProcessInfo.processInfo.environment[@"PAGE"]]; });
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 9 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self printText:self.window]; });
}

static UITableView *tableOf(UIViewController *page) { return [page valueForKey:@"table"]; }
static UITableViewCell *cellOf(id page, id specifier) { return [tableOf(page) cellForRowAtIndexPath:[page indexPathForSpecifier:specifier]]; }
static void tapRow(id page, id specifier) { [page tableView:tableOf(page) didSelectRowAtIndexPath:[page indexPathForSpecifier:specifier]]; }
static id named(id page, NSString *name) {
	for (id specifier in [page specifiers]) if ([[specifier valueForKey:@"name"] isEqual:name]) return specifier;
	return nil;
}
static void later(double seconds, dispatch_block_t block) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, seconds * NSEC_PER_SEC), dispatch_get_main_queue(), block); }

- (void)use:(UINavigationController *)navigation page:(NSString *)page {
	id root = navigation.viewControllers.firstObject;
	id headphones = [root specifierForID:@"HeadphonesList"];
	NSString *(^shown)(void) = ^{ return cellOf(root, headphones).detailTextLabel.text; };
	UISwitch *enabled = (UISwitch *)[cellOf(root, [root specifierForID:@"Enabled"]) control];

	// left off by an earlier page
	if (![@[ @"main", @"off" ] containsObject:page] && !enabled.on) { enabled.on = YES; [enabled sendActionsForControlEvents:UIControlEventValueChanged]; }

	if ([page isEqualToString:@"main"]) {
		CHECK(enabled.on, @"enabled at first");
		CHECK([shown() isEqual:@"WH-1000XM3"], @"headphones row shows %@", shown());
		for (NSString *name in @[ @"GitHub", @"Get help", @"Twitter", @"Buy me a coffee" ]) {
			UITableViewCell *cell = cellOf(root, named(root, name));
			CHECK([cell isKindOfClass:NSClassFromString(@"SPBRowCell")] && cell.accessoryView, @"%@ row, text %@", name, cell.detailTextLabel.text);
		}
	} else if ([page isEqualToString:@"off"]) {
		enabled.on = NO; [enabled sendActionsForControlEvents:UIControlEventValueChanged];
		CHECK(![[root readPreferenceValue:[root specifierForID:@"Enabled"]] boolValue], @"switching off is saved");
		CHECK(![[cellOf(root, headphones) valueForKey:@"cellEnabled"] boolValue], @"the headphones row is dimmed");
	} else if ([page isEqualToString:@"unpaired"]) {
		CHECK([shown() isEqual:@"None paired"], @"headphones row shows %@", shown());
		tapRow(root, headphones);
	} else if ([page isEqualToString:@"headphones"]) {
		tapRow(root, headphones);
		later(1.5, ^{
			id list = navigation.topViewController;
			CHECK([list isKindOfClass:NSClassFromString(@"SPBHeadphonesListController")], @"tapping it opens %@", list);
			tapRow(list, named(list, @"Bose QC 35 II"));
			CHECK([[root readPreferenceValue:headphones] isEqual:@"Bose QC 35 II"], @"choosing others is saved: %@", [root readPreferenceValue:headphones]);
			[navigation popViewControllerAnimated:NO];
			later(1, ^{
				CHECK([shown() isEqual:@"Bose QC 35 II"], @"headphones row then shows %@", shown());
				tapRow(root, headphones);
				later(1, ^{ tapRow(navigation.topViewController, named(navigation.topViewController, @"WH-1000XM3")); });
			});
		});
	} else if ([page isEqualToString:@"sony"]) {
		tapRow(root, [root specifierForID:@"SonyOptions"]);
		later(1.5, ^{
			id sony = navigation.topViewController;
			NSString *(^level)(void) = ^{ return cellOf(sony, [sony specifierForID:@"SonyNCValueText"]).detailTextLabel.text; };
			CHECK([level() isEqual:@"None"], @"level at first: %@", level());
			UISlider *slider = (UISlider *)[cellOf(sony, [sony specifierForID:@"SonyNCValue"]) control];
			__block int notified = 0;
			int token;
			notify_register_dispatch("com.semvis.sonituspreferences/SonyOptions", &token, dispatch_get_main_queue(), ^(int t) { notified++; });
			later(0.5, ^{ CHECK(notified > 0, @"the tweak is told about it"); });
			for (NSNumber *value in @[ @2.2, @5.6, @7.4 ]) { slider.value = value.floatValue; [slider sendActionsForControlEvents:UIControlEventValueChanged]; }
			CHECK([level() isEqual:@"7"] && [[sony readPreferenceValue:[sony specifierForID:@"SonyNCValue"]] isEqual:@7], @"level after dragging to 7.4: %@, saved %@", level(), [sony readPreferenceValue:[sony specifierForID:@"SonyNCValue"]]);
			tapRow(sony, named(sony, @"Reset Sony options"));
			later(1, ^{ CHECK([level() isEqual:@"None"] && [[sony readPreferenceValue:[sony specifierForID:@"SonyNCValue"]] isEqual:@0], @"level after reset: %@", level()); });
		});
	}
}

// what is on screen, as text
- (void)printText:(UIView *)view {
	if ([view isKindOfClass:UILabel.class] && [(UILabel *)view text].length) NSLog(@"PANEL text: %@", [(UILabel *)view text]);
	if ([view isKindOfClass:UISwitch.class]) NSLog(@"PANEL switch: %@", [(UISwitch *)view isOn] ? @"on" : @"off");
	if ([view isKindOfClass:UISlider.class]) NSLog(@"PANEL slider: %g", [(UISlider *)view value]);
	if ([view isKindOfClass:NSClassFromString(@"PackageNameHeaderCell")]) {
		CGRect frame = [view convertRect:view.bounds toView:nil];
		BOOL full = frame.origin.x == 0 && frame.size.width == self.window.bounds.size.width;
		for (UIView *up = view; up; up = up.superview) NSLog(@"PANEL   in %@ %@", [up class], NSStringFromCGRect(up.frame));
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

// what the table does with the header, and what comes of it
@interface SonitusTestFrames : NSObject
@end
@implementation SonitusTestFrames
+ (void)load {
	Method method = class_getInstanceMethod(UITableViewCell.class, @selector(setFrame:));
	void (*original)(id, SEL, CGRect) = (void *)method_getImplementation(method);
	method_setImplementation(method, imp_implementationWithBlock(^(UITableViewCell *self, CGRect frame) {
		original(self, @selector(setFrame:), frame);
		if ([self isKindOfClass:NSClassFromString(@"PackageNameHeaderCell")]) NSLog(@"PANEL setFrame %@ became %@ in %@ %@", NSStringFromCGRect(frame), NSStringFromCGRect(self.frame), self.superview.class, NSStringFromCGRect(self.superview.frame));
	}));
}
@end

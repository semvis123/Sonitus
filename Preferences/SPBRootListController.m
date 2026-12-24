#import "SPBRootListController.h"
#import <BluetoothManager/BluetoothManager.h>

@implementation SPBRootListController

- (NSArray *)specifiers {
	if (!_specifiers) {
		_specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
		[[self specifierForID:@"About"] setProperty:@"Version " SPB_VERSION @" · Semvis © 2021" forKey:@"footerText"];
		[self updateHeadphones];
		[self updateEnabled:[self readPreferenceValue:[self specifierForID:@"Enabled"]]];
	}

	return _specifiers;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	// the header already shows the name, the title is only there for the back button of the next page
	self.navigationItem.titleView = [[UIView alloc] init];
}

- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	[self updateHeadphones];
	[self reloadSpecifierID:@"HeadphonesList"];
}

- (void)updateHeadphones {
	PSSpecifierCustom *specifier = (PSSpecifierCustom *)[self specifierForID:@"HeadphonesList"];
	NSString *name = [self headphonesName:specifier];
	[specifier setValues:@[ name ] titles:@[ name ]];
}

- (NSString *)headphonesName:(PSSpecifier *)specifier {
	NSString *chosen = [self readPreferenceValue:specifier];
	if (chosen.length) {
		return chosen;
	}
	NSArray *names = [[[BluetoothManager sharedInstance] pairedDevices] valueForKey:@"name"];
	// what the tweak looks for when nothing is chosen
	if ([names containsObject:@"WH-1000XM3"]) {
		return @"WH-1000XM3";
	}
	return names.count ? @"Choose" : @"None paired";
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
	[super setPreferenceValue:value specifier:specifier];
	if ([specifier.properties[@"key"] isEqualToString:@"Enabled"]) {
		[self updateEnabled:value];
		[[NSNotificationCenter defaultCenter] postNotificationName:SPBEnabledChanged object:value];
	}
}

- (void)updateEnabled:(NSNumber *)enabled {
	for (NSString *identifier in @[ @"HeadphonesList", @"SonyOptions" ]) {
		PSSpecifier *specifier = [self specifierForID:identifier];
		[specifier setProperty:enabled forKey:@"enabled"];
		[self cachedCellForSpecifier:specifier].cellEnabled = enabled.boolValue;
	}
}

@end

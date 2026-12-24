#import "SPBListController.h"
#import <BluetoothManager/BluetoothManager.h>

// The paired headphones, connected ones first
@interface SPBHeadphonesListController : SPBListController
@end

@implementation SPBHeadphonesListController

- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = @"Headphones";
	for (NSString *name in @[ @"BluetoothAvailabilityChangedNotification", @"BluetoothDeviceConnectSuccessNotification", @"BluetoothDeviceDisconnectSuccessNotification" ]) {
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadSpecifiers) name:name object:nil];
	}
}

- (NSArray *)specifiers {
	if (!_specifiers) {
		NSMutableArray *connected = [NSMutableArray array], *others = [NSMutableArray array];
		NSString *chosen = [self readPreferenceValue:self.specifier] ?: @"WH-1000XM3";
		for (BluetoothDevice *device in [[BluetoothManager sharedInstance] pairedDevices]) {
			if (!device.name.length) {
				continue;
			}
			PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:device.name target:self set:nil get:nil detail:nil cell:PSLinkCell edit:nil];
			row.buttonAction = @selector(choose:);
			[row setProperty:[SPBRowCell class] forKey:@"cellClass"];
			[row setProperty:[self tileWithSymbol:@"headphones" image:nil color:device.connected ? @"1F7DF2" : @"7D7D85"] forKey:@"iconImage"];
			if ([device.name isEqualToString:chosen]) {
				[row setProperty:@"checkmark" forKey:@"accessorySymbol"];
			}
			[device.connected ? connected : others addObject:row];
		}

		NSMutableArray *specifiers = [NSMutableArray array];
		if (connected.count) {
			[specifiers addObject:[PSSpecifier groupSpecifierWithName:@"Connected"]];
			[specifiers addObjectsFromArray:connected];
		}
		if (others.count || !connected.count) {
			[specifiers addObject:[PSSpecifier groupSpecifierWithName:others.count ? @"Paired" : nil]];
			[specifiers addObjectsFromArray:others];
		}
		PSSpecifier *help = connected.count && !others.count ? specifiers.firstObject : specifiers[connected.count ? connected.count + 1 : 0];
		[help setProperty:others.count || connected.count ? @"Sonitus only changes the headphones you choose here. Missing yours? Pair them in Bluetooth settings first."
			: @"No paired headphones. Pair them in Bluetooth settings first, then choose them here." forKey:@"footerText"];
		_specifiers = specifiers;
	}

	return _specifiers;
}

- (void)choose:(PSSpecifier *)row {
	[self setPreferenceValue:row.name specifier:self.specifier];
	[self reloadSpecifiers];
}

@end

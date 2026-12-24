#import <Tweak.h>
#import <dlfcn.h>
#import <notify.h>

NSString *previous = @"AVOutputDeviceBluetoothListeningModeNormal";

%hook AVOutputDevice

-(id)availableBluetoothListeningModes {
	if ([preferences boolForKey:@"Enabled"] && [self.name isEqual:(NSString *)[preferences objectForKey:@"HeadphonesName"]]){
		NSArray *options = [NSArray arrayWithObjects:@"AVOutputDeviceBluetoothListeningModeNormal",
							@"AVOutputDeviceBluetoothListeningModeActiveNoiseCancellation",
							@"AVOutputDeviceBluetoothListeningModeAudioTransparency",
							nil];
		return options;
	}
	return %orig;
}

-(BOOL)setCurrentBluetoothListeningMode:(id)arg1 error:(id*)arg2  {
	previous = arg1;

	if ([preferences boolForKey:@"Enabled"] && [self.name isEqual:(NSString *)[preferences objectForKey:@"HeadphonesName"]]) {
		NSArray *accessories = [[EAAccessoryManager sharedAccessoryManager] connectedAccessories];
		for (EAAccessory *accessory in accessories) {
			if ([self valueForKey:@"ID"] != nil && [accessory valueForKey:@"macAddress"] != nil && [[self valueForKey:@"ID"] containsString:[accessory valueForKey:@"macAddress"]]){
				if ([accessory.protocolStrings containsObject:@"jp.co.sony.songpal.mdr.link"]){
					[[SonyController sharedInstance] setCurrentBluetoothListeningMode:arg1 forAccessory:accessory v2:NO withPreferences:preferences];
				} else if ([accessory.protocolStrings containsObject:@"jp.co.sony.songpal.mdr.link2"]){
					[[SonyController sharedInstance] setCurrentBluetoothListeningMode:arg1 forAccessory:accessory v2:YES withPreferences:preferences];
				} else if ([accessory.protocolStrings containsObject:@"com.bose.bmap"]){
					[[BoseController sharedInstance] setCurrentBluetoothListeningMode:arg1 forAccessory:accessory v2:NO];
				} else if ([accessory.protocolStrings containsObject:@"com.bose.bmap2"]){
					[[BoseController sharedInstance] setCurrentBluetoothListeningMode:arg1 forAccessory:accessory v2:YES];
				}
				return YES;
			}
		}
		[[SoundcoreController sharedInstance] setCurrentBluetoothListeningMode:arg1];
		return YES;
	}
	return %orig;
}

-(id)currentBluetoothListeningMode {
	if ([preferences boolForKey:@"Enabled"] && [self.name isEqual:(NSString *)[preferences objectForKey:@"HeadphonesName"]]) {
		return previous;
	}
	return %orig;
}
%end

%group ListeningModeOff
%hook MRUHearingServiceController

// Newer iOS versions (seen on 18.5 and 27) hide Off unless the headphones' hearing record allows it, other brands don't have such a record
-(BOOL)primaryListeningModeOffAllowed {
	NSString *name = [[[self outputDeviceRouteController] primaryOutputDeviceRoute] routeName];
	return ([preferences boolForKey:@"Enabled"] && [name isEqual:[preferences objectForKey:@"HeadphonesName"]]) || %orig;
}
%end
%end

%ctor {
	preferences = [[HBPreferences alloc] initWithIdentifier:@"com.semvis.sonituspreferences"];
	[preferences registerDefaults:@{
		@"Enabled": @YES,
		@"HeadphonesName": @"WH-1000XM3",
		@"SonyWindReductionSupport": @YES,
		@"SonyNCValue": @0,
		@"SonyfocusOnVoiceNC": @NO,
		@"SonyASMValue": @20,
		@"SonyFocusOnVoiceASM": @NO
	}];

	// Not Cephei's own notification, that one reads all settings again for every step of a slider
	int token;
	notify_register_dispatch("com.semvis.sonituspreferences/SonyOptions", &token, dispatch_get_main_queue(), ^(int token) {
		[[SonyController sharedInstance] applyPreferences:preferences];
	});

	// AVOutputDevice moved from AVFoundation to AVFCore (iOS 15) and AVRouting (iOS 26), AVFoundation pulls
	// it in on all of them. Without this the hooks silently don't install if it isn't loaded yet.
	dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_NOW);
	%init;

	dlopen("/System/Library/PrivateFrameworks/MediaControls.framework/MediaControls", RTLD_NOW);
	if (%c(MRUHearingServiceController)) {
		%init(ListeningModeOff);
	}
}

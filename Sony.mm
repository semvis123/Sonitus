#import "Sony.h"

// the last change, which can come from any thread
@interface SonyController ()
@property (strong) NSString *lastListeningMode;
@property (strong) NSString *lastHeadphonesName;
@property (strong) EAAccessory *lastAccessory;
@property BOOL lastV2;
@end

@implementation SonyController {
	bool focusOnVoiceNC;
	bool focusOnVoiceASM;
	bool windReductionSupport;
	char pingPong;
	char NCValue;
	char ASMValue;
	dispatch_source_t closeSessionTimer;
	int preferenceChanges;
}

+(SonyController *)sharedInstance {
	static SonyController *sonyController = nil;
	if (sonyController == nil) {
		sonyController = [SonyController new];
	}

	return sonyController;
}

-(void)setCurrentBluetoothListeningMode:(NSString *)listeningMode forAccessory:(EAAccessory *)accessory v2: (BOOL)v2 withPreferences:(HBPreferences *)preferences {
	self.lastListeningMode = listeningMode;
	self.lastHeadphonesName = [preferences objectForKey:@"HeadphonesName"];
	self.lastAccessory = accessory;
	self.lastV2 = v2;

	pingPong = pingPong && [[SessionController sharedController] sessionIsOpen]? 0x00: 0x01;

	[[SessionController sharedController] setupControllerForAccessory:accessory withProtocolString: v2 ? @"jp.co.sony.songpal.mdr.link2": @"jp.co.sony.songpal.mdr.link"];
	[[SessionController sharedController] openSession];

	dispatch_queue_t queue = dispatch_queue_create("com.semvis.sonitus.queue", NULL);

	dispatch_async(queue, ^{
		[[[SessionController sharedController] writeDataCondition] lock];
		while (![[SessionController sharedController] hasSpaceAvailable] && [[SessionController sharedController] writeDataLength] != 0) {
			[[[SessionController sharedController] writeDataCondition] wait];
		}
		[[[SessionController sharedController] writeDataCondition] unlock];
		bool isOff = [listeningMode isEqual:@"AVOutputDeviceBluetoothListeningModeNormal"];
		bool isNC = [listeningMode isEqual:@"AVOutputDeviceBluetoothListeningModeActiveNoiseCancellation"];
		bool wfxm5 = [preferences boolForKey:@"WF1000XM5"];
		char sendStatus = v2? 0x1 : isOff ? 0x00 : 0x11;
		char ncAsmValue = isNC? [preferences integerForKey:@"SonyNCValue"] : [preferences integerForKey:@"SonyASMValue"];
		char focusOnVoice = isNC? [preferences integerForKey:@"SonyFocusOnVoiceNC"] : [preferences integerForKey:@"SonyFocusOnVoiceASM"];
		char dualSingleValue = ncAsmValue == 0 ? ([preferences boolForKey:@"SonyWindReductionSupport"]? 0x2: 0x1) : (ncAsmValue == 1 ? 0x1 : 0x0);
		char settingType = ![preferences boolForKey:@"SonyWindReductionSupport"] && ncAsmValue == 0 ? 0x0 : 0x2;
		char inquiredType = v2? 0x15 : 0x2;
		char command[] = {0x0c, pingPong, 0x00, 0x00, 0x00, 0x08, 0x68, inquiredType, sendStatus, static_cast<char>(v2 ? !isOff : settingType), static_cast<char>(v2 ? !isNC : dualSingleValue), static_cast<char>(v2 ? focusOnVoice? 0x5 : 0x2 : !!settingType), focusOnVoice, ncAsmValue};
		size_t commandSize = sizeof(command);
		if (wfxm5 && v2) {
			//  0x3e 0x0c 0x00 0x00 0x00 0x00 0x07 0x68 0x17 0x01 0x01 0x01 0x00 0x14 0xffffffa9 0x3c // transparency
			//  0x3e 0x0c 0x00 0x00 0x00 0x00 0x07 0x68 0x17 0x01 0x01 0x00 0x00 0x14 0xffffffa8 0x3c // noise canceling
			//  0x3e 0x0c 0x01 0x00 0x00 0x00 0x07 0x68 0x17 0x01 0x00 0x00 0x00 0x14 0xffffffa8 0x3c // off
			//  0x3e 0x0c 0x01 0x00 0x00 0x00 0x07 0x68 0x17 0x01 0x01 0x01 0x01 0x14 0xffffffa8 0x3c // transparency - focus on voice
			char newCommand[] = {0x0c, pingPong, 0x00, 0x00, 0x00, 0x07, 0x68, 0x17, 0x01, !isOff, ncAsmValue >= 1, focusOnVoice, static_cast<char>(ncAsmValue <= 0 ? 1 : ncAsmValue)};
			memcpy(command, newCommand, sizeof(newCommand));
			commandSize = sizeof(newCommand);
		}

		unsigned char sum = 0;
		for (int i = 0; i < commandSize; i++){
			sum += command[i];
		}

		char commandPacked[1 + sizeof(command) + 2];
		commandPacked[0] = 0x3e;
		memcpy(&commandPacked[1], command, commandSize);
		commandPacked[1 + commandSize] = sum;
		commandPacked[1 + commandSize + 1] = 0x3c;

		[[SessionController sharedController] writeData:[NSData dataWithBytes:commandPacked length:1 + commandSize + 2]];
		[[[SessionController sharedController] writeDataCondition] lock];
		while (![[SessionController sharedController] hasSpaceAvailable] && [[SessionController sharedController] writeDataLength] != 0){
			[[[SessionController sharedController] writeDataCondition] wait];
		}
		[[[SessionController sharedController] writeDataCondition] unlock];

		if (closeSessionTimer != nil){
			dispatch_source_cancel(closeSessionTimer);
			closeSessionTimer = nil;
		}
		closeSessionTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
		if (closeSessionTimer) {
			dispatch_source_set_timer(closeSessionTimer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 10 ), DISPATCH_TIME_FOREVER, (1ull * NSEC_PER_SEC) / 10);
			dispatch_source_set_event_handler(closeSessionTimer, ^{
				[[SessionController sharedController] closeSession];
			});
			dispatch_resume(closeSessionTimer);
		}
	});
}

// Sends the current mode again with the new settings. Called on the main queue for every step of a slider, only the last one counts.
-(void)applyPreferences:(HBPreferences *)preferences {
	int change = ++preferenceChanges;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
		if (change != preferenceChanges || !self.lastAccessory.connected || [self.lastListeningMode isEqual:@"AVOutputDeviceBluetoothListeningModeNormal"]
			|| ![preferences boolForKey:@"Enabled"] || ![self.lastHeadphonesName isEqual:[preferences objectForKey:@"HeadphonesName"]]) {
			return;
		}
		[self setCurrentBluetoothListeningMode:self.lastListeningMode forAccessory:self.lastAccessory v2:self.lastV2 withPreferences:preferences];
	});
}

-(NSString *)getCurrentListeningModeOfAccessory: (EAAccessory *)accessory {
	return nil;
}
@end

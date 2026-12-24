#import "Soundcore.h"
#import <rootless.h>

@implementation SoundcoreController {
	int searches;
}

+(SoundcoreController *)sharedInstance {
	static SoundcoreController *soundcoreController = nil;
	if (soundcoreController == nil) {
		soundcoreController = [SoundcoreController new];
	}

	return soundcoreController;
}

-(instancetype)init {
	self = [super init];
	if (self) {
		self.centralQueue = dispatch_queue_create("com.semvis.sonitus", DISPATCH_QUEUE_SERIAL);
	}
	return self;
}

-(void)setCurrentBluetoothListeningMode:(NSString *)listeningMode {
	pid_t pid;
	const char *args[] = {"killall", "-9", "SoundCore", NULL};
	posix_spawn(&pid, ROOT_PATH("/usr/bin/killall"), NULL, NULL, (char *const *)args, NULL);

	dispatch_async(self.centralQueue, ^{
		self.shouldChangeTolisteningMode = listeningMode;
		if (self.centralManager == nil) {
			self.centralManager = [[CBCentralManager alloc] initWithDelegate:self queue:self.centralQueue];
		}
		[self changeListeningMode];

		// stop searching when there are no such headphones
		int search = ++searches;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), self.centralQueue, ^{
			if (search == searches) {
				self.shouldChangeTolisteningMode = nil;
				if (self.centralManager.isScanning) {
					[self.centralManager stopScan];
				}
			}
		});
	});
}

// Bluetooth only accepts commands once it's ready, which takes a moment after creating the central manager
-(void)changeListeningMode {
	if (self.shouldChangeTolisteningMode == nil || self.centralManager.state != CBManagerStatePoweredOn) {
		return;
	}
	if (self.peripheral != nil && self.foundCharacteristic != nil) {
		if (self.peripheral.state == CBPeripheralStateConnected) {
			[self setListeningMode:self.shouldChangeTolisteningMode forPeripheral:self.peripheral forCharacteristic:self.foundCharacteristic initializeConnection:NO];
		} else {
			[self.centralManager connectPeripheral:self.peripheral options:nil];
		}
	} else {
		[self.centralManager scanForPeripheralsWithServices:@[[CBUUID UUIDWithString:@"DAF51C01"],[CBUUID UUIDWithString:@"DAF51A01"]] options:@{CBCentralManagerScanOptionAllowDuplicatesKey:@YES}];
	}
}

-(void)setListeningMode:(NSString *)listeningMode forPeripheral:(CBPeripheral *)peripheral forCharacteristic:(CBCharacteristic *)characteristic initializeConnection:(BOOL)initialize {
	bool isOff = [listeningMode isEqual:@"AVOutputDeviceBluetoothListeningModeNormal"];
	bool isNC = [listeningMode isEqual:@"AVOutputDeviceBluetoothListeningModeActiveNoiseCancellation"];
	self.shouldChangeTolisteningMode = nil;
	if (initialize) {
		Byte initializeCommand[] = {0x08, 0xee, 0x00, 0x00, 0x00, 0x01, 0x01, 0x0a, 0x00, 0x02};
		NSData *initializeData = [NSData dataWithBytes:initializeCommand length:sizeof(initializeCommand)];
		[peripheral writeValue:initializeData forCharacteristic:characteristic type:CBCharacteristicWriteWithoutResponse];
		Byte initializeCommand2[] = {0x08, 0xee, 0x00, 0x00, 0x00, 0x05, 0x01, 0x0a, 0x00, 0x06};
		NSData *initializeData2 = [NSData dataWithBytes:initializeCommand2 length:sizeof(initializeCommand2)];
		[peripheral writeValue:initializeData2 forCharacteristic:characteristic type:CBCharacteristicWriteWithoutResponse];
	}

	Byte command[] = { 0x08, 0xee, 0x00, 0x00, 0x00, 0x06, 0x81, 0x0e, 0x00, static_cast<Byte>(isOff ? 0x02 : isNC ? 0x00 : 0x01), 0x00, 0x01, 0x00, static_cast<Byte>(isOff ? 0x8e : isNC ? 0x8c : 0x8d)};
	NSData *data = [NSData dataWithBytes:command length:sizeof(command)];
	[peripheral writeValue:data forCharacteristic:characteristic type:CBCharacteristicWriteWithoutResponse];
}

-(NSString *)getCurrentListeningMode {
	return nil;
}

-(void)centralManagerDidUpdateState:(CBCentralManager *)central {
	[self changeListeningMode];
}


-(void)centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)peripheral advertisementData:(NSDictionary *)advertisementData RSSI:(NSNumber *)RSSI {
	self.peripheral = peripheral;
	self.peripheral.delegate = self;
	if (peripheral.state != CBPeripheralStateConnected) {
		[self.centralManager connectPeripheral:self.peripheral options:nil];
	} else {
		if (self.shouldChangeTolisteningMode != nil) {
			if (self.foundCharacteristic != nil) {
				[self setListeningMode:self.shouldChangeTolisteningMode forPeripheral:peripheral forCharacteristic:self.foundCharacteristic initializeConnection:NO];
			} else {
				[self.peripheral discoverServices:nil];
			}
		}
	}
}
-(void)centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)peripheral {
	peripheral.delegate = self;
	[peripheral discoverServices:nil];
}
-(void)peripheral:(CBPeripheral *)peripheral didDiscoverServices:(NSError *)error {
	if (error) return;

	for (CBService *service in peripheral.services) {
		peripheral.delegate = self;
		[peripheral discoverCharacteristics:nil forService:service];
	}
}
-(void)peripheral:(CBPeripheral *)peripheral didDiscoverCharacteristicsForService:(CBService *)service error:(NSError *)error {
	if (error) return;

	for (CBCharacteristic *characteristic in service.characteristics) {
		if ([characteristic.UUID isEqual:[CBUUID UUIDWithString:@"7777"]]) {
			self.foundCharacteristic = characteristic;
			if (self.shouldChangeTolisteningMode != nil) {
				[self.centralManager stopScan];
				[self setListeningMode:self.shouldChangeTolisteningMode forPeripheral:peripheral forCharacteristic:self.foundCharacteristic initializeConnection:YES];
			}
			break;
		}
	}
}
@end

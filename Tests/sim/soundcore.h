// Fake Soundcore headphones. Bluetooth needs a moment to start and ignores commands until then, like the real one.
#import <CoreBluetooth/CoreBluetooth.h>

static BOOL scanning, poweredOn, soundcoreInRange;
static id<CBCentralManagerDelegate> bluetoothDelegate;
static dispatch_queue_t bluetoothQueue;
static id central;
static NSMutableData *soundcoreData = [NSMutableData data];

@interface SoundcoreCharacteristic : NSObject
@end
@implementation SoundcoreCharacteristic
- (CBUUID *)UUID { return [CBUUID UUIDWithString:@"7777"]; }
- (NSArray *)characteristics { return @[ self ]; }   // also plays its service
@end

@interface SoundcorePeripheral : NSObject
@property (nonatomic) CBPeripheralState state;
@property (nonatomic, weak) id<CBPeripheralDelegate> delegate;
@property (nonatomic, strong) NSArray *services;
@end
@implementation SoundcorePeripheral
- (void)discoverServices:(id)uuids {
	self.services = @[ [SoundcoreCharacteristic new] ];
	dispatch_async(bluetoothQueue, ^{ [self.delegate peripheral:(CBPeripheral *)self didDiscoverServices:nil]; });
}
- (void)discoverCharacteristics:(id)uuids forService:(CBService *)service {
	dispatch_async(bluetoothQueue, ^{ [self.delegate peripheral:(CBPeripheral *)self didDiscoverCharacteristicsForService:service error:nil]; });
}
- (void)writeValue:(NSData *)value forCharacteristic:(id)characteristic type:(NSInteger)type {
	if (self.state == CBPeripheralStateConnected) @synchronized (soundcoreData) { [soundcoreData appendData:value]; }
}
@end
static SoundcorePeripheral *soundcore = [SoundcorePeripheral new];

static id centralInit(id self, SEL _cmd, id delegate, dispatch_queue_t queue) {
	central = self; bluetoothDelegate = delegate; bluetoothQueue = queue;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), queue, ^{ poweredOn = YES; [delegate centralManagerDidUpdateState:self]; });
	return self;
}
static NSInteger centralState(id self, SEL _cmd) { return poweredOn ? CBManagerStatePoweredOn : CBManagerStateUnknown; }
static BOOL centralScanning(id self, SEL _cmd) { return scanning; }
static void centralScan(id self, SEL _cmd, id services, id options) {
	if (!poweredOn) return;
	scanning = YES;
	if (soundcoreInRange) dispatch_async(bluetoothQueue, ^{ [bluetoothDelegate centralManager:self didDiscoverPeripheral:(CBPeripheral *)soundcore advertisementData:@{} RSSI:@-50]; });
}
static void centralStop(id self, SEL _cmd) { scanning = NO; }
static void centralConnect(id self, SEL _cmd, id peripheral, id options) {
	soundcore.state = CBPeripheralStateConnected;
	dispatch_async(bluetoothQueue, ^{ [bluetoothDelegate centralManager:self didConnectPeripheral:peripheral]; });
}

static void connectFakeSoundcore(void) {
	Class c = objc_getClass("CBCentralManager");
	struct { SEL sel; IMP imp; const char *types; } methods[] = {
		{ @selector(initWithDelegate:queue:), (IMP)centralInit, "@@:@@" }, { @selector(state), (IMP)centralState, "q@:" }, { @selector(isScanning), (IMP)centralScanning, "B@:" },
		{ @selector(scanForPeripheralsWithServices:options:), (IMP)centralScan, "v@:@@" }, { @selector(stopScan), (IMP)centralStop, "v@:" }, { @selector(connectPeripheral:options:), (IMP)centralConnect, "v@:@@" },
	};
	for (auto &m : methods) class_replaceMethod(c, m.sel, m.imp, m.types);
}

static NSString *soundcoreReceived(dispatch_block_t tap) {
	@synchronized (soundcoreData) { [soundcoreData setLength:0]; }
	tap();
	[[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];
	NSMutableString *hex = [NSMutableString string];
	@synchronized (soundcoreData) { for (NSUInteger i = 0; i < soundcoreData.length; i++) [hex appendFormat:@"%02x", ((const uint8_t *)soundcoreData.bytes)[i]]; }
	return hex;
}

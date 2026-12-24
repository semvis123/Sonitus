// Runs inside an iOS Simulator runtime (simctl spawn) and checks that every private class and
// selector Sonitus relies on still exists there. Exits non-zero if one is missing.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static int missing = 0;

static void load(NSString *name) {
	for (NSString *dir in @[@"Frameworks", @"PrivateFrameworks"]) {
		NSString *path = [NSString stringWithFormat:@"/System/Library/%@/%@.framework/%@", dir, name, name];
		if (dlopen(path.UTF8String, RTLD_NOW)) return;
	}
	printf("could not load %s: %s\n", name.UTF8String, dlerror());
}

static void check(const char *cls, BOOL isMeta, const char *sel) {
	Class c = objc_getClass(cls);
	Method m = c ? (isMeta ? class_getClassMethod(c, sel_registerName(sel)) : class_getInstanceMethod(c, sel_registerName(sel))) : NULL;
	if (!m) missing++;
	const char *image = c ? class_getImageName(c) : NULL;
	printf("%-8s %c[%s %s] %s  <%s>\n", m ? "ok" : "MISSING", isMeta ? '+' : '-', cls, sel,
		m ? method_getTypeEncoding(m) : "", image ? (strrchr(image, '/') ?: image) : "class not found");
}

int main(int argc, char **argv) {
	@autoreleasepool {
		printf("%s\n", NSProcessInfo.processInfo.operatingSystemVersionString.UTF8String);
		// AVFoundation alone must bring AVOutputDevice in, wherever the OS currently keeps it
		load(@"AVFoundation");
		printf("AVOutputDevice after AVFoundation only: %s\n", objc_getClass("AVOutputDevice") ? "yes" : "NO");
		for (NSString *name in @[@"ExternalAccessory", @"BluetoothManager", @"MediaControls", @"Preferences"]) load(name);

		check("AVOutputDevice", NO, "availableBluetoothListeningModes");
		check("AVOutputDevice", NO, "currentBluetoothListeningMode");
		check("AVOutputDevice", NO, "setCurrentBluetoothListeningMode:error:");
		check("AVOutputDevice", NO, "name");
		check("AVOutputDevice", NO, "ID");
		check("EAAccessory", NO, "macAddress");
		check("EAAccessory", NO, "protocolStrings");
		check("EAAccessoryManager", YES, "sharedAccessoryManager");
		check("EAAccessoryManager", NO, "connectedAccessories");
		check("EASession", NO, "initWithAccessory:forProtocol:");
		check("BluetoothManager", YES, "sharedInstance");
		check("BluetoothManager", NO, "pairedDevices");
		check("PSListController", NO, "loadSpecifiersFromPlistName:target:");
		check("PSListController", NO, "specifierForID:");
		check("PSSpecifier", NO, "setValues:titles:");
		check("MRUListeningModeController", NO, "updatePrimaryListeningMode");
		check("MRUHearingServiceController", NO, "primaryListeningModeOffAllowed");

		// `probe wait` keeps the process alive so lldb can read the shared cache through it
		if (argc > 1) {
			for (NSString *name in @[@"MRUHearingServiceController", @"MRUListeningModeController", @"MRUSystemOutputDeviceRouteController"]) {
				unsigned count = 0;
				Method *list = class_copyMethodList(NSClassFromString(name), &count);
				for (unsigned i = 0; i < count; i++) printf("method -[%s %s] %s\n", name.UTF8String, sel_getName(method_getName(list[i])), method_getTypeEncoding(list[i]));
				free(list);
			}
			fflush(stdout);
			sleep(300);
		}
	}
	return missing ? 1 : 0;
}

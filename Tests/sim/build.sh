#!/bin/bash
# build.sh <source dir> <output dir>: build Cephei, the tweak and the settings panel for the iOS Simulator.
# Needs THEOS and CEPHEI (a libcephei checkout) in the environment.
set -euo pipefail
src=$(cd "$1" && pwd); mkdir -p "$2"; out=$(cd "$2" && pwd); here=$(cd "$(dirname "$0")" && pwd)
sdk=(-isysroot "$(xcrun --sdk iphonesimulator --show-sdk-path)" -arch arm64 -mios-simulator-version-min=15.0)
clang() { xcrun -sdk iphonesimulator clang "${sdk[@]}" "$@"; }

# The simulator SDK has no private frameworks: link against empty stand-ins with the right install names,
# the symbols resolve against Apple's frameworks in the runtime
stubs=$THEOS/lib
if [ ! -d "$stubs/Preferences.framework" ]; then
	for name in Preferences MobileIcons BluetoothManager; do
		mkdir -p "$stubs/$name.framework"
		clang -dynamiclib -install_name "/System/Library/PrivateFrameworks/$name.framework/$name" -x c /dev/null -o "$stubs/$name.framework/$name"
	done
	clang -dynamiclib -install_name /usr/lib/libMobileGestalt.dylib -x c /dev/null -o "$stubs/libMobileGestalt.dylib"
fi

if [ ! -d "$out/Frameworks/CepheiPrefs.framework" ]; then
	# Cephei saves its Swift modules under the device name, the simulator compiler wants its own
	perl -pi -e 's/apple-ios\.\$\$file/apple-ios-simulator.\$\$file/' "$CEPHEI"/{main,ui,prefs}/Makefile
	(cd "$CEPHEI" && gmake stage CEPHEI_SIMULATOR=1 ARCHS=arm64 FINALPACKAGE=1 "TARGET_CODESIGN_FLAGS=--force --sign -" "ADDITIONAL_LDFLAGS=-F$CEPHEI/.theos/obj -F$CEPHEI/.theos/obj/iphone_simulator -Xlinker -no_warn_inits -Xlinker -undefined -Xlinker dynamic_lookup")
	mkdir -p "$out/Frameworks"
	for name in Cephei CepheiUI CepheiPrefs; do cp -R "$(find "$CEPHEI/.theos/_" -name "$name.framework" -type d | head -1)" "$out/Frameworks/"; done
	find "$CEPHEI/.theos/_" -name '*.bundle' -maxdepth 6 -exec cp -R {} "$out/" \;
fi

common=(-fobjc-arc -I"$src" -I"$THEOS/vendor/include" -I"$THEOS/include" -F"$out/Frameworks" -F"$stubs" '-DTHEOS_PACKAGE_INSTALL_PREFIX=""'
	-Wno-deprecated-declarations -Wl,-undefined,dynamic_lookup -Wl,-rpath,"$out/Frameworks" -Wl,-rpath,@executable_path/Frameworks)

"$THEOS/bin/logos.pl" -c generator=internal "$src/Tweak.xm" > "$out/Tweak.mm"
clang -dynamiclib -std=c++17 -lc++ "${common[@]}" "$out/Tweak.mm" "$src"/{SessionController,Sony,Bose,Soundcore,Sennheiser}.mm \
	-framework Foundation -framework ExternalAccessory -framework CoreBluetooth -framework Cephei -o "$out/Sonitus.dylib"
clang -fobjc-arc "$here/probe.m" -framework Foundation -o "$out/probe"
clang -std=c++17 -lc++ "${common[@]}" "$here/e2e.mm" -framework Foundation -framework ExternalAccessory -framework CoreBluetooth -o "$out/e2e"

# the real SpringBoard, only for this branch
if [ -f "$here/springboard.mm" ]; then
	clang -dynamiclib "-DDIR=\"$out\"" "$here/loader.c" -o "$out/loader.dylib"
	clang -dynamiclib -std=c++17 -lc++ "${common[@]}" "-DDIR=\"$out\"" "$here/springboard.mm" -framework UIKit -framework QuartzCore -framework Foundation -framework ExternalAccessory -o "$out/springboard.dylib"
fi

# finish_app <app> <executable> <bundle id>
finish_app() {
	cat > "$1/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$3</string>
<key>CFBundleExecutable</key><string>$2</string>
<key>CFBundleName</key><string>$2</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>15.0</string>
<key>UILaunchScreen</key><dict/>
<key>UIApplicationSceneManifest</key><dict>
	<key>UIApplicationSupportsMultipleScenes</key><false/>
	<key>UISceneConfigurations</key><dict><key>UIWindowSceneSessionRoleApplication</key><array><dict>
		<key>UISceneConfigurationName</key><string>Default</string>
		<key>UISceneDelegateClassName</key><string>SceneDelegate</string>
	</dict></array></dict>
</dict>
<key>UIDeviceFamily</key><array><integer>1</integer></array>
<key>NSBluetoothAlwaysUsageDescription</key><string>Paired headphones</string>
</dict></plist>
PLIST
	find "$1" -name '*.framework' -maxdepth 2 -exec codesign -fs - {} \;
	find "$1" \( -name '*.dylib' -o -name '*.bundle' \) -maxdepth 1 -exec codesign -fs - {} \;
	codesign -fs - "$1"
}

# settings panel, hosted by a minimal app
app=$out/SonitusPanel.app; rm -rf "$app"; mkdir -p "$app/sonitusPreferences.bundle"
cp -R "$out/Frameworks" "$app/"
cp -R "$src"/Preferences/Resources/* "$app/sonitusPreferences.bundle/"
clang -bundle -fmodules "${common[@]}" "-DSPB_VERSION=@\"$(sed -n 's/^Version: //p' "$src/control")\"" "$src"/Preferences/*.m -framework UIKit -framework BluetoothManager -framework Preferences \
	-framework Cephei -framework CepheiPrefs -o "$app/sonitusPreferences.bundle/sonitusPreferences"
clang -fobjc-arc "$here/panel.m" -framework UIKit -o "$app/SonitusPanel"
cp "$src/control" "$app/"
finish_app "$app" SonitusPanel com.semvis.sonitus.panel

# Control Center's volume and noise control screen, hosted by a minimal app
app=$out/NoiseControl.app; rm -rf "$app"; mkdir -p "$app"
cp -R "$out/Frameworks" "$app/"; cp "$out/Sonitus.dylib" "$app/"
clang -std=c++17 -lc++ "${common[@]}" "$here/noisecontrol.mm" -framework UIKit -framework QuartzCore -framework Foundation -framework ExternalAccessory -o "$app/NoiseControl"
finish_app "$app" NoiseControl com.semvis.sonitus.noisecontrol

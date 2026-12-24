#!/bin/bash
# run.sh probe|e2e|panel|noise <build dir>: run a built test on the newest installed iPhone simulator
set -uo pipefail
out=$(cd "$2" && pwd)
# IOS picks the version, e.g. 26.2 or 27
export IOS=${IOS//./-}
read -r udid name <<< "$(xcrun simctl list devices available -j | jq -r '[.devices | to_entries[] | select(.key | test("iOS-" + env.IOS + "(-|$)")) | .key as $os | .value[] | select(.name | test("^iPhone [0-9]+$")) | {os: ($os | sub(".*iOS-"; "")), udid, name}] | sort_by(.os) | last | "\(.udid) \(.name) (iOS \(.os))"')"
[ "$udid" = null ] && { echo "no iPhone simulator for iOS $IOS"; xcrun simctl list runtimes; exit 1; }
echo "using $name"
xcrun simctl boot "$udid" 2>/dev/null
perl -e 'alarm 420; exec @ARGV' xcrun simctl bootstatus "$udid" | tail -1

started=$(mktemp)
crashes() {
	sleep 5
	for report in $(find ~/Library/Logs/DiagnosticReports -name "$1*.ips" -newer "$started" | head -${2:-3}); do
		echo "crash: $(basename "$report")"
		tail -n +2 "$report" | jq -r '. as $r | (.parentProc | tostring), (.exception | tostring), (.termination | tostring), (.asi | tostring), ((.lastExceptionBacktrace // .threads[.faultingThread].frames)[:18][] | "   " + (($r.usedImages[.imageIndex].name // "?") + " " + (.symbol // (.imageOffset | tostring)))), "   ours: " + ([.usedImages[].name // "" | select(test("Sonitus|springboard|loader|e2e"))] | join(" "))' | cut -c1-600
	done
}

if [ "$1" = probe ]; then
	xcrun simctl spawn "$udid" "$out/probe" < /dev/null
	exit
fi
if [ "$1" = e2e ]; then
	perl -e 'alarm 240; exec @ARGV' xcrun simctl spawn "$udid" "$out/e2e" "$out/Sonitus.dylib" < /dev/null 2>&1 | grep -vE 'IAP|ExternalAccessory|EAAccessoryManager' | tee "$out/e2e.log"
	status=$?; echo "exit status $status"
	# a program that dies halfway must not count as passed
	grep -qE '^[0-9]+ failure\(s\)' "$out/e2e.log" || { echo "FAIL  did not finish"; status=1; }
	crashes e2e
	exit $status
fi

if [ "$1" = springboard ]; then
	csrutil status
	root=$(xcrun simctl getenv "$udid" IPHONE_SIMULATOR_ROOT)
	echo "icons with their drawing: $(find "$root/System/Library" -path '*.ca/*' -name '*.caml' 2>/dev/null | wc -l) of $(find "$root/System/Library" -name '*.ca' 2>/dev/null | wc -l)"
	echo "with a drawing in MediaControls: $(cd "$root/System/Library/PrivateFrameworks/MediaControls.framework" && find . -name '*.caml' | tr '\n' ' ')"
	rm -f "$out"/cc.*; touch "$out/cc.log"
	in_sim() { xcrun simctl spawn "$udid" "$@"; }
	in_sim launchctl setenv DYLD_INSERT_LIBRARIES "$out/loader.dylib"
	in_sim launchctl setenv __XPC_DYLD_INSERT_LIBRARIES "$out/loader.dylib"
	old=$(in_sim launchctl list | grep com.apple.SpringBoard | head -1); echo "SpringBoard was: $old"
	in_sim launchctl stop com.apple.SpringBoard
	for i in $(seq 1 180); do
		if [ -f "$out/cc.picture" ]; then
			xcrun simctl io "$udid" screenshot --type=jpeg "$out/$(cat "$out/cc.picture").jpg"
			rm "$out/cc.picture"
		fi
		grep -q '^done' "$out/cc.log" && break
		sleep 1
	done
	echo "SpringBoard is: $(in_sim launchctl list | grep com.apple.SpringBoard | head -1)"
	in_sim launchctl unsetenv DYLD_INSERT_LIBRARIES; in_sim launchctl unsetenv __XPC_DYLD_INSERT_LIBRARIES
	cut -c1-900 "$out/cc.log"
	status=0
	grep -q '^done' "$out/cc.log" || { echo "FAIL did not finish"; status=1; xcrun simctl io "$udid" screenshot --type=jpeg "$out/cc-unfinished.jpg"; }
	grep -q '^FAIL' "$out/cc.log" && status=1
	in_sim log show --last 4m --style compact --predicate 'process == "SpringBoard" AND (eventMessage BEGINSWITH "trace:" OR eventMessage CONTAINS "MRAVConcreteOutputDevice does" OR eventMessage CONTAINS "output context")' | cut -c1-300 | tail -30
	sleep 3; ls ~/Library/Logs/DiagnosticReports | tail -5
	for report in $(find ~/Library/Logs/DiagnosticReports -name "SpringBoard*.ips" | tail -2); do
		echo "crash: $(basename "$report")"
		tail -n +2 "$report" | jq -r '. as $r | (.exception | tostring), (.termination | tostring), (.asi | tostring), ((.lastExceptionBacktrace // .threads[.faultingThread].frames)[:18][] | "   " + (($r.usedImages[.imageIndex].name // "?") + " " + (.symbol // (.imageOffset | tostring))))' | cut -c1-600
	done
	crashes mediaremoted 2
	exit $status
fi

case $1 in
	panel) app=SonitusPanel; id=com.semvis.sonitus.panel; variable=PAGE; tag=PANEL; steps="unpaired main off headphones sony" ;;
	noise) app=NoiseControl; id=com.semvis.sonitus.noisecontrol; variable=STEP; tag=NOISE; steps="button modes Cancellation Transparency" ;;
esac
xcrun simctl install "$udid" "$out/$app.app" || exit 1
status=0
export SIMCTL_CHILD_DUMP=$out/views; rm -f "$out"/views-*.txt
for step in $steps; do
	echo "== $step"
	export "SIMCTL_CHILD_$variable=$step"
	since=$(date '+%Y-%m-%d %H:%M:%S')
	xcrun simctl launch --terminate-running-process "$udid" $id || status=1
	sleep 14
	xcrun simctl spawn "$udid" launchctl list | grep $id > /dev/null || { echo "FAIL $step: the app is not running any more"; status=1; }
	xcrun simctl io "$udid" screenshot --type=jpeg "$out/$1-$step.jpg"
	xcrun simctl spawn "$udid" log show --start "$since" --style compact --predicate "process == \"$app\" AND (eventMessage CONTAINS \"$tag\" OR eventMessage CONTAINS \"exception\" OR eventMessage BEGINSWITH \"trace:\")" | grep -oE "$tag .*|trace: .*|.*exception.*" | cut -c1-500 > step.txt
	cat step.txt
	grep -q "$tag FAIL" step.txt && status=1
	[ "$1" = panel ] && { grep -q "$tag ok" step.txt || { echo "$tag FAIL nothing checked"; status=1; }; }
done
for views in "$out"/views-*.txt; do
	[ -f "$views" ] && { echo "== $(basename "$views")"; cut -c1-420 "$views"; echo "== end"; }
done
if [ "$1" = noise ]; then
	icon=$(xcrun simctl getenv "$udid" IPHONE_SIMULATOR_ROOT)/System/Library/PrivateFrameworks/MediaControls.framework/ListeningModeOff.ca
	echo "== icon"; ls -la "$icon"; for f in "$icon"/*; do echo "-- $f"; file "$f"; head -c 700 "$f" | tr -cd '[:print:]\n'; echo; done
	xcrun simctl spawn "$udid" log show --last 90s --style compact --predicate 'process == "NoiseControl" AND (sender == "QuartzCore" OR sender == "ControlCenterUIKit" OR sender == "MediaControls" OR eventMessage CONTAINS[c] "package" OR eventMessage CONTAINS ".ca")' | cut -c1-300 | tail -40
	echo "== end"
fi
for report in $(find ~/Library/Logs/DiagnosticReports -name "$app*.ips"); do
	echo "crash: $(basename "$report")"
	tail -n +2 "$report" | jq -r '. as $r | (.lastExceptionBacktrace // .threads[.faultingThread].frames)[:14][] | "   " + (($r.usedImages[.imageIndex].name // "?") + " " + (.symbol // (.imageOffset | tostring)))'
done
exit $status

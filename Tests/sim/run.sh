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

if [ "$1" = probe ]; then
	xcrun simctl spawn "$udid" "$out/probe" < /dev/null
	exit
fi
if [ "$1" = e2e ]; then
	perl -e 'alarm 240; exec @ARGV' xcrun simctl spawn "$udid" "$out/e2e" "$out/Sonitus.dylib" < /dev/null 2>&1 | grep -vE 'IAP|ExternalAccessory|EAAccessoryManager'
	exit
fi

case $1 in
	panel) app=SonitusPanel; id=com.semvis.sonitus.panel; variable=PAGE; tag=PANEL; steps="SPBRootListController SPBSonyListController" ;;
	noise) app=NoiseControl; id=com.semvis.sonitus.noisecontrol; variable=STEP; tag=NOISE; steps="button modes Cancellation Transparency" ;;
esac
xcrun simctl install "$udid" "$out/$app.app" || exit 1
status=0
export SIMCTL_CHILD_DUMP=$out/views.txt; rm -f "$out/views.txt"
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
done
if [ -f "$out/views.txt" ]; then
	echo "== views"; cut -c1-420 "$out/views.txt"
	root=$(xcrun simctl getenv "$udid" IPHONE_SIMULATOR_ROOT)
	echo "== icon files"; find "$root/System/Library/PrivateFrameworks/"{MediaControls,ControlCenterUIKit}.framework "$root/System/Library/ControlCenter" \( -name '*.ca' -o -name '*.car' -o -name '*.materialrecipe' -o -name '*.visualstyleset' \) | sed "s|$root||"
	echo "== end"
fi
for report in $(find ~/Library/Logs/DiagnosticReports -name "$app*.ips"); do
	echo "crash: $(basename "$report")"
	tail -n +2 "$report" | jq -r '. as $r | (.lastExceptionBacktrace // .threads[.faultingThread].frames)[:14][] | "   " + (($r.usedImages[.imageIndex].name // "?") + " " + (.symbol // (.imageOffset | tostring)))'
done
exit $status

#!/bin/bash
# run.sh e2e|panel <build dir>: run the built test on the newest installed iPhone simulator
set -uo pipefail
out=$(cd "$2" && pwd)
read -r udid name <<< "$(xcrun simctl list devices available -j | jq -r '[.devices | to_entries[] | select(.key | test("iOS")) | .key as $os | .value[] | select(.name | test("iPhone [0-9]+$")) | {os: ($os | sub(".*iOS-"; "")), udid, name}] | sort_by(.os) | last | "\(.udid) \(.name) (iOS \(.os))"')"
echo "using $name"
if [ "$1" = e2e ]; then
	perl -e 'alarm 240; exec @ARGV' xcrun simctl spawn -s "$udid" "$out/e2e" "$out/Sonitus.dylib" < /dev/null
	exit
fi
xcrun simctl boot "$udid" 2>/dev/null
perl -e 'alarm 420; exec @ARGV' xcrun simctl bootstatus "$udid" | tail -1
xcrun simctl install "$udid" "$out/SonitusPanel.app" || exit 1
status=0
for page in SPBRootListController SPBSonyListController; do
	export SIMCTL_CHILD_PAGE=$([ $page = SPBRootListController ] || echo $page)
	[ -n "$SIMCTL_CHILD_PAGE" ] || unset SIMCTL_CHILD_PAGE
	xcrun simctl launch --terminate-running-process "$udid" com.semvis.sonitus.panel || status=1
	sleep 12
	xcrun simctl spawn "$udid" launchctl list | grep -q com.semvis.sonitus.panel || { echo "$page: app is not running any more"; status=1; }
	xcrun simctl io "$udid" screenshot --type=jpeg "$out/$page.jpg"
done
xcrun simctl spawn "$udid" log show --last 3m --style compact --predicate 'process == "SonitusPanel" AND (eventMessage CONTAINS "PANEL" OR eventMessage CONTAINS "exception")' | tail -20 | cut -c1-400
find ~/Library/Logs/DiagnosticReports -name 'SonitusPanel*' -exec sh -c 'sed -n "1,120p" "$1" | cut -c1-400' _ {} \; | head -150
exit $status

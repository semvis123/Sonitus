#!/bin/bash
# disassemble.sh <udid> <probe binary>: print how the system decides which listening modes to offer
xcrun simctl spawn -s "$1" "$2" wait > methods.txt < /dev/null 2>&1 &
sleep 12
grep '^method' methods.txt
pid=$(pgrep -nf "$(basename "$2") wait")
args=()
for m in "MRUHearingServiceController updatePrimaryListeningModeOffAllowed" "MRUHearingServiceController primaryListeningModeOffAllowed" \
	"MRUHearingServiceController updateHealthRecord" "MRUListeningModeController updatePrimaryListeningMode" \
	"MRUListeningModeController setListeningMode:forOutputDeviceRoute:previousListeningMode:completion:"; do
	args+=(-o "disassemble -n '-[$m]'")
done
perl -e 'alarm 200; exec @ARGV' xcrun lldb -b -p "$pid" "${args[@]}" -o detach 2>&1 | sed -E 's/^ +0x[0-9a-f]+ //' | cut -c1-170
kill "$pid"

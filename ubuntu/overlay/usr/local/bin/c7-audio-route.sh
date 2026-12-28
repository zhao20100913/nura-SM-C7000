#!/bin/sh
# C7 audio: connect the Q6ASM frontends to the Quinary MI2S RT5659
# backend and unmute the RT5659 playback path.  Runs once after boot.
set -u

CARD=
i=0
while [ "$i" -lt 60 ]; do
	if [ -r /proc/asound/cards ]; then
		CARD=$(awk 'tolower($0) ~ /samsung/ {print $1; exit}' \
			/proc/asound/cards)
	fi
	[ -n "$CARD" ] && break
	sleep 1
	i=$((i + 1))
done
[ -n "$CARD" ] || exit 0

cset() {
	amixer -c "$CARD" cset name="$1" "$2" >/dev/null 2>&1 || true
}

# Frontend (MultiMedia) -> backend (Quinary MI2S) routing in q6routing.
for mm in 1 3 4; do
	cset "QUIN_MI2S_RX Audio Mixer MultiMedia$mm" 1
done
cset "QUIN_MI2S_TX Audio Mixer MultiMedia2" 1

# Board pin switches created from the DT pin-switches property.
for sw in Speaker Earpiece Headphone "Main Mic" "Sub Mic" "Headset Mic"; do
	cset "$sw Switch" on
done

# RT5659 internal switches.  The driver's calibration leaves the DAC and
# headphone mute bits set, so clear them explicitly.  Stereo controls may
# need a different syntax than mono DAPM switches; try both.
switch_on() {
	amixer -c "$CARD" cset name="$1" on >/dev/null 2>&1 ||
	amixer -c "$CARD" sset "$1" on >/dev/null 2>&1 ||
	amixer -c "$CARD" cset name="$1" on,on >/dev/null 2>&1 || true
}
for sw in "DAC1 Playback Switch" \
	"DAC1 MIXL DAC1 Switch" "DAC1 MIXR DAC1 Switch" \
	"Stereo DAC MIXL DAC L1 Switch" "Stereo DAC MIXR DAC R1 Switch" \
	"SPK MIXL DAC L2 Switch" "SPK MIXR DAC R2 Switch" \
	"SPKVOL L Switch" "SPKVOL R Switch" \
	"SPO L MIX DAC L2 Switch" "SPO R MIX DAC R2 Switch" \
	"SPO L MIX SPKVOL L Switch" "SPO R MIX SPKVOL R Switch" \
	"Mono MIX DAC L2 Switch" "Mono MIX DAC R2 Switch" \
	"SPO Playback Switch" "Mono Playback Switch" \
	"HPO L Playback Switch" "HPO R Playback Switch"; do
	switch_on "$sw"
done

# Comfortable default volumes.
for ctl in "DAC1 Playback Volume" "Speaker Playback Volume" \
	"Headphone Playback Volume" "Mono Playback Volume"; do
	amixer -c "$CARD" sset "$ctl" 80% >/dev/null 2>&1 || true
done

exit 0

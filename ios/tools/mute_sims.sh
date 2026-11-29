#!/bin/zsh
# Silence every iOS / watchOS simulator on this Mac: volume 0, ringer off. Run after booting a simulator.
for d in ~/Library/Developer/CoreSimulator/Devices/*/data/var/run/simulatoraudio/audiosettings.plist; do
  /usr/libexec/PlistBuddy -c "Set :sim_volume 0" "$d" 2>/dev/null || /usr/libexec/PlistBuddy -c "Add :sim_volume integer 0" "$d" 2>/dev/null
  /usr/libexec/PlistBuddy -c "Set :sim_ringer_state 0" "$d" 2>/dev/null || /usr/libexec/PlistBuddy -c "Add :sim_ringer_state integer 0" "$d" 2>/dev/null
done
echo "simulators muted"

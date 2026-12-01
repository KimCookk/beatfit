#!/bin/zsh
# usage: dbg.sh <action> [planfile]
ADB=/Users/kts/Library/Android/sdk/platform-tools/adb
A=$1
if [ -n "$2" ]; then
 P=$(cat "$2")
 $ADB -s R5CRA0NPQSJ shell "am broadcast -n com.kts.beatfitapp/io.github.kimcookk.rep_breath.DebugControlReceiver -a io.github.kimcookk.rep_breath.$A --es plan '$P'"
else
 $ADB -s R5CRA0NPQSJ shell "am broadcast -n com.kts.beatfitapp/io.github.kimcookk.rep_breath.DebugControlReceiver -a io.github.kimcookk.rep_breath.$A"
fi

#!/bin/zsh
# Builds Siddu's Jarvis, installs it in your own Applications folder and keeps it running.
set -e
cd "${0:a:h}"
APP="Siddu's Jarvis.app"
AGENT=local.jarvis.assistant.agent
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" ~/Applications
cp Info.plist "$APP/Contents/Info.plist"
cp Sounds/* "$APP/Contents/Resources/"
# The voice-matching model (CAM++, Apache 2.0, 14.7 MB): downloaded once, and checked.
MODEL=Models/CamPlusPlus.mlmodelc
if [[ ! -f $MODEL/weights/weight.bin ]]; then
  FROM=https://huggingface.co/aufklarer/CamPlusPlus-Speaker-CoreML/resolve/c3cbd83f0c1028cf753b3e3e67639854218206a1/CamPlusPlus.mlmodelc
  for f in analytics/coremldata.bin coremldata.bin metadata.json model.mil weights/weight.bin; do curl -fL --create-dirs -o $MODEL/$f $FROM/$f; done
fi
echo "c877516a45280e1f2d8834a905a65a9a45c4007ee3a7b2983b4ebe4586fa2ab2  $MODEL/weights/weight.bin" | shasum -a 256 -c -
ditto $MODEL "$APP/Contents/Resources/CamPlusPlus.mlmodelc"
swiftc -O -swift-version 5 -target arm64-apple-macosx26.0 Sources/*.swift -o "$APP/Contents/MacOS/Jarvis"
codesign --force --sign - "$APP"
[[ "$1" == "--only-build" ]] && { echo "Built $APP"; exit 0; }
launchctl bootout gui/$UID/$AGENT 2>/dev/null || true
pkill -f "$HOME/Applications/$APP/Contents/MacOS/Jarvis" || true
sleep 1
ditto "$APP" ~/Applications/"$APP"
~/Applications/"$APP"/Contents/MacOS/Jarvis --install
launchctl bootstrap gui/$UID ~/Library/LaunchAgents/$AGENT.plist
echo "Installed and running: ~/Applications/$APP"

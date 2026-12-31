#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
app="NOCA Mac.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources" mac-local/launch
for command in 'tui' 'gateway start' 'router start' 'guardrail start' 'sandbox list' 'vm list' 'mcp list' 'task --help' 'actions' 'gateway status' 'router status' 'guardrail status' '--help'; do
  file="mac-local/launch/$command.command"
  cat > "$file" <<EOF
#!/bin/bash
cd "\$(dirname "\$0")/../.." || exit 1
export PATH="/opt/homebrew/bin:/usr/local/bin:\$PATH"
exec ./noca $command
EOF
  chmod +x "$file"
done
cat > "$app/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>NOCA</string>
<key>CFBundleName</key><string>NOCA Mac</string>
<key>CFBundleIdentifier</key><string>com.nocamac.assistant</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSFileQuarantineEnabled</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/><key>NSExceptionDomains</key><dict><key>ts.net</key><dict><key>NSIncludesSubdomains</key><true/><key>NSExceptionAllowsInsecureHTTPLoads</key><true/></dict></dict></dict>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>NSAppleEventsUsageDescription</key><string>Use Safari and create documents or drafts in the apps you request.</string>
<key>NSContactsUsageDescription</key><string>Find the person you ask me to text and address the Messages draft.</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>Read today’s schedule or add an event after your approval.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Hear you say “stop” while NOCA is working. Recognised on this Mac only.</string>
<key>NSMicrophoneUsageDescription</key><string>Record a phrase for on-device Whisper dictation when you press the microphone.</string>
</dict></plist>
EOF
/usr/libexec/PlistBuddy -c "Add :NOCAProjectRoot string $PWD" "$app/Info.plist"
swiftc -parse-as-library -O -module-cache-path "$PWD/.cache/swift" mac-local/Swift/{App,Actions,Apps,Browser,Files,Flights,Performance,Safari,Handoff,Router,Skills,Onboarding,ModelSettings,Permissions,Tutorial,Vision,Remote,Typing,Overlay,Menu,Agent,Home}.swift -o "$app/MacOS/NOCA"
swift -module-cache-path "$PWD/.cache/swift" mac-local/Swift/Icon.swift
iconutil -c icns .cache/NOCA.iconset -o "$app/Resources/AppIcon.icns"
# Set NOCA_SIGN to a signing identity so macOS permissions survive rebuilds; ad-hoc (-) resets them every build.
codesign --force --sign "${NOCA_SIGN:--}" "NOCA Mac.app"

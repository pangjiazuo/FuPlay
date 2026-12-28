set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -f "$work/test"' EXIT
swiftc -D FUPLAY_TEST -module-cache-path /tmp/fu-mod App/EasyLink.swift App/TouchBridge.swift Sources/TDSCarKitCore/{Binary,AnnexB,AccessoryIdentity}.swift Tests/main.swift -o "$work/test"
python3 Tests/mock.py "$work/test" "$1"

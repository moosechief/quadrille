#!/bin/zsh
# Runs every test. The command line tools need to be told where the test plugin is.
cd "${0:A:h}"
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
[[ -d $plugins ]] && set -- -Xswiftc -plugin-path -Xswiftc "$plugins" "$@"
exec swift test "$@"

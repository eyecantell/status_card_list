#!/bin/sh
# Runs in the checkout, wherever it is mounted.
set -e
git config --global --add safe.directory /flutter
git config --global --add safe.directory "$PWD"
# ShiftLead's container node has an empty directory here instead of the person's settings.
if [ -f /mounted/dev/claude_settings/settings.json ]; then
    mkdir -p ~/.claude
    ln -sf /mounted/dev/claude_settings/settings.json ~/.claude/settings.json
fi
flutter pub get --enforce-lockfile

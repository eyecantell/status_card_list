---
name: precheck-from-a-host-without-flutter
description: How a session on a host with no Flutter runs tools/precheck.sh, through this repo's container image and a small `flutter` wrapper on PATH
metadata:
  type: reference
---

`tools/precheck.sh` stops with *no flutter on PATH; run it in this repo's container* on a host with no Flutter. With Docker there, the session can run it itself. From the worktree's root:

```bash
docker build -t status-card-list-precheck:3.41.6 --build-arg DEV_UID=$(id -u) .devcontainer
b=$(mktemp -d); mkdir -p "$b/pub"
cat > "$b/flutter" <<E2
#!/usr/bin/env bash
exec docker run --rm --init -v "\$PWD:\$PWD" -w "\$PWD" -v "$b/pub:/pubcache" -e PUB_CACHE=/pubcache status-card-list-precheck:3.41.6 flutter "\$@"
E2
chmod +x "$b/flutter"
PATH="$b:$PATH" bash tools/precheck.sh
```

**Why:** the message names the container and not how to use it from outside. The checkout is mounted at its own path and `DEV_UID` is the host user's, so what the container writes belongs to that user. The folder for packages is mounted because each `docker run` starts empty, and the script calls Flutter three times.

**How to apply:** the image tag is only a name; keep it equal to the Flutter version in `.devcontainer/Dockerfile`. `agent-cadence run precheck.py --pr N` works with the same `PATH`. Remove the temporary folder afterwards.

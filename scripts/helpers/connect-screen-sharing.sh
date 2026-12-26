#!/bin/bash
set -euo pipefail

# Sanitized open-source template for launching Open Screen Sharing (or Apple Screen Sharing).
# Override via environment variables as needed:
#   HACKINTOSH_WIRED_IP=192.0.2.10 HACKINTOSH_WIFI_IP=192.0.2.11 HACKINTOSH_USER=mac ./connect-screen-sharing.sh
WIRED_IP="${HACKINTOSH_WIRED_IP:-192.0.2.10}"
WIFI_IP="${HACKINTOSH_WIFI_IP:-192.0.2.11}"
PORT="${HACKINTOSH_VNC_PORT:-5900}"
USER_NAME="${HACKINTOSH_USER:-mac}"
APP_NAME="${HACKINTOSH_VNC_APP:-Open Screen Sharing}"

HOST="$(python3 - "$WIRED_IP" "$WIFI_IP" "$PORT" <<'PY'
import socket, sys
wired, wifi, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
for ip in (wired, wifi):
    try:
        with socket.create_connection((ip, port), 1.0):
            print(ip)
            break
    except OSError:
        pass
else:
    print(wifi)
PY
)"

URL="vnc://${USER_NAME}@${HOST}:${PORT}"
if [ -d "/Applications/${APP_NAME}.app" ]; then
  open -a "${APP_NAME}" "${URL}"
else
  open "${URL}"
fi

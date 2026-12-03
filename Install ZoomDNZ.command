#!/bin/bash
# Double-click this file to install ZoomDNZ (Finder: right-click > Open the first time).
cd "$(dirname "$0")" || exit 1
bash ./install.sh
status=$?
echo
read -r -p "Press Return to close this window." _
exit $status

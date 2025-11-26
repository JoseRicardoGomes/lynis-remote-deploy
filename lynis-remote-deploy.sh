# Run lynis against remote host.
# Author: UnflairedPingwin
# 2025
# Feel free to send your complaints to /dev/null

#!/usr/bin/env bash
set -euo pipefail

# Connection parameters
REMOTE_USER="rms"          
REMOTE_HOST="192.168.56.103"
REMOTE="${REMOTE_USER}@${REMOTE_HOST}"

# SSH OPTIONS (for managing ssh credentials to remote host)
# Enable reuse of a single ssh session for all ssh commands
SSH_CTL=~/.ssh/ctl-%r@%h:%p
SSH_OPTS="-o ControlMaster=auto -o ControlPath=$SSH_CTL -o ControlPersist=600 -o StrictHostKeyChecking=accept-new"

# Warm up the control connection (one password prompt max)
ssh $SSH_OPTS -Nf "$REMOTE" || true
# Multi os support
echo "[1/11] Locating local lynis installation..."
# if [ -d /usr/sbin/lynis ]; then
if true; then
  LYNIS_DIR="/usr/share/lynis"
elif [ -d /opt/lynis ]; then
  LYNIS_DIR="/opt/lynis"
elif [ -d /usr/local/lynis ]; then
  LYNIS_DIR="/usr/local/lynis"
else
  echo "!! Lynis program directory not found. Install via apt or git. Example:"
  echo "   sudo apt update && sudo apt install -y lynis"
  exit 1
fi
echo "    OK: using ${LYNIS_DIR}"

# Pack lynis installation into tarball
echo "[2/11] Bundling lynis..."
TMP_TARBALL="$(mktemp -u /tmp/lynis-remote.XXXXXX.tgz)"
TMP_BUILD_DIR="$(mktemp -d /tmp/lynis-bundle.XXXXXX)"

echo "Copying \$LYNIS_DIR to \$TMP_BUILD_DIR"
cp -a "$LYNIS_DIR" "$TMP_BUILD_DIR/"

# Assert if lynis executable is inside $LYNIS_DIR. If not, add it from /usr/bin
# if [ ! -x "$LYNIS_DIR/lynis" ] && [ -x /usr/bin/lynis ]; then
if true; then
  echo "    Note: /usr/share package layout detected; adding $LYNIS_DIR to the bundle."
  # Put the executable alongside db/include inside the same dir
  cp -a /usr/sbin/lynis "$TMP_BUILD_DIR/$(basename "$LYNIS_DIR")/lynis"
  #cat /usr/sbin/lynis >> "$TMP_BUILD_DIR/$(basename "$LYNIS_DIR")/lynis"
fi

echo "[3/11] Packing lynis..."
tar -C "$(dirname "$LYNIS_DIR")" -czf "$TMP_TARBALL" "$(basename "$LYNIS_DIR")"
echo "    Testing bundle file structure..."
test -s "$TMP_TARBALL" && echo "    OK: $(ls -lh "$TMP_TARBALL" | awk '{print $5, $9}')"

# Copy generated tarball to remote folder. Current default is home.
echo "[4/11] Copying tarball to remote host..."
scp $SSH_OPTS "$TMP_TARBALL" "$REMOTE:~/lynis-remote.tgz"
ssh $SSH_OPTS "$REMOTE" 'test -s ~/lynis-remote.tgz && ls -lh ~/lynis-remote.tgz || exit 1'
echo "    OK: tarball present on remote"

# --- Optional sudo password path (only if remote user needs password-based sudo) ---
# Try simple privileged probe; if it fails, ask for a password and reuse it.
echo "[5/11] Check sudo on remote (non-interactive test)..."
if ssh $SSH_OPTS "$REMOTE" 'sudo -n true 2>/dev/null'; then
  echo "    OK: remote sudo is passwordless or NOPASSWD."
  NEED_SUDO_PASS=0
else
  echo "    Note: remote sudo requires a password."
  NEED_SUDO_PASS=1
fi

if [ "$NEED_SUDO_PASS" -eq 1 ]; then
  read -s -p "Enter sudo password for ${REMOTE_USER}@${REMOTE_HOST}: " SUDOPASS
  echo
fi

echo "[6/11] Extracting lynis on \$REMOTE \$HOME)..."
ssh $SSH_OPTS "$REMOTE" '
  set -euo pipefail
  rm -rf ~/lynis-remote && mkdir -p ~/lynis-remote
  tar -xzf ~/lynis-remote.tgz -C ~/lynis-remote
  if [ -x ~/lynis-remote/'"$(basename "$LYNIS_DIR")"'/lynis ]; then
    echo "    OK: Lynis unpacked."
  else
    echo "    WARNING: Executable not found in bundle; showing contents:"
    ls -l ~/lynis-remote/'"$(basename "$LYNIS_DIR")"'
  fi
'

echo "[7/11] Runing lynis scan on \$REMOTE..."
REMOTE_CMD='set -euo pipefail; cd lynis-remote/lynis; sudo ./lynis audit system --logfile /tmp/lynis.log --report-file /tmp/lynis-report.dat'
if [ "${NEED_SUDO_PASS:-0}" -eq 1 ]; then
  # safe: send password only to this one sudo session
  ssh "$REMOTE" "printf '%s\n' '$SUDOPASS' | sudo -S -p '' true >/dev/null 2>&1 && { $REMOTE_CMD; }"
else
  ssh $SSH_OPTS "$REMOTE" "$REMOTE_CMD"
fi
echo "    OK: Lynis audit executed."

echo "[8/11] Verifing log integrity..."
ssh $SSH_OPTS "$REMOTE" 'ls -lh /tmp/lynis.log /tmp/lynis-report.dat && test -s /tmp/lynis.log && test -s /tmp/lynis-report.dat'
echo "    OK: logs ready to pull."

echo "[9/11] Pulling logs..."
scp $SSH_OPTS "$REMOTE:/tmp/lynis.log" ./lynis.log
scp $SSH_OPTS "$REMOTE:/tmp/lynis-report.dat" ./lynis-report.dat
ls -lh lynis.log lynis-report.dat
echo "    OK: logs fetched locally to \$(pwd)"

echo "[10/11] Presenting sugestions based on results..."
grep -E 'hardening_index|suggestion|warning' -i lynis.log || true

# TODO: Check if remote artifacts are really gone.
echo "[11/11] Cleaning remote artifacts..."
ssh $SSH_OPTS "$REMOTE" 'rm -rf ~/lynis-remote ~/lynis-remote.tgz'
echo "    Done."

# cleanup 
# echo "[8/9] Target machine cleanup..."
# ssh "${SSH_OPTS[@]:-}" rms@192.168.57.11 '
#  set -e
#  # show what will be removed (optional)
#  printf "Removing: "; ls -d ~/tmp-lynis* ~/lynis* 2>/dev/null || true
#  printf "Removing logs: "; ls -l $HOME/tmp/lynis*.{log,dat} /tmp/lynis*.{log,dat} 2>/dev/null || true
#
#  rm -rf -- ~/tmp-lynis* ~/lynis* \
#           "$HOME/tmp/lynis.log" "$HOME/tmp/lynis-report.dat" \
#           /tmp/lynis.log /tmp/lynis-report.dat || true
#'


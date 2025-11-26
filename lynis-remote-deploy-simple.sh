#!/usr/bin/env bash
# Run lynis against remote host.
# Author: UnflairedPingwin
# 2025
# Feel free to send your complaints to /dev/null

echo "[1/9] Cloning lynis from github..."
git clone https://github.com/CISOfy/lynis.git

echo "[2/9] Packing lynis..."
tar -czf lynis-remote.tar.gz ./lynis 

echo "[3/10] Checking passwordless sudo for remote target..."
if ssh $SSH_OPTS rms@192.168.57.11 'sudo -n true 2>/dev/null'; then
  echo "    OK: remote sudo is passwordless or NOPASSWD."
  NEED_SUDO_PASS=0
else
  echo "    Remote sudo requires a password."
  NEED_SUDO_PASS=1
fi

if [ "$NEED_SUDO_PASS" -eq 1 ]; then
  read -s -p "Enter sudo password for target: " SUDOPASS
  echo
fi

# cp to target
echo "[4/9] Copying files to remote target..."
SSH_OPTS='-o ControlMaster=auto -o ControlPath=~/.ssh/cm-%r@%h:%p -o ControlPersist=30m'
ssh $SSH_OPTS rms@192.168.57.11 true
scp $SSH_OPTS -q lynis-remote.tar.gz rms@192.168.57.11:~/tmp-lynis-remote.tar.gz

# extract on target
echo "[5/9] Extracting lynis on remote target..."
ssh $SSH_OPTS rms@192.168.57.11 '
  set -euo pipefail
  rm -rf ~/lynis-remote && mkdir -p ~/lynis-remote
  tar -xzf ~/tmp-lynis-remote.tar.gz -C ~/lynis-remote
  if [ -x ~/lynis-remote/'"$(basename "$LYNIS_DIR")"'/lynis ]; then
    echo "    OK: Lynis unpacked."
  else
    echo "    WARNING: Executable not found in bundle; showing contents:"
    ls -l ~/lynis-remote/'"$(basename "$LYNIS_DIR")"'
  fi
'
# run audit
echo "[6/9] Running lynis remote scan on remote target..."
ssh ${SSH_OPTS:-} -tt rms@192.168.57.11 '
  set -e
  cd "$HOME/lynis-remote/lynis"
  mkdir -p "$HOME/tmp"

  echo "whoami: $(whoami)"; id
  ls -ld /tmp; printf "mode/owner: "; stat -c "%a %U:%G" /tmp || true

  # read sudo password from stdin, then run lynis as root
  IFS= read -r PW
  script -qfec "printf \"%s\n\" \"$PW\" | sudo -S -p \"\" \
    ./lynis audit system --quick --nocolors --auditor auto \
    --logfile \"$HOME/lynis.log\" \
    --report-file \"$HOME/lynis-report.dat\"" /dev/null
' <<<"$SUDOPASS"


# pull result files
echo "[7/9] Pulling scan results from target machine..."
ssh ${SSH_OPTS:-} -tt rms@192.168.57.11 'sudo -S -p "" cat "$HOME/lynis.log"' \
  <<<"$SUDOPASS" > ./lynis.log
ssh ${SSH_OPTS:-} -tt rms@192.168.57.11 'sudo -S -p "" cat "$HOME/lynis-report.dat"' \
  <<<"$SUDOPASS" > ./lynis-report.dat

 # TODO: Clean target machine

# nice to have: present results
echo "[9/9] Presenting sugestions based on results..."
grep --color=always -iE 'warning|suggestion|hardening index' lynis.log

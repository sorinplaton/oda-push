#!/usr/bin/env bash
# oda-push.sh - copy manually downloaded VCF binaries from a Linux source
# folder into the right component folders of a VCF Offline Depot Appliance
# (ODA). Run it ON THE SOURCE MACHINE, from this folder:
#
#   ./oda-push.sh
#
# It asks for the source folder, the appliance address and login, shows what
# would be copied (nothing is changed), and copies only after you type "yes".
# Answers can be saved in oda-push.conf next to this script (never a
# password); logs go to logs/. Both are ignored by git.
#
# Safe to re-run: a file already on the appliance with the same size is
# skipped, nothing is overwritten and nothing is deleted. Each copied file is
# checked with sha256 and set to nginx:nginx, mode 750.
# The appliance needs no rsync: files are streamed over ssh. The login used
# must be allowed to use sudo; if sudo needs a password the script asks for it
# once and keeps it in memory only.
# See README.md and docs/ODA-COMMANDS.md.

set -euo pipefail

ask() {  # ask <variable> <question> [default]
  local var="$1" q="$2" def="${3:-}" ans
  while :; do
    read -r -e -p "$q${def:+ [$def]}: " ans
    ans="${ans:-$def}"
    [[ -n "$ans" ]] && break
    echo "  a value is needed"
  done
  printf -v "$var" %s "$ans"
}

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF="$HERE/oda-push.conf"

# saved answers: plain KEY=value lines, read as text (never executed)
if [[ -f "$CONF" ]]; then
  while IFS='=' read -r k v; do
    case "$k" in SRC|ODA_HOST|ODA_USER|DEPOT) printf -v "$k" %s "$v" ;; esac
  done < "$CONF"
fi

echo "=== VCF offline depot push ==="
[[ -f "$CONF" ]] && echo "(defaults in [brackets] come from $CONF, press Enter to keep)"
while :; do
  ask SRC "Source folder holding the downloaded component folders" "${SRC:-}"
  SRC="${SRC%/}"
  [[ -d "$SRC" ]] && break
  echo "  not a folder: $SRC"; SRC=""
done
ask ODA_HOST "Depot appliance address (name or IP)" "${ODA_HOST:-}"
ask ODA_USER "Login on the appliance" "${ODA_USER:-admin}"
ask DEPOT "Depot root on the appliance (the folder holding PROD)" "${DEPOT:-/var/www/build}"
ask EXTRAS_ANS "Also copy folders the depot does not serve, into $DEPOT/manual? (y/n)" "n"
EXTRAS=0; [[ "$EXTRAS_ANS" =~ ^[Yy] ]] && EXTRAS=1
ODA="$ODA_USER@$ODA_HOST"
VERSION_DIR="$(basename "$SRC")"
COPY=0
ask SAVE_ANS "Save these answers in oda-push.conf for next time? (y/n)" "y"
if [[ "$SAVE_ANS" =~ ^[Yy] ]]; then
  printf 'SRC=%s\nODA_HOST=%s\nODA_USER=%s\nDEPOT=%s\n' "$SRC" "$ODA_HOST" "$ODA_USER" "$DEPOT" > "$CONF"
fi
mkdir -p "$HERE/logs"
LOG="$HERE/logs/oda-push-$(date +%Y%m%d-%H%M%S).log"

# source folder | component folder under PROD/COMP | file patterns to take
MAP='
Cloud proxy|VCF_OPS_CLOUD_PROXY|*
Fleet Lifecycle|VCF_FLEET_LCM|*
Identity broker|VIDB|*
License server|VCF_LICENSE_SERVER|*
Log management|VRLI|*
Real-time metrics|VCF_OBSERVABILITY_DATA_PLATFORM|*
Real-time metrics store|VCFMS_METRICS_STORE|*
Salt master|VCF_SALT|*
Salt RaaS|VCF_SALT_RAAS|*
SDDC Lifecycle|VCF_SDDC_LCM|*
Software Depot|DEPOT_SERVICE|*
Telemetry|TELEMETRY_ACCEPTOR|*
VCF Automation|VRA|*
VCF Installer|SDDC_MANAGER_VCF|*
VCF Operations|VROPS|*
VCF Operations for networks|VRNI|*.bundle *.json
VCF Operations HCX|HCX|*bundle*.tar.gz
VCF service - Migration service engine|VCF_SERVICE_VCD_MIGRATION_BACKEND|*
VCF services runtime|VSP|*
VMware ESX|ESX_HOST|VMware-VMvisor-Installer-*.iso
VMware NSX|NSX_T_MANAGER|nsx-unified-appliance-*.ova *.mub *.pub
VMware vCenter|VCENTER|*-updaterepo.zip VMware-VCSA-all-*.iso
'

log() { printf '%s %s\n' "$(date '+%F %T')" "$*" | tee -a "$LOG"; }
die() { log "ERROR: $*"; exit 1; }

# one ssh connection reused for every command: the password, if the
# appliance asks for one, is typed once here
CTL="$(mktemp -d)/ctl"
echo "Connecting to $ODA ..."
ssh -n -o ControlMaster=yes -o ControlPath="$CTL" -o ControlPersist=3600 "$ODA" true \
  || { echo "ERROR: cannot log in to $ODA"; exit 1; }
trap 'ssh -o ControlPath="$CTL" -O exit "$ODA" 2>/dev/null || true' EXIT

# root <shell command> [local file sent as the command's input]
# Runs the command as root on the appliance. If sudo needs a password it is
# sent over the ssh connection on standard input, never on a command line,
# and is kept only in memory for this run.
SUDO_PW=""; NEED_PW=0
root() {
  local q; q="$(printf %q "$1")"
  if (( ! NEED_PW )); then
    if [[ -n "${2:-}" ]]; then ssh -o ControlPath="$CTL" "$ODA" "sudo -n sh -c $q" < "$2"
    else ssh -n -o ControlPath="$CTL" "$ODA" "sudo -n sh -c $q"; fi
  else
    # -k: always ask, so sudo always consumes exactly the password line
    { printf '%s\n' "$SUDO_PW"; [[ -n "${2:-}" ]] && cat "$2"; true; } \
      | ssh -o ControlPath="$CTL" "$ODA" "sudo -k -S -p '' sh -c $q"
  fi
}

if ! root true 2>/dev/null; then
  NEED_PW=1
  echo "sudo on the appliance asks for a password."
  for try in 1 2 3; do
    read -r -s -p "sudo password for $ODA_USER (not shown, not saved): " SUDO_PW; echo
    root true 2>/dev/null && break
    echo "  sudo did not accept it"; SUDO_PW=""
    (( try == 3 )) && { echo "ERROR: cannot use sudo on $ODA"; exit 1; }
  done
fi

root "test -d $(printf %q "$DEPOT/PROD/COMP")" \
  || die "$DEPOT/PROD/COMP does not exist on $ODA"

push() {  # push <local file> <remote dir>
  local f="$1" rdir="$2" name size rsize rq dq lsum rsum
  name="$(basename "$f")"; size="$(stat -c %s "$f")"
  rq="$(printf %q "$rdir/$name")"; dq="$(printf %q "$rdir")"
  rsize="$(root "stat -c %s $rq 2>/dev/null || echo none")"
  if [[ "$rsize" == "$size" ]]; then skipped=$((skipped+1)); return 0; fi
  if [[ "$rsize" != none ]]; then
    log "DIFFERENT SIZE, left alone: $rdir/$name (local $size, appliance $rsize)"
    failed=$((failed+1)); return 0
  fi
  bytes=$((bytes+size))
  if (( ! COPY )); then
    log "would copy $(numfmt --to=iec "$size") $f -> $rdir/"; copied=$((copied+1)); return 0
  fi
  log "copying $(numfmt --to=iec "$size") $name -> $rdir/"
  root "install -d -o nginx -g nginx -m 2750 $dq"
  if ! root "cat > $rq.part" "$f"; then
    log "FAILED transfer: $name"; root "rm -f $rq.part"; failed=$((failed+1)); return 0
  fi
  lsum="$(sha256sum "$f" | cut -d' ' -f1)"
  rsum="$(root "sha256sum $rq.part | cut -d' ' -f1")"
  if [[ "$lsum" != "$rsum" ]]; then
    log "FAILED checksum: $name"; root "rm -f $rq.part"; failed=$((failed+1)); return 0
  fi
  root "chown nginx:nginx $rq.part && chmod 750 $rq.part && mv -n $rq.part $rq"
  copied=$((copied+1))
}

scan() {
  copied=0; skipped=0; failed=0; bytes=0
  local folder comp patterns pat pats f d m
  mapped=()
  while IFS='|' read -r folder comp patterns; do
    [[ -z "$folder" ]] && continue
    mapped+=("$folder")
    if [[ ! -d "$SRC/$folder" ]]; then log "no such source folder, skipped: $folder"; continue; fi
    set -f; pats=($patterns); set +f
    for pat in "${pats[@]}"; do
      while IFS= read -r -d '' f; do
        push "$f" "$DEPOT/PROD/COMP/$comp"
      done < <(find "$SRC/$folder" -maxdepth 1 -type f -name "$pat" -print0 | sort -z)
    done
  done <<< "$MAP"

  # folders the depot does not serve
  while IFS= read -r -d '' d; do
    folder="$(basename "$d")"
    for m in "${mapped[@]}"; do [[ "$m" == "$folder" ]] && continue 2; done
    if [[ "$EXTRAS" == 1 ]]; then
      while IFS= read -r -d '' f; do
        push "$f" "$DEPOT/manual/$VERSION_DIR/$folder"
      done < <(find "$d" -maxdepth 1 -type f -print0 | sort -z)
    else
      log "not a depot component, skipped: $folder"
    fi
  done < <(find "$SRC" -mindepth 1 -maxdepth 1 -type d -print0 | sort -z)
}

free="$(root "df --output=avail -B1 $(printf %q "$DEPOT") | tail -1")"
log "source: $SRC   appliance: $ODA:$DEPOT"
log "free on appliance: $(numfmt --to=iec "$free")"

echo; echo "--- Step 1: check only, nothing is copied ---"
scan
log "check: $copied to copy ($(numfmt --to=iec "$bytes")), $skipped already there, $failed problems"
if (( copied == 0 )); then log "nothing to copy"; (( failed == 0 )) || exit 1; exit 0; fi
if (( bytes > free )); then die "not enough free space on the appliance"; fi

echo
read -r -p "Copy these $copied files ($(numfmt --to=iec "$bytes")) to $ODA now? Type yes to continue: " go
[[ "$go" == "yes" ]] || { log "stopped by user, nothing copied"; exit 0; }

echo; echo "--- Step 2: copying ---"
COPY=1
scan
log "done: $copied copied, $skipped already there, $failed problems, $(numfmt --to=iec "$bytes") total. Log: $LOG"
(( failed == 0 )) || exit 1

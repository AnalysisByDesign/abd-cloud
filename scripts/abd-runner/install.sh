#!/usr/bin/env bash
# Installs (or reinstalls) the abd-runner LaunchDaemons. Run as the admin
# account from this directory:
#   sudo ./install.sh            install scripts and daemons, start them; each
#                                slot is replaced once its current job ends
#   sudo ./install.sh --now      replace the slots at once; their jobs fail
#   sudo ./install.sh remove     stop and remove the daemons (files kept)
#
# Follows the dev-server-setup design rule: no auto-login, so every service
# is a LaunchDaemon that drops to its service account with UserName and sets
# HOME and PATH itself. Files are placed with install, never cp, so no
# quarantine flag reaches launchd.
#
# Layout (RUNNER_USER defaults to svc-ghrunner):
#   ~/abd-runner/             these scripts, root-owned (the account cannot edit them)
#   ~/etc/abd-runner.env      settings, 600 (create before installing)
#   ~/etc/github-app.pem      App private key, 400 (create before installing)
#   ~/Library/Logs/abd-runner/
#
# The runners use svc-colima's shared engine, through the docker-users
# group; each slot runs jobs in its own engine inside it (supervise).
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }

src="$(cd "$(dirname "$0")" && pwd)"
user="${RUNNER_USER:-svc-ghrunner}"
home="$(dscl . -read "/Users/${user}" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
[ -n "${home}" ] || { echo "no account ${user}" >&2; exit 1; }
daemons="${LAUNCH_DAEMONS:-/Library/LaunchDaemons}"
prefix=com.abd.github-runner
bin="${home}/abd-runner"
logs="${home}/Library/Logs/abd-runner"

now=no
action=install
for arg in "$@"; do
    case "${arg}" in
        remove) action=remove ;;
        --now) now=yes ;;
        *) echo "usage: sudo ./install.sh [--now] | remove" >&2; exit 2 ;;
    esac
done

loaded() { launchctl print "system/$1" >/dev/null 2>&1; }

# Stops one daemon and deletes its plist. bootout returns before a supervisor
# has finished removing its containers, and launchd refuses to load a label
# that is still stopping, so wait for it to go.
remove_job() {
    local label="$1" _
    launchctl bootout "system/${label}" 2>/dev/null || true
    for _ in $(seq 1 60); do
        loaded "${label}" || break
        sleep 1
    done
    ! loaded "${label}" || { echo "${label} did not stop within 60s" >&2; return 1; }
    rm -f "${daemons:?}/${label:?}.plist"
}

if [ "${action}" = remove ]; then
    for plist in "${daemons}/${prefix}".*.plist; do
        [ -e "${plist}" ] || continue
        remove_job "$(basename "${plist}" .plist)"
    done
    echo "removed"
    exit 0
fi

env_file="${home}/etc/abd-runner.env"
for f in "${env_file}" "${home}/etc/github-app.pem"; do
    [ -f "${f}" ] || { echo "missing ${f} (README, steps 5 and 6)" >&2; exit 1; }
done
RUNNER_COUNT="$(HOME="${home}" bash -c '. "$1"; echo "${RUNNER_COUNT:-1}"' _ "${env_file}")"
if ! dseditgroup -o checkmember -m "${user}" docker-users >/dev/null 2>&1; then
    echo "${user} is not in docker-users, so it cannot reach the shared engine (README, step 7)" >&2
    exit 1
fi

# Its slots are stopped on purpose; installing would start them.
if [ "$(cat /var/db/abd-mode 2>/dev/null)" = appbuild ]; then
    echo "an app build has the mini; run this again when it ends" >&2
    exit 1
fi

install -d -o root -g wheel -m 755 "${bin}"
rm -f "${bin}/abd-runner-colima"   # from the separate-VM layout, before 2026-11-11
for f in lib.sh abd-runner-supervise abd-runner-heartbeat abd-runner-prune abd-runner-image abd-runner-memstats abd-runner-cleanup abd-runner-dispatch abd-runner-stuck abd-runner-mysql abd-mode abd-mode-auto; do
    install -o root -g wheel -m 755 "${src}/${f}" "${bin}/${f}"
done
install -o root -g wheel -m 755 "${src}/../monitor/abd-monitor" "${bin}/abd-monitor"
install -d -o "${user}" -g staff -m 700 "${home}/etc"
install -d -o "${user}" -g staff -m 755 "${home}/Library/Logs" "${logs}"
chown "${user}:staff" "${env_file}" "${home}/etc/github-app.pem"
chmod 600 "${env_file}"
chmod 400 "${home}/etc/github-app.pem"

# How many slots to run: what the mini's current mode runs, so an install does
# not change the slot count under it. RUNNER_COUNT until abd-mode has been used.
read -r slots _ < <("${bin}/abd-mode" slots)
[ "${slots}" -gt 0 ] || slots="${RUNNER_COUNT}"

# abd-mode's lock: neither abd-mode-auto nor a switch by hand may start or
# stop slots while they are being replaced.
lock="${ABD_MODE_RUN:-/var/run}/abd-mode.lock"   # overridable for testing only
waited=0
until mkdir "${lock}" 2>/dev/null; do
    [ "${waited}" -lt 1200 ] || { echo "a mode switch still holds ${lock} after 20 minutes" >&2; exit 1; }
    [ "${waited}" -gt 0 ] || echo "a mode switch is running; waiting for it"
    sleep 5
    waited=$((waited + 5))
done
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp:?}"; rmdir "${lock}" 2>/dev/null || true' EXIT

# A slot is busy while its runner has a Runner.Worker process (as abd-mode).
slot_busy() {
    local procs
    # shellcheck disable=SC2016  # expanded by the inner shell
    procs="$(sudo -u "${user}" -H bash -c '. "$1/lib.sh" >/dev/null && docker top "${CONTAINER_NAME}-$2" -eo pid,args' \
        _ "${bin}" "$1" 2>/dev/null)" || return 1
    grep -q Runner.Worker <<<"${procs}"
}

# Waits for the slot's job, unless --now. A job assigned in the seconds
# between the last check and the stop fails and needs a re-run.
wait_for_slot() {
    [ "${now}" = no ] || return 0
    slot_busy "$1" || return 0
    echo "slot $1 is running a job; waiting for it to finish (--now does not wait)"
    while slot_busy "$1"; do sleep 10; done
}

# install_job <name> <program and arguments> <schedule-xml> [run as]
install_job() {
    local name="$1" program="$2" schedule="$3" runas="${4:-${user}}" label script args
    label="${prefix}.${name}"
    read -r script args <<<"${program}"
    cat >"${tmp}/${label}.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>${label}</string>
  <key>UserName</key><string>${runas}</string>
  <key>ProgramArguments</key><array><string>${bin}/${script}</string>${args:+<string>${args}</string>}</array>
  <key>EnvironmentVariables</key><dict>
    <key>HOME</key><string>${home}</string>
    <key>PATH</key><string>/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>WorkingDirectory</key><string>${home}</string>
  ${schedule}
  <key>StandardOutPath</key><string>${logs}/${name}.log</string>
  <key>StandardErrorPath</key><string>${logs}/${name}.log</string>
</dict>
</plist>
EOF
    plutil -lint "${tmp}/${label}.plist" >/dev/null
    remove_job "${label}"
    install -o root -g wheel -m 644 "${tmp}/${label}.plist" "${daemons}/${label}.plist"
    launchctl enable "system/${label}"
    launchctl bootstrap system "${daemons}/${label}.plist"
    echo "installed ${label}"
}

daily() { echo "<key>StartCalendarInterval</key><dict><key>Hour</key><integer>$1</integer><key>Minute</key><integer>$2</integer></dict>"; }
every() { echo "<key>RunAtLoad</key><true/><key>StartInterval</key><integer>$1</integer>"; }
keepalive="<key>RunAtLoad</key><true/><key>KeepAlive</key><true/><key>ThrottleInterval</key><integer>30</integer>"

# Daemons of ours that this version does not install (slots are dealt with
# below, once their jobs have ended). A job installed by hand under our
# prefix goes too: that is how the clean-up was lost until 2026-12-29.
keep=" heartbeat prune cleanup image dispatch stuck mysql automode "
for plist in "${daemons}/${prefix}".*.plist; do
    [ -e "${plist}" ] || continue
    name="$(basename "${plist}" .plist)"
    name="${name#"${prefix}."}"
    case "${name}" in supervise-*) continue ;; esac
    [[ "${keep}" == *" ${name} "* ]] && continue
    echo "removing ${prefix}.${name}: not part of this install"
    remove_job "${prefix}.${name}"
done

install_job heartbeat abd-runner-heartbeat "$(every 300)"
install_job prune abd-runner-prune "$(daily 5 0)"
# As root: it reaches the engine through sudo as its owner. After the prune,
# so the two do not overlap.
install_job cleanup abd-runner-cleanup "$(daily 5 30)" root
install_job image abd-runner-image "$(every 3600)"
# Both do nothing until their repository is set in abd-runner.env.
install_job dispatch abd-runner-dispatch "$(every 300)"
install_job stuck abd-runner-stuck "$(every 300)"
# Before the slots, so its password exists when they start. Does nothing
# until CI_MYSQL is on in abd-runner.env.
install_job mysql abd-runner-mysql "$(every 60)"
# As root, because it runs abd-mode. launchd never starts it again while a
# switch it began is still waiting for jobs or an image to finish.
install_job automode abd-mode-auto "$(every 60)" root

# One slot at a time, so the others keep taking jobs.
for slot in $(seq 1 "${slots}"); do
    wait_for_slot "${slot}"
    install_job "supervise-${slot}" "abd-runner-supervise ${slot}" "${keepalive}"
done
for plist in "${daemons}/${prefix}".supervise-*.plist; do
    slot="${plist##*-}"
    slot="${slot%.plist}"
    [ "${slot}" -gt "${slots}" ] || continue
    wait_for_slot "${slot}"
    remove_job "${prefix}.supervise-${slot}"
    echo "removed ${prefix}.supervise-${slot}: the mode runs ${slots} slot(s)"
done
echo "logs: ${logs}"

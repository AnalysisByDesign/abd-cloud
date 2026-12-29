#!/bin/bash
# Runs one job, then ends the task. abd-fleet-trigger on the mini registers the runner and
# passes the single-use registration in ACTIONS_RUNNER_JITCONFIG, so no GitHub credential
# is kept in AWS. Runs inside the runner image, whose abd-runner command takes the job.
set -u

# The host's shared MySQL leaves its password once it is ready. Without it, jobs start
# their own.
for _ in $(seq "$MYSQL_WAIT_SECONDS"); do
    [ -s "$MYSQL_DIR/password" ] && break
    sleep 1
done
if [ -s "$MYSQL_DIR/password" ]; then
    ABD_CI_MYSQL_PASSWORD="$(cat "$MYSQL_DIR/password")"
    export ABD_CI_MYSQL_PASSWORD ABD_CI_MYSQL_USER=ci ABD_CI_MYSQL_SOCKET="$MYSQL_DIR/mysqld.sock"
else
    echo "runner: no shared MySQL after ${MYSQL_WAIT_SECONDS}s; jobs start their own"
fi

abd-runner &
runner=$!

# The mini may have taken the job this task was started for. The runner opens a Worker log
# when it gets one; with none by the deadline, stop, so an idle task does not hold a host.
deadline=$((SECONDS + IDLE_EXIT_SECONDS))
while kill -0 "$runner" 2>/dev/null; do
    if compgen -G "$RUNNER_DIAG_DIR/Worker_*" >/dev/null; then
        break
    fi
    if [ "$SECONDS" -ge "$deadline" ]; then
        echo "runner: no job in ${IDLE_EXIT_SECONDS}s; stopping"
        exit 0
    fi
    sleep 2
done
wait "$runner"

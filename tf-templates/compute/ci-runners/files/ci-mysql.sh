#!/bin/bash
# The CI hosts' shared MySQL: one per host, reached only through a Unix socket in a folder
# that the runner tasks mount read-only. Same rules as abd-runner-mysql on the mini: the
# user ci sees only ci_* schemas, a schema's name ends in the time it was made, and one
# over STALE_HOURS old was left by a killed job and is dropped.
#
# The password is made here at each start and left beside the socket, so none is stored in
# AWS. It is written once the server is ready, so a runner waits for the file.
set -eu

chown mysql:mysql "$SOCKET_DIR"
chmod 0755 "$SOCKET_DIR"
rm -f "$SOCKET_DIR"/*

password="$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')"
printf 'CREATE USER ci@localhost IDENTIFIED BY "%s";\nGRANT ALL ON `ci\\_%%`.* TO ci@localhost;\n' "$password" \
    >/docker-entrypoint-initdb.d/ci.sql

sql() { MYSQL_PWD="$password" mysql -uci --socket="$SOCKET_DIR/mysqld.sock" -N -B -e "$1"; }

(
    # PID 1 becomes mysqld only after the image's temporary set-up server has gone
    until [ "$(cat /proc/1/comm)" = mysqld ] && sql 'SELECT 1' >/dev/null 2>&1; do sleep 1; done
    printf '%s' "$password" >"$SOCKET_DIR/password.new"
    chmod 0444 "$SOCKET_DIR/password.new"
    mv "$SOCKET_DIR/password.new" "$SOCKET_DIR/password"
    echo "ci-mysql: ready"

    # The status line is for abd-aws-monitor: nothing else can see in here
    while sleep "${CLEANUP_SECONDS:-60}"; do
        echo "ci-mysql: status memory_mib=$(($(cat /sys/fs/cgroup/memory.current) / 1048576))" \
            "connections=$(sql "SHOW GLOBAL STATUS LIKE 'Threads_connected'" | cut -f2)" \
            "schemas=$(sql "SELECT schema_name FROM information_schema.schemata WHERE schema_name LIKE 'ci\_%'" | paste -sd, -)"
        cutoff=$(($(date +%s) - STALE_HOURS * 3600))
        for schema in $(sql "SELECT schema_name FROM information_schema.schemata WHERE schema_name REGEXP '^ci_.*_[0-9]{10}$'"); do
            [ "${schema##*_}" -lt "$cutoff" ] || continue
            echo "ci-mysql: dropping $schema, left by a killed job"
            sql "DROP DATABASE \`$schema\`" || true
        done
    done
) &

# Throughput over durability: nothing here outlives the host
exec docker-entrypoint.sh mysqld --socket="$SOCKET_DIR/mysqld.sock" \
    --skip-networking --mysqlx=0 --skip-name-resolve \
    --innodb-buffer-pool-size="$BUFFER_POOL" \
    --innodb-flush-log-at-trx-commit=0 --innodb-doublewrite=0 \
    --innodb-redo-log-capacity=512M --disable-log-bin \
    --performance-schema=0 --max-connections=200

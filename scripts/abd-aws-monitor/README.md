# abd-aws-monitor

One live view of the `abd-wordpress` AWS account, with problems at the top. The sister of `scripts/abd-runner/abd-monitor`, which shows the mini.

```bash
scripts/abd-aws-monitor/abd-aws-monitor           # refreshes every 15 seconds, Ctrl-C to stop
scripts/abd-aws-monitor/abd-aws-monitor --once    # one snapshot; exit 0 well, 1 problems, 2 no answer
```

It shows the ECS hosts and services, tasks that failed in the last hour, the CI overflow hosts, runners and MySQL, the image fleet, other machines, website health, the database, alarms and budgets.

- **Needs** `uv`, which fetches boto3 the first time, and `aws-vault` with the `abd_wp` profile (`ABD_AWS_PROFILE` for another). Credentials stay in its own memory. It may ask you to sign in again when a session ends.
- **Read-only**: it only lists and describes.
- **Freshness**: states are live, logs a minute old, database metrics 5 minutes, spend several hours (AWS's own delay).
- **CI MySQL** has no network, so its memory, connections and schemas come from a line it logs each minute (`compute/ci-runners/files/ci-mysql.sh`).
- The limits that make something a problem are at the top of the script.

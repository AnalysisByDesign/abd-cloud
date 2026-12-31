# Monitors

Two live, read-only views, each with problems at the top:

| Script | Shows |
|--------|-------|
| `abd-monitor` | The Mac mini: CI runner slots, Colima VM, shared MySQL, Tulox dev stack, image generation |
| `abd-aws-monitor` | The `abd-wordpress` AWS account: ECS, CI overflow runners, image fleet, websites, database, spend |

## abd-monitor

```bash
scripts/monitor/abd-monitor           # refreshes every 5 seconds, Ctrl-C to stop
scripts/monitor/abd-monitor --once    # one snapshot; exit 0 well, 1 problems, 2 no answer
```

From the laptop it runs itself on the mini over ssh. If Tailscale wants you to sign in again, it prints a link: open it within two minutes. `scripts/abd-runner/install.sh` also installs it on the mini; see `scripts/abd-runner/README.md`, Operate.

## abd-aws-monitor

```bash
scripts/monitor/abd-aws-monitor           # refreshes every 15 seconds, Ctrl-C to stop
scripts/monitor/abd-aws-monitor --once    # one snapshot; exit 0 well, 1 problems, 2 no answer
```

It shows the ECS hosts and services, tasks that failed in the last hour, the CI overflow hosts, runners and MySQL, the image fleet, other machines, website health, the database, alarms and budgets.

- **Needs** `uv`, which fetches boto3 the first time, and `aws-vault` with the `abd_wp` profile (`ABD_AWS_PROFILE` for another). Credentials stay in its own memory. It may ask you to sign in again when a session ends.
- **Read-only**: it only lists and describes.
- **Freshness**: states are live, logs a minute old, database metrics 5 minutes, spend several hours (AWS's own delay).
- **CI MySQL** has no network, so its memory, connections and schemas come from a line it logs each minute (`compute/ci-runners/files/ci-mysql.sh`).
- The limits that make something a problem are at the top of the script.

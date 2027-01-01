# abd-runner: GitHub Actions runners on the Mac mini

Runs `RUNNER_COUNT` single-use GitHub Actions runners (`abd/github-runner`, built in `abd-cloud-containers`) side by side on `abd-dev-001` under the service account `svc-ghrunner`, and keeps the `RUNNER_HEARTBEAT` organisation variable fresh so workflows fall back to GitHub-hosted runners when the Mac mini is down. Rulings: `abd-cloud-containers` WP-03, ruling 22.

Follows the machine conventions in Tulox's `docs/runbooks/setup/dev-server-setup/` (base doc sections 1 and 5a; the `svc-mflux` and `svc-colima` roles): hidden `svc-` account, no auto-login, every service a LaunchDaemon with `UserName`, files placed with `install`.

## Design: one shared engine, a private engine per slot

The runners use the Mac mini's one Colima VM, `svc-colima`'s shared engine (`com.abd.colima`), which also runs the dev stack. (Until 2026-11-11 they had a VM of their own; two VMs next to mflux exhausted the 16 GB.)

Jobs never use the shared engine directly. Each slot is two containers on it:

| Container | What it is |
|---|---|
| `abd-runner-dind-<n>` | The slot's private Docker engine (`docker:dind`, privileged). A job's containers, `services:`, networks, volumes and image builds all live here, so a job cannot see or touch the dev stack or the other slot. Its `/var/lib/docker` is a volume, so image layers stay cached between jobs |
| `abd-runner-<n>` | The runner. It talks only to its slot's engine (a socket in a shared volume) and shares that engine's network, so ports a job publishes answer on `127.0.0.1` as on a hosted runner, and the two slots can never clash on a port |

Memory and CPU are capped per container (`DIND_*`, `RUNNER_*`). The engine's cap covers everything a job starts in it, so a runaway job is killed inside its slot rather than starving the dev stack. Between jobs the supervisor removes every container, network and volume in the slot's engine and empties its work folder; images stay, as cache.

## What runs

| Daemon (`/Library/LaunchDaemons/`) | Script | Schedule | Does |
|---|---|---|---|
| `com.abd.github-runner.supervise-<n>` | `abd-runner-supervise <n>` | KeepAlive, one per slot | Starts the slot's engine if needed, resets the slot, checks disk (Sizing, Disk), mints a just-in-time config through the GitHub App, runs one runner for one job, repeats |
| `com.abd.github-runner.heartbeat` | `abd-runner-heartbeat` | every 5 min | If a runner with our labels is online, the shared engine answers and the Mac has `HOST_MIN_FREE_GB` free, writes the Unix time to `RUNNER_HEARTBEAT` |
| `com.abd.github-runner.automode` | `abd-mode-auto` | every minute, as root | Counts CI jobs queued for our runners across the runner group's repositories, and our busy runners. Image generation mode is the default: `AUTO_CI_MIN_QUEUED` (1) or more queued switches to `ci`, after the image in progress; nothing queued and nothing running on any slot, for `AUTO_IMAGEGEN_HOLD_MINUTES` (15) minutes, switches back. `abd-mode auto off` stops it switching |
| `com.abd.github-runner.image` | `abd-runner-image` | hourly | Moves `abd/github-runner:host` to the newest runner image in ECR, once it has passed a start check (Operate, Runner image updates) |
| `com.abd.github-runner.prune` | `abd-runner-prune` | daily 05:00 | Inside each slot's engine: dangling images and week-old build cache; every image when the slot's cache is over `SLOT_CACHE_MAX_GB` or the Mac is short of space; then `fstrim`. On the shared engine only our labelled stopped containers and superseded runner images; never a whole-engine prune |
| `com.abd.github-runner.cleanup` | `abd-runner-cleanup` (as root) | daily 05:30 | The shared engine's dangling images and day-old build cache; `abd/github-runner` tags other than `host` and `host-previous`; superseded dated tags of `abd/base` and `abd/php` (the two newest per prefix kept); the volumes of retired slots, those above `CI_SLOTS`; idle slots' images over six hours old; runner logs over 50 MB. Never any other volume, never a running container. By hand: `sudo ./abd-runner-cleanup --dry-run`, then without the flag; `--aggressive` after an outage |
| `com.abd.github-runner.dispatch` | `abd-runner-dispatch` | every 5 min | Starts Tulox's `nightly-epics.yml` daily at 05:07 UTC and `ktlo-weekly.yml` on Wednesdays at 07:07 UTC, once each, trying again for six hours if the mini was off or GitHub refused. These workflows have no `schedule:` of their own, because GitHub ran it hours late. Off while `DISPATCH_REPO` is empty |
| `com.abd.github-runner.stuck` | `abd-runner-stuck` | every 5 min | Opens one issue per slot that has waited over 30 minutes for disk space, keeps its figures current, and closes it when the slot takes jobs again. Off while `ALERT_REPO` is empty |
| `com.abd.github-runner.mysql` | `abd-runner-mysql` | every minute | Keeps the slots' shared MySQL running and clears schemas left by killed jobs (Shared MySQL). Off while `CI_MYSQL` is `off` |

launchd uses the mini's local time, which is set to GMT all year, so these are UTC.

`lib.sh` holds settings, the App JWT and the API helper. `install.sh` installs and removes the daemons.

## Layout on the Mac mini

| Path | Owner, mode | Holds |
|---|---|---|
| `/Users/svc-ghrunner/abd-runner/` | root, 755 | The scripts, copied by `install.sh`. Root-owned so the account cannot change its own code |
| `/Users/svc-ghrunner/etc/abd-runner.env` | svc-ghrunner, 600 | Settings (from `abd-runner.env.example`) |
| `/Users/svc-ghrunner/etc/github-app.pem` | svc-ghrunner, 400 | GitHub App private key |
| `/Users/svc-ghrunner/etc/runner-image.digest` | svc-ghrunner | The last ECR image applied |
| `/Users/svc-ghrunner/etc/ci-mysql.password` | svc-ghrunner, 600 | The shared MySQL's password, generated on first use |
| `/Users/svc-ghrunner/.aws/` | svc-ghrunner, 600 files | Access key and profile for pulling the runner image (step 8) |
| `/Users/svc-ghrunner/Library/Logs/abd-runner/` | svc-ghrunner | One log per daemon |
| On the shared engine: images `abd/github-runner:host` and `:host-previous`; volumes `abd-runner-cache`, `abd-runner-docker-<n>`, `abd-runner-work-<n>`, `abd-runner-sock-<n>` | | The runner image and the one before it; the shared Composer, npm and tool cache; per slot, its engine's data, its work folder (`/home/runner/work`, the hosted runners' path, in every slot) and its engine's socket |

Everything of ours on the shared engine carries the label `com.abd.github-runner`.

## Install

Run as `abd-admin` over ssh unless a step says otherwise. Prerequisites: the base setup and `svc-colima`'s shared engine (Tulox `dev-server-setup/colima/`) are in place, and Homebrew has `docker`, `docker-buildx`, `jq`, `git`, `gh` and `make`.

### 0. GitHub access and checkouts

GitHub has no password auth on the Mac mini; `abd-admin` signs in with `gh` (device flow: open the URL on the laptop and enter the code). `setup-git` makes `gh` the credential helper, so plain `git pull` works too.

```bash
gh auth login --hostname github.com --git-protocol https --web
gh auth setup-git
mkdir -p ~/Projects
gh repo clone AnalysisByDesign/abd-cloud ~/Projects/abd-cloud
gh repo clone AnalysisByDesign/abd-cloud-containers ~/Projects/abd-cloud-containers
```

Only `abd-admin` holds a GitHub token. `svc-ghrunner` never gets one: it receives code through `sudo install` (step 9).

### 1. Service account

```bash
sudo sysadminctl -addUser svc-ghrunner -fullName "GitHub Runner Service" -password '<pwd>'
sudo dscl . create /Users/svc-ghrunner IsHidden 1
```

Record the UID and password in the password manager. Do not add it to sshd `AllowUsers` (administer it with `sudo -u svc-ghrunner -H`).

### 2. Docker CLI plugins for the account

The Homebrew `docker-buildx` plugin lives outside the CLI's default search path. Merge the setting into `~/.docker/config.json` rather than overwrite the file; safe to rerun at any point:

```bash
sudo -u svc-ghrunner -H bash -lc 'export PATH=/opt/homebrew/bin:$PATH; mkdir -p ~/.docker; f=~/.docker/config.json;
  [ -s "$f" ] || echo "{}" > "$f";
  jq ".cliPluginsExtraDirs = [\"/opt/homebrew/lib/docker/cli-plugins\"]" "$f" > "$f.new" && mv "$f.new" "$f"'
```

### 3. GitHub App (organisation settings, Developer settings, GitHub Apps, New)

- Webhook off. Only on this account.
- Organisation permissions: **Self-hosted runners: read and write**, **Variables: read and write**. Repository permissions: **Actions: read and write**, so `abd-mode-auto` can count queued jobs and `abd-runner-dispatch` can start workflows, and **Issues: read and write**, for `abd-runner-stuck` (write added 2026-12-29; accept new permissions on the installation after adding them). Those two scripts ask for tokens limited to one repository and one permission.
- Install it on the organisation, with access to at least the repositories in the runner group, since those are the ones `abd-mode-auto` reads. Note the App ID and the installation ID (the number at the end of the installation's settings URL).
- Generate a private key and download it to the laptop.

### 4. Runner group (organisation settings, Actions, Runner groups, New)

- Name `abd-dev-001`. Repository access: **Selected repositories**, private repositories only. Leave public repositories off: a self-hosted runner would let any fork PR run code on the Mac mini.
- Note the group ID: `gh api orgs/AnalysisByDesign/actions/runner-groups --jq '.runner_groups[] | [.id, .name] | @tsv'` (needs `admin:org` on your `gh` token).

### 5. App key

```bash
scp ~/Downloads/<app>.private-key.pem abd-admin@abd-dev-001:/tmp/gh-app.pem   # from the laptop
sudo install -d -o svc-ghrunner -g staff -m 700 /Users/svc-ghrunner/etc
sudo install -o svc-ghrunner -g staff -m 400 /tmp/gh-app.pem /Users/svc-ghrunner/etc/github-app.pem
rm /tmp/gh-app.pem   # and the laptop download, once it is in the password manager
```

### 6. Settings

From an `abd-admin` checkout of `abd-cloud` (on the branch or tag to deploy):

```bash
cd ~/Projects/abd-cloud/scripts/abd-runner
sudo install -o svc-ghrunner -g staff -m 600 abd-runner.env.example /Users/svc-ghrunner/etc/abd-runner.env
sudo -u svc-ghrunner -H vi /Users/svc-ghrunner/etc/abd-runner.env
```

Fill in `GH_APP_ID`, `GH_APP_INSTALLATION_ID` and `RUNNER_GROUP_ID`. Check `RUNNER_COUNT` and the caps against Sizing.

### 7. Access to the shared engine

`svc-ghrunner` joins `docker-users`, the group `com.abd.colima-sock` gives the shared engine's socket to, as `svc-tulox` does:

```bash
sudo dseditgroup -o edit -a svc-ghrunner -t user docker-users
sudo -u svc-ghrunner -H bash -lc 'export PATH=/opt/homebrew/bin:$PATH;
  export DOCKER_HOST=unix:///Users/svc-colima/.colima/default/docker.sock;
  docker info --format "{{.ServerVersion}} {{.MemTotal}}"; docker buildx version'
```

Both must answer. Then size the shared VM for the slots (Sizing): `/Users/svc-colima/bin/colima-daemon.sh` starts Colima with `--cpu 8 --memory 13` (its source is Tulox's `dev-server-setup/colima/`), and those flags override `colima.yaml` on every start. Add the swap file through `colima.yaml`'s `provision:`, which Colima runs on every start, so it survives restarts. Replace `provision: null` in `/Users/svc-colima/.colima/default/colima.yaml` with:

```yaml
provision:
  - mode: system
    script: |
      #!/bin/sh
      # 4 GiB swap and low swappiness, so swap only absorbs peaks (abd-cloud scripts/abd-runner, Sizing).
      set -e
      if [ ! -f /swapfile ]; then
        fallocate -l 4G /swapfile
        chmod 600 /swapfile
        mkswap /swapfile
      fi
      grep -q '^/swapfile ' /proc/swaps || swapon /swapfile
      sysctl -w vm.swappiness=10
```

Restart the engine only when no CI job is running and at a moment that suits the dev stack, since it restarts with it:

```bash
sudo launchctl kickstart -k system/com.abd.colima
# then, once docker info answers for 30 seconds:
sudo launchctl kickstart -k system/com.tulox.dev-stack
```

### 8. Runner image

`abd-runner-image` keeps `abd/github-runner:host` on the newest image in ECR (Operate, Runner image updates). It pulls as the IAM user `github-runner-pull-mini`, which can only assume the role `github-runner-pull`, which can only read `abd/github-runner` (`abd-cloud-params`, `account-global/container-registry`).

Create an access key for the user in the IAM console, then on the Mac mini (Homebrew needs `awscli`):

```bash
sudo -u svc-ghrunner -H bash -lc 'export PATH=/opt/homebrew/bin:$PATH; umask 077; cd ~
  aws configure --profile abd-runner-ecr-source     # prompts for the key; region eu-west-1
  aws configure set --profile abd-runner-ecr role_arn arn:aws:iam::800653036500:role/github-runner-pull
  aws configure set --profile abd-runner-ecr source_profile abd-runner-ecr-source
  aws configure set --profile abd-runner-ecr region eu-west-1
  aws sts get-caller-identity --profile abd-runner-ecr'
```

The last command must show the role. The daemon pulls the first image as soon as step 9 installs it; the slots log errors and retry until it has.

### 9. Install the daemons

```bash
cd ~/Projects/abd-cloud/scripts/abd-runner
sudo ./install.sh
ls -l@ /Library/LaunchDaemons/com.abd.github-runner.*   # no @: no quarantine flag
```

`install.sh` refuses to run until `svc-ghrunner` is in `docker-users` (step 7).

### 10. Verify

```bash
tail -f /Users/svc-ghrunner/Library/Logs/abd-runner/supervise-1.log   # "starting abd-runner-dind-1", then "slot 1: runner N registered"
tail /Users/svc-ghrunner/Library/Logs/abd-runner/heartbeat.log       # "heartbeat <time> (2 runner(s) online)"
sudo -u svc-ghrunner -H bash -lc 'export DOCKER_HOST=unix:///Users/svc-colima/.colima/default/docker.sock PATH=/opt/homebrew/bin:$PATH;
  docker ps --filter label=com.abd.github-runner --format "{{.Names}} {{.Status}}"'   # 2 engines, 2 runners
gh api orgs/AnalysisByDesign/actions/runners --jq '.runners[] | [.name, .status, .busy] | @tsv'
```

Then run `abd-cloud-containers`' build workflow by hand: its `select` job should choose the self-hosted labels, and the jobs should run on `abd-abd-dev-001-<slot>-<time>` runners. While it runs, `docker ps` on the shared engine still shows only our four containers: the job's own containers are inside the slots.

### 11. Reboot test

```bash
sudo reboot
# from the laptop, with nobody logged in on the Mac mini, after a few minutes:
gh api orgs/AnalysisByDesign/actions/runners --jq '.runners[] | [.name, .status] | @tsv'
```

Both slots online and dev.tulox.uk up confirms the engine, the slots and the key all work headless, side by side.

## Sizing

`abd-dev-001` has 16 GiB: the shared Colima VM, mflux running natively, and macOS. The VM holds the dev stack and the slots. It is **13 GiB with 8 CPUs** (leaving 3 GiB for macOS), with a **4 GiB swap file** inside it at `vm.swappiness=10` (step 7).

The rule: in `ci` mode, every slot at its peak at once must fit in the VM, because a VM that runs out kills a process anywhere in it (a global OOM, exit 137 in whichever job it picks), not only in the slot that grew. Until 2026-12-22 six slots had 22.5 GiB of caps in an 11.65 GiB VM with no swap, and Pest jobs died that way.

| Budget, `ci` mode | GiB |
|---|---|
| Colima VM | 13 |
| VM system (kernel, dockerd, containerd) | 0.7 |
| Tulox dev stack (MySQL 1.25, laravel 0.85) | 2.1 |
| Shared CI MySQL, at its cap (1.6 seen) | 2.0 |
| Left for the slots | 8.2 |
| Per slot, at `CI_SLOTS` = 5 | **1.64** |
| Swap (absorbs peaks; not counted) | 4 |

**Five slots since 2026-12-29**, when the tests moved to the shared MySQL. Sampled that evening, over 14 covered shards of a full run with no kills: a slot peaks at 1.3 GiB on the shared MySQL, so five fit. A job from a branch without that change still starts its own MySQL and peaks at about 2.0 GiB: a couple at once fit, five would need the swap. Before six: `main` merged into the open branches, `CI_MYSQL_MEMORY` raised to 3g, and five proven on a busy day.

`imagegen` runs `IMAGEGEN_SLOTS` (2), so it stays well inside the VM.

| Per slot | Cap | Peak seen (2026-12-22, small run) | Holds |
|---|---|---|---|
| `DIND_MEMORY`, `DIND_CPUS` | 1280 MiB, 2 | 1025 MiB | Everything the job starts in its engine: MySQL and other `services:`, image builds |
| `RUNNER_MEMORY`, `RUNNER_CPUS` | 2560 MiB, 2 | 1460 MiB | The job's own steps: PHP and Pest, Node |
| Slot | 3840 MiB (3.75 GiB) | 2042 MiB | A covered Pest shard, peaking at the pcov coverage write |

**The caps do not fit the budget yet.** Five slots at 3.75 GiB is 18.75 GiB against the 8.2 GiB above, so it is the measured peaks that fit, not the caps. They were raised from 1536m and 2g on 2026-11-29, because covered shards were being killed inside their slot. Cutting them from one small run would trade VM-wide kills for in-slot kills, and the job dies with 137 either way. Until then, Tulox's `max-parallel: 3` for covered jobs, the larger VM and the swap protect against a coincident peak.

The run seen so far was small: run 51014909201, two covered shards of about 5,900 tests. The release and epic runs that were killed are about four times that size. Since 2026-12-22 Tulox runs each covered job as two processes, and the pcov peak grows with the tests in a process, so a full run's per-process peak may sit near the small run's. That is still to be measured. The 1460 MiB runner peak came from a slot not running a shard. The `pest` coverage-merge job was not sampled at full size.

Next: run `abd-runner-memstats` over a full covered run (a release or epic PR, or a `suite=full` dispatch), and set the caps a margin above its peaks. They should then fit the budget above; if not, the choice is fewer slots or a smaller margin.

Before and after (2026-12-22, deployed and checked on the mini the same day):

| | Before | After |
|---|---|---|
| Colima VM | 12 GiB (11.65 usable), 8 CPUs | 13 GiB (12.64 usable), 8 CPUs |
| Swap in the VM | none, swappiness 60 | 4 GiB `/swapfile`, swappiness 10 |
| `ci` slots | 6 | 4 |
| Caps per slot (runner + engine) | 2.5 + 1.25 = 3.75 GiB | unchanged, pending a full covered run |
| All `ci` caps together | 22.5 GiB | 15 GiB |
| VM `MemAvailable` | 7.23 GB with jobs running | 10.6 GiB idle, just after the restart |

Set the two caps from measured peaks, never from guesses. A job that exceeds its own slot's cap is killed inside the slot (exit 137), so each cap must sit above that container's peak, and the pair must fit the per-slot line above. To measure, run `abd-runner-memstats` as the runner account during a Tulox run with covered Pest shards. It samples every slot's runner and engine and the VM's `MemAvailable`, and prints each slot's peak at the end:

```bash
sudo -u svc-ghrunner -H /Users/svc-ghrunner/abd-runner/abd-runner-memstats 45   # minutes
docker run --rm --cap-add SYSLOG alpine dmesg | grep global_oom                 # VM-wide OOM kills since the log last wrapped
```

Slot containers get `--memory-swap` equal to `--memory`, so they never swap. The VM's swap lets the dev stack and the engines page out during a peak, which frees room for the slots. Watch `memory_pressure` and swap (`sysctl vm.swapusage`) on the Mac while mflux generates in `imagegen` mode.

### Disk

The Colima VM's disk is a sparse file on the Mac's data volume (`HOST_DATA_PATH`): it grows as the VM writes and does not shrink on its own. So the VM can believe it has room after macOS has run out, and when the Mac is full the VM sees **I/O errors**, not "disk full". On 2026-11-12 two slots building the image chain at once took the Mac to 100 MB free, broke the shared engine and with it the dev stack, while the runners stayed registered and jobs queued on them.

| Setting | Default | Effect |
|---|---|---|
| `SLOT_CACHE_MAX_GB` | 12 | Before each job, a slot whose image and build cache is larger empties it and runs `fstrim`, which hands the freed blocks back to macOS |
| `HOST_MIN_FREE_GB` | 25 | Below this, a slot empties its cache; if the Mac is still below, it takes no jobs and the heartbeat stops refreshing, so workflows fall back to hosted runners within 15 minutes |

mflux's models (about 80 GB) share the volume; keep at least `HOST_MIN_FREE_GB` plus two slots' caps free beyond them.

To recover a full Mac: stop the supervisors (Operate), then with `DOCKER_HOST` set to the shared engine remove our containers and volumes (`docker rm -f $(docker ps -aq --filter label=com.abd.github-runner)`; `docker volume rm $(docker volume ls -q | grep '^abd-runner-')`), trim (`sudo -u svc-colima -H colima ssh -- sudo fstrim -av`) and restart the dev stack if it broke. The runner image survives; the next jobs build without cache.

## Shared MySQL

One MySQL for the tests of every slot (tulox#2403), in place of a `services: mysql` container per job inside each slot. It is the container `abd-runner-mysql` on the shared engine, **never the dev stack's MySQL**. It has no TCP listener: the supervisor mounts its Unix socket, in the volume `abd-runner-mysql-sock`, read-only into each runner.

| What a job finds in its environment | Value |
|---|---|
| `ABD_CI_MYSQL_SOCKET` | `/run/abd-ci-mysql/mysqld.sock` |
| `ABD_CI_MYSQL_USER` | `ci`, which can create, use and drop schemas named `ci_*` and see no others |
| `ABD_CI_MYSQL_PASSWORD` | from `etc/ci-mysql.password` |

A job creates its own schema, named `ci_<anything>_<unix time>`, and drops it at the end. `abd-runner-mysql` drops any whose time is more than `CI_MYSQL_STALE_HOURS` old. A job must work without the variables, by starting its own MySQL in the slot: that is what happens on hosted runners, while `CI_MYSQL` is `off`, and if the shared one does not answer. Tulox does all of this in `scripts/ci/test-mysql.sh`.

Its data is disposable, so it runs without a binary log, doublewrite or a flush per commit, and replacing the container replaces the data. That happens by itself when it has not answered for a minute (the jobs using it fail and need a re-run) and, once no job holds a schema, when a `CI_MYSQL_*` setting changes.

Switch it on with `CI_MYSQL=on` in `abd-runner.env`. It starts within a minute, and each slot offers it from its next runner. `off` removes it once no job holds a schema.

```bash
sudo -u svc-ghrunner -H /Users/svc-ghrunner/abd-runner/abd-runner-mysql status   # health, memory, schemas held
tail /Users/svc-ghrunner/Library/Logs/abd-runner/mysql.log                       # starts, replacements, schemas dropped
```

While it is new, `DIND_MEMORY` keeps room for a job's own MySQL. Lower it only after a covered run has been measured on the shared one, and remember that image builds from other repositories run under the same cap.

## Operate

**See everything at once**: `abd-monitor` shows the Mac, the Colima VM, each slot and its job, the shared MySQL and its schemas, the Tulox dev stack, image generation and the launchd jobs, with any problem listed at the top. It is read-only and needs no sudo. Run it from a checkout on the laptop, where it goes over ssh, or on the mini as `abd-admin`:

```bash
scripts/monitor/abd-monitor                           # laptop; refreshes every 5 seconds, -n to change
/Users/svc-ghrunner/abd-runner/abd-monitor            # on the mini
scripts/monitor/abd-monitor --once                    # print once; exits 1 if there is a problem
```


```bash
sudo launchctl kickstart -k system/com.abd.github-runner.supervise-1   # replace slot 1's runner (and its engine if stopped)
sudo ./install.sh                     # after updating the scripts; replaces the slots one at a time, each once its job ends
sudo ./install.sh --now               # replace them at once; running jobs fail and need a re-run
sudo ./install.sh remove              # stop and remove all the daemons; each slot's engine stops with it (volumes kept)
# reset a slot completely (daemons removed): its engine's data and work folder
sudo -u svc-ghrunner -H bash -lc 'export DOCKER_HOST=unix:///Users/svc-colima/.colima/default/docker.sock PATH=/opt/homebrew/bin:$PATH;
  docker volume rm abd-runner-docker-1 abd-runner-work-1 abd-runner-sock-1'
```

- **Switch between CI and image generation**: `abd-mode` moves the mini between its two jobs. `ci` stops mflux (the image workers in `MFLUX_WORKERS` first, then the watchdog and server) and runs `CI_SLOTS` slots (default 5, Sizing); `imagegen` drops to `IMAGEGEN_SLOTS` (default 2) and starts mflux, workers last. The workers stop with the server because a job claimed with no server is released, and a release counts as a failed attempt; a worker with no plist is skipped. Slots above the current count are created from slot 1's plist. By default a slot running a job is stopped only once the job ends; `--now` stops it at once and the job needs a re-run. The mode survives a reboot. `install.sh` keeps the current mode's slot count, so nothing needs switching after it; `RUNNER_COUNT` only counts before the first switch.

  ```bash
  sudo ./abd-mode status
  sudo ./abd-mode ci          # or imagegen; add --now to skip waiting for running jobs
  ```

- **App builds** (2027-01-01): `appbuild` mode pauses CI and stops mflux so that one app build has the mini. Running jobs finish first; everything else waits in GitHub's queue, **deploys and releases included**. A build asks by touching `/Users/Shared/abd-mode/appbuild.request` every minute and deletes it when done, so it needs no sudo. `abd-mode-auto` switches in within a minute, and back to the earlier mode when the file goes, is five minutes old, or 90 minutes have passed (`APPBUILD_STALE_MINUTES`, `APPBUILD_MAX_MINUTES`). `abd-mode status` shows `CI  Paused (app build)`. To end one early, delete the request file.

- **Automatic switching** (2026-12-18): image generation is the default mode, and the `automode` daemon switches to `ci` as soon as one CI job queues for our runners, and back once nothing has been queued or running for 15 minutes (What runs). The hold is long because a Tulox pull request runs in stages (plan, then checks and assets, then shards) with gaps between them; a shorter one switched back mid-run. Both values are settings in `abd-runner.env` (`AUTO_CI_MIN_QUEUED`, `AUTO_IMAGEGEN_HOLD_MINUTES`); `abd-mode-auto` reads them each minute, so a change needs no restart. Going to `ci`, `abd-mode` writes the pause file `/Users/Shared/abd-mode/imagegen.paused`, which stops the image workers claiming, and waits up to `DRAIN_SECONDS` (900) for the image in progress: until no running worker holds its busy file (`/Users/Shared/abd-mode/busy-<label after its last dot>`, so `busy-mflux-worker-dev` for `com.tuloxmedia.mflux-worker-dev`) and the server's `/health` is not busy. Each worker's plist needs `TULOX_PAUSE_FILE` and `TULOX_BUSY_FILE` for this (Tulox `tools/image-worker/worker.py`); without them the worker is stopped as before, which can cut an image off. Going to `imagegen` removes the pause file. One switch runs at a time (`/var/run/abd-mode.lock`; remove it by hand only if a switch was killed).

  ```bash
  sudo ./abd-mode auto off    # keep the mode you set by hand; `auto on` hands it back
  cat /var/db/abd-mode-auto.last        # the last reading and decision; also in `abd-mode status`
  tail /Users/svc-ghrunner/Library/Logs/abd-runner/automode.log   # switches only
  ```

- **Scheduled workflows** (2026-12-29): set `DISPATCH_REPO=AnalysisByDesign/tulox` in `abd-runner.env` to have the mini start them, and `ALERT_REPO=AnalysisByDesign/tulox` for the stuck-slot issues. Both are read every five minutes, so no restart is needed. To stop the schedule, empty `DISPATCH_REPO`. If the mini is off all day, start the run by hand with `gh workflow run nightly-epics.yml -R AnalysisByDesign/tulox`.

  ```bash
  tail /Users/svc-ghrunner/Library/Logs/abd-runner/dispatch.log    # starts and failures only
  tail /Users/svc-ghrunner/Library/Logs/abd-runner/stuck.log
  ```

- **Fall back to hosted runners**: stop the daemons, or delete `RUNNER_HEARTBEAT`. Workflows switch once the heartbeat is 15 minutes old.
- **Upgrade the runner**: GitHub stops sending jobs to runners more than 30 days behind the latest release. Bump it in `abd-cloud-containers` and merge; the build pushes the new image and the Mac mini picks it up within the hour.
- **Runner image updates**: `abd-cloud-containers` builds, tests and pushes a runner image from `main` every night, and after every `patch` run. Within the hour `abd-runner-image` pulls it, checks that PHP, the runner and the Docker CLI start, and moves the `host` tag. Each slot takes it with its next job, so no job is interrupted, but an idle slot stays on the old image until it has run one. A failed pull or check leaves the tag alone and is retried each hour.

  ```bash
  tail /Users/svc-ghrunner/Library/Logs/abd-runner/image.log            # updates and failures only; silent when current
  sudo launchctl kickstart system/com.abd.github-runner.image           # check now
  # roll back (as an account in docker-users, with DOCKER_HOST set to the shared engine):
  docker tag abd/github-runner:host-previous abd/github-runner:host
  ```

  A rollback holds until a newer image is pushed, normally the next night. To hold it longer, empty `RUNNER_IMAGE_SOURCE` in `abd-runner.env`; no restart is needed.
- **Rotate the ECR key**: create a second key for `github-runner-pull-mini`, repeat step 8, run a check, then delete the old key.
- **Upgrade the slot engine**: change `DIND_IMAGE`, then `sudo launchctl kickstart -k` each supervisor while its slot is idle; the engine restarts on the new image with its cache volume intact.
- **Rotate the App key**: generate a new key in the App, repeat step 5, delete the old key in the App.

## Backups

- Not backed up: the ECR key. Create a new one on a rebuild (step 8).
- `etc/abd-runner.env` and `etc/github-app.pem` (the key also goes in the password manager).
- Excluded: the image and every volume (all rebuildable).

## Security

- **Isolation is against accidents, not hostile code.** A job reaches only its slot's engine, so `docker ps`, `rm` and `prune` inside a job cannot reach the dev stack or the other slot. The slot's engine is privileged, though, so deliberately malicious code could break out to the shared VM, and from there to the dev stack. Acceptable because the runner group admits selected private repositories only, all pushed by one person, never public ones or forks.
- The shared VM mounts `svc-colima`'s home folder (Colima's default). `svc-ghrunner`'s home, with `~/etc`, is not mounted into any VM, so jobs cannot reach the App key.
- The App key is read only by `openssl` when minting a token. Runner containers get a single-use config, unset before the runner starts.
- The ECR key can only read `abd/github-runner`. Only `main` of `abd-cloud-containers` can push there, so whoever can merge to it can change the runner.
- Nothing listens on TCP: each slot's engine has a Unix socket only, readable by the runner's group.

## From the separate-VM layout (before 2026-11-11)

The first install gave the runners a Colima VM of their own, which with `svc-colima`'s VM and mflux exhausted the Mac mini's memory and kept the dev engine restarting. To move:

```bash
cd ~/Projects/abd-cloud/scripts/abd-runner && sudo ./install.sh remove   # if not already done
sudo -u svc-ghrunner -H bash -lc 'export PATH=/opt/homebrew/bin:$PATH; colima delete -f'   # the old VM and its 100 GB disk
sudo rm -rf /Users/svc-ghrunner/.colima /Users/svc-ghrunner/vm-share
cd ~/Projects/abd-cloud && git switch main && git pull
```

Then steps 6 (the settings file changed: refresh it from the example and fill in the three IDs again), 7, 8, 9, 10 and 11.

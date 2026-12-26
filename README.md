# Linux Server Setup & Monitoring

A small Bash-based Linux monitoring project for practising CPU, memory, disk, load average, uptime, service health, scheduled execution and log rotation.

This project is based on the **Automated Server Setup & Monitoring** idea in the supplied DevOps project guide. It is an original learning implementation, not a copy of the guide's reference repository.

## What it monitors

- CPU utilization (sampled from `/proc/stat`)
- Memory utilization (using `MemAvailable` from `/proc/meminfo`)
- Disk usage for a selected filesystem
- Load average and uptime
- Top processes by CPU and optional process-presence checks
- Optional systemd service state checks
- CSV history written to a configurable log file
- Threshold warnings for CPU, memory, disk or inactive services

## Requirements

A Linux host such as Ubuntu, Debian, Amazon Linux or a WSL 2 Ubuntu distribution. Required commands: Bash, `awk`, `df` and `date`. `systemctl` is only required when checking services or using the included systemd timer.

## Run it once

```bash
chmod +x monitor.sh
./monitor.sh --once
```

Example with your own thresholds and a service check:

```bash
./monitor.sh --once \
  --cpu-threshold 75 \
  --memory-threshold 80 \
  --disk-threshold 85 \
  --root-fs / \
  --service ssh \
  --process nginx
```

The sample writes a CSV file at `logs/monitor.csv` by default. You can choose another path:

```bash
./monitor.sh --once --log-file /tmp/server-health.csv
```

Run continuously every 30 seconds:

```bash
./monitor.sh --interval 30 --service ssh
```

Stop the loop with `Ctrl+C`.

## Run the smoke test

```bash
bash -n monitor.sh
bash tests/smoke-test.sh
```

Optional static analysis:

```bash
sudo apt-get update
sudo apt-get install -y shellcheck
shellcheck monitor.sh tests/smoke-test.sh
```

## Schedule it with cron

Open your user crontab:

```bash
crontab -e
```

Add a line using the absolute path to this repository (replace the example path):

```cron
*/5 * * * * /opt/linux-server-monitoring/monitor.sh --once --service ssh >> /opt/linux-server-monitoring/logs/cron-output.log 2>&1
```

Cron runs with a limited environment, so use absolute paths and configure the script's environment variables explicitly when needed.

## Schedule it with systemd

For a dedicated Linux VM (not every WSL installation runs systemd), copy the project to `/opt/linux-server-monitoring` and install the example files:

```bash
sudo mkdir -p /etc/linux-server-monitor /var/log/linux-server-monitor
sudo cp config/monitor.env.example /etc/linux-server-monitor/monitor.env
sudo cp systemd/linux-server-monitor.service /etc/systemd/system/
sudo cp systemd/linux-server-monitor.timer /etc/systemd/system/
sudo cp systemd/linux-server-monitor.logrotate /etc/logrotate.d/linux-server-monitor
sudo systemctl daemon-reload
sudo systemctl enable --now linux-server-monitor.timer
sudo systemctl list-timers --all | grep linux-server-monitor
sudo systemctl start linux-server-monitor.service
sudo systemctl status linux-server-monitor.service
sudo journalctl -u linux-server-monitor.service -n 50 --no-pager
```

Edit `systemd/linux-server-monitor.service` if your project path differs. Edit `/etc/linux-server-monitor/monitor.env` to adjust thresholds and log path. The included unit checks `ssh`; change that to the service name installed on your VM (for example `sshd` on some distributions).

## GitHub workflow

The workflow in `.github/workflows/ci.yml` validates Bash syntax, runs ShellCheck, and executes the smoke test on pushes and pull requests to `main`.

To publish this project as your own learning repo:

```bash
git init -b main
git add .
git commit -m "Initial commit: Linux server monitoring lab"
git remote add origin https://github.com/YOUR_GITHUB_USERNAME/linux-server-monitoring.git
git push -u origin main
```

Create an empty GitHub repository with that name first. Replace `YOUR_GITHUB_USERNAME` with your username.

## What to explain in an interview

1. **Why `/proc/stat`?** It exposes cumulative CPU time counters. The script samples twice and estimates CPU busy percentage from the difference.
2. **Why `MemAvailable`?** It better estimates memory available to new workloads than treating all free/cache memory as unavailable.
3. **Why `df -P`?** Its predictable output format is easier to parse in a shell script.
4. **How do you check a process?** The script lists the top CPU-consuming processes with `ps` and can check a named process with `pgrep -x`.
5. **Why cron or a systemd timer?** Both schedule the same one-shot health check. systemd adds service status and journal integration; cron is a simple scheduler.
6. **Why CSV?** It is easy to inspect and import into another tool. A production implementation might export metrics to Prometheus or send alerts to an incident channel.
7. **What happens when a threshold is crossed?** The script prints a WARNING and records the sample status. It does not automatically restart services; automatic remediation should be separately designed and tested.

## Improvements you can implement next

- Add a Slack or email alert handler.
- Add a configurable list of service names in an environment file.
- Export metrics in Prometheus text format.
- Add a systemd restart policy only for services where automatic restart is safe.
- Add tests for threshold calculations using a controlled input fixture.

Do not claim these optional features until you build and test them.

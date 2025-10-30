# Quick Reference Card - Blue/Green Deployment with Monitoring

## One-Line Commands

### Setup

```bash
cp .env.example .env && nano .env && docker-compose up -d
```

### Check Status

```bash
docker-compose ps && curl -I http://localhost:8080/version | grep X-App-Pool
```

### View Alerts

```bash
docker-compose logs -f alert_watcher
```

### Trigger Failover

```bash
curl -X POST http://localhost:8081/chaos/start?mode=error && for i in {1..20}; do curl -s http://localhost:8080/version > /dev/null; sleep 0.5; done
```

### Stop Chaos

```bash
curl -X POST http://localhost:8081/chaos/stop && curl -X POST http://localhost:8082/chaos/stop
```

## Environment Variables Quick Reference

```bash
# Required
BLUE_IMAGE=your-registry/app:blue
GREEN_IMAGE=your-registry/app:green
SLACK_WEBHOOK_URL=https://hooks.slack.com/services/YOUR/WEBHOOK/URL

# Optional (with defaults)
ACTIVE_POOL=blue
ERROR_RATE_THRESHOLD=2
WINDOW_SIZE=200
ALERT_COOLDOWN_SEC=300
MAINTENANCE_MODE=false
```

## Service Endpoints

| Service      | Endpoint              | Purpose               |
| ------------ | --------------------- | --------------------- |
| Main (Nginx) | http://localhost:8080 | Load-balanced traffic |
| Main (Alt)   | http://localhost      | Same as :8080         |
| Blue Direct  | http://localhost:8081 | Direct Blue access    |
| Green Direct | http://localhost:8082 | Direct Green access   |

## Common Tasks

### Switch Active Pool

```bash
sed -i 's/ACTIVE_POOL=blue/ACTIVE_POOL=green/' .env
docker-compose restart nginx
```

### Enable Maintenance Mode

```bash
sed -i 's/MAINTENANCE_MODE=false/MAINTENANCE_MODE=true/' .env
docker-compose restart alert_watcher
```

### View Logs

```bash
# All logs
docker-compose logs

# Specific service
docker-compose logs alert_watcher
docker-compose logs nginx
docker-compose logs app_blue

# Follow in real-time
docker-compose logs -f alert_watcher

# Nginx access logs
docker-compose exec nginx tail -f /var/log/nginx/access.log
```

### Restart Services

```bash
# Single service
docker-compose restart nginx

# All services
docker-compose restart

# Stop and start
docker-compose down && docker-compose up -d
```

## Alert Types

### 🔄 Failover Alert

- **Trigger**: Pool switch (Blue ↔ Green)
- **Color**: Yellow (warning)
- **Action**: Check primary pool health

### ⚠️ Error Rate Alert

- **Trigger**: 5xx errors > threshold
- **Color**: Red (critical)
- **Action**: Inspect logs, consider toggling pools

## Testing Checklist

```bash
# 1. Start services
docker-compose up -d

# 2. Verify services
docker-compose ps

# 3. Test baseline
curl http://localhost:8080/version

# 4. Run tests
./test-failover.sh
./test-monitoring.sh

# 5. Verify Slack alerts
# Check your Slack channel for:
# - 🔄 Failover alert
# - ⚠️ Error rate alert
```

## Troubleshooting Quick Fixes

### No Slack Alerts

```bash
# Check webhook
docker-compose exec alert_watcher env | grep SLACK

# Restart watcher
docker-compose restart alert_watcher
```

### Container Not Starting

```bash
# View errors
docker-compose logs <service-name>

# Rebuild
docker-compose down && docker-compose up -d --build
```

### Port Conflicts

```bash
# Check ports
sudo lsof -i :80
sudo lsof -i :8080

# Change ports in docker-compose.yml
```

### Watcher Can't Read Logs

```bash
# Check volume
docker volume ls | grep logs

# Recreate volume
docker-compose down -v && docker-compose up -d
```

## Monitoring Commands

### Real-Time Pool Monitoring

```bash
watch -n 1 'curl -s -I http://localhost:8080/version | grep X-App-Pool'
```

### Error Rate Check

```bash
docker-compose logs alert_watcher | grep "Error Rate"
```

### Request Distribution

```bash
docker-compose exec nginx grep "pool=" /var/log/nginx/access.log | \
  grep -o "pool=[^[:space:]]*" | sort | uniq -c
```

### Calculate Current Error Rate

```bash
docker-compose exec nginx awk '/pool=/ {
  total++;
  if ($9 >= 500) errors++;
}
END {
  print "Total:", total, "Errors:", errors, "Rate:", (errors/total*100)"%"
}' /var/log/nginx/access.log
```

## File Locations

| File                  | Purpose                    |
| --------------------- | -------------------------- |
| `docker-compose.yml`  | Service orchestration      |
| `nginx.conf.template` | Nginx config with logging  |
| `.env`                | Configuration (not in git) |
| `.env.example`        | Template for .env          |
| `watcher/watcher.py`  | Alert logic                |
| `RUNBOOK.md`          | Operational procedures     |
| `README.md`           | Full documentation         |

## Docker Commands

```bash
# Start
docker-compose up -d

# Stop
docker-compose down

# Stop and remove volumes
docker-compose down -v

# Rebuild
docker-compose up -d --build

# View running containers
docker-compose ps

# View all logs
docker-compose logs

# Execute command in container
docker-compose exec <service> <command>

# Restart single service
docker-compose restart <service>
```

## Test Scripts

```bash
# Make executable
chmod +x test-failover.sh test-monitoring.sh

# Run Stage 2 tests (failover)
./test-failover.sh

# Run Stage 3 tests (monitoring)
./test-monitoring.sh
```

## Important URLs

- **Slack Webhooks**: https://api.slack.com/messaging/webhooks
- **Nginx Docs**: http://nginx.org/en/docs/
- **Docker Compose Docs**: https://docs.docker.com/compose/

## Emergency Procedures

### Complete Reset

```bash
# Nuclear option - reset everything
docker-compose down -v --rmi all
cp .env.example .env
# Edit .env with your settings
docker-compose up -d
```

### Quick Rollback

```bash
# Switch to other pool immediately
sed -i 's/ACTIVE_POOL=green/ACTIVE_POOL=blue/' .env
docker-compose restart nginx
```

### Stop All Chaos

```bash
# Ensure all chaos is stopped
for port in 8081 8082; do
  curl -X POST http://localhost:$port/chaos/stop
done
```

## Health Checks

```bash
# Check all services
docker-compose ps

# Test each endpoint
curl http://localhost:8080/healthz     # Nginx
curl http://localhost:8081/healthz     # Blue
curl http://localhost:8082/healthz     # Green

# Verify pool routing
curl -I http://localhost:8080/version | grep X-App-Pool
```

## Resource Usage

Typical resource consumption:

- **Nginx**: ~5MB RAM, <1% CPU
- **Blue App**: ~50-100MB RAM, <5% CPU
- **Green App**: ~50-100MB RAM, <5% CPU
- **Alert Watcher**: ~50MB RAM, <5% CPU

**Total**: ~200-300MB RAM, <20% CPU

## Configuration Tuning

### Reduce Alert Frequency

```bash
# Increase cooldown to 10 minutes
ALERT_COOLDOWN_SEC=600
```

### More Sensitive Error Detection

```bash
# Lower threshold to 1%
ERROR_RATE_THRESHOLD=1
```

### Larger Analysis Window

```bash
# Analyze last 500 requests
WINDOW_SIZE=500
```

## Support

| Issue Type   | Resource                           |
| ------------ | ---------------------------------- |
| Setup        | [SETUP.md](./SETUP.md)             |
| Operations   | [RUNBOOK.md](./RUNBOOK.md)         |
| Architecture | [DECISION.md](./DECISION.md)       |
| Screenshots  | [SCREENSHOTS.md](./SCREENSHOTS.md) |
| General      | [README.md](./README.md)           |

---

**Print this page for quick reference during operations!**

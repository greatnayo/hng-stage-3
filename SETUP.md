# Quick Setup Guide - Blue/Green Deployment with Monitoring

## Prerequisites Checklist

- [ ] Docker Engine 20.10+ installed
- [ ] Docker Compose 2.0+ installed
- [ ] Git installed
- [ ] Slack workspace access (for alerts)
- [ ] Pre-built Node.js app images available

## Step-by-Step Setup

### 1. Clone Repository

```bash
git clone <your-repo-url>
cd <repo-directory>
```

### 2. Create Slack Webhook

1. Go to https://api.slack.com/messaging/webhooks
2. Click "Create New App"
3. Choose "From scratch"
4. Name your app (e.g., "Blue/Green Alerts")
5. Select your workspace
6. Click "Incoming Webhooks"
7. Activate incoming webhooks
8. Click "Add New Webhook to Workspace"
9. Select a channel (e.g., #alerts or #deployments)
10. Copy the webhook URL

### 3. Configure Environment

```bash
# Copy the example
cp .env.example .env

# Edit with your settings
nano .env
```

**Required changes in .env:**

```bash
# Update these with your actual values
BLUE_IMAGE=your-registry/nodejs-app:blue
GREEN_IMAGE=your-registry/nodejs-app:green
SLACK_WEBHOOK_URL=https://hooks.slack.com/services/YOUR/WEBHOOK/URL
```

**Optional tuning:**

```bash
# Alert thresholds (defaults are fine for most cases)
ERROR_RATE_THRESHOLD=2         # 2% error rate triggers alert
WINDOW_SIZE=200                # Last 200 requests
ALERT_COOLDOWN_SEC=300         # 5 minutes between duplicate alerts
```

### 4. Build and Start Services

```bash
# Build the watcher container
docker-compose build

# Start all services
docker-compose up -d

# Verify all containers are running
docker-compose ps
```

Expected output:

```
NAME                COMMAND                  SERVICE          STATUS
nginx_proxy         "/docker-entrypoint.…"   nginx            Up
app_blue            "node server.js"         app_blue         Up (healthy)
app_green           "node server.js"         app_green        Up (healthy)
alert_watcher       "python -u watcher.py"   alert_watcher    Up
```

### 5. Verify Setup

```bash
# Check if services are responding
curl http://localhost:8080/version

# Expected: {"pool":"blue","release":"v1.0.0-blue",...}

# Check logs
docker-compose logs alert_watcher
```

You should see:

```
[INFO] Starting Nginx Alert Watcher
[INFO] Active Pool: blue
[INFO] Monitoring log file: /var/log/nginx/access.log
```

### 6. Test Slack Integration

```bash
# Manually test your webhook
curl -X POST YOUR_WEBHOOK_URL \
  -H 'Content-Type: application/json' \
  -d '{"text":"Test: Blue/Green deployment is ready! ✅"}'
```

Check your Slack channel - you should see the test message.

### 7. Run Tests

```bash
# Make test scripts executable
chmod +x test-failover.sh test-monitoring.sh

# Run basic tests (Stage 2)
./test-failover.sh

# Run monitoring tests (Stage 3)
./test-monitoring.sh
```

## Verification Checklist

After setup, verify:

- [ ] All 4 containers running (`docker-compose ps`)
- [ ] Nginx responding on port 8080 (`curl http://localhost:8080/version`)
- [ ] Blue app direct access works (`curl http://localhost:8081/version`)
- [ ] Green app direct access works (`curl http://localhost:8082/version`)
- [ ] Logs show pool information (`docker-compose logs nginx | grep pool=`)
- [ ] Watcher is monitoring logs (`docker-compose logs alert_watcher`)
- [ ] Slack webhook works (test message received)

## Quick Test: Trigger a Failover Alert

```bash
# 1. Induce chaos on Blue
curl -X POST http://localhost:8081/chaos/start?mode=error

# 2. Generate traffic to trigger failover
for i in {1..20}; do curl -s http://localhost:8080/version > /dev/null; sleep 0.5; done

# 3. Check Slack - you should see: 🔄 Failover Detected: BLUE → GREEN

# 4. Stop chaos
curl -X POST http://localhost:8081/chaos/stop
```

## Troubleshooting

### Issue: Container won't start

```bash
# Check logs for errors
docker-compose logs <service-name>

# Common fixes:
docker-compose down
docker-compose up -d
```

### Issue: No Slack alerts

```bash
# Verify webhook URL is set
docker-compose exec alert_watcher env | grep SLACK

# Check watcher logs for errors
docker-compose logs alert_watcher

# Test webhook manually (see step 6)
```

### Issue: Watcher can't read logs

```bash
# Check log volume
docker volume ls | grep logs

# Verify permissions
docker-compose exec alert_watcher ls -la /var/log/nginx/

# Restart services
docker-compose restart nginx alert_watcher
```

### Issue: Port conflicts

```bash
# Check what's using ports 80, 8080, 8081, 8082
sudo lsof -i :80
sudo lsof -i :8080

# Stop conflicting services or change ports in docker-compose.yml
```

## Daily Operations

### View Real-Time Alerts

```bash
docker-compose logs -f alert_watcher
```

### Check Error Rates

```bash
docker-compose logs alert_watcher | grep "Error Rate"
```

### Switch Active Pool

```bash
# Edit .env
sed -i 's/ACTIVE_POOL=blue/ACTIVE_POOL=green/' .env

# Restart Nginx
docker-compose restart nginx
```

### Enable Maintenance Mode

```bash
# Edit .env
sed -i 's/MAINTENANCE_MODE=false/MAINTENANCE_MODE=true/' .env

# Restart watcher
docker-compose restart alert_watcher
```

### View Nginx Access Logs

```bash
docker-compose exec nginx tail -f /var/log/nginx/access.log
```

## Cleanup

```bash
# Stop all services
docker-compose down

# Remove volumes and networks
docker-compose down -v

# Remove everything including images
docker-compose down -v --rmi all
```

## Next Steps

1. **Read the Runbook**: See [RUNBOOK.md](./RUNBOOK.md) for operational procedures
2. **Review Decisions**: Check [DECISION.md](./DECISION.md) for architecture details
3. **Customize Alerts**: Tune thresholds in `.env` to match your needs
4. **Set Up CI/CD**: See README.md for CI integration examples
5. **Monitor Production**: Keep Slack channel open for alerts

## Support

- **Architecture Questions**: See DECISION.md
- **Operational Issues**: See RUNBOOK.md
- **Test Failures**: See test-failover.sh and test-monitoring.sh
- **General Info**: See README.md

---

**Setup Time**: ~15 minutes  
**Difficulty**: Beginner-Intermediate  
**Production Ready**: Yes (with SSL/TLS additions)

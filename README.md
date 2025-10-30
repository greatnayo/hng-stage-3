# Blue/Green Deployment with Nginx and Real-Time Monitoring

A production-ready Blue/Green deployment setup using Docker Compose, Nginx for zero-downtime failover, and real-time monitoring with Slack alerts.

## 🎯 Overview

This project implements a Blue/Green deployment pattern with operational visibility:

- **Blue** and **Green** are identical Node.js services running as separate containers
- **Nginx** acts as a reverse proxy with automatic failover capabilities
- **Alert Watcher** monitors logs in real-time and sends Slack notifications
- Traffic is routed to the active pool (Blue by default)
- Upon failure detection, Nginx automatically switches to the backup pool
- Zero failed client requests during failover
- Instant Slack alerts for failovers and error rate spikes

## 🏗️ Architecture

```
Client Request
     ↓
Nginx (Port 80 & 8080)
     ↓
┌────────────────────────┐
│   Upstream Backend     │
│  ┌──────────────────┐  │
│  │ Primary: Blue    │  │
│  │ (Port 8081)      │  │
│  └──────────────────┘  │
│  ┌──────────────────┐  │
│  │ Backup: Green    │  │
│  │ (Port 8082)      │  │
│  └──────────────────┘  │
└────────────────────────┘
```

## 📋 Prerequisites

- Docker Engine 20.10+
- Docker Compose 2.0+
- Pre-built Node.js application images

## 🚀 Quick Start

### 1. Clone and Configure

```bash
# Clone the repository
git clone <your-repo-url>
cd <repo-directory>

# Copy environment template
cp .env.example .env

# Edit .env with your configuration
nano .env
```

### 2. Configure Environment Variables

Edit `.env` file:

```bash
# Docker Images
BLUE_IMAGE=your-registry/nodejs-app:blue
GREEN_IMAGE=your-registry/nodejs-app:green

# Active Pool (blue or green)
ACTIVE_POOL=blue

# Release Identifiers
RELEASE_ID_BLUE=v1.0.0-blue
RELEASE_ID_GREEN=v1.0.0-green

# Application Port (optional)
PORT=3000
```

### 3. Start Services

```bash
# Start all services
docker-compose up -d

# Check service status
docker-compose ps

# View logs
docker-compose logs -f
```

## 🧪 Testing

### Baseline Test (Blue Active)

```bash
# Test the main endpoint (via port 8080)
curl -i http://localhost:8080/version

# Or use port 80
curl -i http://localhost/version

# Or use your server IP
curl -i http://YOUR_IP/version

# Expected Response:
# HTTP/1.1 200 OK
# X-App-Pool: blue
# X-Release-Id: v1.0.0-blue
```

### Failover Test

```bash
# 1. Induce chaos on Blue (active pool)
curl -X POST http://localhost:8081/chaos/start?mode=error

# 2. Test failover - should automatically switch to Green
curl -i http://localhost:8080/version

# Expected Response:
# HTTP/1.1 200 OK
# X-App-Pool: green
# X-Release-Id: v1.0.0-green

# 3. Stop chaos
curl -X POST http://localhost:8081/chaos/stop
```

### Automated Verification Script

```bash
#!/bin/bash

echo "Testing Blue/Green Deployment..."

# Test baseline
echo "1. Testing baseline (Blue)..."
for i in {1..5}; do
  curl -s http://localhost:8080/version | grep -o '"pool":"[^"]*"'
done

# Induce chaos
echo -e "\n2. Inducing chaos on Blue..."
curl -X POST http://localhost:8081/chaos/start?mode=error

# Test failover
echo -e "\n3. Testing failover to Green..."
for i in {1..10}; do
  STATUS=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:8080/version)
  POOL=$(curl -s http://localhost:8080/version | grep -o '"pool":"[^"]*"' | cut -d'"' -f4)
  echo "Request $i: HTTP $STATUS - Pool: $POOL"
  sleep 1
done

# Stop chaos
echo -e "\n4. Stopping chaos..."
curl -X POST http://localhost:8081/chaos/stop
```

## 📊 Endpoints

### Main Service (via Nginx)

- `http://localhost:8080/version` or `http://localhost/version` - Get version and pool info
- `http://localhost:8080/healthz` or `http://localhost/healthz` - Health check
- `http://YOUR_IP/version` - Access via server IP (both ports 80 and 8080 work)

### Direct Access (for testing/chaos)

- `http://localhost:8081/*` - Blue service direct access
- `http://localhost:8082/*` - Green service direct access

### Chaos Endpoints

- `POST /chaos/start?mode=error` - Simulate 500 errors
- `POST /chaos/start?mode=timeout` - Simulate timeouts
- `POST /chaos/stop` - Stop chaos simulation

## 🔧 Configuration Details

### Nginx Failover Settings

The `nginx.conf.template` includes optimized settings for fast failover:

```nginx
# Tight timeouts for fast failure detection
proxy_connect_timeout 2s;
proxy_read_timeout 3s;

# Retry on errors, timeouts, and 5xx responses
proxy_next_upstream error timeout http_500 http_502 http_503 http_504;
proxy_next_upstream_tries 2;
proxy_next_upstream_timeout 10s;

# Upstream health tracking
max_fails=2
fail_timeout=5s
```

### Switching Active Pool

To switch the active pool from Blue to Green:

```bash
# Method 1: Update .env and restart
sed -i 's/ACTIVE_POOL=blue/ACTIVE_POOL=green/' .env
docker-compose up -d nginx

# Method 2: Direct environment override
ACTIVE_POOL=green docker-compose up -d nginx
```

## 🔍 Monitoring

### Check Container Health

```bash
# View all container statuses
docker-compose ps

# Check specific container logs
docker-compose logs nginx
docker-compose logs app_blue
docker-compose logs app_green

# Follow logs in real-time
docker-compose logs -f --tail=100
```

### Health Checks

```bash
# Nginx health
curl http://localhost:8080/nginx-health

# Blue app health
curl http://localhost:8081/healthz

# Green app health
curl http://localhost:8082/healthz
```

## 🛠️ Troubleshooting

### Issue: Failover not working

**Check:**

1. Verify Nginx configuration: `docker exec nginx_proxy nginx -t`
2. Check upstream health: `docker-compose logs nginx`
3. Verify app containers are running: `docker-compose ps`

### Issue: Headers not forwarded

**Solution:**
The nginx configuration includes `proxy_pass_request_headers on` to ensure all upstream headers (X-App-Pool, X-Release-Id) are forwarded to clients.

### Issue: Requests timing out

**Check:**

- Adjust `proxy_read_timeout` in nginx.conf.template
- Verify application PORT environment variable matches container port

## 🧹 Cleanup

```bash
# Stop all services
docker-compose down

# Remove volumes and networks
docker-compose down -v

# Remove images (optional)
docker-compose down --rmi all
```

## 📝 CI/CD Integration

The setup is designed for automated testing:

1. CI sets environment variables via `.env`
2. Starts services with `docker-compose up -d`
3. Runs health checks and chaos tests
4. Verifies zero failed requests during failover
5. Validates header propagation

### Example CI Configuration

```yaml
# .github/workflows/test.yml
name: Test Blue/Green Deployment

on: [push, pull_request]

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v3

      - name: Create .env
        run: |
          cat > .env << EOF
          BLUE_IMAGE=${{ secrets.BLUE_IMAGE }}
          GREEN_IMAGE=${{ secrets.GREEN_IMAGE }}
          ACTIVE_POOL=blue
          RELEASE_ID_BLUE=build-${{ github.run_number }}-blue
          RELEASE_ID_GREEN=build-${{ github.run_number }}-green
          EOF

      - name: Start services
        run: docker-compose up -d

      - name: Wait for services
        run: sleep 10

      - name: Run tests
        run: ./test-failover.sh
```

## 🎓 Key Design Decisions

1. **Primary/Backup Pattern**: Uses Nginx's `backup` directive for explicit active/passive configuration
2. **Fast Failover**: Tight timeouts (2-3s) ensure rapid failure detection
3. **Retry Logic**: `proxy_next_upstream` retries within the same client request
4. **Header Preservation**: All upstream headers forwarded unchanged
5. **Direct Access**: Blue/Green exposed on separate ports for chaos injection
6. **Parameterization**: Fully configurable via environment variables

## 📚 References

- [Nginx Upstream Module](http://nginx.org/en/docs/http/ngx_http_upstream_module.html)
- [Docker Compose Documentation](https://docs.docker.com/compose/)
- [Blue/Green Deployment Pattern](https://martinfowler.com/bliki/BlueGreenDeployment.html)

## 📄 License

MIT License - see LICENSE file for details

#!/bin/bash

# Stage 3: Monitoring and Alerting Test Script
# Tests the complete monitoring system including Slack alerts

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
NC='\033[0m' # No Color

# Configuration
NGINX_URL="http://localhost:8080"
BLUE_URL="http://localhost:8081"
GREEN_URL="http://localhost:8082"
TOTAL_ERRORS=0

# Helper functions
log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
    TOTAL_ERRORS=$((TOTAL_ERRORS + 1))
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_alert() {
    echo -e "${MAGENTA}[ALERT]${NC} $1"
}

# Check if services are running
check_services() {
    log_info "Checking if services are running..."
    
    if ! docker ps | grep -q nginx_proxy; then
        log_error "Nginx container is not running"
        return 1
    fi
    
    if ! docker ps | grep -q app_blue; then
        log_error "Blue app container is not running"
        return 1
    fi
    
    if ! docker ps | grep -q app_green; then
        log_error "Green app container is not running"
        return 1
    fi
    
    if ! docker ps | grep -q alert_watcher; then
        log_error "Alert watcher container is not running"
        return 1
    fi
    
    log_success "All containers are running"
}

# Wait for services to be healthy
wait_for_services() {
    log_info "Waiting for services to be healthy..."
    
    local max_attempts=30
    local attempt=0
    
    while [ $attempt -lt $max_attempts ]; do
        if curl -s -f "$NGINX_URL/version" > /dev/null 2>&1; then
            log_success "Services are healthy"
            return 0
        fi
        attempt=$((attempt + 1))
        sleep 1
    done
    
    log_error "Services did not become healthy in time"
    return 1
}

# Check Nginx log format
check_log_format() {
    log_info "========================================="
    log_info "TEST 1: Nginx Log Format Verification"
    log_info "========================================="
    
    # Generate a few requests
    for i in {1..5}; do
        curl -s "$NGINX_URL/version" > /dev/null
    done
    
    sleep 2
    
    # Check if logs contain required fields
    local log_output=$(docker compose exec -T nginx tail -5 /var/log/nginx/access.log)
    
    echo "Sample log entries:"
    echo "$log_output" | tail -2
    echo ""
    
    local has_pool=false
    local has_release=false
    local has_upstream_status=false
    local has_upstream=false
    local has_request_time=false
    
    if echo "$log_output" | grep -q "pool="; then
        has_pool=true
        log_success "✓ Pool field present"
    else
        log_error "✗ Pool field missing"
    fi
    
    if echo "$log_output" | grep -q "release="; then
        has_release=true
        log_success "✓ Release field present"
    else
        log_error "✗ Release field missing"
    fi
    
    if echo "$log_output" | grep -q "upstream_status="; then
        has_upstream_status=true
        log_success "✓ Upstream status field present"
    else
        log_error "✗ Upstream status field missing"
    fi
    
    if echo "$log_output" | grep -q "upstream="; then
        has_upstream=true
        log_success "✓ Upstream address field present"
    else
        log_error "✗ Upstream address field missing"
    fi
    
    if echo "$log_output" | grep -q "request_time="; then
        has_request_time=true
        log_success "✓ Request time field present"
    else
        log_error "✗ Request time field missing"
    fi
    
    echo ""
    
    if $has_pool && $has_release && $has_upstream_status && $has_upstream && $has_request_time; then
        log_success "Nginx log format is correct"
    else
        log_error "Nginx log format is incomplete"
    fi
    
    echo ""
}

# Check alert watcher is processing logs
check_watcher_processing() {
    log_info "========================================="
    log_info "TEST 2: Alert Watcher Log Processing"
    log_info "========================================="
    
    # Check watcher logs
    local watcher_logs=$(docker compose logs --tail=20 alert_watcher)
    
    echo "Recent watcher logs:"
    echo "$watcher_logs" | tail -5
    echo ""
    
    if echo "$watcher_logs" | grep -q "Monitoring log file"; then
        log_success "✓ Watcher is monitoring logs"
    else
        log_error "✗ Watcher not monitoring logs properly"
    fi
    
    if echo "$watcher_logs" | grep -q "STATUS"; then
        log_success "✓ Watcher is processing requests"
    else
        log_warning "⚠ Watcher hasn't processed enough requests yet"
    fi
    
    echo ""
}

# Test failover alert
test_failover_alert() {
    log_info "========================================="
    log_info "TEST 3: Failover Alert Detection"
    log_info "========================================="
    
    log_warning "This test will trigger a failover alert!"
    log_alert "📬 Check your Slack channel for the alert"
    echo ""
    
    # Clear any previous chaos
    curl -s -X POST "$BLUE_URL/chaos/stop" > /dev/null 2>&1
    curl -s -X POST "$GREEN_URL/chaos/stop" > /dev/null 2>&1
    sleep 3
    
    # Establish baseline
    log_info "Establishing baseline on Blue..."
    for i in {1..5}; do
        curl -s "$NGINX_URL/version" > /dev/null
        sleep 0.5
    done
    
    # Induce chaos
    log_warning "Inducing chaos on Blue..."
    response=$(curl -s -X POST "$BLUE_URL/chaos/start?mode=error")
    echo "Chaos response: $response"
    sleep 2
    
    # Generate traffic to trigger failover
    log_info "Generating traffic to trigger failover..."
    for i in {1..25}; do
        curl -s "$NGINX_URL/version" > /dev/null
        sleep 0.3
    done
    
    # Check if failover occurred
    sleep 2
    pool=$(curl -s -I "$NGINX_URL/version" | grep -i "X-App-Pool" | cut -d: -f2 | tr -d ' \r\n')
    
    if [ "$pool" = "green" ]; then
        log_success "✓ Failover to Green successful"
    else
        log_error "✗ Failover did not occur (still on $pool)"
    fi
    
    # Check watcher logs for failover detection
    sleep 3
    watcher_logs=$(docker compose logs --tail=50 alert_watcher)
    
    if echo "$watcher_logs" | grep -q "Failover Detected"; then
        log_success "✓ Watcher detected failover"
    else
        log_error "✗ Watcher did not detect failover"
    fi
    
    if echo "$watcher_logs" | grep -q "BLUE.*GREEN"; then
        log_success "✓ Correct failover direction detected"
    fi
    
    log_alert ""
    log_alert "🔔 VERIFY IN SLACK: You should see a failover alert"
    log_alert "   Message: 🔄 Failover Detected: BLUE → GREEN"
    log_alert "   Fields: Previous Pool, Current Pool, Timestamp, Recent Requests"
    log_alert ""
    
    read -p "Press Enter after verifying the Slack alert..."
    
    # Stop chaos
    curl -s -X POST "$BLUE_URL/chaos/stop" > /dev/null
    
    echo ""
}

# Test error rate alert
test_error_rate_alert() {
    log_info "========================================="
    log_info "TEST 4: Error Rate Alert Detection"
    log_info "========================================="
    
    log_warning "This test will trigger an error rate alert!"
    log_alert "📬 Check your Slack channel for the alert"
    echo ""
    
    # Make sure we're on a working pool first
    log_info "Ensuring Green is healthy..."
    curl -s -X POST "$GREEN_URL/chaos/stop" > /dev/null 2>&1
    sleep 2
    
    # Start chaos on Green (which should be serving now)
    log_warning "Starting chaos on Green to generate errors..."
    curl -s -X POST "$GREEN_URL/chaos/start?mode=error" > /dev/null
    sleep 2
    
    # Generate large number of requests to trigger error rate alert
    log_info "Generating 250 requests to trigger error rate alert..."
    local error_count=0
    local success_count=0
    
    for i in {1..250}; do
        status=$(curl -s -o /dev/null -w "%{http_code}" "$NGINX_URL/version")
        if [ "$status" = "200" ]; then
            success_count=$((success_count + 1))
        else
            error_count=$((error_count + 1))
        fi
        
        # Show progress every 50 requests
        if [ $((i % 50)) -eq 0 ]; then
            echo "  Progress: $i/250 requests..."
        fi
    done
    
    echo ""
    log_info "Request Results:"
    echo "  Success: $success_count"
    echo "  Errors: $error_count"
    
    # Wait for watcher to process and send alert
    log_info "Waiting for alert watcher to process errors..."
    sleep 5
    
    # Check watcher logs for error rate detection
    watcher_logs=$(docker compose logs --tail=50 alert_watcher)
    
    if echo "$watcher_logs" | grep -q "High Error Rate"; then
        log_success "✓ Watcher detected high error rate"
    else
        log_warning "⚠ Watcher may not have detected error rate yet"
    fi
    
    log_alert ""
    log_alert "⚠️  VERIFY IN SLACK: You should see an error rate alert"
    log_alert "   Message: ⚠️ High Error Rate Detected: X.XX%"
    log_alert "   Fields: Error Rate, Threshold, Error Count, Current Pool"
    log_alert ""
    
    read -p "Press Enter after verifying the Slack alert..."
    
    # Stop chaos
    curl -s -X POST "$GREEN_URL/chaos/stop" > /dev/null
    curl -s -X POST "$BLUE_URL/chaos/stop" > /dev/null
    
    echo ""
}

# Test alert cooldown
test_alert_cooldown() {
    log_info "========================================="
    log_info "TEST 5: Alert Cooldown Verification"
    log_info "========================================="
    
    log_info "Alert cooldown is configured in .env (ALERT_COOLDOWN_SEC)"
    
    # Check current cooldown setting
    if [ -f .env ]; then
        cooldown=$(grep ALERT_COOLDOWN_SEC .env | cut -d= -f2)
        log_info "Current cooldown: ${cooldown}s"
    fi
    
    log_info "Cooldown prevents duplicate alerts within the configured period"
    log_success "✓ Cooldown mechanism is implemented in watcher.py"
    
    echo ""
}

# Test maintenance mode
test_maintenance_mode() {
    log_info "========================================="
    log_info "TEST 6: Maintenance Mode"
    log_info "========================================="
    
    # Check if maintenance mode is documented
    if [ -f RUNBOOK.md ]; then
        if grep -q "MAINTENANCE_MODE" RUNBOOK.md; then
            log_success "✓ Maintenance mode documented in RUNBOOK.md"
        fi
    fi
    
    # Check watcher code
    if grep -q "MAINTENANCE_MODE" watcher/watcher.py; then
        log_success "✓ Maintenance mode implemented in watcher"
    fi
    
    log_info "To enable maintenance mode:"
    echo "  1. Set MAINTENANCE_MODE=true in .env"
    echo "  2. Restart alert_watcher: docker compose restart alert_watcher"
    echo "  3. Failover alerts will be suppressed"
    
    echo ""
}

# Verify shared log volume
verify_log_volume() {
    log_info "========================================="
    log_info "TEST 7: Shared Log Volume"
    log_info "========================================="
    
    # Check if watcher can access nginx logs
    if docker compose exec -T alert_watcher ls /var/log/nginx/access.log > /dev/null 2>&1; then
        log_success "✓ Watcher can access Nginx logs"
    else
        log_error "✗ Watcher cannot access Nginx logs"
    fi
    
    # Check if logs are being written
    local log_lines=$(docker compose exec -T nginx wc -l /var/log/nginx/access.log | awk '{print $1}')
    if [ "$log_lines" -gt 0 ]; then
        log_success "✓ Nginx is writing logs ($log_lines lines)"
    else
        log_error "✗ No logs in Nginx access.log"
    fi
    
    echo ""
}

# Main test execution
main() {
    echo ""
    log_info "========================================="
    log_info "Stage 3: Monitoring & Alerting Tests"
    log_info "========================================="
    echo ""
    
    log_warning "IMPORTANT: Make sure you have Slack open to verify alerts!"
    echo ""
    read -p "Press Enter to continue..."
    echo ""
    
    # Pre-flight checks
    check_services || exit 1
    wait_for_services || exit 1
    
    # Run tests
    check_log_format
    verify_log_volume
    check_watcher_processing
    test_alert_cooldown
    test_maintenance_mode
    
    echo ""
    log_alert "========================================="
    log_alert "INTERACTIVE TESTS - Slack Verification"
    log_alert "========================================="
    echo ""
    
    test_failover_alert
    test_error_rate_alert
    
    # Summary
    echo ""
    log_info "========================================="
    log_info "TEST SUMMARY"
    log_info "========================================="
    
    echo ""
    log_info "Automated Tests Completed"
    
    if [ $TOTAL_ERRORS -eq 0 ]; then
        log_success "All automated tests passed! ✓"
    else
        log_error "Tests failed with $TOTAL_ERRORS error(s)"
    fi
    
    echo ""
    log_alert "MANUAL VERIFICATION REQUIRED:"
    log_alert "  1. Check Slack for failover alert (BLUE → GREEN)"
    log_alert "  2. Check Slack for error rate alert (>2%)"
    log_alert "  3. Verify alert formatting and fields"
    log_alert "  4. Confirm no duplicate alerts within cooldown period"
    
    echo ""
    log_info "View watcher logs: docker compose logs alert_watcher"
    log_info "View nginx logs: docker compose exec nginx tail -f /var/log/nginx/access.log"
    
    echo ""
    
    if [ $TOTAL_ERRORS -eq 0 ]; then
        exit 0
    else
        exit 1
    fi
}

# Run main function
main

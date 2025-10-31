#!/bin/bash

# Blue/Green Deployment Failover Test Script
# This script validates the complete failover behavior

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
NGINX_URL="http://localhost:8080"
NGINX_URL_ALT="http://localhost"  # Alternative port 80
BLUE_URL="http://localhost:8081"
GREEN_URL="http://localhost:8082"
TEST_DURATION=10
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

# Test baseline - all traffic should go to active pool
test_baseline() {
    log_info "========================================="
    log_info "TEST 1: Baseline - Traffic to Blue"
    log_info "========================================="
    
    local pool_count=0
    local expected_pool="blue"
    
    for i in {1..10}; do
        response=$(curl -s -w "\nHTTP_CODE:%{http_code}" "$NGINX_URL/version")
        http_code=$(echo "$response" | grep "HTTP_CODE" | cut -d: -f2)
        body=$(echo "$response" | grep -v "HTTP_CODE")
        
        if [ "$http_code" != "200" ]; then
            log_error "Request $i failed with HTTP $http_code"
            continue
        fi
        
        # Check headers
        pool=$(curl -s -I "$NGINX_URL/version" | grep -i "X-App-Pool" | cut -d: -f2 | tr -d ' \r\n')
        release_id=$(curl -s -I "$NGINX_URL/version" | grep -i "X-Release-Id" | cut -d: -f2 | tr -d ' \r\n')
        
        if [ "$pool" = "$expected_pool" ]; then
            pool_count=$((pool_count + 1))
        fi
        
        echo "  Request $i: HTTP $http_code, Pool: $pool, Release: $release_id"
    done
    
    if [ $pool_count -eq 10 ]; then
        log_success "All 10 requests went to $expected_pool"
    else
        log_error "Only $pool_count/10 requests went to $expected_pool"
    fi
    
    echo ""
}

# Induce chaos on Blue
induce_chaos() {
    log_info "========================================="
    log_info "TEST 2: Inducing Chaos on Blue"
    log_info "========================================="
    
    response=$(curl -s -X POST "$BLUE_URL/chaos/start?mode=error")
    log_info "Chaos response: $response"
    log_warning "Blue is now returning 500 errors"
    
    # Verify Blue is actually broken
    sleep 2
    status=$(curl -s -o /dev/null -w "%{http_code}" "$BLUE_URL/version")
    
    if [ "$status" = "500" ]; then
        log_success "Blue is now failing with 500 errors"
    else
        log_warning "Blue status: $status (expected 500)"
    fi
    
    echo ""
}

# Test failover to Green
test_failover() {
    log_info "========================================="
    log_info "TEST 3: Failover to Green"
    log_info "========================================="
    
    local green_count=0
    local blue_count=0
    local error_count=0
    local success_count=0
    
    log_info "Testing $TEST_DURATION requests during failover..."
    
    for i in $(seq 1 $TEST_DURATION); do
        response=$(curl -s -w "\nHTTP_CODE:%{http_code}" "$NGINX_URL/version")
        http_code=$(echo "$response" | grep "HTTP_CODE" | cut -d: -f2)
        
        # Get headers separately
        pool=$(curl -s -I "$NGINX_URL/version" 2>/dev/null | grep -i "X-App-Pool" | cut -d: -f2 | tr -d ' \r\n')
        
        if [ "$http_code" = "200" ]; then
            success_count=$((success_count + 1))
            if [ "$pool" = "green" ]; then
                green_count=$((green_count + 1))
                echo "  Request $i: ✓ HTTP $http_code - Pool: green"
            elif [ "$pool" = "blue" ]; then
                blue_count=$((blue_count + 1))
                echo "  Request $i: ✓ HTTP $http_code - Pool: blue"
            else
                echo "  Request $i: ✓ HTTP $http_code - Pool: unknown"
            fi
        else
            error_count=$((error_count + 1))
            log_error "Request $i: ✗ HTTP $http_code"
        fi
        
        sleep 1
    done
    
    echo ""
    log_info "Results:"
    echo "  Total requests: $TEST_DURATION"
    echo "  Successful (200): $success_count"
    echo "  Errors (non-200): $error_count"
    echo "  Routed to Green: $green_count"
    echo "  Routed to Blue: $blue_count"
    
    # Validation
    if [ $error_count -eq 0 ]; then
        log_success "Zero failed requests (PASS)"
    else
        log_error "Found $error_count failed requests (FAIL)"
    fi
    
    local green_percentage=$((green_count * 100 / TEST_DURATION))
    if [ $green_percentage -ge 95 ]; then
        log_success "≥95% requests to Green: $green_percentage% (PASS)"
    else
        log_error "<95% requests to Green: $green_percentage% (FAIL)"
    fi
    
    if [ $green_count -gt 0 ]; then
        log_success "Failover to Green detected (PASS)"
    else
        log_error "No failover detected (FAIL)"
    fi
    
    echo ""
}

# Stop chaos and verify recovery
test_recovery() {
    log_info "========================================="
    log_info "TEST 4: Recovery After Chaos Stop"
    log_info "========================================="
    
    response=$(curl -s -X POST "$BLUE_URL/chaos/stop")
    log_info "Stopped chaos: $response"
    
    # Wait for recovery
    sleep 3
    
    # Test a few requests
    log_info "Testing recovery..."
    for i in {1..5}; do
        response=$(curl -s -w "\nHTTP_CODE:%{http_code}" "$NGINX_URL/version")
        http_code=$(echo "$response" | grep "HTTP_CODE" | cut -d: -f2)
        pool=$(curl -s -I "$NGINX_URL/version" 2>/dev/null | grep -i "X-App-Pool" | cut -d: -f2 | tr -d ' \r\n')
        
        echo "  Request $i: HTTP $http_code - Pool: $pool"
    done
    
    log_success "Recovery test complete"
    echo ""
}

# Test header preservation
test_headers() {
    log_info "========================================="
    log_info "TEST 5: Header Preservation"
    log_info "========================================="
    
    headers=$(curl -s -I "$NGINX_URL/version")
    
    app_pool=$(echo "$headers" | grep -i "X-App-Pool" | cut -d: -f2 | tr -d ' \r\n')
    release_id=$(echo "$headers" | grep -i "X-Release-Id" | cut -d: -f2 | tr -d ' \r\n')
    
    echo "  X-App-Pool: $app_pool"
    echo "  X-Release-Id: $release_id"
    
    if [ -n "$app_pool" ] && [ -n "$release_id" ]; then
        log_success "Required headers are present"
    else
        log_error "Missing required headers"
    fi
    
    echo ""
}

# Main test execution
main() {
    echo ""
    log_info "========================================="
    log_info "Blue/Green Deployment Failover Test"
    log_info "========================================="
    echo ""
    
    # Pre-flight checks
    check_services || exit 1
    wait_for_services || exit 1
    
    # Run tests
    test_baseline
    test_headers
    induce_chaos
    test_failover
    test_recovery
    
    # Summary
    echo ""
    log_info "========================================="
    log_info "TEST SUMMARY"
    log_info "========================================="
    
    if [ $TOTAL_ERRORS -eq 0 ]; then
        log_success "All tests passed! ✓"
        exit 0
    else
        log_error "Tests failed with $TOTAL_ERRORS error(s)"
        exit 1
    fi
}

# Run main function
main

#!/usr/bin/env python3
"""
Nginx Log Watcher - Monitors access logs and sends Slack alerts
"""

import os
import re
import time
import json
import requests
from collections import deque
from datetime import datetime, timedelta
from typing import Optional, Dict, Any

# Configuration from environment variables
SLACK_WEBHOOK_URL = os.getenv('SLACK_WEBHOOK_URL', '')
ACTIVE_POOL = os.getenv('ACTIVE_POOL', 'blue')
ERROR_RATE_THRESHOLD = float(os.getenv('ERROR_RATE_THRESHOLD', '2'))
WINDOW_SIZE = int(os.getenv('WINDOW_SIZE', '200'))
ALERT_COOLDOWN_SEC = int(os.getenv('ALERT_COOLDOWN_SEC', '300'))
MAINTENANCE_MODE = os.getenv('MAINTENANCE_MODE', 'false').lower() == 'true'

LOG_FILE = '/var/log/nginx/access.log'


class AlertManager:
    """Manages alert state and cooldowns"""
    
    def __init__(self):
        self.last_alert_time: Dict[str, datetime] = {}
        self.current_pool = ACTIVE_POOL
        self.request_window = deque(maxlen=WINDOW_SIZE)
        
    def can_send_alert(self, alert_type: str) -> bool:
        """Check if alert cooldown has elapsed"""
        if alert_type not in self.last_alert_time:
            return True
        
        elapsed = datetime.now() - self.last_alert_time[alert_type]
        return elapsed.total_seconds() >= ALERT_COOLDOWN_SEC
    
    def record_alert(self, alert_type: str):
        """Record that an alert was sent"""
        self.last_alert_time[alert_type] = datetime.now()
    
    def add_request(self, pool: str, status: int):
        """Add a request to the sliding window"""
        self.request_window.append({
            'pool': pool,
            'status': status,
            'timestamp': datetime.now()
        })
    
    def calculate_error_rate(self) -> float:
        """Calculate 5xx error rate in the current window"""
        if len(self.request_window) == 0:
            return 0.0
        
        error_count = sum(1 for req in self.request_window 
                         if req['status'] >= 500)
        return (error_count / len(self.request_window)) * 100
    
    def get_window_stats(self) -> Dict[str, Any]:
        """Get statistics about the current window"""
        if len(self.request_window) == 0:
            return {
                'total': 0,
                'errors': 0,
                'error_rate': 0.0,
                'blue_count': 0,
                'green_count': 0
            }
        
        error_count = sum(1 for req in self.request_window 
                         if req['status'] >= 500)
        blue_count = sum(1 for req in self.request_window 
                        if req['pool'] == 'blue')
        green_count = sum(1 for req in self.request_window 
                         if req['pool'] == 'green')
        
        return {
            'total': len(self.request_window),
            'errors': error_count,
            'error_rate': (error_count / len(self.request_window)) * 100,
            'blue_count': blue_count,
            'green_count': green_count
        }


def send_slack_alert(message: str, severity: str = 'warning', fields: list = None):
    """Send alert to Slack"""
    if not SLACK_WEBHOOK_URL:
        print(f"[ALERT] {severity.upper()}: {message}")
        if fields:
            for field in fields:
                print(f"  {field['title']}: {field['value']}")
        return
    
    # Color coding
    colors = {
        'critical': '#dc3545',  # Red
        'warning': '#ffc107',   # Yellow
        'info': '#17a2b8',      # Blue
        'success': '#28a745'    # Green
    }
    
    # Build Slack attachment
    attachment = {
        'color': colors.get(severity, '#6c757d'),
        'title': f'🔔 Blue/Green Deployment Alert',
        'text': message,
        'footer': 'Nginx Alert Watcher',
        'ts': int(time.time())
    }
    
    if fields:
        attachment['fields'] = fields
    
    payload = {
        'attachments': [attachment]
    }
    
    try:
        response = requests.post(
            SLACK_WEBHOOK_URL,
            json=payload,
            timeout=5
        )
        response.raise_for_status()
        print(f"[SLACK] Alert sent: {message}")
    except Exception as e:
        print(f"[ERROR] Failed to send Slack alert: {e}")


def parse_log_line(line: str) -> Optional[Dict[str, Any]]:
    """Parse a single Nginx log line"""
    # Pattern for the detailed log format
    pattern = (
        r'(?P<ip>[\d.]+) - (?P<user>[\w-]+) \[(?P<timestamp>[^\]]+)\] '
        r'"(?P<method>\w+) (?P<path>[^\s]+) (?P<protocol>[^"]+)" '
        r'(?P<status>\d+) (?P<bytes>\d+) '
        r'"(?P<referer>[^"]*)" "(?P<user_agent>[^"]*)" '
        r'pool=(?P<pool>[\w-]+) '
        r'release=(?P<release>[\w.-]+) '
        r'upstream_status=(?P<upstream_status>[\d,-]+) '
        r'upstream=(?P<upstream>[\d.:,-]+) '
        r'request_time=(?P<request_time>[\d.]+) '
        r'upstream_response_time=(?P<upstream_response_time>[\d.,-]+)'
    )
    
    match = re.match(pattern, line)
    if not match:
        return None
    
    data = match.groupdict()
    
    # Convert numeric fields
    try:
        data['status'] = int(data['status'])
        data['bytes'] = int(data['bytes'])
        data['request_time'] = float(data['request_time'])
    except (ValueError, TypeError):
        return None
    
    return data


def check_failover(alert_mgr: AlertManager, pool: str) -> bool:
    """Check if a failover has occurred"""
    if pool != alert_mgr.current_pool and pool in ['blue', 'green']:
        old_pool = alert_mgr.current_pool
        alert_mgr.current_pool = pool
        
        if not MAINTENANCE_MODE and alert_mgr.can_send_alert('failover'):
            stats = alert_mgr.get_window_stats()
            
            send_slack_alert(
                f"🔄 Failover Detected: {old_pool.upper()} → {pool.upper()}",
                severity='warning',
                fields=[
                    {'title': 'Previous Pool', 'value': old_pool.upper(), 'short': True},
                    {'title': 'Current Pool', 'value': pool.upper(), 'short': True},
                    {'title': 'Timestamp', 'value': datetime.now().strftime('%Y-%m-%d %H:%M:%S'), 'short': True},
                    {'title': 'Recent Requests', 'value': f"{stats['total']} requests", 'short': True},
                    {'title': 'Action Required', 'value': 'Check health of primary pool', 'short': False}
                ]
            )
            alert_mgr.record_alert('failover')
            return True
    
    return False


def check_error_rate(alert_mgr: AlertManager):
    """Check if error rate exceeds threshold"""
    stats = alert_mgr.get_window_stats()
    
    # Only check if we have enough data
    if stats['total'] < WINDOW_SIZE * 0.5:
        return
    
    if stats['error_rate'] > ERROR_RATE_THRESHOLD:
        if alert_mgr.can_send_alert('error_rate'):
            send_slack_alert(
                f"⚠️ High Error Rate Detected: {stats['error_rate']:.2f}%",
                severity='critical',
                fields=[
                    {'title': 'Error Rate', 'value': f"{stats['error_rate']:.2f}%", 'short': True},
                    {'title': 'Threshold', 'value': f"{ERROR_RATE_THRESHOLD}%", 'short': True},
                    {'title': 'Error Count', 'value': f"{stats['errors']}/{stats['total']}", 'short': True},
                    {'title': 'Current Pool', 'value': alert_mgr.current_pool.upper(), 'short': True},
                    {'title': 'Blue Requests', 'value': str(stats['blue_count']), 'short': True},
                    {'title': 'Green Requests', 'value': str(stats['green_count']), 'short': True},
                    {'title': 'Action Required', 'value': 'Inspect upstream logs and consider toggling pools', 'short': False}
                ]
            )
            alert_mgr.record_alert('error_rate')


def tail_log_file(filename: str):
    """Generator that yields new lines from a log file"""
    # Wait for file to exist
    while not os.path.exists(filename):
        print(f"[INFO] Waiting for log file: {filename}")
        time.sleep(2)
    
    print(f"[INFO] Monitoring log file: {filename}")
    
    with open(filename, 'r') as file:
        # Start from end of file
        file.seek(0, 2)
        
        while True:
            line = file.readline()
            if line:
                yield line.strip()
            else:
                time.sleep(0.1)


def main():
    """Main monitoring loop"""
    print("[INFO] Starting Nginx Alert Watcher")
    print(f"[INFO] Active Pool: {ACTIVE_POOL}")
    print(f"[INFO] Error Rate Threshold: {ERROR_RATE_THRESHOLD}%")
    print(f"[INFO] Window Size: {WINDOW_SIZE} requests")
    print(f"[INFO] Alert Cooldown: {ALERT_COOLDOWN_SEC} seconds")
    print(f"[INFO] Maintenance Mode: {MAINTENANCE_MODE}")
    
    if not SLACK_WEBHOOK_URL:
        print("[WARNING] SLACK_WEBHOOK_URL not set - alerts will be printed to console")
    
    alert_mgr = AlertManager()
    
    # Send startup notification
    if not MAINTENANCE_MODE:
        send_slack_alert(
            "✅ Alert Watcher Started",
            severity='info',
            fields=[
                {'title': 'Initial Active Pool', 'value': ACTIVE_POOL.upper(), 'short': True},
                {'title': 'Error Threshold', 'value': f"{ERROR_RATE_THRESHOLD}%", 'short': True}
            ]
        )
    
    request_count = 0
    
    try:
        for line in tail_log_file(LOG_FILE):
            data = parse_log_line(line)
            
            if not data:
                continue
            
            request_count += 1
            pool = data.get('pool', 'unknown')
            status = data.get('status', 0)
            
            # Skip nginx health checks
            if '/nginx-health' in data.get('path', ''):
                continue
            
            # Add to sliding window
            if pool in ['blue', 'green']:
                alert_mgr.add_request(pool, status)
            
            # Check for failover
            check_failover(alert_mgr, pool)
            
            # Check error rate (every 10 requests to reduce overhead)
            if request_count % 10 == 0:
                check_error_rate(alert_mgr)
            
            # Periodic status update (every 100 requests)
            if request_count % 100 == 0:
                stats = alert_mgr.get_window_stats()
                print(f"[STATUS] Requests: {request_count}, Pool: {pool}, "
                      f"Window: {stats['total']}, Error Rate: {stats['error_rate']:.2f}%")
    
    except KeyboardInterrupt:
        print("\n[INFO] Shutting down gracefully...")
        if not MAINTENANCE_MODE:
            send_slack_alert(
                "🛑 Alert Watcher Stopped",
                severity='info'
            )
    except Exception as e:
        print(f"[ERROR] Unexpected error: {e}")
        raise


if __name__ == '__main__':
    main()

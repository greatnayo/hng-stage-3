import os
import time
import json
import requests
from collections import deque
from datetime import datetime

class AlertWatcher:
    def __init__(self):
        self.window_size = int(os.getenv('WINDOW_SIZE', 200))
        self.error_threshold = float(os.getenv('ERROR_RATE_THRESHOLD', 2))
        self.cooldown_sec = int(os.getenv('ALERT_COOLDOWN_SEC', 300))
        self.maintenance_mode = os.getenv('MAINTENANCE_MODE', 'false').lower() == 'true'
        self.slack_webhook = os.getenv('SLACK_WEBHOOK_URL')
        
        self.requests_window = deque(maxlen=self.window_size)
        self.last_pool = None
        self.last_alert_time = {
            'failover': 0,
            'error_rate': 0
        }

    def process_log_line(self, line):
        try:
            data = json.loads(line)
            current_pool = data.get('pool')
            status = int(data.get('upstream_status', 0))
            
            # Track request for error rate
            self.requests_window.append(status >= 500)
            
            # Check for failover
            if current_pool and self.last_pool and current_pool != self.last_pool:
                self.handle_failover(self.last_pool, current_pool)
            
            self.last_pool = current_pool
            
            # Check error rate
            self.check_error_rate()
            
        except json.JSONDecodeError:
            print(f"Failed to parse log line: {line}")
        except Exception as e:
            print(f"Error processing log: {str(e)}")

    def check_error_rate(self):
        if len(self.requests_window) < self.window_size * 0.5:
            return
            
        error_rate = (sum(self.requests_window) / len(self.requests_window)) * 100
        if error_rate > self.error_threshold:
            self.send_error_rate_alert(error_rate)

    def handle_failover(self, old_pool, new_pool):
        if self.maintenance_mode:
            return
            
        if time.time() - self.last_alert_time['failover'] < self.cooldown_sec:
            return
            
        message = {
            "text": "🔔 Blue/Green Deployment Alert",
            "attachments": [{
                "color": "#FFA500",
                "fields": [
                    {
                        "title": "🔄 Failover Detected",
                        "value": f"{old_pool.upper()} → {new_pool.upper()}",
                        "short": False
                    },
                    {
                        "title": "Previous Pool",
                        "value": old_pool.upper(),
                        "short": True
                    },
                    {
                        "title": "Current Pool",
                        "value": new_pool.upper(),
                        "short": True
                    },
                    {
                        "title": "Timestamp",
                        "value": datetime.now().strftime('%Y-%m-%d %H:%M:%S'),
                        "short": False
                    },
                    {
                        "title": "Action Required",
                        "value": "Check health of primary pool",
                        "short": False
                    }
                ]
            }]
        }
        
        self.send_slack_alert(message)
        self.last_alert_time['failover'] = time.time()

    def send_error_rate_alert(self, error_rate):
        if time.time() - self.last_alert_time['error_rate'] < self.cooldown_sec:
            return
            
        message = {
            "text": "🔔 Blue/Green Deployment Alert",
            "attachments": [{
                "color": "#FF0000",
                "fields": [
                    {
                        "title": "⚠️ High Error Rate Detected",
                        "value": f"{error_rate:.2f}%",
                        "short": False
                    },
                    {
                        "title": "Error Rate",
                        "value": f"{error_rate:.2f}%",
                        "short": True
                    },
                    {
                        "title": "Threshold",
                        "value": f"{self.error_threshold}%",
                        "short": True
                    },
                    {
                        "title": "Window Size",
                        "value": f"{len(self.requests_window)} requests",
                        "short": True
                    },
                    {
                        "title": "Current Pool",
                        "value": self.last_pool.upper() if self.last_pool else "UNKNOWN",
                        "short": True
                    },
                    {
                        "title": "Action Required",
                        "value": "Inspect upstream logs and consider toggling pools",
                        "short": False
                    }
                ]
            }]
        }
        
        self.send_slack_alert(message)
        self.last_alert_time['error_rate'] = time.time()

    def send_slack_alert(self, message):
        if not self.slack_webhook:
            print("No Slack webhook configured")
            return
            
        try:
            response = requests.post(
                self.slack_webhook,
                json=message,
                headers={'Content-Type': 'application/json'}
            )
            response.raise_for_status()
        except Exception as e:
            print(f"Failed to send Slack alert: {str(e)}")

def main():
    watcher = AlertWatcher()
    log_file = "/var/log/nginx/access.log"
    
    # Wait for log file to exist
    while not os.path.exists(log_file):
        print(f"Waiting for {log_file}...")
        time.sleep(5)
    
    print("Starting log monitoring...")
    
    with open(log_file, 'r') as f:
        # Go to end of file
        f.seek(0, 2)
        
        while True:
            line = f.readline()
            if line:
                watcher.process_log_line(line)
            else:
                time.sleep(0.1)

if __name__ == "__main__":
    main()
FROM python:3.11-alpine

WORKDIR /app

# Install dependencies
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Copy watcher script
COPY watcher.py .

# Make script executable
RUN chmod +x watcher.py

# Run as non-root user
RUN adduser -D watcher
USER watcher

CMD ["python", "-u", "watcher.py"]

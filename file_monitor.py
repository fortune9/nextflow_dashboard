import time
import threading
from pathlib import Path
from watchdog.observers import Observer
from watchdog.events import FileSystemEventHandler
from typing import Callable, Optional
import os


class NextflowLogHandler(FileSystemEventHandler):
    """
    Event handler for monitoring changes to Nextflow log files.
    """
    
    def __init__(self, callback: Callable[[str], None], log_file_path: str):
        """
        Initialize the log handler.
        
        Args:
            callback: Function to call when log file changes
            log_file_path: Path to the log file being monitored
        """
        super().__init__()
        self.callback = callback
        self.log_file_path = log_file_path
        self._last_modified = 0
        # Get initial modification time
        if os.path.exists(log_file_path):
            self._last_modified = os.path.getmtime(log_file_path)
    
    def on_modified(self, event):
        """
        Handle file modification events.
        
        Args:
            event: File system event
        """
        if not event.is_directory and event.src_path == self.log_file_path:
            # Check if the file was actually modified (not just accessed)
            current_modified = os.path.getmtime(self.log_file_path)
            if current_modified > self._last_modified:
                self._last_modified = current_modified
                # Call the callback function with the file path
                self.callback(self.log_file_path)


class LogFileMonitor:
    """
    Monitors a Nextflow log file for changes and triggers updates.
    """
    
    def __init__(self, log_file_path: str, callback: Callable[[str], None]):
        """
        Initialize the log file monitor.
        
        Args:
            log_file_path: Path to the log file to monitor
            callback: Function to call when log file changes
        """
        self.log_file_path = log_file_path
        self.log_path = Path(log_file_path)
        self.callback = callback
        self.observer = Observer()
        self.handler = NextflowLogHandler(self.process_update, log_file_path)
        self.is_monitoring = False
        self.monitor_thread = None
        
    def start_monitoring(self):
        """
        Start monitoring the log file for changes.
        """
        if not self.log_path.exists():
            raise FileNotFoundError(f"Log file does not exist: {self.log_file_path}")
        
        # Schedule the observer to watch the parent directory
        self.observer.schedule(
            self.handler,
            str(self.log_path.parent),
            recursive=False
        )
        
        self.observer.start()
        self.is_monitoring = True
        print(f"Started monitoring log file: {self.log_file_path}")
    
    def stop_monitoring(self):
        """
        Stop monitoring the log file.
        """
        self.observer.stop()
        self.observer.join()
        self.is_monitoring = False
        print(f"Stopped monitoring log file: {self.log_file_path}")
    
    def process_update(self, file_path: str):
        """
        Process an update to the log file.
        
        Args:
            file_path: Path to the updated log file
        """
        # Call the provided callback to handle the update
        self.callback(file_path)


class LogFileMonitorPolling:
    """
    Alternative implementation using polling instead of file system events.
    This is more reliable on some systems (e.g., network drives).
    """
    
    def __init__(self, log_file_path: str, callback: Callable[[str], None], poll_interval: float = 1.0):
        """
        Initialize the polling-based log file monitor.
        
        Args:
            log_file_path: Path to the log file to monitor
            callback: Function to call when log file changes
            poll_interval: Time interval between checks (in seconds)
        """
        self.log_file_path = log_file_path
        self.callback = callback
        self.poll_interval = poll_interval
        self.is_monitoring = False
        self.monitor_thread = None
        self.current_size = 0
        
        # Get initial file size if file exists
        if os.path.exists(log_file_path):
            self.current_size = os.path.getsize(log_file_path)
    
    def start_monitoring(self):
        """
        Start monitoring the log file using polling.
        """
        if not os.path.exists(self.log_file_path):
            raise FileNotFoundError(f"Log file does not exist: {self.log_file_path}")
        
        self.is_monitoring = True
        self.monitor_thread = threading.Thread(target=self._monitor_loop)
        self.monitor_thread.daemon = True
        self.monitor_thread.start()
        print(f"Started polling monitoring for log file: {self.log_file_path}")
    
    def stop_monitoring(self):
        """
        Stop monitoring the log file.
        """
        self.is_monitoring = False
        if self.monitor_thread:
            self.monitor_thread.join()
        print(f"Stopped polling monitoring for log file: {self.log_file_path}")
    
    def _monitor_loop(self):
        """
        Main monitoring loop that checks for file changes.
        """
        while self.is_monitoring:
            try:
                if os.path.exists(self.log_file_path):
                    new_size = os.path.getsize(self.log_file_path)
                    if new_size != self.current_size:
                        self.current_size = new_size
                        self.callback(self.log_file_path)
            except Exception as e:
                print(f"Error monitoring file {self.log_file_path}: {str(e)}")
            
            time.sleep(self.poll_interval)
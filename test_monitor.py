#!/usr/bin/env python3
"""
Test script for Nextflow log file monitoring functionality
"""
import time
import os
from file_monitor import LogFileMonitorPolling

def test_monitoring():
    """
    Test the file monitoring functionality
    """
    # Create a test log file
    test_log_path = "/tmp/test_nextflow.log"
    
    # Write initial content to test file
    with open(test_log_path, 'w') as f:
        f.write("Nov-21 05:34:53.262 [main] DEBUG nextflow.cli.Launcher - Initial log entry\n")
    
    print(f"Created test log file at: {test_log_path}")
    
    # Variable to track updates
    update_count = 0
    
    def on_update(file_path):
        nonlocal update_count
        update_count += 1
        print(f"🔄 File updated (count: {update_count}): {file_path}")
        
        # Read and display the new content
        with open(file_path, 'r') as f:
            lines = f.readlines()
            print(f"   Total lines in file: {len(lines)}")
            if lines:
                print(f"   Last line: {lines[-1].strip()}")
    
    # Create and start the monitor
    monitor = LogFileMonitorPolling(test_log_path, on_update, poll_interval=1.0)
    print("Starting file monitor...")
    monitor.start_monitoring()
    
    # Simulate log file changes
    print("\nSimulating log file updates...")
    
    for i in range(5):
        time.sleep(2)  # Wait a bit
        
        # Append a new line to the log file
        with open(test_log_path, 'a') as f:
            f.write(f"Nov-21 05:35:{i+55}.262 [task-{i+1}] INFO process_{i+1} - Process step {i+1} completed\n")
        
        print(f"   Added line {i+1} to log file")
    
    # Stop monitoring
    print("\nStopping file monitor...")
    monitor.stop_monitoring()
    
    # Clean up test file
    os.remove(test_log_path)
    print(f"Cleaned up test file: {test_log_path}")
    
    print(f"\n✅ Monitoring test completed! Total updates detected: {update_count}")

if __name__ == "__main__":
    test_monitoring()
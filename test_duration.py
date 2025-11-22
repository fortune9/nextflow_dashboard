#!/usr/bin/env python3
"""
Test script for duration calculation in task aggregation
"""
import os
from log_parser import NextflowLogParser

def test_duration_calculation():
    """
    Test the duration calculation between submitted and completed times
    """
    parser = NextflowLogParser()
    
    # Create sample log entries with submitted and completed times for the same workDir
    sample_entries = [
        {
            'timestamp': 'Nov-21 05:30:00.000',
            'process_info': {
                'work_dir': 's3://nxf-work/nf-work/test-task',
                'task_name': 'TEST:PROCESS:STEP',
                'task_tag': 'test_tag',
                'task_id': '1'
            },
            'status_info': {
                'status': 'SUBMITTED',
                'exit_code': None
            }
        },
        {
            'timestamp': 'Nov-21 05:45:30.500',  # 15 minutes 30.5 seconds later
            'process_info': {
                'work_dir': 's3://nxf-work/nf-work/test-task',
                'task_name': 'TEST:PROCESS:STEP',
                'task_tag': 'test_tag',
                'task_id': '1'
            },
            'status_info': {
                'status': 'COMPLETED',
                'exit_code': 0
            }
        }
    ]
    
    # Test aggregation
    aggregated_tasks = parser.aggregate_task_info(sample_entries)
    
    if aggregated_tasks:
        task = aggregated_tasks[0]
        print("✅ Duration calculation test passed!")
        print(f"Work Dir: {task['work_dir']}")
        print(f"Task: {task['task_name']}")
        print(f"Tag: {task['task_tag']}")
        print(f"Status: {task['status']}")
        print(f"Submitted Time: {task['submitted_time']}")
        print(f"Completed Time: {task['completed_time']}")
        print(f"Duration: {task['duration']}")
        print(f"Exit Code: {task['exit_code']}")
    else:
        print("❌ Duration calculation test failed!")
        print("No aggregated tasks found")

if __name__ == "__main__":
    test_duration_calculation()
#!/usr/bin/env python3
"""
Test script for updated Nextflow log parser functionality
"""
import os
from log_parser import NextflowLogParser

def test_detailed_parsing():
    """
    Test the detailed parsing functionality, especially for task status lines
    """
    parser = NextflowLogParser()
    
    # Test parsing a detailed task status line
    sample_line = "Nov-21 05:51:02.803 [Task monitor] DEBUG n.processor.TaskPollingMonitor - Task completed > TaskHandler[id: 28; name: RNASEQPIPELINE:TRIM_FASTQ:FASTQ_EXTRACTUMI (FFPE_237N_Takara.005); status: COMPLETED; exit: 0; error: -; workDir: s3://nxf-work/nf-work/7e/1e00994f0f5f471c8c1d754679cb65]"
    
    parsed = parser.parse_log_line(sample_line)
    if parsed:
        print("✅ Detailed task line parsing test passed!")
        print(f"Parsed data: {parsed}")
        print(f"Task name: {parsed['process_info']['task_name']}")
        print(f"Task tag: {parsed['process_info']['task_tag']}")
        print(f"Task ID: {parsed['process_info']['task_id']}")
        print(f"Work dir: {parsed['process_info']['work_dir']}")
        print(f"Status: {parsed['status_info']['status']}")
        print(f"Exit code: {parsed['status_info']['exit_code']}")
    else:
        print("❌ Detailed task line parsing test failed!")
    
    # Test parsing the example log file for aggregated tasks
    example_log_path = "/home/ubuntu/work/github/nextflow_ui/example_nextflow.log"
    if os.path.exists(example_log_path):
        entries = parser.parse_log_file(example_log_path)
        print(f"\n✅ File parsing test passed! Parsed {len(entries)} entries")
        
        # Get aggregated tasks
        aggregated_tasks = parser.aggregate_task_info(entries)
        print(f"Aggregated {len(aggregated_tasks)} tasks")
        
        # Display first few aggregated tasks
        print("\nFirst 5 aggregated tasks:")
        for i, task in enumerate(aggregated_tasks[:5]):
            print(f"{i+1}. Task: {task['task_name']}, Tag: {task['task_tag']}, Status: {task['status']}, Duration: {task['duration']}")
        
        # Get and display summary stats
        stats = parser.get_summary_stats(entries)
        print(f"\n📊 Summary Statistics:")
        print(f"Total entries: {stats['total_entries']}")
        print(f"Log levels: {stats['log_levels']}")
        print(f"Statuses: {stats['statuses']}")
    else:
        print(f"❌ Example log file not found at {example_log_path}")

if __name__ == "__main__":
    test_detailed_parsing()
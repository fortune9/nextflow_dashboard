#!/usr/bin/env python3
"""
Test script for Nextflow log parser functionality
"""
import os
from log_parser import NextflowLogParser

def test_log_parser():
    """
    Test the log parsing functionality
    """
    parser = NextflowLogParser()
    
    # Test parsing a single log line
    sample_line = "Nov-21 05:34:53.262 [main] DEBUG nextflow.cli.Launcher - $> nextflow run /home/ubuntu/work/gitlab/rna_ngs_pipeline/main.nf --genome hg38 --samplesheet 's3://exact-sciences-bioinfo-phxart-fastq/pipeline_output/RNA_seq/20251113_NB204449_FFPE-CS_SmartSeq/fastq/fastq_list_clean.csv' --outdir 's3://exact-sciences-bioinfo-phxart-fastq/pipeline_output/RNA_seq/20251113_NB204449_FFPE-CS_SmartSeq' -profile batch --libtype SMARTseq_Pico_UMI -resume"
    
    parsed = parser.parse_log_line(sample_line)
    if parsed:
        print("✅ Single line parsing test passed!")
        print(f"Parsed data: {parsed}")
    else:
        print("❌ Single line parsing test failed!")
    
    # Test parsing the example log file
    example_log_path = "/home/ubuntu/work/github/nextflow_ui/example_nextflow.log"
    if os.path.exists(example_log_path):
        entries = parser.parse_log_file(example_log_path)
        print(f"\n✅ File parsing test passed! Parsed {len(entries)} entries")
        
        # Display first few entries
        print("\nFirst 5 entries:")
        for i, entry in enumerate(entries[:5]):
            print(f"{i+1}. [{entry['timestamp']}] {entry['level']} - {entry['component']}: {entry['message'][:100]}...")
        
        # Get and display summary stats
        stats = parser.get_summary_stats(entries)
        print(f"\n📊 Summary Statistics:")
        print(f"Total entries: {stats['total_entries']}")
        print(f"Log levels: {stats['log_levels']}")
        print(f"Unique components: {len(stats['components'])}")
        print(f"Statuses: {stats['statuses']}")
        print(f"Processes: {stats['processes'][:10]}...")  # Show first 10 processes
    else:
        print(f"❌ Example log file not found at {example_log_path}")

if __name__ == "__main__":
    test_log_parser()
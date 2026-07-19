# TODO

## Known Issues

1. **Timing lag for RUNNING status detection**
   - Some running tasks may not be logged to `.nextflow.log` immediately
   - SUBMITTED jobs can actually be in RUNNING state but not yet reflected in the log
   - The `~> TaskHandler[...]` snapshots appear periodically, causing a delay between actual task execution and status update in the dashboard
   - Consider this when interpreting SUBMITTED vs RUNNING counts in active pipelines

2. **Get tasks stats from parsed logs when WorkflowStats line is
   missing**
   - This happens when the pipeline is still running

## Feature Enhancements

1. **Allow case-insensitive search in tasks table**
   - Currently, the regex search is case-sensitive, which can be inconvenient
   - Implement case-insensitive search for better usability

2. **Parse Nextflow trace file**
   - Add functionality to parse the pipeline trace file for additional task metrics
   - Trace file path is logged in `.nextflow.log` with the pattern: `Workflow started -- trace file:`
   - Trace file contains detailed resource usage: CPU, memory, I/O, runtime, etc.
   - This would populate the reserved-for-later columns in the tasks schema:
     - `cpus`, `memory_bytes`, `disk_bytes`
     - `realtime_sec`, `pcpu`, `pmem`
     - `rss_bytes`, `vmem_bytes`
     - `rchar`, `wchar`
   - Trace parsing should merge with log data by matching `task_id` or `hash`
   - Consider handling incomplete trace files (in-progress runs)

3. **Add pkgdown website and GitHub Pages deployment**
   - Set up pkgdown for package documentation website
   - Configure GitHub Actions workflow for automatic gh-pages deployment
   - Include:
     - Function reference documentation
     - Usage examples / vignettes
     - Installation instructions
     - Screenshots of the dashboard
   - Deploy on push to main branch

4. **Add aborted processes in the Workflow stats card**
   - at present, the card shows 'Ignored', which is useless.
   - Add a count of aborted processes to the Workflow stats card

5. **Identify aborted processes for showing in tasks table**
   - Currently, no aborted processes are shown in the tasks table
   - Find the following lines in `.nextflow.log` to identify aborted
     processes: like 'Jul-15 06:45:17.247 [AWSBatch-reaper-24] DEBUG n.c.aws.batch.AwsBatchTaskHandler - [AWS BATCH] cleanup = killing job d44e8af4-e3a3-4afe-81c8-c57ddf488d75'

6. **Fix the header row in tasks table**
   - The header row in the tasks table is not fixed and scrolls out of view
   - Implement a fixed header row for better usability when scrolling through many tasks

7. **Enable table downloading**
    - Add functionality to download the tasks table as CSV or Excel
    - Useful for offline analysis and reporting


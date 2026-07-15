# TODO

## Known Issues

1. **Timing lag for RUNNING status detection**
   - Some running tasks may not be logged to `.nextflow.log` immediately
   - SUBMITTED jobs can actually be in RUNNING state but not yet reflected in the log
   - The `~> TaskHandler[...]` snapshots appear periodically, causing a delay between actual task execution and status update in the dashboard
   - Consider this when interpreting SUBMITTED vs RUNNING counts in active pipelines

## Feature Enhancements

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

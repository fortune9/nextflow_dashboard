# Nextflow Log Dashboard

A real-time dashboard for monitoring and visualizing Nextflow pipeline logs.

## Overview

This dashboard provides a comprehensive view of Nextflow pipeline execution logs with real-time updates, visualizations, and filtering capabilities.

## Features

- **Real-time log monitoring**: Automatically detects changes in log files and updates the dashboard
- **Visual analytics**: Charts and graphs showing log activity over time
- **Filtering options**: Filter by log level, component, and process
- **Summary statistics**: Key metrics like total entries, completed/failed processes
- **Table view**: Detailed log entry table with timestamp, level, component, and message

## Architecture

The dashboard consists of:

- `log_parser.py`: Parses Nextflow log files and extracts structured information
- `file_monitor.py`: Monitors log files for changes using polling
- `dashboard.py`: Streamlit-based user interface
- `requirements.txt`: Python dependencies

## Installation

1. Install dependencies:
   ```bash
   pip install -r requirements.txt
   ```

2. Run the dashboard:
   ```bash
   python -m streamlit run dashboard.py
   ```

Or use the run script:
```bash
python run_dashboard.py
```

## Usage

1. Open the dashboard in your browser (typically at http://localhost:8501)
2. Select a log file using one of two methods:
   - Upload a log file directly
   - Provide the path to an existing log file
3. Use the sidebar controls to:
   - Start/stop real-time monitoring
   - Filter by log level or component
4. View the dashboard sections:
   - Summary metrics
   - Visualization charts
   - Detailed log table

## Dashboard Sections

### Summary Section
Shows key metrics:
- Total log entries
- Active processes
- Completed and failed processes

### Visualization Tabs
- **Overview**: Log entries over time
- **Log Levels**: Distribution of log levels (DEBUG, INFO, WARN, ERROR)
- **Timeline**: Activity timeline showing log levels over time
- **Process Status**: Distribution of process statuses

### Log Table
Shows raw log entries with filtering applied.

## Technical Details

### Log Parsing
The parser extracts:
- Timestamp
- Thread
- Log level
- Component
- Message
- Process information
- Status information

### File Monitoring
Uses a polling-based approach that:
- Checks file size periodically (every 2 seconds)
- Triggers updates when changes are detected
- Calls the appropriate callback to refresh the dashboard

## Customization

You can modify the dashboard by:
- Adding more visualization types in the `create_charts` function
- Adding new filters in the sidebar
- Enhancing the log parser to extract additional information

## Troubleshooting

- If the dashboard doesn't update in real-time, ensure the log file path is accessible
- For performance issues with large log files, consider implementing pagination
- Make sure all dependencies in requirements.txt are installed
import streamlit as st
import pandas as pd
import plotly.express as px
import plotly.graph_objects as go
from plotly.subplots import make_subplots
import time
import os
from datetime import datetime
import json
import threading
from log_parser import NextflowLogParser
from file_monitor import LogFileMonitorPolling
from pathlib import Path

# Initialize session state
if 'log_entries' not in st.session_state:
    st.session_state.log_entries = []
if 'aggregated_tasks' not in st.session_state:
    st.session_state.aggregated_tasks = []
if 'summary_stats' not in st.session_state:
    st.session_state.summary_stats = {}
if 'selected_log_file' not in st.session_state:
    st.session_state.selected_log_file = None
if 'monitoring_active' not in st.session_state:
    st.session_state.monitoring_active = False
if 'last_updated' not in st.session_state:
    st.session_state.last_updated = None
if 'parser' not in st.session_state:
    st.session_state.parser = NextflowLogParser()

# Dashboard title
st.set_page_config(
    page_title="Nextflow Log Dashboard",
    page_icon="🔬",
    layout="wide",
    initial_sidebar_state="expanded"
)

st.title("🔬 Nextflow Log Dashboard")
st.markdown("---")

def load_log_file(file_path):
    """
    Load and parse a log file.

    Args:
        file_path: Path to the log file

    Returns:
        Tuple of (log_entries, summary_stats, aggregated_tasks)
    """
    if not os.path.exists(file_path):
        st.error(f"Log file does not exist: {file_path}")
        return [], {}, []

    parser = st.session_state.parser
    entries = parser.parse_log_file(file_path)
    stats = parser.get_summary_stats(entries)
    aggregated_tasks = parser.aggregate_task_info(entries)

    return entries, stats, aggregated_tasks

def update_log_data(file_path):
    """
    Update log data when file changes.

    Args:
        file_path: Path to the log file
    """
    entries, stats, aggregated_tasks = load_log_file(file_path)
    st.session_state.log_entries = entries
    st.session_state.summary_stats = stats
    st.session_state.aggregated_tasks = aggregated_tasks
    st.session_state.last_updated = datetime.now()

def create_sidebar():
    """
    Create the sidebar with file selection and filters.
    """
    st.sidebar.header("⚙️ Dashboard Settings")

    # Log file selection
    log_file_option = st.sidebar.radio(
        "Select log file source:",
        ("Upload file", "Provide file path")
    )

    log_file = None
    if log_file_option == "Upload file":
        uploaded_file = st.sidebar.file_uploader(
            "Choose a Nextflow log file",
            type=['log', 'txt'],
            key="file_uploader"
        )
        if uploaded_file is not None:
            # Save uploaded file temporarily
            file_path = f"/tmp/{uploaded_file.name}"
            with open(file_path, "wb") as f:
                f.write(uploaded_file.getbuffer())
            log_file = file_path
    else:
        file_path = st.sidebar.text_input("Enter log file path:", value="./example_nextflow.log")
        if file_path and os.path.exists(file_path):
            log_file = file_path

    # Update session state when log file changes
    if log_file != st.session_state.selected_log_file:
        st.session_state.selected_log_file = log_file
        if log_file:
            update_log_data(log_file)

    # Monitoring toggle
    if st.session_state.selected_log_file:
        monitoring_col1, monitoring_col2 = st.sidebar.columns(2)

        if st.session_state.monitoring_active:
            if monitoring_col2.button("⏹️ Stop Monitoring", key="stop_monitor"):
                stop_monitoring()
        else:
            if monitoring_col1.button("▶️ Start Monitoring", key="start_monitor"):
                start_monitoring(st.session_state.selected_log_file)

        st.sidebar.text(f"Monitoring: {'Active' if st.session_state.monitoring_active else 'Inactive'}")

    # Filters
    st.sidebar.header("🔍 Filters")

    # Log level filter
    if st.session_state.log_entries:
        all_levels = list(set([entry['level'] for entry in st.session_state.log_entries]))
        selected_levels = st.sidebar.multiselect(
            "Log Levels:",
            options=all_levels,
            default=all_levels
        )

        # Component filter
        all_components = list(set([entry['component'] for entry in st.session_state.log_entries]))
        selected_components = st.sidebar.multiselect(
            "Components:",
            options=sorted(all_components),
            default=all_components
        )

        # Apply filters
        filtered_entries = [
            entry for entry in st.session_state.log_entries
            if entry['level'] in selected_levels and entry['component'] in selected_components
        ]

        st.session_state.filtered_entries = filtered_entries
    else:
        st.session_state.filtered_entries = []

def start_monitoring(log_file_path):
    """
    Start monitoring the log file for changes.
    
    Args:
        log_file_path: Path to the log file to monitor
    """
    if not st.session_state.monitoring_active:
        # Initialize the monitoring callback
        def callback(file_path):
            update_log_data(file_path)
        
        # Create and start the file monitor
        st.session_state.file_monitor = LogFileMonitorPolling(
            log_file_path, 
            callback, 
            poll_interval=2.0  # Check every 2 seconds
        )
        st.session_state.file_monitor.start_monitoring()
        st.session_state.monitoring_active = True

def stop_monitoring():
    """
    Stop monitoring the log file.
    """
    if st.session_state.monitoring_active and hasattr(st.session_state, 'file_monitor'):
        st.session_state.file_monitor.stop_monitoring()
        st.session_state.monitoring_active = False

def create_summary_section():
    """
    Create the summary section with key metrics.
    """
    if not st.session_state.summary_stats:
        st.warning("No log data loaded. Please select a log file.")
        return
    
    stats = st.session_state.summary_stats
    
    # Display key metrics
    col1, col2, col3, col4 = st.columns(4)
    
    with col1:
        st.metric(
            label="Total Entries", 
            value=stats.get('total_entries', 0)
        )
    
    with col2:
        st.metric(
            label="Active Processes", 
            value=len(stats.get('processes', []))
        )
    
    with col3:
        completed = stats['statuses'].get('COMPLETED', 0) if stats.get('statuses') else 0
        st.metric(
            label="Completed", 
            value=completed
        )
    
    with col4:
        failed = stats['statuses'].get('FAILED', 0) if stats.get('statuses') else 0
        st.metric(
            label="Failed", 
            value=failed
        )
    
    # Show last updated time
    if st.session_state.last_updated:
        st.caption(f"Last updated: {st.session_state.last_updated.strftime('%Y-%m-%d %H:%M:%S')}")

def create_charts():
    """
    Create visualization charts for the dashboard.
    """
    if not st.session_state.filtered_entries and not st.session_state.aggregated_tasks:
        st.warning("No data to display. Please check your filters.")
        return

    entries_df = pd.DataFrame(st.session_state.filtered_entries) if st.session_state.filtered_entries else pd.DataFrame()

    # Create tabs for different visualizations
    tab1, tab2, tab3, tab4, tab5 = st.tabs(["📈 Overview", "📊 Log Levels", "⏱️ Timeline", "🔍 Process Status", "📋 Task Summary"])

    with tab1:
        # Log entries over time
        if not entries_df.empty and 'timestamp' in entries_df.columns:
            # Convert timestamp to datetime for plotting
            # Adding year information as it's missing from the log format
            import datetime
            current_year = datetime.datetime.now().year
            entries_df['datetime'] = pd.to_datetime(
                entries_df['timestamp'].apply(lambda x: f"{current_year} {x.split()[0]} {x.split()[1]}"),
                format='%Y %b-%d %H:%M:%S.%f',
                errors='coerce'
            )

            # Create histogram of log entries over time
            if not entries_df['datetime'].isna().all():
                fig_time = px.histogram(
                    entries_df,
                    x='datetime',
                    title="Log Entries Over Time",
                    nbins=50
                )
                fig_time.update_layout(
                    xaxis_title="Time",
                    yaxis_title="Number of Log Entries",
                    height=400
                )
                st.plotly_chart(fig_time, use_container_width=True)
            else:
                st.warning("Could not parse timestamp format for chart")
        else:
            st.info("No log entries to display")

    with tab2:
        # Log level distribution
        if not entries_df.empty and 'level' in entries_df.columns:
            level_counts = entries_df['level'].value_counts()
            fig_levels = px.pie(
                values=level_counts.values,
                names=level_counts.index,
                title="Distribution of Log Levels"
            )
            st.plotly_chart(fig_levels, use_container_width=True)
        else:
            st.info("No log levels data to display")

    with tab3:
        # Timeline of different log levels
        if not entries_df.empty and 'datetime' in entries_df.columns and 'level' in entries_df.columns:
            if not entries_df['datetime'].isna().all():
                fig_timeline = px.line(
                    entries_df.groupby([entries_df['datetime'].dt.floor('S'), 'level']).size().reset_index(name='count'),
                    x='datetime',
                    y='count',
                    color='level',
                    title="Log Activity Timeline"
                )
                fig_timeline.update_layout(
                    xaxis_title="Time",
                    yaxis_title="Number of Entries",
                    height=400
                )
                st.plotly_chart(fig_timeline, use_container_width=True)
        else:
            st.info("No timeline data to display")

    with tab4:
        # Process status visualization if available
        if not entries_df.empty and 'status_info' in entries_df.columns:
            statuses = []
            for idx, row in entries_df.iterrows():
                status = row['status_info']['status']
                if status:
                    statuses.append(status)

            if statuses:
                status_counts = pd.Series(statuses).value_counts()
                fig_status = px.bar(
                    x=status_counts.index,
                    y=status_counts.values,
                    title="Process Status Distribution",
                    labels={'x': 'Status', 'y': 'Count'}
                )
                fig_status.update_layout(
                    xaxis_title="Status",
                    yaxis_title="Count",
                    height=400
                )
                st.plotly_chart(fig_status, use_container_width=True)
            else:
                st.info("No process status data to display")
        else:
            st.info("No process status data to display")

    with tab5:
        # Task summary - aggregated tasks with latest status
        if st.session_state.aggregated_tasks:
            # Create DataFrame from aggregated tasks
            tasks_df = pd.DataFrame(st.session_state.aggregated_tasks)

            if not tasks_df.empty:
                # Show a summary table of tasks
                st.subheader("Task Summary")

                # Select columns to display in the summary
                summary_cols = ['task_name', 'task_tag', 'status', 'exit_code', 'duration', 'work_dir']
                display_tasks_df = tasks_df[[col for col in summary_cols if col in tasks_df.columns]].copy()

                # Rename columns for better readability
                display_tasks_df = display_tasks_df.rename(columns={
                    'task_name': 'Task Name',
                    'task_tag': 'Tag',
                    'status': 'Status',
                    'exit_code': 'Exit Code',
                    'duration': 'Duration',
                    'work_dir': 'Work Directory'
                })

                # Show the table
                st.dataframe(display_tasks_df, use_container_width=True)

                # Status distribution chart for tasks
                if 'Status' in display_tasks_df.columns:
                    status_counts = display_tasks_df['Status'].value_counts()
                    fig_task_status = px.pie(
                        values=status_counts.values,
                        names=status_counts.index,
                        title="Task Status Distribution"
                    )
                    st.plotly_chart(fig_task_status, use_container_width=True)
            else:
                st.info("No aggregated task data to display")
        else:
            st.info("No aggregated task data available")

def create_log_table():
    """
    Create a table view of the log entries.
    """
    if not st.session_state.filtered_entries:
        st.warning("No data to display. Please check your filters.")
        return
    
    # Convert to DataFrame for display
    df = pd.DataFrame(st.session_state.filtered_entries)
    
    # Select columns to display
    display_cols = ['timestamp', 'level', 'component', 'message']
    if 'process_info' in df.columns:
        # Extract process name for display
        df['process'] = df['process_info'].apply(lambda x: x.get('process_name', '') if isinstance(x, dict) else '')
        display_cols.append('process')
    
    # Show the table
    st.subheader("📋 Log Entries")
    st.dataframe(
        df[display_cols] if all(col in df.columns for col in display_cols) else df,
        height=400,
        use_container_width=True
    )

def main():
    """
    Main function for the Streamlit dashboard.
    """
    # Create sidebar
    create_sidebar()
    
    # Create summary section
    st.subheader("📊 Summary")
    create_summary_section()
    
    # Create charts
    st.subheader("📈 Visualizations")
    create_charts()
    
    # Create log table
    create_log_table()
    
    # Show raw data if needed
    if st.checkbox("Show raw log entries"):
        st.subheader("📄 Raw Log Data")
        st.json(st.session_state.log_entries)

if __name__ == "__main__":
    main()
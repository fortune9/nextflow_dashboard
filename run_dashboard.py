#!/usr/bin/env python3
"""
Nextflow Log Dashboard - Main execution script
"""

import streamlit.web.cli as stcli
import sys
import os
from pathlib import Path

def run_dashboard():
    """
    Run the Streamlit dashboard application
    """
    # Get the directory containing this script
    current_dir = Path(__file__).parent
    dashboard_path = current_dir / "dashboard.py"
    
    # Check if the dashboard file exists
    if not dashboard_path.exists():
        print(f"Error: Dashboard file not found at {dashboard_path}")
        return
    
    # Prepare the arguments for Streamlit
    sys.argv = [
        "streamlit", 
        "run", 
        str(dashboard_path),
        "--server.port", "8501",
        "--server.address", "0.0.0.0"
    ]
    
    # Run the Streamlit app
    try:
        stcli.main()
    except SystemExit:
        # Streamlit calls sys.exit() when stopping, which is normal
        pass

if __name__ == "__main__":
    run_dashboard()